module Facet
  module Transforms
    module Bake
      # Per-texel UV G-buffer sample produced by conservative rasterization.
      struct GEntry
        getter tri_id : Int32
        getter b0 : Float32
        getter b1 : Float32
        getter b2 : Float32
        getter cov : UInt8

        def initialize(
          @tri_id : Int32 = -1,
          @b0 : Float32 = 0.0_f32,
          @b1 : Float32 = 0.0_f32,
          @b2 : Float32 = 0.0_f32,
          @cov : UInt8 = 0_u8,
        )
        end
      end

      # Conservative UV triangle rasterizer and wavefront UV island margin bleed/dilation.
      module UvRasterizer
        # Coverage kinds: 0 = empty, 1 = conservative boundary touch, 2 = pixel-center interior hit.
        COV_EMPTY        = 0_u8
        COV_CONSERVATIVE = 1_u8
        COV_INTERIOR     = 2_u8

        def self.rasterize(
          triangles : Array(BakeTriangle),
          width : Int32,
          height : Int32,
          target_group : Int32? = nil,
        ) : {Slice(GEntry), Int64}
          n_pix = width * height
          gbuf = Slice(GEntry).new(n_pix) { GEntry.new }
          covered = 0_i64
          wf = width.to_f64
          hf = height.to_f64

          triangles.each do |tri|
            if tg = target_group
              next unless tri.material_group == tg
            end

            u0 = tri.u0
            u1 = tri.u1
            u2 = tri.u2
            next unless u0.x.finite? && u0.y.finite? && u1.x.finite? && u1.y.finite? && u2.x.finite? && u2.y.finite?

            ax = u0.x * wf
            ay = u0.y * hf
            bx = u1.x * wf
            by = u1.y * hf
            cx = u2.x * wf
            cy = u2.y * hf

            area2 = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
            next if area2.abs < 1e-9

            flipped = false
            if area2 < 0.0
              flipped = true
              area2 = -area2
              bx, cx = cx, bx
              by, cy = cy, by
            end

            tri_min_x = ::Math.min(ax, ::Math.min(bx, cx))
            tri_max_x = ::Math.max(ax, ::Math.max(bx, cx))
            tri_min_y = ::Math.min(ay, ::Math.min(by, cy))
            tri_max_y = ::Math.max(ay, ::Math.max(by, cy))

            next if tri_max_x < 0.0 || tri_min_x > wf || tri_max_y < 0.0 || tri_min_y > hf

            min_x = ::Math.max(0, tri_min_x.floor.to_i32)
            max_x = ::Math.min(width - 1, tri_max_x.floor.to_i32)
            min_y = ::Math.max(0, tri_min_y.floor.to_i32)
            max_y = ::Math.min(height - 1, tri_max_y.floor.to_i32)
            next if min_x > max_x || min_y > max_y

            dx01 = bx - ax
            dy01 = by - ay
            dx12 = cx - bx
            dy12 = cy - by
            dx20 = ax - cx
            dy20 = ay - cy

            inv_area = 1.0 / area2
            eps_center = -1e-6 * area2
            eps_e01 = -1e-6 * (dx01.abs + dy01.abs + 1.0)
            eps_e12 = -1e-6 * (dx12.abs + dy12.abs + 1.0)
            eps_e20 = -1e-6 * (dx20.abs + dy20.abs + 1.0)

            (min_y..max_y).each do |py|
              fy = py.to_f64 + 0.5
              py_f = py.to_f64
              next if tri_max_y < py_f - 1e-6 || tri_min_y > py_f + 1.0 + 1e-6

              row_off = py * width
              (min_x..max_x).each do |px|
                px_f = px.to_f64
                next if tri_max_x < px_f - 1e-6 || tri_min_x > px_f + 1.0 + 1e-6

                cell = row_off + px
                existing_cov = gbuf[cell].cov
                next if existing_cov == COV_INTERIOR

                fx = px_f + 0.5
                e01_c = dx01 * (fy - ay) - dy01 * (fx - ax)
                e12_c = dx12 * (fy - by) - dy12 * (fx - bx)
                e20_c = dx20 * (fy - cy) - dy20 * (fx - cx)

                if e01_c >= eps_center && e12_c >= eps_center && e20_c >= eps_center
                  w0 = ::Math.max(0.0, e12_c * inv_area)
                  w1 = ::Math.max(0.0, e20_c * inv_area)
                  w2 = ::Math.max(0.0, e01_c * inv_area)
                  w_sum = w0 + w1 + w2
                  if w_sum > 1e-12
                    inv_s = 1.0 / w_sum
                    w0 *= inv_s
                    w1 *= inv_s
                    w2 *= inv_s
                  else
                    w0 = 1.0 / 3.0
                    w1 = 1.0 / 3.0
                    w2 = 1.0 / 3.0
                  end
                  w1, w2 = w2, w1 if flipped
                  covered += 1_i64 if existing_cov == COV_EMPTY
                  gbuf[cell] = GEntry.new(tri.tri_id, w0.to_f32, w1.to_f32, w2.to_f32, COV_INTERIOR)
                elsif existing_cov == COV_EMPTY
                  # Conservative pixel-box [px, px+1] x [py, py+1] overlap via 2D edge SAT
                  bx0 = (-dy01 >= 0.0) ? (px_f + 1.0) : px_f
                  by0 = (dx01 >= 0.0) ? (py_f + 1.0) : py_f
                  next if (dx01 * (by0 - ay) - dy01 * (bx0 - ax)) < eps_e01

                  bx1 = (-dy12 >= 0.0) ? (px_f + 1.0) : px_f
                  by1 = (dx12 >= 0.0) ? (py_f + 1.0) : py_f
                  next if (dx12 * (by1 - by) - dy12 * (bx1 - bx)) < eps_e12

                  bx2 = (-dy20 >= 0.0) ? (px_f + 1.0) : px_f
                  by2 = (dx20 >= 0.0) ? (py_f + 1.0) : py_f
                  next if (dx20 * (by2 - cy) - dy20 * (bx2 - cx)) < eps_e20

                  # Clamp raw barycentric weights so 3D surface evaluation stays on the triangle
                  w0 = ::Math.max(0.0, e12_c * inv_area)
                  w1 = ::Math.max(0.0, e20_c * inv_area)
                  w2 = ::Math.max(0.0, e01_c * inv_area)
                  w_sum = w0 + w1 + w2
                  if w_sum > 1e-12
                    inv_s = 1.0 / w_sum
                    w0 *= inv_s
                    w1 *= inv_s
                    w2 *= inv_s
                  else
                    w0 = 1.0 / 3.0
                    w1 = 1.0 / 3.0
                    w2 = 1.0 / 3.0
                  end
                  w1, w2 = w2, w1 if flipped
                  covered += 1_i64
                  gbuf[cell] = GEntry.new(tri.tri_id, w0.to_f32, w1.to_f32, w2.to_f32, COV_CONSERVATIVE)
                end
              end
            end
          end

          {gbuf, covered}
        end

        private struct DilatePixel
          getter idx : Int32
          getter r : UInt8
          getter g : UInt8
          getter b : UInt8

          def initialize(@idx : Int32, @r : UInt8, @g : UInt8, @b : UInt8)
          end
        end

        # Wavefront BFS margin dilation from `gbuf` covered texels outward up to `radius` pixels.
        def self.dilate_with_mask(
          rgba : Bytes,
          gbuf : Slice(GEntry),
          width : Int32,
          height : Int32,
          radius : Int32,
          *,
          normalize_normals : Bool = false,
        ) : Int64
          return 0_i64 if radius <= 0 || width <= 0 || height <= 0

          n_pix = width * height
          state = Slice(UInt8).new(n_pix, 0_u8)
          queued = Slice(UInt8).new(n_pix, 0_u8)
          frontier = [] of Int32

          n_pix.times do |i|
            state[i] = 1_u8 if gbuf[i].cov != COV_EMPTY
          end

          h_m1 = height - 1
          w_m1 = width - 1

          height.times do |y|
            y_min = y > 0 ? y - 1 : 0
            y_max = y < h_m1 ? y + 1 : h_m1
            row = y * width
            width.times do |x|
              idx = row + x
              next if state[idx] != 0_u8
              x_min = x > 0 ? x - 1 : 0
              x_max = x < w_m1 ? x + 1 : w_m1
              has_seed = false
              ny = y_min
              while ny <= y_max && !has_seed
                nrow = ny * width
                nx = x_min
                while nx <= x_max
                  if state[nrow + nx] != 0_u8
                    has_seed = true
                    break
                  end
                  nx += 1
                end
                ny += 1
              end
              if has_seed
                queued[idx] = 1_u8
                frontier << idx
              end
            end
          end

          dilated = 0_i64
          updates = [] of DilatePixel
          next_frontier = [] of Int32

          radius.times do |step|
            break if frontier.empty?
            updates.clear

            frontier.each do |idx|
              y = idx // width
              x = idx % width
              y_min = y > 0 ? y - 1 : 0
              y_max = y < h_m1 ? y + 1 : h_m1
              x_min = x > 0 ? x - 1 : 0
              x_max = x < w_m1 ? x + 1 : w_m1

              sr = 0
              sg = 0
              sb = 0
              cnt = 0

              ny = y_min
              while ny <= y_max
                nrow = ny * width
                nx = x_min
                while nx <= x_max
                  ni = nrow + nx
                  if state[ni] != 0_u8
                    noff = ni * 4
                    sr += rgba[noff].to_i32
                    sg += rgba[noff + 1].to_i32
                    sb += rgba[noff + 2].to_i32
                    cnt += 1
                  end
                  nx += 1
                end
                ny += 1
              end

              next if cnt == 0
              if normalize_normals
                nx_f = (sr.to_f64 / cnt.to_f64) / 127.5 - 1.0
                ny_f = (sg.to_f64 / cnt.to_f64) / 127.5 - 1.0
                nz_f = (sb.to_f64 / cnt.to_f64) / 127.5 - 1.0
                len = ::Math.sqrt(nx_f * nx_f + ny_f * ny_f + nz_f * nz_f)
                if len > 1e-8
                  inv_l = 1.0 / len
                  r_u8 = ((nx_f * inv_l * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
                  g_u8 = ((ny_f * inv_l * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
                  b_u8 = ((nz_f * inv_l * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
                else
                  r_u8 = 128_u8
                  g_u8 = 128_u8
                  b_u8 = 255_u8
                end
              else
                r_u8 = (sr // cnt).clamp(0, 255).to_u8
                g_u8 = (sg // cnt).clamp(0, 255).to_u8
                b_u8 = (sb // cnt).clamp(0, 255).to_u8
              end
              updates << DilatePixel.new(idx, r_u8, g_u8, b_u8)
            end

            updates.each do |u|
              off = u.idx * 4
              rgba[off] = u.r
              rgba[off + 1] = u.g
              rgba[off + 2] = u.b
              rgba[off + 3] = 255_u8
              state[u.idx] = 1_u8
              dilated += 1_i64
            end

            break if step + 1 >= radius
            next_frontier.clear
            updates.each do |u|
              idx = u.idx
              y = idx // width
              x = idx % width
              y_min = y > 0 ? y - 1 : 0
              y_max = y < h_m1 ? y + 1 : h_m1
              x_min = x > 0 ? x - 1 : 0
              x_max = x < w_m1 ? x + 1 : w_m1
              ny = y_min
              while ny <= y_max
                nrow = ny * width
                nx = x_min
                while nx <= x_max
                  ni = nrow + nx
                  if state[ni] == 0_u8 && queued[ni] == 0_u8
                    queued[ni] = 1_u8
                    next_frontier << ni
                  end
                  nx += 1
                end
                ny += 1
              end
            end

            frontier, next_frontier = next_frontier, frontier
          end

          dilated
        end
      end
    end
  end
end
