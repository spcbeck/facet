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

    struct MaterialSlotReplacement
      getter material_glob : String
      getter slot : String
      getter file_path : String
      getter new_name : String?

      def initialize(
        @material_glob : String,
        @slot : String,
        @file_path : String,
        @new_name : String? = nil,
      )
      end
    end

    struct ReplaceImageOptions
      getter replacements : Array(ImageReplacement)
      getter material_slots : Array(MaterialSlotReplacement)
      getter bind_slots : Array(SlotBindingSpec)
      getter bind_orms : Array(OrmBindingSpec)
      getter? preserve_format : Bool
      getter? lossless : Bool
      getter quality : Int32

      def initialize(
        @replacements : Array(ImageReplacement) = [] of ImageReplacement,
        @material_slots : Array(MaterialSlotReplacement) = [] of MaterialSlotReplacement,
        @bind_slots : Array(SlotBindingSpec) = [] of SlotBindingSpec,
        @bind_orms : Array(OrmBindingSpec) = [] of OrmBindingSpec,
        @preserve_format : Bool = false,
        @lossless : Bool = false,
        @quality : Int32 = 90,
      )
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
      getter material_slots : Array(String) = [] of String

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
        @material_slots : Array(String) = [] of String,
      )
      end
    end

    struct ReplaceImageReport
      include JSON::Serializable

      getter images_replaced : Int32
      getter slots_bound : Int32 = 0
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter replacements : Array(ReplacedImageInfo)
      getter bound_slots : Array(BoundSlotInfo) = [] of BoundSlotInfo

      def initialize(
        @images_replaced : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @replacements : Array(ReplacedImageInfo),
        @slots_bound : Int32 = 0,
        @bound_slots : Array(BoundSlotInfo) = [] of BoundSlotInfo,
      )
      end
    end

    module ReplaceImage
      SUPPORTED_MIMES = {"image/png", "image/jpeg", "image/jpg", "image/webp", "image/ktx2"}

      private record ResolvedTarget,
        index : Int32,
        file_path : String,
        new_name : String?,
        slot_labels : Array(String)

      def self.apply(doc : Document, options : ReplaceImageOptions) : ReplaceImageReport
        has_replacements = !options.replacements.empty? || !options.material_slots.empty?
        has_bindings = !options.bind_slots.empty? || !options.bind_orms.empty?

        if !has_replacements && !has_bindings
          raise ValidationError.new("replace-image requires at least one image replacement or slot binding (--target/--with, --image, --material-slot, --bind-slot, or --bind-orm)")
        end
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)
        replaced_infos = [] of ReplacedImageInfo

        if has_replacements
          images = root.images
          if images.nil? || images.empty?
            raise ValidationError.new("Document contains no images to replace")
          end

          views = root.buffer_views ||= [] of Schema::BufferView
          new_buffers = doc.buffers.dup
          resolved_targets = [] of ResolvedTarget

          options.replacements.each do |rep|
            idx = resolve_image_index(images, rep.target)
            resolved_targets << ResolvedTarget.new(idx, rep.file_path, rep.new_name, [] of String)
          end

          options.material_slots.each do |ms_rep|
            norm_slot = MaterialSlots.normalize_slot(ms_rep.slot)
            matched_by_img = MaterialSlots.resolve_image_indices(root, [ms_rep.material_glob], [norm_slot])
            if matched_by_img.empty?
              available = MaterialSlots.bindings(root).map do |b|
                "#{b.material_name || "mat_#{b.material_index}"}:#{b.slot}"
              end.uniq!.join(", ")
              raise ValidationError.new("No material slot matched '#{ms_rep.material_glob}:#{norm_slot}' (available: #{available})")
            end

            matched_by_img.each do |img_idx, matched_bindings|
              target_idx = isolate_shared_image_if_needed(root, images, img_idx, matched_bindings)
              slot_labels = matched_bindings.map { |b| "#{b.material_name || "mat_#{b.material_index}"}:#{b.slot}" }.uniq!.sort!
              resolved_targets << ResolvedTarget.new(target_idx, ms_rep.file_path, ms_rep.new_name, slot_labels)
            end
          end

          resolved_targets.each do |target|
            idx = target.index
            img = images[idx]

            if !File.exists?(target.file_path) || File.directory?(target.file_path)
              raise IOError.new("Replacement image file not found: #{target.file_path}")
            end

            raw_old = doc.image_bytes(idx)
            old_fallback = img.mime_type || img.uri.try { |u| ImageInfo.mime_for_extension(File.extname(u)) }
            old_info = raw_old ? ImageInfo.inspect(raw_old, fallback_mime: old_fallback) : ImageInfo.new(old_fallback || "application/octet-stream", nil, nil, 0_i64, nil, nil)

            new_slice = File.open(target.file_path, "rb", &.getb_to_end)
            new_fallback = ImageInfo.mime_for_extension(File.extname(target.file_path))
            new_info = ImageInfo.inspect(new_slice, fallback_mime: new_fallback)

            unless SUPPORTED_MIMES.includes?(new_info.mime_type)
              raise ValidationError.new("Unsupported replacement image format '#{new_info.mime_type}' for #{target.file_path} (expected PNG, JPEG, WebP, or KTX2)")
            end

            normalized_mime = new_info.mime_type == "image/jpg" ? "image/jpeg" : new_info.mime_type
            old_norm_mime = old_info.mime_type == "image/jpg" ? "image/jpeg" : old_info.mime_type

            if options.preserve_format? && old_norm_mime != normalized_mime &&
               Resize.supported_raster_mime?(old_norm_mime) && Resize.supported_raster_mime?(normalized_mime)
              new_slice = transcode_preserving_format(new_slice, normalized_mime, old_norm_mime, options)
              normalized_mime = old_norm_mime
              new_info = ImageInfo.inspect(new_slice, fallback_mime: normalized_mime)
            end

            new_buf_idx = new_buffers.size
            new_buffers << new_slice.as(Bytes?)
            views << Schema::BufferView.new(buffer: new_buf_idx, byte_offset: 0, byte_length: new_slice.size)

            old_name = img.name
            new_name = target.new_name || old_name

            img.buffer_view = views.size - 1
            img.mime_type = normalized_mime
            img.uri = nil
            img.name = new_name if target.new_name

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
              source_file: target.file_path,
              material_slots: target.slot_labels
            )
          end

          doc.buffers = new_buffers
        end

        bound_infos = if has_bindings
                        MaterialBind.bind_slots!(doc, options.bind_slots, options.bind_orms)
                      else
                        [] of BoundSlotInfo
                      end

        cleanup_unused_image_extensions(root)
        Prune.apply(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        ReplaceImageReport.new(
          images_replaced: replaced_infos.size,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          replacements: replaced_infos,
          slots_bound: bound_infos.size,
          bound_slots: bound_infos
        )
      end

      private def self.transcode_preserving_format(
        src_bytes : Bytes,
        src_mime : String,
        target_mime : String,
        options : ReplaceImageOptions,
      ) : Bytes
        decoded = NativeImage.decode_rgba(src_bytes)
        unless decoded
          hint = (src_mime == "image/webp" && !NativeImage.has_libwebp?) ? " (WebP decoding requires libwebp support)" : ""
          raise ParseError.new("Failed to decode replacement image (#{src_mime})#{hint}")
        end

        case target_mime
        when "image/webp"
          NativeImage.encode_webp(decoded, quality: options.quality, lossless: options.lossless?) ||
            raise ValidationError.new("WebP encoding requires libwebp support")
        when "image/png"
          NativeImage.encode_png(decoded)
        when "image/jpeg"
          NativeImage.encode_jpeg(decoded, quality: options.quality)
        else
          src_bytes
        end
      end

      private def self.isolate_shared_image_if_needed(
        root : Schema::Root,
        images : Array(Schema::Image),
        img_idx : Int32,
        matched_bindings : Array(MaterialSlots::Binding),
      ) : Int32
        all_bindings = MaterialSlots.bindings(root)
        matched_keys = matched_bindings.map { |b| {b.material_index, b.slot, b.texture_index} }.to_set
        unmatched_for_img = all_bindings.any? do |b|
          b.image_index == img_idx && !matched_keys.includes?({b.material_index, b.slot, b.texture_index})
        end
        return img_idx unless unmatched_for_img

        cloned_img = Schema::Image.from_json(images[img_idx].to_json)
        new_img_idx = images.size
        images << cloned_img

        textures = root.textures
        materials = root.materials
        if textures && materials
          matched_bindings.each do |b|
            tex_idx = b.texture_index
            next if tex_idx < 0 || tex_idx >= textures.size

            tex_shared = all_bindings.any? do |other|
              other.texture_index == tex_idx && !matched_keys.includes?({other.material_index, other.slot, other.texture_index})
            end

            target_tex_idx = tex_idx
            if tex_shared
              cloned_tex = Schema::Texture.from_json(textures[tex_idx].to_json)
              target_tex_idx = textures.size
              textures << cloned_tex
              rebind_material_slot_texture(materials[b.material_index], b.slot, tex_idx, target_tex_idx)
            end

            set_texture_image_index(textures[target_tex_idx], new_img_idx)
          end
        end

        new_img_idx
      end

      private def self.rebind_material_slot_texture(
        mat : Schema::Material,
        slot : String,
        old_tex_idx : Int32,
        new_tex_idx : Int32,
      ) : Nil
        case slot
        when "basecolor"
          if ti = mat.pbr_metallic_roughness.try(&.base_color_texture)
            ti.index = new_tex_idx if ti.index == old_tex_idx
          end
        when "orm"
          if ti = mat.pbr_metallic_roughness.try(&.metallic_roughness_texture)
            ti.index = new_tex_idx if ti.index == old_tex_idx
          end
          if ti = mat.occlusion_texture
            ti.index = new_tex_idx if ti.index == old_tex_idx
          end
        when "normal"
          if ti = mat.normal_texture
            ti.index = new_tex_idx if ti.index == old_tex_idx
          end
        when "emissive"
          if ti = mat.emissive_texture
            ti.index = new_tex_idx if ti.index == old_tex_idx
          end
        end
      end

      private def self.set_texture_image_index(tex : Schema::Texture, new_img_idx : Int32) : Nil
        if !tex.source.nil?
          tex.source = new_img_idx
        end
        if ext = tex.extensions
          Schema::Extensions::TEXTURE_SOURCE_EXTENSIONS.each do |ext_name|
            if ext_val = ext[ext_name]?.try(&.as_h?)
              updated = ext_val.dup
              updated["source"] = JSON::Any.new(new_img_idx.to_i64)
              ext[ext_name] = JSON::Any.new(updated)
            end
          end
        end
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
          matches_webp = Schema::Extensions.texture_extension_source(tex, Schema::Extensions::EXT_TEXTURE_WEBP) == img_idx
          matches_ktx2 = Schema::Extensions.texture_extension_source(tex, Schema::Extensions::KHR_TEXTURE_BASISU) == img_idx
          next unless matches_std || matches_webp || matches_ktx2

          Schema::Extensions.set_texture_mime_extension!(tex, img_idx, mime)
        end
      end

      private def self.cleanup_unused_image_extensions(root : Schema::Root) : Nil
        Schema::Extensions.sync_root_texture_extensions!(root, mark_basisu_required: false)
      end
    end
  end
end
