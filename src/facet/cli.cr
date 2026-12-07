require "option_parser"
require "json"

module Facet
  module CLI
    def self.run(args : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      if args.empty?
        print_main_help(stdout)
        return 0
      end

      first = args[0]
      case first
      when "-v", "--version"
        stdout.puts "facet #{Facet::VERSION}"
        0
      when "-h", "--help", "help"
        if args.size > 1 && first == "help"
          return run([args[1], "--help"], stdout, stderr)
        end
        print_main_help(stdout)
        0
      when "inspect"
        run_inspect(args[1..], stdout, stderr)
      when "pack"
        run_pack(args[1..], stdout, stderr)
      when "unpack"
        run_unpack(args[1..], stdout, stderr)
      when "extract"
        run_extract(args[1..], stdout, stderr)
      when "check"
        run_check(args[1..], stdout, stderr)
      when "prune"
        run_prune(args[1..], stdout, stderr)
      when "mat"
        run_mat(args[1..], stdout, stderr)
      when "dedup"
        run_dedup(args[1..], stdout, stderr)
      when "normalize"
        run_normalize(args[1..], stdout, stderr)
      when "resize"
        run_resize(args[1..], stdout, stderr)
      when "tex"
        run_tex(args[1..], stdout, stderr)
      when "montage"
        run_montage(args[1..], stdout, stderr)
      when "img-diff"
        run_img_diff(args[1..], stdout, stderr)
      when "uv-plot"
        run_uv_plot(args[1..], stdout, stderr)
      when "orm-pack"
        run_orm_pack(args[1..], stdout, stderr)
      when "weld"
        run_weld(args[1..], stdout, stderr)
      when "optimize"
        run_optimize(args[1..], stdout, stderr)
      when "join"
        run_join(args[1..], stdout, stderr)
      when "atlas"
        run_atlas(args[1..], stdout, stderr)
      when "diff"
        run_diff(args[1..], stdout, stderr)
      when "anim"
        run_anim(args[1..], stdout, stderr)
      when "tangents"
        run_tangents(args[1..], stdout, stderr)
      when "simplify"
        run_simplify(args[1..], stdout, stderr)
      when "reorder"
        run_reorder(args[1..], stdout, stderr)
      when "replace-image"
        run_replace_image(args[1..], stdout, stderr)
      when "lod"
        run_lod(args[1..], stdout, stderr)
      when "collider"
        run_collider(args[1..], stdout, stderr)
      when "instance"
        run_instance(args[1..], stdout, stderr)
      when "scene"
        run_scene(args[1..], stdout, stderr)
      when "skin"
        run_skin(args[1..], stdout, stderr)
      when "quantize"
        run_quantize(args[1..], stdout, stderr)
      when "compress"
        run_compress(args[1..], stdout, stderr)
      when "audit-dups"
        run_audit_dups(args[1..], stdout, stderr)
      when "godot-imports"
        run_godot_imports(args[1..], stdout, stderr)
      when "report"
        run_report(args[1..], stdout, stderr)
      when "watch"
        run_watch(args[1..], stdout, stderr)
      else
        stderr.puts "Unknown command: '#{first}'"
        stderr.puts "Run 'facet --help' for usage."
        2
      end
    end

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

    private def self.run_pack(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet pack <input.gltf> -o <output.glb> [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb path") { |v| output_path = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for pack: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet pack <input.gltf> -o <output.glb> [--json]"
        return 2
      end

      res = Facet.pack(positional[0], dest)
      if json_mode
        stdout.puts res.to_json
      else
        stdout.puts "Packed #{res.input} -> #{res.output}"
        stdout.puts "  Output size:     #{format_bytes(res.output_bytes)} (#{res.output_bytes} B)"
        stdout.puts "  Buffers merged:  #{res.buffers_merged}"
        stdout.puts "  Images embedded: #{res.images_embedded}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Pack failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_unpack(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet unpack <input.glb> -o <output.gltf> [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .gltf path") { |v| output_path = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for unpack: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet unpack <input.glb> -o <output.gltf> [--json]"
        return 2
      end

      res = Facet.unpack(positional[0], dest)
      if json_mode
        stdout.puts res.to_json
      else
        stdout.puts "Unpacked #{res.input} -> #{res.output}"
        stdout.puts "  Binary buffer:    #{res.bin_file || "(none)"}"
        stdout.puts "  Extracted images: #{res.extracted_images.size}"
        res.extracted_images.each { |img| stdout.puts "    - #{img}" }
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Unpack failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_extract(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_dir : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet extract <file> -o <dir> [--json]"
        opts.on("-o DIR", "--output=DIR", "Output directory for extracted images") { |v| output_dir = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for extract: #{flag}" }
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

      dir = output_dir
      if positional.size != 1 || dir.nil? || dir.empty?
        stderr.puts "Usage: facet extract <file> -o <dir> [--json]"
        return 2
      end

      res = Facet.extract(positional[0], dir)
      if json_mode
        stdout.puts res.to_json
      else
        stdout.puts "Extracted #{res.images.size} image(s) from #{res.input} -> #{res.output_dir}"
        res.images.each do |img|
          dims = (img.width && img.height) ? "#{img.width}x#{img.height}" : "?x?"
          stdout.puts "  [#{img.index}] #{img.path} (#{img.mime_type}, #{dims}, #{format_bytes(img.byte_size)})"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Extract failed", json_mode == true, stdout, stderr)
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

    private def self.run_prune(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      strip_default_extensions = false
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet prune <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--strip-default-extensions", "Strip default-valued KHR material extensions (ior=1.5, specular=1.0, etc.)") do
          strip_default_extensions = true
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for prune: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet prune <input> -o <output> [options]"
        return 2
      end

      report = Facet.prune(positional[0], dest, strip_default_extensions: strip_default_extensions)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Pruned #{positional[0]} -> #{dest}"
        stdout.puts "  Removed: nodes=#{report.nodes_removed} meshes=#{report.meshes_removed} materials=#{report.materials_removed} textures=#{report.textures_removed} images=#{report.images_removed} accessors=#{report.accessors_removed} bufferViews=#{report.buffer_views_removed} exts=#{report.extensions_stripped}"
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Prune failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_mat(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      in_place = false
      list_only = false
      match_globs = [] of String
      roughness : Float64? = nil
      roughness_min : Float64? = nil
      roughness_max : Float64? = nil
      metallic : Float64? = nil
      metallic_min : Float64? = nil
      metallic_max : Float64? = nil
      double_sided : Bool? = nil
      alpha_mode : String? = nil
      alpha_cutoff : Float64? = nil
      strip_default_extensions = false
      remove_extensions = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet mat <input> (--list | -o <output> | --in-place) [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--in-place", "Modify input file in place") { in_place = true }
        opts.on("--list", "List materials and factors without writing an output file") { list_only = true }
        opts.on("--match GLOB", "Material name glob filter (repeatable, default: '*')") { |v| match_globs << v }
        opts.on("--roughness F", "Set roughnessFactor in [0, 1]") do |v|
          val = v.to_f64?
          val ? (roughness = val) : (parse_err ||= "Invalid --roughness value: #{v}")
        end
        opts.on("--roughness-min F", "Clamp roughnessFactor >= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (roughness_min = val) : (parse_err ||= "Invalid --roughness-min value: #{v}")
        end
        opts.on("--roughness-max F", "Clamp roughnessFactor <= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (roughness_max = val) : (parse_err ||= "Invalid --roughness-max value: #{v}")
        end
        opts.on("--metallic F", "Set metallicFactor in [0, 1]") do |v|
          val = v.to_f64?
          val ? (metallic = val) : (parse_err ||= "Invalid --metallic value: #{v}")
        end
        opts.on("--metallic-min F", "Clamp metallicFactor >= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (metallic_min = val) : (parse_err ||= "Invalid --metallic-min value: #{v}")
        end
        opts.on("--metallic-max F", "Clamp metallicFactor <= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (metallic_max = val) : (parse_err ||= "Invalid --metallic-max value: #{v}")
        end
        opts.on("--double-sided BOOL", "Set doubleSided (true/false)") do |v|
          case v.downcase
          when "true", "1", "yes"  then double_sided = true
          when "false", "0", "no"  then double_sided = false
          else                          parse_err ||= "Invalid --double-sided value: #{v}"
          end
        end
        opts.on("--alpha-mode MODE", "Set alphaMode (OPAQUE, MASK, or BLEND)") { |v| alpha_mode = v }
        opts.on("--alpha-cutoff F", "Set alphaCutoff (>= 0.0)") do |v|
          val = v.to_f64?
          val ? (alpha_cutoff = val) : (parse_err ||= "Invalid --alpha-cutoff value: #{v}")
        end
        opts.on("--strip-default-extensions", "Strip default-valued KHR material extensions") { strip_default_extensions = true }
        opts.on("--remove-extension NAME", "Remove named material extension (repeatable)") { |v| remove_extensions << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for mat: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || (!list_only && !in_place && (dest.nil? || dest.empty?)) || (in_place && !dest.nil?)
        stderr.puts "Usage: facet mat <input> (--list | -o <output> | --in-place) [options]"
        return 2
      end

      src = positional[0]
      out_file = list_only ? nil : (in_place ? src : dest.not_nil!)
      opts = Transforms::MatOptions.new(
        match_globs: match_globs.empty? ? ["*"] : match_globs,
        roughness: roughness,
        roughness_min: roughness_min,
        roughness_max: roughness_max,
        metallic: metallic,
        metallic_min: metallic_min,
        metallic_max: metallic_max,
        double_sided: double_sided,
        alpha_mode: alpha_mode,
        alpha_cutoff: alpha_cutoff,
        strip_default_extensions: strip_default_extensions,
        remove_extensions: remove_extensions,
        list_only: list_only
      )

      report = Facet.mat(src, out_file, opts)
      if json_mode
        stdout.puts report.to_json
      else
        action = list_only ? "Listed" : "Updated"
        stdout.puts "#{action} #{report.total_materials} material(s) in #{src} (matched=#{report.materials_matched}, modified=#{report.materials_modified}, exts_stripped=#{report.extensions_stripped})"
        report.materials.each do |m|
          exts = m.extensions.empty? ? "-" : m.extensions.join(",")
          stdout.puts "  [#{m.index}] #{m.name || "<unnamed>"} rough=#{m.roughness_factor} metal=#{m.metallic_factor} ds=#{m.double_sided} alpha=#{m.alpha_mode} exts=[#{exts}]"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Mat failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_dedup(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet dedup <input> -o <output> [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for dedup: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet dedup <input> -o <output> [--json]"
        return 2
      end

      report = Facet.dedup(positional[0], dest)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Deduplicated #{positional[0]} -> #{dest}"
        stdout.puts "  Removed: images=#{report.images_removed} samplers=#{report.samplers_removed} textures=#{report.textures_removed} materials=#{report.materials_removed} accessors=#{report.accessors_removed}"
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Dedup failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_normalize(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      center = true
      ground = false
      scale_to : Float64? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet normalize <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--ground", "Align minimum Y to 0.0") { ground = true }
        opts.on("--no-center", "Do not center X/Z (or Y) at origin") { center = false }
        opts.on("--scale-to N", "Uniformly scale largest bounding dimension to N") do |v|
          val = v.to_f64?
          if val && val > 0.0
            scale_to = val
          else
            parse_err = "Invalid --scale-to value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for normalize: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet normalize <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::NormalizeOptions.new(center: center, ground: ground, scale_to: scale_to)
      report = Facet.normalize(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Normalized #{positional[0]} -> #{dest}"
        stdout.puts "  Scale factor: #{report.scale_factor.round(6)}"
        stdout.puts "  Translation:  [#{format_vec(report.translation)}]"
        if (nmin = report.new_min) && (nmax = report.new_max)
          stdout.puts "  New bounds:   [#{format_vec(nmin)}] .. [#{format_vec(nmax)}]"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Normalize failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_resize(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      max_size : Int32? = nil
      format : String? = nil
      quality = 85
      filter = "lanczos"
      pow2 = false
      lossless = false
      lossless_data = false
      ktx2_mode = "auto"
      color_max_size : Int32? = nil
      normal_max_size : Int32? = nil
      orm_max_size : Int32? = nil
      emissive_max_size : Int32? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet resize <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--max-size PX", "Maximum texture width or height in pixels") do |v|
          val = v.to_i32?
          if val && val > 0
            max_size = val
          else
            parse_err = "Invalid --max-size value: #{v}"
          end
        end
        opts.on("--format FMT", "Convert image format (png, jpeg, webp, ktx2)") { |v| format = v }
        opts.on("--quality Q", "JPEG/WebP quality 1..100 (default: 85)") do |v|
          val = v.to_i32?
          if val && val >= 1 && val <= 100
            quality = val
          else
            parse_err = "Invalid --quality value: #{v}"
          end
        end
        opts.on("--filter NAME", "Resampling filter: lanczos, bilinear, bicubic, nearest (default: lanczos)") { |v| filter = v }
        opts.on("--pow2", "Floor dimensions to nearest power-of-two") { pow2 = true }
        opts.on("--lossless", "Encode WebP output losslessly for all images") { lossless = true }
        opts.on("--lossless-data", "Encode normal/ORM data textures losslessly in WebP while using --quality for color") { lossless_data = true }
        opts.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s (default: auto)") { |v| ktx2_mode = v }
        opts.on("--color-max-size PX", "Cap baseColorTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            color_max_size = val
          else
            parse_err ||= "Invalid --color-max-size value: #{v}"
          end
        end
        opts.on("--normal-max-size PX", "Cap normalTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            normal_max_size = val
          else
            parse_err ||= "Invalid --normal-max-size value: #{v}"
          end
        end
        opts.on("--orm-max-size PX", "Cap occlusion/metallicRoughness texture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            orm_max_size = val
          else
            parse_err ||= "Invalid --orm-max-size value: #{v}"
          end
        end
        opts.on("--emissive-max-size PX", "Cap emissiveTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            emissive_max_size = val
          else
            parse_err ||= "Invalid --emissive-max-size value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for resize: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet resize <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::ResizeOptions.new(
        max_size: max_size,
        format: format,
        quality: quality,
        filter: filter,
        pow2: pow2,
        lossless: lossless,
        lossless_data: lossless_data,
        ktx2_mode: ktx2_mode,
        color_max_size: color_max_size,
        normal_max_size: normal_max_size,
        orm_max_size: orm_max_size,
        emissive_max_size: emissive_max_size
      )
      report = Facet.resize(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Resized #{positional[0]} -> #{dest}"
        stdout.puts "  Images resized: #{report.images_resized}/#{report.images_processed}"
        stdout.puts "  Payload:        #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        report.images.each do |img|
          status = img.changed? ? "#{img.old_width}x#{img.old_height} -> #{img.new_width}x#{img.new_height} (#{img.new_mime})" : "unchanged"
          stdout.puts "    [#{img.index}] #{status} (#{format_bytes(img.old_bytes)} -> #{format_bytes(img.new_bytes)})"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Resize failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_tex(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      in_place = false
      config_path : String? = nil
      cache_dir : String? = nil
      cli_set = Set(String).new
      max_size : Int32? = nil
      color_max_size : Int32? = nil
      normal_max_size : Int32? = nil
      orm_max_size : Int32? = nil
      format : String? = nil
      quality = 85
      filter = "lanczos"
      pow2 = false
      lossless = false
      lossless_data = false
      ktx2_mode = "auto"
      renormalize_normals = true
      dilate = 0
      flip_normal_y = false
      height_to_normal = false
      normal_strength = 2.0
      swizzle : String? = nil
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet tex <input...> (-o <output> | --in-place) [options]"
        opts.on("-o PATH", "--output=PATH", "Output file or directory") { |v| output_path = v }
        opts.on("--in-place", "Overwrite input raster files in place (deletes old file on format change)") { in_place = true }
        opts.on("--config PATH", "JSON pipeline manifest with per-glob rules") { |v| config_path = v }
        opts.on("--max-size PX", "Maximum texture width or height in pixels") do |v|
          val = v.to_i32?
          if val && val > 0
            max_size = val
            cli_set << "max_size"
          else
            parse_err ||= "Invalid --max-size value: #{v}"
          end
        end
        opts.on("--color-max-size PX", "Cap color/albedo/emissive textures at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            color_max_size = val
            cli_set << "color_max_size"
          else
            parse_err ||= "Invalid --color-max-size value: #{v}"
          end
        end
        opts.on("--normal-max-size PX", "Cap *_normal/*_nrm textures at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            normal_max_size = val
            cli_set << "normal_max_size"
          else
            parse_err ||= "Invalid --normal-max-size value: #{v}"
          end
        end
        opts.on("--orm-max-size PX", "Cap *_orm/*_roughness/*_metallic/*_ao textures at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            orm_max_size = val
            cli_set << "orm_max_size"
          else
            parse_err ||= "Invalid --orm-max-size value: #{v}"
          end
        end
        opts.on("--format FMT", "Convert image format (png, jpeg, webp, ktx2)") { |v| format = v; cli_set << "format" }
        opts.on("--quality Q", "JPEG/WebP quality 1..100 (default: 85)") do |v|
          val = v.to_i32?
          if val && val >= 1 && val <= 100
            quality = val
            cli_set << "quality"
          else
            parse_err ||= "Invalid --quality value: #{v}"
          end
        end
        opts.on("--filter NAME", "Resampling filter: lanczos, bilinear, bicubic, nearest (default: lanczos)") { |v| filter = v; cli_set << "filter" }
        opts.on("--pow2", "Floor dimensions to nearest power-of-two") { pow2 = true; cli_set << "pow2" }
        opts.on("--lossless", "Encode WebP output losslessly for all images") { lossless = true; cli_set << "lossless" }
        opts.on("--lossless-data", "Encode normal/ORM data textures losslessly in WebP while using --quality for color") { lossless_data = true; cli_set << "lossless_data" }
        opts.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s (default: auto)") { |v| ktx2_mode = v; cli_set << "ktx2_mode" }
        opts.on("--no-renormalize-normals", "Skip unit-length renormalization when resizing normal maps") { renormalize_normals = false; cli_set << "renormalize_normals" }
        opts.on("--dilate PX", "Gutter-dilate valid islands outward by PX pixels") do |v|
          val = v.to_i32?
          (val && val >= 0) ? (dilate = val) : (parse_err ||= "Invalid --dilate value: #{v}")
        end
        opts.on("--flip-normal-y", "Invert green channel (OpenGL <-> DirectX normal maps)") { flip_normal_y = true }
        opts.on("--height-to-normal", "Derive tangent-space normal map from luminance height via 3x3 Scharr") { height_to_normal = true }
        opts.on("--normal-strength F", "Slope multiplier for --height-to-normal (default: 2.0)") do |v|
          val = v.to_f64?
          (val && val > 0.0 && val.finite?) ? (normal_strength = val) : (parse_err ||= "Invalid --normal-strength value: #{v}")
        end
        opts.on("--swizzle SPEC", "Remap RGBA channels (e.g. 'orm-to-unity', 'unity-to-orm', 'bgra', 'b,r,0,1-g')") { |v| swizzle = v }
        opts.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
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
        opts.invalid_option { |flag| parse_err ||= "Unknown option for tex: #{flag}" }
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

      dest = output_path
      if positional.empty? || (!in_place && (dest.nil? || dest.empty?)) || (in_place && dest)
        stderr.puts "Usage: facet tex <input...> (-o <output> | --in-place) [options]"
        return 2
      end

      opts = Transforms::TexOptions.new(
        max_size: max_size,
        color_max_size: color_max_size,
        normal_max_size: normal_max_size,
        orm_max_size: orm_max_size,
        format: format,
        quality: quality,
        filter: filter,
        pow2: pow2,
        lossless: lossless,
        lossless_data: lossless_data,
        ktx2_mode: ktx2_mode,
        renormalize_normals: renormalize_normals,
        in_place: in_place,
        dilate: dilate,
        flip_normal_y: flip_normal_y,
        height_to_normal: height_to_normal,
        normal_strength: normal_strength,
        swizzle: swizzle
      )

      pipe_cfg = config_path.try { |path| PipelineConfig.load(path) }

      if !in_place && positional.size == 1 && File.file?(positional[0])
        out_path = dest.not_nil!
        if File.directory?(out_path)
          out_path = File.join(out_path, File.basename(positional[0]))
        end
        resolved_opts = pipe_cfg ? PipelineConfig.resolve_tex(positional[0], pipe_cfg, opts, cli_set) : opts
        rep = Facet.tex(positional[0], out_path, resolved_opts, cache_dir: cache_dir)
        if json_mode
          stdout.puts rep.to_json
        else
          status = rep.changed? ? "#{rep.old_width}x#{rep.old_height} -> #{rep.new_width}x#{rep.new_height} (#{rep.new_mime})" : "unchanged"
          stdout.puts "Processed #{rep.input} -> #{rep.output} [#{rep.role}]: #{status} (#{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)})"
        end
      else
        resolver : Proc(String, Transforms::TexOptions)? = nil
        ex_filter : Proc(String, Bool)? = nil
        if pc = pipe_cfg
          resolver = ->(path : String) { PipelineConfig.resolve_tex(path, pc, opts, cli_set) }
          ex_filter = ->(path : String) { PipelineConfig.excluded?(path, pc) }
        end
        batch = Transforms::Tex.run_batch(
          positional,
          output_dir: in_place ? nil : dest,
          options: opts,
          config_resolver: resolver,
          exclude_filter: ex_filter,
          jobs: jobs,
          cache_dir: cache_dir
        )
        if json_mode
          stdout.puts batch.to_json
        else
          stdout.puts "Processed #{batch.total_files} image(s) (#{batch.files_changed} changed) in #{batch.duration_ms} ms"
          stdout.puts "  Payload: #{format_bytes(batch.input_bytes)} -> #{format_bytes(batch.output_bytes)} (saved #{format_bytes(batch.saved_bytes)}, #{batch.saved_percent}%)"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "tex failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_montage(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      cols = 2
      padding = 8
      bg_rgb = {24_u8, 28_u8, 34_u8}
      tile_width : Int32? = nil
      tile_height : Int32? = nil
      title : String? = nil
      labels = [] of String
      quality = 90
      filter = "lanczos"
      diff_mode = false
      diff_gain = 4.0
      pixel_threshold = 8_u8
      bg_tolerance = 8_u8
      min_ssim : Float64? = nil
      min_fg_ssim : Float64? = nil
      max_changed : Float64? = nil
      max_fg_changed : Float64? = nil
      max_mae : Float64? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet montage <image...> -o <output.png|webp|jpg> [options]"
        opts.on("-o PATH", "--output=PATH", "Output image path") { |v| output_path = v }
        opts.on("--cols N", "Grid column count (default: 2)") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (cols = val) : (parse_err ||= "Invalid --cols value: #{v}")
        end
        opts.on("--padding PX", "Cell padding in pixels (default: 8)") do |v|
          val = v.to_i32?
          (val && val >= 0) ? (padding = val) : (parse_err ||= "Invalid --padding value: #{v}")
        end
        opts.on("--tile-size WxH", "Force uniform cell width x height (e.g. 960x640)") do |v|
          if md = v.match(/^(\d+)x(\d+)$/i)
            tile_width = md[1].to_i32
            tile_height = md[2].to_i32
          else
            parse_err ||= "Invalid --tile-size value '#{v}' (expected WxH)"
          end
        end
        opts.on("--bg R,G,B", "Background RGB color (default: 24,28,34)") do |v|
          parts = v.split(',')
          if parts.size == 3 && parts.all? { |p| (n = p.strip.to_i32?) && n >= 0 && n <= 255 }
            bg_rgb = {parts[0].strip.to_u8, parts[1].strip.to_u8, parts[2].strip.to_u8}
          else
            parse_err ||= "Invalid --bg value '#{v}' (expected R,G,B)"
          end
        end
        opts.on("--title TEXT", "Optional top header title bar") { |v| title = v }
        opts.on("--labels LIST", "Comma-separated per-tile label bars") do |v|
          v.split(',').each { |item| labels << item.strip }
        end
        opts.on("--label TEXT", "Single per-tile label (repeatable, in tile order)") { |v| labels << v }
        opts.on("--quality Q", "JPEG/WebP quality 1..100 (default: 90)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 100) ? (quality = val) : (parse_err ||= "Invalid --quality value: #{v}")
        end
        opts.on("--filter NAME", "Resize filter if tiles differ (lanczos, bilinear, bicubic, nearest)") { |v| filter = v }
        opts.on("--diff", "Insert thermal DIFF heatmap column with SSIM/FG-SSIM badges per before/after pair") { diff_mode = true }
        opts.on("--diff-gain F", "Thermal diff heatmap gain multiplier (default: 4.0)") do |v|
          val = v.to_f64?
          (val && val > 0.0) ? (diff_gain = val) : (parse_err ||= "Invalid --diff-gain value: #{v}")
        end
        opts.on("--pixel-threshold N", "Per-channel delta threshold 0..255 (default: 8)") do |v|
          val = v.to_i32?
          (val && val >= 0 && val <= 255) ? (pixel_threshold = val.to_u8) : (parse_err ||= "Invalid --pixel-threshold value: #{v}")
        end
        opts.on("--bg-tolerance N", "Foreground detection tolerance from corners 0..255 (default: 8)") do |v|
          val = v.to_i32?
          (val && val >= 0 && val <= 255) ? (bg_tolerance = val.to_u8) : (parse_err ||= "Invalid --bg-tolerance value: #{v}")
        end
        opts.on("--min-ssim F", "Fail (exit 1) if any pair SSIM < F") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 1.0) ? (min_ssim = val) : (parse_err ||= "Invalid --min-ssim value: #{v}")
        end
        opts.on("--min-fg-ssim F", "Fail (exit 1) if any pair foreground SSIM < F") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 1.0) ? (min_fg_ssim = val) : (parse_err ||= "Invalid --min-fg-ssim value: #{v}")
        end
        opts.on("--max-changed PCT", "Fail (exit 1) if changed pixel % > PCT") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 100.0) ? (max_changed = val) : (parse_err ||= "Invalid --max-changed value: #{v}")
        end
        opts.on("--max-fg-changed PCT", "Fail (exit 1) if foreground changed pixel % > PCT") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 100.0) ? (max_fg_changed = val) : (parse_err ||= "Invalid --max-fg-changed value: #{v}")
        end
        opts.on("--max-mae F", "Fail (exit 1) if mean absolute channel error > F") do |v|
          val = v.to_f64?
          (val && val >= 0.0) ? (max_mae = val) : (parse_err ||= "Invalid --max-mae value: #{v}")
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for montage: #{flag}" }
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

      dest = output_path
      if positional.empty? || dest.nil? || dest.empty?
        stderr.puts "Usage: facet montage <image...> -o <output.png|webp|jpg> [options]"
        return 2
      end

      diff_opts = ImgDiff::Options.new(
        pixel_threshold: pixel_threshold,
        bg_tolerance: bg_tolerance,
        gain: diff_gain,
        quality: quality,
        filter: filter,
        min_ssim: min_ssim,
        min_fg_ssim: min_fg_ssim,
        max_changed_percent: max_changed,
        max_fg_changed_percent: max_fg_changed,
        max_mae: max_mae
      )
      opts = Transforms::MontageOptions.new(
        cols: cols,
        padding: padding,
        bg_rgb: bg_rgb,
        tile_width: tile_width,
        tile_height: tile_height,
        title: title,
        labels: labels,
        quality: quality,
        filter: filter,
        diff_mode: diff_mode,
        diff_options: diff_opts
      )
      rep = Facet.montage(positional, dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Montage #{rep.tiles} tile(s) (#{rep.cols}x#{rep.rows}) -> #{rep.output} (#{rep.width}x#{rep.height}, #{format_bytes(rep.bytes)})"
        if diffs = rep.diffs
          diffs.each_with_index do |d, idx|
            tag = d.passed ? "PASS" : "FAIL"
            stdout.puts "  Pair #{idx + 1} [#{tag}]: SSIM=#{d.ssim}, FG_SSIM=#{d.fg_ssim}, PSNR=#{d.psnr_db} dB, FG_CHG=#{d.fg_changed_percent}%, MAE=#{d.mae}"
          end
        end
      end
      rep.passed ? 0 : 1
    rescue ex : Facet::Error
      emit_error(ex.message || "montage failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_uv_plot(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      size = 1024
      material : String? = nil
      all_materials = false
      wireframe = true
      show_overlaps = true
      quality = 90
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet uv-plot <input.glb|gltf> -o <output.png|webp|jpg> [options]"
        opts.on("-o PATH", "--output=PATH", "Output image path") { |v| output_path = v }
        opts.on("--size N", "Square raster resolution in px (64..8192, default: 1024)") do |v|
          val = v.to_i32?
          (val && val >= 64 && val <= 8192) ? (size = val) : (parse_err ||= "Invalid --size value: #{v}")
        end
        opts.on("--material SPEC", "Material index or case-insensitive name substring") { |v| material = v }
        opts.on("--all", "Plot all UV-mapped materials onto one canvas") { all_materials = true }
        opts.on("--no-wireframe", "Omit UV triangle wireframe overlay") { wireframe = false }
        opts.on("--no-overlaps", "Do not highlight overlapping UV texels") { show_overlaps = false }
        opts.on("--quality Q", "JPEG/WebP quality 1..100 (default: 90)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 100) ? (quality = val) : (parse_err ||= "Invalid --quality value: #{v}")
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for uv-plot: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet uv-plot <input.glb|gltf> -o <output.png|webp|jpg> [options]"
        return 2
      end

      opts = MeshAnalyzer::UvPlotOptions.new(
        size: size,
        material: material,
        all_materials: all_materials,
        wireframe: wireframe,
        show_overlaps: show_overlaps,
        quality: quality
      )
      rep = Facet.uv_plot(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "UV plot [#{rep.material}] (#{rep.width}x#{rep.height}, #{rep.triangles} tris) -> #{rep.output} (#{format_bytes(rep.bytes)})"
        stdout.puts "  Coverage: #{(rep.coverage_fraction * 100.0).round(2)}% | Overlap: #{(rep.overlap_fraction * 100.0).round(2)}% | MaxTriUV: #{rep.max_tri_uv_area} | MedianTD: #{rep.texel_density_median} px/m"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "uv-plot failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_img_diff(args : Array(String), stdout : IO, stderr : IO) : Int32
      heatmap_path : String? = nil
      gain = 4.0
      pixel_threshold = 8_u8
      bg_tolerance = 8_u8
      min_ssim : Float64? = nil
      min_fg_ssim : Float64? = nil
      max_changed : Float64? = nil
      max_fg_changed : Float64? = nil
      max_mae : Float64? = nil
      quality = 90
      filter = "lanczos"
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet img-diff <before.png|webp|jpg> <after.png|webp|jpg> [options]"
        opts.on("--heatmap PATH", "Write thermal difference heatmap PNG/WebP/JPG") { |v| heatmap_path = v }
        opts.on("--gain F", "Heatmap amplification gain (default: 4.0)") do |v|
          val = v.to_f64?
          (val && val > 0.0) ? (gain = val) : (parse_err ||= "Invalid --gain value: #{v}")
        end
        opts.on("--pixel-threshold N", "Per-channel delta threshold 0..255 (default: 8)") do |v|
          val = v.to_i32?
          (val && val >= 0 && val <= 255) ? (pixel_threshold = val.to_u8) : (parse_err ||= "Invalid --pixel-threshold value: #{v}")
        end
        opts.on("--bg-tolerance N", "Foreground tolerance from corner background 0..255 (default: 8)") do |v|
          val = v.to_i32?
          (val && val >= 0 && val <= 255) ? (bg_tolerance = val.to_u8) : (parse_err ||= "Invalid --bg-tolerance value: #{v}")
        end
        opts.on("--min-ssim F", "Fail (exit 1) if full-frame SSIM < F") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 1.0) ? (min_ssim = val) : (parse_err ||= "Invalid --min-ssim value: #{v}")
        end
        opts.on("--min-fg-ssim F", "Fail (exit 1) if foreground SSIM < F") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 1.0) ? (min_fg_ssim = val) : (parse_err ||= "Invalid --min-fg-ssim value: #{v}")
        end
        opts.on("--max-changed PCT", "Fail (exit 1) if changed pixel % > PCT") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 100.0) ? (max_changed = val) : (parse_err ||= "Invalid --max-changed value: #{v}")
        end
        opts.on("--max-fg-changed PCT", "Fail (exit 1) if foreground changed pixel % > PCT") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val <= 100.0) ? (max_fg_changed = val) : (parse_err ||= "Invalid --max-fg-changed value: #{v}")
        end
        opts.on("--max-mae F", "Fail (exit 1) if mean absolute error > F") do |v|
          val = v.to_f64?
          (val && val >= 0.0) ? (max_mae = val) : (parse_err ||= "Invalid --max-mae value: #{v}")
        end
        opts.on("--quality Q", "Heatmap JPEG/WebP quality 1..100 (default: 90)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 100) ? (quality = val) : (parse_err ||= "Invalid --quality value: #{v}")
        end
        opts.on("--filter NAME", "Resize filter if dimensions differ (lanczos, bilinear, bicubic, nearest)") { |v| filter = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for img-diff: #{flag}" }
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
      if positional.size != 2
        stderr.puts "Usage: facet img-diff <before.png|webp|jpg> <after.png|webp|jpg> [options]"
        return 2
      end

      opts = ImgDiff::Options.new(
        pixel_threshold: pixel_threshold,
        bg_tolerance: bg_tolerance,
        gain: gain,
        heatmap_path: heatmap_path,
        quality: quality,
        filter: filter,
        min_ssim: min_ssim,
        min_fg_ssim: min_fg_ssim,
        max_changed_percent: max_changed,
        max_fg_changed_percent: max_fg_changed,
        max_mae: max_mae
      )
      rep = Facet.img_diff(positional[0], positional[1], opts)
      if json_mode
        stdout.puts rep.to_json
      else
        tag = rep.passed ? "PASS" : "FAIL"
        stdout.puts "[#{tag}] #{rep.before} vs #{rep.after} (#{rep.width}x#{rep.height}#{rep.resized ? ", resized" : ""})"
        stdout.puts "  SSIM=#{rep.ssim} | FG_SSIM=#{rep.fg_ssim} | PSNR=#{rep.psnr_db} dB | MAE=#{rep.mae} (FG #{rep.fg_mae}) | RMSE=#{rep.rmse}"
        stdout.puts "  Changed: #{rep.changed_pixels}/#{rep.total_pixels} (#{rep.changed_percent}%), FG: #{rep.fg_changed_pixels}/#{rep.fg_pixels} (#{rep.fg_changed_percent}%), MaxDelta=#{rep.max_delta}"
        stdout.puts "  Heatmap: #{rep.heatmap}" if rep.heatmap
        rep.failures.each { |f| stderr.puts "  Threshold failed: #{f}" }
      end
      rep.passed ? 0 : 1
    rescue ex : Facet::Error
      emit_error(ex.message || "img-diff failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_orm_pack(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      unpack_path : String? = nil
      prefix : String? = nil
      ao_path : String? = nil
      roughness_path : String? = nil
      metallic_path : String? = nil
      size : Int32? = nil
      default_ao = 255_u8
      default_roughness = 255_u8
      default_metallic = 0_u8
      format : String? = nil
      quality = 85
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet orm-pack -o <output> [options] | --unpack <orm_img> -o <dir>"
        opts.on("-o PATH", "--output=PATH", "Output ORM image path (or output directory for --unpack)") { |v| output_path = v }
        opts.on("--unpack PATH", "Split packed ORM image into <prefix>_ao, _roughness, _metallic maps in -o dir") { |v| unpack_path = v }
        opts.on("--prefix NAME", "Filename prefix for --unpack outputs") { |v| prefix = v }
        opts.on("--ao PATH", "Ambient Occlusion map (Red channel)") { |v| ao_path = v }
        opts.on("--roughness PATH", "Roughness map (Green channel)") { |v| roughness_path = v }
        opts.on("--metallic PATH", "Metallic map (Blue channel)") { |v| metallic_path = v }
        opts.on("--size PX", "Target max dimension in pixels") do |v|
          val = v.to_i32?
          if val && val > 0
            size = val
          else
            parse_err = "Invalid --size value: #{v}"
          end
        end
        opts.on("--default-ao N", "Default R byte 0..255 when --ao omitted (default: 255)") do |v|
          val = v.to_i32?
          if val && val >= 0 && val <= 255
            default_ao = val.to_u8
          else
            parse_err = "Invalid --default-ao value: #{v}"
          end
        end
        opts.on("--default-roughness N", "Default G byte 0..255 when --roughness omitted (default: 255)") do |v|
          val = v.to_i32?
          if val && val >= 0 && val <= 255
            default_roughness = val.to_u8
          else
            parse_err = "Invalid --default-roughness value: #{v}"
          end
        end
        opts.on("--default-metallic N", "Default B byte 0..255 when --metallic omitted (default: 0)") do |v|
          val = v.to_i32?
          if val && val >= 0 && val <= 255
            default_metallic = val.to_u8
          else
            parse_err = "Invalid --default-metallic value: #{v}"
          end
        end
        opts.on("--format FMT", "Output format: png, jpeg, webp (default: from extension or png)") { |v| format = v }
        opts.on("--quality Q", "JPEG/WebP quality 1..100 (default: 85)") do |v|
          val = v.to_i32?
          if val && val >= 1 && val <= 100
            quality = val
          else
            parse_err = "Invalid --quality value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for orm-pack: #{flag}" }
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

      dest = output_path
      if !positional.empty? || dest.nil? || dest.empty?
        stderr.puts "Usage: facet orm-pack -o <output> [--ao PATH] [--roughness PATH] [--metallic PATH] | --unpack <orm> -o <dir>"
        return 2
      end

      if src_orm = unpack_path
        fmt_str = format ? format.not_nil! : "png"
        u_rep = Facet.orm_unpack(src_orm, dest, prefix: prefix, format: fmt_str, quality: quality)
        if json_mode
          stdout.puts u_rep.to_json
        else
          stdout.puts "Unpacked ORM #{u_rep.input} (#{u_rep.width}x#{u_rep.height}) -> #{u_rep.ao_output}, #{u_rep.roughness_output}, #{u_rep.metallic_output}"
        end
        return 0
      end

      opts = Transforms::OrmPackOptions.new(
        ao_path: ao_path,
        roughness_path: roughness_path,
        metallic_path: metallic_path,
        size: size,
        default_ao: default_ao,
        default_roughness: default_roughness,
        default_metallic: default_metallic,
        format: format,
        quality: quality
      )
      report = Facet.orm_pack(dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Packed ORM -> #{report.output} (#{report.width}x#{report.height}, #{report.mime_type}, #{format_bytes(report.byte_size)})"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "ORM pack failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_atlas(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      max_size = 4096
      padding = 4
      format = "png"
      quality = 90
      lossless = true
      join = true
      include_untextured = true
      preserve_materials = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet atlas <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--max-size PX", "Maximum atlas width/height in pixels (default: 4096)") do |v|
          val = v.to_i32?
          (val && val >= 64) ? (max_size = val) : (parse_err ||= "Invalid --max-size value: #{v}")
        end
        opts.on("--padding PX", "Edge-extrusion gutter padding per tile in pixels (default: 4)") do |v|
          val = v.to_i32?
          (val && val >= 0) ? (padding = val) : (parse_err ||= "Invalid --padding value: #{v}")
        end
        opts.on("--format FMT", "Atlas image format: png, webp, jpeg (default: png)") { |v| format = v }
        opts.on("--quality Q", "Lossy quality 1..100 when --lossy is set (default: 90)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 100) ? (quality = val) : (parse_err ||= "Invalid --quality value: #{v}")
        end
        opts.on("--lossless", "Encode WebP atlas losslessly (default)") { lossless = true }
        opts.on("--lossy", "Encode WebP baseColor/emissive atlas using --quality") { lossless = false }
        opts.on("--no-join", "Skip post-atlas static mesh joining") { join = false }
        opts.on("--no-untextured", "Exclude untextured solid-color materials from atlas merging") { include_untextured = false }
        opts.on("--preserve-material NAME", "Exclude material name or index from atlas merging (repeatable)") { |v| preserve_materials << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for atlas: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet atlas <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::AtlasOptions.new(
        max_size: max_size,
        padding: padding,
        format: format,
        quality: quality,
        lossless: lossless,
        join: join,
        include_untextured: include_untextured,
        preserve_materials: preserve_materials
      )
      rep = Facet.atlas(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Atlas merged #{rep.materials_merged} material(s) (#{rep.materials_skipped} skipped) into #{rep.atlas_width}x#{rep.atlas_height} (#{rep.atlas_images} map(s))"
        stdout.puts "  Draw calls: #{rep.draw_calls_before} -> #{rep.draw_calls_after} | Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "atlas failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_weld(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      tolerance = 1e-4
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet weld <input> -o <output> [--tolerance F] [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--tolerance F", "Float attribute quantization tolerance (default: 1e-4; 0 for exact)") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            tolerance = val
          else
            parse_err = "Invalid --tolerance value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for weld: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet weld <input> -o <output> [--tolerance F] [--json]"
        return 2
      end

      report = Facet.weld(positional[0], dest, Transforms::WeldOptions.new(tolerance: tolerance))
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Welded #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives welded: #{report.primitives_welded}/#{report.primitives_processed}"
        stdout.puts "  Vertices:          #{report.vertices_before} -> #{report.vertices_after} (-#{report.vertices_removed})"
        stdout.puts "  Payload:           #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Weld failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_optimize(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      in_place = false
      config_path : String? = nil
      cache_dir : String? = nil
      cli_set = Set(String).new
      dedup = true
      join = false
      join_keep_nodes = false
      join_keep_largest_name = false
      join_preserve_prefixes = [] of String
      join_preserve_nodes = [] of String
      join_preserve_globs = [] of String
      join_preserve_markers = [] of String
      join_preserve_materials = [] of String
      join_merge_identical_anims = false
      weld = true
      simplify_ratio : Float64? = nil
      simplify_error = 0.01
      simplify_lock_border = false
      tangents = false
      reorder = true
      anim_resample = false
      anim_tolerance = 1e-4
      prune = true
      strip_default_extensions = false
      weld_tolerance = 1e-4
      max_size : Int32? = nil
      format : String? = nil
      quality = 85
      filter = "lanczos"
      pow2 = false
      lossless = false
      lossless_data = false
      ktx2_mode = "auto"
      color_max_size : Int32? = nil
      normal_max_size : Int32? = nil
      orm_max_size : Int32? = nil
      emissive_max_size : Int32? = nil
      normalize = false
      normalize_center = true
      normalize_ground = false
      normalize_scale_to : Float64? = nil
      quantize = false
      compress = false
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet optimize <input...> (-o <output> | --in-place) [options]"
        opts.on("-o PATH", "--output=PATH", "Output file or directory") { |v| output_path = v }
        opts.on("--in-place", "Modify input file(s) in place") { in_place = true }
        opts.on("--config PATH", "JSON pipeline manifest with per-glob rules") { |v| config_path = v }
        opts.on("--no-dedup", "Skip deduplication step") { dedup = false; cli_set << "dedup" }
        opts.on("--join", "Merge static meshes sharing materials before welding") { join = true; cli_set << "join" }
        opts.on("--join-keep-nodes", "Keep empty source mesh nodes when joining") { join_keep_nodes = true; cli_set << "join_keep_nodes" }
        opts.on("--keep-largest-name", "Name each merged node after the highest-triangle source node in its scene") { join_keep_largest_name = true; cli_set << "join_keep_largest_name" }
        opts.on("--preserve-prefix PREFIX", "Protect node subtrees matching PREFIX from join (repeatable)") { |v| join_preserve_prefixes << v; cli_set << "preserve_prefixes" }
        opts.on("--preserve-node NAME", "Protect named node subtree from join (repeatable)") { |v| join_preserve_nodes << v; cli_set << "preserve_nodes" }
        opts.on("--preserve-glob GLOB", "Protect node subtrees whose name matches GLOB from join (repeatable)") { |v| join_preserve_globs << v; cli_set << "preserve_globs" }
        opts.on("--preserve-markers LIST", "Comma-separated/repeatable node prefixes kept intact as empties while static children merge") do |v|
          v.split(',').each { |item| s = item.strip; join_preserve_markers << s unless s.empty? }
          cli_set << "preserve_markers"
        end
        opts.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from join") do |v|
          v.split(',').each { |item| s = item.strip; join_preserve_materials << s unless s.empty? }
          cli_set << "preserve_materials"
        end
        opts.on("--merge-identical-anims", "Also merge animated leaf meshes with identical animation tracks during join") do
          join_merge_identical_anims = true
          cli_set << "merge_identical_anims"
        end
        opts.on("--no-weld", "Skip vertex welding step") { weld = false; cli_set << "weld" }
        opts.on("--simplify-ratio R", "Simplify triangle count by target ratio in (0, 1]") do |v|
          val = v.to_f64?
          if val && val > 0.0 && val <= 1.0
            simplify_ratio = val
            cli_set << "simplify_ratio"
          else
            parse_err = "Invalid --simplify-ratio value: #{v}"
          end
        end
        opts.on("--simplify-error E", "Max relative simplification error (default: 0.01)") do |v|
          val = v.to_f64?
          if val && val >= 0.0
            simplify_error = val
            cli_set << "simplify_error"
          else
            parse_err = "Invalid --simplify-error value: #{v}"
          end
        end
        opts.on("--lock-border", "Lock topological mesh borders during simplification") { simplify_lock_border = true; cli_set << "simplify_lock_border" }
        opts.on("--tangents", "Generate VEC4 TANGENT attributes on normal-mapped primitives") { tangents = true; cli_set << "tangents" }
        opts.on("--no-reorder", "Skip vertex-cache, overdraw, and vertex-fetch reordering") { reorder = false; cli_set << "reorder" }
        opts.on("--anim-resample", "Resample redundant linear keyframes in animation clips") { anim_resample = true; cli_set << "anim_resample" }
        opts.on("--anim-tolerance F", "Animation resampling tolerance (default: 1e-4)") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            anim_tolerance = val
            cli_set << "anim_tolerance"
          else
            parse_err ||= "Invalid --anim-tolerance value: #{v}"
          end
        end
        opts.on("--no-prune", "Skip final prune step") { prune = false; cli_set << "prune" }
        opts.on("--strip-default-extensions", "Strip default-valued KHR material extensions during prune") do
          strip_default_extensions = true
          cli_set << "strip_default_extensions"
        end
        opts.on("--weld-tolerance F", "Vertex weld tolerance (default: 1e-4)") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            weld_tolerance = val
            cli_set << "weld_tolerance"
          else
            parse_err = "Invalid --weld-tolerance value: #{v}"
          end
        end
        opts.on("--max-size PX", "Cap texture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            max_size = val
            cli_set << "max_texture_size"
          else
            parse_err = "Invalid --max-size value: #{v}"
          end
        end
        opts.on("--format FMT", "Convert raster textures (png, jpeg, webp, ktx2)") { |v| format = v; cli_set << "format" }
        opts.on("--quality Q", "JPEG quality 1..100 (default: 85)") do |v|
          val = v.to_i32?
          if val && val >= 1 && val <= 100
            quality = val
            cli_set << "quality"
          else
            parse_err = "Invalid --quality value: #{v}"
          end
        end
        opts.on("--filter NAME", "Texture resize filter: lanczos, bilinear, bicubic, nearest") { |v| filter = v; cli_set << "filter" }
        opts.on("--pow2", "Floor texture dimensions to power-of-two") { pow2 = true; cli_set << "pow2" }
        opts.on("--lossless", "Encode WebP textures losslessly") { lossless = true; cli_set << "lossless" }
        opts.on("--lossless-data", "Encode normal/ORM textures losslessly in WebP while using --quality for color") { lossless_data = true; cli_set << "lossless_data" }
        opts.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s (default: auto)") { |v| ktx2_mode = v; cli_set << "ktx2_mode" }
        opts.on("--color-max-size PX", "Cap baseColorTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            color_max_size = val
            cli_set << "color_max_size"
          else
            parse_err ||= "Invalid --color-max-size value: #{v}"
          end
        end
        opts.on("--normal-max-size PX", "Cap normalTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            normal_max_size = val
            cli_set << "normal_max_size"
          else
            parse_err ||= "Invalid --normal-max-size value: #{v}"
          end
        end
        opts.on("--orm-max-size PX", "Cap occlusion/metallicRoughness texture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            orm_max_size = val
            cli_set << "orm_max_size"
          else
            parse_err ||= "Invalid --orm-max-size value: #{v}"
          end
        end
        opts.on("--emissive-max-size PX", "Cap emissiveTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            emissive_max_size = val
            cli_set << "emissive_max_size"
          else
            parse_err ||= "Invalid --emissive-max-size value: #{v}"
          end
        end
        opts.on("--normalize", "Center and normalize scene bounds") { normalize = true }
        opts.on("--ground", "Ground scene minimum Y to 0.0 (implies --normalize)") { normalize_ground = true }
        opts.on("--no-center", "Do not center X/Z during normalize") { normalize_center = false }
        opts.on("--scale-to N", "Uniformly scale largest dimension to N (implies --normalize)") do |v|
          val = v.to_f64?
          if val && val > 0.0
            normalize_scale_to = val
          else
            parse_err = "Invalid --scale-to value: #{v}"
          end
        end
        opts.on("--quantize", "Apply KHR_mesh_quantization to geometry attributes") { quantize = true; cli_set << "quantize" }
        opts.on("--compress", "Apply EXT_meshopt_compression (quantize + encode geometry)") { compress = true; cli_set << "compress" }
        opts.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
        opts.on("-j N", "--jobs=N", "Parallel worker count for directory batch mode (default: CPU count)") do |v|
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
        opts.invalid_option { |flag| parse_err ||= "Unknown option for optimize: #{flag}" }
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

      dest = output_path
      if positional.empty? || (!in_place && (dest.nil? || dest.empty?)) || (in_place && !dest.nil?)
        stderr.puts "Usage: facet optimize <input...> (-o <output> | --in-place) [options]"
        return 2
      end

      opts = Transforms::OptimizeOptions.new(
        dedup: dedup,
        join: join,
        join_keep_nodes: join_keep_nodes,
        join_keep_largest_name: join_keep_largest_name,
        join_preserve_prefixes: join_preserve_prefixes,
        join_preserve_nodes: join_preserve_nodes,
        join_preserve_globs: join_preserve_globs,
        join_preserve_markers: join_preserve_markers,
        join_preserve_materials: join_preserve_materials,
        join_merge_identical_anims: join_merge_identical_anims,
        weld: weld,
        weld_tolerance: weld_tolerance,
        simplify_ratio: simplify_ratio,
        simplify_error: simplify_error,
        simplify_lock_border: simplify_lock_border,
        tangents: tangents,
        reorder: reorder,
        anim_resample: anim_resample,
        anim_tolerance: anim_tolerance,
        prune: prune,
        strip_default_extensions: strip_default_extensions,
        resize_max_size: max_size,
        resize_format: format,
        resize_quality: quality,
        resize_filter: filter,
        resize_pow2: pow2,
        resize_lossless: lossless,
        resize_lossless_data: lossless_data,
        resize_ktx2_mode: ktx2_mode,
        resize_color_max_size: color_max_size,
        resize_normal_max_size: normal_max_size,
        resize_orm_max_size: orm_max_size,
        resize_emissive_max_size: emissive_max_size,
        normalize: normalize,
        normalize_center: normalize_center,
        normalize_ground: normalize_ground,
        normalize_scale_to: normalize_scale_to,
        quantize: quantize,
        compress: compress
      )

      pipe_cfg = config_path.try { |path| PipelineConfig.load(path) }

      if positional.size == 1 && !File.directory?(positional[0])
        src = positional[0]
        out_file = in_place ? src : dest.not_nil!
        resolved_opts = pipe_cfg ? PipelineConfig.resolve_optimize(src, pipe_cfg, opts, cli_set) : opts
        report = Facet.optimize(src, out_file, resolved_opts, cache_dir: cache_dir)
        if json_mode
          stdout.puts report.to_json
        else
          stdout.puts "Optimized #{report.input} -> #{report.output}"
          stdout.puts "  Size: #{format_bytes(report.input_bytes)} -> #{format_bytes(report.output_bytes)} (saved #{format_bytes(report.saved_bytes)}, #{report.saved_percent}%)"
        end
      else
        resolver : Proc(String, Transforms::OptimizeOptions)? = nil
        ex_filter : Proc(String, Bool)? = nil
        if pc = pipe_cfg
          resolver = ->(path : String) { PipelineConfig.resolve_optimize(path, pc, opts, cli_set) }
          ex_filter = ->(path : String) { PipelineConfig.excluded?(path, pc) }
        end
        batch = Transforms::Optimize.run_batch(
          positional,
          output_dir: in_place ? nil : dest,
          options: opts,
          config_resolver: resolver,
          exclude_filter: ex_filter,
          jobs: jobs,
          cache_dir: cache_dir
        )
        if json_mode
          stdout.puts batch.to_json
        else
          dest_label = in_place ? "(in-place)" : dest
          stdout.puts "Optimized #{batch.total_files} file(s) -> #{dest_label} in #{batch.duration_ms} ms"
          stdout.puts "  Total size: #{format_bytes(batch.input_bytes)} -> #{format_bytes(batch.output_bytes)} (saved #{batch.saved_percent}%)"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Optimize failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_join(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      keep_nodes = false
      keep_largest_name = false
      preserve_prefixes = [] of String
      preserve_nodes = [] of String
      preserve_globs = [] of String
      preserve_markers = [] of String
      preserve_materials = [] of String
      merge_identical_anims = false
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet join <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--keep-nodes", "Keep newly empty source mesh nodes instead of removing them") { keep_nodes = true }
        opts.on("--keep-largest-name", "Name each merged node after the highest-triangle source node in its scene") { keep_largest_name = true }
        opts.on("--preserve-prefix PREFIX", "Protect node subtrees matching PREFIX from merging (repeatable)") { |v| preserve_prefixes << v }
        opts.on("--preserve-node NAME", "Protect named node subtree from merging (repeatable)") { |v| preserve_nodes << v }
        opts.on("--preserve-glob GLOB", "Protect node subtrees whose name matches GLOB from merging (repeatable)") { |v| preserve_globs << v }
        opts.on("--preserve-markers LIST", "Comma-separated/repeatable node prefixes kept intact as empties while static children merge") do |v|
          v.split(',').each { |item| s = item.strip; preserve_markers << s unless s.empty? }
        end
        opts.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from merging") do |v|
          v.split(',').each { |item| s = item.strip; preserve_materials << s unless s.empty? }
        end
        opts.on("--merge-identical-anims", "Also merge animated leaf meshes with identical animation tracks") { merge_identical_anims = true }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for join: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet join <input> -o <output> [options]"
        return 2
      end

      join_opts = Transforms::JoinOptions.new(
        keep_nodes: keep_nodes,
        keep_largest_name: keep_largest_name,
        preserve_prefixes: preserve_prefixes,
        preserve_nodes: preserve_nodes,
        preserve_globs: preserve_globs,
        preserve_markers: preserve_markers,
        preserve_materials: preserve_materials,
        merge_identical_anims: merge_identical_anims
      )
      report = Facet.join(positional[0], dest, join_opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Joined #{positional[0]} -> #{dest}"
        stdout.puts "  Draw calls:    #{report.draw_calls_before} -> #{report.draw_calls_after}"
        stdout.puts "  Meshes:        #{report.meshes_before} -> #{report.meshes_after} (merged groups=#{report.merged_groups}, anim_groups=#{report.animated_groups_merged})"
        stdout.puts "  Payload:       #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Join failed", json_mode == true, stdout, stderr)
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

    private def self.run_anim(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      drop_clips = [] of String
      rename_clips = Hash(String, String).new
      strip_channels = [] of String
      resample = false
      tolerance = 1e-4
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet anim <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--drop-clip NAME", "Drop animation clip by name (repeatable)") { |v| drop_clips << v }
        opts.on("--rename-clip OLD=NEW", "Rename animation clip (repeatable)") do |v|
          eq = v.index('=')
          if eq && eq > 0 && eq < v.size - 1
            rename_clips[v[0...eq]] = v[(eq + 1)..]
          else
            parse_err = "Invalid --rename-clip '#{v}' (expected OLD=NEW)"
          end
        end
        opts.on("--strip-channel SPEC", "Strip channel 'CLIP:NODE' or 'CLIP:NODE:PATH' (repeatable)") { |v| strip_channels << v }
        opts.on("--resample", "Remove redundant collinear/constant keyframes") { resample = true }
        opts.on("--tolerance F", "Resample error tolerance (default: 1e-4)") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            tolerance = val
          else
            parse_err = "Invalid --tolerance value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for anim: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet anim <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::AnimOptions.new(
        drop_clips: drop_clips,
        rename_clips: rename_clips,
        strip_channels: strip_channels,
        resample: resample,
        tolerance: tolerance
      )
      report = Facet.anim(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Updated animations #{positional[0]} -> #{dest}"
        stdout.puts "  Clips:     #{report.clips_before} -> #{report.clips_after} (dropped=#{report.clips_dropped}, renamed=#{report.clips_renamed})"
        stdout.puts "  Channels:  stripped=#{report.channels_stripped}"
        stdout.puts "  Keyframes: #{report.keyframes_before} -> #{report.keyframes_after} (-#{report.keyframes_removed})"
        stdout.puts "  Payload:   #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Anim failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_tangents(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      all = false
      overwrite = false
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet tangents <input> -o <output> [--all] [--overwrite] [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--all", "Generate tangents on all primitives (not just normal-mapped ones)") { all = true }
        opts.on("--overwrite", "Recompute existing TANGENT attributes") { overwrite = true }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for tangents: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet tangents <input> -o <output> [--all] [--overwrite] [--json]"
        return 2
      end

      report = Facet.tangents(positional[0], dest, Transforms::TangentsOptions.new(all: all, overwrite: overwrite))
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Generated tangents #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives updated: #{report.primitives_updated}/#{report.primitives_processed} (#{report.vertices_updated} vertices)"
        stdout.puts "  Payload:            #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Tangents failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_simplify(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      ratio = 0.5
      error = 0.01
      lock_border = false
      vcache = true
      weld = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet simplify <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--ratio R", "Target triangle ratio in (0, 1] (default: 0.5)") do |v|
          val = v.to_f64?
          if val && val > 0.0 && val <= 1.0
            ratio = val
          else
            parse_err = "Invalid --ratio value: #{v}"
          end
        end
        opts.on("--error E", "Max relative error (default: 0.01)") do |v|
          val = v.to_f64?
          if val && val >= 0.0
            error = val
          else
            parse_err = "Invalid --error value: #{v}"
          end
        end
        opts.on("--lock-border", "Lock topological mesh borders") { lock_border = true }
        opts.on("--no-vcache", "Skip vertex-cache / overdraw optimization") { vcache = false }
        opts.on("--no-weld", "Skip pre-simplification vertex weld") { weld = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for simplify: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet simplify <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::SimplifyOptions.new(
        ratio: ratio,
        error: error,
        lock_border: lock_border,
        vcache: vcache,
        weld: weld
      )
      report = Facet.simplify(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Simplified #{positional[0]} -> #{dest}"
        stdout.puts "  Triangles: #{report.triangles_before} -> #{report.triangles_after}"
        stdout.puts "  Vertices:  #{report.vertices_before} -> #{report.vertices_after} (max_error=#{report.max_error})"
        stdout.puts "  Payload:   #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Simplify failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_reorder(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      vcache = true
      overdraw = true
      overdraw_threshold = 1.05
      vfetch = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet reorder <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--no-vcache", "Skip vertex cache optimization") { vcache = false }
        opts.on("--no-overdraw", "Skip overdraw optimization") { overdraw = false }
        opts.on("--overdraw-threshold F", "Overdraw optimization threshold >= 1.0 (default: 1.05)") do |v|
          val = v.to_f64?
          if val && val >= 1.0 && val.finite?
            overdraw_threshold = val
          else
            parse_err ||= "Invalid --overdraw-threshold value: #{v}"
          end
        end
        opts.on("--no-vfetch", "Skip vertex fetch locality remap") { vfetch = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for reorder: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet reorder <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::ReorderOptions.new(
        vcache: vcache,
        overdraw: overdraw,
        overdraw_threshold: overdraw_threshold,
        vfetch: vfetch
      )
      report = Facet.reorder(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Reordered #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives: #{report.primitives_reordered}/#{report.primitives_processed}"
        stdout.puts "  Vertices:   #{report.vertices_before} -> #{report.vertices_after}"
        stdout.puts "  Payload:    #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Reorder failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_replace_image(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      image_pairs = [] of {String, String}
      renames = Hash(String, String).new
      single_target : String? = nil
      single_with : String? = nil
      single_name : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet replace-image <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--image SPEC", "Replace image by TARGET=FILE (repeatable)") do |v|
          idx = v.index('=')
          if idx && idx > 0 && idx < v.size - 1
            image_pairs << {v[0...idx], v[(idx + 1)..]}
          else
            parse_err ||= "Invalid --image specification '#{v}' (expected TARGET=FILE)"
          end
        end
        opts.on("--target TARGET", "Single image name or index to replace") { |v| single_target = v }
        opts.on("--with FILE", "Replacement image file path (used with --target)") { |v| single_with = v }
        opts.on("--name NAME", "Optional new image name (used with --target)") { |v| single_name = v }
        opts.on("--rename SPEC", "Rename replaced image via TARGET=NEW_NAME (repeatable)") do |v|
          idx = v.index('=')
          if idx && idx > 0 && idx < v.size - 1
            renames[v[0...idx]] = v[(idx + 1)..]
          else
            parse_err ||= "Invalid --rename specification '#{v}' (expected TARGET=NEW_NAME)"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for replace-image: #{flag}" }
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

      if !single_target.nil? || !single_with.nil?
        if single_target.nil? || single_target.try(&.empty?) || single_with.nil? || single_with.try(&.empty?)
          stderr.puts "Usage error: --target and --with must both be provided together."
          return 2
        end
      end

      replacements = [] of Transforms::ImageReplacement
      if (tgt = single_target) && (src_file = single_with)
        replacements << Transforms::ImageReplacement.new(
          target: tgt,
          file_path: src_file,
          new_name: single_name || renames[tgt]?
        )
      end
      image_pairs.each do |tgt, src_file|
        replacements << Transforms::ImageReplacement.new(
          target: tgt,
          file_path: src_file,
          new_name: renames[tgt]?
        )
      end

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty? || replacements.empty?
        stderr.puts "Usage: facet replace-image <input> -o <output> (--image TARGET=FILE | --target NAME_OR_INDEX --with FILE)"
        return 2
      end

      report = Facet.replace_image(positional[0], dest, Transforms::ReplaceImageOptions.new(replacements))
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Replaced #{report.images_replaced} image(s) in #{positional[0]} -> #{dest}"
        report.replacements.each do |rep|
          old_dims = (rep.old_width && rep.old_height) ? "#{rep.old_width}x#{rep.old_height}" : "?x?"
          new_dims = (rep.new_width && rep.new_height) ? "#{rep.new_width}x#{rep.new_height}" : "?x?"
          label = rep.old_name || "image_#{rep.index}"
          stdout.puts "  [#{rep.index}] #{label}: #{old_dims} #{rep.old_mime} (#{format_bytes(rep.old_bytes)}) -> #{new_dims} #{rep.new_mime} (#{format_bytes(rep.new_bytes)})"
        end
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "replace-image failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_lod(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_dir : String? = nil
      config_path : String? = nil
      cli_set = Set(String).new
      tiers_spec = "0.5,0.25"
      error = 0.01
      lock_border = false
      weld = true
      join = false
      preserve_prefixes = [] of String
      preserve_nodes = [] of String
      preserve_markers = [] of String
      preserve_materials = [] of String
      merge_identical_anims = false
      format : String? = nil
      quality = 85
      filter = "bilinear"
      pow2 = false
      lossless = false
      lossless_data = false
      ktx2_mode = "auto"
      color_max_size : Int32? = nil
      normal_max_size : Int32? = nil
      orm_max_size : Int32? = nil
      emissive_max_size : Int32? = nil
      tangents = false
      quantize = false
      compress = false
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet lod <input...> [options]"
        opts.on("-o DIR", "--output-dir=DIR", "Output directory for _lodN files (default: same directory as input)") { |v| output_dir = v }
        opts.on("--config PATH", "JSON pipeline manifest with per-glob rules (files without lod_tiers are skipped)") { |v| config_path = v }
        opts.on("--tiers SPEC", "Comma-separated RATIO or RATIO@MAX_TEX tiers (default: 0.5,0.25)") { |v| tiers_spec = v; cli_set << "tiers" }
        opts.on("--error E", "Max relative simplification error (default: 0.01)") do |v|
          val = v.to_f64?
          if val && val >= 0.0
            error = val
            cli_set << "error"
          else
            parse_err ||= "Invalid --error value: #{v}"
          end
        end
        opts.on("--lock-border", "Lock topological mesh borders during simplification") { lock_border = true; cli_set << "lock_border" }
        opts.on("--no-weld", "Do not weld positions before simplifying") { weld = false; cli_set << "weld" }
        opts.on("--join", "Merge static meshes sharing materials per tier") { join = true; cli_set << "join" }
        opts.on("--preserve-prefix PREFIX", "Protect node subtrees matching PREFIX during --join (repeatable)") { |v| preserve_prefixes << v; cli_set << "preserve_prefixes" }
        opts.on("--preserve-node NAME", "Protect named node subtree during --join (repeatable)") { |v| preserve_nodes << v; cli_set << "preserve_nodes" }
        opts.on("--preserve-markers LIST", "Comma-separated/repeatable node prefixes kept intact as empties while static children merge") do |v|
          v.split(',').each { |item| s = item.strip; preserve_markers << s unless s.empty? }
          cli_set << "preserve_markers"
        end
        opts.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from join") do |v|
          v.split(',').each { |item| s = item.strip; preserve_materials << s unless s.empty? }
          cli_set << "preserve_materials"
        end
        opts.on("--merge-identical-anims", "Also merge animated leaf meshes with identical animation tracks during --join") do
          merge_identical_anims = true
          cli_set << "merge_identical_anims"
        end
        opts.on("--format FMT", "Convert raster textures (png, jpeg, webp, ktx2)") { |v| format = v; cli_set << "format" }
        opts.on("--quality Q", "JPEG quality 1..100 (default: 85)") do |v|
          val = v.to_i32?
          if val && val >= 1 && val <= 100
            quality = val
            cli_set << "quality"
          else
            parse_err ||= "Invalid --quality value: #{v}"
          end
        end
        opts.on("--filter NAME", "Texture resize filter: bilinear, lanczos, bicubic, nearest (default: bilinear)") { |v| filter = v; cli_set << "filter" }
        opts.on("--pow2", "Floor texture dimensions to power-of-two") { pow2 = true; cli_set << "pow2" }
        opts.on("--lossless", "Encode WebP textures losslessly") { lossless = true; cli_set << "lossless" }
        opts.on("--lossless-data", "Encode normal/ORM textures losslessly in WebP while using --quality for color") { lossless_data = true; cli_set << "lossless_data" }
        opts.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s (default: auto)") { |v| ktx2_mode = v; cli_set << "ktx2_mode" }
        opts.on("--color-max-size PX", "Cap baseColorTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            color_max_size = val
            cli_set << "color_max_size"
          else
            parse_err ||= "Invalid --color-max-size value: #{v}"
          end
        end
        opts.on("--normal-max-size PX", "Cap normalTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            normal_max_size = val
            cli_set << "normal_max_size"
          else
            parse_err ||= "Invalid --normal-max-size value: #{v}"
          end
        end
        opts.on("--orm-max-size PX", "Cap occlusion/metallicRoughness texture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            orm_max_size = val
            cli_set << "orm_max_size"
          else
            parse_err ||= "Invalid --orm-max-size value: #{v}"
          end
        end
        opts.on("--emissive-max-size PX", "Cap emissiveTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            emissive_max_size = val
            cli_set << "emissive_max_size"
          else
            parse_err ||= "Invalid --emissive-max-size value: #{v}"
          end
        end
        opts.on("--tangents", "Regenerate VEC4 TANGENT attributes after simplification") { tangents = true; cli_set << "tangents" }
        opts.on("--quantize", "Apply KHR_mesh_quantization to each generated LOD") { quantize = true; cli_set << "quantize" }
        opts.on("--compress", "Apply EXT_meshopt_compression to each generated LOD") { compress = true; cli_set << "compress" }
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
        opts.invalid_option { |flag| parse_err ||= "Unknown option for lod: #{flag}" }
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
        stderr.puts "Usage: facet lod <input...> [-o DIR] [--tiers 0.5,0.25] [--config PATH] [--json]"
        return 2
      end

      parsed_tiers = Transforms::Lod.parse_tiers(tiers_spec)
      opts = Transforms::LodOptions.new(
        tiers: parsed_tiers,
        error: error,
        lock_border: lock_border,
        weld: weld,
        join: join,
        preserve_prefixes: preserve_prefixes,
        preserve_nodes: preserve_nodes,
        preserve_markers: preserve_markers,
        preserve_materials: preserve_materials,
        merge_identical_anims: merge_identical_anims,
        texture_format: format,
        texture_quality: quality,
        texture_filter: filter,
        pow2: pow2,
        lossless: lossless,
        lossless_data: lossless_data,
        ktx2_mode: ktx2_mode,
        color_max_size: color_max_size,
        normal_max_size: normal_max_size,
        orm_max_size: orm_max_size,
        emissive_max_size: emissive_max_size,
        tangents: tangents,
        quantize: quantize,
        compress: compress,
        output_dir: output_dir
      )
      pipe_cfg = config_path.try { |path| PipelineConfig.load(path) }

      if positional.size == 1 && !File.directory?(positional[0])
        resolved = pipe_cfg ? PipelineConfig.resolve_lod(positional[0], pipe_cfg, opts, cli_set) : opts
        if resolved.nil?
          if json_mode
            stdout.puts Transforms::BatchLodReport.new(0, 1, 0, 0.0, [] of Transforms::LodReport).to_json
          else
            stdout.puts "Skipped #{positional[0]} (no lod_tiers rule matched in config)"
          end
          return 0
        end
        report = Facet.lod(positional[0], resolved)

        if json_mode
          stdout.puts report.to_json
        else
          stdout.puts "Generated #{report.tiers.size} LOD tier(s) for #{report.input} (tris=#{report.input_triangles}, #{format_bytes(report.input_bytes)})"
          report.tiers.each do |t|
            tex_note = t.max_texture_size ? " tex<=#{t.max_texture_size}" : ""
            stdout.puts "  LOD#{t.tier} (ratio=#{t.ratio}#{tex_note}): #{t.output}"
            stdout.puts "    tris #{t.triangles_before} -> #{t.triangles_after} | draw_calls #{t.draw_calls_before} -> #{t.draw_calls_after} | size #{format_bytes(t.bytes_before)} -> #{format_bytes(t.bytes_after)}"
          end
        end
      else
        resolver : Proc(String, Transforms::LodOptions?)? = nil
        ex_filter : Proc(String, Bool)? = nil
        if pc = pipe_cfg
          resolver = ->(path : String) { PipelineConfig.resolve_lod(path, pc, opts, cli_set) }
          ex_filter = ->(path : String) { PipelineConfig.excluded?(path, pc) }
        end
        batch = Transforms::Lod.generate_batch(
          positional,
          options: opts,
          config_resolver: resolver,
          exclude_filter: ex_filter,
          jobs: jobs
        )
        if json_mode
          stdout.puts batch.to_json
        else
          stdout.puts "Generated #{batch.outputs_generated} LOD file(s) across #{batch.total_files} asset(s) (skipped #{batch.skipped_files}) in #{batch.duration_ms} ms"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "LOD generation failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_quantize(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      position_bits = 14
      quantize_positions = true
      quantize_normals = true
      quantize_tangents = true
      quantize_uvs = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet quantize <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--bits N", "Position quantization bits in 10..16 (default: 14)") do |v|
          val = v.to_i32?
          if val && val >= 10 && val <= 16
            position_bits = val
          else
            parse_err ||= "Invalid --bits value: #{v} (expected 10..16)"
          end
        end
        opts.on("--no-positions", "Do not quantize POSITION attributes (leaves node transforms untouched)") { quantize_positions = false }
        opts.on("--no-normals", "Do not quantize NORMAL attributes") { quantize_normals = false }
        opts.on("--no-tangents", "Do not quantize TANGENT attributes") { quantize_tangents = false }
        opts.on("--no-uvs", "Do not quantize TEXCOORD attributes") { quantize_uvs = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for quantize: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet quantize <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::QuantizeOptions.new(
        position_bits: position_bits,
        quantize_positions: quantize_positions,
        quantize_normals: quantize_normals,
        quantize_tangents: quantize_tangents,
        quantize_uvs: quantize_uvs
      )
      report = Facet.quantize(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Quantized #{positional[0]} -> #{dest}"
        stdout.puts "  Attributes quantized: pos=#{report.positions_quantized}, norm=#{report.normals_quantized}, tan=#{report.tangents_quantized}, uv=#{report.uvs_quantized}"
        stdout.puts "  Payload:              #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Quantize failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_compress(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      quantize = true
      position_bits = 14
      quantize_positions = true
      level = 2
      filter_oct = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet compress <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--no-quantize", "Compress existing attributes without applying KHR_mesh_quantization first") { quantize = false }
        opts.on("--no-positions", "Do not quantize POSITION attributes (leaves node transforms untouched)") { quantize_positions = false }
        opts.on("--bits N", "Position quantization bits in 10..16 (default: 14)") do |v|
          val = v.to_i32?
          if val && val >= 10 && val <= 16
            position_bits = val
          else
            parse_err ||= "Invalid --bits value: #{v} (expected 10..16)"
          end
        end
        opts.on("--level L", "Meshopt vertex compression level 0..3 (default: 2)") do |v|
          val = v.to_i32?
          if val && val >= 0 && val <= 3
            level = val
          else
            parse_err ||= "Invalid --level value: #{v} (expected 0..3)"
          end
        end
        opts.on("--no-oct-filter", "Disable OCTAHEDRAL filter encoding for quantized normals/tangents") { filter_oct = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for compress: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet compress <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::CompressOptions.new(
        quantize: quantize,
        position_bits: position_bits,
        quantize_positions: quantize_positions,
        level: level,
        filter_oct: filter_oct
      )
      report = Facet.compress(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Compressed #{positional[0]} -> #{dest}"
        stdout.puts "  BufferViews compressed: #{report.views_compressed}"
        stdout.puts "  Geometry:               #{format_bytes(report.geometry_bytes_before)} -> #{format_bytes(report.geometry_bytes_after)}"
        stdout.puts "  Payload:                #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Compress failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_audit_dups(args : Array(String), stdout : IO, stderr : IO) : Int32
      min_bytes = 1024_i64
      top_n = 15
      images_only = false
      external_dirs = [] of String
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet audit-dups <path...> [options]"
        opts.on("--min-bytes SIZE", "Minimum blob size to consider (e.g. 1KB, 16KB; default: 1KB)") do |v|
          min_bytes = Checker.parse_bytes(v)
        rescue ex : ArgumentError
          parse_err ||= ex.message
        end
        opts.on("--top N", "Show top N duplicate groups in text summary (default: 15)") do |v|
          val = v.to_i32?
          if val && val >= 0
            top_n = val
          else
            parse_err ||= "Invalid --top value: #{v}"
          end
        end
        opts.on("--images-only", "Only audit embedded/referenced images (skip mesh geometry hashing)") { images_only = true }
        opts.on("--external-dir DIR", "Include standalone image files in DIR when hashing images (repeatable)") { |v| external_dirs << v }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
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
        opts.invalid_option { |flag| parse_err ||= "Unknown option for audit-dups: #{flag}" }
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
      if positional.empty? && external_dirs.empty?
        stderr.puts "Usage: facet audit-dups <path...> [--external-dir DIR] [--min-bytes 1KB] [--top 15] [--images-only] [--jobs N] [--json]"
        return 2
      end

      report = Facet.audit_dups(positional, min_bytes: min_bytes, images_only: images_only, external_dirs: external_dirs, jobs: jobs)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Audited #{report.total_files} file(s) in #{report.duration_ms} ms"
        stdout.puts "  Images scanned:     #{report.total_images} (#{report.duplicate_image_groups} duplicate group(s), wasted #{format_bytes(report.duplicate_image_wasted_bytes)}, cross-file #{format_bytes(report.cross_file_image_wasted_bytes)})"
        unless images_only
          stdout.puts "  Primitives scanned: #{report.total_primitives} (#{report.duplicate_mesh_groups} duplicate group(s), wasted #{format_bytes(report.duplicate_mesh_wasted_bytes)}, cross-file #{format_bytes(report.cross_file_mesh_wasted_bytes)})"
        end

        if top_n > 0 && !report.image_groups.empty?
          stdout.puts ""
          stdout.puts "Top Duplicate Images:"
          report.image_groups.first(top_n).each_with_index do |grp, idx|
            first = grp.occurrences[0]
            dims = (first.width && first.height) ? "#{first.width}x#{first.height}" : "?x?"
            scope = grp.cross_file? ? "cross-file" : "same-file"
            stdout.puts "  #{idx + 1}. #{first.name || "(unnamed)"} (#{dims} #{first.mime_type}, #{format_bytes(grp.byte_size)} x#{grp.occurrences.size}, wasted #{format_bytes(grp.wasted_bytes)}, #{scope})"
            grp.occurrences.first(4).each do |occ|
              stdout.puts "     - #{occ.file} [img #{occ.image_index}]"
            end
            if grp.occurrences.size > 4
              stdout.puts "     - ... (+#{grp.occurrences.size - 4} more)"
            end
          end
        end

        if top_n > 0 && !images_only && !report.mesh_groups.empty?
          stdout.puts ""
          stdout.puts "Top Duplicate Meshes:"
          report.mesh_groups.first(top_n).each_with_index do |grp, idx|
            first = grp.occurrences[0]
            scope = grp.cross_file? ? "cross-file" : "same-file"
            stdout.puts "  #{idx + 1}. #{first.name || "(unnamed)"} (#{first.triangles} tris, #{format_bytes(grp.byte_size)} x#{grp.occurrences.size}, wasted #{format_bytes(grp.wasted_bytes)}, #{scope})"
            grp.occurrences.first(4).each do |occ|
              stdout.puts "     - #{occ.file} [mesh #{occ.mesh_index}.#{occ.primitive_index}]"
            end
            if grp.occurrences.size > 4
              stdout.puts "     - ... (+#{grp.occurrences.size - 4} more)"
            end
          end
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "audit-dups failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_godot_imports(args : Array(String), stdout : IO, stderr : IO) : Int32
      config_path : String? = nil
      dry_run = false
      check = false
      fail_unknown = false
      prune_orphans = false
      project_root : String? = nil
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet godot-imports <path...> --config <rules.json> [options]"
        opts.on("--config PATH", "JSON rules manifest for Godot .import normalization") { |v| config_path = v }
        opts.on("--project-root PATH", "Godot project root (default: auto-detect project.godot or cwd)") { |v| project_root = v }
        opts.on("--dry-run", "Report changes without modifying files") { dry_run = true }
        opts.on("--check", "Exit non-zero if any .import file (or orphan .ctex) needs changes") { check = true }
        opts.on("--fail-unknown", "Exit with code 2 if any .import file matches no rule kind") { fail_unknown = true }
        opts.on("--prune-orphans", "Detect/delete orphaned files in .godot/imported/ not referenced by any .import") { prune_orphans = true }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (jobs = val) : (parse_err ||= "Invalid --jobs value: #{v}")
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for godot-imports: #{flag}" }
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
        stderr.puts "Usage: facet godot-imports <path...> --config <rules.json> [options]"
        return 2
      end

      opts = GodotImports::GodotImportOptions.new(
        config_path: config_path,
        dry_run: dry_run,
        check: check,
        fail_unknown: fail_unknown,
        prune_orphans: prune_orphans,
        project_root: project_root,
        jobs: jobs
      )
      rep = Facet.godot_imports(positional, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        mode_tag = dry_run ? " (dry-run)" : (check ? " (check)" : "")
        stdout.puts "Godot import normalization summary#{mode_tag} (#{rep.duration_ms} ms):"
        stdout.puts "  Total .import files: #{rep.total_files}"
        stdout.puts "  3D color/ORM: #{rep.by_kind["3d_color_changed"]? || 0} modified, #{rep.by_kind["3d_color_ok"]? || 0} already compliant"
        stdout.puts "  3D normal:    #{rep.by_kind["3d_normal_changed"]? || 0} modified, #{rep.by_kind["3d_normal_ok"]? || 0} already compliant"
        stdout.puts "  2D UI:        #{rep.by_kind["2d_ui_changed"]? || 0} modified, #{rep.by_kind["2d_ui_ok"]? || 0} already compliant"
        stdout.puts "  Size limits:  #{rep.size_limits}"
        stdout.puts "  Changed caps: #{rep.changed_caps}"
        if prune_orphans
          stdout.puts "  Orphans:      found=#{rep.orphans_found} removed=#{rep.orphans_removed} freed=#{format_bytes(rep.orphan_bytes_freed)}"
        end
        if rep.unknown_files > 0
          stdout.puts "  Unknown:      #{rep.unknown_files} -> #{rep.unknown_paths.first(10)}"
        end
      end

      if fail_unknown && rep.unknown_files > 0
        return 2
      end
      if check && (rep.modified_files > 0 || (prune_orphans && rep.orphans_found > 0))
        return 1
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "godot-imports failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_collider(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      mode = "convex"
      ratio = 0.15
      error = 0.05
      embed = false
      name : String? = nil
      max_verts = 64
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet collider <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--mode MODE", "Collider mode: convex, trimesh, or box (default: convex)") { |v| mode = v }
        opts.on("--ratio R", "Target triangle ratio for --mode trimesh (default: 0.15)") do |v|
          val = v.to_f64?
          (val && val > 0.0 && val <= 1.0 && val.finite?) ? (ratio = val) : (parse_err ||= "Invalid --ratio value: #{v}")
        end
        opts.on("--error E", "Max error threshold for --mode trimesh (default: 0.05)") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val.finite?) ? (error = val) : (parse_err ||= "Invalid --error value: #{v}")
        end
        opts.on("--embed", "Embed collider node into input scene (default: standalone)") { embed = true }
        opts.on("--name NAME", "Collider node name (default: Collider-convcolonly / Collider-colonly)") { |v| name = v }
        opts.on("--max-verts N", "Max hull vertices for --mode convex (default: 64)") do |v|
          val = v.to_i32?
          (val && val >= 4) ? (max_verts = val) : (parse_err ||= "Invalid --max-verts value: #{v}")
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for collider: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet collider <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::ColliderOptions.new(mode: mode, ratio: ratio, error: error, embed: embed, name: name, max_verts: max_verts)
      rep = Facet.collider(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Collider (#{rep.mode}, #{rep.embedded? ? "embedded" : "standalone"} '#{rep.node_name}'): #{rep.source_triangles} -> #{rep.collider_triangles} tris (#{rep.collider_vertices} verts)"
        stdout.puts "  Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "collider failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_instance(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      min_instances = 3
      preserve_prefixes = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet instance <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--min-instances N", "Minimum identical nodes required to emit EXT_mesh_gpu_instancing (default: 3)") do |v|
          val = v.to_i32?
          (val && val >= 2) ? (min_instances = val) : (parse_err ||= "Invalid --min-instances value: #{v}")
        end
        opts.on("--preserve-prefix PREFIX", "Keep matching nodes non-instanced (repeatable)") { |v| preserve_prefixes << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for instance: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet instance <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::InstanceOptions.new(min_instances: min_instances, preserve_prefixes: preserve_prefixes)
      rep = Facet.instance(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "GPU Instancing: #{rep.groups_created} group(s), #{rep.nodes_instanced} node(s) instanced"
        stdout.puts "  Draw calls: #{rep.draw_calls_before} -> #{rep.draw_calls_after} | Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "instance failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_scene(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      bake_negative_scale = false
      flatten_empty = false
      scale_factor : Float64? = nil
      z_up_to_y_up = false
      pivot : String? = nil
      rename_pattern : String? = nil
      rename_replace : String? = nil
      preserve_prefixes = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet scene <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--bake-negative-scale", "Bake negative scales into geometry/normals and flip winding") { bake_negative_scale = true }
        opts.on("--flatten-empty", "Remove empty wrapper nodes and fold transforms into children") { flatten_empty = true }
        opts.on("--cm-to-m", "Scale scene by 0.01 (centimeters to meters)") { scale_factor = 0.01 }
        opts.on("--scale F", "Uniformly scale scene by factor F") do |v|
          val = v.to_f64?
          (val && val > 0.0 && val.finite?) ? (scale_factor = val) : (parse_err ||= "Invalid --scale value: #{v}")
        end
        opts.on("--z-up-to-y-up", "Rotate scene -90 deg around X to convert Z-up to glTF Y-up") { z_up_to_y_up = true }
        opts.on("--pivot MODE", "Snap world bounds pivot: center, bottom-center, or origin") { |v| pivot = v }
        opts.on("--rename REGEX", "Regex pattern to replace across node names") { |v| rename_pattern = v }
        opts.on("--replace TEXT", "Replacement string for --rename (default: empty)") { |v| rename_replace = v }
        opts.on("--preserve-prefix PREFIX", "Keep matching nodes untouched during --flatten-empty (repeatable)") { |v| preserve_prefixes << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for scene: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet scene <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::SceneOptions.new(
        bake_negative_scale: bake_negative_scale,
        flatten_empty: flatten_empty,
        scale_factor: scale_factor,
        z_up_to_y_up: z_up_to_y_up,
        pivot: pivot,
        rename_pattern: rename_pattern,
        rename_replace: rename_replace,
        preserve_prefixes: preserve_prefixes
      )
      rep = Facet.scene(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Scene Sanitized: neg_baked=#{rep.negative_scales_baked}, flattened=#{rep.empty_nodes_flattened}, renamed=#{rep.nodes_renamed}, nodes #{rep.nodes_before} -> #{rep.nodes_after}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "scene failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_skin(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      max_influences = 4
      weight_threshold = 1e-4
      prune_unused = true
      validate_ibm = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet skin <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--max-influences N", "Clamp vertex bone influences to N in 1..4 and renormalize (default: 4)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 4) ? (max_influences = val) : (parse_err ||= "Invalid --max-influences value: #{v}")
        end
        opts.on("--weight-threshold F", "Drop bone weights below F before renormalizing (default: 1e-4)") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val.finite?) ? (weight_threshold = val) : (parse_err ||= "Invalid --weight-threshold value: #{v}")
        end
        opts.on("--no-prune-joints", "Do not prune unused joints from skins") { prune_unused = false }
        opts.on("--no-validate-ibm", "Skip inverseBindMatrices validation/repair") { validate_ibm = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for skin: #{flag}" }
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

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet skin <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::SkinOptions.new(
        max_influences: max_influences,
        weight_threshold: weight_threshold,
        prune_unused_joints: prune_unused,
        validate_ibm: validate_ibm
      )
      rep = Facet.skin(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Skin Hygiene: #{rep.skins_processed} skin(s), joints #{rep.joints_before} -> #{rep.joints_after} (-#{rep.joints_pruned}), clamped=#{rep.weights_clamped}, renorm=#{rep.vertices_renormalized}, ibm_repaired=#{rep.ibms_repaired}"
        stdout.puts "  Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "skin failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_report(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      format = "md"
      config_path : String? = nil
      deep = false
      check_textures = false
      include_dups = true
      top_n = 15
      title = "Facet Asset Report"
      cache_dir : String? = nil
      fail_on_error = false
      jobs = Parallel.default_jobs
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet report <path...> [options]"
        opts.on("-o PATH", "--output=PATH", "Write formatted report to PATH instead of stdout") { |v| output_path = v }
        opts.on("--format FMT", "Output format: md, html, sarif, json (default: md)") { |v| format = v }
        opts.on("--config PATH", "JSON budget manifest with per-glob rules") { |v| config_path = v }
        opts.on("--deep", "Enable deep validation checks") { deep = true }
        opts.on("--check-textures", "Check embedded/external raster textures") { check_textures = true }
        opts.on("--no-dups", "Skip duplicate image/mesh hashing") { include_dups = false }
        opts.on("--top N", "Max rows in Markdown heaviest-assets table (default: 15)") do |v|
          val = v.to_i32?
          (val && val >= 0) ? (top_n = val) : (parse_err ||= "Invalid --top value: #{v}")
        end
        opts.on("--title TEXT", "Report title") { |v| title = v }
        opts.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
        opts.on("--fail-on-error", "Exit with code 1 if any checked asset fails validation") { fail_on_error = true }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (jobs = val) : (parse_err ||= "Invalid --jobs value: #{v}")
        end
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for report: #{flag}" }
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
        stderr.puts "Usage: facet report <path...> [--format md|html|sarif|json] [-o <output>]"
        return 2
      end

      fmt_str = format ? format.not_nil! : "md"
      title_str = title ? title.not_nil! : "Facet Asset Report"
      opts = Report::ReportOptions.new(
        format: fmt_str,
        config_path: config_path,
        deep: deep,
        check_textures: check_textures,
        include_dups: include_dups,
        top_n: top_n,
        title: title_str,
        jobs: jobs,
        cache_dir: cache_dir
      )
      rep = Facet.report(positional, opts)
      rendered = Report.format(rep, fmt_str, top_n: top_n)
      if dest = output_path
        dir = File.dirname(dest)
        FileUtils.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
        File.write(dest, rendered)
        stdout.puts "Wrote #{fmt_str.upcase} report (#{rep.passed_files}/#{rep.total_files} passed, #{format_bytes(rendered.bytesize.to_i64)}) -> #{dest}"
      else
        stdout.puts rendered
      end
      (fail_on_error && !rep.passed?) ? 1 : 0
    rescue ex : Facet::Error
      emit_error(ex.message || "report failed", format == "json", stdout, stderr)
      1
    end

    private def self.run_watch(args : Array(String), stdout : IO, stderr : IO) : Int32
      action = "check"
      interval_ms = 500
      max_cycles : Int32? = nil
      output_dir : String? = nil
      config_path : String? = nil
      cache_dir : String? = nil
      deep = false
      check_textures = false
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet watch <path...> [options]"
        opts.on("--action ACT", "Action on change: check, optimize, tex (default: check)") { |v| action = v }
        opts.on("--interval MS", "Polling interval in milliseconds (default: 500)") do |v|
          val = v.to_i32?
          (val && val >= 10) ? (interval_ms = val) : (parse_err ||= "Invalid --interval value: #{v}")
        end
        opts.on("--max-cycles N", "Stop automatically after N polling cycles") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (max_cycles = val) : (parse_err ||= "Invalid --max-cycles value: #{v}")
        end
        opts.on("-o DIR", "--output=DIR", "Output directory for optimize/tex watch mode") { |v| output_dir = v }
        opts.on("--config PATH", "Budget or pipeline config JSON") { |v| config_path = v }
        opts.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
        opts.on("--deep", "Enable deep validation checks (for --action check)") { deep = true }
        opts.on("--check-textures", "Check texture content (for --action check)") { check_textures = true }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (jobs = val) : (parse_err ||= "Invalid --jobs value: #{v}")
        end
        opts.on("--json", "Output summary JSON on exit") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for watch: #{flag}" }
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
        stderr.puts "Usage: facet watch <path...> [--action check|optimize|tex] [--interval MS]"
        return 2
      end

      act_str = action ? action.not_nil! : "check"
      opts = Watch::WatchOptions.new(
        action: act_str,
        interval_ms: interval_ms,
        max_cycles: max_cycles,
        output_dir: output_dir,
        config_path: config_path,
        cache_dir: cache_dir,
        deep: deep,
        check_textures: check_textures,
        jobs: jobs
      )
      rep = Facet.watch(positional, opts, json_mode ? IO::Memory.new : stdout, stderr)
      stdout.puts rep.to_json if json_mode
      rep.failures > 0 ? 1 : 0
    rescue ex : Facet::Error
      emit_error(ex.message || "watch failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.print_main_help(io : IO) : Nil
      io.puts <<-HELP
        facet #{Facet::VERSION} — Fast glTF 2.0 / GLB asset toolkit

        Usage:
          facet <command> [options]

        Commands:
          inspect <path...>            Inspect glTF/GLB file(s) or directory (geometry, textures, anims, VRAM)
          pack <input> -o <out.glb>    Pack .gltf and external resources into a self-contained .glb
          unpack <input> -o <out.gltf> Unpack .glb into .gltf, .bin, and external image files
          extract <file> -o <dir>      Extract embedded/data-URI images to a directory
          check <path...> [options]    Validate file(s) or directory (--deep, budgets, pipeline assertions)
          prune <input> -o <output>    Remove unreferenced nodes, meshes, materials, and buffer gaps
          dedup <input> -o <output>    Deduplicate identical images, samplers, textures, materials, accessors
          normalize <input> -o <out>   Center, ground (--ground), and scale scene bounds
          resize <input> -o <output>   Resize and/or convert embedded/external raster textures
          tex <input...> [options]     Resize, renormalize normals, or convert standalone image files
          replace-image <in> -o <out>  Swap embedded image(s) in place without unpacking
          orm-pack -o <output>         Pack AO/Roughness/Metallic maps into an ORM texture
          weld <input> -o <output>     Merge duplicate vertices and rebuild indexed meshes
          join <input> -o <output>     Merge static meshes sharing materials into fewer draw calls
          atlas <input> -o <output>    Bin-pack opaque materials into texture atlases and remap UVs
          reorder <input> -o <output>  Optimize vertex cache, overdraw, and vertex fetch (meshopt)
          simplify <input> -o <output> Simplify mesh triangles & optimize vertex cache (meshoptimizer)
          quantize <input> -o <output> Quantize positions/normals/tangents/UVs (KHR_mesh_quantization)
          compress <input> -o <output> Quantize + compress geometry streams (EXT_meshopt_compression)
          lod <input> [-o <dir>]       Generate _lod1/_lod2 GLBs from ratio[@max_tex] tiers
          collider <in> -o <out>       Generate convex hull, simplified trimesh, or AABB collider
          instance <in> -o <out>       Collapse identical static meshes into EXT_mesh_gpu_instancing
          scene <in> -o <out>          Bake negative scales, flatten wrappers, scale, pivot, rename nodes
          skin <in> -o <out>           Clamp/renormalize bone weights, prune unused joints, repair IBMs
          report <path...> [options]   Generate CI/CD asset reports (--format md|html|sarif|json)
          watch <path...> [options]    Poll paths and auto-run check/optimize/tex on modified assets
          tangents <input> -o <output> Generate VEC4 TANGENT attributes for normal-mapped primitives
          anim <input> -o <output>     Drop/rename clips, strip channels, resample keyframes
          diff <before> <after>        Compare geometry, draw calls, bounds, VRAM, and names
          audit-dups <path...>         Find duplicate embedded images & meshes across files
          mat <input> [options]        List or batch-patch GLB material factors & extensions
          montage <img...> -o <out>    Stitch raster images into a labeled grid montage (--diff supported)
          img-diff <before> <after>    Compare renders (SSIM, FG-SSIM, PSNR, changed %, thermal heatmap)
          uv-plot <input> -o <out>     Render TEXCOORD_0 wireframe/overlap PNG and UV/texel-density metrics
          godot-imports <path...>      Normalize Godot .import texture params and prune orphan .ctex
          optimize <input> -o <output> Run preset (dedup -> join -> weld -> simplify -> resize -> prune)

        Global Options:
          -v, --version                Print version
          -h, --help                   Show this help message
        HELP
    end

    private def self.print_inspect_report(r : Inspector::Report, io : IO) : Nil
      io.puts "File:         #{r.file || "<memory>"} (#{r.format.upcase}, #{format_bytes(r.file_size)})"
      io.puts "glTF Version: #{r.gltf_version}"
      io.puts "Generator:    #{r.generator}" if r.generator
      io.puts "Copyright:    #{r.copyright}" if r.copyright

      unless r.extensions_used.empty?
        io.puts "Extensions:   #{r.extensions_used.join(", ")}"
      end
      unless r.extensions_required.empty?
        io.puts "Required Ext: #{r.extensions_required.join(", ")}"
      end

      io.puts ""
      io.puts "Scene Summary"
      io.puts "  Scenes: #{r.scenes}  Nodes: #{r.nodes}  Meshes: #{r.meshes}  Primitives: #{r.primitives}  Draw calls: #{r.draw_calls}"
      io.puts "  Triangles: #{r.triangles}  Vertices: #{r.vertices}"
      io.puts "  Materials: #{r.materials}  Textures: #{r.textures}  Images: #{r.images}  Animations: #{r.animations}  Skins: #{r.skins}  Cameras: #{r.cameras}"

      if (bmin = r.bounds_min) && (bmax = r.bounds_max) && (dims = r.dimensions)
        io.puts ""
        io.puts "Bounds (world)"
        io.puts "  Min:  [#{format_vec(bmin)}]"
        io.puts "  Max:  [#{format_vec(bmax)}]"
        io.puts "  Size: [#{format_vec(dims)}]"
      end

      unless r.mesh_summaries.empty?
        io.puts ""
        io.puts "Meshes"
        r.mesh_summaries.each do |mesh|
          label = mesh.name || "mesh_#{mesh.index}"
          io.puts "  [#{mesh.index}] #{label.ljust(24)} prims=#{mesh.primitives}  tris=#{mesh.triangles}  verts=#{mesh.vertices}"
        end
      end

      unless r.image_summaries.empty?
        io.puts ""
        io.puts "Images"
        r.image_summaries.each do |img|
          label = img.name || "image_#{img.index}"
          dims = (img.width && img.height) ? "#{img.width}x#{img.height}" : "?x?"
          pot = img.power_of_two.nil? ? "" : (img.power_of_two ? " POT" : " non-POT")
          vram = img.estimated_vram_bytes.try { |bytes| " vram=#{format_bytes(bytes)}" } || ""
          io.puts "  [#{img.index}] #{label.ljust(20)} #{img.mime_type.ljust(12)} #{dims.ljust(11)} #{format_bytes(img.byte_size).ljust(9)} #{img.storage}#{pot}#{vram}"
        end
      end

      unless r.animation_summaries.empty?
        io.puts ""
        io.puts "Animations"
        r.animation_summaries.each do |anim|
          label = anim.name || "anim_#{anim.index}"
          cyclic_str = anim.cyclic? ? "cyclic" : "non-cyclic"
          targets = anim.target_nodes.empty? ? "" : "  targets=[#{anim.target_nodes.join(", ")}]"
          io.puts "  [#{anim.index}] #{label.ljust(22)} #{anim.duration_s}s  ch=#{anim.channels}  #{cyclic_str}#{targets}"
        end
      end

      unless r.animation_overlaps.empty?
        io.puts ""
        io.puts "Animation Overlaps"
        r.animation_overlaps.each do |overlap|
          io.puts "  #{overlap.clips.join(" <-> ")}: #{overlap.channel_count} channel(s) on [#{overlap.nodes.join(", ")}]"
        end
      end

      b = r.byte_breakdown
      io.puts ""
      io.puts "Byte Breakdown"
      io.puts "  JSON:       #{format_bytes(b.json_bytes)} (#{b.json_bytes} B)"
      io.puts "  Buffers:    #{format_bytes(b.buffer_bytes)} (#{b.buffer_bytes} B)"
      io.puts "  Geometry:   #{format_bytes(b.geometry_bytes)} (#{b.geometry_bytes} B)"
      io.puts "  Images:     #{format_bytes(b.image_bytes)} (#{b.image_bytes} B)"
      io.puts "  Est. VRAM:  #{format_bytes(b.total_estimated_vram_bytes)} (#{b.total_estimated_vram_bytes} B)"

      if mm = r.mesh_metrics
        io.puts ""
        io.puts "Mesh Quality"
        io.puts "  UV Coverage:    #{(mm.uv_coverage_fraction * 100.0).round(2)}%"
        io.puts "  UV Overlap Max: #{(mm.max_uv_overlap_fraction * 100.0).round(2)}%"
        io.puts "  Max Tri UV:     #{mm.max_tri_uv_area}"
        io.puts "  Texel Density:  min=#{mm.texel_density_min} / med=#{mm.texel_density_median} / max=#{mm.texel_density_max} px/m"
        io.puts "  Topology:       #{mm.non_manifold_edges} non-manifold, #{mm.boundary_edges} boundary edge(s) | ACMR-16: #{mm.acmr_16}"
      end
    end

    private def self.print_check_result(r : Checker::CheckResult, io : IO) : Nil
      status = r.passed? ? "PASS" : "FAIL"
      io.puts "[#{status}] #{r.file} (#{r.error_count} error(s), #{r.warning_count} warning(s))"
      r.issues.each do |issue|
        io.puts "  #{issue.severity.upcase.ljust(7)} [#{issue.code}] #{issue.path}: #{issue.message}"
      end
    end

    private def self.print_batch_check(b : Batch::BatchCheckResult, io : IO, quiet : Bool) : Nil
      b.results.each do |res|
        next if quiet && res.passed? && res.warning_count == 0
        print_check_result(res, io)
      end
      status = b.passed? ? "PASS" : "FAIL"
      io.puts "[#{status}] #{b.passed_files}/#{b.total_files} file(s) passed (#{b.total_errors} error(s), #{b.total_warnings} warning(s)) in #{b.duration_ms} ms"
    end

    private def self.print_batch_inspect(b : Batch::BatchInspectResult, io : IO) : Nil
      io.puts "Inspected #{b.total_files} file(s) in #{b.duration_ms} ms"
      io.puts ""
      b.reports.each do |report|
        name = report.file || "<memory>"
        vram = format_bytes(report.byte_breakdown.total_estimated_vram_bytes)
        io.puts "  #{name.ljust(48)} tris=#{report.triangles.to_s.rjust(7)}  dc=#{report.draw_calls.to_s.rjust(3)}  imgs=#{report.images.to_s.rjust(2)}  anims=#{report.animations.to_s.rjust(2)}  vram=#{vram.rjust(9)}  size=#{format_bytes(report.file_size)}"
      end
    end

    private def self.print_diff_report(r : Diff::DiffReport, io : IO) : Nil
      io.puts "Diff: #{r.before_file || "<before>"} -> #{r.after_file || "<after>"}"
      io.puts ""
      print_delta_line(io, "File size", r.file_size, bytes: true)
      print_delta_line(io, "Est. VRAM", r.estimated_vram_bytes, bytes: true)
      print_delta_line(io, "Triangles", r.triangles)
      print_delta_line(io, "Vertices", r.vertices)
      print_delta_line(io, "Draw calls", r.draw_calls)
      print_delta_line(io, "Meshes", r.meshes)
      print_delta_line(io, "Materials", r.materials)
      print_delta_line(io, "Images", r.images)
      print_delta_line(io, "Animations", r.animations)

      if (db = r.dimensions_before) && (da = r.dimensions_after)
        io.puts "  #{"Dimensions".ljust(14)} [#{format_vec(db)}] -> [#{format_vec(da)}]"
      end
      io.puts "  Nodes +: #{r.nodes_added.join(", ")}" unless r.nodes_added.empty?
      io.puts "  Nodes -: #{r.nodes_removed.join(", ")}" unless r.nodes_removed.empty?
      io.puts "  Anims +: #{r.animations_added.join(", ")}" unless r.animations_added.empty?
      io.puts "  Anims -: #{r.animations_removed.join(", ")}" unless r.animations_removed.empty?
    end

    private def self.print_delta_line(io : IO, label : String, d : Diff::MetricDelta, bytes : Bool = false) : Nil
      b_str = bytes ? format_bytes(d.before) : d.before.to_s
      a_str = bytes ? format_bytes(d.after) : d.after.to_s
      sign = d.delta > 0 ? "+" : ""
      d_str = bytes ? "#{sign}#{format_bytes(d.delta)}" : "#{sign}#{d.delta}"
      pct = d.percent ? " (#{d.delta > 0 ? "+" : ""}#{d.percent}%)" : ""
      io.puts "  #{label.ljust(14)} #{b_str.rjust(11)} -> #{a_str.ljust(11)}  #{d_str}#{pct}"
    end

    private def self.emit_error(message : String, json_mode : Bool, stdout : IO, stderr : IO) : Nil
      if json_mode
        stdout.puts({error: message}.to_json)
      else
        stderr.puts "Error: #{message}"
      end
    end

    private def self.format_vec(v : Array(Float64)) : String
      v.map(&.round(4).to_s).join(", ")
    end

    private def self.format_bytes(bytes : Int64) : String
      if bytes < 1024
        "#{bytes} B"
      elsif bytes < 1024_i64 * 1024_i64
        "#{(bytes / 1024.0).round(2)} KiB"
      elsif bytes < 1024_i64 * 1024_i64 * 1024_i64
        "#{(bytes / (1024.0 * 1024.0)).round(2)} MiB"
      else
        "#{(bytes / (1024.0 * 1024.0 * 1024.0)).round(2)} GiB"
      end
    end
  end
end
