require "json"

module Facet
  # Serializer and container converter between `.gltf` + external resources and binary `.glb` files.
  module Packer
    struct PackResult
      include JSON::Serializable

      getter input : String
      getter output : String
      getter input_bytes : Int64
      getter output_bytes : Int64
      getter images_embedded : Int32
      getter buffers_merged : Int32

      def initialize(
        @input : String,
        @output : String,
        @input_bytes : Int64,
        @output_bytes : Int64,
        @images_embedded : Int32,
        @buffers_merged : Int32,
      )
      end
    end

    struct UnpackResult
      include JSON::Serializable

      getter input : String
      getter output : String
      getter bin_file : String?
      getter extracted_images : Array(String)

      def initialize(
        @input : String,
        @output : String,
        @bin_file : String?,
        @extracted_images : Array(String),
      )
      end
    end

    struct ExtractedImage
      include JSON::Serializable

      getter index : Int32
      getter name : String?
      getter path : String
      getter mime_type : String
      getter width : Int32?
      getter height : Int32?
      getter byte_size : Int64

      def initialize(
        @index : Int32,
        @name : String?,
        @path : String,
        @mime_type : String,
        @width : Int32?,
        @height : Int32?,
        @byte_size : Int64,
      )
      end
    end

    struct ExtractResult
      include JSON::Serializable

      getter input : String
      getter output_dir : String
      getter images : Array(ExtractedImage)

      def initialize(
        @input : String,
        @output_dir : String,
        @images : Array(ExtractedImage),
      )
      end
    end

    def self.pack(input_path : String, output_path : String) : PackResult
      doc = Document.load(input_path, strict: true)
      pack_document(doc, output_path, input_label: input_path)
    end

    def self.pack_document(doc : Document, output_path : String, input_label : String? = nil) : PackResult
      root = doc.root
      input_bytes = doc.file_size
      input_name = input_label || doc.source_path || "<memory>"

      unified = IO::Memory.new
      buffer_base_offsets = Array(Int32).new(doc.buffers.size, 0)
      buffers_merged = 0

      doc.buffers.each_with_index do |buf, idx|
        next unless buf
        GLB.pad_to_4(unified)
        buffer_base_offsets[idx] = unified.size.to_i32
        unified.write(buf)
        buffers_merged += 1
      end

      has_meshopt = false
      fallback_max_end = 0_i32

      if views = root.buffer_views
        views.each do |view|
          if ext = view.extensions.try(&.[Schema::Extensions::EXT_MESHOPT]?.try(&.as_h?))
            has_meshopt = true
            src_buf = ext["buffer"]?.try(&.as_i64?.try(&.to_i32)) || 0
            base = (src_buf >= 0 && src_buf < buffer_base_offsets.size) ? buffer_base_offsets[src_buf] : 0
            comp_off = (ext["byteOffset"]?.try(&.as_i64?.try(&.to_i32)) || 0) + base

            new_m = ext.dup
            new_m["buffer"] = JSON::Any.new(0_i64)
            new_m["byteOffset"] = JSON::Any.new(comp_off.to_i64)
            v_ext = view.extensions ||= Hash(String, JSON::Any).new
            v_ext[Schema::Extensions::EXT_MESHOPT] = JSON::Any.new(new_m)

            view.buffer = 1
            v_end = (view.byte_offset || 0) + view.byte_length
            fallback_max_end = v_end if v_end > fallback_max_end
          else
            old_buf = view.buffer
            base = (old_buf >= 0 && old_buf < buffer_base_offsets.size) ? buffer_base_offsets[old_buf] : 0
            view.buffer = 0
            view.byte_offset = (view.byte_offset || 0) + base
          end
        end
      end

      images_embedded = 0
      if images = root.images
        views = root.buffer_views ||= [] of Schema::BufferView
        images.each_with_index do |img, idx|
          next unless img.buffer_view.nil?
          next if img.uri.nil?

          bytes = doc.image_bytes(idx, strict: true)
          next unless bytes

          info = ImageInfo.inspect(bytes, fallback_mime: img.mime_type)
          GLB.pad_to_4(unified)
          offset = unified.size.to_i32
          unified.write(bytes)

          new_bv = Schema::BufferView.new(
            buffer: 0,
            byte_offset: offset,
            byte_length: bytes.size
          )
          views << new_bv
          img.buffer_view = views.size - 1
          img.mime_type ||= info.mime_type
          img.uri = nil
          images_embedded += 1
        end
      end

      unified_bytes = unified.to_slice
      if has_meshopt
        fallback_ext = Schema::Extensions.meshopt_fallback_buffer_ext
        fallback_len = fallback_max_end > 0 ? fallback_max_end : 1
        root.buffers = [
          Schema::Buffer.new(byte_length: unified_bytes.size),
          Schema::Buffer.new(byte_length: fallback_len, extensions: fallback_ext),
        ]
        doc.buffers = [unified_bytes.as(Bytes?), nil]
      elsif unified_bytes.size > 0
        root.buffers = [Schema::Buffer.new(byte_length: unified_bytes.size)]
        doc.buffers = [unified_bytes.as(Bytes?)]
      else
        root.buffers = nil
        doc.buffers = [] of Bytes?
      end

      output_bytes = doc.write_glb(output_path)

      PackResult.new(
        input: input_name,
        output: output_path,
        input_bytes: input_bytes,
        output_bytes: output_bytes,
        images_embedded: images_embedded,
        buffers_merged: buffers_merged
      )
    end

    def self.unpack(input_path : String, output_path : String) : UnpackResult
      doc = Document.load(input_path, strict: true)
      unpack_document(doc, output_path, input_label: input_path)
    end

    def self.unpack_document(doc : Document, output_path : String, input_label : String? = nil) : UnpackResult
      root = doc.root
      input_name = input_label || doc.source_path || "<memory>"

      out_dir = File.dirname(output_path)
      Dir.mkdir_p(out_dir) unless out_dir == "." || Dir.exists?(out_dir)
      stem = File.basename(output_path, File.extname(output_path))
      stem = "model" if stem.empty?

      extracted_images = [] of String
      image_bv_indices = Set(Int32).new
      used_filenames = Set(String).new

      if images = root.images
        images.each_with_index do |img, idx|
          if bv_idx = img.buffer_view
            image_bv_indices << bv_idx
          end

          bytes = doc.image_bytes(idx, strict: true)
          next unless bytes

          fallback_mime = img.mime_type || img.uri.try { |uri| ImageInfo.mime_for_extension(File.extname(uri)) }
          info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
          ext = ImageInfo.extension_for_mime(info.mime_type)

          filename = unique_image_filename(img.name, stem, idx, ext, used_filenames)
          dest = File.join(out_dir, filename)
          File.write(dest, bytes)

          img.uri = filename
          img.buffer_view = nil
          extracted_images << filename
        end
      end

      # Identify bufferViews referenced by accessors (including sparse) so shared views are never dropped
      accessor_bv_indices = Set(Int32).new
      if accessors = root.accessors
        accessors.each do |acc|
          if bv = acc.buffer_view
            accessor_bv_indices << bv
          end
          if sparse = acc.sparse
            accessor_bv_indices << sparse.indices.buffer_view
            accessor_bv_indices << sparse.values.buffer_view
          end
        end
      end

      bin_filename : String? = nil
      if views = root.buffer_views
        bin_mem = IO::Memory.new
        new_views = [] of Schema::BufferView
        bv_remap = Hash(Int32, Int32).new

        views.each_with_index do |view, old_idx|
          # Drop bufferViews belonging exclusively to extracted images
          if image_bv_indices.includes?(old_idx) && !accessor_bv_indices.includes?(old_idx)
            next
          end

          raw = doc.buffer_view_bytes(old_idx)
          GLB.pad_to_4(bin_mem)
          new_offset = bin_mem.size.to_i32
          if raw
            bin_mem.write(raw)
            byte_len = raw.size
          else
            byte_len = 0
          end

          bv_exts = if exts = view.extensions
                      filtered = exts.reject { |k, _| k == Schema::Extensions::EXT_MESHOPT }
                      filtered.empty? ? nil : filtered
                    end

          new_bv = Schema::BufferView.new(
            buffer: 0,
            byte_offset: new_offset,
            byte_length: byte_len,
            byte_stride: view.byte_stride,
            target: view.target,
            name: view.name,
            extensions: bv_exts,
            extras: view.extras
          )
          bv_remap[old_idx] = new_views.size
          new_views << new_bv
        end

        if new_views.empty?
          root.buffer_views = nil
          root.buffers = nil
        else
          root.buffer_views = new_views
          if accessors = root.accessors
            accessors.each do |acc|
              if old_bv = acc.buffer_view
                if mapped = bv_remap[old_bv]?
                  acc.buffer_view = mapped
                end
              end
              if sparse = acc.sparse
                if mapped_i = bv_remap[sparse.indices.buffer_view]?
                  sparse.indices.buffer_view = mapped_i
                end
                if mapped_v = bv_remap[sparse.values.buffer_view]?
                  sparse.values.buffer_view = mapped_v
                end
              end
            end
          end

          if meshes = root.meshes
            meshes.each do |mesh|
              mesh.primitives.each do |prim|
                Transforms::GraphRefs.remap_primitive_extension_buffer_views(prim.extensions, bv_remap)
              end
            end
          end

          if ext_used = root.extensions_used
            kept_used = ext_used.reject { |ext| ext == Schema::Extensions::EXT_MESHOPT }
            root.extensions_used = kept_used.empty? ? nil : kept_used
          end
          if ext_req = root.extensions_required
            kept_req = ext_req.reject { |ext| ext == Schema::Extensions::EXT_MESHOPT }
            root.extensions_required = kept_req.empty? ? nil : kept_req
          end

          bin_bytes = bin_mem.to_slice
          if bin_bytes.size > 0
            bin_name = "#{stem}.bin"
            bin_path = File.join(out_dir, bin_name)
            File.write(bin_path, bin_bytes)
            bin_filename = bin_name
            root.buffers = [Schema::Buffer.new(byte_length: bin_bytes.size, uri: bin_name)]
          else
            root.buffers = nil
          end
        end
      else
        root.buffers = nil
      end

      File.write(output_path, doc.to_gltf_json(pretty: true))

      UnpackResult.new(
        input: input_name,
        output: output_path,
        bin_file: bin_filename,
        extracted_images: extracted_images
      )
    end

    def self.save_document(doc : Document, output_path : String) : Int64
      if File.extname(output_path).downcase == ".gltf"
        res = unpack_document(doc, output_path)
        out_dir = File.dirname(output_path)
        total = File.size(output_path).to_i64
        if bin_file = res.bin_file
          bin_path = File.join(out_dir, bin_file)
          total += File.size(bin_path).to_i64 if File.exists?(bin_path)
        end
        res.extracted_images.each do |img_file|
          img_path = File.join(out_dir, img_file)
          total += File.size(img_path).to_i64 if File.exists?(img_path)
        end
        total
      else
        pack_document(doc, output_path).output_bytes
      end
    end

    def self.extract(input_path : String, output_dir : String) : ExtractResult
      doc = Document.load(input_path, strict: true)
      Dir.mkdir_p(output_dir) unless Dir.exists?(output_dir)

      stem = File.basename(input_path, File.extname(input_path))
      stem = "image" if stem.empty?

      extracted = [] of ExtractedImage
      used_filenames = Set(String).new

      if images = doc.root.images
        images.each_with_index do |img, idx|
          bytes = doc.image_bytes(idx, strict: true)
          next unless bytes

          fallback_mime = img.mime_type || img.uri.try { |uri| ImageInfo.mime_for_extension(File.extname(uri)) }
          info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
          ext = ImageInfo.extension_for_mime(info.mime_type)

          filename = unique_image_filename(img.name, stem, idx, ext, used_filenames)
          dest = File.join(output_dir, filename)
          File.write(dest, bytes)

          extracted << ExtractedImage.new(
            index: idx,
            name: img.name,
            path: dest,
            mime_type: info.mime_type,
            width: info.width,
            height: info.height,
            byte_size: info.byte_size
          )
        end
      end

      ExtractResult.new(
        input: input_path,
        output_dir: output_dir,
        images: extracted
      )
    end

    private def self.unique_image_filename(
      name : String?,
      stem : String,
      index : Int32,
      ext : String,
      used : Set(String),
    ) : String
      base = if n = name
               sanitized = sanitize_filename(n)
               sanitized.empty? ? "#{stem}_image_#{index}" : sanitized
             else
               "#{stem}_image_#{index}"
             end

      candidate = "#{base}#{ext}"
      if used.includes?(candidate)
        suffix = 1
        loop do
          alt = "#{base}_#{suffix}#{ext}"
          unless used.includes?(alt)
            candidate = alt
            break
          end
          suffix += 1
        end
      end
      used << candidate
      candidate
    end

    private def self.sanitize_filename(name : String) : String
      # Strip directory separators and characters unsafe on common filesystems
      cleaned = name.gsub(/[^A-Za-z0-9._-]/, "_").gsub(/^\.+/, "")
      # Strip trailing extension if it looks like an image extension so we don't double it
      cleaned.sub(/\.(png|jpe?g|webp|ktx2)$/i, "")
    end
  end
end
