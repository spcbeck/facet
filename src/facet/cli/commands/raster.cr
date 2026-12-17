module Facet
  module CLI
    private def self.run_tex(args : Array(String), stdout : IO, stderr : IO) : Int32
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

      cmd = CommandParser.new("tex", "Usage: facet tex <input...> (-o <output> | --in-place) [options]")
      cmd.add_output("Output file or directory")
      cmd.parser.on("--in-place", "Overwrite input raster files in place (deletes old file on format change)") { in_place = true }
      cmd.parser.on("--config PATH", "JSON pipeline manifest with per-glob rules") { |v| config_path = v }
      cmd.parser.on("--max-size PX", "Maximum texture width or height in pixels") do |v|
        val = v.to_i32?
        if val && val > 0
          max_size = val
          cli_set << "max_size"
        else
          cmd.fail("Invalid --max-size value: #{v}")
        end
      end
      cmd.parser.on("--color-max-size PX", "Cap color/albedo/emissive textures at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          color_max_size = val
          cli_set << "color_max_size"
        else
          cmd.fail("Invalid --color-max-size value: #{v}")
        end
      end
      cmd.parser.on("--normal-max-size PX", "Cap *_normal/*_nrm textures at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          normal_max_size = val
          cli_set << "normal_max_size"
        else
          cmd.fail("Invalid --normal-max-size value: #{v}")
        end
      end
      cmd.parser.on("--orm-max-size PX", "Cap *_orm/*_roughness/*_metallic/*_ao textures at PX") do |v|
        val = v.to_i32?
        if val && val > 0
          orm_max_size = val
          cli_set << "orm_max_size"
        else
          cmd.fail("Invalid --orm-max-size value: #{v}")
        end
      end
      cmd.parser.on("--format FMT", "Convert image format (png, jpeg, webp, ktx2)") { |v| format = v; cli_set << "format" }
      cmd.parser.on("--quality Q", "JPEG/WebP quality 1..100 (default: 85)") do |v|
        val = v.to_i32?
        if val && val >= 1 && val <= 100
          quality = val
          cli_set << "quality"
        else
          cmd.fail("Invalid --quality value: #{v}")
        end
      end
      cmd.parser.on("--filter NAME", "Resampling filter: lanczos, bilinear, bicubic, nearest (default: lanczos)") { |v| filter = v; cli_set << "filter" }
      cmd.parser.on("--pow2", "Floor dimensions to nearest power-of-two") { pow2 = true; cli_set << "pow2" }
      cmd.parser.on("--lossless", "Encode WebP output losslessly for all images") { lossless = true; cli_set << "lossless" }
      cmd.parser.on("--lossless-data", "Encode normal/ORM data textures losslessly in WebP while using --quality for color") { lossless_data = true; cli_set << "lossless_data" }
      cmd.parser.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s, xuastc[_WxH], uastc_hdr_4x4, uastc_hdr_6x6i (default: auto)") { |v| ktx2_mode = v; cli_set << "ktx2_mode" }
      cmd.parser.on("--no-renormalize-normals", "Skip unit-length renormalization when resizing normal maps") { renormalize_normals = false; cli_set << "renormalize_normals" }
      cmd.parser.on("--dilate PX", "Gutter-dilate valid islands outward by PX pixels") do |v|
        val = v.to_i32?
        (val && val >= 0) ? (dilate = val) : cmd.fail("Invalid --dilate value: #{v}")
      end
      cmd.parser.on("--flip-normal-y", "Invert green channel (OpenGL <-> DirectX normal maps)") { flip_normal_y = true }
      cmd.parser.on("--height-to-normal", "Derive tangent-space normal map from luminance height via 3x3 Scharr") { height_to_normal = true }
      cmd.parser.on("--normal-strength F", "Slope multiplier for --height-to-normal (default: 2.0)") do |v|
        val = v.to_f64?
        (val && val > 0.0 && val.finite?) ? (normal_strength = val) : cmd.fail("Invalid --normal-strength value: #{v}")
      end
      cmd.parser.on("--swizzle SPEC", "Remap RGBA channels (e.g. 'orm-to-unity', 'unity-to-orm', 'bgra', 'b,r,0,1-g')") { |v| swizzle = v }
      cmd.parser.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
      cmd.add_jobs("Parallel worker count for batch mode (default: CPU count)")
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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

      if !in_place && positional.size == 1 && File.file?(positional[0]) && (out_path = dest)
        if File.directory?(out_path)
          out_path = File.join(out_path, File.basename(positional[0]))
        end
        resolved_opts = pipe_cfg ? PipelineConfig.resolve_tex(positional[0], pipe_cfg, opts, cli_set) : opts
        rep = Facet.tex(positional[0], out_path, resolved_opts, cache_dir: cache_dir)
        if cmd.json_mode?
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
          jobs: cmd.jobs,
          cache_dir: cache_dir
        )
        if cmd.json_mode?
          stdout.puts batch.to_json
        else
          stdout.puts "Processed #{batch.total_files} image(s) (#{batch.files_changed} changed) in #{batch.duration_ms} ms"
          stdout.puts "  Payload: #{format_bytes(batch.input_bytes)} -> #{format_bytes(batch.output_bytes)} (saved #{format_bytes(batch.saved_bytes)}, #{batch.saved_percent}%)"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "tex failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_montage(args : Array(String), stdout : IO, stderr : IO) : Int32
      cols = 2
      auto_cols = false
      padding = 8
      bg_rgb = {24_u8, 28_u8, 34_u8}
      tile_width : Int32? = nil
      tile_height : Int32? = nil
      fit = "stretch"
      title : String? = nil
      labels = [] of String
      label_from_glbs = [] of String
      label_template : String? = nil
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

      cmd = CommandParser.new("montage", "Usage: facet montage <image...> -o <output.png|webp|jpg> [options]")
      cmd.add_output("Output image path")
      cmd.parser.on("--cols N", "Grid column count or 'auto' (default: 2)") do |v|
        if v.strip.downcase == "auto"
          auto_cols = true
        else
          val = v.to_i32?
          if val && val >= 1
            cols = val
            auto_cols = false
          else
            cmd.fail("Invalid --cols value: #{v} (expected integer >= 1 or 'auto')")
          end
        end
      end
      cmd.parser.on("--padding PX", "Cell padding in pixels (default: 8)") do |v|
        val = v.to_i32?
        (val && val >= 0) ? (padding = val) : cmd.fail("Invalid --padding value: #{v}")
      end
      cmd.parser.on("--tile-size WxH", "Force uniform cell width x height (e.g. 960x640)") do |v|
        if md = v.match(/^(\d+)x(\d+)$/i)
          tile_width = md[1].to_i32
          tile_height = md[2].to_i32
        else
          cmd.fail("Invalid --tile-size value '#{v}' (expected WxH)")
        end
      end
      cmd.parser.on("--fit MODE", "Aspect handling when resizing tiles: stretch, contain, or cover (default: stretch)") do |v|
        mode = v.downcase
        if {"stretch", "contain", "cover"}.includes?(mode)
          fit = mode
        else
          cmd.fail("Invalid --fit value '#{v}' (expected stretch, contain, or cover)")
        end
      end
      cmd.parser.on("--bg R,G,B", "Background RGB color (default: 24,28,34)") do |v|
        parts = v.split(',')
        if parts.size == 3 && parts.all? { |p| (n = p.strip.to_i32?) && n >= 0 && n <= 255 }
          bg_rgb = {parts[0].strip.to_u8, parts[1].strip.to_u8, parts[2].strip.to_u8}
        else
          cmd.fail("Invalid --bg value '#{v}' (expected R,G,B)")
        end
      end
      cmd.parser.on("--title TEXT", "Optional top header title bar") { |v| title = v }
      cmd.parser.on("--labels LIST", "Comma-separated per-tile label bars") do |v|
        v.split(',').each { |item| labels << item.strip }
      end
      cmd.parser.on("--label TEXT", "Single per-tile label (repeatable, in tile order)") { |v| labels << v }
      cmd.parser.on("--label-from-glb PATH", "Stamp GLB stats ({tris}, {dc}, {size}, {vram}, etc.) onto tile/title labels (repeatable)") { |v| label_from_glbs << v }
      cmd.parser.on("--label-template TEXT", "Custom label format template when using --label-from-glb (e.g. '{label} {tris}t {size}')") { |v| label_template = v }
      cmd.parser.on("--quality Q", "JPEG/WebP quality 1..100 (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.parser.on("--filter NAME", "Resize filter if tiles differ (lanczos, bilinear, bicubic, nearest)") { |v| filter = v }
      cmd.parser.on("--diff", "Insert thermal DIFF heatmap column with SSIM/FG-SSIM badges per before/after pair") { diff_mode = true }
      cmd.parser.on("--diff-gain F", "Thermal diff heatmap gain multiplier (default: 4.0)") do |v|
        val = v.to_f64?
        (val && val > 0.0) ? (diff_gain = val) : cmd.fail("Invalid --diff-gain value: #{v}")
      end
      cmd.parser.on("--pixel-threshold N", "Per-channel delta threshold 0..255 (default: 8)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (pixel_threshold = val.to_u8) : cmd.fail("Invalid --pixel-threshold value: #{v}")
      end
      cmd.parser.on("--bg-tolerance N", "Foreground detection tolerance from corners 0..255 (default: 8)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (bg_tolerance = val.to_u8) : cmd.fail("Invalid --bg-tolerance value: #{v}")
      end
      cmd.parser.on("--min-ssim F", "Fail (exit 1) if any pair SSIM < F") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 1.0) ? (min_ssim = val) : cmd.fail("Invalid --min-ssim value: #{v}")
      end
      cmd.parser.on("--min-fg-ssim F", "Fail (exit 1) if any pair foreground SSIM < F") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 1.0) ? (min_fg_ssim = val) : cmd.fail("Invalid --min-fg-ssim value: #{v}")
      end
      cmd.parser.on("--max-changed PCT", "Fail (exit 1) if changed pixel % > PCT") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 100.0) ? (max_changed = val) : cmd.fail("Invalid --max-changed value: #{v}")
      end
      cmd.parser.on("--max-fg-changed PCT", "Fail (exit 1) if foreground changed pixel % > PCT") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 100.0) ? (max_fg_changed = val) : cmd.fail("Invalid --max-fg-changed value: #{v}")
      end
      cmd.parser.on("--max-mae F", "Fail (exit 1) if mean absolute channel error > F") do |v|
        val = v.to_f64?
        (val && val >= 0.0) ? (max_mae = val) : cmd.fail("Invalid --max-mae value: #{v}")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
        auto_cols: auto_cols,
        padding: padding,
        bg_rgb: bg_rgb,
        tile_width: tile_width,
        tile_height: tile_height,
        fit: fit,
        title: title,
        labels: labels,
        quality: quality,
        filter: filter,
        diff_mode: diff_mode,
        diff_options: diff_opts,
        label_from_glbs: label_from_glbs,
        label_template: label_template
      )
      rep = Facet.montage(positional, dest, opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "Montage #{rep.tiles} tile(s) (#{rep.cols}x#{rep.rows}) -> #{rep.output} (#{rep.width}x#{rep.height}, #{format_bytes(rep.bytes)})"
        if diffs = rep.diffs
          diffs.each_with_index do |d, idx|
            tag = d.passed? ? "PASS" : "FAIL"
            stdout.puts "  Pair #{idx + 1} [#{tag}]: SSIM=#{d.ssim}, FG_SSIM=#{d.fg_ssim}, PSNR=#{d.psnr_db} dB, FG_CHG=#{d.fg_changed_percent}%, MAE=#{d.mae}"
          end
        end
      end
      rep.passed? ? 0 : 1
    rescue ex : Facet::Error
      emit_error(ex.message || "montage failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_img_diff(args : Array(String), stdout : IO, stderr : IO) : Int32
      pairs = [] of ImgDiff::PairInput
      heatmap_path : String? = nil
      heatmap_dir : String? = nil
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

      cmd = CommandParser.new("img-diff", "Usage: facet img-diff (<before> <after> | --pair NAME=BEFORE:AFTER...) [options]")
      cmd.parser.on("--pair SPEC", "Named before/after pair NAME=BEFORE:AFTER (repeatable)") do |v|
        pairs << ImgDiff.parse_pair_spec(v)
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --pair specification '#{v}'")
      end
      cmd.parser.on("--heatmap PATH", "Write thermal difference heatmap PNG/WebP/JPG (single-pair mode)") { |v| heatmap_path = v }
      cmd.parser.on("--heatmap-dir DIR", "Directory for <name>_diff.png heatmaps when using --pair") { |v| heatmap_dir = v }
      cmd.parser.on("--gain F", "Heatmap amplification gain (default: 4.0)") do |v|
        val = v.to_f64?
        (val && val > 0.0) ? (gain = val) : cmd.fail("Invalid --gain value: #{v}")
      end
      cmd.parser.on("--pixel-threshold N", "Per-channel delta threshold 0..255 (default: 8)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (pixel_threshold = val.to_u8) : cmd.fail("Invalid --pixel-threshold value: #{v}")
      end
      cmd.parser.on("--bg-tolerance N", "Foreground tolerance from corner background 0..255 (default: 8)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (bg_tolerance = val.to_u8) : cmd.fail("Invalid --bg-tolerance value: #{v}")
      end
      cmd.parser.on("--min-ssim F", "Fail (exit 1) if full-frame SSIM < F") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 1.0) ? (min_ssim = val) : cmd.fail("Invalid --min-ssim value: #{v}")
      end
      cmd.parser.on("--min-fg-ssim F", "Fail (exit 1) if foreground SSIM < F") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 1.0) ? (min_fg_ssim = val) : cmd.fail("Invalid --min-fg-ssim value: #{v}")
      end
      cmd.parser.on("--max-changed PCT", "Fail (exit 1) if changed pixel % > PCT") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 100.0) ? (max_changed = val) : cmd.fail("Invalid --max-changed value: #{v}")
      end
      cmd.parser.on("--max-fg-changed PCT", "Fail (exit 1) if foreground changed pixel % > PCT") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 100.0) ? (max_fg_changed = val) : cmd.fail("Invalid --max-fg-changed value: #{v}")
      end
      cmd.parser.on("--max-mae F", "Fail (exit 1) if mean absolute error > F") do |v|
        val = v.to_f64?
        (val && val >= 0.0) ? (max_mae = val) : cmd.fail("Invalid --max-mae value: #{v}")
      end
      cmd.parser.on("--quality Q", "Heatmap JPEG/WebP quality 1..100 (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.parser.on("--filter NAME", "Resize filter if dimensions differ (lanczos, bilinear, bicubic, nearest)") { |v| filter = v }
      cmd.add_jobs("Parallel worker count for --pair mode (default: CPU count)")
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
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

      if !pairs.empty?
        unless positional.empty?
          stderr.puts "Usage: facet img-diff (--pair NAME=BEFORE:AFTER)... [options]"
          return 2
        end
        mrep = Facet.img_diff_pairs(pairs, opts, heatmap_dir: heatmap_dir, jobs: cmd.jobs)
        if cmd.json_mode?
          stdout.puts mrep.to_json
        else
          tag = mrep.passed? ? "PASS" : "FAIL"
          stdout.puts "[#{tag}] #{mrep.passed_pairs}/#{mrep.total_pairs} pair(s) passed (min_ssim=#{mrep.min_ssim}, min_fg_ssim=#{mrep.min_fg_ssim}, max_fg_chg=#{mrep.max_fg_changed_percent}%)"
          mrep.pairs.each do |nr|
            r = nr.report
            ptag = r.passed? ? "PASS" : "FAIL"
            stdout.puts "  [#{ptag}] #{nr.name}: SSIM=#{r.ssim} | FG_SSIM=#{r.fg_ssim} | PSNR=#{r.psnr_db} dB | FG_CHG=#{r.fg_changed_percent}% | MAE=#{r.mae}"
            stdout.puts "    Heatmap: #{r.heatmap}" if r.heatmap
          end
          mrep.failures.each { |f| stderr.puts "  Threshold failed: #{f}" }
        end
        return mrep.passed? ? 0 : 1
      end

      if positional.size != 2
        stderr.puts "Usage: facet img-diff (<before.png|webp|jpg> <after.png|webp|jpg> | --pair NAME=BEFORE:AFTER...) [options]"
        return 2
      end

      rep = Facet.img_diff(positional[0], positional[1], opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        tag = rep.passed? ? "PASS" : "FAIL"
        stdout.puts "[#{tag}] #{rep.before} vs #{rep.after} (#{rep.width}x#{rep.height}#{rep.resized? ? ", resized" : ""})"
        stdout.puts "  SSIM=#{rep.ssim} | FG_SSIM=#{rep.fg_ssim} | PSNR=#{rep.psnr_db} dB | MAE=#{rep.mae} (FG #{rep.fg_mae}) | RMSE=#{rep.rmse}"
        stdout.puts "  Changed: #{rep.changed_pixels}/#{rep.total_pixels} (#{rep.changed_percent}%), FG: #{rep.fg_changed_pixels}/#{rep.fg_pixels} (#{rep.fg_changed_percent}%), MaxDelta=#{rep.max_delta}"
        stdout.puts "  Heatmap: #{rep.heatmap}" if rep.heatmap
        rep.failures.each { |f| stderr.puts "  Threshold failed: #{f}" }
      end
      rep.passed? ? 0 : 1
    rescue ex : Facet::Error
      emit_error(ex.message || "img-diff failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_orm_pack(args : Array(String), stdout : IO, stderr : IO) : Int32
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

      cmd = CommandParser.new("orm-pack", "Usage: facet orm-pack -o <output> [options] | --unpack <orm_img> -o <dir>")
      cmd.add_output("Output ORM image path (or output directory for --unpack)")
      cmd.parser.on("--unpack PATH", "Split packed ORM image into <prefix>_ao, _roughness, _metallic maps in -o dir") { |v| unpack_path = v }
      cmd.parser.on("--prefix NAME", "Filename prefix for --unpack outputs") { |v| prefix = v }
      cmd.parser.on("--ao PATH", "Ambient Occlusion map (Red channel)") { |v| ao_path = v }
      cmd.parser.on("--roughness PATH", "Roughness map (Green channel)") { |v| roughness_path = v }
      cmd.parser.on("--metallic PATH", "Metallic map (Blue channel)") { |v| metallic_path = v }
      cmd.parser.on("--size PX", "Target max dimension in pixels") do |v|
        val = v.to_i32?
        (val && val > 0) ? (size = val) : cmd.fail("Invalid --size value: #{v}")
      end
      cmd.parser.on("--default-ao N", "Default R byte 0..255 when --ao omitted (default: 255)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (default_ao = val.to_u8) : cmd.fail("Invalid --default-ao value: #{v}")
      end
      cmd.parser.on("--default-roughness N", "Default G byte 0..255 when --roughness omitted (default: 255)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (default_roughness = val.to_u8) : cmd.fail("Invalid --default-roughness value: #{v}")
      end
      cmd.parser.on("--default-metallic N", "Default B byte 0..255 when --metallic omitted (default: 0)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (default_metallic = val.to_u8) : cmd.fail("Invalid --default-metallic value: #{v}")
      end
      cmd.parser.on("--format FMT", "Output format: png, jpeg, webp (default: from extension or png)") { |v| format = v }
      cmd.parser.on("--quality Q", "JPEG/WebP quality 1..100 (default: 85)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      if !cmd.positional.empty? || dest.nil? || dest.empty?
        stderr.puts "Usage: facet orm-pack -o <output> [--ao PATH] [--roughness PATH] [--metallic PATH] | --unpack <orm> -o <dir>"
        return 2
      end

      if src_orm = unpack_path
        fmt_str = (fmt_val = format) ? fmt_val : "png"
        u_rep = Facet.orm_unpack(src_orm, dest, prefix: prefix, format: fmt_str, quality: quality)
        if cmd.json_mode?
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
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Packed ORM -> #{report.output} (#{report.width}x#{report.height}, #{report.mime_type}, #{format_bytes(report.byte_size)})"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "ORM pack failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
