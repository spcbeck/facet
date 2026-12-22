module Facet
  module CLI
    private def self.run_inspect(args : Array(String), stdout : IO, stderr : IO) : Int32
      animations_only = false
      mesh_metrics = false

      cmd = CommandParser.new("inspect", "Usage: facet inspect <path...> [--animations-only] [--mesh-metrics] [--jobs N] [--json]")
      cmd.parser.on("--animations-only", "Fast header-only inspection for animations, overlaps, and metadata") { animations_only = true }
      cmd.parser.on("--fast", "Alias for --animations-only") { animations_only = true }
      cmd.parser.on("--mesh-metrics", "Compute UV coverage, overlap %, texel density, non-manifold edges, and ACMR-16") { mesh_metrics = true }
      cmd.add_jobs("Parallel worker count for batch mode (default: CPU count)")
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.empty?
        stderr.puts "Usage: facet inspect <path...> [--animations-only] [--mesh-metrics] [--jobs N] [--json]"
        return 2
      end

      if !cmd.json_mode? && positional.size == 1 && !File.directory?(positional[0])
        report = animations_only ? Inspector.inspect_animations_fast(positional[0]) : Facet.inspect(positional[0], mesh_metrics: mesh_metrics)
        print_inspect_report(report, stdout)
      else
        batch = Batch.inspect(positional, jobs: cmd.jobs, animations_only: animations_only, mesh_metrics: mesh_metrics)
        if batch.total_files == 0
          emit_error("No .glb or .gltf files found in given path(s)", cmd.try(&.json_mode?) == true, stdout, stderr)
          return 1
        end
        if cmd.json_mode?
          stdout.puts batch.to_json
        else
          print_batch_inspect(batch, stdout)
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Inspect failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_check(args : Array(String), stdout : IO, stderr : IO) : Int32
      max_triangles : Int64? = nil
      min_triangles : Int64? = nil
      max_draw_calls : Int32? = nil
      max_texture_size : Int32? = nil
      max_file_size : Int64? = nil
      require_pow2 = false
      strict = false
      deep = false
      require_nodes = [] of String
      require_animations = [] of String
      require_normals = false
      require_uvs : String? = nil
      target_length : Float64? = nil
      length_axis = 2
      length_tol = 0.25
      check_anim_overlaps = false
      forbid_node_prefixes = [] of String
      require_node_prefixes = Hash(String, Int32).new
      check_uv_bounds = false
      min_uv_utilization : Float64? = nil
      check_degenerate_tris = false
      check_textures = false
      check_normal_maps = false
      min_texture_std = 0.005
      max_uv_overlap : Float64? = nil
      min_texel_density : Float64? = nil
      max_texel_density : Float64? = nil
      check_non_manifold = false
      include_metrics = false
      max_splats : Int64? = nil
      forbid_uncompressed_splats = false
      require_physics_collider = false
      min_y : Float64? = nil
      max_y : Float64? = nil
      y_tol = 0.02
      center_x_tol : Float64? = nil
      center_z_tol : Float64? = nil
      require_material_prefixes = Hash(String, Int32).new
      require_materials = [] of String
      forbid_material_prefixes = [] of String
      forbid_material_regexes = [] of String
      min_y_min : Float64? = nil
      min_y_max : Float64? = nil
      max_y_min : Float64? = nil
      max_y_max : Float64? = nil
      forbid_untextured_materials = false
      allow_untextured_materials = [] of String
      config_path : String? = nil
      cache_dir : String? = nil
      cli_set = Set(String).new
      quiet = false

      cmd = CommandParser.new("check", "Usage: facet check <path...> [options]")
      cmd.parser.on("--max-triangles N", "Fail if triangles exceed N (supports k/m suffix)") do |v|
        max_triangles = Checker.parse_count(v)
        cli_set << "max_triangles"
      rescue ex : ArgumentError
        cmd.fail(ex.message || "Invalid --max-triangles value: #{v}")
      end
      cmd.parser.on("--min-triangles N", "Fail if triangles are below N (supports k/m suffix)") do |v|
        min_triangles = Checker.parse_count(v)
        cli_set << "min_triangles"
      rescue ex : ArgumentError
        cmd.fail(ex.message || "Invalid --min-triangles value: #{v}")
      end
      cmd.parser.on("--max-draw-calls N", "Fail if draw calls exceed N") do |v|
        val = v.to_i32?
        if val && val >= 0
          max_draw_calls = val
          cli_set << "max_draw_calls"
        else
          cmd.fail("Invalid --max-draw-calls value: #{v}")
        end
      end
      cmd.parser.on("--max-texture-size PX", "Fail if any texture width or height exceeds PX") do |v|
        val = v.to_i32?
        if val && val > 0
          max_texture_size = val
          cli_set << "max_texture_size"
        else
          cmd.fail("Invalid --max-texture-size value: #{v}")
        end
      end
      cmd.parser.on("--max-file-size SIZE", "Fail if file size exceeds SIZE (e.g. 5MB, 512KB)") do |v|
        max_file_size = Checker.parse_bytes(v)
        cli_set << "max_file_size"
      rescue ex : ArgumentError
        cmd.fail(ex.message || "Invalid --max-file-size value: #{v}")
      end
      cmd.parser.on("--require-pow2", "Fail if any texture dimensions are not power-of-two") do
        require_pow2 = true
        cli_set << "require_pow2"
      end
      cmd.parser.on("--require-node NAME", "Require a named node to exist (repeatable)") do |v|
        require_nodes << v
        cli_set << "require_nodes"
      end
      cmd.parser.on("--require-animation NAME", "Require a named animation clip to exist (repeatable)") do |v|
        require_animations << v
        cli_set << "require_animations"
      end
      cmd.parser.on("--require-normals", "Require NORMAL attribute on every mesh primitive") do
        require_normals = true
        cli_set << "require_normals"
      end
      cmd.parser.on("--require-uvs MODE", "Require TEXCOORD_0 ('textured' or 'all')") do |v|
        mode = v.downcase
        if mode == "textured" || mode == "all"
          require_uvs = mode
          cli_set << "require_uvs"
        else
          cmd.fail("Invalid --require-uvs value '#{v}' (expected 'textured' or 'all')")
        end
      end
      cmd.parser.on("--target-length M", "Assert bounding-box extent along length axis matches M") do |v|
        val = v.to_f64?
        if val && val > 0.0
          target_length = val
          cli_set << "target_length"
        else
          cmd.fail("Invalid --target-length value: #{v}")
        end
      end
      cmd.parser.on("--length-axis AXIS", "Axis for --target-length: x|y|z or 0|1|2 (default: z)") do |v|
        case v.downcase
        when "x", "0"
          length_axis = 0
          cli_set << "length_axis"
        when "y", "1"
          length_axis = 1
          cli_set << "length_axis"
        when "z", "2"
          length_axis = 2
          cli_set << "length_axis"
        else
          cmd.fail("Invalid --length-axis value '#{v}' (expected x, y, z, 0, 1, or 2)")
        end
      end
      cmd.parser.on("--length-tol M", "Tolerance for --target-length (default: 0.25)") do |v|
        val = v.to_f64?
        if val && val >= 0.0
          length_tol = val
          cli_set << "length_tol"
        else
          cmd.fail("Invalid --length-tol value: #{v}")
        end
      end
      cmd.parser.on("--deep", "Deep binary buffer validation (alignment, NaN/Inf, min/max, indices, normals)") do
        deep = true
        cli_set << "deep"
      end
      cmd.parser.on("--no-anim-overlaps", "Fail if two animation clips target the same node/property") do
        check_anim_overlaps = true
        cli_set << "check_animation_overlaps"
      end
      cmd.parser.on("--forbid-node-prefix PREFIX", "Fail if any node name starts with PREFIX (repeatable)") do |v|
        forbid_node_prefixes << v
        cli_set << "forbid_node_prefixes"
      end
      cmd.parser.on("--forbid-node-prefixes LIST", "Fail if any node name starts with comma-separated prefixes") do |v|
        v.split(',').each do |p|
          stripped = p.strip
          forbid_node_prefixes << stripped unless stripped.empty?
        end
        cli_set << "forbid_node_prefixes"
      end
      cmd.parser.on("--require-node-prefix PREFIX=MIN", "Require at least MIN nodes starting with PREFIX (repeatable)") do |v|
        if eq_idx = v.rindex('=')
          pref = v[0...eq_idx]
          min_str = v[(eq_idx + 1)..]
          val = min_str.to_i32?
          if !pref.empty? && val && val >= 0
            require_node_prefixes[pref] = val
            cli_set << "require_node_prefixes"
          else
            cmd.fail("Invalid --require-node-prefix value '#{v}' (expected PREFIX=MIN)")
          end
        else
          cmd.fail("Invalid --require-node-prefix value '#{v}' (expected PREFIX=MIN)")
        end
      end
      cmd.parser.on("--check-uv-bounds", "Fail if TEXCOORD_0 values fall significantly outside [0, 1]") do
        check_uv_bounds = true
        cli_set << "check_uv_bounds"
      end
      cmd.parser.on("--min-uv-utilization F", "Fail if packed TEXCOORD_0 raster coverage is below F in (0, 1]") do |v|
        val = v.to_f64?
        if val && val > 0.0 && val <= 1.0
          min_uv_utilization = val
          cli_set << "min_uv_utilization"
        else
          cmd.fail("Invalid --min-uv-utilization value '#{v}' (expected (0, 1])")
        end
      end
      cmd.parser.on("--check-degenerate-tris", "Fail if any mesh contains zero-area triangles") do
        check_degenerate_tris = true
        cli_set << "check_degenerate_tris"
      end
      cmd.parser.on("--check-textures", "Check embedded/external raster textures for blank/all-black bakes and normal map validity") do
        check_textures = true
        cli_set << "check_textures"
      end
      cmd.parser.on("--check-normal-maps", "Validate tangent-space normal maps (mean Z+ and unit vector length)") do
        check_normal_maps = true
        cli_set << "check_normal_maps"
      end
      cmd.parser.on("--min-texture-std F", "Minimum channel stddev before flagging flat non-normal textures (default: 0.005)") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          min_texture_std = val
          cli_set << "min_texture_std"
        else
          cmd.fail("Invalid --min-texture-std value: #{v}")
        end
      end
      cmd.parser.on("--max-uv-overlap F", "Fail if UV overlap fraction in any material exceeds F in [0, 1]") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val <= 1.0 && val.finite?
          max_uv_overlap = val
          cli_set << "max_uv_overlap"
        else
          cmd.fail("Invalid --max-uv-overlap value '#{v}' (expected [0, 1])")
        end
      end
      cmd.parser.on("--min-texel-density F", "Fail if median texel density (px/m) is below F") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          min_texel_density = val
          cli_set << "min_texel_density"
        else
          cmd.fail("Invalid --min-texel-density value: #{v}")
        end
      end
      cmd.parser.on("--max-texel-density F", "Fail if median texel density (px/m) exceeds F") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          max_texel_density = val
          cli_set << "max_texel_density"
        else
          cmd.fail("Invalid --max-texel-density value: #{v}")
        end
      end
      cmd.parser.on("--check-non-manifold", "Warn if meshes contain non-manifold edges (> 2 faces sharing an edge)") do
        check_non_manifold = true
        cli_set << "check_non_manifold"
      end
      cmd.parser.on("--strict", "Treat warnings as errors") do
        strict = true
        cli_set << "strict"
      end
      cmd.parser.on("--include-metrics", "Include geometry, draw calls, bounds, names, and VRAM metrics in JSON/summary output") do
        include_metrics = true
        cli_set << "include_metrics"
      end
      cmd.parser.on("--max-splats N", "Fail if Gaussian splat count exceeds N (supports k/m suffix)") do |v|
        max_splats = Checker.parse_count(v)
        cli_set << "max_splats"
      rescue ex : ArgumentError
        cmd.fail(ex.message || "Invalid --max-splats value: #{v}")
      end
      cmd.parser.on("--forbid-uncompressed-splats", "Fail if any Gaussian splat primitive lacks SPZ compression") do
        forbid_uncompressed_splats = true
        cli_set << "forbid_uncompressed_splats"
      end
      cmd.parser.on("--require-physics-collider", "Fail if no KHR_physics_rigid_bodies collider/trigger is present") do
        require_physics_collider = true
        cli_set << "require_physics_collider"
      end
      cmd.parser.on("--min-y Y", "Assert world bounding-box min Y matches Y (within --y-tol)") do |v|
        val = v.to_f64?
        if val && val.finite?
          min_y = val
          cli_set << "min_y"
        else
          cmd.fail("Invalid --min-y value: #{v}")
        end
      end
      cmd.parser.on("--max-y Y", "Assert world bounding-box max Y matches Y (within --y-tol)") do |v|
        val = v.to_f64?
        if val && val.finite?
          max_y = val
          cli_set << "max_y"
        else
          cmd.fail("Invalid --max-y value: #{v}")
        end
      end
      cmd.parser.on("--min-y-min Y", "Fail if world bounding-box min Y is below Y (strict, no --y-tol)") do |v|
        val = v.to_f64?
        if val && val.finite?
          min_y_min = val
          cli_set << "min_y_min"
        else
          cmd.fail("Invalid --min-y-min value: #{v}")
        end
      end
      cmd.parser.on("--min-y-max Y", "Fail if world bounding-box min Y exceeds Y (strict, no --y-tol)") do |v|
        val = v.to_f64?
        if val && val.finite?
          min_y_max = val
          cli_set << "min_y_max"
        else
          cmd.fail("Invalid --min-y-max value: #{v}")
        end
      end
      cmd.parser.on("--max-y-min Y", "Fail if world bounding-box max Y is below Y (strict, no --y-tol)") do |v|
        val = v.to_f64?
        if val && val.finite?
          max_y_min = val
          cli_set << "max_y_min"
        else
          cmd.fail("Invalid --max-y-min value: #{v}")
        end
      end
      cmd.parser.on("--max-y-max Y", "Fail if world bounding-box max Y exceeds Y (strict, no --y-tol)") do |v|
        val = v.to_f64?
        if val && val.finite?
          max_y_max = val
          cli_set << "max_y_max"
        else
          cmd.fail("Invalid --max-y-max value: #{v}")
        end
      end
      cmd.parser.on("--y-tol M", "Tolerance in meters for --min-y and --max-y (default: 0.02)") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          y_tol = val
          cli_set << "y_tol"
        else
          cmd.fail("Invalid --y-tol value: #{v}")
        end
      end
      cmd.parser.on("--center-x-tol M", "Fail if world X pivot center |cx| exceeds M meters") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          center_x_tol = val
          cli_set << "center_x_tol"
        else
          cmd.fail("Invalid --center-x-tol value: #{v}")
        end
      end
      cmd.parser.on("--center-z-tol M", "Fail if world Z pivot center |cz| exceeds M meters") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          center_z_tol = val
          cli_set << "center_z_tol"
        else
          cmd.fail("Invalid --center-z-tol value: #{v}")
        end
      end
      cmd.parser.on("--require-material-prefix SPEC", "Require material(s) starting with PREFIX or PREFIX=MIN (repeatable)") do |v|
        if eq_idx = v.rindex('=')
          pref = v[0...eq_idx]
          min_val = v[(eq_idx + 1)..].to_i32?
          if !pref.empty? && min_val && min_val >= 0
            require_material_prefixes[pref] = min_val
            cli_set << "require_material_prefixes"
          else
            cmd.fail("Invalid --require-material-prefix value '#{v}' (expected PREFIX or PREFIX=MIN)")
          end
        elsif !v.empty?
          require_material_prefixes[v] = 1
          cli_set << "require_material_prefixes"
        else
          cmd.fail("Invalid --require-material-prefix value '#{v}'")
        end
      end
      cmd.parser.on("--require-material NAME", "Require an exact material name to exist (repeatable)") do |v|
        require_materials << v unless v.empty?
        cli_set << "require_materials"
      end
      cmd.parser.on("--forbid-material-prefix PREFIX", "Fail if any material name starts with PREFIX (repeatable)") do |v|
        forbid_material_prefixes << v unless v.empty?
        cli_set << "forbid_material_prefixes"
      end
      cmd.parser.on("--forbid-material-regex PATTERN", "Fail if any material name matches PCRE2 regex PATTERN (repeatable)") do |v|
        Regex.new(v)
        forbid_material_regexes << v unless v.empty?
        cli_set << "forbid_material_regexes"
      rescue ex : ArgumentError
        cmd.fail("Invalid --forbid-material-regex pattern '#{v}': #{ex.message}")
      end
      cmd.parser.on("--forbid-untextured-materials", "Fail if any material (or default-material primitive) has no textures assigned") do
        forbid_untextured_materials = true
        cli_set << "forbid_untextured_materials"
      end
      cmd.parser.on("--allow-untextured-material GLOB", "Allow untextured material matching GLOB when --forbid-untextured-materials is set (repeatable)") do |v|
        allow_untextured_materials << v unless v.empty?
        cli_set << "allow_untextured_materials"
      end
      cmd.parser.on("--allow-untextured-materials LIST", "Comma-separated/repeatable untextured material globs to allow") do |v|
        v.split(',').each { |item| s = item.strip; allow_untextured_materials << s unless s.empty? }
        cli_set << "allow_untextured_materials"
      end
      cmd.parser.on("--config PATH", "JSON budget manifest with per-glob rules") { |v| config_path = v }
      cmd.parser.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
      cmd.add_jobs("Parallel worker count for batch mode (default: CPU count)")
      cmd.parser.on("-q", "--quiet", "In batch mode, print only failing/warning files and summary") { quiet = true }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.empty?
        stderr.puts "Usage: facet check <path...> [options]"
        return 2
      end

      if (lo = min_y_min) && (hi = min_y_max) && lo > hi
        stderr.puts "Invalid Y-bound range: --min-y-min (#{lo}) cannot exceed --min-y-max (#{hi})"
        return 2
      end
      if (lo = max_y_min) && (hi = max_y_max) && lo > hi
        stderr.puts "Invalid Y-bound range: --max-y-min (#{lo}) cannot exceed --max-y-max (#{hi})"
        return 2
      end

      config = Checker::CheckConfig.new(
        max_triangles: max_triangles,
        min_triangles: min_triangles,
        max_draw_calls: max_draw_calls,
        max_texture_size: max_texture_size,
        max_file_size: max_file_size,
        require_pow2: require_pow2,
        strict: strict,
        deep: deep,
        require_nodes: require_nodes,
        require_animations: require_animations,
        require_normals: require_normals,
        require_uvs: require_uvs,
        target_length: target_length,
        length_axis: length_axis,
        length_tol: length_tol,
        check_animation_overlaps: check_anim_overlaps,
        forbid_node_prefixes: forbid_node_prefixes,
        require_node_prefixes: require_node_prefixes,
        check_uv_bounds: check_uv_bounds,
        min_uv_utilization: min_uv_utilization,
        check_degenerate_tris: check_degenerate_tris,
        check_textures: check_textures,
        check_normal_maps: check_normal_maps,
        min_texture_std: min_texture_std,
        max_uv_overlap: max_uv_overlap,
        min_texel_density: min_texel_density,
        max_texel_density: max_texel_density,
        check_non_manifold: check_non_manifold,
        include_metrics: include_metrics,
        max_splats: max_splats,
        forbid_uncompressed_splats: forbid_uncompressed_splats,
        require_physics_collider: require_physics_collider,
        min_y: min_y,
        max_y: max_y,
        y_tol: y_tol,
        center_x_tol: center_x_tol,
        center_z_tol: center_z_tol,
        require_material_prefixes: require_material_prefixes,
        require_materials: require_materials,
        forbid_material_prefixes: forbid_material_prefixes,
        forbid_material_regexes: forbid_material_regexes,
        min_y_min: min_y_min,
        min_y_max: min_y_max,
        max_y_min: max_y_min,
        max_y_max: max_y_max,
        forbid_untextured_materials: forbid_untextured_materials,
        allow_untextured_materials: allow_untextured_materials
      )

      budget_cfg = config_path.try { |path| BudgetConfig.load(path) }

      if !cmd.json_mode? && positional.size == 1 && !File.directory?(positional[0])
        resolved = budget_cfg ? BudgetConfig.resolve_for(positional[0], budget_cfg, config, cli_set) : config
        result = if cdir = cache_dir
                   b_res = Batch.check([positional[0]], config, config_resolver: ->(_f : String) { resolved }, jobs: 1, cache_dir: cdir)
                   b_res.results[0]
                 else
                   Facet.check(positional[0], resolved)
                 end
        print_check_result(result, stdout)
        result.passed? ? 0 : 1
      else
        resolver : Proc(String, Checker::CheckConfig)? = nil
        if bc = budget_cfg
          resolver = ->(path : String) { BudgetConfig.resolve_for(path, bc, config, cli_set) }
        end
        batch = Batch.check(positional, config, config_resolver: resolver, jobs: cmd.jobs, cache_dir: cache_dir)
        if batch.total_files == 0
          emit_error("No .glb or .gltf files found in given path(s)", cmd.try(&.json_mode?) == true, stdout, stderr)
          return 1
        end
        if cmd.json_mode?
          stdout.puts batch.to_json
        else
          print_batch_check(batch, stdout, quiet)
        end
        batch.passed? ? 0 : 1
      end
    rescue ex : Facet::Error
      emit_error(ex.message || "Check failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_diff(args : Array(String), stdout : IO, stderr : IO) : Int32
      cmd = CommandParser.new("diff", "Usage: facet diff <before> <after> [--json]")
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.size != 2
        stderr.puts "Usage: facet diff <before> <after> [--json]"
        return 2
      end

      report = Facet.diff(positional[0], positional[1])
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        print_diff_report(report, stdout)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Diff failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
