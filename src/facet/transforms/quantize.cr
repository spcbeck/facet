require "json"

module Facet
  module Transforms
    struct QuantizeOptions
      getter position_bits : Int32
      getter? quantize_positions : Bool
      getter? quantize_normals : Bool
      getter? quantize_tangents : Bool
      getter? quantize_uvs : Bool

      def initialize(
        @position_bits : Int32 = 14,
        @quantize_positions : Bool = true,
        @quantize_normals : Bool = true,
        @quantize_tangents : Bool = true,
        @quantize_uvs : Bool = true,
      )
      end
    end

    struct QuantizeReport
      include JSON::Serializable

      getter positions_quantized : Int32
      getter normals_quantized : Int32
      getter tangents_quantized : Int32
      getter uvs_quantized : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter draco_primitives_skipped : Int32

      def initialize(
        @positions_quantized : Int32,
        @normals_quantized : Int32,
        @tangents_quantized : Int32,
        @uvs_quantized : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @draco_primitives_skipped : Int32 = 0,
      )
      end
    end

    module Quantize
      def self.apply(doc : Document, options : QuantizeOptions = QuantizeOptions.new) : QuantizeReport
        if options.position_bits < 10 || options.position_bits > 16
          raise ValidationError.new("Position quantization bits must be in range 10..16 (got #{options.position_bits})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)

        meshes = root.meshes
        accessors = root.accessors
        if meshes.nil? || meshes.empty? || accessors.nil? || accessors.empty?
          return QuantizeReport.new(0, 0, 0, 0, bytes_before, bytes_before)
        end

        views = root.buffer_views ||= [] of Schema::BufferView
        new_buffers = doc.buffers.dup

        pos_count = 0
        norm_count = 0
        tan_count = 0
        uv_count = 0
        draco_skipped = 0

        # 1. Position quantization (bake offset + uniform scale into static leaf nodes)
        if options.quantize_positions?
          pos_count = quantize_positions!(doc, root, meshes, accessors, views, new_buffers, options.position_bits)
        end

        # 2. Normal, Tangent, and UV quantization (attribute-deduplicated per accessor index)
        quantized_norm_accs = Set(Int32).new
        quantized_tan_accs = Set(Int32).new
        quantized_uv_accs = Set(Int32).new

        meshes.each do |mesh|
          mesh.primitives.each do |prim|
            if Schema::Extensions.draco_primitive?(prim)
              draco_skipped += 1
              next
            end
            next if Schema::Extensions.gaussian_splat_primitive?(prim)

            if options.quantize_normals?
              if n_idx = prim.attributes["NORMAL"]?
                if !quantized_norm_accs.includes?(n_idx) && quantize_normal_accessor!(doc, n_idx, accessors, views, new_buffers)
                  quantized_norm_accs << n_idx
                  norm_count += 1
                end
              end
            end

            if options.quantize_tangents?
              if t_idx = prim.attributes["TANGENT"]?
                if !quantized_tan_accs.includes?(t_idx) && quantize_tangent_accessor!(doc, t_idx, accessors, views, new_buffers)
                  quantized_tan_accs << t_idx
                  tan_count += 1
                end
              end
            end

            if options.quantize_uvs?
              prim.attributes.each do |attr_name, uv_idx|
                next unless attr_name.starts_with?("TEXCOORD_")
                next if quantized_uv_accs.includes?(uv_idx)
                if quantize_uv_accessor!(doc, uv_idx, accessors, views, new_buffers)
                  quantized_uv_accs << uv_idx
                  uv_count += 1
                end
              end
            end
          end
        end

        if pos_count + norm_count + tan_count + uv_count > 0
          doc.buffers = new_buffers
          ensure_quantization_extensions!(root)
          Prune.apply(doc)
        end

        bytes_after = GraphRefs.document_payload_bytes(doc)
        QuantizeReport.new(
          positions_quantized: pos_count,
          normals_quantized: norm_count,
          tangents_quantized: tan_count,
          uvs_quantized: uv_count,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          draco_primitives_skipped: draco_skipped
        )
      end

      private def self.quantize_positions!(
        doc : Document,
        root : Schema::Root,
        meshes : Array(Schema::Mesh),
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        new_buffers : Array(Bytes?),
        bits : Int32,
      ) : Int32
        nodes = root.nodes
        return 0 if nodes.nil? || nodes.empty?

        animated_nodes = Set(Int32).new
        (root.animations || [] of Schema::Animation).each do |anim|
          anim.channels.each do |ch|
            if nid = ch.target.node
              animated_nodes << nid
            end
          end
        end

        mesh_to_nodes = Hash(Int32, Array(Int32)).new
        nodes.each_with_index do |node, n_idx|
          if m_idx = node.mesh
            mesh_to_nodes[m_idx] ||= [] of Int32
            mesh_to_nodes[m_idx] << n_idx
          end
        end

        # Determine which meshes are eligible vs ineligible (also check shared POSITION accessors)
        pos_acc_meshes = Hash(Int32, Set(Int32)).new
        eligible_meshes = Set(Int32).new

        meshes.each_with_index do |mesh, m_idx|
          next if mesh.primitives.empty?
          has_morphs = mesh.primitives.any? { |p| (t = p.targets) && !t.empty? }
          next if has_morphs
          next if mesh.primitives.any? { |p| Schema::Extensions.draco_primitive?(p) || Schema::Extensions.gaussian_splat_primitive?(p) }

          n_list = mesh_to_nodes[m_idx]?
          next if n_list.nil? || n_list.empty?

          nodes_safe = n_list.all? do |n_idx|
            node = nodes[n_idx]
            node.skin.nil? &&
              node.weights.nil? &&
              ((ch = node.children).nil? || ch.empty?) &&
              !(node.extensions.try(&.has_key?("EXT_mesh_gpu_instancing")) == true) &&
              !animated_nodes.includes?(n_idx)
          end
          next unless nodes_safe

          all_float_pos = mesh.primitives.all? do |prim|
            if p_idx = prim.attributes["POSITION"]?
              if p_idx >= 0 && p_idx < accessors.size
                acc = accessors[p_idx]
                acc.component_type == AccessorView::FLOAT && acc.type == "VEC3" && acc.count > 0
              else
                false
              end
            else
              false
            end
          end
          next unless all_float_pos

          mesh.primitives.each do |prim|
            if p_idx = prim.attributes["POSITION"]?
              pos_acc_meshes[p_idx] ||= Set(Int32).new
              pos_acc_meshes[p_idx] << m_idx
            end
          end

          eligible_meshes << m_idx
        end

        # Exclude meshes whose POSITION accessors are shared across different meshes (e.g., anim vs static)
        meshes.each_with_index do |mesh, m_idx|
          mesh.primitives.each do |prim|
            if p_idx = prim.attributes["POSITION"]?
              used_by = pos_acc_meshes[p_idx]?
              if used_by && used_by.size > 1
                eligible_meshes.delete(m_idx)
              elsif !eligible_meshes.includes?(m_idx)
                # Ensure a POSITION accessor used by a non-eligible mesh disqualifies any other reference
                eligible_meshes.reject! { |em| meshes[em].primitives.any? { |ep| ep.attributes["POSITION"]? == p_idx } }
              end
            end
          end
        end

        return 0 if eligible_meshes.empty?

        q_max = (1_i32 << bits) - 1
        quantized_acc_count = 0

        eligible_meshes.each do |m_idx|
          mesh = meshes[m_idx]
          # Read all primitive positions and compute unified local AABB
          prim_positions = [] of {Int32, Array(Math::Vec3)}
          local_aabb = Math::AABB.empty
          valid_mesh = true

          seen_pos_accs = Set(Int32).new
          mesh.primitives.each do |prim|
            p_idx = prim.attributes["POSITION"]
            next if seen_pos_accs.includes?(p_idx)
            seen_pos_accs << p_idx

            view = doc.accessor_view(p_idx)
            unless view
              valid_mesh = false
              break
            end

            pts = Array(Math::Vec3).new(view.count)
            view.count.times do |i|
              v = view.read_vec3(i)
              unless v.x.finite? && v.y.finite? && v.z.finite?
                valid_mesh = false
                break
              end
              local_aabb = local_aabb.expand(v)
              pts << v
            end
            break unless valid_mesh
            prim_positions << {p_idx, pts}
          end

          next if !valid_mesh || local_aabb.empty?

          ext = local_aabb.size
          max_extent = {ext.x, ext.y, ext.z}.max
          next unless max_extent > 1e-9

          p_min = local_aabb.min
          scale = max_extent / q_max.to_f64
          inv_scale = q_max.to_f64 / max_extent

          prim_positions.each do |p_idx, pts|
            acc = accessors[p_idx]
            io = IO::Memory.new(pts.size * 8)
            min_qx = UInt16::MAX
            min_qy = UInt16::MAX
            min_qz = UInt16::MAX
            max_qx = 0_u16
            max_qy = 0_u16
            max_qz = 0_u16

            pts.each do |v|
              qx = ((v.x - p_min.x) * inv_scale).round.clamp(0.0, q_max.to_f64).to_u16
              qy = ((v.y - p_min.y) * inv_scale).round.clamp(0.0, q_max.to_f64).to_u16
              qz = ((v.z - p_min.z) * inv_scale).round.clamp(0.0, q_max.to_f64).to_u16

              min_qx = qx if qx < min_qx
              min_qy = qy if qy < min_qy
              min_qz = qz if qz < min_qz
              max_qx = qx if qx > max_qx
              max_qy = qy if qy > max_qy
              max_qz = qz if qz > max_qz

              io.write_bytes(qx, IO::ByteFormat::LittleEndian)
              io.write_bytes(qy, IO::ByteFormat::LittleEndian)
              io.write_bytes(qz, IO::ByteFormat::LittleEndian)
              io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
            end

            raw_slice = io.to_slice
            new_buf_idx = new_buffers.size
            new_buffers << raw_slice.as(Bytes?)
            views << Schema::BufferView.new(
              buffer: new_buf_idx,
              byte_offset: 0,
              byte_length: raw_slice.size,
              byte_stride: 8,
              target: AccessorView::ARRAY_BUFFER
            )

            acc.buffer_view = views.size - 1
            acc.byte_offset = 0
            acc.component_type = AccessorView::UNSIGNED_SHORT
            acc.type = "VEC3"
            acc.normalized = nil
            acc.sparse = nil
            acc.min = [min_qx.to_f64, min_qy.to_f64, min_qz.to_f64]
            acc.max = [max_qx.to_f64, max_qy.to_f64, max_qz.to_f64]
            quantized_acc_count += 1
          end

          # Bake T(p_min) * S(scale) into each node referencing this mesh
          (mesh_to_nodes[m_idx]? || [] of Int32).each do |n_idx|
            apply_dequant_transform_to_node!(nodes[n_idx], p_min, scale)
          end
        end

        quantized_acc_count
      end

      private def self.apply_dequant_transform_to_node!(node : Schema::Node, offset : Math::Vec3, scale : Float64) : Nil
        if mat_arr = node.matrix
          if mat_arr.size == 16
            mat = Math::Mat4.from_array(mat_arr)
            deq = Math::Mat4.from_trs(offset, Math::Quat.identity, Math::Vec3.new(scale, scale, scale))
            merged = mat * deq
            out_arr = Array(Float64).new(16)
            16.times { |i| out_arr << merged.m[i] }
            node.matrix = out_arr
            return
          end
        end

        t = if ta = node.translation
              Math::Vec3.new(ta[0], ta[1], ta[2])
            else
              Math::Vec3.new
            end
        r = if ra = node.rotation
              Math::Quat.new(ra[0], ra[1], ra[2], ra[3])
            else
              Math::Quat.identity
            end
        s = if sa = node.scale
              Math::Vec3.new(sa[0], sa[1], sa[2])
            else
              Math::Vec3.new(1.0, 1.0, 1.0)
            end

        scaled_offset = Math::Vec3.new(s.x * offset.x, s.y * offset.y, s.z * offset.z)
        rotated_offset = r.to_mat4.transform_direction(scaled_offset)

        node.translation = [t.x + rotated_offset.x, t.y + rotated_offset.y, t.z + rotated_offset.z]
        node.scale = [s.x * scale, s.y * scale, s.z * scale]
      end

      private def self.quantize_normal_accessor!(
        doc : Document,
        acc_idx : Int32,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        new_buffers : Array(Bytes?),
      ) : Bool
        return false if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        return false unless acc.component_type == AccessorView::FLOAT && acc.type == "VEC3" && acc.count > 0

        view = doc.accessor_view(acc_idx)
        return false unless view

        io = IO::Memory.new(view.count * 4)
        view.count.times do |i|
          v = view.read_vec3(i)
          len = v.length
          nv = len > 1e-6 ? (v * (1.0 / len)) : Math::Vec3.new(0.0, 1.0, 0.0)
          qx = quantize_snorm8(nv.x)
          qy = quantize_snorm8(nv.y)
          qz = quantize_snorm8(nv.z)
          io.write_byte(qx.to_u8!)
          io.write_byte(qy.to_u8!)
          io.write_byte(qz.to_u8!)
          io.write_byte(0_u8)
        end

        raw_slice = io.to_slice
        new_buf_idx = new_buffers.size
        new_buffers << raw_slice.as(Bytes?)
        views << Schema::BufferView.new(
          buffer: new_buf_idx,
          byte_offset: 0,
          byte_length: raw_slice.size,
          byte_stride: 4,
          target: AccessorView::ARRAY_BUFFER
        )

        acc.buffer_view = views.size - 1
        acc.byte_offset = 0
        acc.component_type = AccessorView::BYTE
        acc.type = "VEC3"
        acc.normalized = true
        acc.min = nil
        acc.max = nil
        acc.sparse = nil
        true
      end

      private def self.quantize_tangent_accessor!(
        doc : Document,
        acc_idx : Int32,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        new_buffers : Array(Bytes?),
      ) : Bool
        return false if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        return false unless acc.component_type == AccessorView::FLOAT && acc.type == "VEC4" && acc.count > 0

        view = doc.accessor_view(acc_idx)
        return false unless view

        io = IO::Memory.new(view.count * 4)
        view.count.times do |i|
          v = view.read_vec4(i)
          xyz = Math::Vec3.new(v.x, v.y, v.z)
          len = xyz.length
          nxyz = len > 1e-6 ? (xyz * (1.0 / len)) : Math::Vec3.new(1.0, 0.0, 0.0)
          qx = quantize_snorm8(nxyz.x)
          qy = quantize_snorm8(nxyz.y)
          qz = quantize_snorm8(nxyz.z)
          qw = v.w < 0.0 ? -127_i8 : 127_i8
          io.write_byte(qx.to_u8!)
          io.write_byte(qy.to_u8!)
          io.write_byte(qz.to_u8!)
          io.write_byte(qw.to_u8!)
        end

        raw_slice = io.to_slice
        new_buf_idx = new_buffers.size
        new_buffers << raw_slice.as(Bytes?)
        views << Schema::BufferView.new(
          buffer: new_buf_idx,
          byte_offset: 0,
          byte_length: raw_slice.size,
          byte_stride: 4,
          target: AccessorView::ARRAY_BUFFER
        )

        acc.buffer_view = views.size - 1
        acc.byte_offset = 0
        acc.component_type = AccessorView::BYTE
        acc.type = "VEC4"
        acc.normalized = true
        acc.min = nil
        acc.max = nil
        acc.sparse = nil
        true
      end

      private def self.quantize_uv_accessor!(
        doc : Document,
        acc_idx : Int32,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        new_buffers : Array(Bytes?),
      ) : Bool
        return false if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        return false unless acc.component_type == AccessorView::FLOAT && acc.type == "VEC2" && acc.count > 0

        view = doc.accessor_view(acc_idx)
        return false unless view

        uvs = Array(Math::Vec2).new(view.count)
        view.count.times do |i|
          uv = view.read_vec2(i)
          return false unless uv.x.finite? && uv.y.finite?
          return false if uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0
          uvs << uv
        end

        io = IO::Memory.new(uvs.size * 4)
        uvs.each do |uv|
          qu = (uv.x * 65535.0).round.clamp(0.0, 65535.0).to_u16
          qv = (uv.y * 65535.0).round.clamp(0.0, 65535.0).to_u16
          io.write_bytes(qu, IO::ByteFormat::LittleEndian)
          io.write_bytes(qv, IO::ByteFormat::LittleEndian)
        end

        raw_slice = io.to_slice
        new_buf_idx = new_buffers.size
        new_buffers << raw_slice.as(Bytes?)
        views << Schema::BufferView.new(
          buffer: new_buf_idx,
          byte_offset: 0,
          byte_length: raw_slice.size,
          byte_stride: 4,
          target: AccessorView::ARRAY_BUFFER
        )

        acc.buffer_view = views.size - 1
        acc.byte_offset = 0
        acc.component_type = AccessorView::UNSIGNED_SHORT
        acc.type = "VEC2"
        acc.normalized = true
        acc.min = nil
        acc.max = nil
        acc.sparse = nil
        true
      end

      private def self.quantize_snorm8(val : Float64) : Int8
        (val.clamp(-1.0, 1.0) * 127.0).round.clamp(-127.0, 127.0).to_i8
      end

      private def self.ensure_quantization_extensions!(root : Schema::Root) : Nil
        used = root.extensions_used ||= [] of String
        used << "KHR_mesh_quantization" unless used.includes?("KHR_mesh_quantization")
        req = root.extensions_required ||= [] of String
        req << "KHR_mesh_quantization" unless req.includes?("KHR_mesh_quantization")
      end
    end
  end
end
