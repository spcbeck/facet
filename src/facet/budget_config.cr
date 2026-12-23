require "json"

module Facet
  module BudgetConfig
    class RuleConfig
      include JSON::Serializable

      property match : String?
      property max_triangles : String | Int64?
      property min_triangles : String | Int64?
      property max_draw_calls : Int32?
      property max_texture_size : Int32?
      property max_file_size : String | Int64?
      property require_pow2 : Bool?
      property strict : Bool?
      property deep : Bool?
      property require_nodes : Array(String)?
      property require_animations : Array(String)?
      property require_normals : Bool?
      property require_uvs : String?
      property target_length : Float64?
      property length_axis : String | Int32?
      property length_tol : Float64?
      property no_anim_overlaps : Bool?
      property check_animation_overlaps : Bool?
      property forbid_node_prefixes : Array(String)?
      property require_node_prefixes : Hash(String, Int32) | Array(String)?
      property check_uv_bounds : Bool?
      property min_uv_utilization : Float64?
      property check_degenerate_tris : Bool?
      property check_textures : Bool?
      property check_normal_maps : Bool?
      property min_texture_std : Float64?
      property max_uv_overlap : Float64?
      property min_texel_density : Float64?
      property max_texel_density : Float64?
      property check_non_manifold : Bool?
      property include_metrics : Bool?
      property max_splats : String | Int64?
      property forbid_uncompressed_splats : Bool?
      property require_physics_collider : Bool?
      property min_y : Float64?
      property max_y : Float64?
      property y_tol : Float64?
      property center_x_tol : Float64?
      property center_z_tol : Float64?
      property require_material_prefixes : Hash(String, Int32) | Array(String)?
      property require_materials : Array(String)?
      property forbid_material_prefixes : Array(String)?
      property forbid_material_regexes : Array(String)?
      property min_y_min : Float64?
      property min_y_max : Float64?
      property max_y_min : Float64?
      property max_y_max : Float64?
      property forbid_untextured_materials : Bool?
      property allow_untextured_materials : Array(String)?
      property check_watertight : Bool?
      property check_sliver_tris : Bool?
      property sliver_aspect_ratio : Float64?
      property max_material_slots : Int32?
      property max_bone_influences : Int32?
      property require_single_root_bone : Bool?
      property check_uv1_non_overlap : Bool?
      property max_uv1_overlap : Float64?
      property require_tangents : Bool?

      def initialize(
        @match : String? = nil,
        @max_triangles : String | Int64? = nil,
        @min_triangles : String | Int64? = nil,
        @max_draw_calls : Int32? = nil,
        @max_texture_size : Int32? = nil,
        @max_file_size : String | Int64? = nil,
        @require_pow2 : Bool? = nil,
        @strict : Bool? = nil,
        @deep : Bool? = nil,
        @require_nodes : Array(String)? = nil,
        @require_animations : Array(String)? = nil,
        @require_normals : Bool? = nil,
        @require_uvs : String? = nil,
        @target_length : Float64? = nil,
        @length_axis : String | Int32? = nil,
        @length_tol : Float64? = nil,
        @no_anim_overlaps : Bool? = nil,
        @check_animation_overlaps : Bool? = nil,
        @forbid_node_prefixes : Array(String)? = nil,
        @require_node_prefixes : Hash(String, Int32) | Array(String)? = nil,
        @check_uv_bounds : Bool? = nil,
        @min_uv_utilization : Float64? = nil,
        @check_degenerate_tris : Bool? = nil,
        @check_textures : Bool? = nil,
        @check_normal_maps : Bool? = nil,
        @min_texture_std : Float64? = nil,
        @max_uv_overlap : Float64? = nil,
        @min_texel_density : Float64? = nil,
        @max_texel_density : Float64? = nil,
        @check_non_manifold : Bool? = nil,
        @include_metrics : Bool? = nil,
        @max_splats : String | Int64? = nil,
        @forbid_uncompressed_splats : Bool? = nil,
        @require_physics_collider : Bool? = nil,
        @min_y : Float64? = nil,
        @max_y : Float64? = nil,
        @y_tol : Float64? = nil,
        @center_x_tol : Float64? = nil,
        @center_z_tol : Float64? = nil,
        @require_material_prefixes : Hash(String, Int32) | Array(String)? = nil,
        @require_materials : Array(String)? = nil,
        @forbid_material_prefixes : Array(String)? = nil,
        @forbid_material_regexes : Array(String)? = nil,
        @min_y_min : Float64? = nil,
        @min_y_max : Float64? = nil,
        @max_y_min : Float64? = nil,
        @max_y_max : Float64? = nil,
        @forbid_untextured_materials : Bool? = nil,
        @allow_untextured_materials : Array(String)? = nil,
        @check_watertight : Bool? = nil,
        @check_sliver_tris : Bool? = nil,
        @sliver_aspect_ratio : Float64? = nil,
        @max_material_slots : Int32? = nil,
        @max_bone_influences : Int32? = nil,
        @require_single_root_bone : Bool? = nil,
        @check_uv1_non_overlap : Bool? = nil,
        @max_uv1_overlap : Float64? = nil,
        @require_tangents : Bool? = nil,
      )
      end
    end

    class BudgetConfigFile
      include JSON::Serializable

      property defaults : RuleConfig?
      property rules : Array(RuleConfig)?

      def initialize(@defaults : RuleConfig? = nil, @rules : Array(RuleConfig)? = nil)
      end
    end

    def self.load(path : String) : BudgetConfigFile
      if !File.exists?(path) || File.directory?(path)
        raise IOError.new("Budget config file not found: #{path}")
      end
      BudgetConfigFile.from_json(File.read(path))
    rescue ex : JSON::Error
      raise ParseError.new("Invalid budget config JSON in #{path}: #{ex.message}")
    end

    def self.resolve_for(
      file_path : String,
      config_file : BudgetConfigFile,
      cli_overrides : Checker::CheckConfig = Checker::CheckConfig.new,
      cli_set : Set(String) = Set(String).new,
    ) : Checker::CheckConfig
      merged = RuleConfig.new

      if defs = config_file.defaults
        apply_rule(merged, defs)
      end

      if rules = config_file.rules
        rules.each do |rule|
          if pat = rule.match
            if Glob.match?(pat, file_path)
              apply_rule(merged, rule)
            end
          end
        end
      end

      max_tris = if cli_set.includes?("max_triangles")
                   cli_overrides.max_triangles
                 else
                   parse_count_opt(merged.max_triangles)
                 end

      min_tris = if cli_set.includes?("min_triangles")
                   cli_overrides.min_triangles
                 else
                   parse_count_opt(merged.min_triangles)
                 end

      max_dc = cli_set.includes?("max_draw_calls") ? cli_overrides.max_draw_calls : merged.max_draw_calls
      max_tex = cli_set.includes?("max_texture_size") ? cli_overrides.max_texture_size : merged.max_texture_size

      max_bytes = if cli_set.includes?("max_file_size")
                    cli_overrides.max_file_size
                  else
                    parse_bytes_opt(merged.max_file_size)
                  end

      req_pow2 = cli_set.includes?("require_pow2") ? cli_overrides.require_pow2? : (merged.require_pow2 == true)
      strict = cli_set.includes?("strict") ? cli_overrides.strict? : (merged.strict == true)
      deep = cli_set.includes?("deep") ? cli_overrides.deep? : (merged.deep == true)

      req_nodes = cli_set.includes?("require_nodes") ? cli_overrides.require_nodes : (merged.require_nodes || [] of String)
      req_anims = cli_set.includes?("require_animations") ? cli_overrides.require_animations : (merged.require_animations || [] of String)
      req_normals = cli_set.includes?("require_normals") ? cli_overrides.require_normals? : (merged.require_normals == true)
      req_uvs = cli_set.includes?("require_uvs") ? cli_overrides.require_uvs : merged.require_uvs

      target_len = cli_set.includes?("target_length") ? cli_overrides.target_length : merged.target_length
      axis = if cli_set.includes?("length_axis")
               cli_overrides.length_axis
             else
               parse_axis_opt(merged.length_axis)
             end
      tol = cli_set.includes?("length_tol") ? cli_overrides.length_tol : (merged.length_tol || cli_overrides.length_tol)
      no_overlaps = cli_set.includes?("check_animation_overlaps") ? cli_overrides.check_animation_overlaps? : (merged.no_anim_overlaps == true || merged.check_animation_overlaps == true)
      forbid_pref = cli_set.includes?("forbid_node_prefixes") ? cli_overrides.forbid_node_prefixes : (merged.forbid_node_prefixes || [] of String)
      req_pref = cli_set.includes?("require_node_prefixes") ? cli_overrides.require_node_prefixes : parse_node_prefixes_opt(merged.require_node_prefixes)
      uv_bounds = cli_set.includes?("check_uv_bounds") ? cli_overrides.check_uv_bounds? : (merged.check_uv_bounds == true)
      min_uv_util = cli_set.includes?("min_uv_utilization") ? cli_overrides.min_uv_utilization : merged.min_uv_utilization
      deg_tris = cli_set.includes?("check_degenerate_tris") ? cli_overrides.check_degenerate_tris? : (merged.check_degenerate_tris == true)
      chk_tex = cli_set.includes?("check_textures") ? cli_overrides.check_textures? : (merged.check_textures == true)
      chk_norm = cli_set.includes?("check_normal_maps") ? cli_overrides.check_normal_maps? : (merged.check_normal_maps == true)
      min_tex_std = cli_set.includes?("min_texture_std") ? cli_overrides.min_texture_std : (merged.min_texture_std || cli_overrides.min_texture_std)
      max_uv_ov = cli_set.includes?("max_uv_overlap") ? cli_overrides.max_uv_overlap : merged.max_uv_overlap
      min_td = cli_set.includes?("min_texel_density") ? cli_overrides.min_texel_density : merged.min_texel_density
      max_td = cli_set.includes?("max_texel_density") ? cli_overrides.max_texel_density : merged.max_texel_density
      chk_nm = cli_set.includes?("check_non_manifold") ? cli_overrides.check_non_manifold? : (merged.check_non_manifold == true)
      inc_metrics = cli_set.includes?("include_metrics") ? cli_overrides.include_metrics? : (merged.include_metrics == true || cli_overrides.include_metrics?)
      max_splats = cli_set.includes?("max_splats") ? cli_overrides.max_splats : parse_count_opt(merged.max_splats)
      forbid_uncomp_splats = cli_set.includes?("forbid_uncompressed_splats") ? cli_overrides.forbid_uncompressed_splats? : (merged.forbid_uncompressed_splats == true)
      req_phys = cli_set.includes?("require_physics_collider") ? cli_overrides.require_physics_collider? : (merged.require_physics_collider == true)
      min_y = cli_set.includes?("min_y") ? cli_overrides.min_y : merged.min_y
      max_y = cli_set.includes?("max_y") ? cli_overrides.max_y : merged.max_y
      y_tol = cli_set.includes?("y_tol") ? cli_overrides.y_tol : (merged.y_tol || cli_overrides.y_tol)
      cx_tol = cli_set.includes?("center_x_tol") ? cli_overrides.center_x_tol : merged.center_x_tol
      cz_tol = cli_set.includes?("center_z_tol") ? cli_overrides.center_z_tol : merged.center_z_tol
      req_mat_pref = cli_set.includes?("require_material_prefixes") ? cli_overrides.require_material_prefixes : parse_node_prefixes_opt(merged.require_material_prefixes)
      req_mats = cli_set.includes?("require_materials") ? cli_overrides.require_materials : (merged.require_materials || [] of String)
      forbid_mat_pref = cli_set.includes?("forbid_material_prefixes") ? cli_overrides.forbid_material_prefixes : (merged.forbid_material_prefixes || [] of String)
      forbid_mat_re = cli_set.includes?("forbid_material_regexes") ? cli_overrides.forbid_material_regexes : (merged.forbid_material_regexes || [] of String)
      min_y_min = cli_set.includes?("min_y_min") ? cli_overrides.min_y_min : merged.min_y_min
      min_y_max = cli_set.includes?("min_y_max") ? cli_overrides.min_y_max : merged.min_y_max
      max_y_min = cli_set.includes?("max_y_min") ? cli_overrides.max_y_min : merged.max_y_min
      max_y_max = cli_set.includes?("max_y_max") ? cli_overrides.max_y_max : merged.max_y_max
      forbid_untex = cli_set.includes?("forbid_untextured_materials") ? cli_overrides.forbid_untextured_materials? : (merged.forbid_untextured_materials == true)
      allow_untex = cli_set.includes?("allow_untextured_materials") ? cli_overrides.allow_untextured_materials : (merged.allow_untextured_materials || [] of String)
      chk_wt = cli_set.includes?("check_watertight") ? cli_overrides.check_watertight? : (merged.check_watertight == true)
      chk_sliv = cli_set.includes?("check_sliver_tris") ? cli_overrides.check_sliver_tris? : (merged.check_sliver_tris == true)
      sliv_ar = cli_set.includes?("sliver_aspect_ratio") ? cli_overrides.sliver_aspect_ratio : (merged.sliver_aspect_ratio || cli_overrides.sliver_aspect_ratio)
      max_slots = cli_set.includes?("max_material_slots") ? cli_overrides.max_material_slots : merged.max_material_slots
      max_inf = cli_set.includes?("max_bone_influences") ? cli_overrides.max_bone_influences : merged.max_bone_influences
      req_single_root = cli_set.includes?("require_single_root_bone") ? cli_overrides.require_single_root_bone? : (merged.require_single_root_bone == true)
      chk_uv1 = cli_set.includes?("check_uv1_non_overlap") ? cli_overrides.check_uv1_non_overlap? : (merged.check_uv1_non_overlap == true)
      max_uv1 = cli_set.includes?("max_uv1_overlap") ? cli_overrides.max_uv1_overlap : (merged.max_uv1_overlap || cli_overrides.max_uv1_overlap)
      req_tan = cli_set.includes?("require_tangents") ? cli_overrides.require_tangents? : (merged.require_tangents == true)

      forbid_mat_re.each do |pat|
        next if pat.empty?
        begin
          Regex.new(pat)
        rescue ex : ArgumentError
          raise ValidationError.new("Invalid forbid_material_regexes pattern '#{pat}' in budget config: #{ex.message}")
        end
      end
      if min_y_min && min_y_max && min_y_min > min_y_max
        raise ValidationError.new("Invalid Y-bound range in budget config: min_y_min (#{min_y_min}) cannot exceed min_y_max (#{min_y_max})")
      end
      if max_y_min && max_y_max && max_y_min > max_y_max
        raise ValidationError.new("Invalid Y-bound range in budget config: max_y_min (#{max_y_min}) cannot exceed max_y_max (#{max_y_max})")
      end

      Checker::CheckConfig.new(
        max_triangles: max_tris,
        min_triangles: min_tris,
        max_draw_calls: max_dc,
        max_texture_size: max_tex,
        max_file_size: max_bytes,
        require_pow2: req_pow2,
        strict: strict,
        deep: deep,
        require_nodes: req_nodes,
        require_animations: req_anims,
        require_normals: req_normals,
        require_uvs: req_uvs,
        target_length: target_len,
        length_axis: axis,
        length_tol: tol,
        check_animation_overlaps: no_overlaps,
        forbid_node_prefixes: forbid_pref,
        require_node_prefixes: req_pref,
        check_uv_bounds: uv_bounds,
        min_uv_utilization: min_uv_util,
        check_degenerate_tris: deg_tris,
        check_textures: chk_tex,
        check_normal_maps: chk_norm,
        min_texture_std: min_tex_std,
        max_uv_overlap: max_uv_ov,
        min_texel_density: min_td,
        max_texel_density: max_td,
        check_non_manifold: chk_nm,
        include_metrics: inc_metrics,
        max_splats: max_splats,
        forbid_uncompressed_splats: forbid_uncomp_splats,
        require_physics_collider: req_phys,
        min_y: min_y,
        max_y: max_y,
        y_tol: y_tol,
        center_x_tol: cx_tol,
        center_z_tol: cz_tol,
        require_material_prefixes: req_mat_pref,
        require_materials: req_mats,
        forbid_material_prefixes: forbid_mat_pref,
        forbid_material_regexes: forbid_mat_re,
        min_y_min: min_y_min,
        min_y_max: min_y_max,
        max_y_min: max_y_min,
        max_y_max: max_y_max,
        forbid_untextured_materials: forbid_untex,
        allow_untextured_materials: allow_untex,
        check_watertight: chk_wt,
        check_sliver_tris: chk_sliv,
        sliver_aspect_ratio: sliv_ar,
        max_material_slots: max_slots,
        max_bone_influences: max_inf,
        require_single_root_bone: req_single_root,
        check_uv1_non_overlap: chk_uv1,
        max_uv1_overlap: max_uv1,
        require_tangents: req_tan
      )
    end

    def self.glob_match?(pattern : String, path : String) : Bool
      Glob.match?(pattern, path)
    end

    private def self.apply_rule(dst : RuleConfig, src : RuleConfig) : Nil
      dst.max_triangles = src.max_triangles unless src.max_triangles.nil?
      dst.min_triangles = src.min_triangles unless src.min_triangles.nil?
      dst.max_draw_calls = src.max_draw_calls unless src.max_draw_calls.nil?
      dst.max_texture_size = src.max_texture_size unless src.max_texture_size.nil?
      dst.max_file_size = src.max_file_size unless src.max_file_size.nil?
      dst.require_pow2 = src.require_pow2 unless src.require_pow2.nil?
      dst.strict = src.strict unless src.strict.nil?
      dst.deep = src.deep unless src.deep.nil?
      dst.require_nodes = src.require_nodes unless src.require_nodes.nil?
      dst.require_animations = src.require_animations unless src.require_animations.nil?
      dst.require_normals = src.require_normals unless src.require_normals.nil?
      dst.require_uvs = src.require_uvs unless src.require_uvs.nil?
      dst.target_length = src.target_length unless src.target_length.nil?
      dst.length_axis = src.length_axis unless src.length_axis.nil?
      dst.length_tol = src.length_tol unless src.length_tol.nil?
      dst.no_anim_overlaps = src.no_anim_overlaps unless src.no_anim_overlaps.nil?
      dst.check_animation_overlaps = src.check_animation_overlaps unless src.check_animation_overlaps.nil?
      dst.forbid_node_prefixes = src.forbid_node_prefixes unless src.forbid_node_prefixes.nil?
      dst.require_node_prefixes = src.require_node_prefixes unless src.require_node_prefixes.nil?
      dst.check_uv_bounds = src.check_uv_bounds unless src.check_uv_bounds.nil?
      dst.min_uv_utilization = src.min_uv_utilization unless src.min_uv_utilization.nil?
      dst.check_degenerate_tris = src.check_degenerate_tris unless src.check_degenerate_tris.nil?
      dst.check_textures = src.check_textures unless src.check_textures.nil?
      dst.check_normal_maps = src.check_normal_maps unless src.check_normal_maps.nil?
      dst.min_texture_std = src.min_texture_std unless src.min_texture_std.nil?
      dst.max_uv_overlap = src.max_uv_overlap unless src.max_uv_overlap.nil?
      dst.min_texel_density = src.min_texel_density unless src.min_texel_density.nil?
      dst.max_texel_density = src.max_texel_density unless src.max_texel_density.nil?
      dst.check_non_manifold = src.check_non_manifold unless src.check_non_manifold.nil?
      dst.include_metrics = src.include_metrics unless src.include_metrics.nil?
      dst.max_splats = src.max_splats unless src.max_splats.nil?
      dst.forbid_uncompressed_splats = src.forbid_uncompressed_splats unless src.forbid_uncompressed_splats.nil?
      dst.require_physics_collider = src.require_physics_collider unless src.require_physics_collider.nil?
      dst.min_y = src.min_y unless src.min_y.nil?
      dst.max_y = src.max_y unless src.max_y.nil?
      dst.y_tol = src.y_tol unless src.y_tol.nil?
      dst.center_x_tol = src.center_x_tol unless src.center_x_tol.nil?
      dst.center_z_tol = src.center_z_tol unless src.center_z_tol.nil?
      dst.require_material_prefixes = src.require_material_prefixes unless src.require_material_prefixes.nil?
      dst.require_materials = src.require_materials unless src.require_materials.nil?
      dst.forbid_material_prefixes = src.forbid_material_prefixes unless src.forbid_material_prefixes.nil?
      dst.forbid_material_regexes = src.forbid_material_regexes unless src.forbid_material_regexes.nil?
      dst.min_y_min = src.min_y_min unless src.min_y_min.nil?
      dst.min_y_max = src.min_y_max unless src.min_y_max.nil?
      dst.max_y_min = src.max_y_min unless src.max_y_min.nil?
      dst.max_y_max = src.max_y_max unless src.max_y_max.nil?
      dst.forbid_untextured_materials = src.forbid_untextured_materials unless src.forbid_untextured_materials.nil?
      dst.allow_untextured_materials = src.allow_untextured_materials unless src.allow_untextured_materials.nil?
      dst.check_watertight = src.check_watertight unless src.check_watertight.nil?
      dst.check_sliver_tris = src.check_sliver_tris unless src.check_sliver_tris.nil?
      dst.sliver_aspect_ratio = src.sliver_aspect_ratio unless src.sliver_aspect_ratio.nil?
      dst.max_material_slots = src.max_material_slots unless src.max_material_slots.nil?
      dst.max_bone_influences = src.max_bone_influences unless src.max_bone_influences.nil?
      dst.require_single_root_bone = src.require_single_root_bone unless src.require_single_root_bone.nil?
      dst.check_uv1_non_overlap = src.check_uv1_non_overlap unless src.check_uv1_non_overlap.nil?
      dst.max_uv1_overlap = src.max_uv1_overlap unless src.max_uv1_overlap.nil?
      dst.require_tangents = src.require_tangents unless src.require_tangents.nil?
    end

    private def self.parse_node_prefixes_opt(val : Hash(String, Int32) | Array(String)?) : Hash(String, Int32)
      case val
      when Nil
        Hash(String, Int32).new
      when Hash(String, Int32)
        val
      when Array(String)
        out = Hash(String, Int32).new
        val.each do |entry|
          if eq_idx = entry.rindex('=')
            pref = entry[0...eq_idx]
            min_val = entry[(eq_idx + 1)..].to_i32?
            if !pref.empty? && min_val && min_val >= 0
              out[pref] = min_val
            else
              raise ValidationError.new("Invalid require_node_prefixes entry '#{entry}' in budget config (expected PREFIX=MIN)")
            end
          elsif !entry.empty?
            out[entry] = 1
          end
        end
        out
      else
        Hash(String, Int32).new
      end
    end

    private def self.parse_count_opt(val : String | Int64?) : Int64?
      case val
      when Nil    then nil
      when Int64  then val
      when String then Checker.parse_count(val)
      end
    rescue ex : ArgumentError
      raise ValidationError.new(ex.message || "Invalid count in budget config")
    end

    private def self.parse_bytes_opt(val : String | Int64?) : Int64?
      case val
      when Nil    then nil
      when Int64  then val
      when String then Checker.parse_bytes(val)
      end
    rescue ex : ArgumentError
      raise ValidationError.new(ex.message || "Invalid byte size in budget config")
    end

    private def self.parse_axis_opt(val : String | Int32?) : Int32
      case val
      when Nil   then 2
      when Int32 then val
      when String
        case val.downcase
        when "x", "0" then 0
        when "y", "1" then 1
        when "z", "2" then 2
        else
          raise ValidationError.new("Invalid length_axis '#{val}' in budget config")
        end
      else
        2
      end
    end
  end
end
