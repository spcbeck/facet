module Facet
  module Transforms
    module TexOps
      SWIZZLE_PRESETS = {
        "orm-to-unity"  => "b,r,0,1-g",
        "unity-to-orm"  => "g,1-a,r,1",
        "orm-to-unreal" => "r,g,b,1",
        "orm-to-arm"    => "r,g,b,1",
        "orm-to-mra"    => "b,g,r,1",
        "mra-to-orm"    => "b,g,r,1",
      }

      enum ChannelSrcKind
        ChanR
        ChanG
        ChanB
        ChanA
        ConstZero
        ConstOne
        InvR
        InvG
        InvB
        InvA
      end

      def self.validate_swizzle!(spec : String) : StaticArray(ChannelSrcKind, 4)
        normalized = spec.strip.downcase
        resolved = SWIZZLE_PRESETS[normalized]? || normalized

        tokens = if resolved.includes?(',')
                   resolved.split(',').map(&.strip)
                 elsif resolved.size == 4
                   resolved.chars.map(&.to_s)
                 else
                   raise ValidationError.new("Invalid --swizzle spec '#{spec}' (expected preset, 4 comma tokens like 'b,r,0,1-g', or 4 chars like 'bgra')")
                 end

        if tokens.size != 4
          raise ValidationError.new("Invalid --swizzle spec '#{spec}' (must specify exactly 4 output channels)")
        end

        out_kinds = StaticArray(ChannelSrcKind, 4).new(ChannelSrcKind::ConstOne)
        4.times do |i|
          out_kinds[i] = case tokens[i]
                         when "r"         then ChannelSrcKind::ChanR
                         when "g"         then ChannelSrcKind::ChanG
                         when "b"         then ChannelSrcKind::ChanB
                         when "a"         then ChannelSrcKind::ChanA
                         when "0"         then ChannelSrcKind::ConstZero
                         when "1", "255"  then ChannelSrcKind::ConstOne
                         when "1-r", "!r" then ChannelSrcKind::InvR
                         when "1-g", "!g" then ChannelSrcKind::InvG
                         when "1-b", "!b" then ChannelSrcKind::InvB
                         when "1-a", "!a" then ChannelSrcKind::InvA
                         else
                           raise ValidationError.new("Invalid channel token '#{tokens[i]}' in --swizzle spec '#{spec}'")
                         end
        end
        out_kinds
      end

      def self.dilate_rgba(img : NativeImage::DecodedRGBA, radius : Int32) : NativeImage::DecodedRGBA
        return img if radius <= 0
        w = img.width
        h = img.height
        return img if w <= 0 || h <= 0

        n_pix = w * h
        cur = Bytes.new(img.pixels.size)
        cur.copy_from(img.pixels)

        has_alpha_cutout = false
        n_pix.times do |i|
          if cur[i * 4 + 3] < 255_u8
            has_alpha_cutout = true
            break
          end
        end

        valid = Slice(UInt8).new(n_pix, 0_u8)
        n_pix.times do |i|
          off = i * 4
          is_v = if has_alpha_cutout
                   cur[off + 3] > 0_u8
                 else
                   cur[off] > 0_u8 || cur[off + 1] > 0_u8 || cur[off + 2] > 0_u8
                 end
          valid[i] = 1_u8 if is_v
        end

        nxt = Bytes.new(cur.size)
        nxt_valid = Slice(UInt8).new(n_pix, 0_u8)

        radius.times do
          nxt.copy_from(cur)
          nxt_valid.copy_from(valid)
          changed = false

          h.times do |y|
            y_min = ::Math.max(0, y - 1)
            y_max = ::Math.min(h - 1, y + 1)
            w.times do |x|
              idx = y * w + x
              next if valid[idx] != 0_u8

              x_min = ::Math.max(0, x - 1)
              x_max = ::Math.min(w - 1, x + 1)
              sr = 0
              sg = 0
              sb = 0
              cnt = 0

              (y_min..y_max).each do |ny|
                row_i = ny * w
                (x_min..x_max).each do |nx|
                  ni = row_i + nx
                  next if valid[ni] == 0_u8
                  noff = ni * 4
                  sr += cur[noff].to_i32
                  sg += cur[noff + 1].to_i32
                  sb += cur[noff + 2].to_i32
                  cnt += 1
                end
              end

              if cnt > 0
                off = idx * 4
                nxt[off] = (sr // cnt).clamp(0, 255).to_u8
                nxt[off + 1] = (sg // cnt).clamp(0, 255).to_u8
                nxt[off + 2] = (sb // cnt).clamp(0, 255).to_u8
                nxt[off + 3] = 255_u8
                nxt_valid[idx] = 1_u8
                changed = true
              end
            end
          end

          cur.copy_from(nxt)
          valid.copy_from(nxt_valid)
          break unless changed
        end

        NativeImage::DecodedRGBA.new(cur, w, h)
      end

      def self.flip_normal_y(img : NativeImage::DecodedRGBA) : NativeImage::DecodedRGBA
        dst = Bytes.new(img.pixels.size)
        dst.copy_from(img.pixels)
        n_pix = img.width * img.height
        n_pix.times do |i|
          g_off = i * 4 + 1
          dst[g_off] = (255_i32 - dst[g_off].to_i32).to_u8
        end
        NativeImage::DecodedRGBA.new(dst, img.width, img.height)
      end

      def self.height_to_normal(img : NativeImage::DecodedRGBA, strength : Float64 = 2.0) : NativeImage::DecodedRGBA
        w = img.width
        h = img.height
        raise ValidationError.new("--normal-strength must be positive (got #{strength})") if strength <= 0.0 || !strength.finite?

        n_pix = w * h
        luma = Slice(Float64).new(n_pix)
        px = img.pixels
        n_pix.times do |i|
          off = i * 4
          luma[i] = (0.2126 * px[off].to_f64 + 0.7152 * px[off + 1].to_f64 + 0.0722 * px[off + 2].to_f64) / 255.0
        end

        dst = Bytes.new(px.size)
        h.times do |y|
          ym1 = y > 0 ? y - 1 : 0
          yp1 = y < h - 1 ? y + 1 : h - 1
          w.times do |x|
            xm1 = x > 0 ? x - 1 : 0
            xp1 = x < w - 1 ? x + 1 : w - 1

            tl = luma[ym1 * w + xm1]
            tc = luma[ym1 * w + x]
            tr = luma[ym1 * w + xp1]
            ml = luma[y * w + xm1]
            mr = luma[y * w + xp1]
            bl = luma[yp1 * w + xm1]
            bc = luma[yp1 * w + x]
            br = luma[yp1 * w + xp1]

            # 3x3 Scharr gradient
            dx = (3.0 * (tr - tl) + 10.0 * (mr - ml) + 3.0 * (br - bl)) / 32.0
            dy = (3.0 * (bl - tl) + 10.0 * (bc - tc) + 3.0 * (br - tr)) / 32.0

            # Image Y points down, while OpenGL normal Y points up.
            nx = -dx * strength
            ny = dy * strength
            nz = 1.0
            inv_len = 1.0 / ::Math.sqrt(nx * nx + ny * ny + nz * nz)

            off = (y * w + x) * 4
            dst[off] = ((nx * inv_len * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
            dst[off + 1] = ((ny * inv_len * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
            dst[off + 2] = ((nz * inv_len * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
            dst[off + 3] = 255_u8
          end
        end

        NativeImage::DecodedRGBA.new(dst, w, h)
      end

      def self.swizzle(img : NativeImage::DecodedRGBA, spec : String) : NativeImage::DecodedRGBA
        mapping = validate_swizzle!(spec)
        px = img.pixels
        dst = Bytes.new(px.size)
        n_pix = img.width * img.height

        n_pix.times do |i|
          off = i * 4
          r = px[off]
          g = px[off + 1]
          b = px[off + 2]
          a = px[off + 3]

          4.times do |c|
            dst[off + c] = case mapping[c]
                           when ChannelSrcKind::ChanR     then r
                           when ChannelSrcKind::ChanG     then g
                           when ChannelSrcKind::ChanB     then b
                           when ChannelSrcKind::ChanA     then a
                           when ChannelSrcKind::ConstZero then 0_u8
                           when ChannelSrcKind::ConstOne  then 255_u8
                           when ChannelSrcKind::InvR      then (255_u8 - r)
                           when ChannelSrcKind::InvG      then (255_u8 - g)
                           when ChannelSrcKind::InvB      then (255_u8 - b)
                           when ChannelSrcKind::InvA      then (255_u8 - a)
                           else                                255_u8
                           end
          end
        end

        NativeImage::DecodedRGBA.new(dst, img.width, img.height)
      end
    end
  end
end
