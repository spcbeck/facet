module Facet
  module Checker
    private ALLOWED_ALPHA_MODES         = {"OPAQUE", "MASK", "BLEND"}
    private ALLOWED_MAG_FILTERS         = {9728, 9729}
    private ALLOWED_MIN_FILTERS         = {9728, 9729, 9984, 9985, 9986, 9987}
    private ALLOWED_WRAP_MODES          = {33071, 33648, 10497}
    private ALLOWED_ANIM_INTERPOLATIONS = {"LINEAR", "STEP", "CUBICSPLINE"}
    private ALLOWED_ANIM_PATHS          = {"translation", "rotation", "scale", "weights", "pointer"}

    private def self.check_unmapped(obj, path : String, issues : Array(Issue)) : Nil
      obj.json_unmapped.each_key do |key|
        issues << Issue.new("warning", "UNEXPECTED_PROPERTY", "#{path}.#{key}", "Unexpected property '#{key}'")
      end
    end

    private def self.check_tex_info_unmapped(tex_info : Schema::TextureRef?, path : String, issues : Array(Issue)) : Nil
      return unless tex_info
      case tex_info
      when Schema::TextureInfo
        check_unmapped(tex_info, path, issues)
      when Schema::NormalTextureInfo
        check_unmapped(tex_info, path, issues)
      when Schema::OcclusionTextureInfo
        check_unmapped(tex_info, path, issues)
      end
    end

    private def self.validate_unexpected_properties(root : Schema::Root, issues : Array(Issue)) : Nil
      root.json_unmapped.each_key do |key|
        issues << Issue.new("warning", "UNEXPECTED_PROPERTY", key, "Unexpected property '#{key}'")
      end
      check_unmapped(root.asset, "asset", issues)

      (root.scenes || [] of Schema::Scene).each_with_index { |sc, i| check_unmapped(sc, "scenes[#{i}]", issues) }
      (root.nodes || [] of Schema::Node).each_with_index { |n, i| check_unmapped(n, "nodes[#{i}]", issues) }

      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        check_unmapped(mesh, "meshes[#{m_idx}]", issues)
        mesh.primitives.each_with_index do |prim, p_idx|
          check_unmapped(prim, "meshes[#{m_idx}].primitives[#{p_idx}]", issues)
        end
      end

      (root.accessors || [] of Schema::Accessor).each_with_index do |acc, i|
        check_unmapped(acc, "accessors[#{i}]", issues)
        if sp = acc.sparse
          check_unmapped(sp, "accessors[#{i}].sparse", issues)
          check_unmapped(sp.indices, "accessors[#{i}].sparse.indices", issues)
          check_unmapped(sp.values, "accessors[#{i}].sparse.values", issues)
        end
      end

      (root.buffer_views || [] of Schema::BufferView).each_with_index { |bv, i| check_unmapped(bv, "bufferViews[#{i}]", issues) }
      (root.buffers || [] of Schema::Buffer).each_with_index { |buf, i| check_unmapped(buf, "buffers[#{i}]", issues) }

      (root.materials || [] of Schema::Material).each_with_index do |mat, i|
        base = "materials[#{i}]"
        check_unmapped(mat, base, issues)
        if pbr = mat.pbr_metallic_roughness
          check_unmapped(pbr, "#{base}.pbrMetallicRoughness", issues)
          check_tex_info_unmapped(pbr.base_color_texture, "#{base}.pbrMetallicRoughness.baseColorTexture", issues)
          check_tex_info_unmapped(pbr.metallic_roughness_texture, "#{base}.pbrMetallicRoughness.metallicRoughnessTexture", issues)
        end
        check_tex_info_unmapped(mat.normal_texture, "#{base}.normalTexture", issues)
        check_tex_info_unmapped(mat.occlusion_texture, "#{base}.occlusionTexture", issues)
        check_tex_info_unmapped(mat.emissive_texture, "#{base}.emissiveTexture", issues)
      end

      (root.textures || [] of Schema::Texture).each_with_index { |t, i| check_unmapped(t, "textures[#{i}]", issues) }
      (root.images || [] of Schema::Image).each_with_index { |img, i| check_unmapped(img, "images[#{i}]", issues) }
      (root.samplers || [] of Schema::Sampler).each_with_index { |smp, i| check_unmapped(smp, "samplers[#{i}]", issues) }
      (root.skins || [] of Schema::Skin).each_with_index { |sk, i| check_unmapped(sk, "skins[#{i}]", issues) }

      (root.cameras || [] of Schema::Camera).each_with_index do |cam, i|
        check_unmapped(cam, "cameras[#{i}]", issues)
        if persp = cam.perspective
          check_unmapped(persp, "cameras[#{i}].perspective", issues)
        end
        if ortho = cam.orthographic
          check_unmapped(ortho, "cameras[#{i}].orthographic", issues)
        end
      end

      (root.animations || [] of Schema::Animation).each_with_index do |anim, a_idx|
        check_unmapped(anim, "animations[#{a_idx}]", issues)
        anim.channels.each_with_index do |ch, c_idx|
          check_unmapped(ch, "animations[#{a_idx}].channels[#{c_idx}]", issues)
          check_unmapped(ch.target, "animations[#{a_idx}].channels[#{c_idx}].target", issues)
        end
        anim.samplers.each_with_index do |smp, s_idx|
          check_unmapped(smp, "animations[#{a_idx}].samplers[#{s_idx}]", issues)
        end
      end
    end

    private def self.validate_vec_prop(vals : Array(Float64)?, expected_len : Int32, path : String, label : String, issues : Array(Issue)) : Bool
      return true unless vals
      if vals.size != expected_len
        issues << Issue.new("error", "NODE_PROPERTY_LENGTH", path, "Node #{label} must have #{expected_len} elements (got #{vals.size})")
        return false
      end
      if vals.any? { |v| !v.finite? }
        issues << Issue.new("error", "NODE_PROPERTY_LENGTH", path, "Node #{label} contains non-finite value")
        return false
      end
      true
    end

    private def self.validate_nodes_spec(root : Schema::Root, issues : Array(Issue)) : Nil
      nodes = root.nodes || [] of Schema::Node
      meshes = root.meshes || [] of Schema::Mesh

      nodes.each_with_index do |node, idx|
        base = "nodes[#{idx}]"
        has_matrix = !node.matrix.nil?
        has_trs = !node.translation.nil? || !node.rotation.nil? || !node.scale.nil?
        if has_matrix && has_trs
          issues << Issue.new("error", "NODE_MATRIX_TRS", base, "Node cannot define both 'matrix' and TRS properties (translation/rotation/scale)")
        end

        if mat = node.matrix
          if validate_vec_prop(mat, 16, "#{base}.matrix", "matrix", issues)
            # Column-major 4x4 matrix: bottom row is indices 3, 7, 11, 15.
            if (mat[3]).abs > 1e-5 || (mat[7]).abs > 1e-5 || (mat[11]).abs > 1e-5 || (mat[15] - 1.0).abs > 1e-5
              issues << Issue.new("error", "NODE_MATRIX_NON_TRS", "#{base}.matrix", "Node matrix bottom row must be [0, 0, 0, 1]")
            else
              det3 = mat[0] * (mat[5] * mat[10] - mat[9] * mat[6]) -
                     mat[4] * (mat[1] * mat[10] - mat[9] * mat[2]) +
                     mat[8] * (mat[1] * mat[6] - mat[5] * mat[2])
              if det3.abs < 1e-12
                issues << Issue.new("error", "NODE_MATRIX_NON_TRS", "#{base}.matrix", "Node matrix upper-left 3x3 is singular (non-invertible)")
              end
            end
          end
        end

        validate_vec_prop(node.translation, 3, "#{base}.translation", "translation", issues)
        validate_vec_prop(node.rotation, 4, "#{base}.rotation", "rotation", issues)
        validate_vec_prop(node.scale, 3, "#{base}.scale", "scale", issues)

        if !node.skin.nil? && node.mesh.nil?
          issues << Issue.new("error", "NODE_SKIN_NO_MESH", "#{base}.skin", "Node defines 'skin' without a 'mesh'")
        end

        if weights = node.weights
          if weights.any? { |w| !w.finite? }
            issues << Issue.new("error", "NODE_WEIGHTS_LENGTH", "#{base}.weights", "Node weights contain non-finite value")
          elsif m_idx = node.mesh
            if m_idx >= 0 && m_idx < meshes.size
              target_count = meshes[m_idx].primitives.first?.try(&.targets.try(&.size)) || 0
              if weights.size != target_count
                issues << Issue.new("error", "NODE_WEIGHTS_LENGTH", "#{base}.weights", "Node weights length (#{weights.size}) does not match mesh morph target count (#{target_count})")
              end
            end
          else
            issues << Issue.new("error", "NODE_WEIGHTS_LENGTH", "#{base}.weights", "Node defines 'weights' without a 'mesh'")
          end
        end
      end
    end

    private def self.valid_primitive_attribute_format?(semantic : String, acc : Schema::Accessor, quantized : Bool) : Bool
      ct = acc.component_type
      norm = acc.normalized == true
      tp = acc.type

      case semantic
      when "POSITION"
        return false unless tp == "VEC3"
        return true if ct == AccessorView::FLOAT && !norm
        quantized && [AccessorView::BYTE, AccessorView::UNSIGNED_BYTE, AccessorView::SHORT, AccessorView::UNSIGNED_SHORT].includes?(ct)
      when "NORMAL"
        return false unless tp == "VEC3"
        return true if ct == AccessorView::FLOAT && !norm
        quantized && norm && [AccessorView::BYTE, AccessorView::SHORT].includes?(ct)
      when "TANGENT"
        return false unless tp == "VEC4"
        return true if ct == AccessorView::FLOAT && !norm
        quantized && norm && [AccessorView::BYTE, AccessorView::SHORT].includes?(ct)
      when .starts_with?("TEXCOORD_")
        return false unless tp == "VEC2"
        return true if ct == AccessorView::FLOAT && !norm
        return true if norm && [AccessorView::UNSIGNED_BYTE, AccessorView::UNSIGNED_SHORT].includes?(ct)
        quantized && [AccessorView::BYTE, AccessorView::UNSIGNED_BYTE, AccessorView::SHORT, AccessorView::UNSIGNED_SHORT].includes?(ct)
      when .starts_with?("COLOR_")
        return false unless tp == "VEC3" || tp == "VEC4"
        (ct == AccessorView::FLOAT && !norm) || (norm && [AccessorView::UNSIGNED_BYTE, AccessorView::UNSIGNED_SHORT].includes?(ct))
      when .starts_with?("JOINTS_")
        tp == "VEC4" && !norm && [AccessorView::UNSIGNED_BYTE, AccessorView::UNSIGNED_SHORT].includes?(ct)
      when .starts_with?("WEIGHTS_")
        tp == "VEC4" && ((ct == AccessorView::FLOAT && !norm) || (norm && [AccessorView::UNSIGNED_BYTE, AccessorView::UNSIGNED_SHORT].includes?(ct)))
      else
        true
      end
    end

    private def self.material_has_normal_map?(mat : Schema::Material) : Bool
      return true unless mat.normal_texture.nil?
      if cc = mat.extensions.try(&.["KHR_materials_clearcoat"]?.try(&.as_h?))
        return true if cc.has_key?("clearcoatNormalTexture")
      end
      false
    end

    private def self.validate_primitives_spec(root : Schema::Root, issues : Array(Issue)) : Nil
      accessors = root.accessors || [] of Schema::Accessor
      materials = root.materials || [] of Schema::Material
      quantized = (root.extensions_used || [] of String).includes?(Schema::Extensions::KHR_MESH_QUANTIZATION)
      checked_pos_min_max = Set(Int32).new

      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          base = "meshes[#{m_idx}].primitives[#{p_idx}]"
          if mode = prim.mode
            if mode < 0 || mode > 6
              issues << Issue.new("error", "MESH_PRIMITIVE_MODE", "#{base}.mode", "Invalid primitive mode #{mode} (expected 0..6)")
            end
          end

          expected_count : Int32? = nil
          prim.attributes.each do |semantic, acc_idx|
            next if acc_idx < 0 || acc_idx >= accessors.size
            acc = accessors[acc_idx]

            if expected_count.nil?
              expected_count = acc.count
            elsif acc.count != expected_count
              issues << Issue.new("error", "MESH_PRIMITIVE_ATTRIBUTES_COUNT", "#{base}.attributes.#{semantic}", "Attribute accessor count (#{acc.count}) differs from sibling attribute count (#{expected_count})")
            end

            unless valid_primitive_attribute_format?(semantic, acc, quantized)
              issues << Issue.new("error", "MESH_PRIMITIVE_ATTRIBUTE_TYPE", "#{base}.attributes.#{semantic}", "Invalid attribute accessor format (#{acc.type}, componentType=#{acc.component_type}, normalized=#{acc.normalized == true}) for #{semantic}")
            end

            if semantic == "POSITION" && !checked_pos_min_max.includes?(acc_idx)
              checked_pos_min_max << acc_idx
              min_ok = acc.min.try(&.size) == 3
              max_ok = acc.max.try(&.size) == 3
              unless min_ok && max_ok
                issues << Issue.new("error", "ACCESSOR_POSITION_MIN_MAX", "accessors[#{acc_idx}]", "POSITION accessor must define 3-element 'min' and 'max' arrays")
              end
            end
          end

          if targets = prim.targets
            pos_count = prim.attributes["POSITION"]?.try { |pi| (pi >= 0 && pi < accessors.size) ? accessors[pi].count : nil }
            targets.each_with_index do |target_map, t_idx|
              target_map.each do |semantic, acc_idx|
                t_path = "#{base}.targets[#{t_idx}].#{semantic}"
                if acc_idx < 0 || acc_idx >= accessors.size
                  issues << Issue.new("error", "MESH_PRIMITIVE_TARGETS", t_path, "Morph target accessor index #{acc_idx} out of bounds")
                  next
                end
                unless semantic.starts_with?("_") || semantic == "POSITION" || semantic == "NORMAL" || semantic == "TANGENT"
                  issues << Issue.new("error", "MESH_PRIMITIVE_TARGETS", t_path, "Morph target attribute '#{semantic}' must be POSITION, NORMAL, TANGENT, or custom '_'-prefixed")
                end
                if pos_count && accessors[acc_idx].count != pos_count
                  issues << Issue.new("error", "MESH_PRIMITIVE_TARGETS", t_path, "Morph target accessor count (#{accessors[acc_idx].count}) differs from POSITION count (#{pos_count})")
                end
              end
            end
          end

          if mat_idx = prim.material
            if mat_idx >= 0 && mat_idx < materials.size
              mat = materials[mat_idx]
              if !prim.attributes.has_key?("TANGENT") && material_has_normal_map?(mat)
                issues << Issue.new("warning", "MESH_PRIMITIVE_GENERATED_TANGENT_SPACE", "#{base}.material", "Material requires a tangent space but primitive has no TANGENT attribute")
              end
              validate_primitive_material_tex_coords(prim, mat, base, issues)
            end
          end
        end
      end
    end

    private def self.validate_primitive_material_tex_coords(
      prim : Schema::Primitive,
      mat : Schema::Material,
      base : String,
      issues : Array(Issue),
    ) : Nil
      check_ref = ->(tex_info : Schema::TextureRef?, slot : String) do
        return unless tex_info
        tc = case tex_info
             when Schema::TextureInfo          then tex_info.tex_coord
             when Schema::NormalTextureInfo    then tex_info.tex_coord
             when Schema::OcclusionTextureInfo then tex_info.tex_coord
             end
        if tt_tc = tex_info.extensions.try(&.[Schema::Extensions::KHR_TEXTURE_TRANSFORM]?.try(&.as_h?.try(&.["texCoord"]?.try(&.as_i?))))
          tc = tt_tc
        end
        if tc && tc > 0
          attr = "TEXCOORD_#{tc}"
          unless prim.attributes.has_key?(attr)
            issues << Issue.new(
              "error",
              "MESH_PRIMITIVE_TOO_FEW_TEXCOORDS",
              "#{base}.attributes",
              "Material #{slot} references texCoord #{tc}, but primitive is missing #{attr}"
            )
          end
        end
      end

      if pbr = mat.pbr_metallic_roughness
        check_ref.call(pbr.base_color_texture, "pbrMetallicRoughness.baseColorTexture")
        check_ref.call(pbr.metallic_roughness_texture, "pbrMetallicRoughness.metallicRoughnessTexture")
      end
      check_ref.call(mat.normal_texture, "normalTexture")
      check_ref.call(mat.occlusion_texture, "occlusionTexture")
      check_ref.call(mat.emissive_texture, "emissiveTexture")
    end

    private def self.check_unit_factor_array(arr : Array(Float64)?, expected_len : Int32, path : String, label : String, issues : Array(Issue)) : Nil
      return unless arr
      if arr.size != expected_len
        issues << Issue.new("error", "MATERIAL_FACTOR_RANGE", path, "#{label} must have #{expected_len} components (got #{arr.size})")
        return
      end
      if arr.any? { |v| !v.finite? || v < 0.0 || v > 1.0 }
        issues << Issue.new("error", "MATERIAL_FACTOR_RANGE", path, "#{label} components must be in [0, 1]")
      end
    end

    private def self.check_tex_coord_non_neg(tex_info : Schema::TextureRef?, path : String, issues : Array(Issue)) : Nil
      return unless tex_info
      tc = case tex_info
           when Schema::TextureInfo          then tex_info.tex_coord
           when Schema::NormalTextureInfo    then tex_info.tex_coord
           when Schema::OcclusionTextureInfo then tex_info.tex_coord
           end
      if tc && tc < 0
        issues << Issue.new("error", "MATERIAL_FACTOR_RANGE", "#{path}.texCoord", "texCoord must be >= 0 (got #{tc})")
      end
    end

    private def self.validate_materials_samplers_cameras_spec(root : Schema::Root, issues : Array(Issue)) : Nil
      (root.materials || [] of Schema::Material).each_with_index do |mat, idx|
        base = "materials[#{idx}]"
        alpha_mode = mat.alpha_mode || "OPAQUE"
        if !ALLOWED_ALPHA_MODES.includes?(alpha_mode)
          issues << Issue.new("error", "MATERIAL_ALPHA_MODE", "#{base}.alphaMode", "Invalid alphaMode '#{alpha_mode}' (expected OPAQUE, MASK, or BLEND)")
        end
        if cutoff = mat.alpha_cutoff
          if !cutoff.finite? || cutoff < 0.0
            issues << Issue.new("error", "MATERIAL_ALPHA_CUTOFF", "#{base}.alphaCutoff", "alphaCutoff must be >= 0 (got #{cutoff})")
          elsif alpha_mode != "MASK"
            issues << Issue.new("warning", "MATERIAL_ALPHA_CUTOFF", "#{base}.alphaCutoff", "alphaCutoff is only used when alphaMode is 'MASK'")
          end
        end

        check_unit_factor_array(mat.emissive_factor, 3, "#{base}.emissiveFactor", "emissiveFactor", issues)
        if pbr = mat.pbr_metallic_roughness
          check_unit_factor_array(pbr.base_color_factor, 4, "#{base}.pbrMetallicRoughness.baseColorFactor", "baseColorFactor", issues)
          if mf = pbr.metallic_factor
            if !mf.finite? || mf < 0.0 || mf > 1.0
              issues << Issue.new("error", "MATERIAL_FACTOR_RANGE", "#{base}.pbrMetallicRoughness.metallicFactor", "metallicFactor must be in [0, 1] (got #{mf})")
            end
          end
          if rf = pbr.roughness_factor
            if !rf.finite? || rf < 0.0 || rf > 1.0
              issues << Issue.new("error", "MATERIAL_FACTOR_RANGE", "#{base}.pbrMetallicRoughness.roughnessFactor", "roughnessFactor must be in [0, 1] (got #{rf})")
            end
          end
          check_tex_coord_non_neg(pbr.base_color_texture, "#{base}.pbrMetallicRoughness.baseColorTexture", issues)
          check_tex_coord_non_neg(pbr.metallic_roughness_texture, "#{base}.pbrMetallicRoughness.metallicRoughnessTexture", issues)
        end

        if occ = mat.occlusion_texture
          check_tex_coord_non_neg(occ, "#{base}.occlusionTexture", issues)
          if str = occ.strength
            if !str.finite? || str < 0.0 || str > 1.0
              issues << Issue.new("error", "MATERIAL_FACTOR_RANGE", "#{base}.occlusionTexture.strength", "occlusionTexture.strength must be in [0, 1] (got #{str})")
            end
          end
        end
        check_tex_coord_non_neg(mat.normal_texture, "#{base}.normalTexture", issues)
        check_tex_coord_non_neg(mat.emissive_texture, "#{base}.emissiveTexture", issues)
      end

      (root.samplers || [] of Schema::Sampler).each_with_index do |smp, idx|
        base = "samplers[#{idx}]"
        if mag = smp.mag_filter
          unless ALLOWED_MAG_FILTERS.includes?(mag)
            issues << Issue.new("error", "SAMPLER_FILTER", "#{base}.magFilter", "Invalid magFilter #{mag}")
          end
        end
        if min = smp.min_filter
          unless ALLOWED_MIN_FILTERS.includes?(min)
            issues << Issue.new("error", "SAMPLER_FILTER", "#{base}.minFilter", "Invalid minFilter #{min}")
          end
        end
        if ws = smp.wrap_s
          unless ALLOWED_WRAP_MODES.includes?(ws)
            issues << Issue.new("error", "SAMPLER_WRAP", "#{base}.wrapS", "Invalid wrapS #{ws}")
          end
        end
        if wt = smp.wrap_t
          unless ALLOWED_WRAP_MODES.includes?(wt)
            issues << Issue.new("error", "SAMPLER_WRAP", "#{base}.wrapT", "Invalid wrapT #{wt}")
          end
        end
      end

      (root.cameras || [] of Schema::Camera).each_with_index do |cam, idx|
        base = "cameras[#{idx}]"
        case cam.type
        when "perspective"
          if !cam.orthographic.nil? || cam.perspective.nil?
            issues << Issue.new("error", "CAMERA_TYPE", base, "Perspective camera must define 'perspective' and not 'orthographic'")
          end
          if persp = cam.perspective
            if !persp.yfov.finite? || persp.yfov <= 0.0
              issues << Issue.new("error", "CAMERA_PARAMS", "#{base}.perspective.yfov", "yfov must be > 0")
            end
            if !persp.znear.finite? || persp.znear <= 0.0
              issues << Issue.new("error", "CAMERA_PARAMS", "#{base}.perspective.znear", "znear must be > 0")
            end
            if ar = persp.aspect_ratio
              issues << Issue.new("error", "CAMERA_PARAMS", "#{base}.perspective.aspectRatio", "aspectRatio must be > 0") if !ar.finite? || ar <= 0.0
            end
            if zf = persp.zfar
              issues << Issue.new("error", "CAMERA_PARAMS", "#{base}.perspective.zfar", "zfar must be > znear") if !zf.finite? || zf <= persp.znear
            end
          end
        when "orthographic"
          if !cam.perspective.nil? || cam.orthographic.nil?
            issues << Issue.new("error", "CAMERA_TYPE", base, "Orthographic camera must define 'orthographic' and not 'perspective'")
          end
          if ortho = cam.orthographic
            if !ortho.xmag.finite? || ortho.xmag == 0.0 || !ortho.ymag.finite? || ortho.ymag == 0.0
              issues << Issue.new("error", "CAMERA_PARAMS", "#{base}.orthographic", "xmag and ymag must be non-zero finite values")
            end
            if !ortho.znear.finite? || ortho.znear < 0.0
              issues << Issue.new("error", "CAMERA_PARAMS", "#{base}.orthographic.znear", "znear must be >= 0")
            end
            if !ortho.zfar.finite? || ortho.zfar <= ortho.znear
              issues << Issue.new("error", "CAMERA_PARAMS", "#{base}.orthographic.zfar", "zfar must be > znear")
            end
          end
        else
          issues << Issue.new("error", "CAMERA_TYPE", "#{base}.type", "Invalid camera type '#{cam.type}' (expected 'perspective' or 'orthographic')")
        end
      end

      (root.images || [] of Schema::Image).each_with_index do |img, idx|
        if !img.uri.nil? && !img.buffer_view.nil?
          issues << Issue.new("error", "IMAGE_BOTH_SOURCES", "images[#{idx}]", "Image cannot define both 'uri' and 'bufferView'")
        end
      end
    end

    private def self.validate_animations_and_skins_spec(root : Schema::Root, issues : Array(Issue)) : Nil
      accessors = root.accessors || [] of Schema::Accessor
      nodes = root.nodes || [] of Schema::Node
      meshes = root.meshes || [] of Schema::Mesh
      used = root.extensions_used || [] of String

      (root.skins || [] of Schema::Skin).each_with_index do |skin, s_idx|
        base = "skins[#{s_idx}]"
        if skin.joints.empty?
          issues << Issue.new("error", "SKIN_EMPTY_JOINTS", "#{base}.joints", "Skin must contain at least one joint")
        end
        if ibm = skin.inverse_bind_matrices
          if ibm >= 0 && ibm < accessors.size
            acc = accessors[ibm]
            if acc.type != "MAT4" || acc.component_type != AccessorView::FLOAT || acc.normalized == true
              issues << Issue.new("error", "SKIN_IBM_FORMAT", "#{base}.inverseBindMatrices", "inverseBindMatrices accessor must be non-normalized MAT4 FLOAT")
            end
            if acc.count < skin.joints.size
              issues << Issue.new("error", "SKIN_IBM_FORMAT", "#{base}.inverseBindMatrices", "inverseBindMatrices count (#{acc.count}) is smaller than joints count (#{skin.joints.size})")
            end
          end
        end
      end

      (root.animations || [] of Schema::Animation).each_with_index do |anim, a_idx|
        anim.samplers.each_with_index do |smp, s_idx|
          s_path = "animations[#{a_idx}].samplers[#{s_idx}]"
          interp = smp.interpolation || "LINEAR"
          unless ALLOWED_ANIM_INTERPOLATIONS.includes?(interp)
            issues << Issue.new("error", "ANIMATION_INTERPOLATION", "#{s_path}.interpolation", "Invalid interpolation '#{interp}'")
          end
          if smp.input >= 0 && smp.input < accessors.size
            in_acc = accessors[smp.input]
            if in_acc.type != "SCALAR" || in_acc.component_type != AccessorView::FLOAT
              issues << Issue.new("error", "ANIMATION_SAMPLER_INPUT", "#{s_path}.input", "Animation sampler input must be SCALAR FLOAT")
            end
            unless in_acc.min.try(&.size) == 1 && in_acc.max.try(&.size) == 1
              issues << Issue.new("error", "ANIMATION_SAMPLER_INPUT", "#{s_path}.input", "Animation sampler input accessor must declare 'min' and 'max'")
            end
          end
        end

        seen_targets = Set({Int32, String}).new
        anim.channels.each_with_index do |ch, c_idx|
          c_path = "animations[#{a_idx}].channels[#{c_idx}]"
          t_path = ch.target.path
          unless ALLOWED_ANIM_PATHS.includes?(t_path)
            issues << Issue.new("error", "ANIMATION_CHANNEL_PATH", "#{c_path}.target.path", "Invalid animation target path '#{t_path}'")
            next
          end
          if t_path == "pointer" && !used.includes?("KHR_animation_pointer")
            issues << Issue.new("error", "ANIMATION_CHANNEL_PATH", "#{c_path}.target.path", "Animation target path 'pointer' requires KHR_animation_pointer in extensionsUsed")
          end

          if n_idx = ch.target.node
            if t_path != "pointer"
              pair = {n_idx, t_path}
              if seen_targets.includes?(pair)
                issues << Issue.new("error", "ANIMATION_CHANNEL_DUPLICATE", c_path, "Duplicate animation channel targeting node #{n_idx} path '#{t_path}'")
              else
                seen_targets << pair
              end
            end
          end

          next if ch.sampler < 0 || ch.sampler >= anim.samplers.size
          smp = anim.samplers[ch.sampler]
          next if smp.input < 0 || smp.input >= accessors.size || smp.output < 0 || smp.output >= accessors.size
          in_acc = accessors[smp.input]
          out_acc = accessors[smp.output]
          interp = smp.interpolation || "LINEAR"
          spline_mult = (interp == "CUBICSPLINE") ? 3 : 1

          case t_path
          when "translation", "scale"
            if out_acc.type != "VEC3" || out_acc.component_type != AccessorView::FLOAT
              issues << Issue.new("error", "ANIMATION_SAMPLER_OUTPUT", "#{c_path}.sampler", "Sampler output for '#{t_path}' must be VEC3 FLOAT")
            end
            expected_out = in_acc.count * spline_mult
            if out_acc.count != expected_out
              issues << Issue.new("error", "ANIMATION_SAMPLER_OUTPUT", "#{c_path}.sampler", "Sampler output count (#{out_acc.count}) does not match expected #{expected_out}")
            end
          when "rotation"
            valid_rot = out_acc.type == "VEC4" && (
              (out_acc.component_type == AccessorView::FLOAT && out_acc.normalized != true) ||
              (out_acc.normalized == true && [AccessorView::BYTE, AccessorView::UNSIGNED_BYTE, AccessorView::SHORT, AccessorView::UNSIGNED_SHORT].includes?(out_acc.component_type))
            )
            unless valid_rot
              issues << Issue.new("error", "ANIMATION_SAMPLER_OUTPUT", "#{c_path}.sampler", "Sampler output for 'rotation' must be VEC4 FLOAT or normalized integer")
            end
            expected_out = in_acc.count * spline_mult
            if out_acc.count != expected_out
              issues << Issue.new("error", "ANIMATION_SAMPLER_OUTPUT", "#{c_path}.sampler", "Sampler output count (#{out_acc.count}) does not match expected #{expected_out}")
            end
          when "weights"
            valid_w = out_acc.type == "SCALAR" && (
              (out_acc.component_type == AccessorView::FLOAT && out_acc.normalized != true) ||
              (out_acc.normalized == true && [AccessorView::BYTE, AccessorView::UNSIGNED_BYTE, AccessorView::SHORT, AccessorView::UNSIGNED_SHORT].includes?(out_acc.component_type))
            )
            unless valid_w
              issues << Issue.new("error", "ANIMATION_SAMPLER_OUTPUT", "#{c_path}.sampler", "Sampler output for 'weights' must be SCALAR FLOAT or normalized integer")
            end
            if n_idx = ch.target.node
              if n_idx >= 0 && n_idx < nodes.size
                if m_idx = nodes[n_idx].mesh
                  if m_idx >= 0 && m_idx < meshes.size
                    morph_count = meshes[m_idx].primitives.first?.try(&.targets.try(&.size)) || 0
                    if morph_count > 0
                      expected_out = in_acc.count * spline_mult * morph_count
                      if out_acc.count != expected_out
                        issues << Issue.new("error", "ANIMATION_SAMPLER_OUTPUT", "#{c_path}.sampler", "Sampler output count (#{out_acc.count}) does not match expected #{expected_out}")
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
