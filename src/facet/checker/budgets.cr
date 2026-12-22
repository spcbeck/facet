module Facet
  module Checker
    private def self.validate_budgets(report : Inspector::Report?, config : CheckConfig, issues : Array(Issue)) : Nil
      return unless report

      if max_tris = config.max_triangles
        if report.triangles > max_tris
          issues << Issue.new("error", "BUDGET_MAX_TRIANGLES", "meshes", "Triangle count #{report.triangles} exceeds budget of #{max_tris}")
        end
      end

      if min_tris = config.min_triangles
        if report.triangles < min_tris
          issues << Issue.new("error", "BUDGET_MIN_TRIANGLES", "meshes", "Triangle count #{report.triangles} is below minimum of #{min_tris}")
        end
      end

      if max_dc = config.max_draw_calls
        if report.draw_calls > max_dc
          issues << Issue.new("error", "BUDGET_MAX_DRAW_CALLS", "scenes", "Draw call count #{report.draw_calls} exceeds budget of #{max_dc}")
        end
      end

      if max_bytes = config.max_file_size
        if report.file_size > max_bytes
          issues << Issue.new("error", "BUDGET_MAX_FILE_SIZE", "file", "File size #{report.file_size} bytes exceeds budget of #{max_bytes} bytes")
        end
      end

      if max_tex = config.max_texture_size
        report.image_summaries.each do |img|
          w = img.width
          h = img.height
          if (w && w > max_tex) || (h && h > max_tex)
            issues << Issue.new("error", "BUDGET_MAX_TEXTURE_SIZE", "images[#{img.index}]", "Image dimensions #{w}x#{h} exceed max texture size of #{max_tex}px")
          end
        end
      end

      if config.require_pow2?
        report.image_summaries.each do |img|
          if img.power_of_two == false
            issues << Issue.new("error", "BUDGET_REQUIRE_POW2", "images[#{img.index}]", "Image dimensions #{img.width}x#{img.height} are not power-of-two")
          end
        end
      end

      if max_splats = config.max_splats
        if report.splats > max_splats
          issues << Issue.new("error", "BUDGET_MAX_SPLATS", "meshes", "Gaussian splat count #{report.splats} exceeds budget of #{max_splats}")
        end
      end

      if config.forbid_uncompressed_splats? && report.splat_primitives > report.compressed_splat_primitives
        uncompressed = report.splat_primitives - report.compressed_splat_primitives
        issues << Issue.new("error", "BUDGET_UNCOMPRESSED_SPLATS", "meshes", "Found #{uncompressed} uncompressed Gaussian splat primitive(s) (require SPZ compression)")
      end

      if config.require_physics_collider? && report.physics_colliders == 0
        issues << Issue.new("error", "ASSERT_REQUIRE_PHYSICS_COLLIDER", "nodes", "Asset does not declare any KHR_physics_rigid_bodies collider or trigger")
      end
    end

    private def self.validate_pipeline_assertions(
      doc : Document,
      report : Inspector::Report?,
      config : CheckConfig,
      issues : Array(Issue),
    ) : Nil
      root = doc.root

      unless config.require_nodes.empty?
        node_names = Set(String).new
        (root.nodes || [] of Schema::Node).each do |node|
          if name = node.name
            node_names << name
          end
        end
        config.require_nodes.each do |req|
          unless node_names.includes?(req)
            issues << Issue.new("error", "ASSERT_REQUIRED_NODE", "nodes", "Missing required node '#{req}'")
          end
        end
      end

      unless config.require_animations.empty?
        anim_names = Set(String).new
        (root.animations || [] of Schema::Animation).each do |a|
          if name = a.name
            anim_names << name
          end
        end
        config.require_animations.each do |req|
          unless anim_names.includes?(req)
            issues << Issue.new("error", "ASSERT_REQUIRED_ANIMATION", "animations", "Missing required animation '#{req}'")
          end
        end
      end

      if config.require_normals? || !config.require_uvs.nil?
        materials = root.materials || [] of Schema::Material
        uv_mode = config.require_uvs
        (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
          mesh.primitives.each_with_index do |prim, p_idx|
            base = "meshes[#{m_idx}].primitives[#{p_idx}]"
            if config.require_normals? && !prim.attributes.has_key?("NORMAL")
              issues << Issue.new("error", "ASSERT_REQUIRE_NORMALS", "#{base}.attributes", "Primitive is missing required NORMAL attribute")
            end
            if uv_mode
              needs_uv = case uv_mode
                         when "all"
                           true
                         when "textured"
                           if mat_idx = prim.material
                             mat_idx >= 0 && mat_idx < materials.size && material_uses_textures?(materials[mat_idx])
                           else
                             false
                           end
                         else
                           raise ValidationError.new("Invalid --require-uvs mode '#{uv_mode}' (expected 'textured' or 'all')")
                         end
              if needs_uv && !prim.attributes.has_key?("TEXCOORD_0")
                issues << Issue.new("error", "ASSERT_REQUIRE_UVS", "#{base}.attributes", "Primitive is missing required TEXCOORD_0 attribute (mode=#{uv_mode})")
              end
            end
          end
        end
      end

      if target_len = config.target_length
        axis = config.length_axis
        if axis < 0 || axis > 2
          raise ValidationError.new("Invalid --length-axis #{axis} (expected 0/x, 1/y, or 2/z)")
        end
        dims = report.try(&.dimensions)
        if dims && dims.size >= 3
          actual = dims[axis]
          if (actual - target_len).abs > config.length_tol
            axis_label = {"X", "Y", "Z"}[axis]
            issues << Issue.new(
              "error",
              "ASSERT_TARGET_LENGTH",
              "bounds",
              "Model #{axis_label} extent #{actual.round(4)}m differs from target #{target_len}m (+-#{config.length_tol}m)"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_TARGET_LENGTH", "bounds", "Cannot verify target length: model has empty bounds")
        end
      end

      if expected_min_y = config.min_y
        bmin = report.try(&.bounds_min)
        if bmin && bmin.size >= 3
          if (bmin[1] - expected_min_y).abs > config.y_tol
            issues << Issue.new(
              "error",
              "ASSERT_MIN_Y",
              "bounds",
              "Model min Y #{bmin[1].round(4)}m differs from expected #{expected_min_y}m (+-#{config.y_tol}m)"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_MIN_Y", "bounds", "Cannot verify min Y: model has empty bounds")
        end
      end

      if expected_max_y = config.max_y
        bmax = report.try(&.bounds_max)
        if bmax && bmax.size >= 3
          if (bmax[1] - expected_max_y).abs > config.y_tol
            issues << Issue.new(
              "error",
              "ASSERT_MAX_Y",
              "bounds",
              "Model max Y #{bmax[1].round(4)}m differs from expected #{expected_max_y}m (+-#{config.y_tol}m)"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_MAX_Y", "bounds", "Cannot verify max Y: model has empty bounds")
        end
      end

      if (lo = config.min_y_min) && (hi = config.min_y_max) && lo > hi
        raise ValidationError.new("Invalid Y-bound range: --min-y-min (#{lo}) cannot exceed --min-y-max (#{hi})")
      end
      if (lo = config.max_y_min) && (hi = config.max_y_max) && lo > hi
        raise ValidationError.new("Invalid Y-bound range: --max-y-min (#{lo}) cannot exceed --max-y-max (#{hi})")
      end

      if min_y_min = config.min_y_min
        bmin = report.try(&.bounds_min)
        if bmin && bmin.size >= 3
          if bmin[1] < min_y_min
            issues << Issue.new(
              "error",
              "ASSERT_MIN_Y_MIN",
              "bounds",
              "Model min Y #{bmin[1].round(4)}m is below minimum #{min_y_min}m"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_MIN_Y_MIN", "bounds", "Cannot verify min Y minimum: model has empty bounds")
        end
      end

      if min_y_max = config.min_y_max
        bmin = report.try(&.bounds_min)
        if bmin && bmin.size >= 3
          if bmin[1] > min_y_max
            issues << Issue.new(
              "error",
              "ASSERT_MIN_Y_MAX",
              "bounds",
              "Model min Y #{bmin[1].round(4)}m exceeds maximum #{min_y_max}m"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_MIN_Y_MAX", "bounds", "Cannot verify min Y maximum: model has empty bounds")
        end
      end

      if max_y_min = config.max_y_min
        bmax = report.try(&.bounds_max)
        if bmax && bmax.size >= 3
          if bmax[1] < max_y_min
            issues << Issue.new(
              "error",
              "ASSERT_MAX_Y_MIN",
              "bounds",
              "Model max Y #{bmax[1].round(4)}m is below minimum #{max_y_min}m"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_MAX_Y_MIN", "bounds", "Cannot verify max Y minimum: model has empty bounds")
        end
      end

      if max_y_max = config.max_y_max
        bmax = report.try(&.bounds_max)
        if bmax && bmax.size >= 3
          if bmax[1] > max_y_max
            issues << Issue.new(
              "error",
              "ASSERT_MAX_Y_MAX",
              "bounds",
              "Model max Y #{bmax[1].round(4)}m exceeds maximum #{max_y_max}m"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_MAX_Y_MAX", "bounds", "Cannot verify max Y maximum: model has empty bounds")
        end
      end

      if tol_x = config.center_x_tol
        bmin = report.try(&.bounds_min)
        bmax = report.try(&.bounds_max)
        if bmin && bmax && bmin.size >= 3 && bmax.size >= 3
          cx = (bmin[0] + bmax[0]) * 0.5
          if cx.abs > tol_x
            issues << Issue.new(
              "error",
              "ASSERT_CENTER_X",
              "bounds",
              "Model X center #{cx.round(4)}m exceeds tolerance +-#{tol_x}m"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_CENTER_X", "bounds", "Cannot verify X center: model has empty bounds")
        end
      end

      if tol_z = config.center_z_tol
        bmin = report.try(&.bounds_min)
        bmax = report.try(&.bounds_max)
        if bmin && bmax && bmin.size >= 3 && bmax.size >= 3
          cz = (bmin[2] + bmax[2]) * 0.5
          if cz.abs > tol_z
            issues << Issue.new(
              "error",
              "ASSERT_CENTER_Z",
              "bounds",
              "Model Z center #{cz.round(4)}m exceeds tolerance +-#{tol_z}m"
            )
          end
        else
          issues << Issue.new("error", "ASSERT_CENTER_Z", "bounds", "Cannot verify Z center: model has empty bounds")
        end
      end

      unless config.require_material_prefixes.empty?
        mat_names = (root.materials || [] of Schema::Material).compact_map(&.name)
        config.require_material_prefixes.each do |pref, min_cnt|
          next if pref.empty?
          cnt = mat_names.count(&.starts_with?(pref))
          if cnt < min_cnt
            issues << Issue.new(
              "error",
              "ASSERT_REQUIRE_MATERIAL_PREFIX",
              "materials",
              "Required at least #{min_cnt} material(s) with prefix '#{pref}', found #{cnt}"
            )
          end
        end
      end

      unless config.require_materials.empty?
        mat_name_set = (root.materials || [] of Schema::Material).compact_map(&.name).to_set
        config.require_materials.each do |req|
          next if req.empty?
          unless mat_name_set.includes?(req)
            issues << Issue.new(
              "error",
              "ASSERT_REQUIRE_MATERIAL",
              "materials",
              "Missing required material '#{req}'"
            )
          end
        end
      end

      unless config.forbid_material_prefixes.empty?
        materials = root.materials || [] of Schema::Material
        config.forbid_material_prefixes.each do |pref|
          next if pref.empty?
          materials.each_with_index do |mat, m_idx|
            if (name = mat.name) && name.starts_with?(pref)
              issues << Issue.new(
                "error",
                "ASSERT_FORBID_MATERIAL_PREFIX",
                "materials[#{m_idx}]",
                "Material '#{name}' matches forbidden prefix '#{pref}'"
              )
            end
          end
        end
      end

      unless config.forbid_material_regexes.empty?
        compiled_regexes = [] of {String, Regex}
        config.forbid_material_regexes.each do |pat|
          next if pat.empty?
          begin
            compiled_regexes << {pat, Regex.new(pat)}
          rescue ex : ArgumentError
            raise ValidationError.new("Invalid --forbid-material-regex pattern '#{pat}': #{ex.message}")
          end
        end
        materials = root.materials || [] of Schema::Material
        compiled_regexes.each do |pat, re|
          materials.each_with_index do |mat, m_idx|
            if (name = mat.name) && re.matches?(name)
              issues << Issue.new(
                "error",
                "ASSERT_FORBID_MATERIAL_REGEX",
                "materials[#{m_idx}]",
                "Material '#{name}' matches forbidden regex '#{pat}'"
              )
            end
          end
        end
      end

      if config.forbid_untextured_materials?
        allow_globs = config.allow_untextured_materials.reject(&.empty?)
        (root.materials || [] of Schema::Material).each_with_index do |mat, m_idx|
          next if material_uses_textures?(mat)
          next if allow_globs.any? { |g| MaterialSlots.material_matches?(mat.name, g) || mat.name == g }
          mat_label = mat.name || "material_#{m_idx}"
          issues << Issue.new(
            "error",
            "ASSERT_FORBID_UNTEXTURED_MATERIAL",
            "materials[#{m_idx}]",
            "Material '#{mat_label}' has no texture maps assigned"
          )
        end

        unless allow_globs.includes?("*")
          (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, mesh_idx|
            mesh.primitives.each_with_index do |prim, p_idx|
              if prim.material.nil?
                issues << Issue.new(
                  "error",
                  "ASSERT_FORBID_UNTEXTURED_MATERIAL",
                  "meshes[#{mesh_idx}].primitives[#{p_idx}]",
                  "Primitive has no material assigned (uses untextured default material)"
                )
              end
            end
          end
        end
      end

      if config.check_animation_overlaps? && report
        report.animation_overlaps.each do |overlap|
          issues << Issue.new(
            "error",
            "ASSERT_ANIMATION_OVERLAP",
            "animations",
            "Clips '#{overlap.clips[0]}' and '#{overlap.clips[1]}' overlap on #{overlap.channel_count} channel(s) (#{overlap.nodes.join(", ")})"
          )
        end
      end

      unless config.forbid_node_prefixes.empty? && config.require_node_prefixes.empty?
        all_names = (root.nodes || [] of Schema::Node).compact_map(&.name)
        config.forbid_node_prefixes.each do |pref|
          next if pref.empty?
          hits = all_names.select(&.starts_with?(pref))
          unless hits.empty?
            issues << Issue.new(
              "error",
              "ASSERT_FORBID_NODE_PREFIX",
              "nodes",
              "Forbidden node prefix '#{pref}' matched #{hits.size} node(s): #{hits[0, 5].join(", ")}"
            )
          end
        end
        config.require_node_prefixes.each do |pref, min_cnt|
          next if pref.empty?
          cnt = all_names.count(&.starts_with?(pref))
          if cnt < min_cnt
            issues << Issue.new(
              "error",
              "ASSERT_REQUIRE_NODE_PREFIX",
              "nodes",
              "Required at least #{min_cnt} node(s) with prefix '#{pref}', found #{cnt}"
            )
          end
        end
      end

      if config.check_uv_bounds? || !config.min_uv_utilization.nil?
        validate_uv_hygiene(doc, config, issues)
      end

      if config.check_degenerate_tris?
        validate_degenerate_triangles(doc, issues)
      end

      if config.check_textures? || config.check_normal_maps?
        validate_texture_content(doc, config, issues)
      end

      if !config.max_uv_overlap.nil? || !config.min_texel_density.nil? || !config.max_texel_density.nil? || config.check_non_manifold?
        metrics = MeshAnalyzer.analyze(doc)
        if max_ov = config.max_uv_overlap
          if metrics.max_uv_overlap_fraction > max_ov
            worst = metrics.materials.max_by?(&.overlap_fraction)
            mat_label = worst ? worst.material_name : "uv"
            issues << Issue.new(
              "error",
              "ASSERT_UV_OVERLAP",
              "uv",
              "UV overlap #{(metrics.max_uv_overlap_fraction * 100.0).round(2)}% in '#{mat_label}' exceeds max #{(max_ov * 100.0).round(2)}%"
            )
          end
        end
        if min_td = config.min_texel_density
          if metrics.texel_density_median > 0.0 && metrics.texel_density_median < min_td
            issues << Issue.new(
              "error",
              "ASSERT_TEXEL_DENSITY_MIN",
              "uv",
              "Median texel density #{metrics.texel_density_median.round(2)} px/m is below min #{min_td.round(2)} px/m"
            )
          end
        end
        if max_td = config.max_texel_density
          if metrics.texel_density_median > max_td
            issues << Issue.new(
              "error",
              "ASSERT_TEXEL_DENSITY_MAX",
              "uv",
              "Median texel density #{metrics.texel_density_median.round(2)} px/m exceeds max #{max_td.round(2)} px/m"
            )
          end
        end
        if config.check_non_manifold? && metrics.non_manifold_edges > 0
          issues << Issue.new(
            "warning",
            "NON_MANIFOLD_EDGES",
            "meshes",
            "Detected #{metrics.non_manifold_edges} non-manifold edge(s) across mesh primitives"
          )
        end
      end
    end
  end
end
