require "file_utils"
require "json"

module Facet
  module ImgDiff
    struct Options
      getter pixel_threshold : UInt8
      getter bg_tolerance : UInt8
      getter gain : Float64
      getter heatmap_path : String?
      getter quality : Int32
      getter filter : String
      getter min_ssim : Float64?
      getter min_fg_ssim : Float64?
      getter max_changed_percent : Float64?
      getter max_fg_changed_percent : Float64?
      getter max_mae : Float64?

      def initialize(
        @pixel_threshold : UInt8 = 8_u8,
        @bg_tolerance : UInt8 = 8_u8,
        @gain : Float64 = 4.0,
        @heatmap_path : String? = nil,
        @quality : Int32 = 90,
        @filter : String = "lanczos",
        @min_ssim : Float64? = nil,
        @min_fg_ssim : Float64? = nil,
        @max_changed_percent : Float64? = nil,
        @max_fg_changed_percent : Float64? = nil,
        @max_mae : Float64? = nil,
      )
      end
    end

    struct Report
      include JSON::Serializable

      getter before : String
      getter after : String
      getter width : Int32
      getter height : Int32
      getter? resized : Bool
      getter ssim : Float64
      getter fg_ssim : Float64
      getter psnr_db : Float64
      getter mae : Float64
      getter fg_mae : Float64
      getter rmse : Float64
      getter total_pixels : Int64
      getter changed_pixels : Int64
      getter changed_percent : Float64
      getter fg_pixels : Int64
      getter fg_changed_pixels : Int64
      getter fg_changed_percent : Float64
      getter max_delta : Int32
      getter pixel_threshold : Int32
      getter? passed : Bool
      getter failures : Array(String)
      getter heatmap : String?

      def initialize(
        @before : String,
        @after : String,
        @width : Int32,
        @height : Int32,
        @resized : Bool,
        @ssim : Float64,
        @fg_ssim : Float64,
        @psnr_db : Float64,
        @mae : Float64,
        @fg_mae : Float64,
        @rmse : Float64,
        @total_pixels : Int64,
        @changed_pixels : Int64,
        @changed_percent : Float64,
        @fg_pixels : Int64,
        @fg_changed_pixels : Int64,
        @fg_changed_percent : Float64,
        @max_delta : Int32,
        @pixel_threshold : Int32,
        @passed : Bool,
        @failures : Array(String),
        @heatmap : String? = nil,
      )
      end
    end

    struct PairInput
      getter name : String
      getter before : String
      getter after : String
      getter heatmap_path : String?

      def initialize(
        @name : String,
        @before : String,
        @after : String,
        @heatmap_path : String? = nil,
      )
      end
    end

    struct NamedReport
      include JSON::Serializable

      getter name : String
      getter report : Report

      def initialize(@name : String, @report : Report)
      end
    end

    struct MultiReport
      include JSON::Serializable

      getter total_pairs : Int32
      getter passed_pairs : Int32
      getter failed_pairs : Int32
      getter? passed : Bool
      getter min_ssim : Float64
      getter min_fg_ssim : Float64
      getter min_psnr_db : Float64
      getter max_mae : Float64
      getter max_changed_percent : Float64
      getter max_fg_changed_percent : Float64
      getter failures : Array(String)
      getter pairs : Array(NamedReport)

      def initialize(
        @total_pairs : Int32,
        @passed_pairs : Int32,
        @failed_pairs : Int32,
        @passed : Bool,
        @min_ssim : Float64,
        @min_fg_ssim : Float64,
        @min_psnr_db : Float64,
        @max_mae : Float64,
        @max_changed_percent : Float64,
        @max_fg_changed_percent : Float64,
        @failures : Array(String),
        @pairs : Array(NamedReport),
      )
      end
    end

    # Compare two RGBA buffers and optionally return a thermal difference heatmap.
    def self.compare_rgba(
      img_a : NativeImage::DecodedRGBA,
      img_b : NativeImage::DecodedRGBA,
      before_label : String,
      after_label : String,
      options : Options = Options.new,
      generate_heatmap : Bool = false,
    ) : {Report, NativeImage::DecodedRGBA?}
      w = img_a.width
      h = img_a.height
      raise ValidationError.new("Image dimensions must be positive") if w <= 0 || h <= 0 || img_b.width <= 0 || img_b.height <= 0

      resized = false
      b_aligned = if img_b.width == w && img_b.height == h
                    img_b
                  else
                    resized = true
                    NativeImage.resize_rgba(img_b, w, h, options.filter)
                  end

      pa = img_a.pixels
      pb = b_aligned.pixels
      n_pix = w.to_i64 * h.to_i64

      bg_r, bg_g, bg_b, bg_a = sample_background(pa, w, h)

      luma_a = Slice(Float64).new(n_pix)
      luma_b = Slice(Float64).new(n_pix)
      fg_mask = Slice(UInt8).new(n_pix, 0_u8)

      want_heat = generate_heatmap || !options.heatmap_path.nil?
      heat_buf = want_heat ? Bytes.new(n_pix * 4_i64) : nil

      thresh = options.pixel_threshold.to_i32
      bg_tol = options.bg_tolerance.to_i32
      gain = options.gain > 0.0 ? options.gain : 4.0

      abs_sum = 0_i64
      sq_sum = 0.0
      rgba_abs_sum = 0_i64
      rgba_sq_sum = 0.0
      fg_abs_sum = 0_i64
      fg_rgba_abs_sum = 0_i64
      changed_pixels = 0_i64
      fg_pixels = 0_i64
      fg_changed_pixels = 0_i64
      has_alpha_delta = false
      max_delta = 0

      n_pix.times do |idx|
        off = idx * 4_i64
        ar = pa[off].to_i32
        ag = pa[off + 1].to_i32
        ab = pa[off + 2].to_i32
        aa = pa[off + 3].to_i32

        br = pb[off].to_i32
        bg_c = pb[off + 1].to_i32
        bb = pb[off + 2].to_i32
        ba = pb[off + 3].to_i32

        la = 0.2126 * ar + 0.7152 * ag + 0.0722 * ab
        lb = 0.2126 * br + 0.7152 * bg_c + 0.0722 * bb
        luma_a[idx] = la
        luma_b[idx] = lb

        dr = (ar - br).abs
        dg = (ag - bg_c).abs
        db = (ab - bb).abs
        da = (aa - ba).abs
        has_alpha_delta = true if da > 0
        pix_sum = dr + dg + db
        rgba_pix_sum = pix_sum + da
        abs_sum += pix_sum
        sq_sum += (dr * dr + dg * dg + db * db).to_f64
        rgba_abs_sum += rgba_pix_sum
        rgba_sq_sum += (dr * dr + dg * dg + db * db + da * da).to_f64

        pix_max = ::Math.max(::Math.max(dr, dg), ::Math.max(db, da))
        max_delta = pix_max if pix_max > max_delta

        is_changed = pix_max > thresh
        changed_pixels += 1_i64 if is_changed

        is_fg = if bg_a <= 8
                  aa > bg_tol || ba > bg_tol
                else
                  (ar - bg_r).abs > bg_tol ||
                    (ag - bg_g).abs > bg_tol ||
                    (ab - bg_b).abs > bg_tol ||
                    (aa - bg_a).abs > bg_tol ||
                    (br - bg_r).abs > bg_tol ||
                    (bg_c - bg_g).abs > bg_tol ||
                    (bb - bg_b).abs > bg_tol ||
                    (ba - bg_a).abs > bg_tol
                end

        if is_fg
          fg_mask[idx] = 1_u8
          fg_pixels += 1_i64
          fg_abs_sum += pix_sum
          fg_rgba_abs_sum += rgba_pix_sum
          fg_changed_pixels += 1_i64 if is_changed
        end

        if hb = heat_buf
          base = (lb * 0.35).clamp(0.0, 255.0)
          ur = (base * 0.75)
          ug = (base * 0.80)
          ub = (base * 0.90)
          if is_changed
            t = ((pix_max.to_f64 * gain) / 255.0).clamp(0.0, 1.0)
            tr, tg, tb = thermal_rgb(t)
            w_heat = 0.85
            hb[off] = (ur * (1.0 - w_heat) + tr * w_heat).round.clamp(0.0, 255.0).to_u8
            hb[off + 1] = (ug * (1.0 - w_heat) + tg * w_heat).round.clamp(0.0, 255.0).to_u8
            hb[off + 2] = (ub * (1.0 - w_heat) + tb * w_heat).round.clamp(0.0, 255.0).to_u8
            hb[off + 3] = 255_u8
          else
            hb[off] = ur.round.clamp(0.0, 255.0).to_u8
            hb[off + 1] = ug.round.clamp(0.0, 255.0).to_u8
            hb[off + 2] = ub.round.clamp(0.0, 255.0).to_u8
            hb[off + 3] = 255_u8
          end
        end
      end

      ssim, fg_ssim = compute_block_ssim(luma_a, luma_b, fg_mask, w, h, fg_pixels)

      denom = has_alpha_delta ? (n_pix.to_f64 * 4.0) : (n_pix.to_f64 * 3.0)
      eff_abs_sum = has_alpha_delta ? rgba_abs_sum : abs_sum
      eff_sq_sum = has_alpha_delta ? rgba_sq_sum : sq_sum
      mae_val = eff_abs_sum.to_f64 / denom
      mse_val = eff_sq_sum / denom
      rmse_val = ::Math.sqrt(mse_val)
      psnr_val = if mse_val <= 1e-12
                   100.0
                 else
                   (10.0 * ::Math.log10((255.0 * 255.0) / mse_val)).clamp(0.0, 100.0)
                 end

      changed_pct = (changed_pixels.to_f64 / n_pix.to_f64) * 100.0
      fg_changed_pct = fg_pixels > 0 ? (fg_changed_pixels.to_f64 / fg_pixels.to_f64) * 100.0 : 0.0
      fg_mae_denom = has_alpha_delta ? 4.0 : 3.0
      fg_eff_abs = has_alpha_delta ? fg_rgba_abs_sum : fg_abs_sum
      fg_mae_val = fg_pixels > 0 ? (fg_eff_abs.to_f64 / (fg_pixels.to_f64 * fg_mae_denom)) : mae_val

      failures = [] of String
      if min_s = options.min_ssim
        if ssim < min_s
          failures << "ssim #{"%.4f" % ssim} < #{"%.4f" % min_s}"
        end
      end
      if min_fg = options.min_fg_ssim
        if fg_ssim < min_fg
          failures << "fg_ssim #{"%.4f" % fg_ssim} < #{"%.4f" % min_fg}"
        end
      end
      if max_chg = options.max_changed_percent
        if changed_pct > max_chg
          failures << "changed #{"%.2f" % changed_pct}% > #{"%.2f" % max_chg}%"
        end
      end
      if max_fg_chg = options.max_fg_changed_percent
        if fg_changed_pct > max_fg_chg
          failures << "fg_changed #{"%.2f" % fg_changed_pct}% > #{"%.2f" % max_fg_chg}%"
        end
      end
      if max_m = options.max_mae
        if mae_val > max_m
          failures << "mae #{"%.2f" % mae_val} > #{"%.2f" % max_m}"
        end
      end

      heatmap_img = heat_buf ? NativeImage::DecodedRGBA.new(heat_buf, w, h) : nil

      report = Report.new(
        before: before_label,
        after: after_label,
        width: w,
        height: h,
        resized: resized,
        ssim: Format.round(ssim, 4),
        fg_ssim: Format.round(fg_ssim, 4),
        psnr_db: Format.round(psnr_val, 2),
        mae: Format.round(mae_val, 2),
        fg_mae: Format.round(fg_mae_val, 2),
        rmse: Format.round(rmse_val, 2),
        total_pixels: n_pix,
        changed_pixels: changed_pixels,
        changed_percent: Format.round(changed_pct, 2),
        fg_pixels: fg_pixels,
        fg_changed_pixels: fg_changed_pixels,
        fg_changed_percent: Format.round(fg_changed_pct, 2),
        max_delta: max_delta,
        pixel_threshold: thresh,
        passed: failures.empty?,
        failures: failures,
        heatmap: options.heatmap_path
      )

      {report, heatmap_img}
    end

    def self.compare(before_path : String, after_path : String, options : Options = Options.new) : Report
      raise IOError.new("Before image not found: #{before_path}") unless File.file?(before_path)
      raise IOError.new("After image not found: #{after_path}") unless File.file?(after_path)

      raw_a = File.open(before_path, "rb", &.getb_to_end)
      raw_b = File.open(after_path, "rb", &.getb_to_end)
      img_a = NativeImage.decode_rgba(raw_a) || raise ParseError.new("Failed to decode image: #{before_path}")
      img_b = NativeImage.decode_rgba(raw_b) || raise ParseError.new("Failed to decode image: #{after_path}")

      report, heat_img = compare_rgba(
        img_a,
        img_b,
        before_path,
        after_path,
        options,
        generate_heatmap: !options.heatmap_path.nil?
      )

      if (dest = options.heatmap_path) && (h_img = heat_img)
        ext = File.extname(dest).downcase
        encoded = case ext
                  when ".jpg", ".jpeg"
                    NativeImage.encode_jpeg(h_img, quality: options.quality)
                  when ".webp"
                    NativeImage.encode_webp(h_img, quality: options.quality, lossless: false) ||
                      raise ValidationError.new("WebP encoding requires libwebp support")
                  else
                    NativeImage.encode_png(h_img)
                  end
        FS.atomic_write(dest, encoded)
      end

      report
    end

    def self.parse_pair_spec(spec : String) : PairInput
      eq = spec.index('=')
      unless eq && eq > 0 && eq < spec.size - 1
        raise ValidationError.new("Invalid --pair specification '#{spec}' (expected NAME=BEFORE:AFTER)")
      end
      name = spec[0...eq].strip
      rhs = spec[(eq + 1)..]

      colon = find_pair_separator(rhs)
      unless colon && colon > 0 && colon < rhs.size - 1
        raise ValidationError.new("Invalid --pair specification '#{spec}' (expected NAME=BEFORE:AFTER)")
      end
      before = rhs[0...colon]
      after = rhs[(colon + 1)..]
      if name.empty? || before.empty? || after.empty?
        raise ValidationError.new("Invalid --pair specification '#{spec}' (expected NAME=BEFORE:AFTER)")
      end
      PairInput.new(name: name, before: before, after: after)
    end

    def self.compare_pairs(
      pairs : Array(PairInput),
      options : Options = Options.new,
      heatmap_dir : String? = nil,
      jobs : Int32 = Parallel.default_jobs,
    ) : MultiReport
      raise ValidationError.new("img-diff requires at least one --pair entry") if pairs.empty?

      if hdir = heatmap_dir
        FileUtils.mkdir_p(hdir) unless hdir == "." || Dir.exists?(hdir)
      end

      used_heat_paths = Set(String).new
      pair_tasks = pairs.map do |pair|
        heat_path = pair.heatmap_path || heatmap_dir.try do |dir|
          safe_name = pair.name.gsub(/[^A-Za-z0-9._-]/, "_").gsub(/^\.+/, "")
          safe_name = "pair" if safe_name.empty?
          candidate = File.join(dir, "#{safe_name}_diff.png")
          suffix_num = 2
          while used_heat_paths.includes?(File.expand_path(candidate))
            candidate = File.join(dir, "#{safe_name}_#{suffix_num}_diff.png")
            suffix_num += 1
          end
          used_heat_paths << File.expand_path(candidate)
          candidate
        end
        {pair, heat_path}
      end

      named_reports = Parallel.map(pair_tasks, jobs: jobs) do |(pair, heat_path)|
        pair_opts = Options.new(
          pixel_threshold: options.pixel_threshold,
          bg_tolerance: options.bg_tolerance,
          gain: options.gain,
          heatmap_path: heat_path,
          quality: options.quality,
          filter: options.filter,
          min_ssim: options.min_ssim,
          min_fg_ssim: options.min_fg_ssim,
          max_changed_percent: options.max_changed_percent,
          max_fg_changed_percent: options.max_fg_changed_percent,
          max_mae: options.max_mae
        )
        NamedReport.new(pair.name, compare(pair.before, pair.after, pair_opts))
      end

      passed_cnt = named_reports.count(&.report.passed?)
      failed_cnt = named_reports.size - passed_cnt
      failures = [] of String
      named_reports.each do |nr|
        next if nr.report.passed?
        nr.report.failures.each do |f|
          failures << "#{nr.name}: #{f}"
        end
      end

      MultiReport.new(
        total_pairs: named_reports.size,
        passed_pairs: passed_cnt,
        failed_pairs: failed_cnt,
        passed: failed_cnt == 0,
        min_ssim: named_reports.min_of(&.report.ssim),
        min_fg_ssim: named_reports.min_of(&.report.fg_ssim),
        min_psnr_db: named_reports.min_of(&.report.psnr_db),
        max_mae: named_reports.max_of(&.report.mae),
        max_changed_percent: named_reports.max_of(&.report.changed_percent),
        max_fg_changed_percent: named_reports.max_of(&.report.fg_changed_percent),
        failures: failures,
        pairs: named_reports
      )
    end

    private def self.find_pair_separator(rhs : String) : Int32?
      i = 0
      while i < rhs.size
        if rhs[i] == ':'
          # Skip Windows drive prefix like C:\ or C:/ at index 1
          if i == 1 && rhs[0].ascii_letter? && i + 1 < rhs.size && (rhs[i + 1] == '\\' || rhs[i + 1] == '/')
            i += 1
            next
          end
          return i
        end
        i += 1
      end
      nil
    end

    private def self.sample_background(pixels : Bytes, w : Int32, h : Int32) : {Int32, Int32, Int32, Int32}
      coords = [
        {0, 0},
        {::Math.max(0, w - 1), 0},
        {0, ::Math.max(0, h - 1)},
        {::Math.max(0, w - 1), ::Math.max(0, h - 1)},
      ]
      corners = coords.map do |(cx, cy)|
        off = (cy.to_i64 * w.to_i64 + cx.to_i64) * 4_i64
        {
          pixels[off].to_i32,
          pixels[off + 1].to_i32,
          pixels[off + 2].to_i32,
          pixels[off + 3].to_i32,
        }
      end
      corners.sort_by! { |pix| {pix[3], pix[0] + pix[1] + pix[2]} }
      corners[1]
    end

    private def self.compute_block_ssim(
      luma_a : Slice(Float64),
      luma_b : Slice(Float64),
      fg_mask : Slice(UInt8),
      w : Int32,
      h : Int32,
      fg_pixels : Int64,
    ) : {Float64, Float64}
      c1 = 6.5025
      c2 = 58.5225
      ssim_sum = 0.0
      block_count = 0_i64
      fg_ssim_sum = 0.0
      fg_block_count = 0_i64

      y0 = 0
      while y0 < h
        bh = ::Math.min(8, h - y0)
        x0 = 0
        while x0 < w
          bw = ::Math.min(8, w - x0)
          cnt = (bw * bh).to_f64

          sum_a = 0.0
          sum_b = 0.0
          has_fg = false

          bh.times do |dy|
            row_off = (y0 + dy).to_i64 * w.to_i64 + x0.to_i64
            bw.times do |dx|
              idx = row_off + dx.to_i64
              sum_a += luma_a[idx]
              sum_b += luma_b[idx]
              has_fg = true if fg_mask[idx] != 0_u8
            end
          end

          mu_x = sum_a / cnt
          mu_y = sum_b / cnt
          var_x = 0.0
          var_y = 0.0
          cov_xy = 0.0

          bh.times do |dy|
            row_off = (y0 + dy).to_i64 * w.to_i64 + x0.to_i64
            bw.times do |dx|
              idx = row_off + dx.to_i64
              da = luma_a[idx] - mu_x
              db = luma_b[idx] - mu_y
              var_x += da * da
              var_y += db * db
              cov_xy += da * db
            end
          end

          denom_n = cnt > 1.0 ? (cnt - 1.0) : 1.0
          sig_x2 = var_x / denom_n
          sig_y2 = var_y / denom_n
          sig_xy = cov_xy / denom_n

          num = (2.0 * mu_x * mu_y + c1) * (2.0 * sig_xy + c2)
          den = (mu_x * mu_x + mu_y * mu_y + c1) * (sig_x2 + sig_y2 + c2)
          blk_ssim = den > 1e-12 ? (num / den).clamp(0.0, 1.0) : 1.0

          ssim_sum += blk_ssim
          block_count += 1_i64
          if has_fg
            fg_ssim_sum += blk_ssim
            fg_block_count += 1_i64
          end

          x0 += 8
        end
        y0 += 8
      end

      all_ssim = block_count > 0 ? (ssim_sum / block_count.to_f64) : 1.0
      fg_only_ssim = (fg_pixels > 0 && fg_block_count > 0) ? (fg_ssim_sum / fg_block_count.to_f64) : all_ssim
      {all_ssim, fg_only_ssim}
    end

    private def self.thermal_rgb(t : Float64) : {Float64, Float64, Float64}
      if t < 0.33
        u = t / 0.33
        {20.0 + u * 10.0, 140.0 + u * 95.0, 255.0 - u * 95.0}
      elsif t < 0.66
        u = (t - 0.33) / 0.33
        {30.0 + u * 225.0, 235.0 - u * 10.0, 160.0 - u * 120.0}
      else
        u = (t - 0.66) / 0.34
        {255.0, 225.0 - u * 180.0, 40.0 + u * 55.0}
      end
    end
  end
end
