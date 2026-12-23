require "json"

module Facet
  module Transforms
    module GraphRefs
      class Reachability
        getter nodes : Set(Int32) = Set(Int32).new
        getter meshes : Set(Int32) = Set(Int32).new
        getter materials : Set(Int32) = Set(Int32).new
        getter textures : Set(Int32) = Set(Int32).new
        getter images : Set(Int32) = Set(Int32).new
        getter samplers : Set(Int32) = Set(Int32).new
        getter accessors : Set(Int32) = Set(Int32).new
        getter buffer_views : Set(Int32) = Set(Int32).new
        getter animations : Set(Int32) = Set(Int32).new
        getter skins : Set(Int32) = Set(Int32).new
        getter cameras : Set(Int32) = Set(Int32).new
      end

      def self.analyze_reachability(
        root : Schema::Root,
        preserve_materials : Array(String) = [] of String,
        preserve_nodes : Array(String) = [] of String,
      ) : Reachability
        r = Reachability.new
        nodes = root.nodes || [] of Schema::Node
        meshes = root.meshes || [] of Schema::Mesh
        materials = root.materials || [] of Schema::Material
        textures = root.textures || [] of Schema::Texture
        images = root.images || [] of Schema::Image
        samplers = root.samplers || [] of Schema::Sampler
        accessors = root.accessors || [] of Schema::Accessor
        skins = root.skins || [] of Schema::Skin
        cameras = root.cameras || [] of Schema::Camera
        scenes = root.scenes

        seed_nodes = if scenes && !scenes.empty?
                       list = [] of Int32
                       scenes.each do |scene|
                         scene.nodes.try(&.each { |node_idx| list << node_idx })
                       end
                       list
                     else
                       (0...nodes.size).to_a
                     end

        p_nodes = preserve_nodes.reject(&.empty?)
        nodes.each_with_index do |node, idx|
          if UE5.preserved_node_name?(node.name) ||
             (!p_nodes.empty? && name_matches_any?(node.name, p_nodes))
            seed_nodes << idx
          end
        end

        queue = [] of Int32
        seed_nodes.each do |n_idx|
          if n_idx >= 0 && n_idx < nodes.size && !r.nodes.includes?(n_idx)
            r.nodes << n_idx
            queue << n_idx
          end
        end

        while !queue.empty?
          n_idx = queue.pop
          node = nodes[n_idx]
          if c_idx = node.camera
            r.cameras << c_idx if c_idx >= 0 && c_idx < cameras.size
          end
          if m_idx = node.mesh
            r.meshes << m_idx if m_idx >= 0 && m_idx < meshes.size
          end
          if s_idx = node.skin
            r.skins << s_idx if s_idx >= 0 && s_idx < skins.size
          end
          collect_node_extension_accessors(node.extensions, r.accessors, accessors.size)
          collect_node_extension_meshes(node.extensions, r.meshes, meshes.size)
          collect_node_extension_nodes(node.extensions, nodes.size).each do |ref_n|
            unless r.nodes.includes?(ref_n)
              r.nodes << ref_n
              queue << ref_n
            end
          end
          if children = node.children
            children.each do |child_idx|
              if child_idx >= 0 && child_idx < nodes.size && !r.nodes.includes?(child_idx)
                r.nodes << child_idx
                queue << child_idx
              end
            end
          end
        end

        # Mark skin joints, skeleton, and inverseBindMatrices
        r.skins.to_a.each do |skin_idx|
          skin = skins[skin_idx]
          if ibm = skin.inverse_bind_matrices
            r.accessors << ibm if ibm >= 0 && ibm < accessors.size
          end
          if skel = skin.skeleton
            if skel >= 0 && skel < nodes.size && !r.nodes.includes?(skel)
              r.nodes << skel
            end
          end
          skin.joints.each do |j_idx|
            if j_idx >= 0 && j_idx < nodes.size && !r.nodes.includes?(j_idx)
              r.nodes << j_idx
            end
          end
        end

        # Mark animations targeting reachable nodes (or nil target.node)
        (root.animations || [] of Schema::Animation).each_with_index do |anim, a_idx|
          keep_anim = anim.channels.any? do |channel|
            if tn = channel.target.node
              r.nodes.includes?(tn)
            else
              true
            end
          end
          next unless keep_anim
          r.animations << a_idx
          anim.channels.each do |channel|
            if channel.sampler >= 0 && channel.sampler < anim.samplers.size
              smp = anim.samplers[channel.sampler]
              r.accessors << smp.input if smp.input >= 0 && smp.input < accessors.size
              r.accessors << smp.output if smp.output >= 0 && smp.output < accessors.size
            end
          end
        end

        # Mark mesh primitives -> accessors, materials, draco bufferViews
        r.meshes.each do |mesh_idx|
          mesh = meshes[mesh_idx]
          mesh.primitives.each do |prim|
            prim.attributes.each_value do |acc_idx|
              r.accessors << acc_idx if acc_idx >= 0 && acc_idx < accessors.size
            end
            if idx_acc = prim.indices
              r.accessors << idx_acc if idx_acc >= 0 && idx_acc < accessors.size
            end
            if targets = prim.targets
              targets.each do |tgt|
                tgt.each_value do |acc_idx|
                  r.accessors << acc_idx if acc_idx >= 0 && acc_idx < accessors.size
                end
              end
            end
            if mat_idx = prim.material
              r.materials << mat_idx if mat_idx >= 0 && mat_idx < materials.size
            end
            collect_primitive_extension_materials(prim.extensions, r.materials, materials.size)
            collect_primitive_extension_buffer_views(prim.extensions, r.buffer_views)
          end
        end

        p_mats = preserve_materials.reject(&.empty?)
        unless p_mats.empty?
          materials.each_with_index do |mat, mat_idx|
            if name_matches_any?(mat.name, p_mats)
              r.materials << mat_idx
            end
          end
        end

        # Mark material textures (core + extension *Texture refs)
        r.materials.each do |mat_idx|
          mat = materials[mat_idx]
          if pbr = mat.pbr_metallic_roughness
            mark_tex(pbr.base_color_texture.try(&.index), textures.size, r.textures)
            mark_tex(pbr.metallic_roughness_texture.try(&.index), textures.size, r.textures)
          end
          mark_tex(mat.normal_texture.try(&.index), textures.size, r.textures)
          mark_tex(mat.occlusion_texture.try(&.index), textures.size, r.textures)
          mark_tex(mat.emissive_texture.try(&.index), textures.size, r.textures)
          collect_material_extension_textures(mat.extensions, r.textures, textures.size)
        end

        # Mark textures -> images & samplers (including extension sources)
        r.textures.each do |t_idx|
          tex = textures[t_idx]
          if src = tex.source
            r.images << src if src >= 0 && src < images.size
          end
          if smp = tex.sampler
            r.samplers << smp if smp >= 0 && smp < samplers.size
          end
          collect_texture_extension_sources(tex.extensions, r.images, images.size)
        end

        # Mark image bufferViews
        views_count = (root.buffer_views || [] of Schema::BufferView).size
        r.images.each do |i_idx|
          if bv = images[i_idx].buffer_view
            r.buffer_views << bv if bv >= 0 && bv < views_count
          end
        end

        # Mark accessor bufferViews (including sparse)
        r.accessors.each do |a_idx|
          acc = accessors[a_idx]
          if bv = acc.buffer_view
            r.buffer_views << bv if bv >= 0 && bv < views_count
          end
          if sparse = acc.sparse
            r.buffer_views << sparse.indices.buffer_view if sparse.indices.buffer_view >= 0 && sparse.indices.buffer_view < views_count
            r.buffer_views << sparse.values.buffer_view if sparse.values.buffer_view >= 0 && sparse.values.buffer_view < views_count
          end
        end

        r
      end

      def self.collect_material_extension_textures(
        ext : Hash(String, JSON::Any)?,
        out_set : Set(Int32),
        max_count : Int32,
      ) : Nil
        return unless ext
        ext.each_value do |val|
          scan_texture_refs(val, out_set, max_count)
        end
      end

      def self.remap_material_extension_textures(
        ext : Hash(String, JSON::Any)?,
        remap : Hash(Int32, Int32),
      ) : Nil
        return unless ext
        ext.each do |k, val|
          ext[k] = rewrite_texture_refs(val, remap)
        end
      end

      def self.collect_texture_extension_sources(
        ext : Hash(String, JSON::Any)?,
        out_set : Set(Int32),
        max_count : Int32,
      ) : Nil
        return unless ext
        ext.each_value do |val|
          if h = val.as_h?
            if src = h["source"]?.try(&.as_i?)
              out_set << src if src >= 0 && src < max_count
            end
          end
        end
      end

      def self.remap_texture_extension_sources(
        ext : Hash(String, JSON::Any)?,
        remap : Hash(Int32, Int32),
      ) : Nil
        return unless ext
        ext.each do |k, val|
          if h = val.as_h?
            if src = h["source"]?.try(&.as_i?)
              if mapped = remap[src]?
                new_h = h.dup
                new_h["source"] = JSON::Any.new(mapped.to_i64)
                ext[k] = JSON::Any.new(new_h)
              end
            end
          end
        end
      end

      def self.collect_primitive_extension_materials(
        ext : Hash(String, JSON::Any)?,
        out_set : Set(Int32),
        max_count : Int32,
      ) : Nil
        return unless ext
        if variants = ext["KHR_materials_variants"]?.try(&.as_h?)
          if mappings = variants["mappings"]?.try(&.as_a?)
            mappings.each do |entry|
              if mh = entry.as_h?
                if mat_idx = mh["material"]?.try(&.as_i?)
                  out_set << mat_idx if mat_idx >= 0 && mat_idx < max_count
                end
              end
            end
          end
        end
      end

      def self.remap_primitive_extension_materials(
        ext : Hash(String, JSON::Any)?,
        remap : Hash(Int32, Int32),
      ) : Nil
        return unless ext
        if variants = ext["KHR_materials_variants"]?.try(&.as_h?)
          if mappings = variants["mappings"]?.try(&.as_a?)
            new_mappings = mappings.map do |entry|
              if mh = entry.as_h?
                if mat_idx = mh["material"]?.try(&.as_i?)
                  if mapped = remap[mat_idx]?
                    new_mh = mh.dup
                    new_mh["material"] = JSON::Any.new(mapped.to_i64)
                    next JSON::Any.new(new_mh)
                  end
                end
              end
              entry
            end
            new_variants = variants.dup
            new_variants["mappings"] = JSON::Any.new(new_mappings)
            ext["KHR_materials_variants"] = JSON::Any.new(new_variants)
          end
        end
      end

      def self.collect_node_extension_accessors(
        ext : Hash(String, JSON::Any)?,
        out_set : Set(Int32),
        max_count : Int32,
      ) : Nil
        return unless ext
        if inst = ext["EXT_mesh_gpu_instancing"]?.try(&.as_h?)
          if attrs = inst["attributes"]?.try(&.as_h?)
            attrs.each_value do |val|
              if acc = val.as_i?
                out_set << acc if acc >= 0 && acc < max_count
              end
            end
          end
        end
      end

      def self.remap_node_extension_accessors(
        ext : Hash(String, JSON::Any)?,
        remap : Hash(Int32, Int32),
      ) : Nil
        return unless ext
        if inst = ext["EXT_mesh_gpu_instancing"]?.try(&.as_h?)
          if attrs = inst["attributes"]?.try(&.as_h?)
            new_attrs = Hash(String, JSON::Any).new(initial_capacity: attrs.size)
            attrs.each do |k, val|
              if acc = val.as_i?
                if mapped = remap[acc]?
                  new_attrs[k] = JSON::Any.new(mapped.to_i64)
                else
                  new_attrs[k] = val
                end
              else
                new_attrs[k] = val
              end
            end
            new_inst = inst.dup
            new_inst["attributes"] = JSON::Any.new(new_attrs)
            ext["EXT_mesh_gpu_instancing"] = JSON::Any.new(new_inst)
          end
        end
      end

      def self.collect_primitive_extension_buffer_views(
        ext : Hash(String, JSON::Any)?,
        out_set : Set(Int32),
      ) : Nil
        return unless ext
        if draco = ext["KHR_draco_mesh_compression"]?.try(&.as_h?)
          if bv = draco["bufferView"]?.try(&.as_i?)
            out_set << bv if bv >= 0
          end
        end
        Schema::Extensions::SPZ_EXTENSIONS.each do |spz_ext|
          if spz = ext[spz_ext]?.try(&.as_h?)
            if bv = spz["bufferView"]?.try(&.as_i?)
              out_set << bv if bv >= 0
            end
          end
        end
        if gs = ext[Schema::Extensions::KHR_GAUSSIAN_SPLATTING]?.try(&.as_h?)
          if nested = gs["extensions"]?.try(&.as_h?)
            Schema::Extensions::SPZ_EXTENSIONS.each do |spz_ext|
              if spz = nested[spz_ext]?.try(&.as_h?)
                if bv = spz["bufferView"]?.try(&.as_i?)
                  out_set << bv if bv >= 0
                end
              end
            end
          end
        end
      end

      def self.remap_primitive_extension_buffer_views(
        ext : Hash(String, JSON::Any)?,
        remap : Hash(Int32, Int32),
      ) : Nil
        return unless ext
        if draco = ext["KHR_draco_mesh_compression"]?.try(&.as_h?)
          if bv = draco["bufferView"]?.try(&.as_i?)
            if mapped = remap[bv]?
              new_draco = draco.dup
              new_draco["bufferView"] = JSON::Any.new(mapped.to_i64)
              ext["KHR_draco_mesh_compression"] = JSON::Any.new(new_draco)
            end
          end
        end
        Schema::Extensions::SPZ_EXTENSIONS.each do |spz_ext|
          if spz = ext[spz_ext]?.try(&.as_h?)
            if bv = spz["bufferView"]?.try(&.as_i?)
              if mapped = remap[bv]?
                new_spz = spz.dup
                new_spz["bufferView"] = JSON::Any.new(mapped.to_i64)
                ext[spz_ext] = JSON::Any.new(new_spz)
              end
            end
          end
        end
        if gs = ext[Schema::Extensions::KHR_GAUSSIAN_SPLATTING]?.try(&.as_h?)
          if nested = gs["extensions"]?.try(&.as_h?)
            new_nested = nested.dup
            mutated = false
            Schema::Extensions::SPZ_EXTENSIONS.each do |spz_ext|
              if spz = nested[spz_ext]?.try(&.as_h?)
                if bv = spz["bufferView"]?.try(&.as_i?)
                  if mapped = remap[bv]?
                    new_spz = spz.dup
                    new_spz["bufferView"] = JSON::Any.new(mapped.to_i64)
                    new_nested[spz_ext] = JSON::Any.new(new_spz)
                    mutated = true
                  end
                end
              end
            end
            if mutated
              new_gs = gs.dup
              new_gs["extensions"] = JSON::Any.new(new_nested)
              ext[Schema::Extensions::KHR_GAUSSIAN_SPLATTING] = JSON::Any.new(new_gs)
            end
          end
        end
      end

      def self.collect_node_extension_meshes(
        ext : Hash(String, JSON::Any)?,
        out_set : Set(Int32),
        max_count : Int32,
      ) : Nil
        return unless ext
        if rb = ext[Schema::Extensions::KHR_PHYSICS_RIGID_BODIES]?.try(&.as_h?)
          {"collider", "trigger"}.each do |role|
            next unless sub = rb[role]?.try(&.as_h?)
            if m_idx = sub["mesh"]?.try(&.as_i?)
              out_set << m_idx if m_idx >= 0 && m_idx < max_count
            end
            if geom = sub["geometry"]?.try(&.as_h?)
              if m_idx = geom["mesh"]?.try(&.as_i?)
                out_set << m_idx if m_idx >= 0 && m_idx < max_count
              end
            end
          end
        end
      end

      def self.collect_node_extension_nodes(
        ext : Hash(String, JSON::Any)?,
        max_count : Int32,
      ) : Array(Int32)
        out_list = [] of Int32
        return out_list unless ext
        if rb = ext[Schema::Extensions::KHR_PHYSICS_RIGID_BODIES]?.try(&.as_h?)
          {"collider", "trigger"}.each do |role|
            next unless sub = rb[role]?.try(&.as_h?)
            if geom = sub["geometry"]?.try(&.as_h?)
              if n_idx = geom["node"]?.try(&.as_i?)
                out_list << n_idx if n_idx >= 0 && n_idx < max_count
              end
            end
          end
        end
        out_list
      end

      def self.remap_node_extension_meshes(
        ext : Hash(String, JSON::Any)?,
        remap : Hash(Int32, Int32),
      ) : Nil
        remap_physics_geom_field(ext, "mesh", remap)
      end

      def self.remap_node_extension_nodes(
        ext : Hash(String, JSON::Any)?,
        remap : Hash(Int32, Int32),
      ) : Nil
        remap_physics_geom_field(ext, "node", remap)
      end

      private def self.remap_physics_geom_field(
        ext : Hash(String, JSON::Any)?,
        field : String,
        remap : Hash(Int32, Int32),
      ) : Nil
        return unless ext
        rb = ext[Schema::Extensions::KHR_PHYSICS_RIGID_BODIES]?.try(&.as_h?)
        return unless rb
        new_rb = rb.dup
        changed = false
        {"collider", "trigger"}.each do |role|
          sub = rb[role]?.try(&.as_h?)
          next unless sub
          new_sub = sub.dup
          sub_changed = false
          if field == "mesh"
            if m_idx = sub["mesh"]?.try(&.as_i?)
              if mapped = remap[m_idx]?
                new_sub["mesh"] = JSON::Any.new(mapped.to_i64)
                sub_changed = true
              end
            end
          end
          if geom = sub["geometry"]?.try(&.as_h?)
            if idx = geom[field]?.try(&.as_i?)
              if mapped = remap[idx]?
                new_geom = geom.dup
                new_geom[field] = JSON::Any.new(mapped.to_i64)
                new_sub["geometry"] = JSON::Any.new(new_geom)
                sub_changed = true
              end
            end
          end
          if sub_changed
            new_rb[role] = JSON::Any.new(new_sub)
            changed = true
          end
        end
        ext[Schema::Extensions::KHR_PHYSICS_RIGID_BODIES] = JSON::Any.new(new_rb) if changed
      end

      def self.remap_tex_info(info : Schema::TextureRef?, tex_map : Hash(Int32, Int32)) : Nil
        return unless info
        if mapped = tex_map[info.index]?
          info.index = mapped
        end
      end

      def self.remap_buffer_view_extension_buffers(
        ext : Hash(String, JSON::Any)?,
        new_buffer_idx : Int32,
        new_byte_offset : Int32? = nil,
      ) : Nil
        return unless ext
        if meshopt = ext[Schema::Extensions::EXT_MESHOPT]?.try(&.as_h?)
          if meshopt.has_key?("buffer")
            new_m = meshopt.dup
            new_m["buffer"] = JSON::Any.new(new_buffer_idx.to_i64)
            new_m["byteOffset"] = JSON::Any.new(new_byte_offset.to_i64) if new_byte_offset
            ext[Schema::Extensions::EXT_MESHOPT] = JSON::Any.new(new_m)
          end
        end
      end

      # Rebuilds one unified 4-byte-aligned binary buffer from all remaining bufferViews,
      # preserving EXT_meshopt_compression slices and virtual fallback buffer metadata.
      def self.compact_buffers(doc : Document) : Nil
        root = doc.root
        views = root.buffer_views
        if views.nil? || views.empty?
          root.buffer_views = nil
          root.buffers = nil
          doc.buffers = [] of Bytes?
          return
        end

        unified = IO::Memory.new
        fallback_offset = 0_i32
        has_meshopt = false

        views.each_with_index do |view, idx|
          if Schema::Extensions.meshopt_view?(view)
            has_meshopt = true
            comp_bytes = Document.raw_meshopt_view_bytes(doc, view)
            GLB.pad_to_4(unified)
            comp_off = unified.size.to_i32
            if comp_bytes
              unified.write(comp_bytes)
            end
            remap_buffer_view_extension_buffers(view.extensions, 0, comp_off)

            # Keep view.byte_length as the uncompressed byte length; align fallback offset to 4
            fallback_offset = (fallback_offset + 3) & ~3
            view.buffer = 1
            view.byte_offset = fallback_offset
            fallback_offset += view.byte_length
          else
            raw = doc.buffer_view_bytes(idx)
            GLB.pad_to_4(unified)
            offset = unified.size.to_i32
            if raw
              unified.write(raw)
              view.byte_length = raw.size
            else
              view.byte_length = 0
            end
            view.buffer = 0
            view.byte_offset = offset
          end
        end

        bytes = unified.to_slice
        if has_meshopt
          fallback_ext = Schema::Extensions.meshopt_fallback_buffer_ext
          fallback_len = fallback_offset > 0 ? fallback_offset : 1
          root.buffers = [
            Schema::Buffer.new(byte_length: bytes.size),
            Schema::Buffer.new(byte_length: fallback_len, extensions: fallback_ext),
          ]
          doc.buffers = [bytes.as(Bytes?), nil]
        elsif bytes.size > 0
          root.buffers = [Schema::Buffer.new(byte_length: bytes.size)]
          doc.buffers = [bytes.as(Bytes?)]
        else
          root.buffers = nil
          doc.buffers = [] of Bytes?
        end
      end

      def self.document_payload_bytes(doc : Document) : Int64
        total = doc.root.to_json.bytesize.to_i64
        doc.buffers.each do |buf|
          total += buf.size.to_i64 if buf
        end
        total
      end

      private def self.name_matches_any?(name : String?, patterns : Array(String)) : Bool
        return false if name.nil? || patterns.empty?
        patterns.any? { |pat| name == pat || Glob.match?(pat, name) }
      end

      private def self.mark_tex(tex_idx : Int32?, max_count : Int32, out_set : Set(Int32)) : Nil
        return unless idx = tex_idx
        out_set << idx if idx >= 0 && idx < max_count
      end

      private def self.scan_texture_refs(val : JSON::Any, out_set : Set(Int32), max_count : Int32) : Nil
        if h = val.as_h?
          h.each do |k, v|
            if k.ends_with?("Texture") || k == "texture"
              if th = v.as_h?
                if idx = th["index"]?.try(&.as_i?)
                  out_set << idx if idx >= 0 && idx < max_count
                end
              end
            end
            scan_texture_refs(v, out_set, max_count)
          end
        elsif arr = val.as_a?
          arr.each { |item| scan_texture_refs(item, out_set, max_count) }
        end
      end

      private def self.rewrite_texture_refs(val : JSON::Any, remap : Hash(Int32, Int32)) : JSON::Any
        if h = val.as_h?
          new_h = Hash(String, JSON::Any).new(initial_capacity: h.size)
          h.each do |k, v|
            rewritten = rewrite_texture_refs(v, remap)
            if k.ends_with?("Texture") || k == "texture"
              if th = rewritten.as_h?
                if idx = th["index"]?.try(&.as_i?)
                  if mapped = remap[idx]?
                    new_th = th.dup
                    new_th["index"] = JSON::Any.new(mapped.to_i64)
                    rewritten = JSON::Any.new(new_th)
                  end
                end
              end
            end
            new_h[k] = rewritten
          end
          JSON::Any.new(new_h)
        elsif arr = val.as_a?
          JSON::Any.new(arr.map { |item| rewrite_texture_refs(item, remap) })
        else
          val
        end
      end
    end
  end
end
