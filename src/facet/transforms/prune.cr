require "json"

module Facet
  module Transforms
    struct PruneReport
      include JSON::Serializable

      getter nodes_removed : Int32
      getter meshes_removed : Int32
      getter materials_removed : Int32
      getter textures_removed : Int32
      getter images_removed : Int32
      getter samplers_removed : Int32
      getter accessors_removed : Int32
      getter buffer_views_removed : Int32
      getter animations_removed : Int32
      getter skins_removed : Int32
      getter cameras_removed : Int32
      getter extensions_stripped : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @nodes_removed : Int32,
        @meshes_removed : Int32,
        @materials_removed : Int32,
        @textures_removed : Int32,
        @images_removed : Int32,
        @samplers_removed : Int32,
        @accessors_removed : Int32,
        @buffer_views_removed : Int32,
        @animations_removed : Int32,
        @skins_removed : Int32,
        @cameras_removed : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @extensions_stripped : Int32 = 0,
      )
      end
    end

    module Prune
      def self.apply(
        doc : Document,
        strip_default_extensions : Bool = false,
        preserve_materials : Array(String) = [] of String,
        preserve_nodes : Array(String) = [] of String,
      ) : PruneReport
        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)

        r = GraphRefs.analyze_reachability(root, preserve_materials: preserve_materials, preserve_nodes: preserve_nodes)

        nodes_kept, node_map, nodes_removed = compact_array(root.nodes, r.nodes)
        meshes_kept, mesh_map, meshes_removed = compact_array(root.meshes, r.meshes)
        materials_kept, mat_map, materials_removed = compact_array(root.materials, r.materials)
        textures_kept, tex_map, textures_removed = compact_array(root.textures, r.textures)
        images_kept, img_map, images_removed = compact_array(root.images, r.images)
        samplers_kept, smp_map, samplers_removed = compact_array(root.samplers, r.samplers)
        accessors_kept, acc_map, accessors_removed = compact_array(root.accessors, r.accessors)
        views_kept, bv_map, buffer_views_removed = compact_array(root.buffer_views, r.buffer_views)
        anims_kept, _, animations_removed = compact_array(root.animations, r.animations)
        skins_kept, skin_map, skins_removed = compact_array(root.skins, r.skins)
        cameras_kept, cam_map, cameras_removed = compact_array(root.cameras, r.cameras)

        # Remap scenes -> nodes
        if scenes = root.scenes
          scenes.each do |scene|
            if sc_nodes = scene.nodes
              scene.nodes = sc_nodes.compact_map { |old| node_map[old]? }
            end
          end
        end

        # Remap nodes -> children, mesh, camera, skin
        if nodes_kept
          nodes_kept.each do |node|
            if children = node.children
              remapped = children.compact_map { |old| node_map[old]? }
              node.children = remapped.empty? ? nil : remapped
            end
            if m = node.mesh
              node.mesh = mesh_map[m]?
            end
            if c = node.camera
              node.camera = cam_map[c]?
            end
            if s = node.skin
              node.skin = skin_map[s]?
            end
            GraphRefs.remap_node_extension_accessors(node.extensions, acc_map)
            GraphRefs.remap_node_extension_meshes(node.extensions, mesh_map)
            GraphRefs.remap_node_extension_nodes(node.extensions, node_map)
          end
        end

        # Remap skins -> joints, skeleton, inverseBindMatrices
        if skins_kept
          skins_kept.each do |skin|
            skin.joints = skin.joints.compact_map { |old| node_map[old]? }
            if skel = skin.skeleton
              skin.skeleton = node_map[skel]?
            end
            if ibm = skin.inverse_bind_matrices
              skin.inverse_bind_matrices = acc_map[ibm]?
            end
          end
        end

        # Remap animations -> channels & samplers
        if anims_kept
          anims_kept.each do |anim|
            anim.samplers.each do |smp|
              if mapped_in = acc_map[smp.input]?
                smp.input = mapped_in
              end
              if mapped_out = acc_map[smp.output]?
                smp.output = mapped_out
              end
            end
            anim.channels = anim.channels.select do |channel|
              if tn = channel.target.node
                if mapped_node = node_map[tn]?
                  channel.target.node = mapped_node
                  true
                else
                  false
                end
              else
                true
              end
            end
          end
        end

        # Remap meshes -> primitives -> attributes, indices, targets, material, draco bufferView
        if meshes_kept
          meshes_kept.each do |mesh|
            mesh.primitives.each do |prim|
              new_attrs = Hash(String, Int32).new(initial_capacity: prim.attributes.size)
              prim.attributes.each do |attr, old_acc|
                if mapped = acc_map[old_acc]?
                  new_attrs[attr] = mapped
                end
              end
              prim.attributes = new_attrs

              if idx = prim.indices
                prim.indices = acc_map[idx]?
              end

              if targets = prim.targets
                prim.targets = targets.map do |tgt|
                  new_t = Hash(String, Int32).new(initial_capacity: tgt.size)
                  tgt.each do |k, old_acc|
                    if mapped = acc_map[old_acc]?
                      new_t[k] = mapped
                    end
                  end
                  new_t
                end
              end

              if mat = prim.material
                prim.material = mat_map[mat]?
              end

              GraphRefs.remap_primitive_extension_materials(prim.extensions, mat_map)
              GraphRefs.remap_primitive_extension_buffer_views(prim.extensions, bv_map)
            end
          end
        end

        # Remap materials -> core & extension textures
        if materials_kept
          materials_kept.each do |mat|
            if pbr = mat.pbr_metallic_roughness
              GraphRefs.remap_tex_info(pbr.base_color_texture, tex_map)
              GraphRefs.remap_tex_info(pbr.metallic_roughness_texture, tex_map)
            end
            GraphRefs.remap_tex_info(mat.normal_texture, tex_map)
            GraphRefs.remap_tex_info(mat.occlusion_texture, tex_map)
            GraphRefs.remap_tex_info(mat.emissive_texture, tex_map)
            GraphRefs.remap_material_extension_textures(mat.extensions, tex_map)
          end
        end

        # Remap textures -> source, sampler, extension sources
        if textures_kept
          textures_kept.each do |tex|
            if src = tex.source
              tex.source = img_map[src]?
            end
            if smp = tex.sampler
              tex.sampler = smp_map[smp]?
            end
            GraphRefs.remap_texture_extension_sources(tex.extensions, img_map)
          end
        end

        # Remap images -> bufferView (and snapshot external/data-URI bytes if needed before buffer compaction)
        if images_kept
          images_kept.each do |img|
            if bv = img.buffer_view
              img.buffer_view = bv_map[bv]?
            end
          end
        end

        # Remap accessors -> bufferView & sparse
        if accessors_kept
          accessors_kept.each do |acc|
            if bv = acc.buffer_view
              acc.buffer_view = bv_map[bv]?
            end
            if sparse = acc.sparse
              if mapped_i = bv_map[sparse.indices.buffer_view]?
                sparse.indices.buffer_view = mapped_i
              end
              if mapped_v = bv_map[sparse.values.buffer_view]?
                sparse.values.buffer_view = mapped_v
              end
            end
          end
        end

        root.nodes = nodes_kept
        root.meshes = meshes_kept
        root.materials = materials_kept
        root.textures = textures_kept
        root.images = images_kept
        root.samplers = samplers_kept
        root.accessors = accessors_kept
        root.buffer_views = views_kept
        root.animations = anims_kept
        root.skins = skins_kept
        root.cameras = cameras_kept

        ext_stripped = strip_default_extensions ? strip_default_extensions!(doc) : 0

        GraphRefs.compact_buffers(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        PruneReport.new(
          nodes_removed: nodes_removed,
          meshes_removed: meshes_removed,
          materials_removed: materials_removed,
          textures_removed: textures_removed,
          images_removed: images_removed,
          samplers_removed: samplers_removed,
          accessors_removed: accessors_removed,
          buffer_views_removed: buffer_views_removed,
          animations_removed: animations_removed,
          skins_removed: skins_removed,
          cameras_removed: cameras_removed,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          extensions_stripped: ext_stripped
        )
      end

      def self.strip_default_extensions!(doc : Document) : Int32
        root = doc.root
        stripped = 0
        if mats = root.materials
          mats.each do |mat|
            exts = mat.extensions
            next if exts.nil? || exts.empty?

            to_remove = [] of String
            exts.each do |name, val|
              h = val.as_h?
              next unless h
              case name
              when "KHR_materials_ior"
                ior = h["ior"]?.try(&.as_f?)
                if h.empty? || (h.size == 1 && !ior.nil? && (ior - 1.5).abs <= 1e-5)
                  to_remove << name
                end
              when "KHR_materials_specular"
                has_tex = h.has_key?("specularTexture") || h.has_key?("specularColorTexture")
                unless has_tex
                  sf = h["specularFactor"]?.try(&.as_f?)
                  scf = h["specularColorFactor"]?.try(&.as_a?)
                  sf_ok = sf.nil? || (sf - 1.0).abs <= 1e-5
                  scf_ok = if arr = scf
                             arr.size == 3 && arr.all? { |el| (v = el.as_f?) && (v - 1.0).abs <= 1e-5 }
                           else
                             true
                           end
                  allowed_only = h.keys.all? { |k| k == "specularFactor" || k == "specularColorFactor" }
                  if h.empty? || (allowed_only && sf_ok && scf_ok)
                    to_remove << name
                  end
                end
              when "KHR_materials_emissive_strength"
                es = h["emissiveStrength"]?.try(&.as_f?)
                if h.empty? || (h.size == 1 && !es.nil? && (es - 1.0).abs <= 1e-5)
                  to_remove << name
                end
              when "KHR_materials_clearcoat"
                has_tex = h.has_key?("clearcoatTexture") || h.has_key?("clearcoatRoughnessTexture") || h.has_key?("clearcoatNormalTexture")
                unless has_tex
                  cf = h["clearcoatFactor"]?.try(&.as_f?)
                  if h.empty? || cf.nil? || cf.abs <= 1e-5
                    to_remove << name
                  end
                end
              end
            end

            unless to_remove.empty?
              to_remove.each do |k|
                exts.delete(k)
                stripped += 1
              end
              mat.extensions = nil if exts.empty?
            end
          end
        end

        clean_extensions_used!(root)
        stripped
      end

      def self.clean_extensions_used!(root : Schema::Root) : Nil
        active_exts = Set(String).new
        collect_exts(root.extensions, active_exts)
        (root.scenes || [] of Schema::Scene).each { |s| collect_exts(s.extensions, active_exts) }
        (root.nodes || [] of Schema::Node).each { |n| collect_exts(n.extensions, active_exts) }
        (root.meshes || [] of Schema::Mesh).each do |m|
          collect_exts(m.extensions, active_exts)
          m.primitives.each { |p| collect_exts(p.extensions, active_exts) }
        end
        (root.materials || [] of Schema::Material).each do |mat|
          collect_exts(mat.extensions, active_exts)
          if pbr = mat.pbr_metallic_roughness
            collect_exts(pbr.extensions, active_exts)
            collect_tex_exts(pbr.base_color_texture, active_exts)
            collect_tex_exts(pbr.metallic_roughness_texture, active_exts)
          end
          collect_tex_exts(mat.normal_texture, active_exts)
          collect_tex_exts(mat.occlusion_texture, active_exts)
          collect_tex_exts(mat.emissive_texture, active_exts)
        end
        (root.textures || [] of Schema::Texture).each { |t| collect_exts(t.extensions, active_exts) }
        (root.images || [] of Schema::Image).each { |i| collect_exts(i.extensions, active_exts) }
        (root.samplers || [] of Schema::Sampler).each { |s| collect_exts(s.extensions, active_exts) }
        (root.accessors || [] of Schema::Accessor).each { |a| collect_exts(a.extensions, active_exts) }
        (root.buffer_views || [] of Schema::BufferView).each { |bv| collect_exts(bv.extensions, active_exts) }
        (root.buffers || [] of Schema::Buffer).each { |b| collect_exts(b.extensions, active_exts) }
        (root.animations || [] of Schema::Animation).each do |a|
          collect_exts(a.extensions, active_exts)
          a.samplers.each { |s| collect_exts(s.extensions, active_exts) }
          a.channels.each do |c|
            collect_exts(c.extensions, active_exts)
            collect_exts(c.target.extensions, active_exts)
          end
        end
        (root.skins || [] of Schema::Skin).each { |s| collect_exts(s.extensions, active_exts) }
        (root.cameras || [] of Schema::Camera).each { |c| collect_exts(c.extensions, active_exts) }

        if used = root.extensions_used
          filtered = used.select { |e| active_exts.includes?(e) }
          root.extensions_used = filtered.empty? ? nil : filtered
        end
        if req = root.extensions_required
          filtered_req = req.select { |e| active_exts.includes?(e) }
          root.extensions_required = filtered_req.empty? ? nil : filtered_req
        end
      end

      private def self.collect_exts(exts : Hash(String, JSON::Any)?, out_set : Set(String)) : Nil
        return unless exts
        exts.each_key { |k| out_set << k }
      end

      private def self.collect_tex_exts(info : Schema::TextureRef?, out_set : Set(String)) : Nil
        return unless info
        collect_exts(info.extensions, out_set)
      end

      private def self.compact_array(items : Array(T)?, keep : Set(Int32)) : {Array(T)?, Hash(Int32, Int32), Int32} forall T
        remap = Hash(Int32, Int32).new
        return {nil, remap, 0} unless items

        kept = [] of T
        items.each_with_index do |item, old_idx|
          if keep.includes?(old_idx)
            remap[old_idx] = kept.size
            kept << item
          end
        end
        removed = items.size - kept.size
        {kept.empty? ? nil : kept, remap, removed}
      end
    end
  end
end
