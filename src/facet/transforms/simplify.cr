require "json"

module Facet
  module Transforms
    struct SimplifyOptions
      getter ratio : Float64
      getter error : Float64
      getter? lock_border : Bool
      getter? vcache : Bool
      getter? weld : Bool

      def initialize(
        @ratio : Float64 = 0.5,
        @error : Float64 = 0.01,
        @lock_border : Bool = false,
        @vcache : Bool = true,
        @weld : Bool = true,
      )
      end
    end

    struct SimplifyReport
      include JSON::Serializable

      getter primitives_processed : Int32
      getter primitives_simplified : Int32
      getter triangles_before : Int64
      getter triangles_after : Int64
      getter vertices_before : Int64
      getter vertices_after : Int64
      getter max_error : Float64
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @primitives_processed : Int32,
        @primitives_simplified : Int32,
        @triangles_before : Int64,
        @triangles_after : Int64,
        @vertices_before : Int64,
        @vertices_after : Int64,
        @max_error : Float64,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Simplify
      def self.apply(doc : Document, options : SimplifyOptions = SimplifyOptions.new) : SimplifyReport
        if options.ratio <= 0.0 || options.ratio > 1.0 || !options.ratio.finite?
          raise ValidationError.new("Simplify ratio must be in (0.0, 1.0] (got #{options.ratio})")
        end
        if options.error < 0.0 || !options.error.finite?
          raise ValidationError.new("Simplify error must be >= 0.0 (got #{options.error})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)
        before_insp = Inspector.inspect(doc)

        if options.weld?
          Weld.apply(doc)
        end

        meshes = root.meshes
        accessors = root.accessors
        views = root.buffer_views
        if meshes.nil? || accessors.nil? || views.nil? || meshes.empty?
          return SimplifyReport.new(
            0, 0,
            before_insp.triangles, before_insp.triangles,
            before_insp.vertices, before_insp.vertices,
            0.0, bytes_before, bytes_before
          )
        end

        primitives_processed = 0
        primitives_simplified = 0
        max_error = 0.0
        mutated = false

        meshes.each do |mesh|
          mesh.primitives.each do |prim|
            next unless prim.mode.nil? || prim.mode == 4
            next if (targets = prim.targets) && !targets.empty?
            next if prim.extensions.try(&.has_key?("KHR_draco_mesh_compression"))

            pos_idx = prim.attributes["POSITION"]?
            next unless pos_idx && pos_idx >= 0 && pos_idx < accessors.size
            pos_acc = accessors[pos_idx]
            next unless pos_acc.type == "VEC3" && pos_acc.component_type == AccessorView::FLOAT && pos_acc.count > 0
            next if pos_acc.sparse

            vcount = pos_acc.count
            pos_view = doc.accessor_view(pos_idx)
            next unless pos_view

            # Read indices (or generate 0...vcount for unindexed primitives)
            raw_indices = if idx_id = prim.indices
                            idx_view = doc.accessor_view(idx_id)
                            next unless idx_view
                            Slice(UInt32).new(idx_view.count) { |i| idx_view.read_index(i) }
                          else
                            Slice(UInt32).new(vcount, &.to_u32)
                          end

            icount = raw_indices.size
            next if icount < 3
            next if raw_indices.any? { |idx| idx >= vcount.to_u32 }

            attr_names = prim.attributes.keys.sort!
            attrs_ok = attr_names.all? do |name|
              a_id = prim.attributes[name]
              next false if a_id < 0 || a_id >= accessors.size
              acc = accessors[a_id]
              next false if acc.sparse || acc.count != vcount
              bv = acc.buffer_view
              !bv.nil? && bv >= 0 && bv < views.size && !doc.buffer_view_bytes(bv).nil?
            end
            next unless attrs_ok

            primitives_processed += 1

            pos_floats = Slice(Float32).new(vcount * 3)
            vcount.times do |v|
              p = pos_view.read_vec3(v)
              pos_floats[v * 3] = p.x.to_f32
              pos_floats[v * 3 + 1] = p.y.to_f32
              pos_floats[v * 3 + 2] = p.z.to_f32
            end

            active_idx = raw_indices
            if options.ratio < 1.0
              target_icount = ::Math.max(3, ((icount * options.ratio).to_i // 3) * 3)
              if target_icount < icount
                dst_idx = Slice(UInt32).new(icount)
                res_err = 0.0_f32
                flags = options.lock_border? ? LibMeshopt::SIMPLIFY_LOCK_BORDER : 0_u32
                new_icount = LibMeshopt.meshopt_simplify(
                  dst_idx.to_unsafe,
                  raw_indices.to_unsafe,
                  icount.to_u64,
                  pos_floats.to_unsafe,
                  vcount.to_u64,
                  12_u64,
                  target_icount.to_u64,
                  options.error.to_f32,
                  flags,
                  pointerof(res_err)
                ).to_i32

                if new_icount >= 3 && new_icount < icount
                  active_idx = dst_idx[0, new_icount]
                  primitives_simplified += 1
                  err_f64 = res_err.to_f64
                  max_error = err_f64 if err_f64.finite? && err_f64 > max_error
                end
              end
            end

            active_icount = active_idx.size
            if options.vcache?
              vcache_idx = Slice(UInt32).new(active_icount)
              LibMeshopt.meshopt_optimizeVertexCache(
                vcache_idx.to_unsafe,
                active_idx.to_unsafe,
                active_icount.to_u64,
                vcount.to_u64
              )

              overdraw_idx = Slice(UInt32).new(active_icount)
              LibMeshopt.meshopt_optimizeOverdraw(
                overdraw_idx.to_unsafe,
                vcache_idx.to_unsafe,
                active_icount.to_u64,
                pos_floats.to_unsafe,
                vcount.to_u64,
                12_u64,
                1.05_f32
              )
              active_idx = overdraw_idx
            end

            remap = Slice(UInt32).new(vcount)
            unique_verts = LibMeshopt.meshopt_optimizeVertexFetchRemap(
              remap.to_unsafe,
              active_idx.to_unsafe,
              active_icount.to_u64,
              vcount.to_u64
            ).to_i32
            next if unique_verts <= 0 || unique_verts > vcount

            # Remap all attributes into new tightly-packed buffers
            attr_names.each do |attr_name|
              acc_id = prim.attributes[attr_name]
              acc = accessors[acc_id]
              bv_idx = acc.buffer_view || raise ParseError.new("Missing bufferView for accessor #{acc_id}")
              bv = views[bv_idx]
              src_bytes = doc.buffer_view_bytes(bv_idx) || raise ParseError.new("Missing bufferView bytes for bufferView #{bv_idx}")

              comp_size = AccessorView.component_byte_size(acc.component_type)
              comp_count = AccessorView.type_component_count(acc.type)
              elem_size = comp_size * comp_count
              stride = bv.byte_stride || elem_size
              src_off = acc.byte_offset || 0

              src_packed = if stride == elem_size
                             src_bytes[src_off, vcount * elem_size]
                           else
                             tmp = Bytes.new(vcount * elem_size)
                             vcount.times do |i|
                               src_bytes[src_off + i * stride, elem_size].copy_to(tmp[i * elem_size, elem_size])
                             end
                             tmp
                           end

              dst_packed = Bytes.new(unique_verts * elem_size)
              LibMeshopt.meshopt_remapVertexBuffer(
                dst_packed.to_unsafe.as(Void*),
                src_packed.to_unsafe.as(Void*),
                vcount.to_u64,
                elem_size.to_u64,
                remap.to_unsafe
              )

              new_min : Array(Float64)? = nil
              new_max : Array(Float64)? = nil
              if attr_name == "POSITION" || (!acc.min.nil? && !acc.max.nil?)
                new_min, new_max = compute_min_max(dst_packed, unique_verts, acc.component_type, comp_count, acc.normalized == true)
              end

              buf_idx = doc.buffers.size
              doc.buffers << dst_packed.as(Bytes?)
              views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: dst_packed.size, target: 34962)
              accessors << Schema::Accessor.new(
                buffer_view: views.size - 1,
                byte_offset: 0,
                component_type: acc.component_type,
                normalized: acc.normalized,
                count: unique_verts,
                type: acc.type,
                min: new_min,
                max: new_max,
                name: acc.name,
                extensions: acc.extensions,
                extras: acc.extras
              )
              prim.attributes[attr_name] = accessors.size - 1
            end

            remapped_idx = Slice(UInt32).new(active_icount)
            LibMeshopt.meshopt_remapIndexBuffer(
              remapped_idx.to_unsafe,
              active_idx.to_unsafe,
              active_icount.to_u64,
              remap.to_unsafe
            )

            idx_comp_type = unique_verts <= 65534 ? AccessorView::UNSIGNED_SHORT : AccessorView::UNSIGNED_INT
            idx_elem_size = idx_comp_type == AccessorView::UNSIGNED_SHORT ? 2 : 4
            idx_bytes = Bytes.new(active_icount * idx_elem_size)

            if idx_comp_type == AccessorView::UNSIGNED_SHORT
              active_icount.times do |i|
                IO::ByteFormat::LittleEndian.encode(remapped_idx[i].to_u16, idx_bytes[i * 2, 2])
              end
            else
              active_icount.times do |i|
                IO::ByteFormat::LittleEndian.encode(remapped_idx[i], idx_bytes[i * 4, 4])
              end
            end

            idx_buf = doc.buffers.size
            doc.buffers << idx_bytes.as(Bytes?)
            views << Schema::BufferView.new(buffer: idx_buf, byte_offset: 0, byte_length: idx_bytes.size, target: 34963)
            accessors << Schema::Accessor.new(
              buffer_view: views.size - 1,
              byte_offset: 0,
              component_type: idx_comp_type,
              count: active_icount,
              type: "SCALAR"
            )
            prim.indices = accessors.size - 1
            mutated = true
          end
        end

        if mutated
          Prune.apply(doc)
        end
        after_insp = Inspector.inspect(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        SimplifyReport.new(
          primitives_processed: primitives_processed,
          primitives_simplified: primitives_simplified,
          triangles_before: before_insp.triangles,
          triangles_after: after_insp.triangles,
          vertices_before: before_insp.vertices,
          vertices_after: after_insp.vertices,
          max_error: max_error.round(6),
          bytes_before: bytes_before,
          bytes_after: bytes_after
        )
      end

      private def self.compute_min_max(
        data : Bytes,
        count : Int32,
        comp_type : Int32,
        comp_count : Int32,
        normalized : Bool,
      ) : {Array(Float64)?, Array(Float64)?}
        return {nil, nil} if count <= 0 || comp_count <= 0

        min_vals = Array(Float64).new(comp_count, Float64::INFINITY)
        max_vals = Array(Float64).new(comp_count, -Float64::INFINITY)
        comp_size = AccessorView.component_byte_size(comp_type)
        elem_size = comp_size * comp_count

        count.times do |i|
          base = i * elem_size
          comp_count.times do |comp|
            v = decode_numeric(data, base + comp * comp_size, comp_type, normalized)
            return {nil, nil} unless v.finite?
            min_vals[comp] = v if v < min_vals[comp]
            max_vals[comp] = v if v > max_vals[comp]
          end
        end

        {min_vals, max_vals}
      end

      private def self.decode_numeric(bytes : Bytes, offset : Int32, comp_type : Int32, normalized : Bool) : Float64
        case comp_type
        when AccessorView::FLOAT
          IO::ByteFormat::LittleEndian.decode(Float32, bytes[offset, 4]).to_f64
        when AccessorView::UNSIGNED_BYTE
          v = bytes[offset].to_f64
          normalized ? (v / 255.0) : v
        when AccessorView::BYTE
          v = bytes[offset].to_i8!.to_f64
          normalized ? ::Math.max(v / 127.0, -1.0) : v
        when AccessorView::UNSIGNED_SHORT
          v = IO::ByteFormat::LittleEndian.decode(UInt16, bytes[offset, 2]).to_f64
          normalized ? (v / 65535.0) : v
        when AccessorView::SHORT
          v = IO::ByteFormat::LittleEndian.decode(Int16, bytes[offset, 2]).to_f64
          normalized ? ::Math.max(v / 32767.0, -1.0) : v
        when AccessorView::UNSIGNED_INT
          IO::ByteFormat::LittleEndian.decode(UInt32, bytes[offset, 4]).to_f64
        else
          0.0
        end
      end
    end
  end
end
