require "json"

module Facet
  module Transforms
    struct CompressOptions
      getter? quantize : Bool
      getter position_bits : Int32
      getter? quantize_positions : Bool
      getter level : Int32
      getter? filter_oct : Bool
      getter? reorder : Bool
      getter? filter_exp : Bool
      getter exp_bits : Int32
      getter? compress_animations : Bool
      getter quat_bits : Int32

      def initialize(
        @quantize : Bool = true,
        @position_bits : Int32 = 14,
        @quantize_positions : Bool = true,
        @level : Int32 = 3,
        @filter_oct : Bool = true,
        @reorder : Bool = true,
        @filter_exp : Bool = false,
        @exp_bits : Int32 = 15,
        @compress_animations : Bool = false,
        @quat_bits : Int32 = 12,
      )
      end
    end

    struct CompressReport
      include JSON::Serializable

      getter views_compressed : Int32
      getter animation_views_compressed : Int32
      getter quantize : QuantizeReport?
      getter geometry_bytes_before : Int64
      getter geometry_bytes_after : Int64
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter draco_primitives_skipped : Int32

      def initialize(
        @views_compressed : Int32,
        @quantize : QuantizeReport?,
        @geometry_bytes_before : Int64,
        @geometry_bytes_after : Int64,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @draco_primitives_skipped : Int32 = 0,
        @animation_views_compressed : Int32 = 0,
      )
      end
    end

    module MeshoptCompress
      def self.apply(doc : Document, options : CompressOptions = CompressOptions.new) : CompressReport
        if options.level < 0 || options.level > 3
          raise ValidationError.new("Meshopt compression level must be in range 0..3 (got #{options.level})")
        end
        if options.position_bits < 10 || options.position_bits > 16
          raise ValidationError.new("Position quantization bits must be in range 10..16 (got #{options.position_bits})")
        end
        if options.exp_bits < 1 || options.exp_bits > 24
          raise ValidationError.new("Exponential filter bits must be in range 1..24 (got #{options.exp_bits})")
        end
        if options.quat_bits < 4 || options.quat_bits > 16
          raise ValidationError.new("Quaternion filter bits must be in range 4..16 (got #{options.quat_bits})")
        end

        Prune.apply(doc)
        Reorder.apply(doc) if options.reorder?

        geom_before = DocumentMetrics.geometry_bytes(doc)
        bytes_before = GraphRefs.document_payload_bytes(doc)

        quant_rep : QuantizeReport? = nil
        if options.quantize?
          quant_rep = Quantize.apply(
            doc,
            QuantizeOptions.new(
              position_bits: options.position_bits,
              quantize_positions: options.quantize_positions?
            )
          )
        end

        root = doc.root
        meshes = root.meshes
        animations = root.animations
        accessors = root.accessors
        views = root.buffer_views
        has_meshes = !(meshes.nil? || meshes.empty?)
        has_anims = options.compress_animations? && !(animations.nil? || animations.empty?)
        if (!has_meshes && !has_anims) || accessors.nil? || accessors.empty? || views.nil?
          return CompressReport.new(
            views_compressed: 0,
            quantize: quant_rep,
            geometry_bytes_before: geom_before,
            geometry_bytes_after: DocumentMetrics.geometry_bytes(doc),
            bytes_before: bytes_before,
            bytes_after: GraphRefs.document_payload_bytes(doc)
          )
        end

        # Collect unique vertex attribute accessors and index accessors (with mode consistency check)
        vert_attr_names = Hash(Int32, String).new
        index_modes = Hash(Int32, String).new
        draco_skipped = 0

        if meshes
          meshes.each do |mesh|
            mesh.primitives.each do |prim|
              if Schema::Extensions.draco_primitive?(prim)
                draco_skipped += 1
                next
              end
              next if Schema::Extensions.gaussian_splat_primitive?(prim)
              prim.attributes.each do |attr_name, acc_idx|
                vert_attr_names[acc_idx] ||= attr_name
              end
              if idx_acc = prim.indices
                is_tri_list = (prim.mode.nil? || prim.mode == 4)
                if existing = index_modes[idx_acc]?
                  index_modes[idx_acc] = "INDICES" unless existing == "TRIANGLES" && is_tri_list
                else
                  index_modes[idx_acc] = is_tri_list ? "TRIANGLES" : "INDICES"
                end
              end
            end
          end
        end

        # Any accessor used by morph targets stays untouched if not safe, or compress vertex attributes
        new_buffers = doc.buffers.dup
        views_compressed = 0
        animation_views_compressed = 0

        vert_attr_names.each do |acc_idx, attr_name|
          next if acc_idx < 0 || acc_idx >= accessors.size
          acc = accessors[acc_idx]
          next unless acc.sparse.nil? && acc.count > 0
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          old_bv = views[bv_idx]
          next if Schema::Extensions.meshopt_view?(old_bv)

          comp_count = begin
            AccessorView.type_component_count(acc.type)
          rescue ParseError
            next
          end
          elem_size = AccessorView.component_byte_size(acc.component_type) * comp_count
          stride = (elem_size + 3) & ~3
          next unless stride >= 4 && stride <= 256 && (stride % 4) == 0

          filter_name : String? = nil
          raw_bytes : Bytes? = nil
          exp_minmax : {Array(Float64), Array(Float64)}? = nil

          if options.filter_oct? &&
             (attr_name == "NORMAL" || attr_name == "TANGENT") &&
             acc.component_type == AccessorView::BYTE &&
             acc.normalized == true &&
             stride == 4
            if aview = doc.accessor_view(acc_idx)
              floats = Array(Float32).new(acc.count * 4)
              if acc.type == "VEC3"
                acc.count.times do |i|
                  v = aview.read_vec3(i)
                  floats << v.x.to_f32 << v.y.to_f32 << v.z.to_f32 << 0.0_f32
                end
              elsif acc.type == "VEC4"
                acc.count.times do |i|
                  v = aview.read_vec4(i)
                  floats << v.x.to_f32 << v.y.to_f32 << v.z.to_f32 << (v.w < 0.0 ? -1.0_f32 : 1.0_f32)
                end
              end
              if floats.size == acc.count * 4
                oct_buf = Bytes.new(acc.count * 4)
                LibMeshopt.meshopt_encodeFilterOct(
                  oct_buf.to_unsafe.as(Void*),
                  LibC::SizeT.new(acc.count),
                  LibC::SizeT.new(4),
                  8_i32,
                  floats.to_unsafe
                )
                raw_bytes = oct_buf
                filter_name = "OCTAHEDRAL"
              end
            end
          end

          if raw_bytes.nil? &&
             options.filter_exp? &&
             acc.component_type == AccessorView::FLOAT &&
             stride == comp_count * 4
            if floats = read_finite_floats(doc, acc_idx, acc.count, comp_count)
              mode = comp_count == 1 ? LibMeshopt::MeshoptEncodeExpMode::SharedComponent : LibMeshopt::MeshoptEncodeExpMode::SharedVector
              exp_buf = Bytes.new(acc.count.to_i64 * stride.to_i64)
              LibMeshopt.meshopt_encodeFilterExp(
                exp_buf.to_unsafe.as(Void*),
                LibC::SizeT.new(acc.count),
                LibC::SizeT.new(stride),
                options.exp_bits.to_i32,
                floats.to_unsafe,
                mode
              )
              if attr_name == "POSITION" || !acc.min.nil? || !acc.max.nil?
                exp_minmax = decoded_exp_minmax(exp_buf, acc.count, comp_count, stride)
              end
              raw_bytes = exp_buf
              filter_name = "EXPONENTIAL"
            end
          end

          unless raw_bytes
            raw_bytes = extract_tight_vertex_bytes(doc, old_bv, acc, elem_size, stride)
          end
          next unless raw_bytes

          bound = LibMeshopt.meshopt_encodeVertexBufferBound(LibC::SizeT.new(acc.count), LibC::SizeT.new(stride))
          comp_buf = Bytes.new(bound.to_i64)
          comp_size = LibMeshopt.meshopt_encodeVertexBufferLevel(
            comp_buf.to_unsafe,
            bound,
            raw_bytes.to_unsafe.as(Void*),
            LibC::SizeT.new(acc.count),
            LibC::SizeT.new(stride),
            options.level.to_i32,
            -1_i32
          ).to_i64

          next unless comp_size > 0 && comp_size < raw_bytes.size.to_i64

          comp_slice = comp_buf[0, comp_size.to_i32]
          new_buf_idx = new_buffers.size
          new_buffers << comp_slice.as(Bytes?)

          m_ext = Schema::Extensions::MeshoptCompression.new(
            buffer: new_buf_idx,
            byte_offset: 0,
            byte_length: comp_size.to_i32,
            byte_stride: stride,
            count: acc.count,
            mode: "ATTRIBUTES",
            filter: filter_name
          )

          bv = Schema::BufferView.new(
            buffer: 1,
            byte_offset: 0,
            byte_length: raw_bytes.size,
            byte_stride: stride,
            target: AccessorView::ARRAY_BUFFER
          )
          Schema::Extensions.set_meshopt!(bv, m_ext)
          views << bv
          acc.buffer_view = views.size - 1
          acc.byte_offset = 0
          if mm = exp_minmax
            acc.min = mm[0]
            acc.max = mm[1]
          elsif filter_name
            acc.min = nil
            acc.max = nil
          end
          views_compressed += 1
        end

        index_modes.each do |acc_idx, raw_mode|
          next if acc_idx < 0 || acc_idx >= accessors.size
          acc = accessors[acc_idx]
          next unless acc.sparse.nil? && acc.count > 0 && acc.type == "SCALAR"
          next unless acc.component_type == AccessorView::UNSIGNED_SHORT || acc.component_type == AccessorView::UNSIGNED_INT
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          old_bv = views[bv_idx]
          next if Schema::Extensions.meshopt_view?(old_bv)

          aview = doc.accessor_view(acc_idx)
          next unless aview

          idx_stride = acc.component_type == AccessorView::UNSIGNED_SHORT ? 2 : 4
          indices = Array(UInt32).new(acc.count)
          max_v = 0_u32
          acc.count.times do |i|
            v = aview.read_index(i)
            indices << v
            max_v = v if v > max_v
          end

          mode = (raw_mode == "TRIANGLES" && (acc.count % 3) == 0) ? "TRIANGLES" : "INDICES"
          comp_buf : Bytes
          comp_size : Int64

          if mode == "TRIANGLES"
            bound = LibMeshopt.meshopt_encodeIndexBufferBound(LibC::SizeT.new(acc.count), LibC::SizeT.new(max_v.to_i64 + 1_i64))
            comp_buf = Bytes.new(bound.to_i64)
            comp_size = LibMeshopt.meshopt_encodeIndexBuffer(
              comp_buf.to_unsafe,
              bound,
              indices.to_unsafe,
              LibC::SizeT.new(acc.count)
            ).to_i64
          else
            bound = LibMeshopt.meshopt_encodeIndexSequenceBound(LibC::SizeT.new(acc.count), LibC::SizeT.new(max_v.to_i64 + 1_i64))
            comp_buf = Bytes.new(bound.to_i64)
            comp_size = LibMeshopt.meshopt_encodeIndexSequence(
              comp_buf.to_unsafe,
              bound,
              indices.to_unsafe,
              LibC::SizeT.new(acc.count)
            ).to_i64
          end

          raw_byte_len = acc.count * idx_stride
          next unless comp_size > 0 && comp_size < raw_byte_len.to_i64

          comp_slice = comp_buf[0, comp_size.to_i32]
          new_buf_idx = new_buffers.size
          new_buffers << comp_slice.as(Bytes?)

          m_ext = Schema::Extensions::MeshoptCompression.new(
            buffer: new_buf_idx,
            byte_offset: 0,
            byte_length: comp_size.to_i32,
            byte_stride: idx_stride,
            count: acc.count,
            mode: mode
          )

          bv = Schema::BufferView.new(
            buffer: 1,
            byte_offset: 0,
            byte_length: raw_byte_len,
            target: AccessorView::ELEMENT_ARRAY_BUFFER
          )
          Schema::Extensions.set_meshopt!(bv, m_ext)
          views << bv
          acc.buffer_view = views.size - 1
          acc.byte_offset = 0
          views_compressed += 1
        end

        if options.compress_animations? && animations && !animations.empty?
          anim_comp = compress_animation_accessors!(
            doc, root, animations, accessors, views, new_buffers, options
          )
          animation_views_compressed += anim_comp
          views_compressed += anim_comp
        end

        if views_compressed > 0
          doc.buffers = new_buffers
          Schema::Extensions.ensure_extension_used!(root, Schema::Extensions::EXT_MESHOPT, required: true)
          Prune.apply(doc)
        end

        CompressReport.new(
          views_compressed: views_compressed,
          quantize: quant_rep,
          geometry_bytes_before: geom_before,
          geometry_bytes_after: DocumentMetrics.geometry_bytes(doc),
          bytes_before: bytes_before,
          bytes_after: GraphRefs.document_payload_bytes(doc),
          draco_primitives_skipped: draco_skipped,
          animation_views_compressed: animation_views_compressed
        )
      end

      private def self.compress_animation_accessors!(
        doc : Document,
        root : Schema::Root,
        animations : Array(Schema::Animation),
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        new_buffers : Array(Bytes?),
        options : CompressOptions,
      ) : Int32
        protected_accs = Set(Int32).new
        (root.meshes || [] of Schema::Mesh).each do |mesh|
          mesh.primitives.each do |prim|
            prim.attributes.each_value { |id| protected_accs << id }
            if idx_id = prim.indices
              protected_accs << idx_id
            end
            if targets = prim.targets
              targets.each do |tmap|
                tmap.each_value { |id| protected_accs << id }
              end
            end
          end
        end
        (root.skins || [] of Schema::Skin).each do |skin|
          if ibm = skin.inverse_bind_matrices
            protected_accs << ibm
          end
        end

        anim_acc_roles = Hash(Int32, Set(String)).new
        cubic_spline_accs = Set(Int32).new

        animations.each do |anim|
          sampler_paths = Hash(Int32, Set(String)).new
          anim.channels.each do |ch|
            s_idx = ch.sampler
            next if s_idx < 0 || s_idx >= anim.samplers.size
            sampler_paths[s_idx] ||= Set(String).new
            sampler_paths[s_idx] << ch.target.path
          end

          sampler_paths.each do |s_idx, paths|
            smp = anim.samplers[s_idx]
            anim_acc_roles[smp.input] ||= Set(String).new
            anim_acc_roles[smp.input] << "input"

            anim_acc_roles[smp.output] ||= Set(String).new
            paths.each { |p| anim_acc_roles[smp.output] << p }
            if smp.interpolation == "CUBICSPLINE"
              cubic_spline_accs << smp.output
            end
          end
        end

        compressed = 0
        anim_acc_roles.each do |acc_idx, roles|
          next if protected_accs.includes?(acc_idx)
          next unless roles.size == 1
          next if acc_idx < 0 || acc_idx >= accessors.size
          acc = accessors[acc_idx]
          next unless acc.sparse.nil? && acc.count > 0 && acc.component_type == AccessorView::FLOAT
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          old_bv = views[bv_idx]
          next if Schema::Extensions.meshopt_view?(old_bv)

          role = roles.first
          if role == "rotation" && acc.type == "VEC4" && !cubic_spline_accs.includes?(acc_idx)
            floats = read_finite_floats(doc, acc_idx, acc.count, 4)
            next unless floats

            acc.count.times do |i|
              base = i * 4
              x = floats[base].to_f64
              y = floats[base + 1].to_f64
              z = floats[base + 2].to_f64
              w = floats[base + 3].to_f64
              len = ::Math.sqrt(x * x + y * y + z * z + w * w)
              if len > 1e-12
                inv = 1.0 / len
                floats[base] = (x * inv).to_f32
                floats[base + 1] = (y * inv).to_f32
                floats[base + 2] = (z * inv).to_f32
                floats[base + 3] = (w * inv).to_f32
              else
                floats[base] = 0.0_f32
                floats[base + 1] = 0.0_f32
                floats[base + 2] = 0.0_f32
                floats[base + 3] = 1.0_f32
              end
            end

            stride = 8
            raw_len = acc.count.to_i64 * stride.to_i64
            orig_raw_bytes = acc.count.to_i64 * 16_i64
            quat_buf = Bytes.new(raw_len)
            LibMeshopt.meshopt_encodeFilterQuat(
              quat_buf.to_unsafe.as(Void*),
              LibC::SizeT.new(acc.count),
              LibC::SizeT.new(stride),
              options.quat_bits.to_i32,
              floats.to_unsafe
            )

            bound = LibMeshopt.meshopt_encodeVertexBufferBound(LibC::SizeT.new(acc.count), LibC::SizeT.new(stride))
            comp_buf = Bytes.new(bound.to_i64)
            comp_size = LibMeshopt.meshopt_encodeVertexBufferLevel(
              comp_buf.to_unsafe,
              bound,
              quat_buf.to_unsafe.as(Void*),
              LibC::SizeT.new(acc.count),
              LibC::SizeT.new(stride),
              options.level.to_i32,
              -1_i32
            ).to_i64

            next unless comp_size > 0 && comp_size < orig_raw_bytes

            comp_slice = comp_buf[0, comp_size.to_i32]
            new_buf_idx = new_buffers.size
            new_buffers << comp_slice.as(Bytes?)

            m_ext = Schema::Extensions::MeshoptCompression.new(
              buffer: new_buf_idx,
              byte_offset: 0,
              byte_length: comp_size.to_i32,
              byte_stride: stride,
              count: acc.count,
              mode: "ATTRIBUTES",
              filter: "QUATERNION"
            )

            bv = Schema::BufferView.new(
              buffer: 1,
              byte_offset: 0,
              byte_length: raw_len.to_i32,
              byte_stride: nil,
              target: nil
            )
            Schema::Extensions.set_meshopt!(bv, m_ext)
            views << bv
            acc.buffer_view = views.size - 1
            acc.byte_offset = 0
            acc.component_type = AccessorView::SHORT
            acc.normalized = true
            acc.min = nil
            acc.max = nil
            compressed += 1
          elsif role == "input" || role == "translation" || role == "scale" || role == "weights" || role == "rotation"
            comp_count = begin
              AccessorView.type_component_count(acc.type)
            rescue ParseError
              next
            end
            next unless comp_count == 1 || comp_count == 3 || comp_count == 4

            floats = read_finite_floats(doc, acc_idx, acc.count, comp_count)
            next unless floats

            stride = comp_count * 4
            raw_len = acc.count.to_i64 * stride.to_i64
            mode = (comp_count == 1 || role == "input" || role == "weights") ? LibMeshopt::MeshoptEncodeExpMode::SharedComponent : LibMeshopt::MeshoptEncodeExpMode::SharedVector
            exp_buf = Bytes.new(raw_len)
            LibMeshopt.meshopt_encodeFilterExp(
              exp_buf.to_unsafe.as(Void*),
              LibC::SizeT.new(acc.count),
              LibC::SizeT.new(stride),
              options.exp_bits.to_i32,
              floats.to_unsafe,
              mode
            )

            bound = LibMeshopt.meshopt_encodeVertexBufferBound(LibC::SizeT.new(acc.count), LibC::SizeT.new(stride))
            comp_buf = Bytes.new(bound.to_i64)
            comp_size = LibMeshopt.meshopt_encodeVertexBufferLevel(
              comp_buf.to_unsafe,
              bound,
              exp_buf.to_unsafe.as(Void*),
              LibC::SizeT.new(acc.count),
              LibC::SizeT.new(stride),
              options.level.to_i32,
              -1_i32
            ).to_i64

            next unless comp_size > 0 && comp_size < raw_len

            exp_minmax = if role == "input" || !acc.min.nil? || !acc.max.nil?
                           decoded_exp_minmax(exp_buf, acc.count, comp_count, stride)
                         end

            comp_slice = comp_buf[0, comp_size.to_i32]
            new_buf_idx = new_buffers.size
            new_buffers << comp_slice.as(Bytes?)

            m_ext = Schema::Extensions::MeshoptCompression.new(
              buffer: new_buf_idx,
              byte_offset: 0,
              byte_length: comp_size.to_i32,
              byte_stride: stride,
              count: acc.count,
              mode: "ATTRIBUTES",
              filter: "EXPONENTIAL"
            )

            bv = Schema::BufferView.new(
              buffer: 1,
              byte_offset: 0,
              byte_length: raw_len.to_i32,
              byte_stride: nil,
              target: nil
            )
            Schema::Extensions.set_meshopt!(bv, m_ext)
            views << bv
            acc.buffer_view = views.size - 1
            acc.byte_offset = 0
            if mm = exp_minmax
              acc.min = mm[0]
              acc.max = mm[1]
            end
            compressed += 1
          end
        end

        compressed
      end

      private def self.read_finite_floats(doc : Document, acc_idx : Int32, count : Int32, comp_count : Int32) : Array(Float32)?
        aview = doc.accessor_view(acc_idx)
        return unless aview
        floats = Array(Float32).new(count * comp_count)
        count.times do |i|
          comp_count.times do |c|
            val = aview.read_raw_component(i, c).to_f32
            return unless val.finite?
            floats << val
          end
        end
        floats
      end

      private def self.decoded_exp_minmax(exp_buf : Bytes, count : Int32, comp_count : Int32, stride : Int32) : {Array(Float64), Array(Float64)}
        scratch = Bytes.new(exp_buf.size)
        exp_buf.copy_to(scratch)
        LibMeshopt.meshopt_decodeFilterExp(scratch.to_unsafe.as(Void*), LibC::SizeT.new(count), LibC::SizeT.new(stride))

        mins = Array(Float64).new(comp_count, Float64::INFINITY)
        maxs = Array(Float64).new(comp_count, -Float64::INFINITY)
        count.times do |i|
          base = i * stride
          comp_count.times do |c|
            v = IO::ByteFormat::LittleEndian.decode(Float32, scratch[base + c * 4, 4]).to_f64
            mins[c] = v if v < mins[c]
            maxs[c] = v if v > maxs[c]
          end
        end
        {mins, maxs}
      end

      private def self.extract_tight_vertex_bytes(
        doc : Document,
        old_bv : Schema::BufferView,
        acc : Schema::Accessor,
        elem_size : Int32,
        stride : Int32,
      ) : Bytes?
        bv_idx = acc.buffer_view
        return unless bv_idx
        old_bytes = doc.buffer_view_bytes(bv_idx)
        return unless old_bytes

        src_stride = old_bv.byte_stride || elem_size
        src_off = acc.byte_offset || 0
        needed = src_off.to_i64 + (acc.count.to_i64 - 1_i64) * src_stride.to_i64 + elem_size.to_i64
        return if src_off < 0 || needed > old_bytes.size.to_i64

        dest = Bytes.new(acc.count.to_i64 * stride.to_i64)
        copy_len = {elem_size, stride}.min
        acc.count.times do |i|
          s = src_off + i * src_stride
          d = i * stride
          old_bytes[s, copy_len].copy_to(dest[d, copy_len])
        end
        dest
      end
    end
  end
end
