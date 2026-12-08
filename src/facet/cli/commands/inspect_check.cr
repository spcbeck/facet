module Facet
  module CLI
    private def self.run_inspect(args : Array(String), stdout : IO, stderr : IO) : Int32
      animations_only = false
      mesh_metrics = false
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet inspect <path...> [--animations-only] [--mesh-metrics] [--jobs N] [--json]"
        opts.on("--animations-only", "Fast header-only inspection for animations, overlaps, and metadata") { animations_only = true }
        opts.on("--fast", "Alias for --animations-only") { animations_only = true }
        opts.on("--mesh-metrics", "Compute UV coverage, overlap %, texel density, non-manifold edges, and ACMR-16") { mesh_metrics = true }
        opts.on("-j N", "--jobs=N", "Parallel worker count for batch mode (default: CPU count)") do |v|
          val = v.to_i32?
          if val && val >= 1
            jobs = val
          else
            parse_err ||= "Invalid --jobs value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for inspect: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end

      if err = parse_err
        stderr.puts err
        return 2
      end

      if positional.empty?
        stderr.puts "Usage: facet inspect <path...> [--animations-only] [--mesh-metrics] [--jobs N] [--json]"
        return 2
      end

      if positional.size == 1 && !File.directory?(positional[0])
        report = animations_only ? Inspector.inspect_animations_fast(positional[0]) : Facet.inspect(positional[0], mesh_metrics: mesh_metrics)
        if json_mode
          stdout.puts report.to_json
        else
          print_inspect_report(report, stdout)
        end
      else
        batch = Batch.inspect(positional, jobs: jobs, animations_only: animations_only, mesh_metrics: mesh_metrics)
        if batch.total_files == 0
          emit_error("No .glb or .gltf files found in given path(s)", json_mode == true, stdout, stderr)
          return 1
        end
        if json_mode
          stdout.puts batch.to_json
        else
          print_batch_inspect(batch, stdout)
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Inspect failed", json_mode == true, stdout, stderr)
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
      config_path : String? = nil
      cache_dir : String? = nil
      cli_set = Set(String).new
      jobs = Parallel.default_jobs
      quiet = false
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet check <path...> [options]"
        opts.on("--max-triangles N", "Fail if triangles exceed N (supports k/m suffix)") do |v|
          max_triangles = Checker.parse_count(v)
          cli_set << "max_triangles"
        rescue ex : ArgumentError
          parse_err = ex.message
        end
        opts.on("--min-triangles N", "Fail if triangles are below N (supports k/m suffix)") do |v|
          min_triangles = Checker.parse_count(v)
          cli_set << "min_triangles"
        rescue ex : ArgumentError
          parse_err = ex.message
        end
        opts.on("--max-draw-calls N", "Fail if draw calls exceed N") do |v|
          val = v.to_i32?
          if val && val >= 0
            max_draw_calls = val
            cli_set << "max_draw_calls"
          else
            parse_err = "Invalid --max-draw-calls value: #{v}"
          end
        end
        opts.on("--max-texture-size PX", "Fail if any texture width or height exceeds PX") do |v|
          val = v.to_i32?
          if val && val > 0
            max_texture_size = val
            cli_set << "max_texture_size"
          else
            parse_err = "Invalid --max-texture-size value: #{v}"
          end
        end
        opts.on("--max-file-size SIZE", "Fail if file size exceeds SIZE (e.g. 5MB, 512KB)") do |v|
          max_file_size = Checker.parse_bytes(v)
          cli_set << "max_file_size"
        rescue ex : ArgumentError
          parse_err = ex.message
        end
        opts.on("--require-pow2", "Fail if any texture dimensions are not power-of-two") do
          require_pow2 = true
          cli_set << "require_pow2"
        end
        opts.on("--require-node NAME", "Require a named node to exist (repeatable)") do |v|
          require_nodes << v
          cli_set << "require_nodes"
        end
        opts.on("--require-animation NAME", "Require a named animation clip to exist (repeatable)") do |v|
          require_animations << v
          cli_set << "require_animations"
        end
        opts.on("--require-normals", "Require NORMAL attribute on every mesh primitive") do
          require_normals = true
          cli_set << "require_normals"
        end
        opts.on("--require-uvs MODE", "Require TEXCOORD_0 ('textured' or 'all')") do |v|
          mode = v.downcase
          if mode == "textured" || mode == "all"
            require_uvs = mode
            cli_set << "require_uvs"
          else
            parse_err = "Invalid --require-uvs value '#{v}' (expected 'textured' or 'all')"
          end
        end
        opts.on("--target-length M", "Assert bounding-box extent along length axis matches M") do |v|
          val = v.to_f64?
          if val && val > 0.0
            target_length = val
            cli_set << "target_length"
          else
            parse_err = "Invalid --target-length value: #{v}"
          end
        end
        opts.on("--length-axis AXIS", "Axis for --target-length: x|y|z or 0|1|2 (default: z)") do |v|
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
            parse_err = "Invalid --length-axis value '#{v}' (expected x, y, z, 0, 1, or 2)"
          end
        end
        opts.on("--length-tol M", "Tolerance for --target-length (default: 0.25)") do |v|
          val = v.to_f64?
          if val && val >= 0.0
            length_tol = val
            cli_set << "length_tol"
          else
            parse_err = "Invalid --length-tol value: #{v}"
          end
        end
        opts.on("--deep", "Deep binary buffer validation (alignment, NaN/Inf, min/max, indices, normals)") do
          deep = true
          cli_set << "deep"
        end
        opts.on("--no-anim-overlaps", "Fail if two animation clips target the same node/property") do
          check_anim_overlaps = true
          cli_set << "check_animation_overlaps"
        end
        opts.on("--forbid-node-prefix PREFIX", "Fail if any node name starts with PREFIX (repeatable)") do |v|
          forbid_node_prefixes << v
          cli_set << "forbid_node_prefixes"
        end
        opts.on("--forbid-node-prefixes LIST", "Fail if any node name starts with comma-separated prefixes") do |v|
          v.split(',').each do |p|
            stripped = p.strip
            forbid_node_prefixes << stripped unless stripped.empty?
          end
          cli_set << "forbid_node_prefixes"
        end
        opts.on("--require-node-prefix PREFIX=MIN", "Require at least MIN nodes starting with PREFIX (repeatable)") do |v|
          if eq_idx = v.rindex('=')
            pref = v[0...eq_idx]
            min_str = v[(eq_idx + 1)..]
            val = min_str.to_i32?
            if !pref.empty? && val && val >= 0
              require_node_prefixes[pref] = val
              cli_set << "require_node_prefixes"
            else
              parse_err ||= "Invalid --require-node-prefix value '#{v}' (expected PREFIX=MIN)"
            end
          else
            parse_err ||= "Invalid --require-node-prefix value '#{v}' (expected PREFIX=MIN)"
          end
        end
        opts.on("--check-uv-bounds", "Fail if TEXCOORD_0 values fall significantly outside [0, 1]") do
          check_uv_bounds = true
          cli_set << "check_uv_bounds"
        end
        opts.on("--min-uv-utilization F", "Fail if packed TEXCOORD_0 raster coverage is below F in (0, 1]") do |v|
          val = v.to_f64?
          if val && val > 0.0 && val <= 1.0
            min_uv_utilization = val
            cli_set << "min_uv_utilization"
          else
            parse_err ||= "Invalid --min-uv-utilization value '#{v}' (expected (0, 1])"
          end
        end
        opts.on("--check-degenerate-tris", "Fail if any mesh contains zero-area triangles") do
          check_degenerate_tris = true
          cli_set << "check_degenerate_tris"
        end
        opts.on("--check-textures", "Check embedded/external raster textures for blank/all-black bakes and normal map validity") do
          check_textures = true
          cli_set << "check_textures"
        end
        opts.on("--check-normal-maps", "Validate tangent-space normal maps (mean Z+ and unit vector length)") do
          check_normal_maps = true
          cli_set << "check_normal_maps"
        end
        opts.on("--min-texture-std F", "Minimum channel stddev before flagging flat non-normal textures (default: 0.005)") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            min_texture_std = val
            cli_set << "min_texture_std"
          else
            parse_err ||= "Invalid --min-texture-std value: #{v}"
          end
        end
        opts.on("--max-uv-overlap F", "Fail if UV overlap fraction in any material exceeds F in [0, 1]") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val <= 1.0 && val.finite?
            max_uv_overlap = val
            cli_set << "max_uv_overlap"
          else
            parse_err ||= "Invalid --max-uv-overlap value '#{v}' (expected [0, 1])"
          end
        end
        opts.on("--min-texel-density F", "Fail if median texel density (px/m) is below F") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            min_texel_density = val
            cli_set << "min_texel_density"
          else
            parse_err ||= "Invalid --min-texel-density value: #{v}"
          end
        end
        opts.on("--max-texel-density F", "Fail if median texel density (px/m) exceeds F") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            max_texel_density = val
            cli_set << "max_texel_density"
          else
            parse_err ||= "Invalid --max-texel-density value: #{v}"
          end
        end
        opts.on("--check-non-manifold", "Warn if meshes contain non-manifold edges (> 2 faces sharing an edge)") do
          check_non_manifold = true
          cli_set << "check_non_manifold"
        end
        opts.on("--strict", "Treat warnings as errors") do
          strict = true
          cli_set << "strict"
        end
        opts.on("--config PATH", "JSON budget manifest with per-glob rules") { |v| config_path = v }
        opts.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
        opts.on("-j N", "--jobs=N", "Parallel worker count for batch mode (default: CPU count)") do |v|
          val = v.to_i32?
          if val && val >= 1
            jobs = val
          else
            parse_err ||= "Invalid --jobs value: #{v}"
          end
        end
        opts.on("-q", "--quiet", "In batch mode, print only failing/warning files and summary") { quiet = true }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for check: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end

      if err = parse_err
        stderr.puts err
        return 2
      end

      if positional.empty?
        stderr.puts "Usage: facet check <path...> [options]"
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
        check_non_manifold: check_non_manifold
      )

      budget_cfg = config_path.try { |path| BudgetConfig.load(path) }

      if positional.size == 1 && !File.directory?(positional[0])
        resolved = budget_cfg ? BudgetConfig.resolve_for(positional[0], budget_cfg, config, cli_set) : config
        result = if cdir = cache_dir
                   b_res = Batch.check([positional[0]], config, config_resolver: ->(_f : String) { resolved }, jobs: 1, cache_dir: cdir)
                   b_res.results[0]
                 else
                   Facet.check(positional[0], resolved)
                 end
        if json_mode
          stdout.puts result.to_json
        else
          print_check_result(result, stdout)
        end
        result.passed? ? 0 : 1
      else
        resolver : Proc(String, Checker::CheckConfig)? = nil
        if bc = budget_cfg
          resolver = ->(path : String) { BudgetConfig.resolve_for(path, bc, config, cli_set) }
        end
        batch = Batch.check(positional, config, config_resolver: resolver, jobs: jobs, cache_dir: cache_dir)
        if batch.total_files == 0
          emit_error("No .glb or .gltf files found in given path(s)", json_mode == true, stdout, stderr)
          return 1
        end
        if json_mode
          stdout.puts batch.to_json
        else
          print_batch_check(batch, stdout, quiet)
        end
        batch.passed? ? 0 : 1
      end
    rescue ex : Facet::Error
      emit_error(ex.message || "Check failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_diff(args : Array(String), stdout : IO, stderr : IO) : Int32
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet diff <before> <after> [--json]"
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for diff: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end
      if err = parse_err
        stderr.puts err
        return 2
      end

      if positional.size != 2
        stderr.puts "Usage: facet diff <before> <after> [--json]"
        return 2
      end

      report = Facet.diff(positional[0], positional[1])
      if json_mode
        stdout.puts report.to_json
      else
        print_diff_report(report, stdout)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Diff failed", json_mode == true, stdout, stderr)
      1
    end
  end
end
