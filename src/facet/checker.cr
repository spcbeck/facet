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
        }.to_s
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

      def initialize(
        @file : String,
        @passed : Bool,
        @error_count : Int32,
        @warning_count : Int32,
        @issues : Array(Issue),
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
      validate_missing_resources(doc, issues)
      validate_extensions(root, issues)
      validate_buffers(doc, issues)
      validate_buffer_views(root, issues)
      validate_accessors(root, issues)
      validate_meshes(root, issues)
      validate_nodes_and_scenes(root, issues)
      validate_materials_textures_images(doc, issues)
      validate_animations_and_skins(root, issues)
      validate_deep_data(doc, issues) if config.deep?

      report = compute_report_if_needed(doc, config)
      validate_budgets(report, config, issues)
      validate_pipeline_assertions(doc, report, config, issues)

      error_count = issues.count { |i| i.severity == "error" }
      warning_count = issues.count { |i| i.severity == "warning" }
      passed = error_count == 0 && (!config.strict? || warning_count == 0)

      CheckResult.new(
        file: file_label || doc.source_path || "<memory>",
        passed: passed,
        error_count: error_count,
        warning_count: warning_count,
        issues: issues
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
               when "kb"
                 1_000.0
               when "mb"
                 1_000_000.0
               when "gb"
                 1_000_000_000.0
               when "kib"
                 1024.0
               when "mib"
                 1024.0 * 1024.0
               when "gib"
                 1024.0 * 1024.0 * 1024.0
               else
                 raise ArgumentError.new("Unsupported size unit: #{unit}")
               end
        return (val * mult).round.to_i64
      end

      raise ArgumentError.new("Invalid byte size value: #{str}")
    end

    private def self.compute_report_if_needed(doc : Document, config : CheckConfig) : Inspector::Report?
      need_report = !config.max_triangles.nil? || !config.min_triangles.nil? ||
                    !config.max_draw_calls.nil? || !config.max_texture_size.nil? ||
                    !config.max_file_size.nil? || config.require_pow2? ||
                    !config.target_length.nil? || config.check_animation_overlaps?
      return unless need_report
      Inspector.inspect(doc)
    end
  end
end
