require "json"

module Facet
  module Transforms
    struct WeldOptions
      getter tolerance : Float64

      def initialize(@tolerance : Float64 = 1e-4)
      end
    end

    struct WeldReport
      include JSON::Serializable

      getter primitives_processed : Int32
      getter primitives_welded : Int32
      getter vertices_before : Int64
      getter vertices_after : Int64
      getter vertices_removed : Int64
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @primitives_processed : Int32,
        @primitives_welded : Int32,
        @vertices_before : Int64,
        @vertices_after : Int64,
        @vertices_removed : Int64,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Weld
      private record AttrSlice,
        name : String,
        accessor_idx : Int32,
        accessor : Schema::Accessor,
        bytes : Bytes,
        stride : Int32,
        offset : Int32,
        comp_type : Int32,
        comp_count : Int32,
        elem_size : Int32

      def self.apply(doc : Document, options : WeldOptions = WeldOptions.new) : WeldReport
        if options.tolerance < 0.0 || !options.tolerance.finite?
          raise ValidationError.new("Weld tolerance must be >= 0.0 (got #{options.tolerance})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)

        meshes = root.meshes
        if meshes.nil? || meshes.empty?
          return WeldReport.new(0, 0, 0_i64, 0_i64, 0_i64, bytes_before, bytes_before)
        end

        accessors = root.accessors
        views = root.buffer_views
        unless accessors && views
          return WeldReport.new(0, 0, 0_i64, 0_i64, 0_i64, bytes_before, bytes_before)
        end

        primitives_processed = 0
        primitives_welded = 0
        vertices_before = 0_i64
        vertices_after = 0_i64
        vertices_removed = 0_i64
        tol = options.tolerance

        meshes.each do |mesh|
          mesh.primitives.each do |prim|
            # Skip primitives with morph targets or Draco compression
            next if (targets = prim.targets) && !targets.empty?
            next if prim.extensions.try(&.has_key?("KHR_draco_mesh_compression"))

            pos_idx = prim.attributes["POSITION"]?
            next unless pos_idx
            next if pos_idx < 0 || pos_idx >= accessors.size

            vertex_count = accessors[pos_idx].count
            next if vertex_count <= 0

            attr_names = prim.attributes.keys.sort!
            slices = build_attr_slices(doc, accessors, views, prim.attributes, attr_names, vertex_count)
            next unless slices

            primitives_processed += 1
            vertices_before += vertex_count.to_i64

            kept_vertices = Array(Int32).new
            remap = Array(Int32).new(vertex_count, 0)
            seen = Hash(String, Int32).new(initial_capacity: vertex_count)
            key_io = IO::Memory.new

            vertex_count.times do |v|
              key_io.clear
              slices.each do |slice_info|
                pos = slice_info.offset + v * slice_info.stride
                if tol > 0.0 && slice_info.comp_type == AccessorView::FLOAT
                  slice_info.comp_count.times do |comp|
                    raw_slice = slice_info.bytes[pos + comp * 4, 4]
                    f = IO::ByteFormat::LittleEndian.decode(Float32, raw_slice).to_f64
                    if f.finite?
                      q = (f / tol).round.to_i64
                      key_io.write_bytes(q, IO::ByteFormat::LittleEndian)
                    else
                      key_io.write_byte(0xFF_u8)
                      key_io.write(raw_slice)
                    end
                  end
                else
                  key_io.write(slice_info.bytes[pos, slice_info.elem_size])
                end
              end

              key = String.new(key_io.to_slice)
              if existing = seen[key]?
                remap[v] = existing
              else
                new_id = kept_vertices.size
                seen[key] = new_id
                kept_vertices << v
                remap[v] = new_id
              end
            end

            kept_count = kept_vertices.size
            if kept_count >= vertex_count
              vertices_after += vertex_count.to_i64
              next
            end

            # Read existing indices (if any) before mutating primitive
            remapped_indices = build_remapped_indices(doc, accessors, prim.indices, vertex_count, remap)
            next unless remapped_indices

            primitives_welded += 1
            vertices_after += kept_count.to_i64
            vertices_removed += (vertex_count - kept_count).to_i64

            # Write welded attribute accessors
            slices.each do |slice_info|
              new_data = Bytes.new(kept_count * slice_info.elem_size)
              kept_count.times do |new_i|
                old_v = kept_vertices[new_i]
                src_pos = slice_info.offset + old_v * slice_info.stride
                slice_info.bytes[src_pos, slice_info.elem_size].copy_to(new_data[new_i * slice_info.elem_size, slice_info.elem_size])
              end

              new_min : Array(Float64)? = nil
              new_max : Array(Float64)? = nil
              if slice_info.name == "POSITION" || (!slice_info.accessor.min.nil? && !slice_info.accessor.max.nil?)
                new_min, new_max = compute_min_max(new_data, kept_count, slice_info.comp_type, slice_info.comp_count, slice_info.accessor.normalized == true)
              end

              buf_idx = doc.buffers.size
              doc.buffers << new_data.as(Bytes?)
              views << Schema::BufferView.new(
                buffer: buf_idx,
                byte_offset: 0,
                byte_length: new_data.size,
                target: 34962
              )
              bv_idx = views.size - 1

              accessors << Schema::Accessor.new(
                buffer_view: bv_idx,
                byte_offset: 0,
                component_type: slice_info.comp_type,
                normalized: slice_info.accessor.normalized,
                count: kept_count,
                type: slice_info.accessor.type,
                min: new_min,
                max: new_max,
                name: slice_info.accessor.name,
                extensions: slice_info.accessor.extensions,
                extras: slice_info.accessor.extras
              )
              prim.attributes[slice_info.name] = accessors.size - 1
            end

            # Write remapped index buffer (avoiding 65535 restart sentinel for UInt16)
            idx_comp_type = kept_count <= 65534 ? AccessorView::UNSIGNED_SHORT : AccessorView::UNSIGNED_INT
            idx_elem_size = idx_comp_type == AccessorView::UNSIGNED_SHORT ? 2 : 4
            idx_bytes = Bytes.new(remapped_indices.size * idx_elem_size)

            if idx_comp_type == AccessorView::UNSIGNED_SHORT
              remapped_indices.each_with_index do |val, i|
                IO::ByteFormat::LittleEndian.encode(val.to_u16, idx_bytes[i * 2, 2])
              end
            else
              remapped_indices.each_with_index do |val, i|
                IO::ByteFormat::LittleEndian.encode(val, idx_bytes[i * 4, 4])
              end
            end

            idx_buf = doc.buffers.size
            doc.buffers << idx_bytes.as(Bytes?)
            views << Schema::BufferView.new(
              buffer: idx_buf,
              byte_offset: 0,
              byte_length: idx_bytes.size,
              target: 34963
            )
            idx_bv = views.size - 1

            accessors << Schema::Accessor.new(
              buffer_view: idx_bv,
              byte_offset: 0,
              component_type: idx_comp_type,
              count: remapped_indices.size,
              type: "SCALAR"
            )
            prim.indices = accessors.size - 1
          end
        end

        if primitives_welded > 0
          Prune.apply(doc)
        end
        bytes_after = GraphRefs.document_payload_bytes(doc)

        WeldReport.new(
          primitives_processed: primitives_processed,
          primitives_welded: primitives_welded,
          vertices_before: vertices_before,
          vertices_after: vertices_after,
          vertices_removed: vertices_removed,
          bytes_before: bytes_before,
          bytes_after: bytes_after
        )
      end

      private def self.build_attr_slices(
        doc : Document,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        attributes : Hash(String, Int32),
        attr_names : Array(String),
        vertex_count : Int32,
      ) : Array(AttrSlice)?
        slices = Array(AttrSlice).new(attr_names.size)
        attr_names.each do |name|
          acc_idx = attributes[name]
          return if acc_idx < 0 || acc_idx >= accessors.size
          acc = accessors[acc_idx]
          return if acc.sparse || acc.count != vertex_count
          bv_idx = acc.buffer_view
          return unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          bytes = doc.buffer_view_bytes(bv_idx)
          return unless bytes

          comp_size = AccessorView.component_byte_size(acc.component_type)
          comp_count = AccessorView.type_component_count(acc.type)
          elem_size = comp_size * comp_count
          bv = views[bv_idx]
          stride = bv.byte_stride || elem_size
          offset = acc.byte_offset || 0
          required_end = offset.to_i64 + (vertex_count.to_i64 - 1_i64) * stride.to_i64 + elem_size.to_i64
          return if offset < 0 || required_end > bytes.size.to_i64

          slices << AttrSlice.new(
            name: name,
            accessor_idx: acc_idx,
            accessor: acc,
            bytes: bytes,
            stride: stride,
            offset: offset,
            comp_type: acc.component_type,
            comp_count: comp_count,
            elem_size: elem_size
          )
        end
        slices
      rescue ParseError
        nil
      end

      private def self.build_remapped_indices(
        doc : Document,
        accessors : Array(Schema::Accessor),
        indices_acc_idx : Int32?,
        vertex_count : Int32,
        remap : Array(Int32),
      ) : Array(UInt32)?
        if idx_acc_id = indices_acc_idx
          return if idx_acc_id < 0 || idx_acc_id >= accessors.size
          view = doc.accessor_view(idx_acc_id)
          return unless view
          out = Array(UInt32).new(view.count)
          view.count.times do |i|
            old_i = view.read_index(i)
            return if old_i >= vertex_count.to_u32
            out << remap[old_i.to_i32].to_u32
          end
          out
        else
          out = Array(UInt32).new(vertex_count)
          vertex_count.times do |i|
            out << remap[i].to_u32
          end
          out
        end
      rescue ParseError
        nil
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
            off = base + comp * comp_size
            v = decode_numeric(data, off, comp_type, normalized)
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
