module Facet
  module CLI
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

      if !in_place && positional.size == 1 && File.file?(positional[0]) && (out_path = dest)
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
            tag = d.passed? ? "PASS" : "FAIL"
            stdout.puts "  Pair #{idx + 1} [#{tag}]: SSIM=#{d.ssim}, FG_SSIM=#{d.fg_ssim}, PSNR=#{d.psnr_db} dB, FG_CHG=#{d.fg_changed_percent}%, MAE=#{d.mae}"
          end
        end
      end
      rep.passed? ? 0 : 1
    rescue ex : Facet::Error
      emit_error(ex.message || "montage failed", json_mode == true, stdout, stderr)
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
        tag = rep.passed? ? "PASS" : "FAIL"
        stdout.puts "[#{tag}] #{rep.before} vs #{rep.after} (#{rep.width}x#{rep.height}#{rep.resized? ? ", resized" : ""})"
        stdout.puts "  SSIM=#{rep.ssim} | FG_SSIM=#{rep.fg_ssim} | PSNR=#{rep.psnr_db} dB | MAE=#{rep.mae} (FG #{rep.fg_mae}) | RMSE=#{rep.rmse}"
        stdout.puts "  Changed: #{rep.changed_pixels}/#{rep.total_pixels} (#{rep.changed_percent}%), FG: #{rep.fg_changed_pixels}/#{rep.fg_pixels} (#{rep.fg_changed_percent}%), MaxDelta=#{rep.max_delta}"
        stdout.puts "  Heatmap: #{rep.heatmap}" if rep.heatmap
        rep.failures.each { |f| stderr.puts "  Threshold failed: #{f}" }
      end
      rep.passed? ? 0 : 1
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
        fmt_str = (fmt_val = format) ? fmt_val : "png"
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
  end
end
