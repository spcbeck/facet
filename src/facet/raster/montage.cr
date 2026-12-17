require "file_utils"
require "json"

module Facet
  module Transforms
    struct MontageOptions
      getter cols : Int32
      getter? auto_cols : Bool
      getter padding : Int32
      getter bg_rgb : {UInt8, UInt8, UInt8}
      getter tile_width : Int32?
      getter tile_height : Int32?
      getter fit : String
      getter title : String?
      getter labels : Array(String)
      getter quality : Int32
      getter filter : String
      getter? diff_mode : Bool
      getter diff_options : ImgDiff::Options
      getter label_from_glbs : Array(String)
      getter label_template : String?

      def initialize(
        @cols : Int32 = 2,
        @auto_cols : Bool = false,
        @padding : Int32 = 8,
        @bg_rgb : {UInt8, UInt8, UInt8} = {24_u8, 28_u8, 34_u8},
        @tile_width : Int32? = nil,
        @tile_height : Int32? = nil,
        @fit : String = "stretch",
        @title : String? = nil,
        @labels : Array(String) = [] of String,
        @quality : Int32 = 90,
        @filter : String = "lanczos",
        @diff_mode : Bool = false,
        @diff_options : ImgDiff::Options = ImgDiff::Options.new,
        @label_from_glbs : Array(String) = [] of String,
        @label_template : String? = nil,
      )
      end
    end

    struct MontageReport
      include JSON::Serializable

      getter output : String
      getter width : Int32
      getter height : Int32
      getter tiles : Int32
      getter cols : Int32
      getter rows : Int32
      getter bytes : Int64
      getter? passed : Bool
      getter diffs : Array(ImgDiff::Report)?
      getter failures : Array(String)
      @[JSON::Field(emit_null: false)]
      getter resolved_labels : Array(String)? = nil
      @[JSON::Field(emit_null: false)]
      getter resolved_title : String? = nil

      def initialize(
        @output : String,
        @width : Int32,
        @height : Int32,
        @tiles : Int32,
        @cols : Int32,
        @rows : Int32,
        @bytes : Int64,
        @passed : Bool = true,
        @diffs : Array(ImgDiff::Report)? = nil,
        @failures : Array(String) = [] of String,
        @resolved_labels : Array(String)? = nil,
        @resolved_title : String? = nil,
      )
      end
    end

    module Montage
      # Compact 5x7 uppercase/ASCII bitmap glyphs (7 rows of 5-bit masks)
      FONT_5X7 = {
        ' ' => {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00},
        'A' => {0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11},
        'B' => {0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E},
        'C' => {0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E},
        'D' => {0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C},
        'E' => {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F},
        'F' => {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10},
        'G' => {0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F},
        'H' => {0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11},
        'I' => {0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E},
        'J' => {0x07, 0x02, 0x02, 0x02, 0x12, 0x12, 0x0C},
        'K' => {0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11},
        'L' => {0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F},
        'M' => {0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11},
        'N' => {0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11},
        'O' => {0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E},
        'P' => {0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10},
        'Q' => {0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D},
        'R' => {0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11},
        'S' => {0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E},
        'T' => {0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04},
        'U' => {0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E},
        'V' => {0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04},
        'W' => {0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11},
        'X' => {0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11},
        'Y' => {0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04},
        'Z' => {0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F},
        '0' => {0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E},
        '1' => {0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E},
        '2' => {0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F},
        '3' => {0x1E, 0x01, 0x01, 0x0E, 0x01, 0x01, 0x1E},
        '4' => {0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02},
        '5' => {0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E},
        '6' => {0x0E, 0x10, 0x10, 0x1E, 0x11, 0x11, 0x0E},
        '7' => {0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08},
        '8' => {0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E},
        '9' => {0x0E, 0x11, 0x11, 0x0F, 0x01, 0x01, 0x0E},
        '.' => {0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C},
        ',' => {0x00, 0x00, 0x00, 0x00, 0x04, 0x04, 0x08},
        ':' => {0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00},
        '-' => {0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00},
        '+' => {0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00},
        '/' => {0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10},
        '%' => {0x19, 0x1A, 0x02, 0x04, 0x08, 0x0B, 0x13},
        '(' => {0x02, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02},
        ')' => {0x08, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08},
        '[' => {0x0E, 0x08, 0x08, 0x08, 0x08, 0x08, 0x0E},
        ']' => {0x0E, 0x02, 0x02, 0x02, 0x02, 0x02, 0x0E},
        '_' => {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1F},
        '|' => {0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04},
        '!' => {0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04},
        '?' => {0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04},
        '#' => {0x0A, 0x1F, 0x0A, 0x0A, 0x1F, 0x0A, 0x00},
        '=' => {0x00, 0x00, 0x1F, 0x00, 0x1F, 0x00, 0x00},
      }

      def self.auto_columns(count : Int32) : Int32
        return 1 if count <= 1
        return count if count <= 3
        ::Math.sqrt(count.to_f64).ceil.to_i32
      end

      def self.layout_text(
        text : String,
        avail_w : Int32,
        preferred_scale : Int32 = 2,
        max_lines : Int32 = 2,
      ) : {Int32, Array(String)}
        return {1, [] of String} if text.empty? || avail_w <= 0

        max_chars_for = ->(s : Int32) do
          gw = 5 * s
          avail_w >= gw ? ((avail_w + s) // (6 * s)) : 0
        end

        if preferred_scale == 2
          mc2 = max_chars_for.call(2)
          return {2, [text]} if mc2 > 0 && text.size <= mc2
        end

        mc1 = max_chars_for.call(1)
        return {1, [] of String} if mc1 <= 0
        return {1, [text]} if text.size <= mc1
        return {1, [truncate_with_ellipsis(text, mc1)]} if max_lines <= 1

        min_break = mc1 // 3
        break_idx : Int32? = nil
        idx = ::Math.min(mc1, text.size - 1)
        while idx >= min_break
          ch = text[idx]
          if ch == ' ' || ch == '_' || ch == '-' || ch == '/' || ch == '|' || ch == '.'
            break_idx = idx
            break
          end
          idx -= 1
        end

        line1, rest = if b = break_idx
                        if text[b] == ' '
                          {text[0...b], text[(b + 1)..].lstrip}
                        elsif b + 1 <= mc1
                          {text[0..b], text[(b + 1)..].lstrip}
                        else
                          {text[0...b], text[b..].lstrip}
                        end
                      else
                        {text[0...mc1], text[mc1..].lstrip}
                      end

        return {1, [line1]} if rest.empty?
        {1, [line1, truncate_with_ellipsis(rest, mc1)]}
      end

      def self.build(inputs : Array(String), output_path : String, options : MontageOptions = MontageOptions.new) : MontageReport
        raise ValidationError.new("facet montage requires at least one input image") if inputs.empty?
        raise ValidationError.new("--cols must be >= 1") if !options.auto_cols? && options.cols < 1
        raise ValidationError.new("--padding must be >= 0") if options.padding < 0
        fit_mode = options.fit.downcase
        unless {"stretch", "contain", "cover"}.includes?(fit_mode)
          raise ValidationError.new("Invalid --fit mode '#{options.fit}' (expected stretch, contain, or cover)")
        end

        decoded = inputs.map do |path|
          raise IOError.new("Input image not found: #{path}") unless File.file?(path)
          raw = File.open(path, "rb", &.getb_to_end)
          img = NativeImage.decode_rgba(raw)
          raise ParseError.new("Failed to decode raster image: #{path}") unless img
          img
        end

        max_w = decoded.max_of(&.width)
        max_h = decoded.max_of(&.height)
        cell_w = options.tile_width || max_w
        cell_h = options.tile_height || max_h
        raise ValidationError.new("Tile dimensions must be positive") if cell_w <= 0 || cell_h <= 0

        tiles = decoded.map do |img|
          fit_tile(img, cell_w, cell_h, fit_mode, options.filter, options.bg_rgb)
        end

        render_tiles = tiles
        effective_cols = options.auto_cols? ? auto_columns(tiles.size) : options.cols
        glb_reports_cache = Hash(String, Inspector::Report).new
        resolved_title, render_labels, has_labels = resolve_glb_headers(
          tiles.size,
          options,
          glb_reports_cache
        )
        diff_reports : Array(ImgDiff::Report)? = nil
        all_failures = [] of String
        label_failed = Array(Bool).new(tiles.size, false)

        if options.diff_mode?
          raise ValidationError.new("facet montage --diff requires paired before/after inputs (even count >= 2)") unless tiles.size >= 2 && tiles.size.even?
          expanded_tiles = [] of NativeImage::DecodedRGBA
          expanded_labels = [] of String
          expanded_failed = [] of Bool
          reports = [] of ImgDiff::Report

          pair_idx = 0
          i = 0
          while i < tiles.size
            b_img = tiles[i]
            a_img = tiles[i + 1]
            b_lbl = render_labels[i]? || "BEFORE"
            a_lbl = render_labels[i + 1]? || "AFTER"

            rep, heat_img = ImgDiff.compare_rgba(
              b_img,
              a_img,
              inputs[i],
              inputs[i + 1],
              options.diff_options,
              generate_heatmap: true
            )
            reports << rep
            unless rep.passed?
              rep.failures.each { |f| all_failures << "pair #{pair_idx + 1} (#{b_lbl} -> #{a_lbl}): #{f}" }
            end

            diff_lbl = "DIFF | SSIM #{"%.3f" % rep.ssim} | FG #{"%.3f" % rep.fg_ssim} | CHG #{"%.1f" % rep.fg_changed_percent}%"
            diff_lbl = "FAIL | #{diff_lbl}" unless rep.passed?

            expanded_tiles << b_img
            expanded_tiles << a_img
            expanded_tiles << (heat_img || a_img)

            expanded_labels << b_lbl
            expanded_labels << a_lbl
            expanded_labels << diff_lbl

            expanded_failed << false
            expanded_failed << false
            expanded_failed << !rep.passed?

            pair_idx += 1
            i += 2
          end

          render_tiles = expanded_tiles
          effective_cols = 3
          render_labels = expanded_labels
          label_failed = expanded_failed
          diff_reports = reports
          has_labels = true
        end

        cols = ::Math.min(effective_cols, render_tiles.size)
        rows = (render_tiles.size + cols - 1) // cols
        pad = options.padding

        title_h = ((t = resolved_title) && !t.empty?) ? 42 : 0
        label_h = has_labels ? 26 : 0

        canvas_w = pad + cols * (cell_w + pad)
        canvas_h = title_h + pad + rows * (label_h + cell_h + pad)
        buf = Bytes.new(canvas_w.to_i64 * canvas_h.to_i64 * 4_i64)

        fill_rect(buf, canvas_w, 0, 0, canvas_w, canvas_h, options.bg_rgb[0], options.bg_rgb[1], options.bg_rgb[2], 255_u8)

        if title_h > 0 && (t_str = resolved_title)
          title_bar_col = all_failures.empty? ? {60_u8, 90_u8, 120_u8} : {180_u8, 52_u8, 56_u8}
          fill_rect(buf, canvas_w, 0, 0, canvas_w, title_h, 16_u8, 20_u8, 26_u8, 255_u8)
          fill_rect(buf, canvas_w, 0, title_h - 2, canvas_w, 2, title_bar_col[0], title_bar_col[1], title_bar_col[2], 255_u8)
          title_margin = 14
          title_avail_w = canvas_w - title_margin * 2
          t_scale, t_lines = layout_text(t_str, title_avail_w, preferred_scale: 2, max_lines: 2)
          if t_scale == 2 && t_lines.size == 1
            draw_text(buf, canvas_w, canvas_h, t_lines[0], title_margin, 12, 2, 235_u8, 240_u8, 246_u8, max_x: canvas_w - title_margin)
          elsif t_lines.size == 1
            draw_text(buf, canvas_w, canvas_h, t_lines[0], title_margin, 16, 1, 235_u8, 240_u8, 246_u8, max_x: canvas_w - title_margin)
          elsif t_lines.size >= 2
            draw_text(buf, canvas_w, canvas_h, t_lines[0], title_margin, 10, 1, 235_u8, 240_u8, 246_u8, max_x: canvas_w - title_margin)
            draw_text(buf, canvas_w, canvas_h, t_lines[1], title_margin, 22, 1, 235_u8, 240_u8, 246_u8, max_x: canvas_w - title_margin)
          end
        end

        render_tiles.each_with_index do |tile, idx|
          r = idx // cols
          c = idx % cols
          x0 = pad + c * (cell_w + pad)
          y_cell = title_h + pad + r * (label_h + cell_h + pad)

          if has_labels
            lbl = render_labels[idx]? || ""
            is_fail_lbl = label_failed[idx]? || false
            bar_r, bar_g, bar_b = is_fail_lbl ? {110_u8, 28_u8, 32_u8} : {30_u8, 36_u8, 44_u8}
            fill_rect(buf, canvas_w, x0, y_cell, cell_w, label_h, bar_r, bar_g, bar_b, 255_u8)
            unless lbl.empty?
              margin = cell_w < 96 ? 4 : 8
              avail_w = cell_w - margin * 2
              l_scale, l_lines = layout_text(lbl, avail_w, preferred_scale: 2, max_lines: 2)
              clip_x = x0 + cell_w - margin
              if l_scale == 2 && l_lines.size == 1
                draw_text(buf, canvas_w, canvas_h, l_lines[0], x0 + margin, y_cell + 6, 2, 210_u8, 224_u8, 236_u8, max_x: clip_x)
              elsif l_lines.size == 1
                draw_text(buf, canvas_w, canvas_h, l_lines[0], x0 + margin, y_cell + 9, 1, 210_u8, 224_u8, 236_u8, max_x: clip_x)
              elsif l_lines.size >= 2
                draw_text(buf, canvas_w, canvas_h, l_lines[0], x0 + margin, y_cell + 4, 1, 210_u8, 224_u8, 236_u8, max_x: clip_x)
                draw_text(buf, canvas_w, canvas_h, l_lines[1], x0 + margin, y_cell + 15, 1, 210_u8, 224_u8, 236_u8, max_x: clip_x)
              end
            end
          end

          blit_tile(buf, canvas_w, tile, x0, y_cell + label_h)
        end

        canvas_img = NativeImage::DecodedRGBA.new(buf, canvas_w, canvas_h)
        out_ext = File.extname(output_path).downcase
        encoded = case out_ext
                  when ".jpg", ".jpeg"
                    NativeImage.encode_jpeg(canvas_img, quality: options.quality)
                  when ".webp"
                    NativeImage.encode_webp(canvas_img, quality: options.quality, lossless: false) ||
                      raise ValidationError.new("WebP encoding requires libwebp support")
                  else
                    NativeImage.encode_png(canvas_img)
                  end

        dir = File.dirname(output_path)
        FileUtils.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
        File.write(output_path, encoded)

        MontageReport.new(
          output: output_path,
          width: canvas_w,
          height: canvas_h,
          tiles: render_tiles.size,
          cols: cols,
          rows: rows,
          bytes: encoded.size.to_i64,
          passed: all_failures.empty?,
          diffs: diff_reports,
          failures: all_failures,
          resolved_labels: has_labels ? render_labels : nil,
          resolved_title: resolved_title
        )
      end

      private def self.resolve_glb_headers(
        tile_count : Int32,
        options : MontageOptions,
        cache : Hash(String, Inspector::Report),
      ) : {String?, Array(String), Bool}
        glbs = options.label_from_glbs
        if glbs.empty?
          return {options.title, options.labels, !options.labels.empty?}
        end

        inspect_glb = ->(path : String) do
          abs = File.expand_path(path)
          cache[abs]? || begin
            rep = Facet.inspect(path)
            cache[abs] = rep
            rep
          end
        end

        resolved_title = options.title
        if t = resolved_title
          if t.includes?('{')
            resolved_title = expand_glb_template(t, glbs[0], inspect_glb.call(glbs[0]), nil)
          end
        end

        resolved_labels = Array(String).new(tile_count) do |idx|
          glb_path = assign_glb_for_tile(idx, tile_count, glbs, options.diff_mode?)
          base_lbl = options.labels[idx]?
          if gp = glb_path
            rep = inspect_glb.call(gp)
            if tmpl = options.label_template
              expand_glb_template(tmpl, gp, rep, base_lbl)
            elsif (bl = base_lbl) && bl.includes?('{')
              expand_glb_template(bl, gp, rep, nil)
            elsif bl = base_lbl
              "#{bl} | #{format_compact_count(rep.triangles)} TRIS | #{rep.draw_calls} DC | #{Format.bytes(rep.file_size)}"
            else
              stem = File.basename(gp, File.extname(gp))
              "#{stem} | #{format_compact_count(rep.triangles)} TRIS | #{rep.draw_calls} DC | #{Format.bytes(rep.file_size)}"
            end
          else
            base_lbl || ""
          end
        end

        has_labels = !options.labels.empty? || !glbs.empty?
        {resolved_title, resolved_labels, has_labels}
      end

      private def self.assign_glb_for_tile(
        tile_idx : Int32,
        tile_count : Int32,
        glbs : Array(String),
        diff_mode : Bool,
      ) : String?
        return glbs[tile_idx] if glbs.size == tile_count
        return glbs[0] if glbs.size == 1
        if glbs.size == 2 && (diff_mode || tile_count.even?)
          return glbs[tile_idx % 2]
        end
        glbs[tile_idx]?
      end

      private def self.expand_glb_template(
        template : String,
        glb_path : String,
        r : Inspector::Report,
        base_label : String?,
      ) : String
        file_name = File.basename(glb_path)
        stem = File.basename(glb_path, File.extname(glb_path))
        extents = if dims = r.dimensions
                    dims.map(&.round(2).to_s).join("x")
                  else
                    "0x0x0"
                  end

        replacements = {
          "{label}"      => base_label || stem,
          "{name}"       => stem,
          "{file}"       => file_name,
          "{tris}"       => format_compact_count(r.triangles),
          "{triangles}"  => r.triangles.to_s,
          "{verts}"      => format_compact_count(r.vertices),
          "{vertices}"   => r.vertices.to_s,
          "{dc}"         => r.draw_calls.to_s,
          "{draw_calls}" => r.draw_calls.to_s,
          "{size}"       => Format.bytes(r.file_size),
          "{bytes}"      => r.file_size.to_s,
          "{vram}"       => Format.bytes(r.byte_breakdown.total_estimated_vram_bytes),
          "{mats}"       => r.materials.to_s,
          "{materials}"  => r.materials.to_s,
          "{imgs}"       => r.images.to_s,
          "{images}"     => r.images.to_s,
          "{anims}"      => r.animations.to_s,
          "{animations}" => r.animations.to_s,
          "{extents}"    => extents,
          "{dims}"       => extents,
        }

        out = template
        replacements.each do |tok, val|
          out = out.gsub(tok, val)
        end
        out
      end

      private def self.format_compact_count(n : Int64) : String
        if n >= 1_000_000_i64
          "#{(n.to_f64 / 1_000_000.0).round(2)}M"
        elsif n >= 10_000_i64
          "#{(n.to_f64 / 1_000.0).round(1)}K"
        else
          n.to_s
        end
      end

      private def self.fill_rect(
        buf : Bytes,
        canvas_w : Int32,
        rx : Int32,
        ry : Int32,
        rw : Int32,
        rh : Int32,
        r : UInt8,
        g : UInt8,
        b : UInt8,
        a : UInt8,
      ) : Nil
        rh.times do |dy|
          row_base = (ry + dy).to_i64 * canvas_w.to_i64 * 4_i64
          rw.times do |dx|
            off = row_base + (rx + dx).to_i64 * 4_i64
            buf[off] = r
            buf[off + 1] = g
            buf[off + 2] = b
            buf[off + 3] = a
          end
        end
      end

      private def self.blit_tile(buf : Bytes, canvas_w : Int32, tile : NativeImage::DecodedRGBA, dst_x : Int32, dst_y : Int32) : Nil
        row_bytes = tile.width.to_i64 * 4_i64
        tile.height.times do |sy|
          src_off = sy.to_i64 * row_bytes
          dst_off = (dst_y + sy).to_i64 * canvas_w.to_i64 * 4_i64 + dst_x.to_i64 * 4_i64
          buf[dst_off, row_bytes].copy_from(tile.pixels[src_off, row_bytes])
        end
      end

      private def self.fit_tile(
        img : NativeImage::DecodedRGBA,
        cell_w : Int32,
        cell_h : Int32,
        fit_mode : String,
        filter : String,
        bg_rgb : {UInt8, UInt8, UInt8},
      ) : NativeImage::DecodedRGBA
        return img if img.width == cell_w && img.height == cell_h

        case fit_mode
        when "contain"
          scale = ::Math.min(cell_w.to_f64 / img.width.to_f64, cell_h.to_f64 / img.height.to_f64)
          sw = ::Math.max(1, ::Math.min(cell_w, (img.width.to_f64 * scale).round.to_i32))
          sh = ::Math.max(1, ::Math.min(cell_h, (img.height.to_f64 * scale).round.to_i32))
          resized = (sw == img.width && sh == img.height) ? img : NativeImage.resize_rgba(img, sw, sh, filter)
          out_buf = Bytes.new(cell_w.to_i64 * cell_h.to_i64 * 4_i64)
          fill_rect(out_buf, cell_w, 0, 0, cell_w, cell_h, bg_rgb[0], bg_rgb[1], bg_rgb[2], 255_u8)
          ox = (cell_w - sw) // 2
          oy = (cell_h - sh) // 2
          blit_tile(out_buf, cell_w, resized, ox, oy)
          NativeImage::DecodedRGBA.new(out_buf, cell_w, cell_h)
        when "cover"
          scale = ::Math.max(cell_w.to_f64 / img.width.to_f64, cell_h.to_f64 / img.height.to_f64)
          sw = ::Math.max(cell_w, (img.width.to_f64 * scale).round.to_i32)
          sh = ::Math.max(cell_h, (img.height.to_f64 * scale).round.to_i32)
          resized = (sw == img.width && sh == img.height) ? img : NativeImage.resize_rgba(img, sw, sh, filter)
          cx = (sw - cell_w) // 2
          cy = (sh - cell_h) // 2
          out_buf = Bytes.new(cell_w.to_i64 * cell_h.to_i64 * 4_i64)
          dst_row_bytes = cell_w.to_i64 * 4_i64
          src_row_bytes = sw.to_i64 * 4_i64
          cell_h.times do |dy|
            src_off = (cy + dy).to_i64 * src_row_bytes + cx.to_i64 * 4_i64
            dst_off = dy.to_i64 * dst_row_bytes
            out_buf[dst_off, dst_row_bytes].copy_from(resized.pixels[src_off, dst_row_bytes])
          end
          NativeImage::DecodedRGBA.new(out_buf, cell_w, cell_h)
        else
          NativeImage.resize_rgba(img, cell_w, cell_h, filter)
        end
      end

      private def self.truncate_with_ellipsis(text : String, max_chars : Int32) : String
        return text if text.size <= max_chars
        return text[0, max_chars] if max_chars <= 3
        "#{text[0, max_chars - 3]}..."
      end

      private def self.draw_text(
        buf : Bytes,
        canvas_w : Int32,
        canvas_h : Int32,
        text : String,
        start_x : Int32,
        start_y : Int32,
        scale : Int32,
        r : UInt8,
        g : UInt8,
        b : UInt8,
        max_x : Int32 = canvas_w,
      ) : Nil
        cx = start_x
        limit_x = ::Math.min(canvas_w, max_x)
        text.upcase.each_char do |ch|
          break if cx + 5 * scale > limit_x
          glyph = FONT_5X7[ch]? || FONT_5X7[' ']
          glyph.each_with_index do |bits, row|
            5.times do |col|
              next if (bits & (1 << (4 - col))) == 0
              py = start_y + row * scale
              px = cx + col * scale
              scale.times do |sy|
                y = py + sy
                next if y < 0 || y >= canvas_h
                scale.times do |sx|
                  x = px + sx
                  next if x < 0 || x >= limit_x
                  off = (y.to_i64 * canvas_w.to_i64 + x.to_i64) * 4_i64
                  buf[off] = r
                  buf[off + 1] = g
                  buf[off + 2] = b
                  buf[off + 3] = 255_u8
                end
              end
            end
          end
          cx += 6 * scale
        end
      end
    end
  end
end
