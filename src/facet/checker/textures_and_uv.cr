module Facet
  module Checker
    private def self.validate_texture_content(doc : Document, config : CheckConfig, issues : Array(Issue)) : Nil
      root = doc.root
      images = root.images || [] of Schema::Image
      return if images.empty?

      textures = root.textures || [] of Schema::Texture
      materials = root.materials || [] of Schema::Material

      roles_by_image = Hash(Int32, Set(Symbol)).new { |h, k| h[k] = Set(Symbol).new }
      add_tex_role = ->(tex_idx : Int32?, role : Symbol) do
        return unless ti = tex_idx
        return if ti < 0 || ti >= textures.size
        tex = textures[ti]
        img_idx = tex.source
        if img_idx.nil? && (exts = tex.extensions)
          exts.each_value do |ext_val|
            if src = ext_val.as_h?.try(&.["source"]?.try(&.as_i?))
              img_idx = src
              break
            end
          end
        end
        return unless ii = img_idx
        roles_by_image[ii] << role if ii >= 0 && ii < images.size
      end

      materials.each do |mat|
        if pbr = mat.pbr_metallic_roughness
          add_tex_role.call(pbr.base_color_texture.try(&.index), :base_color)
          add_tex_role.call(pbr.metallic_roughness_texture.try(&.index), :orm)
        end
        add_tex_role.call(mat.normal_texture.try(&.index), :normal)
        add_tex_role.call(mat.occlusion_texture.try(&.index), :orm)
        add_tex_role.call(mat.emissive_texture.try(&.index), :emissive)
      end

      images.each_with_index do |img, idx|
        bytes = doc.image_bytes(idx, strict: false)
        next if bytes.nil? || bytes.empty?

        info = ImageInfo.inspect(bytes, fallback_mime: img.mime_type)
        next if info.mime_type == "image/ktx2"

        decoded = NativeImage.decode_rgba(bytes)
        next unless decoded

        w = decoded.width
        h = decoded.height
        pixels = decoded.pixels
        stride = ::Math.max(w, h) > 1024 ? 2 : 1

        sample_count = 0_i64
        all_black = true
        sum_r = 0.0
        sum_g = 0.0
        sum_b = 0.0
        sum_r2 = 0.0
        sum_g2 = 0.0
        sum_b2 = 0.0
        sum_nz = 0.0
        sum_nlen = 0.0

        roles = roles_by_image[idx]
        is_normal = roles.includes?(:normal)
        is_base = roles.includes?(:base_color)
        is_orm = roles.includes?(:orm)

        y = 0
        while y < h
          row_off = y * w * 4
          x = 0
          while x < w
            off = row_off + x * 4
            rb = pixels[off]
            gb = pixels[off + 1]
            bb = pixels[off + 2]
            all_black = false if rb != 0_u8 || gb != 0_u8 || bb != 0_u8

            r = rb.to_f64 / 255.0
            g = gb.to_f64 / 255.0
            b = bb.to_f64 / 255.0
            sum_r += r
            sum_g += g
            sum_b += b
            sum_r2 += r * r
            sum_g2 += g * g
            sum_b2 += b * b

            if is_normal
              nx = (rb.to_f64 / 127.5) - 1.0
              ny = (gb.to_f64 / 127.5) - 1.0
              nz = (bb.to_f64 / 127.5) - 1.0
              sum_nz += nz
              sum_nlen += ::Math.sqrt(nx * nx + ny * ny + nz * nz)
            end

            sample_count += 1
            x += stride
          end
          y += stride
        end
        next if sample_count <= 0

        inv_n = 1.0 / sample_count.to_f64
        var_r = ::Math.max(0.0, sum_r2 * inv_n - (sum_r * inv_n) ** 2)
        var_g = ::Math.max(0.0, sum_g2 * inv_n - (sum_g * inv_n) ** 2)
        var_b = ::Math.max(0.0, sum_b2 * inv_n - (sum_b * inv_n) ** 2)
        max_std = ::Math.max(::Math.sqrt(var_r), ::Math.max(::Math.sqrt(var_g), ::Math.sqrt(var_b)))

        img_path = "images[#{idx}]"
        img_label = img.name || img.uri || img_path

        if config.check_textures?
          if all_black && (is_base || is_normal || (roles.empty? && w > 32 && h > 32))
            issues << Issue.new(
              "error",
              "TEXTURE_ALL_BLACK",
              img_path,
              "Texture '#{img_label}' (#{w}x#{h}) is completely black (RGB=0,0,0)"
            )
          elsif w > 32 && h > 32 && !is_normal && (is_base || is_orm || roles.empty?)
            if max_std < config.min_texture_std
              issues << Issue.new(
                "warning",
                "TEXTURE_FLAT",
                img_path,
                "Texture '#{img_label}' (#{w}x#{h}) is nearly uniform (max channel std=#{max_std.round(5)} < #{config.min_texture_std})"
              )
            end
          end
        end

        if is_normal && (config.check_textures? || config.check_normal_maps?)
          mean_nz = sum_nz * inv_n
          mean_nlen = sum_nlen * inv_n
          if mean_nz < 0.5
            issues << Issue.new(
              "error",
              "NORMAL_MAP_INVALID_Z",
              img_path,
              "Normal map '#{img_label}' (#{w}x#{h}) has invalid mean tangent Z=#{mean_nz.round(3)} (< 0.5; expected tangent-space Z+)"
            )
          end
          if mean_nlen < 0.75 || mean_nlen > 1.25
            issues << Issue.new(
              "warning",
              "NORMAL_MAP_UNNORMALIZED",
              img_path,
              "Normal map '#{img_label}' (#{w}x#{h}) has unnormalized vector length mean=#{mean_nlen.round(3)}"
            )
          end
        end
      end
    end

    private def self.validate_uv_hygiene(doc : Document, config : CheckConfig, issues : Array(Issue)) : Nil
      root = doc.root
      meshes = root.meshes || [] of Schema::Mesh
      materials = root.materials || [] of Schema::Material
      grid_n = 256
      cov = config.min_uv_utilization.nil? ? nil : Slice(UInt8).new(grid_n * grid_n, 0_u8)
      any_uv_prim = false

      meshes.each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          uv_acc = prim.attributes["TEXCOORD_0"]?
          next unless uv_acc
          uv_view = doc.accessor_view(uv_acc)
          next unless uv_view && uv_view.count > 0

          if config.check_uv_bounds?
            oob = 0
            uv_view.count.times do |vi|
              uv = uv_view.read_vec2(vi)
              if !uv.x.finite? || !uv.y.finite? || uv.x < -0.01 || uv.x > 1.01 || uv.y < -0.01 || uv.y > 1.01
                oob += 1
              end
            end
            if oob > 0
              issues << Issue.new(
                "warning",
                "UV_OUT_OF_RANGE",
                "meshes[#{m_idx}].primitives[#{p_idx}].attributes.TEXCOORD_0",
                "#{oob} UV coordinate(s) lie outside normalized [0, 1] range"
              )
            end
          end

          if cov_grid = cov
            is_textured = if mat_idx = prim.material
                            mat_idx >= 0 && mat_idx < materials.size && material_uses_textures?(materials[mat_idx])
                          else
                            false
                          end
            if is_textured && (prim.mode.nil? || prim.mode == 4)
              any_uv_prim = true
              idx_view = prim.indices.try { |id| doc.accessor_view(id) }
              tri_count = idx_view ? (idx_view.count // 3) : (uv_view.count // 3)
              tri_count.times do |ti|
                if iv = idx_view
                  i0 = iv.read_index(ti * 3).to_i32
                  i1 = iv.read_index(ti * 3 + 1).to_i32
                  i2 = iv.read_index(ti * 3 + 2).to_i32
                else
                  i0, i1, i2 = ti * 3, ti * 3 + 1, ti * 3 + 2
                end
                next if i0 >= uv_view.count || i1 >= uv_view.count || i2 >= uv_view.count
                u0 = uv_view.read_vec2(i0)
                u1 = uv_view.read_vec2(i1)
                u2 = uv_view.read_vec2(i2)
                rasterize_uv_tri(cov_grid, grid_n, u0, u1, u2)
              end
            end
          end
        end
      end

      if (min_util = config.min_uv_utilization) && (cov_grid = cov) && any_uv_prim
        filled = 0
        cov_grid.each { |v| filled += 1 if v != 0_u8 }
        util = filled.to_f64 / (grid_n * grid_n).to_f64
        if util < min_util
          issues << Issue.new(
            "error",
            "ASSERT_UV_UTILIZATION",
            "uv",
            "Textured UV atlas coverage #{(util * 100.0).round(2)}% is below required minimum #{(min_util * 100.0).round(2)}%"
          )
        end
      end
    end

    private def self.rasterize_uv_tri(grid : Slice(UInt8), n : Int32, a : Math::Vec2, b : Math::Vec2, c : Math::Vec2) : Nil
      scale = (n - 1).to_f64
      ax, ay = a.x * scale, a.y * scale
      bx, by = b.x * scale, b.y * scale
      cx, cy = c.x * scale, c.y * scale

      area = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
      return if area.abs < 1e-8

      min_x = ::Math.max(0, ::Math.min(ax, ::Math.min(bx, cx)).floor.to_i32)
      max_x = ::Math.min(n - 1, ::Math.max(ax, ::Math.max(bx, cx)).ceil.to_i32)
      min_y = ::Math.max(0, ::Math.min(ay, ::Math.min(by, cy)).floor.to_i32)
      max_y = ::Math.min(n - 1, ::Math.max(ay, ::Math.max(by, cy)).ceil.to_i32)
      return if min_x > max_x || min_y > max_y

      inv_area = 1.0 / area
      (min_y..max_y).each do |y|
        py = y.to_f64 + 0.5
        (min_x..max_x).each do |x|
          px = x.to_f64 + 0.5
          w0 = ((bx - px) * (cy - py) - (cx - px) * (by - py)) * inv_area
          w1 = ((cx - px) * (ay - py) - (ax - px) * (cy - py)) * inv_area
          w2 = 1.0 - w0 - w1
          if w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4
            grid[y * n + x] = 1_u8
          end
        end
      end
    end

    private def self.validate_degenerate_triangles(doc : Document, issues : Array(Issue)) : Nil
      meshes = doc.root.meshes || [] of Schema::Mesh
      meshes.each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          next unless prim.mode.nil? || prim.mode == 4
          pos_acc = prim.attributes["POSITION"]?
          next unless pos_acc
          pos_view = doc.accessor_view(pos_acc)
          next unless pos_view && pos_view.count > 0

          idx_view = prim.indices.try { |id| doc.accessor_view(id) }
          tri_count = idx_view ? (idx_view.count // 3) : (pos_view.count // 3)
          deg_count = 0
          tri_count.times do |ti|
            if iv = idx_view
              i0 = iv.read_index(ti * 3).to_i32
              i1 = iv.read_index(ti * 3 + 1).to_i32
              i2 = iv.read_index(ti * 3 + 2).to_i32
            else
              i0, i1, i2 = ti * 3, ti * 3 + 1, ti * 3 + 2
            end
            if i0 == i1 || i1 == i2 || i0 == i2 || i0 >= pos_view.count || i1 >= pos_view.count || i2 >= pos_view.count
              deg_count += 1
              next
            end
            p0 = pos_view.read_vec3(i0)
            p1 = pos_view.read_vec3(i1)
            p2 = pos_view.read_vec3(i2)
            if (p1 - p0).cross(p2 - p0).length < 1e-12
              deg_count += 1
            end
          end

          if deg_count > 0
            issues << Issue.new(
              "warning",
              "DEGENERATE_TRIANGLES",
              "meshes[#{m_idx}].primitives[#{p_idx}]",
              "#{deg_count} degenerate (zero-area or repeated-index) triangle(s) detected"
            )
          end
        end
      end
    end

    private def self.material_uses_textures?(mat : Schema::Material) : Bool
      if pbr = mat.pbr_metallic_roughness
        return true if !pbr.base_color_texture.nil? || !pbr.metallic_roughness_texture.nil?
      end
      return true if !mat.normal_texture.nil? || !mat.occlusion_texture.nil? || !mat.emissive_texture.nil?
      if ext = mat.extensions
        set = Set(Int32).new
        Transforms::GraphRefs.collect_material_extension_textures(ext, set, Int32::MAX)
        return !set.empty?
      end
      false
    end
  end
end
