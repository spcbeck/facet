require "digest/sha256"
require "file_utils"
require "json"
require "uri"

module Facet
  module Transforms
    struct ExternalizeImagesOptions
      getter external_dir : String?
      getter? pixel_hash : Bool
      getter? link_only : Bool
      getter format : String
      getter quality : Int32
      getter? lossless : Bool
      getter materials : Array(String)
      getter slots : Array(String)

      def initialize(
        @external_dir : String? = nil,
        @pixel_hash : Bool = false,
        @link_only : Bool = false,
        @format : String = "keep",
        @quality : Int32 = 90,
        @lossless : Bool = false,
        @materials : Array(String) = [] of String,
        @slots : Array(String) = [] of String,
      )
      end
    end

    struct ExternalizedImageInfo
      include JSON::Serializable

      getter index : Int32
      getter name : String?
      getter action : String
      getter uri : String?
      getter target_path : String?
      getter old_mime : String
      getter new_mime : String
      getter bytes_removed : Int64
      getter match_mode : String?

      def initialize(
        @index : Int32,
        @name : String?,
        @action : String,
        @uri : String?,
        @target_path : String?,
        @old_mime : String,
        @new_mime : String,
        @bytes_removed : Int64,
        @match_mode : String? = nil,
      )
      end
    end

    struct ExternalizeImagesReport
      include JSON::Serializable

      getter input : String
      getter output : String
      getter images_total : Int32
      getter images_linked : Int32
      getter images_extracted : Int32
      getter images_kept_embedded : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter saved_bytes : Int64
      getter images : Array(ExternalizedImageInfo)

      def initialize(
        @input : String,
        @output : String,
        @images_total : Int32,
        @images_linked : Int32,
        @images_extracted : Int32,
        @images_kept_embedded : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @saved_bytes : Int64,
        @images : Array(ExternalizedImageInfo),
      )
      end
    end

    module ExternalizeImages
      EXTERNAL_IMAGE_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp", ".ktx2"}

      def self.run(
        input_path : String,
        output_path : String,
        options : ExternalizeImagesOptions = ExternalizeImagesOptions.new,
      ) : ExternalizeImagesReport
        doc = Document.load(input_path, strict: true)
        file_bytes = File.size(input_path).to_i64
        in_mem = apply(doc, output_path, options, input_label: input_path, input_bytes: file_bytes)
        out_bytes = Packer.save_document(doc, output_path, keep_external_images: true)
        saved = file_bytes - out_bytes

        ExternalizeImagesReport.new(
          input: input_path,
          output: output_path,
          images_total: in_mem.images_total,
          images_linked: in_mem.images_linked,
          images_extracted: in_mem.images_extracted,
          images_kept_embedded: in_mem.images_kept_embedded,
          bytes_before: file_bytes,
          bytes_after: out_bytes,
          saved_bytes: saved,
          images: in_mem.images
        )
      end

      def self.apply(
        doc : Document,
        output_path : String,
        options : ExternalizeImagesOptions = ExternalizeImagesOptions.new,
        input_label : String? = nil,
        input_bytes : Int64? = nil,
      ) : ExternalizeImagesReport
        fmt = options.format.strip.downcase
        unless fmt == "keep" || fmt == "png" || fmt == "webp"
          raise ValidationError.new("Unsupported externalize-images format '#{options.format}' (expected keep, png, or webp)")
        end
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end
        if fmt == "webp" && !NativeImage.has_libwebp?
          raise ValidationError.new("WebP encoding requires libwebp support")
        end

        root = doc.root
        in_name = input_label || doc.source_path || "<memory>"
        bytes_before = input_bytes || GraphRefs.document_payload_bytes(doc)

        images = root.images
        if images.nil? || images.empty?
          return ExternalizeImagesReport.new(
            input: in_name,
            output: output_path,
            images_total: 0,
            images_linked: 0,
            images_extracted: 0,
            images_kept_embedded: 0,
            bytes_before: bytes_before,
            bytes_after: bytes_before,
            saved_bytes: 0_i64,
            images: [] of ExternalizedImageInfo
          )
        end

        filter_active = !options.materials.empty? || !options.slots.empty?
        allowed_indices : Hash(Int32, Array(MaterialSlots::Binding))? = if filter_active
          MaterialSlots.resolve_image_indices(root, options.materials, options.slots)
        end

        out_dir_abs = File.expand_path(File.dirname(output_path))
        Dir.mkdir_p(out_dir_abs) unless Dir.exists?(out_dir_abs)

        ext_dir_abs = options.external_dir.try { |d| File.expand_path(d) }
        byte_index, pixel_index = if edir = ext_dir_abs
                                    build_external_index(edir, options.pixel_hash?)
                                  else
                                    {Hash(String, String).new, Hash(String, String).new}
                                  end

        write_dir_abs = ext_dir_abs || out_dir_abs
        stem = File.basename(output_path, File.extname(output_path))
        stem = "image" if stem.empty?
        used_filenames = Set(String).new

        infos = [] of ExternalizedImageInfo
        linked_count = 0
        extracted_count = 0
        kept_count = 0

        images.each_with_index do |img, idx|
          if allowed = allowed_indices
            unless allowed.has_key?(idx)
              fallback_mime = img.mime_type || "application/octet-stream"
              kept_count += 1 unless img.buffer_view.nil?
              infos << ExternalizedImageInfo.new(
                index: idx,
                name: img.name,
                action: img.buffer_view.nil? ? "already_external" : "kept_embedded",
                uri: img.uri,
                target_path: nil,
                old_mime: fallback_mime,
                new_mime: fallback_mime,
                bytes_removed: 0_i64
              )
              next
            end
          end

          already_external = img.buffer_view.nil? && (u = img.uri) && !Document.data_uri?(u)
          bytes = doc.image_bytes(idx, strict: !already_external)
          fallback_mime = img.mime_type || img.uri.try { |img_uri| ImageInfo.mime_for_extension(File.extname(img_uri)) }

          if already_external && bytes.nil?
            mime = fallback_mime || "application/octet-stream"
            infos << ExternalizedImageInfo.new(
              index: idx,
              name: img.name,
              action: "already_external",
              uri: img.uri,
              target_path: nil,
              old_mime: mime,
              new_mime: mime,
              bytes_removed: 0_i64
            )
            next
          end

          unless bytes
            next
          end

          info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
          old_mime = info.mime_type
          raw_sha = Digest::SHA256.hexdigest(bytes)

          matched_path : String? = nil
          match_mode : String? = nil

          if target = byte_index[raw_sha]?
            matched_path = target
            match_mode = "byte"
          elsif options.pixel_hash?
            if px = NativeImage.pixel_hash(bytes)
              if target = pixel_index[px[0]]?
                matched_path = target
                match_mode = "pixel"
              end
            end
          end

          if target_abs = matched_path
            target_bytes = File.open(target_abs, "rb", &.getb_to_end)
            target_info = ImageInfo.inspect(target_bytes, fallback_mime: ImageInfo.mime_for_extension(File.extname(target_abs)))
            rel_uri = compute_relative_uri(out_dir_abs, target_abs)
            new_mime = target_info.mime_type

            was_embedded = !img.buffer_view.nil? || img.uri.try { |img_uri| Document.data_uri?(img_uri) } == true
            img.buffer_view = nil
            img.uri = rel_uri
            img.mime_type = new_mime
            update_texture_extensions_for_image(root, idx, new_mime)
            linked_count += 1

            infos << ExternalizedImageInfo.new(
              index: idx,
              name: img.name,
              action: "linked",
              uri: rel_uri,
              target_path: target_abs,
              old_mime: old_mime,
              new_mime: new_mime,
              bytes_removed: was_embedded ? bytes.size.to_i64 : 0_i64,
              match_mode: match_mode
            )
            next
          end

          if already_external
            rel_uri = img.uri
            ext_target_abs : String? = nil
            if (u = img.uri) && (bdir = doc.base_dir)
              resolved = Document.resolve_uri_path(bdir, u)
              if File.file?(resolved)
                ext_target_abs = File.expand_path(resolved)
                rel_uri = compute_relative_uri(out_dir_abs, ext_target_abs)
                img.uri = rel_uri
              end
            end
            infos << ExternalizedImageInfo.new(
              index: idx,
              name: img.name,
              action: "already_external",
              uri: rel_uri,
              target_path: ext_target_abs,
              old_mime: old_mime,
              new_mime: old_mime,
              bytes_removed: 0_i64
            )
            next
          end

          if options.link_only?
            kept_count += 1
            infos << ExternalizedImageInfo.new(
              index: idx,
              name: img.name,
              action: "kept_embedded",
              uri: nil,
              target_path: nil,
              old_mime: old_mime,
              new_mime: old_mime,
              bytes_removed: 0_i64
            )
            next
          end

          Dir.mkdir_p(write_dir_abs) unless Dir.exists?(write_dir_abs)

          out_bytes = bytes
          out_mime = old_mime
          if fmt != "keep"
            target_mime = fmt == "png" ? "image/png" : "image/webp"
            if old_mime != target_mime
              decoded = NativeImage.decode_rgba(bytes)
              unless decoded
                hint = (old_mime == "image/webp" && !NativeImage.has_libwebp?) ? " (WebP decoding requires libwebp support)" : ""
                raise ParseError.new("Failed to decode image [#{idx}] (#{old_mime}) for --format #{fmt}#{hint}")
              end
              out_bytes = if fmt == "png"
                            NativeImage.encode_png(decoded)
                          else
                            NativeImage.encode_webp(decoded, quality: options.quality, lossless: options.lossless?) ||
                              raise ValidationError.new("WebP encoding requires libwebp support")
                          end
              out_mime = target_mime
            end
          end

          ext = ImageInfo.extension_for_mime(out_mime)
          filename = unique_external_filename(img.name, stem, idx, ext, write_dir_abs, used_filenames)
          target_abs = File.join(write_dir_abs, filename)
          FS.atomic_write(target_abs, out_bytes)

          out_sha = Digest::SHA256.hexdigest(out_bytes)
          byte_index[out_sha] ||= target_abs
          if options.pixel_hash?
            if px = NativeImage.pixel_hash(out_bytes)
              pixel_index[px[0]] ||= target_abs
            end
          end

          rel_uri = compute_relative_uri(out_dir_abs, target_abs)
          img.buffer_view = nil
          img.uri = rel_uri
          img.mime_type = out_mime
          update_texture_extensions_for_image(root, idx, out_mime)
          extracted_count += 1

          infos << ExternalizedImageInfo.new(
            index: idx,
            name: img.name,
            action: "extracted",
            uri: rel_uri,
            target_path: target_abs,
            old_mime: old_mime,
            new_mime: out_mime,
            bytes_removed: bytes.size.to_i64
          )
        end

        Schema::Extensions.sync_root_texture_extensions!(root, mark_basisu_required: false)
        Prune.apply(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        ExternalizeImagesReport.new(
          input: in_name,
          output: output_path,
          images_total: images.size,
          images_linked: linked_count,
          images_extracted: extracted_count,
          images_kept_embedded: kept_count,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          saved_bytes: bytes_before - bytes_after,
          images: infos
        )
      end

      private def self.build_external_index(
        dir_abs : String,
        use_pixel_hash : Bool,
      ) : {Hash(String, String), Hash(String, String)}
        byte_index = Hash(String, String).new
        pixel_index = Hash(String, String).new
        return {byte_index, pixel_index} unless Dir.exists?(dir_abs)

        files = [] of String
        FS.walk_dir(dir_abs, skip_dirs: FS::DEFAULT_SKIP_DIRS) do |full, entry|
          if File.file?(full) && EXTERNAL_IMAGE_EXTENSIONS.includes?(File.extname(entry).downcase)
            files << File.expand_path(full)
          end
        end
        files.sort!

        files.each do |path|
          raw = File.read(path).to_slice
          next if raw.empty?
          sha = Digest::SHA256.hexdigest(raw)
          byte_index[sha] ||= path
          if use_pixel_hash
            if px = NativeImage.pixel_hash(raw)
              pixel_index[px[0]] ||= path
            end
          end
        rescue IO::Error | Facet::Error
        end

        {byte_index, pixel_index}
      end

      private def self.compute_relative_uri(from_dir_abs : String, target_abs : String) : String
        rel = Path[target_abs].relative_to(Path[from_dir_abs]).to_posix.to_s
        rel.split('/').map { |seg| URI.encode_path_segment(seg) }.join('/')
      end

      private def self.unique_external_filename(
        name : String?,
        stem : String,
        index : Int32,
        ext : String,
        dir_abs : String,
        used : Set(String),
      ) : String
        base = if n = name
                 sanitized = n.gsub(/[^A-Za-z0-9._-]/, "_").gsub(/^\.+/, "").sub(/\.(png|jpe?g|webp|ktx2)$/i, "")
                 sanitized.empty? ? "#{stem}_image_#{index}" : sanitized
               else
                 "#{stem}_image_#{index}"
               end

        candidate = "#{base}#{ext}"
        if used.includes?(candidate) || File.exists?(File.join(dir_abs, candidate))
          suffix = 1
          loop do
            alt = "#{base}_#{suffix}#{ext}"
            if !used.includes?(alt) && !File.exists?(File.join(dir_abs, alt))
              candidate = alt
              break
            end
            suffix += 1
          end
        end
        used << candidate
        candidate
      end

      private def self.update_texture_extensions_for_image(root : Schema::Root, img_idx : Int32, mime : String) : Nil
        textures = root.textures
        return unless textures

        textures.each do |tex|
          matches_std = tex.source == img_idx
          matches_webp = Schema::Extensions.texture_extension_source(tex, Schema::Extensions::EXT_TEXTURE_WEBP) == img_idx
          matches_ktx2 = Schema::Extensions.texture_extension_source(tex, Schema::Extensions::KHR_TEXTURE_BASISU) == img_idx
          next unless matches_std || matches_webp || matches_ktx2

          Schema::Extensions.set_texture_mime_extension!(tex, img_idx, mime)
        end
      end
    end
  end
end
