require "json"

module Facet
  module Transforms
    struct MatOptions
      getter match_globs : Array(String)
      getter roughness : Float64?
      getter roughness_min : Float64?
      getter roughness_max : Float64?
      getter metallic : Float64?
      getter metallic_min : Float64?
      getter metallic_max : Float64?
      getter double_sided : Bool?
      getter alpha_mode : String?
      getter alpha_cutoff : Float64?
      getter? strip_default_extensions : Bool
      getter remove_extensions : Array(String)
      getter bind_slots : Array(SlotBindingSpec)
      getter bind_orms : Array(OrmBindingSpec)
      getter? list_only : Bool

      def initialize(
        @match_globs : Array(String) = ["*"],
        @roughness : Float64? = nil,
        @roughness_min : Float64? = nil,
        @roughness_max : Float64? = nil,
        @metallic : Float64? = nil,
        @metallic_min : Float64? = nil,
        @metallic_max : Float64? = nil,
        @double_sided : Bool? = nil,
        @alpha_mode : String? = nil,
        @alpha_cutoff : Float64? = nil,
        @strip_default_extensions : Bool = false,
        @remove_extensions : Array(String) = [] of String,
        @bind_slots : Array(SlotBindingSpec) = [] of SlotBindingSpec,
        @bind_orms : Array(OrmBindingSpec) = [] of OrmBindingSpec,
        @list_only : Bool = false,
      )
      end
    end

    struct MatEntry
      include JSON::Serializable

      getter index : Int32
      getter name : String?
      getter roughness_factor : Float64
      getter metallic_factor : Float64
      getter? double_sided : Bool
      getter alpha_mode : String
      getter alpha_cutoff : Float64?
      getter extensions : Array(String)
      getter? modified : Bool

      def initialize(
        @index : Int32,
        @name : String?,
        @roughness_factor : Float64,
        @metallic_factor : Float64,
        @double_sided : Bool,
        @alpha_mode : String,
        @alpha_cutoff : Float64?,
        @extensions : Array(String),
        @modified : Bool,
      )
      end
    end

    struct MatReport
      include JSON::Serializable

      getter total_materials : Int32
      getter materials_matched : Int32
      getter materials_modified : Int32
      getter extensions_stripped : Int32
      getter textures_bound : Int32 = 0
      getter bound_slots : Array(BoundSlotInfo) = [] of BoundSlotInfo
      getter materials : Array(MatEntry)

      def initialize(
        @total_materials : Int32,
        @materials_matched : Int32,
        @materials_modified : Int32,
        @extensions_stripped : Int32,
        @materials : Array(MatEntry),
        @textures_bound : Int32 = 0,
        @bound_slots : Array(BoundSlotInfo) = [] of BoundSlotInfo,
      )
      end
    end

    module Mat
      VALID_ALPHA_MODES = {"OPAQUE", "MASK", "BLEND"}

      def self.apply(doc : Document, options : MatOptions = MatOptions.new) : MatReport
        validate_options!(options)

        root = doc.root
        mats = root.materials || [] of Schema::Material
        globs = options.match_globs.empty? ? ["*"] : options.match_globs

        matched = 0
        modified_indices = Set(Int32).new
        extensions_removed = 0
        bound_slots = [] of BoundSlotInfo
        entries = [] of MatEntry

        if !options.list_only? && (!options.bind_slots.empty? || !options.bind_orms.empty?)
          bound_slots = MaterialBind.bind_slots!(doc, options.bind_slots, options.bind_orms)
          bound_slots.each { |bs| modified_indices << bs.material_index }
          GraphRefs.compact_buffers(doc)
        end

        mats.each_with_index do |mat, idx|
          mat_name = mat.name || ""
          is_match = globs.any? { |pat| pat == "*" || Glob.match?(pat, mat_name) }
          matched += 1 if is_match

          mat_modified = false
          if is_match && !options.list_only?
            # PBR Metallic-Roughness edits
            need_pbr = !options.roughness.nil? ||
                       !options.roughness_min.nil? ||
                       !options.roughness_max.nil? ||
                       !options.metallic.nil? ||
                       !options.metallic_min.nil? ||
                       !options.metallic_max.nil?
            if need_pbr
              pbr = mat.pbr_metallic_roughness ||= Schema::PBRMetallicRoughness.new
              cur_rough = pbr.roughness_factor || 1.0
              new_rough = cur_rough
              if r = options.roughness
                new_rough = r
              end
              if rmin = options.roughness_min
                new_rough = rmin if new_rough < rmin
              end
              if rmax = options.roughness_max
                new_rough = rmax if new_rough > rmax
              end
              if pbr.roughness_factor.nil? || (new_rough - cur_rough).abs > 1e-7
                if !options.roughness.nil? || !options.roughness_min.nil? || !options.roughness_max.nil?
                  pbr.roughness_factor = new_rough
                  mat_modified = true
                end
              end

              cur_metal = pbr.metallic_factor || 1.0
              new_metal = cur_metal
              if m = options.metallic
                new_metal = m
              end
              if mmin = options.metallic_min
                new_metal = mmin if new_metal < mmin
              end
              if mmax = options.metallic_max
                new_metal = mmax if new_metal > mmax
              end
              if pbr.metallic_factor.nil? || (new_metal - cur_metal).abs > 1e-7
                if !options.metallic.nil? || !options.metallic_min.nil? || !options.metallic_max.nil?
                  pbr.metallic_factor = new_metal
                  mat_modified = true
                end
              end
            end

            unless (ds = options.double_sided).nil?
              if (mat.double_sided == true) != ds || mat.double_sided.nil?
                mat.double_sided = ds
                mat_modified = true
              end
            end

            if am = options.alpha_mode
              up = am.upcase
              if mat.alpha_mode != up
                mat.alpha_mode = up
                mat_modified = true
              end
            end

            if ac = options.alpha_cutoff
              if mat.alpha_cutoff != ac
                mat.alpha_cutoff = ac
                mat_modified = true
              end
            end

            if !options.remove_extensions.empty? && (exts = mat.extensions)
              options.remove_extensions.each do |ext_name|
                if exts.delete(ext_name)
                  extensions_removed += 1
                  mat_modified = true
                end
              end
              mat.extensions = nil if exts.empty?
            end
          end

          modified_indices << idx if mat_modified
        end

        if !options.list_only?
          if options.strip_default_extensions?
            # Track which materials lose default extensions before stripping
            before_exts = mats.map { |m| m.extensions.try(&.size) || 0 }
            extra = Prune.strip_default_extensions!(doc)
            if extra > 0
              extensions_removed += extra
              mats.each_with_index do |m, idx|
                after_sz = m.extensions.try(&.size) || 0
                modified_indices << idx if after_sz < before_exts[idx]
              end
            end
          elsif extensions_removed > 0
            Prune.clean_extensions_used!(root)
          end
        end

        mats.each_with_index do |mat, idx|
          pbr = mat.pbr_metallic_roughness
          rough = pbr.try(&.roughness_factor) || 1.0
          metal = pbr.try(&.metallic_factor) || 1.0
          ds = mat.double_sided == true
          am = mat.alpha_mode || "OPAQUE"
          ac = mat.alpha_cutoff
          ext_names = mat.extensions.try(&.keys.sort!) || [] of String
          entries << MatEntry.new(
            index: idx,
            name: mat.name,
            roughness_factor: rough.round(4),
            metallic_factor: metal.round(4),
            double_sided: ds,
            alpha_mode: am,
            alpha_cutoff: ac,
            extensions: ext_names,
            modified: !options.list_only? && modified_indices.includes?(idx)
          )
        end

        MatReport.new(
          total_materials: mats.size,
          materials_matched: matched,
          materials_modified: modified_indices.size,
          extensions_stripped: extensions_removed,
          materials: entries,
          textures_bound: bound_slots.size,
          bound_slots: bound_slots
        )
      end

      private def self.validate_options!(options : MatOptions) : Nil
        if r = options.roughness
          raise ValidationError.new("--roughness must be in [0.0, 1.0]") if r < 0.0 || r > 1.0 || !r.finite?
        end
        if rmin = options.roughness_min
          raise ValidationError.new("--roughness-min must be in [0.0, 1.0]") if rmin < 0.0 || rmin > 1.0 || !rmin.finite?
        end
        if rmax = options.roughness_max
          raise ValidationError.new("--roughness-max must be in [0.0, 1.0]") if rmax < 0.0 || rmax > 1.0 || !rmax.finite?
        end
        if (rmin = options.roughness_min) && (rmax = options.roughness_max) && rmin > rmax
          raise ValidationError.new("--roughness-min (#{rmin}) cannot exceed --roughness-max (#{rmax})")
        end
        if m = options.metallic
          raise ValidationError.new("--metallic must be in [0.0, 1.0]") if m < 0.0 || m > 1.0 || !m.finite?
        end
        if mmin = options.metallic_min
          raise ValidationError.new("--metallic-min must be in [0.0, 1.0]") if mmin < 0.0 || mmin > 1.0 || !mmin.finite?
        end
        if mmax = options.metallic_max
          raise ValidationError.new("--metallic-max must be in [0.0, 1.0]") if mmax < 0.0 || mmax > 1.0 || !mmax.finite?
        end
        if (mmin = options.metallic_min) && (mmax = options.metallic_max) && mmin > mmax
          raise ValidationError.new("--metallic-min (#{mmin}) cannot exceed --metallic-max (#{mmax})")
        end
        if am = options.alpha_mode
          unless VALID_ALPHA_MODES.includes?(am.upcase)
            raise ValidationError.new("Invalid --alpha-mode '#{am}' (expected OPAQUE, MASK, or BLEND)")
          end
        end
        if ac = options.alpha_cutoff
          raise ValidationError.new("--alpha-cutoff must be >= 0.0") if ac < 0.0 || !ac.finite?
        end
      end
    end
  end
end
