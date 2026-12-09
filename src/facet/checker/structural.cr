module Facet
  module Checker
    private def self.validate_asset(root : Schema::Root, issues : Array(Issue)) : Nil
      unless root.asset.version.starts_with?("2.")
        issues << Issue.new("error", "ASSET_VERSION", "asset.version", "Unsupported glTF version '#{root.asset.version}' (expected 2.x)")
      end
    end

    private def self.validate_missing_resources(doc : Document, issues : Array(Issue)) : Nil
      doc.unsafe_resources.each do |(path, msg)|
        issues << Issue.new("error", "UNSAFE_URI", path, msg)
      end

      doc.missing_resources.each do |res|
        issues << Issue.new("error", "MISSING_RESOURCE", res, "Referenced external resource could not be loaded: #{res}")
      end

      base = doc.base_dir
      (doc.root.images || [] of Schema::Image).each_with_index do |img, idx|
        next if !img.buffer_view.nil?
        if uri = img.uri
          next if Document.data_uri?(uri)
          if base
            begin
              full = Document.resolve_uri_path(base, uri)
              if !File.exists?(full) || File.directory?(full)
                issues << Issue.new("error", "MISSING_RESOURCE", "images[#{idx}].uri", "Missing external image file: #{uri}")
              end
            rescue ex : ValidationError
              issues << Issue.new("error", "UNSAFE_URI", "images[#{idx}].uri", ex.message || "Unsafe external image URI: #{uri}")
            end
          else
            issues << Issue.new("error", "MISSING_RESOURCE", "images[#{idx}].uri", "Cannot resolve relative image URI without base directory: #{uri}")
          end
        end
      end
    end

    private def self.validate_extensions(root : Schema::Root, issues : Array(Issue)) : Nil
      used = root.extensions_used || [] of String
      required = root.extensions_required || [] of String
      required.each_with_index do |ext, idx|
        unless used.includes?(ext)
          issues << Issue.new("error", "EXTENSIONS_REQUIRED", "extensionsRequired[#{idx}]", "Required extension '#{ext}' must also appear in extensionsUsed")
        end
      end
    end

    private def self.validate_buffers(doc : Document, issues : Array(Issue)) : Nil
      (doc.root.buffers || [] of Schema::Buffer).each_with_index do |buf, idx|
        if buf.byte_length <= 0
          issues << Issue.new("error", "BUFFER_BYTE_LENGTH", "buffers[#{idx}].byteLength", "Buffer byteLength must be > 0 (got #{buf.byte_length})")
        end
        next if Document.meshopt_fallback_buffer?(buf)
        if actual = doc.buffer_bytes(idx)
          if actual.size < buf.byte_length
            issues << Issue.new("error", "BUFFER_BYTE_LENGTH", "buffers[#{idx}]", "Resolved buffer size (#{actual.size} bytes) is smaller than declared byteLength (#{buf.byte_length})")
          end
        end
      end
    end

    private def self.validate_buffer_views(root : Schema::Root, issues : Array(Issue)) : Nil
      buffers = root.buffers || [] of Schema::Buffer
      (root.buffer_views || [] of Schema::BufferView).each_with_index do |view, idx|
        if view.buffer < 0 || view.buffer >= buffers.size
          issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}].buffer", "Buffer index #{view.buffer} out of bounds (buffers=#{buffers.size})")
          next
        end
        offset = view.byte_offset || 0
        if offset < 0
          issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}].byteOffset", "byteOffset must be >= 0 (got #{offset})")
        end
        if view.byte_length <= 0
          issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}].byteLength", "byteLength must be > 0 (got #{view.byte_length})")
        end
        buf_len = buffers[view.buffer].byte_length
        if offset.to_i64 + view.byte_length.to_i64 > buf_len.to_i64
          issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}]", "BufferView [#{offset}..#{offset.to_i64 + view.byte_length}) exceeds buffer[#{view.buffer}].byteLength (#{buf_len})")
        end
        if meshopt = view.extensions.try(&.["EXT_meshopt_compression"]?.try(&.as_h?))
          mbuf = meshopt["buffer"]?.try(&.as_i64?.try(&.to_i32))
          moff = meshopt["byteOffset"]?.try(&.as_i64?) || 0_i64
          mlen = meshopt["byteLength"]?.try(&.as_i64?)
          mstride = meshopt["byteStride"]?.try(&.as_i64?)
          mcount = meshopt["count"]?.try(&.as_i64?)
          if mbuf.nil? || mbuf < 0 || mbuf >= buffers.size
            issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}].extensions.EXT_meshopt_compression.buffer", "Compressed buffer index out of bounds")
          elsif mlen.nil? || mlen <= 0 || moff < 0 || moff + mlen > buffers[mbuf].byte_length.to_i64
            issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}].extensions.EXT_meshopt_compression", "Compressed byte range exceeds buffer[#{mbuf}].byteLength")
          end
          if mstride.nil? || mstride <= 0 || mcount.nil? || mcount <= 0 || mstride * mcount != view.byte_length.to_i64
            issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}].extensions.EXT_meshopt_compression", "Compressed byteStride*count must equal bufferView.byteLength")
          end
        end
        if stride = view.byte_stride
          if stride < 4 || stride > 252 || (stride % 4) != 0
            issues << Issue.new("error", "BUFFER_VIEW_BOUNDS", "bufferViews[#{idx}].byteStride", "byteStride #{stride} must be a multiple of 4 in range 4..252")
          end
        end
      end
    end

    private def self.validate_accessors(root : Schema::Root, issues : Array(Issue)) : Nil
      views = root.buffer_views || [] of Schema::BufferView
      (root.accessors || [] of Schema::Accessor).each_with_index do |acc, idx|
        unless AccessorView.valid_component_type?(acc.component_type)
          issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].componentType", "Invalid componentType #{acc.component_type}")
          next
        end

        comp_count = begin
          AccessorView.type_component_count(acc.type)
        rescue ParseError
          issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].type", "Invalid accessor type '#{acc.type}'")
          next
        end

        if acc.count <= 0
          issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].count", "Accessor count must be > 0 (got #{acc.count})")
        end

        elem_size = AccessorView.component_byte_size(acc.component_type) * comp_count
        offset = acc.byte_offset || 0
        if offset < 0
          issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].byteOffset", "Accessor byteOffset must be >= 0 (got #{offset})")
        end

        if bv_idx = acc.buffer_view
          if bv_idx < 0 || bv_idx >= views.size
            issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].bufferView", "bufferView index #{bv_idx} out of bounds (bufferViews=#{views.size})")
          elsif acc.count > 0
            bv = views[bv_idx]
            stride = bv.byte_stride || elem_size
            required_end = offset.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + elem_size.to_i64
            if required_end > bv.byte_length.to_i64
              issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}]", "Accessor span (#{required_end} bytes) exceeds bufferView[#{bv_idx}].byteLength (#{bv.byte_length})")
            end
          end
        end

        if sparse = acc.sparse
          if sparse.count <= 0 || sparse.count > acc.count
            issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].sparse.count", "Sparse count #{sparse.count} invalid for accessor count #{acc.count}")
          end
          s_idx_bv = sparse.indices.buffer_view
          if s_idx_bv < 0 || s_idx_bv >= views.size
            issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].sparse.indices.bufferView", "bufferView index #{s_idx_bv} out of bounds")
          elsif ![AccessorView::UNSIGNED_BYTE, AccessorView::UNSIGNED_SHORT, AccessorView::UNSIGNED_INT].includes?(sparse.indices.component_type)
            issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].sparse.indices.componentType", "Invalid sparse index componentType #{sparse.indices.component_type}")
          else
            idx_span = (sparse.indices.byte_offset || 0).to_i64 + sparse.count.to_i64 * AccessorView.component_byte_size(sparse.indices.component_type).to_i64
            if idx_span > views[s_idx_bv].byte_length.to_i64
              issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].sparse.indices", "Sparse indices exceed bufferView[#{s_idx_bv}].byteLength")
            end
          end

          s_val_bv = sparse.values.buffer_view
          if s_val_bv < 0 || s_val_bv >= views.size
            issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].sparse.values.bufferView", "bufferView index #{s_val_bv} out of bounds")
          else
            val_span = (sparse.values.byte_offset || 0).to_i64 + sparse.count.to_i64 * elem_size.to_i64
            if val_span > views[s_val_bv].byte_length.to_i64
              issues << Issue.new("error", "ACCESSOR_BOUNDS", "accessors[#{idx}].sparse.values", "Sparse values exceed bufferView[#{s_val_bv}].byteLength")
            end
          end
        end
      end
    end

    private def self.validate_meshes(root : Schema::Root, issues : Array(Issue)) : Nil
      accessors = root.accessors || [] of Schema::Accessor
      materials = root.materials || [] of Schema::Material

      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          base = "meshes[#{m_idx}].primitives[#{p_idx}]"
          unless prim.attributes.has_key?("POSITION")
            issues << Issue.new("warning", "MESH_PRIMITIVE_REFS", "#{base}.attributes", "Primitive is missing POSITION attribute")
          end

          prim.attributes.each do |attr_name, acc_idx|
            if acc_idx < 0 || acc_idx >= accessors.size
              issues << Issue.new("error", "MESH_PRIMITIVE_REFS", "#{base}.attributes.#{attr_name}", "Accessor index #{acc_idx} out of bounds")
            end
          end

          if idx_acc = prim.indices
            if idx_acc < 0 || idx_acc >= accessors.size
              issues << Issue.new("error", "MESH_PRIMITIVE_REFS", "#{base}.indices", "Indices accessor index #{idx_acc} out of bounds")
            else
              acc = accessors[idx_acc]
              unless acc.type == "SCALAR"
                issues << Issue.new("error", "MESH_PRIMITIVE_REFS", "#{base}.indices", "Indices accessor must have type SCALAR (got #{acc.type})")
              end
              unless [AccessorView::UNSIGNED_BYTE, AccessorView::UNSIGNED_SHORT, AccessorView::UNSIGNED_INT].includes?(acc.component_type)
                issues << Issue.new("error", "MESH_PRIMITIVE_REFS", "#{base}.indices", "Indices accessor componentType #{acc.component_type} must be UNSIGNED_BYTE/UNSIGNED_SHORT/UNSIGNED_INT")
              end
            end
          end

          if mat_idx = prim.material
            if mat_idx < 0 || mat_idx >= materials.size
              issues << Issue.new("error", "MESH_PRIMITIVE_REFS", "#{base}.material", "Material index #{mat_idx} out of bounds")
            end
          end
        end
      end
    end

    private def self.validate_nodes_and_scenes(root : Schema::Root, issues : Array(Issue)) : Nil
      nodes = root.nodes || [] of Schema::Node
      meshes = root.meshes || [] of Schema::Mesh
      cameras = root.cameras || [] of Schema::Camera
      skins = root.skins || [] of Schema::Skin
      scenes = root.scenes || [] of Schema::Scene

      parent_counts = Array(Int32).new(nodes.size, 0)

      nodes.each_with_index do |node, idx|
        if m = node.mesh
          if m < 0 || m >= meshes.size
            issues << Issue.new("error", "NODE_REFS", "nodes[#{idx}].mesh", "Mesh index #{m} out of bounds")
          end
        end
        if c = node.camera
          if c < 0 || c >= cameras.size
            issues << Issue.new("error", "NODE_REFS", "nodes[#{idx}].camera", "Camera index #{c} out of bounds")
          end
        end
        if s = node.skin
          if s < 0 || s >= skins.size
            issues << Issue.new("error", "NODE_REFS", "nodes[#{idx}].skin", "Skin index #{s} out of bounds")
          end
        end
        if children = node.children
          children.each_with_index do |child_idx, c_pos|
            if child_idx < 0 || child_idx >= nodes.size
              issues << Issue.new("error", "NODE_REFS", "nodes[#{idx}].children[#{c_pos}]", "Child node index #{child_idx} out of bounds")
            else
              parent_counts[child_idx] += 1
            end
          end
        end
      end

      parent_counts.each_with_index do |cnt, idx|
        if cnt > 1
          issues << Issue.new("error", "NODE_REFS", "nodes[#{idx}]", "Node #{idx} has #{cnt} parents (must be a tree/forest)")
        end
      end

      # DFS cycle check: 0 = unvisited, 1 = visiting, 2 = visited
      state = Array(Int32).new(nodes.size, 0)
      cycle_reported = Set(Int32).new
      nodes.size.times do |i|
        if state[i] == 0
          dfs_cycle(nodes, i, state, cycle_reported, issues)
        end
      end

      if default_scene = root.scene
        if default_scene < 0 || default_scene >= scenes.size
          issues << Issue.new("error", "SCENE_REFS", "scene", "Default scene index #{default_scene} out of bounds")
        end
      end

      scenes.each_with_index do |scene, s_idx|
        (scene.nodes || [] of Int32).each_with_index do |n_idx, r_pos|
          if n_idx < 0 || n_idx >= nodes.size
            issues << Issue.new("error", "SCENE_REFS", "scenes[#{s_idx}].nodes[#{r_pos}]", "Scene root node index #{n_idx} out of bounds")
          end
        end
      end
    end

    private def self.dfs_cycle(
      nodes : Array(Schema::Node),
      node_idx : Int32,
      state : Array(Int32),
      cycle_reported : Set(Int32),
      issues : Array(Issue),
    ) : Nil
      state[node_idx] = 1
      if children = nodes[node_idx].children
        children.each do |child_idx|
          next if child_idx < 0 || child_idx >= nodes.size
          if state[child_idx] == 1
            unless cycle_reported.includes?(child_idx)
              cycle_reported << child_idx
              issues << Issue.new("error", "NODE_CYCLE", "nodes[#{node_idx}].children", "Cycle detected involving node #{child_idx}")
            end
          elsif state[child_idx] == 0
            dfs_cycle(nodes, child_idx, state, cycle_reported, issues)
          end
        end
      end
      state[node_idx] = 2
    end

    private def self.validate_materials_textures_images(doc : Document, issues : Array(Issue)) : Nil
      root = doc.root
      textures = root.textures || [] of Schema::Texture
      images = root.images || [] of Schema::Image
      samplers = root.samplers || [] of Schema::Sampler
      views = root.buffer_views || [] of Schema::BufferView

      (root.materials || [] of Schema::Material).each_with_index do |mat, idx|
        if pbr = mat.pbr_metallic_roughness
          check_tex_ref(pbr.base_color_texture.try(&.index), textures.size, "materials[#{idx}].pbrMetallicRoughness.baseColorTexture.index", issues)
          check_tex_ref(pbr.metallic_roughness_texture.try(&.index), textures.size, "materials[#{idx}].pbrMetallicRoughness.metallicRoughnessTexture.index", issues)
        end
        check_tex_ref(mat.normal_texture.try(&.index), textures.size, "materials[#{idx}].normalTexture.index", issues)
        check_tex_ref(mat.occlusion_texture.try(&.index), textures.size, "materials[#{idx}].occlusionTexture.index", issues)
        check_tex_ref(mat.emissive_texture.try(&.index), textures.size, "materials[#{idx}].emissiveTexture.index", issues)
      end

      textures.each_with_index do |tex, idx|
        if src = tex.source
          if src < 0 || src >= images.size
            issues << Issue.new("error", "TEXTURE_REFS", "textures[#{idx}].source", "Image index #{src} out of bounds")
          end
        end
        if smp = tex.sampler
          if smp < 0 || smp >= samplers.size
            issues << Issue.new("error", "TEXTURE_REFS", "textures[#{idx}].sampler", "Sampler index #{smp} out of bounds")
          end
        end
      end

      images.each_with_index do |img, idx|
        has_uri = !img.uri.nil?
        has_bv = !img.buffer_view.nil?
        if !has_uri && !has_bv
          issues << Issue.new("error", "IMAGE_SOURCE", "images[#{idx}]", "Image must define either uri or bufferView")
        end
        if bv = img.buffer_view
          if bv < 0 || bv >= views.size
            issues << Issue.new("error", "IMAGE_SOURCE", "images[#{idx}].bufferView", "bufferView index #{bv} out of bounds")
          end
          if img.mime_type.nil?
            issues << Issue.new("error", "IMAGE_SOURCE", "images[#{idx}].mimeType", "Image with bufferView must define mimeType")
          end
        end
      end
    end

    private def self.check_tex_ref(tex_idx : Int32?, count : Int32, path : String, issues : Array(Issue)) : Nil
      return unless idx = tex_idx
      if idx < 0 || idx >= count
        issues << Issue.new("error", "MATERIAL_REFS", path, "Texture index #{idx} out of bounds")
      end
    end

    private def self.validate_animations_and_skins(root : Schema::Root, issues : Array(Issue)) : Nil
      nodes = root.nodes || [] of Schema::Node
      accessors = root.accessors || [] of Schema::Accessor

      (root.animations || [] of Schema::Animation).each_with_index do |anim, a_idx|
        anim.samplers.each_with_index do |smp, s_idx|
          if smp.input < 0 || smp.input >= accessors.size
            issues << Issue.new("error", "ANIMATION_REFS", "animations[#{a_idx}].samplers[#{s_idx}].input", "Input accessor index #{smp.input} out of bounds")
          end
          if smp.output < 0 || smp.output >= accessors.size
            issues << Issue.new("error", "ANIMATION_REFS", "animations[#{a_idx}].samplers[#{s_idx}].output", "Output accessor index #{smp.output} out of bounds")
          end
        end

        anim.channels.each_with_index do |channel, c_idx|
          if channel.sampler < 0 || channel.sampler >= anim.samplers.size
            issues << Issue.new("error", "ANIMATION_REFS", "animations[#{a_idx}].channels[#{c_idx}].sampler", "Sampler index #{channel.sampler} out of bounds")
          end
          if target_node = channel.target.node
            if target_node < 0 || target_node >= nodes.size
              issues << Issue.new("error", "ANIMATION_REFS", "animations[#{a_idx}].channels[#{c_idx}].target.node", "Target node index #{target_node} out of bounds")
            end
          end
        end
      end

      (root.skins || [] of Schema::Skin).each_with_index do |skin, s_idx|
        if ibm = skin.inverse_bind_matrices
          if ibm < 0 || ibm >= accessors.size
            issues << Issue.new("error", "SKIN_REFS", "skins[#{s_idx}].inverseBindMatrices", "Accessor index #{ibm} out of bounds")
          end
        end
        if skel = skin.skeleton
          if skel < 0 || skel >= nodes.size
            issues << Issue.new("error", "SKIN_REFS", "skins[#{s_idx}].skeleton", "Skeleton node index #{skel} out of bounds")
          end
        end
        skin.joints.each_with_index do |j_idx, j_pos|
          if j_idx < 0 || j_idx >= nodes.size
            issues << Issue.new("error", "SKIN_REFS", "skins[#{s_idx}].joints[#{j_pos}]", "Joint node index #{j_idx} out of bounds")
          end
        end
      end
    end
  end
end
