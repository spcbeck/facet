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

      if !config.max_uv_overlap.nil? || !config.min_texel_density.nil? || !config.max_texel_density.nil? || config.check_non_manifold? || config.check_watertight?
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
        if config.check_watertight? && (metrics.boundary_edges > 0 || metrics.non_manifold_edges > 0)
          issues << Issue.new(
            "error",
            "NON_WATERTIGHT_MESH",
            "meshes",
            "Mesh is not watertight (boundary_edges=#{metrics.boundary_edges}, non_manifold_edges=#{metrics.non_manifold_edges})"
          )
        end
      end

      if config.check_sliver_tris?
        validate_sliver_triangles(doc, config.sliver_aspect_ratio, issues)
      end

      if max_slots = config.max_material_slots
        raise ValidationError.new("max_material_slots must be >= 1 (got #{max_slots})") if max_slots < 1
        validate_max_material_slots(root, max_slots, issues)
      end

      if max_inf = config.max_bone_influences
        unless max_inf == 4 || max_inf == 8
          raise ValidationError.new("max_bone_influences must be 4 or 8 (got #{max_inf})")
        end
        validate_max_bone_influences(doc, max_inf, issues)
      end

      if config.require_single_root_bone?
        validate_single_root_bone(root, issues)
      end

      if config.check_uv1_non_overlap?
        validate_uv1_non_overlap(doc, config.max_uv1_overlap, issues)
      end

      if config.require_tangents?
        validate_tangent_attributes(doc, issues, require_presence: true)
      end
    end

    private def self.validate_sliver_triangles(doc : Document, max_aspect : Float64, issues : Array(Issue)) : Nil
      threshold = max_aspect > 0.0 ? max_aspect : 100.0
      (doc.root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          next unless prim.mode.nil? || prim.mode == 4
          pos_acc = prim.attributes["POSITION"]?
          next unless pos_acc
          pos_view = doc.accessor_view(pos_acc)
          next unless pos_view && pos_view.count > 0
          idx_view = prim.indices.try { |id| doc.accessor_view(id) }
          tri_count = idx_view ? (idx_view.count // 3) : (pos_view.count // 3)
          slivers = 0
          tri_count.times do |ti|
            if iv = idx_view
              i0 = iv.read_index(ti * 3).to_i32
              i1 = iv.read_index(ti * 3 + 1).to_i32
              i2 = iv.read_index(ti * 3 + 2).to_i32
            else
              i0, i1, i2 = ti * 3, ti * 3 + 1, ti * 3 + 2
            end
            next if i0 >= pos_view.count || i1 >= pos_view.count || i2 >= pos_view.count
            p0 = pos_view.read_vec3(i0)
            p1 = pos_view.read_vec3(i1)
            p2 = pos_view.read_vec3(i2)
            e0 = (p1 - p0).length
            e1 = (p2 - p1).length
            e2 = (p0 - p2).length
            max_e = ::Math.max(e0, ::Math.max(e1, e2))
            twice_area = (p1 - p0).cross(p2 - p0).length
            if twice_area < 1e-12 || (max_e * max_e) / twice_area > threshold
              slivers += 1
            end
          end
          if slivers > 0
            issues << Issue.new(
              "warning",
              "SLIVER_TRIANGLES",
              "meshes[#{m_idx}].primitives[#{p_idx}]",
              "#{slivers} degenerate/sliver triangle(s) exceed aspect ratio #{threshold.round(1)}"
            )
          end
        end
      end
    end

    private def self.validate_max_material_slots(root : Schema::Root, max_slots : Int32, issues : Array(Issue)) : Nil
      collision_meshes = Set(Int32).new
      (root.nodes || [] of Schema::Node).each do |node|
        if (mi = node.mesh) && UE5.collision_node_name?(node.name)
          collision_meshes << mi
        end
      end
      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        next if collision_meshes.includes?(m_idx) || UE5.collision_node_name?(mesh.name)
        slots = Set(Int32?).new
        mesh.primitives.each { |prim| slots << prim.material }
        if slots.size > max_slots
          mesh_label = mesh.name || "meshes[#{m_idx}]"
          issues << Issue.new(
            "error",
            "BUDGET_MAX_MATERIAL_SLOTS",
            "meshes[#{m_idx}]",
            "Mesh '#{mesh_label}' uses #{slots.size} material slot(s), exceeding max_material_slots=#{max_slots}"
          )
        end
      end
    end

    private def self.validate_max_bone_influences(doc : Document, max_influences : Int32, issues : Array(Issue)) : Nil
      (doc.root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          weight_views = [] of AccessorView
          set_idx = 0
          while w_acc_i = prim.attributes["WEIGHTS_#{set_idx}"]?
            if view = doc.accessor_view(w_acc_i)
              weight_views << view
            end
            set_idx += 1
          end
          next if weight_views.empty?

          vcount = weight_views[0].count
          over_limit = 0
          vcount.times do |vi|
            active = 0
            weight_views.each do |wv|
              next unless vi < wv.count
              w = wv.read_vec4(vi)
              active += 1 if w.x > 1e-6
              active += 1 if w.y > 1e-6
              active += 1 if w.z > 1e-6
              active += 1 if w.w > 1e-6
            end
            over_limit += 1 if active > max_influences
          end

          if over_limit > 0
            issues << Issue.new(
              "error",
              "ASSERT_MAX_BONE_INFLUENCES",
              "meshes[#{m_idx}].primitives[#{p_idx}]",
              "#{over_limit} vertex/vertices exceed max_bone_influences=#{max_influences}"
            )
          end
        end
      end
    end

    private def self.validate_single_root_bone(root : Schema::Root, issues : Array(Issue)) : Nil
      skins = root.skins || [] of Schema::Skin
      return if skins.empty?
      nodes = root.nodes || [] of Schema::Node

      parent_of = Hash(Int32, Int32).new
      nodes.each_with_index do |node, p_idx|
        (node.children || [] of Int32).each do |c_idx|
          parent_of[c_idx] = p_idx
        end
      end

      skins.each_with_index do |skin, s_idx|
        joint_set = skin.joints.to_set
        roots = skin.joints.select do |j_idx|
          p_idx = parent_of[j_idx]?
          p_idx.nil? || !joint_set.includes?(p_idx)
        end.uniq!
        if roots.size != 1
          sk_name = skin.name || "skins[#{s_idx}]"
          issues << Issue.new(
            "error",
            "ASSERT_SINGLE_ROOT_BONE",
            "skins[#{s_idx}]",
            "Skin '#{sk_name}' has #{roots.size} root bone(s) (expected exactly 1 for UE5)"
          )
        end
      end
    end

    private def self.validate_uv1_non_overlap(doc : Document, max_overlap : Float64, issues : Array(Issue)) : Nil
      grid_n = 512
      grid = Slice(UInt16).new(grid_n * grid_n, 0_u16)
      any_uv1 = false
      oob = 0

      (doc.root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        next if UE5.collision_node_name?(mesh.name)
        mesh.primitives.each_with_index do |prim, p_idx|
          next unless prim.mode.nil? || prim.mode == 4
          uv_acc = prim.attributes["TEXCOORD_1"]?
          next unless uv_acc
          uv_view = doc.accessor_view(uv_acc)
          next unless uv_view && uv_view.count > 0
          any_uv1 = true

          prim_oob = 0
          uv_view.count.times do |vi|
            uv = uv_view.read_vec2(vi)
            if !uv.x.finite? || !uv.y.finite? || uv.x < -1e-4 || uv.x > 1.0001 || uv.y < -1e-4 || uv.y > 1.0001
              prim_oob += 1
            end
          end
          if prim_oob > 0
            oob += prim_oob
            issues << Issue.new(
              "error",
              "UV1_OUT_OF_RANGE",
              "meshes[#{m_idx}].primitives[#{p_idx}].attributes.TEXCOORD_1",
              "#{prim_oob} UV1 lightmap coordinate(s) lie outside [0, 1]"
            )
          end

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
            rasterize_uv1_strict(grid, grid_n, u0, u1, u2)
          end
        end
      end

      return unless any_uv1 && oob == 0
      covered = 0
      overlapped = 0
      grid.each do |val|
        if val > 0_u16
          covered += 1
          overlapped += 1 if val > 1_u16
        end
      end
      return if covered == 0
      ov_frac = overlapped.to_f64 / covered.to_f64
      if ov_frac > max_overlap
        issues << Issue.new(
          "error",
          "ASSERT_UV1_OVERLAP",
          "uv1",
          "UV1 lightmap overlap #{(ov_frac * 100.0).round(2)}% exceeds max #{(max_overlap * 100.0).round(2)}%"
        )
      end
    end

    private def self.rasterize_uv1_strict(grid : Slice(UInt16), n : Int32, a : Math::Vec2, b : Math::Vec2, c : Math::Vec2) : Nil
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
        row = y * n
        (min_x..max_x).each do |x|
          px = x.to_f64 + 0.5
          w0 = ((bx - px) * (cy - py) - (cx - px) * (by - py)) * inv_area
          w1 = ((cx - px) * (ay - py) - (ax - px) * (cy - py)) * inv_area
          w2 = 1.0 - w0 - w1
          if w0 > 1e-3 && w1 > 1e-3 && w2 > 1e-3
            cur = grid[row + x]
            grid[row + x] = cur < UInt16::MAX ? (cur + 1_u16) : cur
          end
        end
      end
    end
  end
end
