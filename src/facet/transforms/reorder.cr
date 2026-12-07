require "json"

module Facet
  module Transforms
    struct ReorderOptions
      getter? vcache : Bool
      getter? overdraw : Bool
      getter overdraw_threshold : Float64
      getter? vfetch : Bool

      def initialize(
        @vcache : Bool = true,
        @overdraw : Bool = true,
        @overdraw_threshold : Float64 = 1.05,
        @vfetch : Bool = true,
      )
      end
    end

    struct ReorderReport
      include JSON::Serializable

      getter primitives_processed : Int32
      getter primitives_reordered : Int32
      getter vertices_before : Int64
      getter vertices_after : Int64
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @primitives_processed : Int32,
        @primitives_reordered : Int32,
        @vertices_before : Int64,
        @vertices_after : Int64,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Reorder
      def self.apply(doc : Document, options : ReorderOptions = ReorderOptions.new) : ReorderReport
        if options.overdraw_threshold < 1.0 || !options.overdraw_threshold.finite?
          raise ValidationError.new("Overdraw threshold must be >= 1.0 (got #{options.overdraw_threshold})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)
        before_insp = Inspector.inspect(doc)

        meshes = root.meshes
        accessors = root.accessors
        views = root.buffer_views
        if meshes.nil? || accessors.nil? || views.nil? || meshes.empty?
          return ReorderReport.new(
            0, 0,
            before_insp.vertices, before_insp.vertices,
            bytes_before, bytes_before
          )
        end

        unless options.vcache? || options.overdraw? || options.vfetch?
          return ReorderReport.new(
            0, 0,
            before_insp.vertices, before_insp.vertices,
            bytes_before, bytes_before
          )
        end

        primitives_processed = 0
        primitives_reordered = 0
        mutated = false

        meshes.each do |mesh|
          mesh.primitives.each do |prim|
            next unless prim.mode.nil? || prim.mode == 4
            next if (targets = prim.targets) && !targets.empty?
            next if prim.extensions.try(&.has_key?("KHR_draco_mesh_compression"))

            pos_idx = prim.attributes["POSITION"]?
            next unless pos_idx && pos_idx >= 0 && pos_idx < accessors.size
            pos_acc = accessors[pos_idx]
            next unless pos_acc.type == "VEC3" && pos_acc.component_type == AccessorView::FLOAT && pos_acc.count >= 3
            next if pos_acc.sparse

            vcount = pos_acc.count
            pos_view = doc.accessor_view(pos_idx)
            next unless pos_view

            if idx_id = prim.indices
              next if idx_id < 0 || idx_id >= accessors.size
              idx_acc = accessors[idx_id]
              next if idx_acc.sparse || idx_acc.count < 3
              ibv = idx_acc.buffer_view
              next unless ibv && ibv >= 0 && ibv < views.size
              next if views[ibv].extensions.try(&.has_key?("EXT_meshopt_compression"))
              idx_view = doc.accessor_view(idx_id)
              next unless idx_view
              raw_indices = Slice(UInt32).new(idx_view.count) { |i| idx_view.read_index(i) }
            else
              next unless vcount % 3 == 0
              raw_indices = Slice(UInt32).new(vcount, &.to_u32)
            end

            icount = raw_indices.size
            next if icount < 3 || icount % 3 != 0
            next if raw_indices.any? { |idx| idx >= vcount.to_u32 }

            attr_names = prim.attributes.keys.sort!
            attrs_ok = attr_names.all? do |name|
              a_id = prim.attributes[name]
              next false if a_id < 0 || a_id >= accessors.size
              acc = accessors[a_id]
              next false if acc.sparse || acc.count != vcount
              bv_id = acc.buffer_view
              next false if bv_id.nil? || bv_id < 0 || bv_id >= views.size
              next false if views[bv_id].extensions.try(&.has_key?("EXT_meshopt_compression"))
              !doc.buffer_view_bytes(bv_id).nil?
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
            if options.vcache?
              vcache_idx = Slice(UInt32).new(icount)
              LibMeshopt.meshopt_optimizeVertexCache(
                vcache_idx.to_unsafe,
                active_idx.to_unsafe,
                icount.to_u64,
                vcount.to_u64
              )
              active_idx = vcache_idx
            end

            if options.overdraw?
              overdraw_idx = Slice(UInt32).new(icount)
              LibMeshopt.meshopt_optimizeOverdraw(
                overdraw_idx.to_unsafe,
                active_idx.to_unsafe,
                icount.to_u64,
                pos_floats.to_unsafe,
                vcount.to_u64,
                12_u64,
                options.overdraw_threshold.to_f32
              )
              active_idx = overdraw_idx
            end

            out_verts = vcount
            final_idx = active_idx

            if options.vfetch?
              remap = Slice(UInt32).new(vcount)
              unique_verts = LibMeshopt.meshopt_optimizeVertexFetchRemap(
                remap.to_unsafe,
                active_idx.to_unsafe,
                icount.to_u64,
                vcount.to_u64
              ).to_i32
              next if unique_verts <= 0 || unique_verts > vcount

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

              remapped_idx = Slice(UInt32).new(icount)
              LibMeshopt.meshopt_remapIndexBuffer(
                remapped_idx.to_unsafe,
                active_idx.to_unsafe,
                icount.to_u64,
                remap.to_unsafe
              )
              final_idx = remapped_idx
              out_verts = unique_verts
            end

            idx_comp_type = out_verts <= 65534 ? AccessorView::UNSIGNED_SHORT : AccessorView::UNSIGNED_INT
            idx_elem_size = idx_comp_type == AccessorView::UNSIGNED_SHORT ? 2 : 4
            idx_bytes = Bytes.new(icount * idx_elem_size)

            if idx_comp_type == AccessorView::UNSIGNED_SHORT
              icount.times do |i|
                IO::ByteFormat::LittleEndian.encode(final_idx[i].to_u16, idx_bytes[i * 2, 2])
              end
            else
              icount.times do |i|
                IO::ByteFormat::LittleEndian.encode(final_idx[i], idx_bytes[i * 4, 4])
              end
            end

            idx_buf = doc.buffers.size
            doc.buffers << idx_bytes.as(Bytes?)
            views << Schema::BufferView.new(buffer: idx_buf, byte_offset: 0, byte_length: idx_bytes.size, target: 34963)
            accessors << Schema::Accessor.new(
              buffer_view: views.size - 1,
              byte_offset: 0,
              component_type: idx_comp_type,
              count: icount,
              type: "SCALAR"
            )
            prim.indices = accessors.size - 1
            primitives_reordered += 1
            mutated = true
          end
        end

        if mutated
          Prune.apply(doc)
        end
        after_insp = Inspector.inspect(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        ReorderReport.new(
          primitives_processed: primitives_processed,
          primitives_reordered: primitives_reordered,
          vertices_before: before_insp.vertices,
          vertices_after: after_insp.vertices,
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
