require "json"

module Facet
  module Transforms
    struct SlotBindingSpec
      getter material_glob : String
      getter slot : String
      getter file_path : String
      getter image_name : String?

      def initialize(
        @material_glob : String,
        @slot : String,
        @file_path : String,
        @image_name : String? = nil,
      )
      end
    end

    struct OrmBindingSpec
      getter material_glob : String
      getter ao_path : String?
      getter roughness_path : String?
      getter metallic_path : String?
      getter format : String
      getter quality : Int32
      getter image_name : String?

      def initialize(
        @material_glob : String,
        @ao_path : String? = nil,
        @roughness_path : String? = nil,
        @metallic_path : String? = nil,
        @format : String = "png",
        @quality : Int32 = 90,
        @image_name : String? = nil,
      )
      end
    end

    struct BoundSlotInfo
      include JSON::Serializable

      getter material_index : Int32
      getter material_name : String?
      getter slot : String
      getter texture_index : Int32
      getter image_index : Int32
      getter sampler_index : Int32
      getter mime_type : String
      getter width : Int32?
      getter height : Int32?
      getter byte_size : Int64
      getter source : String

      def initialize(
        @material_index : Int32,
        @material_name : String?,
        @slot : String,
        @texture_index : Int32,
        @image_index : Int32,
        @sampler_index : Int32,
        @mime_type : String,
        @width : Int32?,
        @height : Int32?,
        @byte_size : Int64,
        @source : String,
      )
      end
    end

    module MaterialBind
      SUPPORTED_MIMES = {"image/png", "image/jpeg", "image/jpg", "image/webp", "image/ktx2"}

      def self.bind_slots!(
        doc : Document,
        slot_specs : Array(SlotBindingSpec),
        orm_specs : Array(OrmBindingSpec) = [] of OrmBindingSpec,
      ) : Array(BoundSlotInfo)
        return [] of BoundSlotInfo if slot_specs.empty? && orm_specs.empty?

        root = doc.root
        materials = root.materials
        if materials.nil? || materials.empty?
          raise ValidationError.new("Document contains no materials to bind textures to")
        end

        sampler_idx = ensure_default_sampler(root)
        bound = [] of BoundSlotInfo

        slot_specs.each do |spec|
          norm_slot = MaterialSlots.normalize_bind_slot(spec.slot)
          matched = matching_materials(materials, spec.material_glob)
          if matched.empty?
            avail = materials.map_with_index { |m, i| m.name || "material_#{i}" }.join(", ")
            raise ValidationError.new("No material matched '#{spec.material_glob}' (available: #{avail})")
          end

          if !File.exists?(spec.file_path) || File.directory?(spec.file_path)
            raise IOError.new("Texture image file not found: #{spec.file_path}")
          end

          raw = File.open(spec.file_path, "rb", &.getb_to_end)
          fallback = ImageInfo.mime_for_extension(File.extname(spec.file_path))
          info = ImageInfo.inspect(raw, fallback_mime: fallback)
          unless SUPPORTED_MIMES.includes?(info.mime_type)
            raise ValidationError.new("Unsupported texture format '#{info.mime_type}' for #{spec.file_path} (expected PNG, JPEG, WebP, or KTX2)")
          end

          mime = info.mime_type == "image/jpg" ? "image/jpeg" : info.mime_type
          img_name = spec.image_name || File.basename(spec.file_path, File.extname(spec.file_path))
          tex_idx, img_idx = embed_image_and_texture!(doc, raw, mime, img_name, sampler_idx)

          matched.each do |mat_idx|
            mat = materials[mat_idx]
            wire_material_slot!(mat, norm_slot, tex_idx)
            bound << BoundSlotInfo.new(
              material_index: mat_idx,
              material_name: mat.name,
              slot: norm_slot,
              texture_index: tex_idx,
              image_index: img_idx,
              sampler_index: sampler_idx,
              mime_type: mime,
              width: info.width,
              height: info.height,
              byte_size: raw.size.to_i64,
              source: spec.file_path
            )
          end
        end

        orm_specs.each do |spec|
          matched = matching_materials(materials, spec.material_glob)
          if matched.empty?
            avail = materials.map_with_index { |m, i| m.name || "material_#{i}" }.join(", ")
            raise ValidationError.new("No material matched '#{spec.material_glob}' (available: #{avail})")
          end

          encoded, w, h, mime = OrmPack.pack_to_bytes(
            OrmPackOptions.new(
              ao_path: spec.ao_path,
              roughness_path: spec.roughness_path,
              metallic_path: spec.metallic_path,
              format: spec.format,
              quality: spec.quality,
              webp_lossless: true
            )
          )

          first_src = spec.ao_path || spec.roughness_path || spec.metallic_path || "orm"
          img_name = spec.image_name || "#{File.basename(first_src, File.extname(first_src))}_orm"
          tex_idx, img_idx = embed_image_and_texture!(doc, encoded, mime, img_name, sampler_idx)
          src_label = [
            spec.ao_path.try { |p| "ao=#{p}" },
            spec.roughness_path.try { |p| "roughness=#{p}" },
            spec.metallic_path.try { |p| "metallic=#{p}" },
          ].compact.join(",")

          matched.each do |mat_idx|
            mat = materials[mat_idx]
            wire_material_slot!(mat, "orm", tex_idx)
            bound << BoundSlotInfo.new(
              material_index: mat_idx,
              material_name: mat.name,
              slot: "orm",
              texture_index: tex_idx,
              image_index: img_idx,
              sampler_index: sampler_idx,
              mime_type: mime,
              width: w,
              height: h,
              byte_size: encoded.size.to_i64,
              source: src_label
            )
          end
        end

        Schema::Extensions.sync_root_texture_extensions!(root, mark_basisu_required: false)
        bound
      end

      private def self.matching_materials(materials : Array(Schema::Material), glob : String) : Array(Int32)
        matched = [] of Int32
        materials.each_with_index do |mat, idx|
          if MaterialSlots.material_matches?(mat.name, glob) || mat.name == glob
            matched << idx
          end
        end
        matched
      end

      private def self.ensure_default_sampler(root : Schema::Root) : Int32
        samplers = root.samplers ||= [] of Schema::Sampler
        samplers.each_with_index do |smp, idx|
          if smp.mag_filter == 9729 && smp.min_filter == 9987 &&
             (smp.wrap_s.nil? || smp.wrap_s == 10497) &&
             (smp.wrap_t.nil? || smp.wrap_t == 10497)
            return idx
          end
        end
        samplers << Schema::Sampler.new(mag_filter: 9729, min_filter: 9987, wrap_s: 10497, wrap_t: 10497)
        samplers.size - 1
      end

      private def self.embed_image_and_texture!(
        doc : Document,
        bytes : Bytes,
        mime : String,
        img_name : String,
        sampler_idx : Int32,
      ) : {Int32, Int32}
        root = doc.root
        root_buffers = root.buffers ||= [] of Schema::Buffer
        views = root.buffer_views ||= [] of Schema::BufferView
        images = root.images ||= [] of Schema::Image
        textures = root.textures ||= [] of Schema::Texture

        buf_idx = doc.buffers.size
        doc.buffers << bytes.as(Bytes?)
        root_buffers << Schema::Buffer.new(byte_length: bytes.size)

        bv_idx = views.size
        views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: bytes.size)

        img_idx = images.size
        images << Schema::Image.new(name: img_name, mime_type: mime, buffer_view: bv_idx)

        tex_idx = textures.size
        tex = Schema::Texture.new(name: img_name, sampler: sampler_idx)
        Schema::Extensions.set_texture_mime_extension!(tex, img_idx, mime)
        textures << tex

        {tex_idx, img_idx}
      end

      private def self.wire_material_slot!(mat : Schema::Material, slot : String, tex_idx : Int32) : Nil
        case slot
        when "basecolor"
          pbr = mat.pbr_metallic_roughness ||= Schema::PBRMetallicRoughness.new
          old = pbr.base_color_texture
          if old.nil?
            pbr.base_color_factor = [1.0, 1.0, 1.0, 1.0]
          end
          pbr.base_color_texture = Schema::TextureInfo.new(
            index: tex_idx,
            tex_coord: old.try(&.tex_coord),
            extensions: old.try(&.extensions),
            extras: old.try(&.extras)
          )
        when "normal"
          old = mat.normal_texture
          mat.normal_texture = Schema::NormalTextureInfo.new(
            index: tex_idx,
            tex_coord: old.try(&.tex_coord),
            scale: old.try(&.scale),
            extensions: old.try(&.extensions),
            extras: old.try(&.extras)
          )
        when "metallic_roughness"
          pbr = mat.pbr_metallic_roughness ||= Schema::PBRMetallicRoughness.new
          old = pbr.metallic_roughness_texture
          if old.nil?
            pbr.roughness_factor = 1.0
            pbr.metallic_factor = 1.0
          end
          pbr.metallic_roughness_texture = Schema::TextureInfo.new(
            index: tex_idx,
            tex_coord: old.try(&.tex_coord),
            extensions: old.try(&.extensions),
            extras: old.try(&.extras)
          )
        when "occlusion"
          old = mat.occlusion_texture
          mat.occlusion_texture = Schema::OcclusionTextureInfo.new(
            index: tex_idx,
            tex_coord: old.try(&.tex_coord),
            strength: old.try(&.strength),
            extensions: old.try(&.extensions),
            extras: old.try(&.extras)
          )
        when "orm"
          pbr = mat.pbr_metallic_roughness ||= Schema::PBRMetallicRoughness.new
          old_mr = pbr.metallic_roughness_texture
          if old_mr.nil?
            pbr.roughness_factor = 1.0
            pbr.metallic_factor = 1.0
          end
          pbr.metallic_roughness_texture = Schema::TextureInfo.new(
            index: tex_idx,
            tex_coord: old_mr.try(&.tex_coord),
            extensions: old_mr.try(&.extensions),
            extras: old_mr.try(&.extras)
          )
          old_occ = mat.occlusion_texture
          mat.occlusion_texture = Schema::OcclusionTextureInfo.new(
            index: tex_idx,
            tex_coord: old_occ.try(&.tex_coord),
            strength: old_occ.try(&.strength),
            extensions: old_occ.try(&.extensions),
            extras: old_occ.try(&.extras)
          )
        when "emissive"
          old = mat.emissive_texture
          mat.emissive_texture = Schema::TextureInfo.new(
            index: tex_idx,
            tex_coord: old.try(&.tex_coord),
            extensions: old.try(&.extensions),
            extras: old.try(&.extras)
          )
          ef = mat.emissive_factor
          if ef.nil? || ef.all? { |v| v <= 1e-6 }
            mat.emissive_factor = [1.0, 1.0, 1.0]
          end
        end
      end
    end
  end
end
