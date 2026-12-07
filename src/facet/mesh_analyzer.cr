require "file_utils"
require "json"

module Facet
  module MeshAnalyzer
    struct MaterialUvMetrics
      include JSON::Serializable

      getter material_index : Int32?
      getter material_name : String
      getter? textured : Bool
      getter texture_size : Int32
      getter triangles : Int64
      getter coverage_fraction : Float64
      getter overlap_fraction : Float64
      getter max_tri_uv_area : Float64
      getter texel_density_min : Float64
      getter texel_density_median : Float64
      getter texel_density_max : Float64
      getter texel_density_mean : Float64

      def initialize(
        @material_index : Int32?,
        @material_name : String,
        @textured : Bool,
        @texture_size : Int32,
        @triangles : Int64,
        @coverage_fraction : Float64,
        @overlap_fraction : Float64,
        @max_tri_uv_area : Float64,
        @texel_density_min : Float64,
        @texel_density_median : Float64,
        @texel_density_max : Float64,
        @texel_density_mean : Float64,
      )
      end
    end

    struct MeshMetrics
      include JSON::Serializable

      getter uv_coverage_fraction : Float64
      getter max_uv_overlap_fraction : Float64
      getter max_tri_uv_area : Float64
      getter texel_density_min : Float64
      getter texel_density_median : Float64
      getter texel_density_max : Float64
      getter texel_density_mean : Float64
      getter non_manifold_edges : Int64
      getter boundary_edges : Int64
      getter acmr_16 : Float64
      getter materials : Array(MaterialUvMetrics)

      def initialize(
        @uv_coverage_fraction : Float64,
        @max_uv_overlap_fraction : Float64,
        @max_tri_uv_area : Float64,
        @texel_density_min : Float64,
        @texel_density_median : Float64,
        @texel_density_max : Float64,
        @texel_density_mean : Float64,
        @non_manifold_edges : Int64,
        @boundary_edges : Int64,
        @acmr_16 : Float64,
        @materials : Array(MaterialUvMetrics),
      )
      end
    end

    struct UvPlotOptions
      getter size : Int32
      getter material : String?
      getter? all_materials : Bool
      getter? wireframe : Bool
      getter? show_overlaps : Bool
      getter quality : Int32

      def initialize(
        @size : Int32 = 1024,
        @material : String? = nil,
        @all_materials : Bool = false,
        @wireframe : Bool = true,
        @show_overlaps : Bool = true,
        @quality : Int32 = 90,
      )
      end
    end

    struct UvPlotReport
      include JSON::Serializable

      getter output : String
      getter material : String
      getter width : Int32
      getter height : Int32
      getter triangles : Int64
      getter coverage_fraction : Float64
      getter overlap_fraction : Float64
      getter max_tri_uv_area : Float64
      getter texel_density_median : Float64
      getter bytes : Int64

      def initialize(
        @output : String,
        @material : String,
        @width : Int32,
        @height : Int32,
        @triangles : Int64,
        @coverage_fraction : Float64,
        @overlap_fraction : Float64,
        @max_tri_uv_area : Float64,
        @texel_density_median : Float64,
        @bytes : Int64,
      )
      end
    end

    private record VertKey, x : Int64, y : Int64, z : Int64 do
      include Comparable(VertKey)

      def <=>(other : VertKey) : Int32
        cmp = x <=> other.x
        return cmp unless cmp == 0
        cmp = y <=> other.y
        return cmp unless cmp == 0
        z <=> other.z
      end
    end

    private record EdgeKey, a : VertKey, b : VertKey

    private class MaterialBucket
      property mat_idx : Int32?
      property name : String
      property textured : Bool
      property tex_size : Int32
      property grid : Slice(UInt16)
      property triangles : Int64 = 0_i64
      property max_tri_uv_area : Float64 = 0.0
      property tds : Array(Float64) = [] of Float64
      property weighted_td_num : Float64 = 0.0
      property weighted_td_den : Float64 = 0.0

      def initialize(@mat_idx : Int32?, @name : String, @textured : Bool, @tex_size : Int32, grid_n : Int32)
        @grid = Slice(UInt16).new(grid_n.to_i64 * grid_n.to_i64, 0_u16)
      end
    end

    def self.analyze(doc : Document, grid_size : Int32 = 512) : MeshMetrics
      raise ValidationError.new("grid_size must be positive") if grid_size <= 0
      root = doc.root
      meshes = root.meshes || [] of Schema::Mesh
      materials = root.materials || [] of Schema::Material

      mesh_mats = first_mesh_world_matrices(root, meshes.size)
      mat_tex_info = resolve_material_tex_info(doc)

      buckets = Hash(Int32?, MaterialBucket).new
      non_manifold_edges = 0_i64
      boundary_edges = 0_i64
      total_cache_misses = 0_i64
      total_acmr_tris = 0_i64

      meshes.each_with_index do |mesh, m_idx|
        world_mat = mesh_mats[m_idx]? || Math::Mat4.identity

        mesh.primitives.each do |prim|
          next unless prim.mode.nil? || prim.mode == 4
          pos_acc = prim.attributes["POSITION"]?
          pos_view = pos_acc ? doc.accessor_view(pos_acc) : nil
          uv_acc = prim.attributes["TEXCOORD_0"]?
          uv_view = uv_acc ? doc.accessor_view(uv_acc) : nil
          idx_view = prim.indices.try { |id| doc.accessor_view(id) }

          vert_count = pos_view ? pos_view.count : (uv_view ? uv_view.count : 0)
          tri_count = idx_view ? (idx_view.count // 3) : (vert_count // 3)
          next if tri_count <= 0

          if pos_view && pos_view.count > 0
            nm, bnd = count_topology_edges(pos_view, idx_view, tri_count)
            non_manifold_edges += nm
            boundary_edges += bnd
          end

          if iv = idx_view
            misses = simulate_fifo_cache(iv, tri_count, 16)
            total_cache_misses += misses
            total_acmr_tris += tri_count
          elsif pos_view
            total_cache_misses += tri_count.to_i64 * 3_i64
            total_acmr_tris += tri_count
          end

          next unless uv_view && uv_view.count > 0

          mat_idx = prim.material
          bucket = buckets[mat_idx]?
          unless bucket
            mat_name = if mi = mat_idx
                         (mi >= 0 && mi < materials.size) ? (materials[mi].name || "material_#{mi}") : "material_#{mi}"
                       else
                         "(default)"
                       end
            textured, tex_res = if mi = mat_idx
                                  mat_tex_info[mi]? || {false, 1024}
                                else
                                  {false, 1024}
                                end
            bucket = MaterialBucket.new(mat_idx, mat_name, textured, tex_res, grid_size)
            buckets[mat_idx] = bucket
          end

          bucket.triangles += tri_count.to_i64
          tex_res_f = bucket.tex_size.to_f64

          tri_count.times do |ti|
            i0, i1, i2 = read_tri_indices(idx_view, ti)
            next if i0 >= uv_view.count || i1 >= uv_view.count || i2 >= uv_view.count

            u0 = uv_view.read_vec2(i0)
            u1 = uv_view.read_vec2(i1)
            u2 = uv_view.read_vec2(i2)
            next unless u0.x.finite? && u0.y.finite? && u1.x.finite? && u1.y.finite? && u2.x.finite? && u2.y.finite?

            uv_area = 0.5 * ((u1.x - u0.x) * (u2.y - u0.y) - (u2.x - u0.x) * (u1.y - u0.y)).abs
            bucket.max_tri_uv_area = uv_area if uv_area > bucket.max_tri_uv_area

            rasterize_uv_triangle(bucket.grid, grid_size, u0, u1, u2)

            if pos_view && i0 < pos_view.count && i1 < pos_view.count && i2 < pos_view.count
              p0 = world_mat.transform_point(pos_view.read_vec3(i0))
              p1 = world_mat.transform_point(pos_view.read_vec3(i1))
              p2 = world_mat.transform_point(pos_view.read_vec3(i2))
              area_3d = 0.5 * (p1 - p0).cross(p2 - p0).length
              if area_3d > 1e-10 && uv_area > 1e-12
                td = ::Math.sqrt((uv_area * tex_res_f * tex_res_f) / area_3d)
                if td.finite?
                  bucket.tds << td
                  bucket.weighted_td_num += td * area_3d
                  bucket.weighted_td_den += area_3d
                end
              end
            end
          end
        end
      end

      sorted_buckets = buckets.values.sort_by { |b| b.mat_idx || -1 }
      mat_metrics = sorted_buckets.map do |b|
        covered, overlapped = grid_stats(b.grid)
        cov_frac = covered.to_f64 / (grid_size.to_f64 * grid_size.to_f64)
        ov_frac = covered > 0 ? (overlapped.to_f64 / covered.to_f64) : 0.0
        td_min, td_med, td_max, td_mean = summarize_tds(b.tds, b.weighted_td_num, b.weighted_td_den)

        MaterialUvMetrics.new(
          material_index: b.mat_idx,
          material_name: b.name,
          textured: b.textured,
          texture_size: b.tex_size,
          triangles: b.triangles,
          coverage_fraction: round_n(cov_frac, 4),
          overlap_fraction: round_n(ov_frac, 4),
          max_tri_uv_area: round_n(b.max_tri_uv_area, 6),
          texel_density_min: round_n(td_min, 2),
          texel_density_median: round_n(td_med, 2),
          texel_density_max: round_n(td_max, 2),
          texel_density_mean: round_n(td_mean, 2)
        )
      end

      target_mats = mat_metrics.select(&.textured?)
      target_mats = mat_metrics if target_mats.empty?

      uv_cov = target_mats.empty? ? 0.0 : target_mats.max_of(&.coverage_fraction)
      max_ov = target_mats.empty? ? 0.0 : target_mats.max_of(&.overlap_fraction)
      max_area = mat_metrics.empty? ? 0.0 : mat_metrics.max_of(&.max_tri_uv_area)

      target_tds = [] of Float64
      w_num = 0.0
      w_den = 0.0
      target_ids = Set(Int32?).new(target_mats.map(&.material_index))
      sorted_buckets.each do |b|
        next unless target_ids.includes?(b.mat_idx)
        target_tds.concat(b.tds)
        w_num += b.weighted_td_num
        w_den += b.weighted_td_den
      end
      g_min, g_med, g_max, g_mean = summarize_tds(target_tds, w_num, w_den)
      acmr = total_acmr_tris > 0 ? (total_cache_misses.to_f64 / total_acmr_tris.to_f64) : 0.0

      MeshMetrics.new(
        uv_coverage_fraction: round_n(uv_cov, 4),
        max_uv_overlap_fraction: round_n(max_ov, 4),
        max_tri_uv_area: round_n(max_area, 6),
        texel_density_min: round_n(g_min, 2),
        texel_density_median: round_n(g_med, 2),
        texel_density_max: round_n(g_max, 2),
        texel_density_mean: round_n(g_mean, 2),
        non_manifold_edges: non_manifold_edges,
        boundary_edges: boundary_edges,
        acmr_16: round_n(acmr, 3),
        materials: mat_metrics
      )
    end

    def self.plot_uv(doc : Document, output_path : String, options : UvPlotOptions = UvPlotOptions.new) : UvPlotReport
      size = options.size
      raise ValidationError.new("--size must be between 64 and 8192") if size < 64 || size > 8192

      root = doc.root
      meshes = root.meshes || [] of Schema::Mesh
      materials = root.materials || [] of Schema::Material
      mesh_mats = first_mesh_world_matrices(root, meshes.size)
      mat_tex_info = resolve_material_tex_info(doc)

      target_label, selected_prims = select_uv_plot_primitives(doc, meshes, materials, mat_tex_info, options)
      grid = Slice(UInt16).new(size.to_i64 * size.to_i64, 0_u16)
      edges_u0 = [] of Math::Vec2
      edges_u1 = [] of Math::Vec2
      edges_u2 = [] of Math::Vec2

      total_tris = 0_i64
      max_tri_uv_area = 0.0
      tds = [] of Float64

      selected_prims.each do |(m_idx, prim)|
        uv_acc = prim.attributes["TEXCOORD_0"]?
        next unless uv_acc
        uv_view = doc.accessor_view(uv_acc)
        next unless uv_view && uv_view.count > 0

        pos_view = prim.attributes["POSITION"]?.try { |id| doc.accessor_view(id) }
        idx_view = prim.indices.try { |id| doc.accessor_view(id) }
        tri_count = idx_view ? (idx_view.count // 3) : (uv_view.count // 3)
        next if tri_count <= 0

        total_tris += tri_count.to_i64
        world_mat = mesh_mats[m_idx]? || Math::Mat4.identity
        tex_res_f = if mi = prim.material
                      (mat_tex_info[mi]?.try { |t| t[1] } || 1024).to_f64
                    else
                      1024.0
                    end

        tri_count.times do |ti|
          i0, i1, i2 = read_tri_indices(idx_view, ti)
          next if i0 >= uv_view.count || i1 >= uv_view.count || i2 >= uv_view.count
          u0 = uv_view.read_vec2(i0)
          u1 = uv_view.read_vec2(i1)
          u2 = uv_view.read_vec2(i2)
          next unless u0.x.finite? && u0.y.finite? && u1.x.finite? && u1.y.finite? && u2.x.finite? && u2.y.finite?

          uv_area = 0.5 * ((u1.x - u0.x) * (u2.y - u0.y) - (u2.x - u0.x) * (u1.y - u0.y)).abs
          max_tri_uv_area = uv_area if uv_area > max_tri_uv_area
          rasterize_uv_triangle(grid, size, u0, u1, u2)

          if options.wireframe?
            edges_u0 << u0
            edges_u1 << u1
            edges_u2 << u2
          end

          if pos_view && i0 < pos_view.count && i1 < pos_view.count && i2 < pos_view.count
            p0 = world_mat.transform_point(pos_view.read_vec3(i0))
            p1 = world_mat.transform_point(pos_view.read_vec3(i1))
            p2 = world_mat.transform_point(pos_view.read_vec3(i2))
            area_3d = 0.5 * (p1 - p0).cross(p2 - p0).length
            if area_3d > 1e-10 && uv_area > 1e-12
              td = ::Math.sqrt((uv_area * tex_res_f * tex_res_f) / area_3d)
              tds << td if td.finite?
            end
          end
        end
      end

      covered, overlapped = grid_stats(grid)
      cov_frac = covered.to_f64 / (size.to_f64 * size.to_f64)
      ov_frac = covered > 0 ? (overlapped.to_f64 / covered.to_f64) : 0.0
      _, td_med, _, _ = summarize_tds(tds, 0.0, 0.0)

      buf = Bytes.new(size.to_i64 * size.to_i64 * 4_i64)
      step = ::Math.max(1, size // 8)
      size.times do |y|
        row_grid = y.to_i64 * size.to_i64
        size.times do |x|
          cnt = grid[row_grid + x]
          off = (row_grid + x) * 4_i64
          if cnt == 0_u16
            is_grid = (x % step == 0) || (y % step == 0)
            r, g, b = is_grid ? {30_u8, 38_u8, 48_u8} : {18_u8, 22_u8, 28_u8}
            buf[off] = r
            buf[off + 1] = g
            buf[off + 2] = b
          elsif cnt == 1_u16 || !options.show_overlaps?
            buf[off] = 48_u8
            buf[off + 1] = 96_u8
            buf[off + 2] = 138_u8
          else
            buf[off] = 235_u8
            buf[off + 1] = 48_u8
            buf[off + 2] = 86_u8
          end
          buf[off + 3] = 255_u8
        end
      end

      if options.wireframe?
        scale = (size - 1).to_f64
        edges_u0.size.times do |i|
          a = edges_u0[i]
          b = edges_u1[i]
          c = edges_u2[i]
          ax, ay = (a.x * scale).round.to_i32, (a.y * scale).round.to_i32
          bx, by = (b.x * scale).round.to_i32, (b.y * scale).round.to_i32
          cx, cy = (c.x * scale).round.to_i32, (c.y * scale).round.to_i32
          draw_wire_line(buf, grid, size, ax, ay, bx, by, options.show_overlaps?)
          draw_wire_line(buf, grid, size, bx, by, cx, cy, options.show_overlaps?)
          draw_wire_line(buf, grid, size, cx, cy, ax, ay, options.show_overlaps?)
        end
      end

      img = NativeImage::DecodedRGBA.new(buf, size, size)
      ext = File.extname(output_path).downcase
      encoded = case ext
                when ".jpg", ".jpeg"
                  NativeImage.encode_jpeg(img, quality: options.quality)
                when ".webp"
                  NativeImage.encode_webp(img, quality: options.quality, lossless: false) ||
                    raise ValidationError.new("WebP encoding requires libwebp support")
                else
                  NativeImage.encode_png(img)
                end

      dir = File.dirname(output_path)
      FileUtils.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
      File.write(output_path, encoded)

      UvPlotReport.new(
        output: output_path,
        material: target_label,
        width: size,
        height: size,
        triangles: total_tris,
        coverage_fraction: round_n(cov_frac, 4),
        overlap_fraction: round_n(ov_frac, 4),
        max_tri_uv_area: round_n(max_tri_uv_area, 6),
        texel_density_median: round_n(td_med, 2),
        bytes: encoded.size.to_i64
      )
    end

    private def self.select_uv_plot_primitives(
      doc : Document,
      meshes : Array(Schema::Mesh),
      materials : Array(Schema::Material),
      mat_tex_info : Hash(Int32, {Bool, Int32}),
      options : UvPlotOptions,
    ) : {String, Array({Int32, Schema::Primitive})}
      prims_with_uv = [] of {Int32, Schema::Primitive, Int64}
      meshes.each_with_index do |mesh, m_idx|
        mesh.primitives.each do |prim|
          next unless prim.mode.nil? || prim.mode == 4
          uv_acc = prim.attributes["TEXCOORD_0"]?
          next unless uv_acc
          uv_view = doc.accessor_view(uv_acc)
          next unless uv_view && uv_view.count > 0
          idx_view = prim.indices.try { |id| doc.accessor_view(id) }
          t_cnt = (idx_view ? (idx_view.count // 3) : (uv_view.count // 3)).to_i64
          next if t_cnt <= 0
          prims_with_uv << {m_idx, prim, t_cnt}
        end
      end
      raise ValidationError.new("Model contains no triangle primitives with TEXCOORD_0 UVs") if prims_with_uv.empty?

      if options.all_materials?
        return {"(all)", prims_with_uv.map { |m_idx, prim, _| {m_idx, prim} }}
      end

      if filt = options.material
        if idx_val = filt.to_i32?
          matched = prims_with_uv.select { |_, prim, _| prim.material == idx_val }
          raise ValidationError.new("No UV primitives use material index #{idx_val}") if matched.empty?
          m_name = (idx_val >= 0 && idx_val < materials.size) ? (materials[idx_val].name || "material_#{idx_val}") : "material_#{idx_val}"
          return {m_name, matched.map { |m_idx, prim, _| {m_idx, prim} }}
        end

        needle = filt.downcase
        matched = prims_with_uv.select do |_, prim, _|
          if mi = prim.material
            if mi >= 0 && mi < materials.size
              (materials[mi].name || "material_#{mi}").downcase.includes?(needle)
            else
              false
            end
          else
            false
          end
        end
        raise ValidationError.new("No UV primitives matched material '#{filt}'") if matched.empty?
        first_mi = matched[0][1].material
        lbl = if first_mi && first_mi >= 0 && first_mi < materials.size
                materials[first_mi].name || filt
              else
                filt
              end
        return {lbl, matched.map { |m_idx, prim, _| {m_idx, prim} }}
      end

      # Auto-pick textured material with the highest triangle count (fallback to any UV material)
      tri_by_mat = Hash(Int32?, Int64).new(0_i64)
      prims_with_uv.each { |_, prim, t_cnt| tri_by_mat[prim.material] += t_cnt }

      textured_keys = tri_by_mat.keys.select { |mi| mi && (mat_tex_info[mi]?.try { |t| t[0] } || false) }
      pool = textured_keys.empty? ? tri_by_mat.keys : textured_keys
      best_mi = pool.max_by { |mi| tri_by_mat[mi] }

      best_lbl = if bi = best_mi
                   (bi >= 0 && bi < materials.size) ? (materials[bi].name || "material_#{bi}") : "material_#{bi}"
                 else
                   "(default)"
                 end
      matched_best = prims_with_uv.select { |_, prim, _| prim.material == best_mi }.map { |m_idx, prim, _| {m_idx, prim} }
      {best_lbl, matched_best}
    end

    private def self.read_tri_indices(idx_view : AccessorView?, ti : Int32) : {Int32, Int32, Int32}
      if iv = idx_view
        {
          iv.read_index(ti * 3).to_i32,
          iv.read_index(ti * 3 + 1).to_i32,
          iv.read_index(ti * 3 + 2).to_i32,
        }
      else
        base = ti * 3
        {base, base + 1, base + 2}
      end
    end

    private def self.count_topology_edges(pos_view : AccessorView, idx_view : AccessorView?, tri_count : Int32) : {Int64, Int64}
      edge_counts = Hash(EdgeKey, Int32).new(0)
      n_verts = pos_view.count

      tri_count.times do |ti|
        i0, i1, i2 = read_tri_indices(idx_view, ti)
        next if i0 >= n_verts || i1 >= n_verts || i2 >= n_verts

        k0 = quantize_pos(pos_view.read_vec3(i0))
        k1 = quantize_pos(pos_view.read_vec3(i1))
        k2 = quantize_pos(pos_view.read_vec3(i2))

        add_edge(edge_counts, k0, k1)
        add_edge(edge_counts, k1, k2)
        add_edge(edge_counts, k2, k0)
      end

      non_manifold = 0_i64
      boundary = 0_i64
      edge_counts.each_value do |cnt|
        if cnt > 2
          non_manifold += 1_i64
        elsif cnt == 1
          boundary += 1_i64
        end
      end
      {non_manifold, boundary}
    end

    private def self.quantize_pos(v : Math::Vec3) : VertKey
      VertKey.new(
        (v.x.finite? ? (v.x * 10000.0).round.to_i64 : 0_i64),
        (v.y.finite? ? (v.y * 10000.0).round.to_i64 : 0_i64),
        (v.z.finite? ? (v.z * 10000.0).round.to_i64 : 0_i64)
      )
    end

    private def self.add_edge(counts : Hash(EdgeKey, Int32), a : VertKey, b : VertKey) : Nil
      cmp = a <=> b
      return if cmp == 0
      key = cmp < 0 ? EdgeKey.new(a, b) : EdgeKey.new(b, a)
      counts[key] += 1
    end

    private def self.simulate_fifo_cache(idx_view : AccessorView, tri_count : Int32, cache_size : Int32) : Int64
      cache = Slice(Int32).new(cache_size, -1)
      cursor = 0
      misses = 0_i64

      (tri_count * 3).times do |i|
        v = idx_view.read_index(i).to_i32
        hit = false
        cache_size.times do |ci|
          if cache[ci] == v
            hit = true
            break
          end
        end
        unless hit
          misses += 1_i64
          cache[cursor] = v
          cursor += 1
          cursor = 0 if cursor >= cache_size
        end
      end

      misses
    end

    # Top-left scanline rasterization sampled at pixel centers (px + 0.5, py + 0.5)
    # so clean adjacent triangles along a shared UV edge never double-count pixels.
    private def self.rasterize_uv_triangle(grid : Slice(UInt16), n : Int32, u0 : Math::Vec2, u1 : Math::Vec2, u2 : Math::Vec2) : Nil
      scale = n.to_f64
      ax, ay = u0.x * scale, u0.y * scale
      bx, by = u1.x * scale, u1.y * scale
      cx, cy = u2.x * scale, u2.y * scale

      area2 = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
      return if area2.abs < 1e-6

      if area2 < 0.0
        bx, cx = cx, bx
        by, cy = cy, by
      end

      min_x = ::Math.max(0, ::Math.min(ax, ::Math.min(bx, cx)).floor.to_i32)
      max_x = ::Math.min(n - 1, ::Math.max(ax, ::Math.max(bx, cx)).ceil.to_i32)
      min_y = ::Math.max(0, ::Math.min(ay, ::Math.min(by, cy)).floor.to_i32)
      max_y = ::Math.min(n - 1, ::Math.max(ay, ::Math.max(by, cy)).ceil.to_i32)
      return if min_x > max_x || min_y > max_y

      dx01, dy01 = bx - ax, by - ay
      dx12, dy12 = cx - bx, cy - by
      dx20, dy20 = ax - cx, ay - cy

      tl01 = (dy01 < 0.0) || (dy01 == 0.0 && dx01 > 0.0)
      tl12 = (dy12 < 0.0) || (dy12 == 0.0 && dx12 > 0.0)
      tl20 = (dy20 < 0.0) || (dy20 == 0.0 && dx20 > 0.0)

      eps = 1e-9
      (min_y..max_y).each do |py|
        fy = py.to_f64 + 0.5
        row_off = py.to_i64 * n.to_i64
        (min_x..max_x).each do |px|
          fx = px.to_f64 + 0.5
          e01 = dx01 * (fy - ay) - dy01 * (fx - ax)
          next unless e01 > eps || (e01.abs <= eps && tl01)
          e12 = dx12 * (fy - by) - dy12 * (fx - bx)
          next unless e12 > eps || (e12.abs <= eps && tl12)
          e20 = dx20 * (fy - cy) - dy20 * (fx - cx)
          next unless e20 > eps || (e20.abs <= eps && tl20)

          cell = row_off + px.to_i64
          cur = grid[cell]
          grid[cell] = cur < UInt16::MAX ? (cur + 1_u16) : UInt16::MAX
        end
      end
    end

    private def self.draw_wire_line(
      buf : Bytes,
      grid : Slice(UInt16),
      n : Int32,
      x0 : Int32,
      y0 : Int32,
      x1 : Int32,
      y1 : Int32,
      show_overlaps : Bool,
    ) : Nil
      dx = (x1 - x0).abs
      sx = x0 < x1 ? 1 : -1
      dy = -(y1 - y0).abs
      sy = y0 < y1 ? 1 : -1
      err = dx + dy
      cx, cy = x0, y0

      max_steps = dx - dy + 2
      max_steps.times do
        if cx >= 0 && cx < n && cy >= 0 && cy < n
          g_idx = cy.to_i64 * n.to_i64 + cx.to_i64
          off = g_idx * 4_i64
          over = show_overlaps && grid[g_idx] >= 2_u16
          if over
            buf[off] = 255_u8
            buf[off + 1] = 115_u8
            buf[off + 2] = 125_u8
          else
            buf[off] = 168_u8
            buf[off + 1] = 214_u8
            buf[off + 2] = 245_u8
          end
          buf[off + 3] = 255_u8
        end
        break if cx == x1 && cy == y1
        e2 = 2 * err
        if e2 >= dy
          err += dy
          cx += sx
        end
        if e2 <= dx
          err += dx
          cy += sy
        end
      end
    end

    private def self.grid_stats(grid : Slice(UInt16)) : {Int64, Int64}
      covered = 0_i64
      overlapped = 0_i64
      grid.each do |v|
        if v > 0_u16
          covered += 1_i64
          overlapped += 1_i64 if v > 1_u16
        end
      end
      {covered, overlapped}
    end

    private def self.summarize_tds(tds : Array(Float64), weighted_num : Float64, weighted_den : Float64) : {Float64, Float64, Float64, Float64}
      return {0.0, 0.0, 0.0, 0.0} if tds.empty?
      sorted = tds.sort
      n = sorted.size
      med = n.odd? ? sorted[n // 2] : 0.5 * (sorted[n // 2 - 1] + sorted[n // 2])
      mean = weighted_den > 1e-12 ? (weighted_num / weighted_den) : (sorted.sum / n.to_f64)
      {sorted[0], med, sorted[n - 1], mean}
    end

    private def self.resolve_material_tex_info(doc : Document) : Hash(Int32, {Bool, Int32})
      root = doc.root
      materials = root.materials || [] of Schema::Material
      textures = root.textures || [] of Schema::Texture
      images = root.images || [] of Schema::Image

      img_res = Hash(Int32, Int32).new
      images.each_with_index do |img, ii|
        if bytes = doc.image_bytes(ii, strict: false)
          info = ImageInfo.inspect(bytes, fallback_mime: img.mime_type)
          if (w = info.width) && (h = info.height) && w > 0 && h > 0
            img_res[ii] = ::Math.sqrt(w.to_f64 * h.to_f64).round.to_i32
          end
        end
      end

      tex_to_res = ->(tex_idx : Int32?) : Int32? do
        return nil unless ti = tex_idx
        return nil if ti < 0 || ti >= textures.size
        tex = textures[ti]
        ii = tex.source
        if ii.nil? && (exts = tex.extensions)
          exts.each_value do |ext_val|
            if src = ext_val.as_h?.try(&.["source"]?.try(&.as_i?))
              ii = src
              break
            end
          end
        end
        ii ? img_res[ii]? : nil
      end

      res = Hash(Int32, {Bool, Int32}).new
      materials.each_with_index do |mat, mi|
        textured = false
        tex_size = 1024
        candidates = [] of Int32?
        if pbr = mat.pbr_metallic_roughness
          candidates << pbr.base_color_texture.try(&.index)
          candidates << pbr.metallic_roughness_texture.try(&.index)
        end
        candidates << mat.normal_texture.try(&.index)
        candidates << mat.occlusion_texture.try(&.index)
        candidates << mat.emissive_texture.try(&.index)

        candidates.each do |c_ti|
          next unless c_ti
          textured = true
          if r = tex_to_res.call(c_ti)
            tex_size = r
            break
          end
        end

        res[mi] = {textured, tex_size}
      end
      res
    end

    def self.mesh_world_matrices(root : Schema::Root, mesh_count : Int32) : Array(Array(Math::Mat4))
      result = Array(Array(Math::Mat4)).new(mesh_count) { [] of Math::Mat4 }
      nodes = root.nodes || [] of Schema::Node
      return result if nodes.empty?

      scenes = root.scenes || [] of Schema::Scene
      root_nodes = if !scenes.empty?
                     s_idx = root.scene || 0
                     scene = (s_idx >= 0 && s_idx < scenes.size) ? scenes[s_idx] : scenes[0]
                     scene.nodes || [] of Int32
                   else
                     (0...nodes.size).to_a
                   end

      stack = Set(Int32).new
      root_nodes.each do |ni|
        walk_all_mesh_mats(nodes, ni, Math::Mat4.identity, stack, result)
      end
      result
    end

    private def self.walk_all_mesh_mats(
      nodes : Array(Schema::Node),
      node_idx : Int32,
      parent_mat : Math::Mat4,
      stack : Set(Int32),
      result : Array(Array(Math::Mat4)),
    ) : Nil
      return if node_idx < 0 || node_idx >= nodes.size
      return if stack.includes?(node_idx)

      stack << node_idx
      node = nodes[node_idx]
      world_mat = parent_mat * node_local_matrix(node)

      if m_idx = node.mesh
        if m_idx >= 0 && m_idx < result.size
          result[m_idx] << world_mat
        end
      end

      if children = node.children
        children.each { |child| walk_all_mesh_mats(nodes, child, world_mat, stack, result) }
      end
      stack.delete(node_idx)
    end

    private def self.first_mesh_world_matrices(root : Schema::Root, mesh_count : Int32) : Array(Math::Mat4?)
      result = Array(Math::Mat4?).new(mesh_count, nil)
      nodes = root.nodes || [] of Schema::Node
      return result if nodes.empty?

      scenes = root.scenes || [] of Schema::Scene
      root_nodes = if !scenes.empty?
                     s_idx = root.scene || 0
                     scene = (s_idx >= 0 && s_idx < scenes.size) ? scenes[s_idx] : scenes[0]
                     scene.nodes || [] of Int32
                   else
                     (0...nodes.size).to_a
                   end

      stack = Set(Int32).new
      root_nodes.each do |ni|
        walk_mesh_mats(nodes, ni, Math::Mat4.identity, stack, result)
      end
      result
    end

    private def self.walk_mesh_mats(
      nodes : Array(Schema::Node),
      node_idx : Int32,
      parent_mat : Math::Mat4,
      stack : Set(Int32),
      result : Array(Math::Mat4?),
    ) : Nil
      return if node_idx < 0 || node_idx >= nodes.size
      return if stack.includes?(node_idx)

      stack << node_idx
      node = nodes[node_idx]
      world_mat = parent_mat * node_local_matrix(node)

      if m_idx = node.mesh
        if m_idx >= 0 && m_idx < result.size && result[m_idx].nil?
          result[m_idx] = world_mat
        end
      end

      if children = node.children
        children.each { |child| walk_mesh_mats(nodes, child, world_mat, stack, result) }
      end
      stack.delete(node_idx)
    end

    private def self.node_local_matrix(node : Schema::Node) : Math::Mat4
      if mat = node.matrix
        if mat.size == 16
          return Math::Mat4.from_array(mat)
        end
      end

      t = if tr = node.translation
            tr.size >= 3 ? Math::Vec3.new(tr[0], tr[1], tr[2]) : Math::Vec3.new
          else
            Math::Vec3.new
          end
      r = if rot = node.rotation
            rot.size >= 4 ? Math::Quat.new(rot[0], rot[1], rot[2], rot[3]) : Math::Quat.identity
          else
            Math::Quat.identity
          end
      s = if sc = node.scale
            sc.size >= 3 ? Math::Vec3.new(sc[0], sc[1], sc[2]) : Math::Vec3.new(1.0, 1.0, 1.0)
          else
            Math::Vec3.new(1.0, 1.0, 1.0)
          end
      Math::Mat4.from_trs(t, r, s)
    end

    private def self.round_n(val : Float64, digits : Int32) : Float64
      return 0.0 unless val.finite?
      scale = 10.0 ** digits
      (val * scale).round / scale
    end
  end
end
