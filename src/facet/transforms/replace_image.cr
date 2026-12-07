require "json"

module Facet
  module Transforms
    struct ImageReplacement
      getter target : String
      getter file_path : String
      getter new_name : String?

      def initialize(@target : String, @file_path : String, @new_name : String? = nil)
      end
    end

    struct ReplaceImageOptions
      getter replacements : Array(ImageReplacement)

      def initialize(@replacements : Array(ImageReplacement) = [] of ImageReplacement)
      end
    end

    struct ReplacedImageInfo
      include JSON::Serializable

      getter index : Int32
      getter old_name : String?
      getter new_name : String?
      getter old_mime : String
      getter new_mime : String
      getter old_width : Int32?
      getter old_height : Int32?
      getter new_width : Int32?
      getter new_height : Int32?
      getter old_bytes : Int64
      getter new_bytes : Int64
      getter source_file : String

      def initialize(
        @index : Int32,
        @old_name : String?,
        @new_name : String?,
        @old_mime : String,
        @new_mime : String,
        @old_width : Int32?,
        @old_height : Int32?,
        @new_width : Int32?,
        @new_height : Int32?,
        @old_bytes : Int64,
        @new_bytes : Int64,
        @source_file : String,
      )
      end
    end

    struct ReplaceImageReport
      include JSON::Serializable

      getter images_replaced : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter replacements : Array(ReplacedImageInfo)

      def initialize(
        @images_replaced : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @replacements : Array(ReplacedImageInfo),
      )
      end
    end

    module ReplaceImage
      SUPPORTED_MIMES = {"image/png", "image/jpeg", "image/jpg", "image/webp", "image/ktx2"}

      def self.apply(doc : Document, options : ReplaceImageOptions) : ReplaceImageReport
        if options.replacements.empty?
          raise ValidationError.new("replace-image requires at least one image replacement (--target/--with or --image TARGET=FILE)")
        end

        root = doc.root
        images = root.images
        if images.nil? || images.empty?
          raise ValidationError.new("Document contains no images to replace")
        end

        bytes_before = GraphRefs.document_payload_bytes(doc)
        views = root.buffer_views ||= [] of Schema::BufferView
        new_buffers = doc.buffers.dup
        replaced_infos = [] of ReplacedImageInfo

        options.replacements.each do |rep|
          idx = resolve_image_index(images, rep.target)
          img = images[idx]

          if !File.exists?(rep.file_path) || File.directory?(rep.file_path)
            raise IOError.new("Replacement image file not found: #{rep.file_path}")
          end

          raw_old = doc.image_bytes(idx)
          old_fallback = img.mime_type || img.uri.try { |u| ImageInfo.mime_for_extension(File.extname(u)) }
          old_info = raw_old ? ImageInfo.inspect(raw_old, fallback_mime: old_fallback) : ImageInfo.new(old_fallback || "application/octet-stream", nil, nil, 0_i64, nil, nil)

          new_slice = File.open(rep.file_path, "rb") { |io| io.getb_to_end }
          new_fallback = ImageInfo.mime_for_extension(File.extname(rep.file_path))
          new_info = ImageInfo.inspect(new_slice, fallback_mime: new_fallback)

          unless SUPPORTED_MIMES.includes?(new_info.mime_type)
            raise ValidationError.new("Unsupported replacement image format '#{new_info.mime_type}' for #{rep.file_path} (expected PNG, JPEG, WebP, or KTX2)")
          end

          normalized_mime = new_info.mime_type == "image/jpg" ? "image/jpeg" : new_info.mime_type

          new_buf_idx = new_buffers.size
          new_buffers << new_slice.as(Bytes?)
          views << Schema::BufferView.new(buffer: new_buf_idx, byte_offset: 0, byte_length: new_slice.size)

          old_name = img.name
          new_name = rep.new_name || old_name

          img.buffer_view = views.size - 1
          img.mime_type = normalized_mime
          img.uri = nil
          img.name = new_name if rep.new_name

          update_texture_extension_for_image(root, idx, normalized_mime)

          replaced_infos << ReplacedImageInfo.new(
            index: idx,
            old_name: old_name,
            new_name: new_name,
            old_mime: old_info.mime_type,
            new_mime: normalized_mime,
            old_width: old_info.width,
            old_height: old_info.height,
            new_width: new_info.width,
            new_height: new_info.height,
            old_bytes: old_info.byte_size,
            new_bytes: new_info.byte_size,
            source_file: rep.file_path
          )
        end

        doc.buffers = new_buffers
        cleanup_unused_image_extensions(root)
        Prune.apply(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        ReplaceImageReport.new(
          images_replaced: replaced_infos.size,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          replacements: replaced_infos
        )
      end

      private def self.resolve_image_index(images : Array(Schema::Image), target : String) : Int32
        matches = [] of Int32
        images.each_with_index do |img, idx|
          if img.name == target
            matches << idx
          end
        end

        if matches.size == 1
          return matches[0]
        elsif matches.size > 1
          raise ValidationError.new("Ambiguous image name '#{target}' matches indices #{matches.join(", ")}; pass the numeric index instead")
        end

        if idx = target.to_i32?
          return idx if idx >= 0 && idx < images.size
        end

        available = images.map_with_index { |img, i| "[#{i}] #{img.name || "(unnamed)"}" }.join(", ")
        raise ValidationError.new("Image target '#{target}' not found (available: #{available})")
      end

      private def self.update_texture_extension_for_image(root : Schema::Root, img_idx : Int32, mime : String) : Nil
        textures = root.textures
        return unless textures

        textures.each do |tex|
          matches_std = tex.source == img_idx
          matches_webp = ext_source(tex, "EXT_texture_webp") == img_idx
          matches_ktx2 = ext_source(tex, "KHR_texture_basisu") == img_idx
          next unless matches_std || matches_webp || matches_ktx2

          case mime
          when "image/webp"
            ext = tex.extensions ||= Hash(String, JSON::Any).new
            ext["EXT_texture_webp"] = JSON::Any.new({"source" => JSON::Any.new(img_idx.to_i64)})
            ext.delete("KHR_texture_basisu")
            tex.source = nil
            ensure_extension_used(root, "EXT_texture_webp")
          when "image/ktx2"
            ext = tex.extensions ||= Hash(String, JSON::Any).new
            ext["KHR_texture_basisu"] = JSON::Any.new({"source" => JSON::Any.new(img_idx.to_i64)})
            ext.delete("EXT_texture_webp")
            tex.source = nil
            ensure_extension_used(root, "KHR_texture_basisu")
          else
            if ext = tex.extensions
              ext.delete("EXT_texture_webp")
              ext.delete("KHR_texture_basisu")
              tex.extensions = nil if ext.empty?
            end
            tex.source = img_idx
          end
        end
      end

      private def self.ext_source(tex : Schema::Texture, ext_name : String) : Int32?
        ext = tex.extensions
        return nil unless ext
        entry = ext[ext_name]?
        return nil unless entry
        entry.as_h?.try(&.["source"]?.try(&.as_i64?.try(&.to_i32)))
      end

      private def self.ensure_extension_used(root : Schema::Root, ext_name : String) : Nil
        used = root.extensions_used ||= [] of String
        used << ext_name unless used.includes?(ext_name)
      end

      private def self.cleanup_unused_image_extensions(root : Schema::Root) : Nil
        textures = root.textures || [] of Schema::Texture
        {"EXT_texture_webp", "KHR_texture_basisu"}.each do |ext_name|
          still_used = textures.any? { |tex| !ext_source(tex, ext_name).nil? }
          next if still_used
          if used = root.extensions_used
            used.delete(ext_name)
            root.extensions_used = nil if used.empty?
          end
          if req = root.extensions_required
            req.delete(ext_name)
            root.extensions_required = nil if req.empty?
          end
        end
      end
    end
  end
end
