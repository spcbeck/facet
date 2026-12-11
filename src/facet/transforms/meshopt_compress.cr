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

      def initialize(
        @quantize : Bool = true,
        @position_bits : Int32 = 14,
        @quantize_positions : Bool = true,
        @level : Int32 = 3,
        @filter_oct : Bool = true,
        @reorder : Bool = true,
      )
      end
    end

    struct CompressReport
      include JSON::Serializable

      getter views_compressed : Int32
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
        accessors = root.accessors
        views = root.buffer_views
        if meshes.nil? || meshes.empty? || accessors.nil? || accessors.empty? || views.nil?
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

        # Any accessor used by morph targets stays untouched if not safe, or compress vertex attributes
        new_buffers = doc.buffers.dup
        views_compressed = 0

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
          acc.min = nil if filter_name
          acc.max = nil if filter_name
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
          draco_primitives_skipped: draco_skipped
        )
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
