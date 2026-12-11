module Facet
  module Checker
    private EXT_MESHOPT_MODES   = {"ATTRIBUTES", "TRIANGLES", "INDICES"}
    private EXT_MESHOPT_FILTERS = {"NONE", "OCTAHEDRAL", "QUATERNION", "EXPONENTIAL"}
    private KHR_LIGHT_TYPES     = {"directional", "point", "spot"}

    private def self.json_num(val : JSON::Any) : Float64?
      if f = val.as_f?
        f
      elsif i = val.as_i64?
        i.to_f64
      end
    end

    private def self.ext_hash(obj, ext_name : String, path : String, issues : Array(Issue)) : Hash(String, JSON::Any)?
      exts = obj.extensions
      return unless exts
      raw = exts[ext_name]?
      return unless raw
      unless h = raw.as_h?
        issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.extensions.#{ext_name}", "Extension '#{ext_name}' value must be a JSON object")
        return
      end
      h
    end

    private def self.ext_check_allowed_keys(
      h : Hash(String, JSON::Any),
      allowed : Enumerable(String),
      path : String,
      issues : Array(Issue),
    ) : Nil
      h.each_key do |k|
        next if k == "extensions" || k == "extras" || allowed.includes?(k)
        issues << Issue.new("warning", "UNEXPECTED_PROPERTY", "#{path}.#{k}", "Unexpected property '#{k}'")
      end
    end

    private def self.ext_check_number(
      h : Hash(String, JSON::Any),
      key : String,
      path : String,
      issues : Array(Issue),
      min : Float64? = nil,
      max : Float64? = nil,
      strict_min : Bool = false,
      strict_max : Bool = false,
    ) : Float64?
      raw = h[key]?
      return unless raw
      val = json_num(raw)
      if val.nil? || !val.finite?
        issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.#{key}", "Property '#{key}' must be a finite number")
        return
      end
      if m = min
        bad = strict_min ? (val <= m) : (val < m)
        if bad
          op = strict_min ? ">" : ">="
          issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.#{key}", "Property '#{key}' must be #{op} #{m} (got #{val})")
        end
      end
      if mx = max
        bad = strict_max ? (val >= mx) : (val > mx)
        if bad
          op = strict_max ? "<" : "<="
          issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.#{key}", "Property '#{key}' must be #{op} #{mx} (got #{val})")
        end
      end
      val
    end

    private def self.ext_check_vec(
      h : Hash(String, JSON::Any),
      key : String,
      expected_len : Int32,
      path : String,
      issues : Array(Issue),
      min : Float64? = nil,
      max : Float64? = nil,
    ) : Array(Float64)?
      raw = h[key]?
      return unless raw
      arr = raw.as_a?
      if arr.nil? || arr.size != expected_len
        issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.#{key}", "Property '#{key}' must be an array of #{expected_len} numbers")
        return
      end
      out = [] of Float64
      arr.each do |el|
        v = json_num(el)
        if v.nil? || !v.finite?
          issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.#{key}", "Property '#{key}' contains non-numeric or non-finite value")
          return
        end
        if (m = min) && v < m
          issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.#{key}", "Property '#{key}' element #{v} must be >= #{m}")
        end
        if (mx = max) && v > mx
          issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.#{key}", "Property '#{key}' element #{v} must be <= #{mx}")
        end
        out << v
      end
      out
    end

    private def self.ext_check_texture_info(
      h : Hash(String, JSON::Any),
      key : String,
      tex_count : Int32,
      used : Array(String),
      path : String,
      issues : Array(Issue),
      allow_scale : Bool = false,
    ) : Nil
      raw = h[key]?
      return unless raw
      info_path = "#{path}.#{key}"
      th = raw.as_h?
      unless th
        issues << Issue.new("error", "EXTENSION_INVALID", info_path, "TextureInfo '#{key}' must be an object")
        return
      end
      allowed = allow_scale ? {"index", "texCoord", "scale"} : {"index", "texCoord"}
      ext_check_allowed_keys(th, allowed, info_path, issues)

      idx = th["index"]?.try(&.as_i64?)
      if idx.nil? || idx < 0 || idx >= tex_count
        issues << Issue.new("error", "MATERIAL_REFS", "#{info_path}.index", "Texture index out of bounds or missing")
      end
      if tc = th["texCoord"]?.try(&.as_i64?)
        if tc < 0
          issues << Issue.new("error", "EXTENSION_INVALID", "#{info_path}.texCoord", "texCoord must be >= 0")
        end
      elsif th.has_key?("texCoord")
        issues << Issue.new("error", "EXTENSION_INVALID", "#{info_path}.texCoord", "texCoord must be an integer")
      end

      if allow_scale && th.has_key?("scale")
        ext_check_number(th, "scale", info_path, issues)
      end

      if sub_exts = th["extensions"]?.try(&.as_h?)
        check_declared_ext_keys(sub_exts, used, "#{info_path}.extensions", issues)
        if tt = sub_exts["KHR_texture_transform"]?
          validate_khr_texture_transform_value(tt, "#{info_path}.extensions.KHR_texture_transform", issues)
        end
      end
    end

    private def self.check_declared_ext_keys(
      exts : Hash(String, JSON::Any)?,
      used : Array(String),
      path : String,
      issues : Array(Issue),
    ) : Nil
      return unless exts
      exts.each_key do |ext_name|
        unless used.includes?(ext_name)
          issues << Issue.new("error", "EXTENSION_UNDECLARED", "#{path}.#{ext_name}", "Extension '#{ext_name}' is used but not listed in extensionsUsed")
        end
      end
    end

    private def self.validate_declared_extensions(root : Schema::Root, issues : Array(Issue)) : Nil
      used = root.extensions_used || [] of String
      required = root.extensions_required || [] of String

      if used.includes?(Schema::Extensions::KHR_MESH_QUANTIZATION) && !required.includes?(Schema::Extensions::KHR_MESH_QUANTIZATION)
        issues << Issue.new("error", "EXTENSION_REQUIRED_MISSING", "extensionsRequired", "Extension 'KHR_mesh_quantization' in extensionsUsed must also appear in extensionsRequired")
      end

      check_declared_ext_keys(root.extensions, used, "extensions", issues)
      check_declared_ext_keys(root.asset.extensions, used, "asset.extensions", issues)
      (root.scenes || [] of Schema::Scene).each_with_index { |s, i| check_declared_ext_keys(s.extensions, used, "scenes[#{i}].extensions", issues) }
      (root.nodes || [] of Schema::Node).each_with_index { |n, i| check_declared_ext_keys(n.extensions, used, "nodes[#{i}].extensions", issues) }
      (root.meshes || [] of Schema::Mesh).each_with_index do |m, m_idx|
        check_declared_ext_keys(m.extensions, used, "meshes[#{m_idx}].extensions", issues)
        m.primitives.each_with_index do |p, p_idx|
          p_ext_path = "meshes[#{m_idx}].primitives[#{p_idx}].extensions"
          check_declared_ext_keys(p.extensions, used, p_ext_path, issues)
          if gs = p.extensions.try(&.[Schema::Extensions::KHR_GAUSSIAN_SPLATTING]?.try(&.as_h?))
            if gs_exts = gs["extensions"]?.try(&.as_h?)
              check_declared_ext_keys(gs_exts, used, "#{p_ext_path}.KHR_gaussian_splatting.extensions", issues)
            end
          end
        end
      end
      (root.accessors || [] of Schema::Accessor).each_with_index do |a, i|
        check_declared_ext_keys(a.extensions, used, "accessors[#{i}].extensions", issues)
        if sp = a.sparse
          check_declared_ext_keys(sp.extensions, used, "accessors[#{i}].sparse.extensions", issues)
          check_declared_ext_keys(sp.indices.extensions, used, "accessors[#{i}].sparse.indices.extensions", issues)
          check_declared_ext_keys(sp.values.extensions, used, "accessors[#{i}].sparse.values.extensions", issues)
        end
      end
      (root.buffer_views || [] of Schema::BufferView).each_with_index { |bv, i| check_declared_ext_keys(bv.extensions, used, "bufferViews[#{i}].extensions", issues) }
      (root.buffers || [] of Schema::Buffer).each_with_index { |b, i| check_declared_ext_keys(b.extensions, used, "buffers[#{i}].extensions", issues) }
      (root.materials || [] of Schema::Material).each_with_index do |mat, i|
        base = "materials[#{i}]"
        check_declared_ext_keys(mat.extensions, used, "#{base}.extensions", issues)
        if pbr = mat.pbr_metallic_roughness
          check_declared_ext_keys(pbr.extensions, used, "#{base}.pbrMetallicRoughness.extensions", issues)
          check_declared_ext_keys(pbr.base_color_texture.try(&.extensions), used, "#{base}.pbrMetallicRoughness.baseColorTexture.extensions", issues)
          check_declared_ext_keys(pbr.metallic_roughness_texture.try(&.extensions), used, "#{base}.pbrMetallicRoughness.metallicRoughnessTexture.extensions", issues)
        end
        check_declared_ext_keys(mat.normal_texture.try(&.extensions), used, "#{base}.normalTexture.extensions", issues)
        check_declared_ext_keys(mat.occlusion_texture.try(&.extensions), used, "#{base}.occlusionTexture.extensions", issues)
        check_declared_ext_keys(mat.emissive_texture.try(&.extensions), used, "#{base}.emissiveTexture.extensions", issues)
      end
      (root.textures || [] of Schema::Texture).each_with_index { |t, i| check_declared_ext_keys(t.extensions, used, "textures[#{i}].extensions", issues) }
      (root.images || [] of Schema::Image).each_with_index { |img, i| check_declared_ext_keys(img.extensions, used, "images[#{i}].extensions", issues) }
      (root.samplers || [] of Schema::Sampler).each_with_index { |s, i| check_declared_ext_keys(s.extensions, used, "samplers[#{i}].extensions", issues) }
      (root.skins || [] of Schema::Skin).each_with_index { |sk, i| check_declared_ext_keys(sk.extensions, used, "skins[#{i}].extensions", issues) }
      (root.cameras || [] of Schema::Camera).each_with_index do |cam, i|
        check_declared_ext_keys(cam.extensions, used, "cameras[#{i}].extensions", issues)
        check_declared_ext_keys(cam.perspective.try(&.extensions), used, "cameras[#{i}].perspective.extensions", issues)
        check_declared_ext_keys(cam.orthographic.try(&.extensions), used, "cameras[#{i}].orthographic.extensions", issues)
      end
      (root.animations || [] of Schema::Animation).each_with_index do |anim, a_idx|
        check_declared_ext_keys(anim.extensions, used, "animations[#{a_idx}].extensions", issues)
        anim.channels.each_with_index do |ch, c_idx|
          check_declared_ext_keys(ch.extensions, used, "animations[#{a_idx}].channels[#{c_idx}].extensions", issues)
          check_declared_ext_keys(ch.target.extensions, used, "animations[#{a_idx}].channels[#{c_idx}].target.extensions", issues)
        end
        anim.samplers.each_with_index do |smp, s_idx|
          check_declared_ext_keys(smp.extensions, used, "animations[#{a_idx}].samplers[#{s_idx}].extensions", issues)
        end
      end
    end

    private def self.validate_khr_texture_transform_value(raw : JSON::Any, path : String, issues : Array(Issue)) : Nil
      unless h = raw.as_h?
        issues << Issue.new("error", "EXTENSION_INVALID", path, "KHR_texture_transform must be an object")
        return
      end
      ext_check_allowed_keys(h, {"offset", "rotation", "scale", "texCoord"}, path, issues)
      ext_check_vec(h, "offset", 2, path, issues)
      ext_check_number(h, "rotation", path, issues)
      ext_check_vec(h, "scale", 2, path, issues)
      if tc = h["texCoord"]?
        if (i = tc.as_i64?).nil? || i < 0
          issues << Issue.new("error", "EXTENSION_INVALID", "#{path}.texCoord", "KHR_texture_transform.texCoord must be a non-negative integer")
        end
      end
    end

    private def self.validate_texture_ref_extensions(tex_info : Schema::TextureRef?, path : String, issues : Array(Issue)) : Nil
      return unless tex_info
      if tt = tex_info.extensions.try(&.[Schema::Extensions::KHR_TEXTURE_TRANSFORM]?)
        validate_khr_texture_transform_value(tt, "#{path}.extensions.KHR_texture_transform", issues)
      end
    end

    private def self.validate_extensions_spec(root : Schema::Root, issues : Array(Issue)) : Nil
      validate_declared_extensions(root, issues)

      images = root.images || [] of Schema::Image
      textures = root.textures || [] of Schema::Texture
      materials = root.materials || [] of Schema::Material
      buffer_views = root.buffer_views || [] of Schema::BufferView
      accessors = root.accessors || [] of Schema::Accessor
      used = root.extensions_used || [] of String

      # 1 & 2. EXT_texture_webp & KHR_texture_basisu
      textures.each_with_index do |tex, idx|
        {Schema::Extensions::EXT_TEXTURE_WEBP, Schema::Extensions::KHR_TEXTURE_BASISU}.each do |ext_name|
          if h = ext_hash(tex, ext_name, "textures[#{idx}]", issues)
            epath = "textures[#{idx}].extensions.#{ext_name}"
            ext_check_allowed_keys(h, {"source"}, epath, issues)
            src = h["source"]?.try(&.as_i64?)
            if src.nil? || src < 0 || src >= images.size
              issues << Issue.new("error", "TEXTURE_REFS", "#{epath}.source", "#{ext_name} source image index is missing or out of bounds")
            end
          end
        end
      end

      # 3. EXT_meshopt_compression (mode/filter/fallback checks; buffer bounds already in validate_buffer_views)
      (root.buffers || [] of Schema::Buffer).each_with_index do |buf, idx|
        if h = ext_hash(buf, Schema::Extensions::EXT_MESHOPT, "buffers[#{idx}]", issues)
          epath = "buffers[#{idx}].extensions.EXT_meshopt_compression"
          ext_check_allowed_keys(h, {"fallback"}, epath, issues)
          if fb = h["fallback"]?
            if fb.as_bool?.nil?
              issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.fallback", "EXT_meshopt_compression.fallback must be boolean")
            end
          end
        end
      end
      buffer_views.each_with_index do |bv, idx|
        if h = ext_hash(bv, Schema::Extensions::EXT_MESHOPT, "bufferViews[#{idx}]", issues)
          epath = "bufferViews[#{idx}].extensions.EXT_meshopt_compression"
          ext_check_allowed_keys(h, {"buffer", "byteOffset", "byteLength", "byteStride", "count", "mode", "filter"}, epath, issues)
          mode = h["mode"]?.try(&.as_s?)
          if mode.nil? || !EXT_MESHOPT_MODES.includes?(mode)
            issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.mode", "Invalid or missing EXT_meshopt_compression mode")
          end
          if flt = h["filter"]?
            fs = flt.as_s?
            if fs.nil? || !EXT_MESHOPT_FILTERS.includes?(fs)
              issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.filter", "Invalid EXT_meshopt_compression filter")
            end
          end
        end
      end

      # 4. KHR_lights_punctual (root + nodes) & EXT_mesh_gpu_instancing (nodes)
      lights_count = 0
      if h = ext_hash(root, "KHR_lights_punctual", "", issues)
        epath = "extensions.KHR_lights_punctual"
        ext_check_allowed_keys(h, {"lights"}, epath, issues)
        if lights = h["lights"]?.try(&.as_a?)
          lights_count = lights.size
          lights.each_with_index do |l_any, l_idx|
            lpath = "#{epath}.lights[#{l_idx}]"
            lh = l_any.as_h?
            unless lh
              issues << Issue.new("error", "EXTENSION_INVALID", lpath, "Light entry must be an object")
              next
            end
            ext_check_allowed_keys(lh, {"name", "color", "intensity", "type", "range", "spot"}, lpath, issues)
            ltype = lh["type"]?.try(&.as_s?)
            if ltype.nil? || !KHR_LIGHT_TYPES.includes?(ltype)
              issues << Issue.new("error", "EXTENSION_INVALID", "#{lpath}.type", "Light type must be directional, point, or spot")
            end
            ext_check_vec(lh, "color", 3, lpath, issues, min: 0.0, max: 1.0)
            ext_check_number(lh, "intensity", lpath, issues, min: 0.0)
            if ltype == "directional" && lh.has_key?("range")
              issues << Issue.new("error", "EXTENSION_INVALID", "#{lpath}.range", "Directional lights cannot define 'range'")
            elsif lh.has_key?("range")
              ext_check_number(lh, "range", lpath, issues, min: 0.0, strict_min: true)
            end
            if ltype == "spot"
              if spot = lh["spot"]?.try(&.as_h?)
                spath = "#{lpath}.spot"
                ext_check_allowed_keys(spot, {"innerConeAngle", "outerConeAngle"}, spath, issues)
                inner = ext_check_number(spot, "innerConeAngle", spath, issues, min: 0.0, max: ::Math::PI / 2.0, strict_max: true) || 0.0
                outer = ext_check_number(spot, "outerConeAngle", spath, issues, min: 0.0, max: ::Math::PI / 2.0, strict_min: true) || (::Math::PI / 4.0)
                if inner >= outer
                  issues << Issue.new("error", "EXTENSION_INVALID", spath, "Spot innerConeAngle (#{inner}) must be < outerConeAngle (#{outer})")
                end
              end
            elsif lh.has_key?("spot")
              issues << Issue.new("error", "EXTENSION_INVALID", "#{lpath}.spot", "'spot' is only valid when type is 'spot'")
            end
          end
        else
          issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.lights", "KHR_lights_punctual requires 'lights' array")
        end
      end

      (root.nodes || [] of Schema::Node).each_with_index do |node, n_idx|
        if h = ext_hash(node, "KHR_lights_punctual", "nodes[#{n_idx}]", issues)
          epath = "nodes[#{n_idx}].extensions.KHR_lights_punctual"
          ext_check_allowed_keys(h, {"light"}, epath, issues)
          li = h["light"]?.try(&.as_i64?)
          if li.nil? || li < 0 || li >= lights_count
            issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.light", "Light index out of bounds or missing")
          end
        end

        if h = ext_hash(node, Schema::Extensions::EXT_MESH_GPU_INSTANCING, "nodes[#{n_idx}]", issues)
          epath = "nodes[#{n_idx}].extensions.EXT_mesh_gpu_instancing"
          ext_check_allowed_keys(h, {"attributes"}, epath, issues)
          attrs = h["attributes"]?.try(&.as_h?)
          if attrs.nil? || attrs.empty?
            issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.attributes", "EXT_mesh_gpu_instancing requires non-empty attributes object")
          else
            inst_count : Int32? = nil
            attrs.each do |sem, acc_any|
              acc_idx = acc_any.as_i64?
              if acc_idx.nil? || acc_idx < 0 || acc_idx >= accessors.size
                issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.attributes.#{sem}", "Instance attribute accessor index out of bounds")
                next
              end
              acc = accessors[acc_idx.to_i32]
              if inst_count.nil?
                inst_count = acc.count
              elsif acc.count != inst_count
                issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.attributes.#{sem}", "Instance attribute accessor count (#{acc.count}) differs from #{inst_count}")
              end
              case sem
              when "TRANSLATION", "SCALE"
                unless acc.type == "VEC3" && acc.component_type == AccessorView::FLOAT
                  issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.attributes.#{sem}", "Instance #{sem} must be VEC3 FLOAT")
                end
              when "ROTATION"
                unless acc.type == "VEC4"
                  issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.attributes.#{sem}", "Instance ROTATION must be VEC4")
                end
              end
            end
          end
        end
      end

      # 5. KHR_materials_variants (root + primitives) & KHR_draco_mesh_compression (primitives)
      implicit_shapes_count = validate_khr_implicit_shapes(root, issues)
      nodes_arr = root.nodes || [] of Schema::Node
      meshes_arr = root.meshes || [] of Schema::Mesh
      nodes_arr.each_with_index do |node, n_idx|
        if h = ext_hash(node, Schema::Extensions::KHR_PHYSICS_RIGID_BODIES, "nodes[#{n_idx}]", issues)
          validate_khr_physics_rigid_bodies(h, "nodes[#{n_idx}].extensions.#{Schema::Extensions::KHR_PHYSICS_RIGID_BODIES}", implicit_shapes_count, nodes_arr.size, meshes_arr.size, issues)
        end
      end

      variants_count = 0
      if h = ext_hash(root, "KHR_materials_variants", "", issues)
        epath = "extensions.KHR_materials_variants"
        ext_check_allowed_keys(h, {"variants"}, epath, issues)
        if vars = h["variants"]?.try(&.as_a?)
          variants_count = vars.size
          vars.each_with_index do |v_any, v_idx|
            vpath = "#{epath}.variants[#{v_idx}]"
            vh = v_any.as_h?
            unless vh
              issues << Issue.new("error", "EXTENSION_INVALID", vpath, "Variant entry must be an object")
              next
            end
            ext_check_allowed_keys(vh, {"name"}, vpath, issues)
            if vh["name"]?.try(&.as_s?).nil?
              issues << Issue.new("error", "EXTENSION_INVALID", "#{vpath}.name", "Variant entry requires string 'name'")
            end
          end
        else
          issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.variants", "KHR_materials_variants requires 'variants' array")
        end
      end

      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          pbase = "meshes[#{m_idx}].primitives[#{p_idx}]"
          validate_khr_gaussian_splatting(prim, pbase, buffer_views.size, issues)
          if h = ext_hash(prim, Schema::Extensions::KHR_DRACO_MESH_COMPRESSION, pbase, issues)
            epath = "#{pbase}.extensions.KHR_draco_mesh_compression"
            ext_check_allowed_keys(h, {"bufferView", "attributes"}, epath, issues)
            bv = h["bufferView"]?.try(&.as_i64?)
            if bv.nil? || bv < 0 || bv >= buffer_views.size
              issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.bufferView", "Draco bufferView index missing or out of bounds")
            end
            attrs = h["attributes"]?.try(&.as_h?)
            if attrs.nil? || attrs.empty?
              issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.attributes", "Draco requires non-empty attributes map")
            else
              attrs.each do |sem, id_any|
                id = id_any.as_i64?
                if id.nil? || id < 0
                  issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.attributes.#{sem}", "Draco attribute ID must be a non-negative integer")
                end
              end
            end
          end

          if h = ext_hash(prim, "KHR_materials_variants", pbase, issues)
            epath = "#{pbase}.extensions.KHR_materials_variants"
            ext_check_allowed_keys(h, {"mappings"}, epath, issues)
            mappings = h["mappings"]?.try(&.as_a?)
            if mappings.nil? || mappings.empty?
              issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.mappings", "KHR_materials_variants requires non-empty 'mappings' array")
            else
              mappings.each_with_index do |m_any, map_idx|
                mpath = "#{epath}.mappings[#{map_idx}]"
                mh = m_any.as_h?
                unless mh
                  issues << Issue.new("error", "EXTENSION_INVALID", mpath, "Variant mapping must be an object")
                  next
                end
                ext_check_allowed_keys(mh, {"material", "variants", "name"}, mpath, issues)
                mat_i = mh["material"]?.try(&.as_i64?)
                if mat_i.nil? || mat_i < 0 || mat_i >= materials.size
                  issues << Issue.new("error", "EXTENSION_INVALID", "#{mpath}.material", "Variant mapping material index out of bounds or missing")
                end
                v_list = mh["variants"]?.try(&.as_a?)
                if v_list.nil? || v_list.empty?
                  issues << Issue.new("error", "EXTENSION_INVALID", "#{mpath}.variants", "Variant mapping requires non-empty 'variants' array")
                else
                  v_list.each do |vi_any|
                    vi = vi_any.as_i64?
                    if vi.nil? || vi < 0 || vi >= variants_count
                      issues << Issue.new("error", "EXTENSION_INVALID", "#{mpath}.variants", "Variant index out of bounds")
                    end
                  end
                end
              end
            end
          end

          validate_khr_gaussian_splatting(prim, pbase, buffer_views.size, issues)
        end
      end

      # 6. KHR_animation_pointer (animation channels)
      (root.animations || [] of Schema::Animation).each_with_index do |anim, a_idx|
        anim.channels.each_with_index do |ch, c_idx|
          tbase = "animations[#{a_idx}].channels[#{c_idx}].target"
          if h = ext_hash(ch.target, "KHR_animation_pointer", tbase, issues)
            epath = "#{tbase}.extensions.KHR_animation_pointer"
            ext_check_allowed_keys(h, {"pointer"}, epath, issues)
            ptr = h["pointer"]?.try(&.as_s?)
            if ptr.nil? || !ptr.starts_with?("/")
              issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.pointer", "KHR_animation_pointer requires JSON pointer string starting with '/'")
            end
            if ch.target.path != "pointer"
              issues << Issue.new("error", "EXTENSION_INVALID", "#{tbase}.path", "Channel target.path must be 'pointer' when using KHR_animation_pointer")
            end
          elsif ch.target.path == "pointer"
            issues << Issue.new("error", "EXTENSION_INVALID", tbase, "Channel target.path 'pointer' requires KHR_animation_pointer extension")
          end
        end
      end

      # 7. Material extensions + KHR_texture_transform on core TextureInfos
      materials.each_with_index do |mat, idx|
        base = "materials[#{idx}]"
        if pbr = mat.pbr_metallic_roughness
          validate_texture_ref_extensions(pbr.base_color_texture, "#{base}.pbrMetallicRoughness.baseColorTexture", issues)
          validate_texture_ref_extensions(pbr.metallic_roughness_texture, "#{base}.pbrMetallicRoughness.metallicRoughnessTexture", issues)
        end
        validate_texture_ref_extensions(mat.normal_texture, "#{base}.normalTexture", issues)
        validate_texture_ref_extensions(mat.occlusion_texture, "#{base}.occlusionTexture", issues)
        validate_texture_ref_extensions(mat.emissive_texture, "#{base}.emissiveTexture", issues)

        if h = ext_hash(mat, "KHR_materials_unlit", base, issues)
          ext_check_allowed_keys(h, [] of String, "#{base}.extensions.KHR_materials_unlit", issues)
        end

        if h = ext_hash(mat, "KHR_materials_emissive_strength", base, issues)
          epath = "#{base}.extensions.KHR_materials_emissive_strength"
          ext_check_allowed_keys(h, {"emissiveStrength"}, epath, issues)
          ext_check_number(h, "emissiveStrength", epath, issues, min: 0.0)
        end

        if h = ext_hash(mat, "KHR_materials_ior", base, issues)
          epath = "#{base}.extensions.KHR_materials_ior"
          ext_check_allowed_keys(h, {"ior"}, epath, issues)
          if ior = ext_check_number(h, "ior", epath, issues, min: 0.0)
            if ior > 0.0 && ior < 1.0
              issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.ior", "ior must be >= 1.0 or 0.0 (got #{ior})")
            end
          end
        end

        if h = ext_hash(mat, "KHR_materials_specular", base, issues)
          epath = "#{base}.extensions.KHR_materials_specular"
          ext_check_allowed_keys(h, {"specularFactor", "specularTexture", "specularColorFactor", "specularColorTexture"}, epath, issues)
          ext_check_number(h, "specularFactor", epath, issues, min: 0.0, max: 1.0)
          ext_check_vec(h, "specularColorFactor", 3, epath, issues, min: 0.0)
          ext_check_texture_info(h, "specularTexture", textures.size, used, epath, issues)
          ext_check_texture_info(h, "specularColorTexture", textures.size, used, epath, issues)
        end

        if h = ext_hash(mat, "KHR_materials_clearcoat", base, issues)
          epath = "#{base}.extensions.KHR_materials_clearcoat"
          ext_check_allowed_keys(h, {"clearcoatFactor", "clearcoatTexture", "clearcoatRoughnessFactor", "clearcoatRoughnessTexture", "clearcoatNormalTexture"}, epath, issues)
          ext_check_number(h, "clearcoatFactor", epath, issues, min: 0.0, max: 1.0)
          ext_check_number(h, "clearcoatRoughnessFactor", epath, issues, min: 0.0, max: 1.0)
          ext_check_texture_info(h, "clearcoatTexture", textures.size, used, epath, issues)
          ext_check_texture_info(h, "clearcoatRoughnessTexture", textures.size, used, epath, issues)
          ext_check_texture_info(h, "clearcoatNormalTexture", textures.size, used, epath, issues, allow_scale: true)
        end

        if h = ext_hash(mat, "KHR_materials_sheen", base, issues)
          epath = "#{base}.extensions.KHR_materials_sheen"
          ext_check_allowed_keys(h, {"sheenColorFactor", "sheenColorTexture", "sheenRoughnessFactor", "sheenRoughnessTexture"}, epath, issues)
          ext_check_vec(h, "sheenColorFactor", 3, epath, issues, min: 0.0, max: 1.0)
          ext_check_number(h, "sheenRoughnessFactor", epath, issues, min: 0.0, max: 1.0)
          ext_check_texture_info(h, "sheenColorTexture", textures.size, used, epath, issues)
          ext_check_texture_info(h, "sheenRoughnessTexture", textures.size, used, epath, issues)
        end

        if h = ext_hash(mat, "KHR_materials_transmission", base, issues)
          epath = "#{base}.extensions.KHR_materials_transmission"
          ext_check_allowed_keys(h, {"transmissionFactor", "transmissionTexture"}, epath, issues)
          ext_check_number(h, "transmissionFactor", epath, issues, min: 0.0, max: 1.0)
          ext_check_texture_info(h, "transmissionTexture", textures.size, used, epath, issues)
        end

        if h = ext_hash(mat, "KHR_materials_volume", base, issues)
          epath = "#{base}.extensions.KHR_materials_volume"
          ext_check_allowed_keys(h, {"thicknessFactor", "thicknessTexture", "attenuationDistance", "attenuationColor"}, epath, issues)
          ext_check_number(h, "thicknessFactor", epath, issues, min: 0.0)
          ext_check_number(h, "attenuationDistance", epath, issues, min: 0.0, strict_min: true)
          ext_check_vec(h, "attenuationColor", 3, epath, issues, min: 0.0, max: 1.0)
          ext_check_texture_info(h, "thicknessTexture", textures.size, used, epath, issues)
        end

        if h = ext_hash(mat, "KHR_materials_iridescence", base, issues)
          epath = "#{base}.extensions.KHR_materials_iridescence"
          ext_check_allowed_keys(h, {"iridescenceFactor", "iridescenceTexture", "iridescenceIor", "iridescenceThicknessMinimum", "iridescenceThicknessMaximum", "iridescenceThicknessTexture"}, epath, issues)
          ext_check_number(h, "iridescenceFactor", epath, issues, min: 0.0, max: 1.0)
          ext_check_number(h, "iridescenceIor", epath, issues, min: 1.0)
          ext_check_number(h, "iridescenceThicknessMinimum", epath, issues, min: 0.0)
          ext_check_number(h, "iridescenceThicknessMaximum", epath, issues, min: 0.0)
          ext_check_texture_info(h, "iridescenceTexture", textures.size, used, epath, issues)
          ext_check_texture_info(h, "iridescenceThicknessTexture", textures.size, used, epath, issues)
        end

        if h = ext_hash(mat, "KHR_materials_anisotropy", base, issues)
          epath = "#{base}.extensions.KHR_materials_anisotropy"
          ext_check_allowed_keys(h, {"anisotropyStrength", "anisotropyRotation", "anisotropyTexture"}, epath, issues)
          ext_check_number(h, "anisotropyStrength", epath, issues, min: 0.0, max: 1.0)
          ext_check_number(h, "anisotropyRotation", epath, issues)
          ext_check_texture_info(h, "anisotropyTexture", textures.size, used, epath, issues)
        end

        if h = ext_hash(mat, "KHR_materials_dispersion", base, issues)
          epath = "#{base}.extensions.KHR_materials_dispersion"
          ext_check_allowed_keys(h, {"dispersion"}, epath, issues)
          ext_check_number(h, "dispersion", epath, issues, min: 0.0)
        end

        if h = ext_hash(mat, "KHR_materials_pbrSpecularGlossiness", base, issues)
          epath = "#{base}.extensions.KHR_materials_pbrSpecularGlossiness"
          ext_check_allowed_keys(h, {"diffuseFactor", "diffuseTexture", "specularFactor", "glossinessFactor", "specularGlossinessTexture"}, epath, issues)
          ext_check_vec(h, "diffuseFactor", 4, epath, issues, min: 0.0, max: 1.0)
          ext_check_vec(h, "specularFactor", 3, epath, issues, min: 0.0, max: 1.0)
          ext_check_number(h, "glossinessFactor", epath, issues, min: 0.0, max: 1.0)
          ext_check_texture_info(h, "diffuseTexture", textures.size, used, epath, issues)
          ext_check_texture_info(h, "specularGlossinessTexture", textures.size, used, epath, issues)
        end
      end
    end

    private KHR_IMPLICIT_SHAPE_TYPES = {"box", "sphere", "capsule", "cylinder"}

    private def self.validate_khr_implicit_shapes(root : Schema::Root, issues : Array(Issue)) : Int32
      h = ext_hash(root, Schema::Extensions::KHR_IMPLICIT_SHAPES, "", issues)
      return 0 unless h
      epath = "extensions.#{Schema::Extensions::KHR_IMPLICIT_SHAPES}"
      ext_check_allowed_keys(h, {"shapes"}, epath, issues)
      shapes = h["shapes"]?.try(&.as_a?)
      unless shapes
        issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.shapes", "KHR_implicit_shapes requires 'shapes' array")
        return 0
      end

      shapes.each_with_index do |s_any, idx|
        spath = "#{epath}.shapes[#{idx}]"
        sh = s_any.as_h?
        unless sh
          issues << Issue.new("error", "EXTENSION_INVALID", spath, "Implicit shape entry must be an object")
          next
        end
        ext_check_allowed_keys(sh, {"type", "box", "sphere", "capsule", "cylinder"}, spath, issues)
        stype = sh["type"]?.try(&.as_s?)
        if stype.nil? || !KHR_IMPLICIT_SHAPE_TYPES.includes?(stype)
          issues << Issue.new("error", "EXTENSION_INVALID", "#{spath}.type", "Implicit shape type must be box, sphere, capsule, or cylinder")
          next
        end

        case stype
        when "box"
          if box = sh["box"]?.try(&.as_h?)
            ext_check_allowed_keys(box, {"size"}, "#{spath}.box", issues)
            if sz = ext_check_vec(box, "size", 3, "#{spath}.box", issues, min: 0.0)
              if sz.any? { |val| val <= 0.0 }
                issues << Issue.new("error", "EXTENSION_INVALID", "#{spath}.box.size", "Box size components must be > 0")
              end
            else
              issues << Issue.new("error", "EXTENSION_INVALID", "#{spath}.box.size", "Box shape requires 'size' vec3")
            end
          else
            issues << Issue.new("error", "EXTENSION_INVALID", "#{spath}.box", "Shape type 'box' requires 'box' object")
          end
        when "sphere"
          if sph = sh["sphere"]?.try(&.as_h?)
            ext_check_allowed_keys(sph, {"radius"}, "#{spath}.sphere", issues)
            if !sph.has_key?("radius")
              issues << Issue.new("error", "EXTENSION_INVALID", "#{spath}.sphere.radius", "Sphere shape requires 'radius'")
            else
              ext_check_number(sph, "radius", "#{spath}.sphere", issues, min: 0.0, strict_min: true)
            end
          else
            issues << Issue.new("error", "EXTENSION_INVALID", "#{spath}.sphere", "Shape type 'sphere' requires 'sphere' object")
          end
        when "capsule", "cylinder"
          if sub = sh[stype]?.try(&.as_h?)
            sub_path = "#{spath}.#{stype}"
            ext_check_allowed_keys(sub, {"height", "radius", "radiusTop", "radiusBottom"}, sub_path, issues)
            if !sub.has_key?("height")
              issues << Issue.new("error", "EXTENSION_INVALID", "#{sub_path}.height", "#{stype} requires 'height'")
            else
              ext_check_number(sub, "height", sub_path, issues, min: 0.0, strict_min: true)
            end
            ext_check_number(sub, "radius", sub_path, issues, min: 0.0, strict_min: true)
            ext_check_number(sub, "radiusTop", sub_path, issues, min: 0.0, strict_min: true)
            ext_check_number(sub, "radiusBottom", sub_path, issues, min: 0.0, strict_min: true)
          else
            issues << Issue.new("error", "EXTENSION_INVALID", "#{spath}.#{stype}", "Shape type '#{stype}' requires '#{stype}' object")
          end
        end
      end

      shapes.size
    end

    private def self.validate_khr_physics_rigid_bodies(
      h : Hash(String, JSON::Any),
      epath : String,
      implicit_shapes_count : Int32,
      nodes_count : Int32,
      meshes_count : Int32,
      issues : Array(Issue),
    ) : Nil
      ext_check_allowed_keys(h, {"motion", "collider", "trigger", "joint"}, epath, issues)
      if motion = h["motion"]?.try(&.as_h?)
        mpath = "#{epath}.motion"
        ext_check_allowed_keys(motion, {"isKinematic", "mass", "centerOfMass", "inertiaDiagonal", "inertiaOrientation", "linearVelocity", "angularVelocity", "gravityFactor"}, mpath, issues)
        ext_check_number(motion, "mass", mpath, issues, min: 0.0)
        ext_check_number(motion, "gravityFactor", mpath, issues)
        ext_check_vec(motion, "centerOfMass", 3, mpath, issues)
        ext_check_vec(motion, "inertiaDiagonal", 3, mpath, issues, min: 0.0)
        ext_check_vec(motion, "inertiaOrientation", 4, mpath, issues)
        ext_check_vec(motion, "linearVelocity", 3, mpath, issues)
        ext_check_vec(motion, "angularVelocity", 3, mpath, issues)
        if kin = motion["isKinematic"]?
          if kin.as_bool?.nil?
            issues << Issue.new("error", "EXTENSION_INVALID", "#{mpath}.isKinematic", "isKinematic must be boolean")
          end
        end
      elsif h.has_key?("motion")
        issues << Issue.new("error", "EXTENSION_INVALID", "#{epath}.motion", "motion must be a JSON object")
      end

      {"collider", "trigger"}.each do |role|
        next unless h.has_key?(role)
        rpath = "#{epath}.#{role}"
        sub = h[role].as_h?
        unless sub
          issues << Issue.new("error", "EXTENSION_INVALID", rpath, "#{role} must be a JSON object")
          next
        end
        if direct_shape = sub["shape"]?
          si = direct_shape.as_i64?
          if si.nil? || si < 0 || si >= implicit_shapes_count
            issues << Issue.new("error", "EXTENSION_INVALID", "#{rpath}.shape", "Implicit shape index #{si} out of bounds (shapes=#{implicit_shapes_count})")
          end
        end
        if geom = sub["geometry"]?.try(&.as_h?)
          gpath = "#{rpath}.geometry"
          if si_any = geom["shape"]?
            si = si_any.as_i64?
            if si.nil? || si < 0 || si >= implicit_shapes_count
              issues << Issue.new("error", "EXTENSION_INVALID", "#{gpath}.shape", "Implicit shape index #{si} out of bounds (shapes=#{implicit_shapes_count})")
            end
          end
          if ni_any = geom["node"]?
            ni = ni_any.as_i64?
            if ni.nil? || ni < 0 || ni >= nodes_count
              issues << Issue.new("error", "EXTENSION_INVALID", "#{gpath}.node", "Collider geometry node index #{ni} out of bounds (nodes=#{nodes_count})")
            end
          end
          if mi_any = geom["mesh"]?
            mi = mi_any.as_i64?
            if mi.nil? || mi < 0 || mi >= meshes_count
              issues << Issue.new("error", "EXTENSION_INVALID", "#{gpath}.mesh", "Collider geometry mesh index #{mi} out of bounds (meshes=#{meshes_count})")
            end
          end
        end
      end
    end

    private def self.validate_khr_gaussian_splatting(
      prim : Schema::Primitive,
      pbase : String,
      buffer_views_count : Int32,
      issues : Array(Issue),
    ) : Nil
      gs = ext_hash(prim, Schema::Extensions::KHR_GAUSSIAN_SPLATTING, pbase, issues)
      spz_info = Schema::Extensions.spz_extension_hash(prim)
      return if gs.nil? && spz_info.nil?

      if gs
        eff_mode = prim.mode || 4
        unless eff_mode == 0
          issues << Issue.new("error", "EXTENSION_INVALID", "#{pbase}.mode", "KHR_gaussian_splatting requires primitive mode 0 (POINTS)")
        end
      end

      if info = spz_info
        ext_name, spz_h, nested = info
        spath = nested ? "#{pbase}.extensions.#{Schema::Extensions::KHR_GAUSSIAN_SPLATTING}.extensions.#{ext_name}" : "#{pbase}.extensions.#{ext_name}"
        bv = spz_h["bufferView"]?.try(&.as_i64?)
        if bv.nil? || bv < 0 || bv >= buffer_views_count
          issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "#{spath}.bufferView", "#{ext_name} bufferView index is missing or out of bounds")
        end
      elsif !prim.attributes.has_key?("POSITION")
        issues << Issue.new("error", "EXTENSION_INVALID", "#{pbase}.attributes", "Uncompressed KHR_gaussian_splatting primitive requires POSITION attribute")
      end
    end
  end
end
