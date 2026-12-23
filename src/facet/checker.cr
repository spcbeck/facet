require "json"
require "./checker/*"

module Facet
  # Schema, deep binary, budget, and pipeline assertion validator for glTF 2.0 / GLB assets.
  module Checker
    struct CheckConfig
      getter max_triangles : Int64?
      getter min_triangles : Int64?
      getter max_draw_calls : Int32?
      getter max_texture_size : Int32?
      getter max_file_size : Int64?
      getter? require_pow2 : Bool
      getter? strict : Bool
      getter? deep : Bool
      getter require_nodes : Array(String)
      getter require_animations : Array(String)
      getter? require_normals : Bool
      getter require_uvs : String?
      getter target_length : Float64?
      getter length_axis : Int32
      getter length_tol : Float64
      getter? check_animation_overlaps : Bool
      getter forbid_node_prefixes : Array(String)
      getter require_node_prefixes : Hash(String, Int32)
      getter? check_uv_bounds : Bool
      getter min_uv_utilization : Float64?
      getter? check_degenerate_tris : Bool
      getter? check_textures : Bool
      getter? check_normal_maps : Bool
      getter min_texture_std : Float64
      getter max_uv_overlap : Float64?
      getter min_texel_density : Float64?
      getter max_texel_density : Float64?
      getter? check_non_manifold : Bool
      getter? include_metrics : Bool
      getter max_splats : Int64?
      getter? forbid_uncompressed_splats : Bool
      getter? require_physics_collider : Bool
      getter min_y : Float64?
      getter max_y : Float64?
      getter y_tol : Float64
      getter center_x_tol : Float64?
      getter center_z_tol : Float64?
      getter require_material_prefixes : Hash(String, Int32)
      getter require_materials : Array(String)
      getter forbid_material_prefixes : Array(String)
      getter forbid_material_regexes : Array(String)
      getter min_y_min : Float64?
      getter min_y_max : Float64?
      getter max_y_min : Float64?
      getter max_y_max : Float64?
      getter? forbid_untextured_materials : Bool
      getter allow_untextured_materials : Array(String)
      getter? check_watertight : Bool
      getter? check_sliver_tris : Bool
      getter sliver_aspect_ratio : Float64
      getter max_material_slots : Int32?
      getter max_bone_influences : Int32?
      getter? require_single_root_bone : Bool
      getter? check_uv1_non_overlap : Bool
      getter max_uv1_overlap : Float64
      getter? require_tangents : Bool

      def initialize(
        @max_triangles : Int64? = nil,
        @min_triangles : Int64? = nil,
        @max_draw_calls : Int32? = nil,
        @max_texture_size : Int32? = nil,
        @max_file_size : Int64? = nil,
        @require_pow2 : Bool = false,
        @strict : Bool = false,
        @deep : Bool = false,
        @require_nodes : Array(String) = [] of String,
        @require_animations : Array(String) = [] of String,
        @require_normals : Bool = false,
        @require_uvs : String? = nil,
        @target_length : Float64? = nil,
        @length_axis : Int32 = 2,
        @length_tol : Float64 = 0.25,
        @check_animation_overlaps : Bool = false,
        @forbid_node_prefixes : Array(String) = [] of String,
        @require_node_prefixes : Hash(String, Int32) = Hash(String, Int32).new,
        @check_uv_bounds : Bool = false,
        @min_uv_utilization : Float64? = nil,
        @check_degenerate_tris : Bool = false,
        @check_textures : Bool = false,
        @check_normal_maps : Bool = false,
        @min_texture_std : Float64 = 0.005,
        @max_uv_overlap : Float64? = nil,
        @min_texel_density : Float64? = nil,
        @max_texel_density : Float64? = nil,
        @check_non_manifold : Bool = false,
        @include_metrics : Bool = false,
        @max_splats : Int64? = nil,
        @forbid_uncompressed_splats : Bool = false,
        @require_physics_collider : Bool = false,
        @min_y : Float64? = nil,
        @max_y : Float64? = nil,
        @y_tol : Float64 = 0.02,
        @center_x_tol : Float64? = nil,
        @center_z_tol : Float64? = nil,
        @require_material_prefixes : Hash(String, Int32) = Hash(String, Int32).new,
        @require_materials : Array(String) = [] of String,
        @forbid_material_prefixes : Array(String) = [] of String,
        @forbid_material_regexes : Array(String) = [] of String,
        @min_y_min : Float64? = nil,
        @min_y_max : Float64? = nil,
        @max_y_min : Float64? = nil,
        @max_y_max : Float64? = nil,
        @forbid_untextured_materials : Bool = false,
        @allow_untextured_materials : Array(String) = [] of String,
        @check_watertight : Bool = false,
        @check_sliver_tris : Bool = false,
        @sliver_aspect_ratio : Float64 = 100.0,
        @max_material_slots : Int32? = nil,
        @max_bone_influences : Int32? = nil,
        @require_single_root_bone : Bool = false,
        @check_uv1_non_overlap : Bool = false,
        @max_uv1_overlap : Float64 = 0.0,
        @require_tangents : Bool = false,
      )
      end

      def cache_signature : String
        {
          @max_triangles, @min_triangles, @max_draw_calls, @max_texture_size, @max_file_size,
          @require_pow2, @strict, @deep, @require_nodes, @require_animations, @require_normals,
          @require_uvs, @target_length, @length_axis, @length_tol, @check_animation_overlaps,
          @forbid_node_prefixes, @require_node_prefixes.to_a.sort_by(&.[0]),
          @check_uv_bounds, @min_uv_utilization, @check_degenerate_tris,
          @check_textures, @check_normal_maps, @min_texture_std,
          @max_uv_overlap, @min_texel_density, @max_texel_density, @check_non_manifold,
          @include_metrics, @max_splats, @forbid_uncompressed_splats, @require_physics_collider,
          @min_y, @max_y, @y_tol, @center_x_tol, @center_z_tol,
          @require_material_prefixes.to_a.sort_by(&.[0]),
          @require_materials, @forbid_material_prefixes, @forbid_material_regexes,
          @min_y_min, @min_y_max, @max_y_min, @max_y_max,
          @forbid_untextured_materials, @allow_untextured_materials,
        }.to_s
      end
    end

    struct CheckMetrics
      include JSON::Serializable

      getter format : String
      getter file_size : Int64
      getter triangles : Int64
      getter vertices : Int64
      getter draw_calls : Int32
      getter meshes : Int32
      getter primitives : Int32
      getter materials : Int32
      getter textures : Int32
      getter images : Int32
      getter animations : Int32
      getter bounds_min : Array(Float64)?
      getter bounds_max : Array(Float64)?
      getter dimensions : Array(Float64)?
      getter extents : Array(Float64)?
      getter node_names : Array(String)
      getter material_names : Array(String)
      getter animation_names : Array(String)
      getter estimated_vram_bytes : Int64
      getter max_texture_width : Int32?
      getter max_texture_height : Int32?

      def initialize(
        @format : String,
        @file_size : Int64,
        @triangles : Int64,
        @vertices : Int64,
        @draw_calls : Int32,
        @meshes : Int32,
        @primitives : Int32,
        @materials : Int32,
        @textures : Int32,
        @images : Int32,
        @animations : Int32,
        @bounds_min : Array(Float64)?,
        @bounds_max : Array(Float64)?,
        @dimensions : Array(Float64)?,
        @extents : Array(Float64)?,
        @node_names : Array(String),
        @material_names : Array(String),
        @animation_names : Array(String),
        @estimated_vram_bytes : Int64,
        @max_texture_width : Int32?,
        @max_texture_height : Int32?,
      )
      end

      def self.from_report(r : Inspector::Report) : self
        max_w : Int32? = nil
        max_h : Int32? = nil
        r.image_summaries.each do |img|
          if w = img.width
            max_w = max_w ? {max_w, w}.max : w
          end
          if h = img.height
            max_h = max_h ? {max_h, h}.max : h
          end
        end

        new(
          format: r.format,
          file_size: r.file_size,
          triangles: r.triangles,
          vertices: r.vertices,
          draw_calls: r.draw_calls,
          meshes: r.meshes,
          primitives: r.primitives,
          materials: r.materials,
          textures: r.textures,
          images: r.images,
          animations: r.animations,
          bounds_min: r.bounds_min,
          bounds_max: r.bounds_max,
          dimensions: r.dimensions,
          extents: r.dimensions,
          node_names: r.node_names,
          material_names: r.material_names,
          animation_names: r.animation_summaries.compact_map(&.name),
          estimated_vram_bytes: r.byte_breakdown.total_estimated_vram_bytes,
          max_texture_width: max_w,
          max_texture_height: max_h
        )
      end
    end

    struct Issue
      include JSON::Serializable

      getter severity : String
      getter code : String
      getter path : String
      getter message : String

      def initialize(
        @severity : String,
        @code : String,
        @path : String,
        @message : String,
      )
      end
    end

    struct CheckResult
      include JSON::Serializable

      getter file : String
      getter? passed : Bool
      getter error_count : Int32
      getter warning_count : Int32
      getter issues : Array(Issue)
      @[JSON::Field(emit_null: false)]
      getter metrics : CheckMetrics? = nil

      def initialize(
        @file : String,
        @passed : Bool,
        @error_count : Int32,
        @warning_count : Int32,
        @issues : Array(Issue),
        @metrics : CheckMetrics? = nil,
      )
      end
    end

    def self.check(path : String, config : CheckConfig = CheckConfig.new) : CheckResult
      doc = Document.load(path, strict: false)
      check_document(doc, path, config)
    end

    def self.check_document(doc : Document, file_label : String? = nil, config : CheckConfig = CheckConfig.new) : CheckResult
      issues = [] of Issue
      root = doc.root

      validate_asset(root, issues)
      validate_unexpected_properties(root, issues)
      validate_missing_resources(doc, issues)
      validate_extensions(root, issues)
      validate_extensions_spec(root, issues)
      validate_buffers(doc, issues)
      validate_buffer_views(root, issues)
      validate_accessors(root, issues)
      validate_meshes(root, issues)
      validate_primitives_spec(root, issues)
      validate_nodes_and_scenes(root, issues)
      validate_nodes_spec(root, issues)
      validate_materials_textures_images(doc, issues)
      validate_materials_samplers_cameras_spec(root, issues)
      validate_animations_and_skins(root, issues)
      validate_animations_and_skins_spec(root, issues)
      validate_deep_data(doc, issues) if config.deep?

      report = compute_report_if_needed(doc, config)
      validate_budgets(report, config, issues)
      validate_pipeline_assertions(doc, report, config, issues)

      error_count = issues.count { |i| i.severity == "error" }
      warning_count = issues.count { |i| i.severity == "warning" }
      passed = error_count == 0 && (!config.strict? || warning_count == 0)

      metrics = (config.include_metrics? && report) ? CheckMetrics.from_report(report) : nil

      CheckResult.new(
        file: file_label || doc.source_path || "<memory>",
        passed: passed,
        error_count: error_count,
        warning_count: warning_count,
        issues: issues,
        metrics: metrics
      )
    end

    def self.parse_count(str : String) : Int64
      s = str.strip.downcase
      raise ArgumentError.new("Empty count value") if s.empty?

      multiplier = 1.0
      num_part = s
      if s.ends_with?("k")
        multiplier = 1_000.0
        num_part = s[0...-1]
      elsif s.ends_with?("m")
        multiplier = 1_000_000.0
        num_part = s[0...-1]
      end

      val = num_part.to_f64?
      raise ArgumentError.new("Invalid count value: #{str}") unless val && val >= 0.0
      (val * multiplier).round.to_i64
    end

    def self.parse_bytes(str : String) : Int64
      s = str.strip
      raise ArgumentError.new("Empty byte size value") if s.empty?

      if md = s.match(/^([0-9]+(?:\.[0-9]+)?)\s*(b|kb|mb|gb|kib|mib|gib)?$/i)
        val = md[1].to_f64
        unit = md[2]?.try(&.downcase) || "b"
        mult = case unit
               when "b"
                 1.0
               when "kb", "kib"
                 1024.0
               when "mb", "mib"
                 1024.0 * 1024.0
               when "gb", "gib"
                 1024.0 * 1024.0 * 1024.0
               else
                 raise ArgumentError.new("Unsupported size unit: #{unit}")
               end
        return (val * mult).round.to_i64
      end

      raise ArgumentError.new("Invalid byte size value: #{str}")
    end

    def self.validate_tangent_attributes(doc : Document, issues : Array(Issue), require_presence : Bool = true) : Nil
      root = doc.root
      views = root.buffer_views || [] of Schema::BufferView
      accessors = root.accessors || [] of Schema::Accessor

      if require_presence
        collision_meshes = Set(Int32).new
        (root.nodes || [] of Schema::Node).each do |node|
          if (mi = node.mesh) && UE5.collision_node_name?(node.name)
            collision_meshes << mi
          end
        end

        (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
          next if collision_meshes.includes?(m_idx) || UE5.collision_node_name?(mesh.name)
          mesh.primitives.each_with_index do |prim, p_idx|
            next unless prim.mode.nil? || prim.mode == 4
            next if Schema::Extensions.draco_primitive?(prim)
            next if Schema::Extensions.gaussian_splat_primitive?(prim)
            if prim.attributes.has_key?("NORMAL") && prim.attributes.has_key?("TEXCOORD_0") && !prim.attributes.has_key?("TANGENT")
              issues << Issue.new(
                "error",
                "ASSERT_REQUIRE_TANGENTS",
                "meshes[#{m_idx}].primitives[#{p_idx}].attributes",
                "Primitive is missing MikkTSpace-compatible VEC4 TANGENT attribute"
              )
            end
          end
        end
      end

      validate_deep_tangents(doc, root, views, accessors, issues)
    end

    private def self.compute_report_if_needed(doc : Document, config : CheckConfig) : Inspector::Report?
      need_report = !config.max_triangles.nil? || !config.min_triangles.nil? ||
                    !config.max_draw_calls.nil? || !config.max_texture_size.nil? ||
                    !config.max_file_size.nil? || config.require_pow2? ||
                    !config.target_length.nil? || config.check_animation_overlaps? ||
                    config.include_metrics? || !config.max_splats.nil? ||
                    config.forbid_uncompressed_splats? || config.require_physics_collider? ||
                    !config.min_y.nil? || !config.max_y.nil? ||
                    !config.min_y_min.nil? || !config.min_y_max.nil? ||
                    !config.max_y_min.nil? || !config.max_y_max.nil? ||
                    !config.center_x_tol.nil? || !config.center_z_tol.nil?
      return unless need_report
      Inspector.inspect(doc)
    end
  end
end
