require "json"

module Facet
  module PipelineConfig
    class PipelineRule
      include JSON::Serializable

      property match : String?
      property exclude : Array(String)?
      property dedup : Bool?
      property weld : Bool?
      property weld_tolerance : Float64?
      property reorder : Bool?
      property join : Bool?
      property join_keep_nodes : Bool?
      property join_keep_largest_name : Bool?
      property preserve_prefixes : Array(String)?
      property preserve_nodes : Array(String)?
      property preserve_globs : Array(String)?
      property preserve_markers : Array(String)?
      property preserve_materials : Array(String)?
      property merge_identical_anims : Bool?
      property anim_resample : Bool?
      property anim_tolerance : Float64?
      property simplify_ratio : Float64?
      property simplify_error : Float64?
      property simplify_lock_border : Bool?
      property simplify_skip_materials : Array(String)?
      property simplify_protect_prefixes : Array(String)?
      property tangents : Bool?
      property prune : Bool?
      property strip_default_extensions : Bool?
      property max_texture_size : Int32?
      property color_max_size : Int32?
      property normal_max_size : Int32?
      property orm_max_size : Int32?
      property emissive_max_size : Int32?
      property format : String?
      property quality : Int32?
      property filter : String?
      property pow2 : Bool?
      property lossless : Bool?
      property lossless_data : Bool?
      property ktx2_mode : String?
      property renormalize_normals : Bool?
      property quantize : Bool?
      property compress : Bool?
      property emit_lods : Bool?
      property lod_tiers : String?
      property lod_error : Float64?
      property lod_lock_border : Bool?
      property lod_join : Bool?
      property lod_preserve_prefixes : Array(String)?
      property lod_preserve_globs : Array(String)?
      property lod_preserve_markers : Array(String)?
      property lod_preserve_materials : Array(String)?
      property lod_merge_identical_anims : Bool?
      property lod_skip_materials : Array(String)?
      property lod_protect_prefixes : Array(String)?
      property lod_output_dir : String?
      property lod_remesh_resolution : Int32?

      def initialize(
        @match : String? = nil,
        @exclude : Array(String)? = nil,
        @dedup : Bool? = nil,
        @weld : Bool? = nil,
        @weld_tolerance : Float64? = nil,
        @reorder : Bool? = nil,
        @join : Bool? = nil,
        @join_keep_nodes : Bool? = nil,
        @join_keep_largest_name : Bool? = nil,
        @preserve_prefixes : Array(String)? = nil,
        @preserve_nodes : Array(String)? = nil,
        @preserve_globs : Array(String)? = nil,
        @preserve_markers : Array(String)? = nil,
        @preserve_materials : Array(String)? = nil,
        @merge_identical_anims : Bool? = nil,
        @anim_resample : Bool? = nil,
        @anim_tolerance : Float64? = nil,
        @simplify_ratio : Float64? = nil,
        @simplify_error : Float64? = nil,
        @simplify_lock_border : Bool? = nil,
        @simplify_skip_materials : Array(String)? = nil,
        @simplify_protect_prefixes : Array(String)? = nil,
        @tangents : Bool? = nil,
        @prune : Bool? = nil,
        @strip_default_extensions : Bool? = nil,
        @max_texture_size : Int32? = nil,
        @color_max_size : Int32? = nil,
        @normal_max_size : Int32? = nil,
        @orm_max_size : Int32? = nil,
        @emissive_max_size : Int32? = nil,
        @format : String? = nil,
        @quality : Int32? = nil,
        @filter : String? = nil,
        @pow2 : Bool? = nil,
        @lossless : Bool? = nil,
        @lossless_data : Bool? = nil,
        @ktx2_mode : String? = nil,
        @renormalize_normals : Bool? = nil,
        @quantize : Bool? = nil,
        @compress : Bool? = nil,
        @emit_lods : Bool? = nil,
        @lod_tiers : String? = nil,
        @lod_error : Float64? = nil,
        @lod_lock_border : Bool? = nil,
        @lod_join : Bool? = nil,
        @lod_preserve_prefixes : Array(String)? = nil,
        @lod_preserve_globs : Array(String)? = nil,
        @lod_preserve_markers : Array(String)? = nil,
        @lod_preserve_materials : Array(String)? = nil,
        @lod_merge_identical_anims : Bool? = nil,
        @lod_skip_materials : Array(String)? = nil,
        @lod_protect_prefixes : Array(String)? = nil,
        @lod_output_dir : String? = nil,
        @lod_remesh_resolution : Int32? = nil,
      )
      end
    end

    class PipelineConfigFile
      include JSON::Serializable

      property defaults : PipelineRule?
      property rules : Array(PipelineRule)?
      property exclude : Array(String)?

      def initialize(
        @defaults : PipelineRule? = nil,
        @rules : Array(PipelineRule)? = nil,
        @exclude : Array(String)? = nil,
      )
      end
    end

    def self.load(path : String) : PipelineConfigFile
      if !File.exists?(path) || File.directory?(path)
        raise IOError.new("Pipeline config file not found: #{path}")
      end
      PipelineConfigFile.from_json(File.read(path))
    rescue ex : JSON::Error
      raise ParseError.new("Invalid pipeline config JSON in #{path}: #{ex.message}")
    end

    def self.excluded?(file_path : String, config_file : PipelineConfigFile) : Bool
      if global_ex = config_file.exclude
        return true if global_ex.any? { |pat| Glob.match?(pat, file_path) }
      end
      false
    end

    private def self.merge_rules_for(file_path : String, config_file : PipelineConfigFile) : PipelineRule
      merged = PipelineRule.new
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
      merged
    end

    def self.resolve_optimize(
      file_path : String,
      config_file : PipelineConfigFile,
      cli_overrides : Transforms::OptimizeOptions = Transforms::OptimizeOptions.new,
      cli_set : Set(String) = Set(String).new,
    ) : Transforms::OptimizeOptions
      merged = merge_rules_for(file_path, config_file)

      dedup = cli_set.includes?("dedup") ? cli_overrides.dedup? : (merged.dedup.nil? ? cli_overrides.dedup? : merged.dedup == true)
      weld = cli_set.includes?("weld") ? cli_overrides.weld? : (merged.weld.nil? ? cli_overrides.weld? : merged.weld == true)
      weld_tol = cli_set.includes?("weld_tolerance") ? cli_overrides.weld_tolerance : (merged.weld_tolerance || cli_overrides.weld_tolerance)
      reorder = cli_set.includes?("reorder") ? cli_overrides.reorder? : (merged.reorder.nil? ? cli_overrides.reorder? : merged.reorder == true)

      join = cli_set.includes?("join") ? cli_overrides.join? : (merged.join.nil? ? cli_overrides.join? : merged.join == true)
      join_keep = cli_set.includes?("join_keep_nodes") ? cli_overrides.join_keep_nodes? : (merged.join_keep_nodes.nil? ? cli_overrides.join_keep_nodes? : merged.join_keep_nodes == true)
      join_keep_largest = cli_set.includes?("join_keep_largest_name") ? cli_overrides.join_keep_largest_name? : (merged.join_keep_largest_name.nil? ? cli_overrides.join_keep_largest_name? : merged.join_keep_largest_name == true)
      p_pref = cli_set.includes?("preserve_prefixes") ? cli_overrides.join_preserve_prefixes : (merged.preserve_prefixes || cli_overrides.join_preserve_prefixes)
      p_nodes = cli_set.includes?("preserve_nodes") ? cli_overrides.join_preserve_nodes : (merged.preserve_nodes || cli_overrides.join_preserve_nodes)
      p_globs = cli_set.includes?("preserve_globs") ? cli_overrides.join_preserve_globs : (merged.preserve_globs || cli_overrides.join_preserve_globs)
      p_markers = cli_set.includes?("preserve_markers") ? cli_overrides.join_preserve_markers : (merged.preserve_markers || cli_overrides.join_preserve_markers)
      p_mats = cli_set.includes?("preserve_materials") ? cli_overrides.join_preserve_materials : (merged.preserve_materials || cli_overrides.join_preserve_materials)
      merge_anim = cli_set.includes?("merge_identical_anims") ? cli_overrides.join_merge_identical_anims? : (merged.merge_identical_anims.nil? ? cli_overrides.join_merge_identical_anims? : merged.merge_identical_anims == true)

      anim_resample = cli_set.includes?("anim_resample") ? cli_overrides.anim_resample? : (merged.anim_resample.nil? ? cli_overrides.anim_resample? : merged.anim_resample == true)
      anim_tol = cli_set.includes?("anim_tolerance") ? cli_overrides.anim_tolerance : (merged.anim_tolerance || cli_overrides.anim_tolerance)

      simp_ratio = cli_set.includes?("simplify_ratio") ? cli_overrides.simplify_ratio : (merged.simplify_ratio || cli_overrides.simplify_ratio)
      simp_err = cli_set.includes?("simplify_error") ? cli_overrides.simplify_error : (merged.simplify_error || cli_overrides.simplify_error)
      simp_lock = cli_set.includes?("simplify_lock_border") ? cli_overrides.simplify_lock_border? : (merged.simplify_lock_border.nil? ? cli_overrides.simplify_lock_border? : merged.simplify_lock_border == true)
      simp_skip_mats = cli_set.includes?("skip_materials") ? cli_overrides.simplify_skip_materials : (merged.simplify_skip_materials || cli_overrides.simplify_skip_materials)
      simp_prot_prefs = cli_set.includes?("protect_prefixes") ? cli_overrides.simplify_protect_prefixes : (merged.simplify_protect_prefixes || cli_overrides.simplify_protect_prefixes)
      tangents = cli_set.includes?("tangents") ? cli_overrides.tangents? : (merged.tangents.nil? ? cli_overrides.tangents? : merged.tangents == true)
      prune = cli_set.includes?("prune") ? cli_overrides.prune? : (merged.prune.nil? ? cli_overrides.prune? : merged.prune == true)
      strip_ext = cli_set.includes?("strip_default_extensions") ? cli_overrides.strip_default_extensions? : (merged.strip_default_extensions.nil? ? cli_overrides.strip_default_extensions? : merged.strip_default_extensions == true)

      max_tex = cli_set.includes?("max_texture_size") ? cli_overrides.resize_max_size : (merged.max_texture_size || cli_overrides.resize_max_size)
      c_max = cli_set.includes?("color_max_size") ? cli_overrides.resize_color_max_size : (merged.color_max_size || cli_overrides.resize_color_max_size)
      n_max = cli_set.includes?("normal_max_size") ? cli_overrides.resize_normal_max_size : (merged.normal_max_size || cli_overrides.resize_normal_max_size)
      o_max = cli_set.includes?("orm_max_size") ? cli_overrides.resize_orm_max_size : (merged.orm_max_size || cli_overrides.resize_orm_max_size)
      e_max = cli_set.includes?("emissive_max_size") ? cli_overrides.resize_emissive_max_size : (merged.emissive_max_size || cli_overrides.resize_emissive_max_size)

      fmt = cli_set.includes?("format") ? cli_overrides.resize_format : (merged.format || cli_overrides.resize_format)
      qual = cli_set.includes?("quality") ? cli_overrides.resize_quality : (merged.quality || cli_overrides.resize_quality)
      filt = cli_set.includes?("filter") ? cli_overrides.resize_filter : (merged.filter || cli_overrides.resize_filter)
      pow2 = cli_set.includes?("pow2") ? cli_overrides.resize_pow2? : (merged.pow2.nil? ? cli_overrides.resize_pow2? : merged.pow2 == true)
      lossless = cli_set.includes?("lossless") ? cli_overrides.resize_lossless? : (merged.lossless.nil? ? cli_overrides.resize_lossless? : merged.lossless == true)
      lossless_data = cli_set.includes?("lossless_data") ? cli_overrides.resize_lossless_data? : (merged.lossless_data.nil? ? cli_overrides.resize_lossless_data? : merged.lossless_data == true)
      ktx2_mode = cli_set.includes?("ktx2_mode") ? cli_overrides.resize_ktx2_mode : (merged.ktx2_mode || cli_overrides.resize_ktx2_mode)
      renorm = cli_set.includes?("renormalize_normals") ? cli_overrides.resize_renormalize_normals? : (merged.renormalize_normals.nil? ? cli_overrides.resize_renormalize_normals? : merged.renormalize_normals == true)

      quantize = cli_set.includes?("quantize") ? cli_overrides.quantize? : (merged.quantize.nil? ? cli_overrides.quantize? : merged.quantize == true)
      compress = cli_set.includes?("compress") ? cli_overrides.compress? : (merged.compress.nil? ? cli_overrides.compress? : merged.compress == true)

      lod_tiers = cli_set.includes?("lod_tiers") ? cli_overrides.lod_tiers : (merged.lod_tiers || cli_overrides.lod_tiers)
      has_lod_tiers = !lod_tiers.nil? && !lod_tiers.strip.empty?
      emit_lods = if cli_set.includes?("emit_lods")
                    if !cli_overrides.emit_lods?
                      false
                    elsif cli_set.includes?("lod_tiers") || merged.emit_lods == true
                      true
                    else
                      has_lod_tiers
                    end
                  elsif !merged.emit_lods.nil?
                    merged.emit_lods == true
                  else
                    has_lod_tiers
                  end
      lod_err = cli_set.includes?("lod_error") ? cli_overrides.lod_error : (merged.lod_error || cli_overrides.lod_error)
      lod_lock = cli_set.includes?("lod_lock_border") ? cli_overrides.lod_lock_border? : (merged.lod_lock_border.nil? ? cli_overrides.lod_lock_border? : merged.lod_lock_border == true)
      lod_join = merged.lod_join.nil? ? (join || cli_overrides.lod_join?) : (merged.lod_join == true)
      lod_p_pref = merged.lod_preserve_prefixes || p_pref
      lod_p_globs = merged.lod_preserve_globs || p_globs
      lod_p_markers = merged.lod_preserve_markers || p_markers
      lod_p_mats = merged.lod_preserve_materials || p_mats
      lod_merge_anim = merged.lod_merge_identical_anims.nil? ? merge_anim : (merged.lod_merge_identical_anims == true)
      lod_skip_mats = cli_set.includes?("skip_materials") ? cli_overrides.lod_skip_materials : (merged.lod_skip_materials || simp_skip_mats)
      lod_prot_prefs = cli_set.includes?("protect_prefixes") ? cli_overrides.lod_protect_prefixes : (merged.lod_protect_prefixes || simp_prot_prefs)
      lod_out_dir = cli_set.includes?("lod_output_dir") ? cli_overrides.lod_output_dir : (merged.lod_output_dir || cli_overrides.lod_output_dir)
      lod_remesh_res = cli_set.includes?("lod_remesh_resolution") ? cli_overrides.lod_remesh_resolution : (merged.lod_remesh_resolution || cli_overrides.lod_remesh_resolution)

      Transforms::OptimizeOptions.new(
        dedup: dedup,
        join: join,
        join_keep_nodes: join_keep,
        join_keep_largest_name: join_keep_largest,
        join_preserve_prefixes: p_pref,
        join_preserve_nodes: p_nodes,
        join_preserve_globs: p_globs,
        join_preserve_markers: p_markers,
        join_preserve_materials: p_mats,
        join_merge_identical_anims: merge_anim,
        weld: weld,
        weld_tolerance: weld_tol,
        simplify_ratio: simp_ratio,
        simplify_error: simp_err,
        simplify_lock_border: simp_lock,
        simplify_skip_materials: simp_skip_mats,
        simplify_protect_prefixes: simp_prot_prefs,
        tangents: tangents,
        reorder: reorder,
        anim_resample: anim_resample,
        anim_tolerance: anim_tol,
        prune: prune,
        strip_default_extensions: strip_ext,
        resize_max_size: max_tex,
        resize_format: fmt,
        resize_quality: qual,
        resize_filter: filt,
        resize_pow2: pow2,
        resize_lossless: lossless,
        resize_lossless_data: lossless_data,
        resize_ktx2_mode: ktx2_mode,
        resize_renormalize_normals: renorm,
        resize_color_max_size: c_max,
        resize_normal_max_size: n_max,
        resize_orm_max_size: o_max,
        resize_emissive_max_size: e_max,
        normalize: cli_overrides.normalize?,
        normalize_center: cli_overrides.normalize_center?,
        normalize_ground: cli_overrides.normalize_ground?,
        normalize_scale_to: cli_overrides.normalize_scale_to,
        quantize: quantize,
        compress: compress,
        emit_lods: emit_lods,
        lod_tiers: lod_tiers,
        lod_error: lod_err,
        lod_lock_border: lod_lock,
        lod_join: lod_join,
        lod_preserve_prefixes: lod_p_pref,
        lod_preserve_globs: lod_p_globs,
        lod_preserve_markers: lod_p_markers,
        lod_preserve_materials: lod_p_mats,
        lod_merge_identical_anims: lod_merge_anim,
        lod_skip_materials: lod_skip_mats,
        lod_protect_prefixes: lod_prot_prefs,
        lod_output_dir: lod_out_dir,
        lod_remesh_resolution: lod_remesh_res,
        jobs: cli_overrides.jobs
      )
    end

    def self.resolve_lod(
      file_path : String,
      config_file : PipelineConfigFile,
      cli_overrides : Transforms::LodOptions = Transforms::LodOptions.new,
      cli_set : Set(String) = Set(String).new,
    ) : Transforms::LodOptions?
      merged = merge_rules_for(file_path, config_file)

      tiers = if cli_set.includes?("tiers")
                cli_overrides.tiers
              elsif spec = merged.lod_tiers
                trimmed = spec.strip
                return if trimmed.empty?
                Transforms::Lod.parse_tiers(trimmed)
              else
                return
              end

      err = cli_set.includes?("error") ? cli_overrides.error : (merged.lod_error || cli_overrides.error)
      lock_border = cli_set.includes?("lock_border") ? cli_overrides.lock_border? : (merged.lod_lock_border.nil? ? cli_overrides.lock_border? : merged.lod_lock_border == true)
      weld = cli_set.includes?("weld") ? cli_overrides.weld? : (merged.weld.nil? ? cli_overrides.weld? : merged.weld == true)
      join = cli_set.includes?("join") ? cli_overrides.join? : (merged.lod_join.nil? ? (merged.join.nil? ? cli_overrides.join? : merged.join == true) : merged.lod_join == true)
      p_pref = cli_set.includes?("preserve_prefixes") ? cli_overrides.preserve_prefixes : (merged.lod_preserve_prefixes || merged.preserve_prefixes || cli_overrides.preserve_prefixes)
      p_nodes = cli_set.includes?("preserve_nodes") ? cli_overrides.preserve_nodes : (merged.preserve_nodes || cli_overrides.preserve_nodes)
      p_globs = cli_set.includes?("preserve_globs") ? cli_overrides.preserve_globs : (merged.lod_preserve_globs || merged.preserve_globs || cli_overrides.preserve_globs)
      p_markers = cli_set.includes?("preserve_markers") ? cli_overrides.preserve_markers : (merged.lod_preserve_markers || merged.preserve_markers || cli_overrides.preserve_markers)
      p_mats = cli_set.includes?("preserve_materials") ? cli_overrides.preserve_materials : (merged.lod_preserve_materials || merged.preserve_materials || cli_overrides.preserve_materials)
      merge_anim = cli_set.includes?("merge_identical_anims") ? cli_overrides.merge_identical_anims? : (merged.lod_merge_identical_anims.nil? ? (merged.merge_identical_anims.nil? ? cli_overrides.merge_identical_anims? : merged.merge_identical_anims == true) : merged.lod_merge_identical_anims == true)

      fmt = cli_set.includes?("format") ? cli_overrides.texture_format : (merged.format || cli_overrides.texture_format)
      qual = cli_set.includes?("quality") ? cli_overrides.texture_quality : (merged.quality || cli_overrides.texture_quality)
      filt = cli_set.includes?("filter") ? cli_overrides.texture_filter : (merged.filter || cli_overrides.texture_filter)
      pow2 = cli_set.includes?("pow2") ? cli_overrides.pow2? : (merged.pow2.nil? ? cli_overrides.pow2? : merged.pow2 == true)
      lossless = cli_set.includes?("lossless") ? cli_overrides.lossless? : (merged.lossless.nil? ? cli_overrides.lossless? : merged.lossless == true)
      lossless_data = cli_set.includes?("lossless_data") ? cli_overrides.lossless_data? : (merged.lossless_data.nil? ? cli_overrides.lossless_data? : merged.lossless_data == true)
      ktx2_mode = cli_set.includes?("ktx2_mode") ? cli_overrides.ktx2_mode : (merged.ktx2_mode || cli_overrides.ktx2_mode)
      renorm = cli_set.includes?("renormalize_normals") ? cli_overrides.renormalize_normals? : (merged.renormalize_normals.nil? ? cli_overrides.renormalize_normals? : merged.renormalize_normals == true)
      max_tex = cli_set.includes?("max_texture_size") ? cli_overrides.max_texture_size : (merged.max_texture_size || cli_overrides.max_texture_size)

      c_max = cli_set.includes?("color_max_size") ? cli_overrides.color_max_size : (merged.color_max_size || cli_overrides.color_max_size)
      n_max = cli_set.includes?("normal_max_size") ? cli_overrides.normal_max_size : (merged.normal_max_size || cli_overrides.normal_max_size)
      o_max = cli_set.includes?("orm_max_size") ? cli_overrides.orm_max_size : (merged.orm_max_size || cli_overrides.orm_max_size)
      e_max = cli_set.includes?("emissive_max_size") ? cli_overrides.emissive_max_size : (merged.emissive_max_size || cli_overrides.emissive_max_size)
      tangents = cli_set.includes?("tangents") ? cli_overrides.tangents? : (merged.tangents.nil? ? cli_overrides.tangents? : merged.tangents == true)
      quantize = cli_set.includes?("quantize") ? cli_overrides.quantize? : (merged.quantize.nil? ? cli_overrides.quantize? : merged.quantize == true)
      compress = cli_set.includes?("compress") ? cli_overrides.compress? : (merged.compress.nil? ? cli_overrides.compress? : merged.compress == true)
      skip_mats = cli_set.includes?("skip_materials") ? cli_overrides.skip_materials : (merged.lod_skip_materials || merged.simplify_skip_materials || cli_overrides.skip_materials)
      prot_prefs = cli_set.includes?("protect_prefixes") ? cli_overrides.protect_prefixes : (merged.lod_protect_prefixes || merged.simplify_protect_prefixes || cli_overrides.protect_prefixes)
      remesh_res = cli_set.includes?("remesh_resolution") ? cli_overrides.remesh_resolution : (merged.lod_remesh_resolution || cli_overrides.remesh_resolution)

      Transforms::LodOptions.new(
        tiers: tiers,
        error: err,
        lock_border: lock_border,
        weld: weld,
        join: join,
        preserve_prefixes: p_pref,
        preserve_nodes: p_nodes,
        preserve_globs: p_globs,
        preserve_markers: p_markers,
        preserve_materials: p_mats,
        merge_identical_anims: merge_anim,
        texture_format: fmt,
        texture_quality: qual,
        texture_filter: filt,
        pow2: pow2,
        lossless: lossless,
        lossless_data: lossless_data,
        ktx2_mode: ktx2_mode,
        renormalize_normals: renorm,
        max_texture_size: max_tex,
        color_max_size: c_max,
        normal_max_size: n_max,
        orm_max_size: o_max,
        emissive_max_size: e_max,
        tangents: tangents,
        quantize: quantize,
        compress: compress,
        skip_materials: skip_mats,
        protect_prefixes: prot_prefs,
        output_dir: cli_overrides.output_dir,
        jobs: cli_overrides.jobs,
        remesh_resolution: remesh_res
      )
    end

    def self.resolve_tex(
      file_path : String,
      config_file : PipelineConfigFile,
      cli_overrides : Transforms::TexOptions = Transforms::TexOptions.new,
      cli_set : Set(String) = Set(String).new,
    ) : Transforms::TexOptions
      merged = merge_rules_for(file_path, config_file)

      max_sz = cli_set.includes?("max_size") ? cli_overrides.max_size : (merged.max_texture_size || cli_overrides.max_size)
      c_max = cli_set.includes?("color_max_size") ? cli_overrides.color_max_size : (merged.color_max_size || cli_overrides.color_max_size)
      n_max = cli_set.includes?("normal_max_size") ? cli_overrides.normal_max_size : (merged.normal_max_size || cli_overrides.normal_max_size)
      o_max = cli_set.includes?("orm_max_size") ? cli_overrides.orm_max_size : (merged.orm_max_size || cli_overrides.orm_max_size)
      fmt = cli_set.includes?("format") ? cli_overrides.format : (merged.format || cli_overrides.format)
      qual = cli_set.includes?("quality") ? cli_overrides.quality : (merged.quality || cli_overrides.quality)
      filt = cli_set.includes?("filter") ? cli_overrides.filter : (merged.filter || cli_overrides.filter)
      pow2 = cli_set.includes?("pow2") ? cli_overrides.pow2? : (merged.pow2.nil? ? cli_overrides.pow2? : merged.pow2 == true)
      lossless = cli_set.includes?("lossless") ? cli_overrides.lossless? : (merged.lossless.nil? ? cli_overrides.lossless? : merged.lossless == true)
      lossless_data = cli_set.includes?("lossless_data") ? cli_overrides.lossless_data? : (merged.lossless_data.nil? ? cli_overrides.lossless_data? : merged.lossless_data == true)
      ktx2_mode = cli_set.includes?("ktx2_mode") ? cli_overrides.ktx2_mode : (merged.ktx2_mode || cli_overrides.ktx2_mode)
      renorm = cli_set.includes?("renormalize_normals") ? cli_overrides.renormalize_normals? : (merged.renormalize_normals.nil? ? cli_overrides.renormalize_normals? : merged.renormalize_normals == true)

      Transforms::TexOptions.new(
        max_size: max_sz,
        color_max_size: c_max,
        normal_max_size: n_max,
        orm_max_size: o_max,
        format: fmt,
        quality: qual,
        filter: filt,
        pow2: pow2,
        lossless: lossless,
        lossless_data: lossless_data,
        ktx2_mode: ktx2_mode,
        renormalize_normals: renorm,
        in_place: cli_overrides.in_place?
      )
    end

    private def self.apply_rule(dst : PipelineRule, src : PipelineRule) : Nil
      dst.dedup = src.dedup unless src.dedup.nil?
      dst.weld = src.weld unless src.weld.nil?
      dst.weld_tolerance = src.weld_tolerance unless src.weld_tolerance.nil?
      dst.reorder = src.reorder unless src.reorder.nil?
      dst.join = src.join unless src.join.nil?
      dst.join_keep_nodes = src.join_keep_nodes unless src.join_keep_nodes.nil?
      dst.join_keep_largest_name = src.join_keep_largest_name unless src.join_keep_largest_name.nil?
      dst.preserve_prefixes = src.preserve_prefixes unless src.preserve_prefixes.nil?
      dst.preserve_nodes = src.preserve_nodes unless src.preserve_nodes.nil?
      dst.preserve_globs = src.preserve_globs unless src.preserve_globs.nil?
      dst.preserve_markers = src.preserve_markers unless src.preserve_markers.nil?
      dst.preserve_materials = src.preserve_materials unless src.preserve_materials.nil?
      dst.merge_identical_anims = src.merge_identical_anims unless src.merge_identical_anims.nil?
      dst.anim_resample = src.anim_resample unless src.anim_resample.nil?
      dst.anim_tolerance = src.anim_tolerance unless src.anim_tolerance.nil?
      dst.simplify_ratio = src.simplify_ratio unless src.simplify_ratio.nil?
      dst.simplify_error = src.simplify_error unless src.simplify_error.nil?
      dst.simplify_lock_border = src.simplify_lock_border unless src.simplify_lock_border.nil?
      dst.simplify_skip_materials = src.simplify_skip_materials unless src.simplify_skip_materials.nil?
      dst.simplify_protect_prefixes = src.simplify_protect_prefixes unless src.simplify_protect_prefixes.nil?
      dst.tangents = src.tangents unless src.tangents.nil?
      dst.prune = src.prune unless src.prune.nil?
      dst.strip_default_extensions = src.strip_default_extensions unless src.strip_default_extensions.nil?
      dst.max_texture_size = src.max_texture_size unless src.max_texture_size.nil?
      dst.color_max_size = src.color_max_size unless src.color_max_size.nil?
      dst.normal_max_size = src.normal_max_size unless src.normal_max_size.nil?
      dst.orm_max_size = src.orm_max_size unless src.orm_max_size.nil?
      dst.emissive_max_size = src.emissive_max_size unless src.emissive_max_size.nil?
      dst.format = src.format unless src.format.nil?
      dst.quality = src.quality unless src.quality.nil?
      dst.filter = src.filter unless src.filter.nil?
      dst.pow2 = src.pow2 unless src.pow2.nil?
      dst.lossless = src.lossless unless src.lossless.nil?
      dst.lossless_data = src.lossless_data unless src.lossless_data.nil?
      dst.ktx2_mode = src.ktx2_mode unless src.ktx2_mode.nil?
      dst.renormalize_normals = src.renormalize_normals unless src.renormalize_normals.nil?
      dst.quantize = src.quantize unless src.quantize.nil?
      dst.compress = src.compress unless src.compress.nil?
      dst.emit_lods = src.emit_lods unless src.emit_lods.nil?
      dst.lod_tiers = src.lod_tiers unless src.lod_tiers.nil?
      dst.lod_error = src.lod_error unless src.lod_error.nil?
      dst.lod_lock_border = src.lod_lock_border unless src.lod_lock_border.nil?
      dst.lod_join = src.lod_join unless src.lod_join.nil?
      dst.lod_preserve_prefixes = src.lod_preserve_prefixes unless src.lod_preserve_prefixes.nil?
      dst.lod_preserve_globs = src.lod_preserve_globs unless src.lod_preserve_globs.nil?
      dst.lod_preserve_markers = src.lod_preserve_markers unless src.lod_preserve_markers.nil?
      dst.lod_preserve_materials = src.lod_preserve_materials unless src.lod_preserve_materials.nil?
      dst.lod_merge_identical_anims = src.lod_merge_identical_anims unless src.lod_merge_identical_anims.nil?
      dst.lod_skip_materials = src.lod_skip_materials unless src.lod_skip_materials.nil?
      dst.lod_protect_prefixes = src.lod_protect_prefixes unless src.lod_protect_prefixes.nil?
      dst.lod_output_dir = src.lod_output_dir unless src.lod_output_dir.nil?
    end
  end
end
