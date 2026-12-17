module Facet
  module CLI
    private def self.run_optimize(args : Array(String), stdout : IO, stderr : IO) : Int32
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
      simplify_skip_materials = [] of String
      simplify_protect_prefixes = [] of String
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
      emit_lods = false
      lod_tiers : String? = nil
      lod_error = 0.01
      lod_lock_border = false
      lod_output_dir : String? = nil
      lod_remesh_resolution : Int32? = nil

      expanded_args = [] of String
      args.each do |arg|
        if arg.starts_with?("--emit-lods=")
          spec_val = arg[12..]
          expanded_args << "--emit-lods"
          expanded_args << "--lod-tiers" << spec_val unless spec_val.empty?
        else
          expanded_args << arg
        end
      end

      cmd = CommandParser.new("optimize", "Usage: facet optimize <input...> (-o <output> | --in-place) [options]")
      cmd.add_output("Output file or directory")
      cmd.parser.on("--in-place", "Modify input file(s) in place") { in_place = true }
      cmd.parser.on("--config PATH", "JSON pipeline manifest with per-glob rules") { |v| config_path = v }
      cmd.parser.on("--no-dedup", "Skip deduplication step") { dedup = false; cli_set << "dedup" }
      cmd.parser.on("--join", "Merge static meshes sharing materials before welding") { join = true; cli_set << "join" }
      cmd.parser.on("--join-keep-nodes", "Keep empty source mesh nodes when joining") { join_keep_nodes = true; cli_set << "join_keep_nodes" }
      cmd.parser.on("--keep-largest-name", "Name each merged node after the highest-triangle source node in its scene") { join_keep_largest_name = true; cli_set << "join_keep_largest_name" }
      cmd.parser.on("--preserve-prefix PREFIX", "Protect node subtrees matching PREFIX from join (repeatable)") { |v| join_preserve_prefixes << v; cli_set << "preserve_prefixes" }
      cmd.parser.on("--preserve-node GLOB", "Protect node subtrees matching GLOB from dedup/join/prune (repeatable)") { |v| join_preserve_nodes << v; cli_set << "preserve_nodes" }
      cmd.parser.on("--preserve-glob GLOB", "Protect node subtrees whose name matches GLOB from join (repeatable)") { |v| join_preserve_globs << v; cli_set << "preserve_globs" }
      cmd.parser.on("--preserve-markers LIST", "Comma-separated/repeatable node prefixes kept intact as empties while static children merge") do |v|
        v.split(',').each { |item| s = item.strip; join_preserve_markers << s unless s.empty? }
        cli_set << "preserve_markers"
      end
      cmd.parser.on("--preserve-material GLOB", "Protect material name or glob from dedup/join/prune (repeatable)") do |v|
        join_preserve_materials << v unless v.empty?
        cli_set << "preserve_materials"
      end
      cmd.parser.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from dedup/join/prune") do |v|
        v.split(',').each { |item| s = item.strip; join_preserve_materials << s unless s.empty? }
        cli_set << "preserve_materials"
      end
      cmd.parser.on("--merge-identical-anims", "Also merge animated leaf meshes with identical animation tracks during join") do
        join_merge_identical_anims = true
        cli_set << "merge_identical_anims"
      end
      cmd.parser.on("--no-weld", "Skip vertex welding step") { weld = false; cli_set << "weld" }
      cmd.parser.on("--simplify-ratio R", "Simplify triangle count by target ratio in (0, 1]") do |v|
        val = v.to_f64?
        if val && val > 0.0 && val <= 1.0
          simplify_ratio = val
          cli_set << "simplify_ratio"
        else
          cmd.fail("Invalid --simplify-ratio value: #{v}")
        end
      end
      cmd.parser.on("--simplify-error E", "Max relative simplification error (default: 0.01)") do |v|
        val = v.to_f64?
        if val && val >= 0.0
          simplify_error = val
          cli_set << "simplify_error"
        else
          cmd.fail("Invalid --simplify-error value: #{v}")
        end
      end
      cmd.parser.on("--lock-border", "Lock topological mesh borders during simplification") { simplify_lock_border = true; cli_set << "simplify_lock_border" }
      cmd.parser.on("--skip-materials LIST", "Comma-separated/repeatable material name globs protected from simplification") do |v|
        v.split(',').each { |item| s = item.strip; simplify_skip_materials << s unless s.empty? }
        cli_set << "skip_materials"
      end
      cmd.parser.on("--skip-material GLOB", "Material name glob protected from simplification (repeatable)") do |v|
        simplify_skip_materials << v unless v.empty?
        cli_set << "skip_materials"
      end
      cmd.parser.on("--protect-prefixes LIST", "Comma-separated/repeatable node/mesh prefixes protected from simplification") do |v|
        v.split(',').each { |item| s = item.strip; simplify_protect_prefixes << s unless s.empty? }
        cli_set << "protect_prefixes"
      end
      cmd.parser.on("--protect-prefix PREFIX", "Node/mesh prefix protected from simplification (repeatable)") do |v|
        simplify_protect_prefixes << v unless v.empty?
        cli_set << "protect_prefixes"
      end
      cmd.parser.on("--tangents", "Generate VEC4 TANGENT attributes on normal-mapped primitives") { tangents = true; cli_set << "tangents" }
      cmd.parser.on("--no-reorder", "Skip vertex-cache, overdraw, and vertex-fetch reordering") { reorder = false; cli_set << "reorder" }
      cmd.parser.on("--anim-resample", "Resample redundant linear keyframes in animation clips") { anim_resample = true; cli_set << "anim_resample" }
      cmd.parser.on("--anim-tolerance F", "Animation resampling tolerance (default: 1e-4)") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          anim_tolerance = val
          cli_set << "anim_tolerance"
        else
          cmd.fail("Invalid --anim-tolerance value: #{v}")
        end
      end
      cmd.parser.on("--no-prune", "Skip final prune step") { prune = false; cli_set << "prune" }
      cmd.parser.on("--strip-default-extensions", "Strip default-valued KHR material extensions during prune") do
        strip_default_extensions = true
        cli_set << "strip_default_extensions"
      end
      cmd.parser.on("--weld-tolerance F", "Vertex weld tolerance (default: 1e-4)") do |v|
        val = v.to_f64?
        if val && val >= 0.0 && val.finite?
          weld_tolerance = val
          cli_set << "weld_tolerance"
        else
          cmd.fail("Invalid --weld-tolerance value: #{v}")
        end
      end
      cmd.parser.on("--max-size PX", "Cap texture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          max_size = val
          cli_set << "max_texture_size"
        else
          cmd.fail("Invalid --max-size value: #{v}")
        end
      end
      cmd.parser.on("--format FMT", "Convert raster textures (png, jpeg, webp, ktx2)") { |v| format = v; cli_set << "format" }
      cmd.parser.on("--quality Q", "JPEG quality 1..100 (default: 85)") do |v|
        val = v.to_i32?
        if val && val >= 1 && val <= 100
          quality = val
          cli_set << "quality"
        else
          cmd.fail("Invalid --quality value: #{v}")
        end
      end
      cmd.parser.on("--filter NAME", "Texture resize filter: lanczos, bilinear, bicubic, nearest") { |v| filter = v; cli_set << "filter" }
      cmd.parser.on("--pow2", "Floor texture dimensions to power-of-two") { pow2 = true; cli_set << "pow2" }
      cmd.parser.on("--lossless", "Encode WebP textures losslessly") { lossless = true; cli_set << "lossless" }
      cmd.parser.on("--lossless-data", "Encode normal/ORM textures losslessly in WebP while using --quality for color") { lossless_data = true; cli_set << "lossless_data" }
      cmd.parser.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s, xuastc[_WxH] (default: auto)") { |v| ktx2_mode = v; cli_set << "ktx2_mode" }
      cmd.parser.on("--color-max-size PX", "Cap baseColorTexture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          color_max_size = val
          cli_set << "color_max_size"
        else
          cmd.fail("Invalid --color-max-size value: #{v}")
        end
      end
      cmd.parser.on("--normal-max-size PX", "Cap normalTexture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          normal_max_size = val
          cli_set << "normal_max_size"
        else
          cmd.fail("Invalid --normal-max-size value: #{v}")
        end
      end
      cmd.parser.on("--orm-max-size PX", "Cap occlusion/metallicRoughness texture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          orm_max_size = val
          cli_set << "orm_max_size"
        else
          cmd.fail("Invalid --orm-max-size value: #{v}")
        end
      end
      cmd.parser.on("--emissive-max-size PX", "Cap emissiveTexture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          emissive_max_size = val
          cli_set << "emissive_max_size"
        else
          cmd.fail("Invalid --emissive-max-size value: #{v}")
        end
      end
      cmd.parser.on("--normalize", "Center and normalize scene bounds") { normalize = true }
      cmd.parser.on("--ground", "Ground scene minimum Y to 0.0 (implies --normalize)") { normalize_ground = true }
      cmd.parser.on("--no-center", "Do not center X/Z during normalize") { normalize_center = false }
      cmd.parser.on("--scale-to N", "Uniformly scale largest dimension to N (implies --normalize)") do |v|
        val = v.to_f64?
        (val && val > 0.0) ? (normalize_scale_to = val) : cmd.fail("Invalid --scale-to value: #{v}")
      end
      cmd.parser.on("--quantize", "Apply KHR_mesh_quantization to geometry attributes") { quantize = true; cli_set << "quantize" }
      cmd.parser.on("--compress", "Apply EXT_meshopt_compression (quantize + encode geometry)") { compress = true; cli_set << "compress" }
      cmd.parser.on("--emit-lods", "Emit _lod1/_lod2 files in the same pass without re-decoding GLBs") { emit_lods = true; cli_set << "emit_lods" }
      cmd.parser.on("--no-emit-lods", "Suppress config-driven LOD emission during optimize") { emit_lods = false; cli_set << "emit_lods" }
      cmd.parser.on("--lod-tiers SPEC", "LOD tiers when emitting LODs (e.g. 0.5@1024,0.25@512; implies --emit-lods)") do |v|
        Transforms::Lod.parse_tiers(v)
        lod_tiers = v
        emit_lods = true
        cli_set << "lod_tiers"
        cli_set << "emit_lods"
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --lod-tiers value: #{v}")
      end
      cmd.parser.on("--lod-error E", "Max relative error for emitted LODs (default: 0.01)") do |v|
        val = v.to_f64?
        if val && val >= 0.0
          lod_error = val
          cli_set << "lod_error"
        else
          cmd.fail("Invalid --lod-error value: #{v}")
        end
      end
      cmd.parser.on("--lod-lock-border", "Lock topological mesh borders for emitted LODs") { lod_lock_border = true; cli_set << "lod_lock_border" }
      cmd.parser.on("--lod-output-dir DIR", "Directory for emitted _lodN files (default: beside output)") { |v| lod_output_dir = v; cli_set << "lod_output_dir" }
      cmd.parser.on("--lod-remesh-resolution N", "Optional voxel remesh grid resolution (4..256) before simplifying emitted LODs") do |v|
        val = v.to_i32?
        if val && val >= 4 && val <= 256
          lod_remesh_resolution = val
          cli_set << "lod_remesh_resolution"
        else
          cmd.fail("Invalid --lod-remesh-resolution value: #{v} (expected 4..256)")
        end
      end
      cmd.parser.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
      cmd.add_jobs("Parallel worker count for directory batch mode (default: CPU count)")
      cmd.add_json
      if code = cmd.parse(expanded_args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
        simplify_skip_materials: simplify_skip_materials,
        simplify_protect_prefixes: simplify_protect_prefixes,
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
        compress: compress,
        emit_lods: emit_lods,
        lod_tiers: lod_tiers,
        lod_error: lod_error,
        lod_lock_border: lod_lock_border,
        lod_skip_materials: simplify_skip_materials,
        lod_protect_prefixes: simplify_protect_prefixes,
        lod_output_dir: lod_output_dir,
        lod_remesh_resolution: lod_remesh_resolution
      )

      pipe_cfg = config_path.try { |path| PipelineConfig.load(path) }

      if positional.size == 1 && !File.directory?(positional[0])
        src = positional[0]
        out_file = in_place ? src : dest
        unless out_file
          stderr.puts "Usage: facet optimize <input...> (-o <output> | --in-place) [options]"
          return 2
        end
        resolved_opts = pipe_cfg ? PipelineConfig.resolve_optimize(src, pipe_cfg, opts, cli_set) : opts
        report = Facet.optimize(src, out_file, resolved_opts, cache_dir: cache_dir)
        if cmd.json_mode?
          stdout.puts report.to_json
        else
          stdout.puts "Optimized #{report.input} -> #{report.output}"
          stdout.puts "  Size: #{format_bytes(report.input_bytes)} -> #{format_bytes(report.output_bytes)} (saved #{format_bytes(report.saved_bytes)}, #{report.saved_percent}%)"
          if lod_rep = report.lod
            stdout.puts "  Emitted #{lod_rep.tiers.size} LOD tier(s):"
            lod_rep.tiers.each do |t|
              stdout.puts "    LOD#{t.tier} (ratio=#{t.ratio}): #{t.output} (tris #{t.triangles_after}, #{format_bytes(t.bytes_after)})"
            end
          end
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
          jobs: cmd.jobs,
          cache_dir: cache_dir
        )
        if cmd.json_mode?
          stdout.puts batch.to_json
        else
          dest_label = in_place ? "(in-place)" : dest
          lod_note = batch.lod_outputs_generated > 0 ? ", emitted #{batch.lod_outputs_generated} LOD file(s)" : ""
          stdout.puts "Optimized #{batch.total_files} file(s) -> #{dest_label}#{lod_note} in #{batch.duration_ms} ms"
          stdout.puts "  Total size: #{format_bytes(batch.input_bytes)} -> #{format_bytes(batch.output_bytes)} (saved #{batch.saved_percent}%)"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Optimize failed", cmd.try(&.json_mode?) == true, stdout, stderr)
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
      skip_materials = [] of String
      protect_prefixes = [] of String
      remesh_resolution : Int32? = nil

      cmd = CommandParser.new("lod", "Usage: facet lod <input...> [options]")
      cmd.parser.on("-o DIR", "--output-dir=DIR", "Output directory for _lodN files (default: same directory as input)") { |v| output_dir = v }
      cmd.parser.on("--config PATH", "JSON pipeline manifest with per-glob rules (files without lod_tiers are skipped)") { |v| config_path = v }
      cmd.parser.on("--tiers SPEC", "Comma-separated RATIO or RATIO@MAX_TEX tiers (default: 0.5,0.25)") { |v| tiers_spec = v; cli_set << "tiers" }
      cmd.parser.on("--error E", "Max relative simplification error (default: 0.01)") do |v|
        val = v.to_f64?
        if val && val >= 0.0
          error = val
          cli_set << "error"
        else
          cmd.fail("Invalid --error value: #{v}")
        end
      end
      cmd.parser.on("--lock-border", "Lock topological mesh borders during simplification") { lock_border = true; cli_set << "lock_border" }
      cmd.parser.on("--no-weld", "Do not weld positions before simplifying") { weld = false; cli_set << "weld" }
      cmd.parser.on("--join", "Merge static meshes sharing materials per tier") { join = true; cli_set << "join" }
      cmd.parser.on("--preserve-prefix PREFIX", "Protect node subtrees matching PREFIX during --join (repeatable)") { |v| preserve_prefixes << v; cli_set << "preserve_prefixes" }
      cmd.parser.on("--preserve-node GLOB", "Protect node subtrees matching GLOB during --join (repeatable)") { |v| preserve_nodes << v; cli_set << "preserve_nodes" }
      cmd.parser.on("--preserve-markers LIST", "Comma-separated/repeatable node prefixes kept intact as empties while static children merge") do |v|
        v.split(',').each { |item| s = item.strip; preserve_markers << s unless s.empty? }
        cli_set << "preserve_markers"
      end
      cmd.parser.on("--preserve-material GLOB", "Protect material name or glob during --join (repeatable)") do |v|
        preserve_materials << v unless v.empty?
        cli_set << "preserve_materials"
      end
      cmd.parser.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from join") do |v|
        v.split(',').each { |item| s = item.strip; preserve_materials << s unless s.empty? }
        cli_set << "preserve_materials"
      end
      cmd.parser.on("--merge-identical-anims", "Also merge animated leaf meshes with identical animation tracks during --join") do
        merge_identical_anims = true
        cli_set << "merge_identical_anims"
      end
      cmd.parser.on("--format FMT", "Convert raster textures (png, jpeg, webp, ktx2)") { |v| format = v; cli_set << "format" }
      cmd.parser.on("--quality Q", "JPEG quality 1..100 (default: 85)") do |v|
        val = v.to_i32?
        if val && val >= 1 && val <= 100
          quality = val
          cli_set << "quality"
        else
          cmd.fail("Invalid --quality value: #{v}")
        end
      end
      cmd.parser.on("--filter NAME", "Texture resize filter: bilinear, lanczos, bicubic, nearest (default: bilinear)") { |v| filter = v; cli_set << "filter" }
      cmd.parser.on("--pow2", "Floor texture dimensions to power-of-two") { pow2 = true; cli_set << "pow2" }
      cmd.parser.on("--lossless", "Encode WebP textures losslessly") { lossless = true; cli_set << "lossless" }
      cmd.parser.on("--lossless-data", "Encode normal/ORM textures losslessly in WebP while using --quality for color") { lossless_data = true; cli_set << "lossless_data" }
      cmd.parser.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s, xuastc[_WxH] (default: auto)") { |v| ktx2_mode = v; cli_set << "ktx2_mode" }
      cmd.parser.on("--color-max-size PX", "Cap baseColorTexture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          color_max_size = val
          cli_set << "color_max_size"
        else
          cmd.fail("Invalid --color-max-size value: #{v}")
        end
      end
      cmd.parser.on("--normal-max-size PX", "Cap normalTexture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          normal_max_size = val
          cli_set << "normal_max_size"
        else
          cmd.fail("Invalid --normal-max-size value: #{v}")
        end
      end
      cmd.parser.on("--orm-max-size PX", "Cap occlusion/metallicRoughness texture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          orm_max_size = val
          cli_set << "orm_max_size"
        else
          cmd.fail("Invalid --orm-max-size value: #{v}")
        end
      end
      cmd.parser.on("--emissive-max-size PX", "Cap emissiveTexture dimensions at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          emissive_max_size = val
          cli_set << "emissive_max_size"
        else
          cmd.fail("Invalid --emissive-max-size value: #{v}")
        end
      end
      cmd.parser.on("--tangents", "Regenerate VEC4 TANGENT attributes after simplification") { tangents = true; cli_set << "tangents" }
      cmd.parser.on("--quantize", "Apply KHR_mesh_quantization to each generated LOD") { quantize = true; cli_set << "quantize" }
      cmd.parser.on("--compress", "Apply EXT_meshopt_compression to each generated LOD") { compress = true; cli_set << "compress" }
      cmd.parser.on("--skip-materials LIST", "Comma-separated/repeatable material name globs protected from simplification") do |v|
        v.split(',').each { |item| s = item.strip; skip_materials << s unless s.empty? }
        cli_set << "skip_materials"
      end
      cmd.parser.on("--skip-material GLOB", "Material name glob protected from simplification (repeatable)") do |v|
        skip_materials << v unless v.empty?
        cli_set << "skip_materials"
      end
      cmd.parser.on("--protect-prefixes LIST", "Comma-separated/repeatable node/mesh prefixes protected from simplification") do |v|
        v.split(',').each { |item| s = item.strip; protect_prefixes << s unless s.empty? }
        cli_set << "protect_prefixes"
      end
      cmd.parser.on("--protect-prefix PREFIX", "Node/mesh prefix protected from simplification (repeatable)") do |v|
        protect_prefixes << v unless v.empty?
        cli_set << "protect_prefixes"
      end
      cmd.parser.on("--remesh-resolution N", "Optional voxel remesh grid resolution (4..256) before simplification") do |v|
        val = v.to_i32?
        if val && val >= 4 && val <= 256
          remesh_resolution = val
          cli_set << "remesh_resolution"
        else
          cmd.fail("Invalid --remesh-resolution value: #{v} (expected 4..256)")
        end
      end
      cmd.add_jobs("Parallel worker count for batch mode (default: CPU count)")
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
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
        skip_materials: skip_materials,
        protect_prefixes: protect_prefixes,
        output_dir: output_dir,
        remesh_resolution: remesh_resolution
      )
      pipe_cfg = config_path.try { |path| PipelineConfig.load(path) }

      if positional.size == 1 && !File.directory?(positional[0])
        resolved = pipe_cfg ? PipelineConfig.resolve_lod(positional[0], pipe_cfg, opts, cli_set) : opts
        if resolved.nil?
          if cmd.json_mode?
            stdout.puts Transforms::BatchLodReport.new(0, 1, 0, 0.0, [] of Transforms::LodReport).to_json
          else
            stdout.puts "Skipped #{positional[0]} (no lod_tiers rule matched in config)"
          end
          return 0
        end
        report = Facet.lod(positional[0], resolved)

        if cmd.json_mode?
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
          jobs: cmd.jobs
        )
        if cmd.json_mode?
          stdout.puts batch.to_json
        else
          stdout.puts "Generated #{batch.outputs_generated} LOD file(s) across #{batch.total_files} asset(s) (skipped #{batch.skipped_files}) in #{batch.duration_ms} ms"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "LOD generation failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
