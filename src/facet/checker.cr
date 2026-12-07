require "json"

module Facet
  module Checker
    struct CheckConfig
      getter max_triangles : Int64?
      getter min_triangles : Int64?
      getter max_draw_calls : Int32?
      getter max_texture_size : Int32?
      getter max_file_size : Int64?
      getter? require_pow2 : Bool
      getter? strict : Bool
      getter? deep : Bool
      getter require_nodes : Array(String)
      getter require_animations : Array(String)
      getter? require_normals : Bool
      getter require_uvs : String?
      getter target_length : Float64?
      getter length_axis : Int32
      getter length_tol : Float64
      getter? check_animation_overlaps : Bool
      getter forbid_node_prefixes : Array(String)
      getter require_node_prefixes : Hash(String, Int32)
      getter? check_uv_bounds : Bool
      getter min_uv_utilization : Float64?
      getter? check_degenerate_tris : Bool
      getter? check_textures : Bool
      getter? check_normal_maps : Bool
      getter min_texture_std : Float64
      getter max_uv_overlap : Float64?
      getter min_texel_density : Float64?
      getter max_texel_density : Float64?
      getter? check_non_manifold : Bool

      def initialize(
        @max_triangles : Int64? = nil,
        @min_triangles : Int64? = nil,
        @max_draw_calls : Int32? = nil,
        @max_texture_size : Int32? = nil,
        @max_file_size : Int64? = nil,
        @require_pow2 : Bool = false,
        @strict : Bool = false,
        @deep : Bool = false,
        @require_nodes : Array(String) = [] of String,
        @require_animations : Array(String) = [] of String,
        @require_normals : Bool = false,
        @require_uvs : String? = nil,
        @target_length : Float64? = nil,
        @length_axis : Int32 = 2,
        @length_tol : Float64 = 0.25,
        @check_animation_overlaps : Bool = false,
        @forbid_node_prefixes : Array(String) = [] of String,
        @require_node_prefixes : Hash(String, Int32) = Hash(String, Int32).new,
        @check_uv_bounds : Bool = false,
        @min_uv_utilization : Float64? = nil,
        @check_degenerate_tris : Bool = false,
        @check_textures : Bool = false,
        @check_normal_maps : Bool = false,
        @min_texture_std : Float64 = 0.005,
        @max_uv_overlap : Float64? = nil,
        @min_texel_density : Float64? = nil,
        @max_texel_density : Float64? = nil,
        @check_non_manifold : Bool = false,
      )
      end

      def cache_signature : String
        {
          @max_triangles, @min_triangles, @max_draw_calls, @max_texture_size, @max_file_size,
          @require_pow2, @strict, @deep, @require_nodes, @require_animations, @require_normals,
          @require_uvs, @target_length, @length_axis, @length_tol, @check_animation_overlaps,
          @forbid_node_prefixes, @require_node_prefixes.to_a.sort_by(&.[0]),
          @check_uv_bounds, @min_uv_utilization, @check_degenerate_tris,
          @check_textures, @check_normal_maps, @min_texture_std,
          @max_uv_overlap, @min_texel_density, @max_texel_density, @check_non_manifold,
        }.to_s
      end
    end

    struct Issue
      include JSON::Serializable

      getter severity : String
      getter code : String
      getter path : String
      getter message : String

      def initialize(
        @severity : String,
        @code : String,
        @path : String,
        @message : String,
      )
      end
    end

    struct CheckResult
      include JSON::Serializable

      getter file : String
      getter? passed : Bool
      getter error_count : Int32
      getter warning_count : Int32
      getter issues : Array(Issue)

      def initialize(
        @file : String,
        @passed : Bool,
        @error_count : Int32,
        @warning_count : Int32,
        @issues : Array(Issue),
      )
      end
    end

    def self.check(path : String, config : CheckConfig = CheckConfig.new) : CheckResult
      doc = Document.load(path, strict: false)
      check_document(doc, path, config)
    end

    def self.check_document(doc : Document, file_label : String? = nil, config : CheckConfig = CheckConfig.new) : CheckResult
      issues = [] of Issue
      root = doc.root

      validate_asset(root, issues)
      validate_missing_resources(doc, issues)
      validate_extensions(root, issues)
      validate_buffers(doc, issues)
      validate_buffer_views(root, issues)
      validate_accessors(root, issues)
      validate_meshes(root, issues)
      validate_nodes_and_scenes(root, issues)
      validate_materials_textures_images(doc, issues)
      validate_animations_and_skins(root, issues)
      validate_deep_data(doc, issues) if config.deep?

      report = compute_report_if_needed(doc, config)
      validate_budgets(report, config, issues)
      validate_pipeline_assertions(doc, report, config, issues)

      error_count = issues.count { |i| i.severity == "error" }
      warning_count = issues.count { |i| i.severity == "warning" }
      passed = error_count == 0 && (!config.strict? || warning_count == 0)

      CheckResult.new(
        file: file_label || doc.source_path || "<memory>",
        passed: passed,
        error_count: error_count,
        warning_count: warning_count,
        issues: issues
      )
    end

    def self.parse_count(str : String) : Int64
      s = str.strip.downcase
      raise ArgumentError.new("Empty count value") if s.empty?

      multiplier = 1.0
      num_part = s
      if s.ends_with?("k")
        multiplier = 1_000.0
        num_part = s[0...-1]
      elsif s.ends_with?("m")
        multiplier = 1_000_000.0
        num_part = s[0...-1]
      end

      val = num_part.to_f64?
      raise ArgumentError.new("Invalid count value: #{str}") unless val && val >= 0.0
      (val * multiplier).round.to_i64
    end

    def self.parse_bytes(str : String) : Int64
      s = str.strip
      raise ArgumentError.new("Empty byte size value") if s.empty?

      if md = s.match(/^([0-9]+(?:\.[0-9]+)?)\s*(b|kb|mb|gb|kib|mib|gib)?$/i)
        val = md[1].to_f64
        unit = md[2]?.try(&.downcase) || "b"
        mult = case unit
               when "b"
                 1.0
               when "kb"
                 1_000.0
               when "mb"
                 1_000_000.0
               when "gb"
                 1_000_000_000.0
               when "kib"
                 1024.0
               when "mib"
                 1024.0 * 1024.0
               when "gib"
                 1024.0 * 1024.0 * 1024.0
               else
                 raise ArgumentError.new("Unsupported size unit: #{unit}")
               end
        return (val * mult).round.to_i64
      end

      raise ArgumentError.new("Invalid byte size value: #{str}")
    end

    private def self.validate_asset(root : Schema::Root, issues : Array(Issue)) : Nil
      unless root.asset.version.starts_with?("2.")
        issues << Issue.new("error", "ASSET_VERSION", "asset.version", "Unsupported glTF version '#{root.asset.version}' (expected 2.x)")
      end
    end

    private def self.validate_missing_resources(doc : Document, issues : Array(Issue)) : Nil
      doc.missing_resources.each do |res|
        issues << Issue.new("error", "MISSING_RESOURCE", res, "Referenced external resource could not be loaded: #{res}")
      end

      base = doc.base_dir
      (doc.root.images || [] of Schema::Image).each_with_index do |img, idx|
        next if !img.buffer_view.nil?
        if uri = img.uri
          next if Document.data_uri?(uri)
          if base
            full = File.join(base, URI.decode(uri))
            if !File.exists?(full) || File.directory?(full)
              issues << Issue.new("error", "MISSING_RESOURCE", "images[#{idx}].uri", "Missing external image file: #{uri}")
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

    private def self.compute_report_if_needed(doc : Document, config : CheckConfig) : Inspector::Report?
      need_report = !config.max_triangles.nil? || !config.min_triangles.nil? ||
                    !config.max_draw_calls.nil? || !config.max_texture_size.nil? ||
                    !config.max_file_size.nil? || config.require_pow2? ||
                    !config.target_length.nil? || config.check_animation_overlaps?
      return unless need_report
      Inspector.inspect(doc)
    end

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
        next unless bytes && !bytes.empty?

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

    private def self.validate_deep_data(doc : Document, issues : Array(Issue)) : Nil
      root = doc.root
      views = root.buffer_views || [] of Schema::BufferView
      accessors = root.accessors || [] of Schema::Accessor

      validate_deep_accessors(doc, views, accessors, issues)
      validate_deep_primitive_indices(doc, root, views, accessors, issues)
      validate_deep_normals_and_rotations(doc, root, views, accessors, issues)
      validate_deep_unused(root, issues)
    end

    private def self.validate_deep_accessors(
      doc : Document,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      accessors.each_with_index do |acc, idx|
        next unless AccessorView.valid_component_type?(acc.component_type)
        comp_count = begin
          AccessorView.type_component_count(acc.type)
        rescue ParseError
          next
        end
        comp_size = AccessorView.component_byte_size(acc.component_type)
        elem_size = comp_size * comp_count
        acc_offset = acc.byte_offset || 0

        if bv_idx = acc.buffer_view
          if bv_idx >= 0 && bv_idx < views.size
            bv = views[bv_idx]
            bv_offset = bv.byte_offset || 0
            if (bv_offset % comp_size) != 0 || (acc_offset % comp_size) != 0
              issues << Issue.new(
                "error",
                "ACCESSOR_ALIGNMENT",
                "accessors[#{idx}]",
                "Accessor byte offset (#{bv_offset} + #{acc_offset}) is not aligned to component size #{comp_size}"
              )
            end
          end
        end

        next if acc.count <= 0
        need_minmax = ((min = acc.min) && !min.empty?) || ((max = acc.max) && !max.empty?)
        need_finite = acc.component_type == AccessorView::FLOAT
        next unless need_minmax || need_finite

        actual_min = StaticArray(Float64, 16).new(Float64::INFINITY)
        actual_max = StaticArray(Float64, 16).new(-Float64::INFINITY)
        non_finite_count = 0
        scanned = false

        if acc.sparse.nil?
          if bv_idx = acc.buffer_view
            if bytes = doc.buffer_view_bytes(bv_idx)
              bv = views[bv_idx]
              stride = bv.byte_stride || elem_size
              required_end = acc_offset.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + elem_size.to_i64
              if acc_offset >= 0 && required_end <= bytes.size.to_i64
                scanned = true
                if acc.component_type == AccessorView::FLOAT
                  pos = acc_offset
                  acc.count.times do
                    comp_count.times do |comp|
                      v = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + comp * 4, 4]).to_f64
                      if !v.finite?
                        non_finite_count += 1
                      elsif need_minmax
                        actual_min[comp] = v if v < actual_min[comp]
                        actual_max[comp] = v if v > actual_max[comp]
                      end
                    end
                    pos += stride
                  end
                elsif need_minmax
                  # glTF 2.0 spec §3.7.2.1: accessor min/max store unnormalized component values even when normalized=true
                  pos = acc_offset
                  acc.count.times do
                    comp_count.times do |comp|
                      v = decode_raw_numeric(bytes, pos + comp * comp_size, acc.component_type, false)
                      actual_min[comp] = v if v < actual_min[comp]
                      actual_max[comp] = v if v > actual_max[comp]
                    end
                    pos += stride
                  end
                end
              end
            end
          end
        else
          view = doc.accessor_view(idx)
          if view
            scanned = true
            acc.count.times do |i|
              comp_count.times do |comp|
                v = read_view_component(view, acc.type, i, comp)
                if need_finite && !v.finite?
                  non_finite_count += 1
                elsif need_minmax && v.finite?
                  actual_min[comp] = v if v < actual_min[comp]
                  actual_max[comp] = v if v > actual_max[comp]
                end
              end
            end
          end
        end

        next unless scanned

        if non_finite_count > 0
          issues << Issue.new(
            "error",
            "ACCESSOR_NON_FINITE",
            "accessors[#{idx}]",
            "Accessor contains #{non_finite_count} non-finite (NaN/Inf) float value(s)"
          )
        end

        if non_finite_count == 0
          tol = 1e-4
          if decl_min = acc.min
            if decl_min.size == comp_count
              comp_count.times do |comp|
                if (actual_min[comp] - decl_min[comp]).abs > tol
                  issues << Issue.new(
                    "error",
                    "ACCESSOR_MIN_MAX_MISMATCH",
                    "accessors[#{idx}].min[#{comp}]",
                    "Declared min[#{comp}]=#{decl_min[comp]} differs from actual minimum #{actual_min[comp]}"
                  )
                  break
                end
              end
            end
          end
          if decl_max = acc.max
            if decl_max.size == comp_count
              comp_count.times do |comp|
                if (actual_max[comp] - decl_max[comp]).abs > tol
                  issues << Issue.new(
                    "error",
                    "ACCESSOR_MIN_MAX_MISMATCH",
                    "accessors[#{idx}].max[#{comp}]",
                    "Declared max[#{comp}]=#{decl_max[comp]} differs from actual maximum #{actual_max[comp]}"
                  )
                  break
                end
              end
            end
          end
        end
      end
    end

    private def self.validate_deep_primitive_indices(
      doc : Document,
      root : Schema::Root,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          idx_acc_id = prim.indices
          pos_acc_id = prim.attributes["POSITION"]?
          next unless idx_acc_id && pos_acc_id
          next if idx_acc_id < 0 || idx_acc_id >= accessors.size
          next if pos_acc_id < 0 || pos_acc_id >= accessors.size

          idx_acc = accessors[idx_acc_id]
          pos_acc = accessors[pos_acc_id]
          next unless idx_acc.type == "SCALAR" && idx_acc.count > 0 && pos_acc.count > 0

          comp_type = idx_acc.component_type
          restart_val = case comp_type
                        when AccessorView::UNSIGNED_BYTE
                          255_u32
                        when AccessorView::UNSIGNED_SHORT
                          65535_u32
                        when AccessorView::UNSIGNED_INT
                          UInt32::MAX
                        else
                          next
                        end

          vertex_count = pos_acc.count.to_u32
          oob_count = 0
          restart_count = 0
          first_oob = 0_u32

          if idx_acc.sparse.nil?
            bv_idx = idx_acc.buffer_view
            next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
            bytes = doc.buffer_view_bytes(bv_idx)
            next unless bytes
            bv = views[bv_idx]
            comp_size = AccessorView.component_byte_size(comp_type)
            stride = bv.byte_stride || comp_size
            pos = idx_acc.byte_offset || 0
            required_end = pos.to_i64 + (idx_acc.count.to_i64 - 1_i64) * stride.to_i64 + comp_size.to_i64
            next if pos < 0 || required_end > bytes.size.to_i64

            case comp_type
            when AccessorView::UNSIGNED_BYTE
              idx_acc.count.times do
                v = bytes[pos].to_u32
                if v == restart_val
                  restart_count += 1
                elsif v >= vertex_count
                  first_oob = v if oob_count == 0
                  oob_count += 1
                end
                pos += stride
              end
            when AccessorView::UNSIGNED_SHORT
              idx_acc.count.times do
                v = IO::ByteFormat::LittleEndian.decode(UInt16, bytes[pos, 2]).to_u32
                if v == restart_val
                  restart_count += 1
                elsif v >= vertex_count
                  first_oob = v if oob_count == 0
                  oob_count += 1
                end
                pos += stride
              end
            when AccessorView::UNSIGNED_INT
              idx_acc.count.times do
                v = IO::ByteFormat::LittleEndian.decode(UInt32, bytes[pos, 4])
                if v == restart_val
                  restart_count += 1
                elsif v >= vertex_count
                  first_oob = v if oob_count == 0
                  oob_count += 1
                end
                pos += stride
              end
            end
          else
            view = doc.accessor_view(idx_acc_id)
            next unless view
            idx_acc.count.times do |i|
              v = view.read_index(i)
              if v == restart_val
                restart_count += 1
              elsif v >= vertex_count
                first_oob = v if oob_count == 0
                oob_count += 1
              end
            end
          end

          base_path = "meshes[#{m_idx}].primitives[#{p_idx}].indices"
          if oob_count > 0
            issues << Issue.new(
              "error",
              "PRIMITIVE_INDEX_OOB",
              base_path,
              "#{oob_count} index value(s) out of vertex bounds (first=#{first_oob}, vertexCount=#{vertex_count})"
            )
          end
          if restart_count > 0
            issues << Issue.new(
              "error",
              "PRIMITIVE_INDEX_RESTART",
              base_path,
              "#{restart_count} primitive restart sentinel index value(s) (#{restart_val}) are disallowed in glTF 2.0"
            )
          end
        end
      end
    end

    private def self.validate_deep_normals_and_rotations(
      doc : Document,
      root : Schema::Root,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      normal_accessors = Set(Int32).new
      (root.meshes || [] of Schema::Mesh).each do |mesh|
        mesh.primitives.each do |prim|
          if n_idx = prim.attributes["NORMAL"]?
            normal_accessors << n_idx
          end
        end
      end

      normal_accessors.each do |acc_idx|
        next if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        next unless acc.type == "VEC3" && acc.component_type == AccessorView::FLOAT && acc.count > 0

        zero_count = 0
        non_unit_count = 0

        if acc.sparse.nil?
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          bytes = doc.buffer_view_bytes(bv_idx)
          next unless bytes
          bv = views[bv_idx]
          stride = bv.byte_stride || 12
          pos = acc.byte_offset || 0
          required_end = pos.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + 12_i64
          next if pos < 0 || required_end > bytes.size.to_i64

          acc.count.times do
            nx = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos, 4]).to_f64
            ny = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 4, 4]).to_f64
            nz = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 8, 4]).to_f64
            if nx.finite? && ny.finite? && nz.finite?
              len = ::Math.sqrt(nx * nx + ny * ny + nz * nz)
              if len < 1e-6
                zero_count += 1
              elsif (len - 1.0).abs > 0.01
                non_unit_count += 1
              end
            end
            pos += stride
          end
        else
          view = doc.accessor_view(acc_idx)
          next unless view
          acc.count.times do |i|
            n = view.read_vec3(i)
            next unless n.x.finite? && n.y.finite? && n.z.finite?
            len = n.length
            if len < 1e-6
              zero_count += 1
            elsif (len - 1.0).abs > 0.01
              non_unit_count += 1
            end
          end
        end

        if zero_count > 0
          issues << Issue.new("error", "NON_UNIT_NORMAL", "accessors[#{acc_idx}]", "#{zero_count} zero-length normal vector(s)")
        elsif non_unit_count > 0
          issues << Issue.new("warning", "NON_UNIT_NORMAL", "accessors[#{acc_idx}]", "#{non_unit_count} non-unit normal vector(s)")
        end
      end

      (root.nodes || [] of Schema::Node).each_with_index do |node, n_idx|
        if rot = node.rotation
          if rot.size == 4
            len = ::Math.sqrt(rot[0] * rot[0] + rot[1] * rot[1] + rot[2] * rot[2] + rot[3] * rot[3])
            if (len - 1.0).abs > 0.005
              issues << Issue.new("error", "NON_UNIT_ROTATION", "nodes[#{n_idx}].rotation", "Quaternion rotation is not unit length (length=#{len.round(6)})")
            end
          end
        end
      end
    end

    private def self.validate_deep_unused(root : Schema::Root, issues : Array(Issue)) : Nil
      r = Transforms::GraphRefs.analyze_reachability(root)

      check_unused_array(root.meshes, r.meshes, "meshes", issues)
      check_unused_array(root.materials, r.materials, "materials", issues)
      check_unused_array(root.textures, r.textures, "textures", issues)
      check_unused_array(root.images, r.images, "images", issues)
      check_unused_array(root.samplers, r.samplers, "samplers", issues)
      check_unused_array(root.accessors, r.accessors, "accessors", issues)
      check_unused_array(root.buffer_views, r.buffer_views, "bufferViews", issues)
    end

    private def self.check_unused_array(items : Array?, reachable : Set(Int32), label : String, issues : Array(Issue)) : Nil
      return unless items
      items.size.times do |idx|
        unless reachable.includes?(idx)
          issues << Issue.new("warning", "UNUSED_OBJECT", "#{label}[#{idx}]", "Unused #{label} entry #{idx}")
        end
      end
    end

    private def self.decode_raw_numeric(bytes : Bytes, offset : Int32, comp_type : Int32, normalized : Bool) : Float64
      case comp_type
      when AccessorView::UNSIGNED_BYTE
        v = bytes[offset].to_f64
        normalized ? (v / 255.0) : v
      when AccessorView::BYTE
        v = bytes[offset].to_i8!.to_f64
        normalized ? ::Math.max(v / 127.0, -1.0) : v
      when AccessorView::UNSIGNED_SHORT
        v = IO::ByteFormat::LittleEndian.decode(UInt16, bytes[offset, 2]).to_f64
        normalized ? (v / 65535.0) : v
      when AccessorView::SHORT
        v = IO::ByteFormat::LittleEndian.decode(Int16, bytes[offset, 2]).to_f64
        normalized ? ::Math.max(v / 32767.0, -1.0) : v
      when AccessorView::UNSIGNED_INT
        IO::ByteFormat::LittleEndian.decode(UInt32, bytes[offset, 4]).to_f64
      else
        0.0
      end
    end

    private def self.read_view_component(view : AccessorView, acc_type : String, index : Int32, comp : Int32) : Float64
      case acc_type
      when "SCALAR"
        view.read_scalar(index)
      when "VEC2"
        v = view.read_vec2(index)
        comp == 0 ? v.x : v.y
      when "VEC3"
        v = view.read_vec3(index)
        comp == 0 ? v.x : (comp == 1 ? v.y : v.z)
      when "VEC4"
        v = view.read_vec4(index)
        case comp
        when 0 then v.x
        when 1 then v.y
        when 2 then v.z
        else        v.w
        end
      else
        0.0
      end
    end
  end
end
