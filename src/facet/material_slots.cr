module Facet
  # Resolves glTF material texture slot bindings (basecolor, orm, normal, emissive) to image indices.
  module MaterialSlots
    VALID_SLOTS = {"basecolor", "orm", "normal", "emissive"}

    record Binding,
      material_index : Int32,
      material_name : String?,
      slot : String,
      texture_index : Int32,
      image_index : Int32

    def self.normalize_slot(raw : String) : String
      case raw.strip.downcase
      when "basecolor", "base_color", "color", "albedo"
        "basecolor"
      when "orm", "metallic_roughness", "metallicroughness", "occlusion"
        "orm"
      when "normal", "normal_map"
        "normal"
      when "emissive"
        "emissive"
      else
        raise ValidationError.new("Invalid material slot '#{raw}' (expected basecolor, orm, normal, or emissive)")
      end
    end

    def self.material_matches?(mat_name : String?, glob : String) : Bool
      name = mat_name || ""
      glob == "*" || Glob.match?(glob, name)
    end

    def self.bindings(root : Schema::Root) : Array(Binding)
      materials = root.materials
      textures = root.textures
      images = root.images
      return [] of Binding unless materials && textures && images

      result = [] of Binding
      seen_orm = Set({Int32, Int32, Int32}).new

      materials.each_with_index do |mat, mat_idx|
        if pbr = mat.pbr_metallic_roughness
          if bc = pbr.base_color_texture
            add_binding(result, textures, images.size, mat_idx, mat.name, "basecolor", bc.index, nil)
          end
          if mr = pbr.metallic_roughness_texture
            add_binding(result, textures, images.size, mat_idx, mat.name, "orm", mr.index, seen_orm)
          end
        end
        if ot = mat.occlusion_texture
          add_binding(result, textures, images.size, mat_idx, mat.name, "orm", ot.index, seen_orm)
        end
        if nt = mat.normal_texture
          add_binding(result, textures, images.size, mat_idx, mat.name, "normal", nt.index, nil)
        end
        if et = mat.emissive_texture
          add_binding(result, textures, images.size, mat_idx, mat.name, "emissive", et.index, nil)
        end
      end

      result
    end

    def self.resolve_image_indices(
      root : Schema::Root,
      material_globs : Array(String),
      slots : Array(String),
    ) : Hash(Int32, Array(Binding))
      norm_slots = slots.map { |s| normalize_slot(s) }
      globs = material_globs.reject(&.empty?)

      matched = Hash(Int32, Array(Binding)).new
      bindings(root).each do |b|
        if !globs.empty?
          next unless globs.any? { |g| material_matches?(b.material_name, g) }
        end
        if !norm_slots.empty?
          next unless norm_slots.includes?(b.slot)
        end
        (matched[b.image_index] ||= [] of Binding) << b
      end
      matched
    end

    def self.parse_material_slot_spec(spec : String) : {String, String, String}
      eq = spec.index('=')
      unless eq && eq > 0 && eq < spec.size - 1
        raise ValidationError.new("Invalid --material-slot specification '#{spec}' (expected MAT_GLOB:SLOT=FILE)")
      end
      lhs = spec[0...eq]
      file_path = spec[(eq + 1)..]
      colon = lhs.rindex(':')
      unless colon && colon > 0 && colon < lhs.size - 1
        raise ValidationError.new("Invalid --material-slot specification '#{spec}' (expected MAT_GLOB:SLOT=FILE)")
      end
      mat_glob = lhs[0...colon]
      slot_raw = lhs[(colon + 1)..]
      if mat_glob.empty? || slot_raw.empty? || file_path.empty?
        raise ValidationError.new("Invalid --material-slot specification '#{spec}' (expected MAT_GLOB:SLOT=FILE)")
      end
      {mat_glob, normalize_slot(slot_raw), file_path}
    end

    private def self.add_binding(
      out_list : Array(Binding),
      textures : Array(Schema::Texture),
      image_count : Int32,
      mat_idx : Int32,
      mat_name : String?,
      slot : String,
      tex_idx : Int32,
      seen_orm : Set({Int32, Int32, Int32})?,
    ) : Nil
      return if tex_idx < 0 || tex_idx >= textures.size
      img_idx = Schema::Extensions.texture_effective_source(textures[tex_idx])
      return unless img_idx && img_idx >= 0 && img_idx < image_count
      if seen = seen_orm
        key = {mat_idx, tex_idx, img_idx}
        return if seen.includes?(key)
        seen << key
      end
      out_list << Binding.new(
        material_index: mat_idx,
        material_name: mat_name,
        slot: slot,
        texture_index: tex_idx,
        image_index: img_idx
      )
    end
  end
end
