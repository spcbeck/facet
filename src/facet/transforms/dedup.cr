require "digest/sha256"
require "json"

module Facet
  module Transforms
    struct DedupOptions
      getter preserve_materials : Array(String)
      getter preserve_nodes : Array(String)

      def initialize(
        @preserve_materials : Array(String) = [] of String,
        @preserve_nodes : Array(String) = [] of String,
      )
      end
    end

    struct DedupReport
      include JSON::Serializable

      getter images_removed : Int32
      getter samplers_removed : Int32
      getter textures_removed : Int32
      getter materials_removed : Int32
      getter accessors_removed : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @images_removed : Int32,
        @samplers_removed : Int32,
        @textures_removed : Int32,
        @materials_removed : Int32,
        @accessors_removed : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Dedup
      def self.apply(doc : Document, options : DedupOptions = DedupOptions.new) : DedupReport
        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)

        preserved_mats = collect_preserved_material_indices(root, options)

        img_map, images_removed = dedup_images(doc, root)
        smp_map, samplers_removed = dedup_samplers(root)

        if textures = root.textures
          textures.each do |tex|
            if src = tex.source
              tex.source = img_map[src]? || src
            end
            if smp = tex.sampler
              tex.sampler = smp_map[smp]? || smp
            end
            GraphRefs.remap_texture_extension_sources(tex.extensions, img_map)
          end
        end

        tex_map, textures_removed = dedup_by_json(root.textures)

        if materials = root.materials
          materials.each do |mat|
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

        mat_map, materials_removed = dedup_materials(root.materials, preserved_mats)
        acc_map, accessors_removed = dedup_accessors(doc, root)

        # Remap mesh primitives -> materials & accessors
        if meshes = root.meshes
          meshes.each do |mesh|
            mesh.primitives.each do |prim|
              if m = prim.material
                prim.material = mat_map[m]? || m
              end
              GraphRefs.remap_primitive_extension_materials(prim.extensions, mat_map)
              prim.attributes.each do |k, v|
                prim.attributes[k] = acc_map[v]? || v
              end
              if idx = prim.indices
                prim.indices = acc_map[idx]? || idx
              end
              if targets = prim.targets
                targets.each do |tgt|
                  tgt.each do |k, v|
                    tgt[k] = acc_map[v]? || v
                  end
                end
              end
            end
          end
        end

        # Remap skins & animations -> accessors
        if skins = root.skins
          skins.each do |skin|
            if ibm = skin.inverse_bind_matrices
              skin.inverse_bind_matrices = acc_map[ibm]? || ibm
            end
          end
        end

        if anims = root.animations
          anims.each do |anim|
            anim.samplers.each do |smp|
              smp.input = acc_map[smp.input]? || smp.input
              smp.output = acc_map[smp.output]? || smp.output
            end
          end
        end

        # Prune orphaned entries and compact binary buffer gaps
        Prune.apply(
          doc,
          preserve_materials: options.preserve_materials,
          preserve_nodes: options.preserve_nodes
        )
        bytes_after = GraphRefs.document_payload_bytes(doc)

        DedupReport.new(
          images_removed: images_removed,
          samplers_removed: samplers_removed,
          textures_removed: textures_removed,
          materials_removed: materials_removed,
          accessors_removed: accessors_removed,
          bytes_before: bytes_before,
          bytes_after: bytes_after
        )
      end

      private def self.collect_preserved_material_indices(root : Schema::Root, options : DedupOptions) : Set(Int32)
        result = Set(Int32).new
        materials = root.materials || [] of Schema::Material
        p_mats = options.preserve_materials.reject(&.empty?)
        p_nodes = options.preserve_nodes.reject(&.empty?)
        return result if p_mats.empty? && p_nodes.empty?

        unless p_mats.empty?
          materials.each_with_index do |mat, idx|
            if name = mat.name
              result << idx if p_mats.any? { |pat| name == pat || Glob.match?(pat, name) }
            end
          end
        end

        unless p_nodes.empty?
          nodes = root.nodes || [] of Schema::Node
          meshes = root.meshes || [] of Schema::Mesh
          protected_nodes = Set(Int32).new
          queue = [] of Int32
          nodes.each_with_index do |node, idx|
            if name = node.name
              if p_nodes.any? { |pat| name == pat || Glob.match?(pat, name) }
                protected_nodes << idx
                queue << idx
              end
            end
          end
          while !queue.empty?
            n_idx = queue.pop
            if children = nodes[n_idx].children
              children.each do |c_idx|
                if c_idx >= 0 && c_idx < nodes.size && !protected_nodes.includes?(c_idx)
                  protected_nodes << c_idx
                  queue << c_idx
                end
              end
            end
          end
          protected_nodes.each do |pn_idx|
            if m_idx = nodes[pn_idx].mesh
              next if m_idx < 0 || m_idx >= meshes.size
              meshes[m_idx].primitives.each do |prim|
                if mat_idx = prim.material
                  result << mat_idx if mat_idx >= 0 && mat_idx < materials.size
                end
              end
            end
          end
        end

        result
      end

      private def self.dedup_materials(items : Array(Schema::Material)?, preserved : Set(Int32)) : {Hash(Int32, Int32), Int32}
        return dedup_by_json(items) if preserved.empty?
        remap = Hash(Int32, Int32).new
        return {remap, 0} unless items

        seen = Hash(String, Int32).new
        removed = 0
        items.each_with_index do |item, idx|
          if preserved.includes?(idx)
            remap[idx] = idx
            next
          end
          key = item.to_json
          if first = seen[key]?
            remap[idx] = first
            removed += 1
          else
            seen[key] = idx
            remap[idx] = idx
          end
        end
        {remap, removed}
      end

      private def self.dedup_images(doc : Document, root : Schema::Root) : {Hash(Int32, Int32), Int32}
        remap = Hash(Int32, Int32).new
        images = root.images
        return {remap, 0} unless images

        seen = Hash(String, Int32).new
        removed = 0
        images.each_with_index do |img, idx|
          bytes = doc.image_bytes(idx)
          key = if bytes
                  digest = Digest::SHA256.hexdigest(bytes)
                  "#{img.mime_type || ""}:#{digest}"
                else
                  "missing:#{idx}"
                end

          if first = seen[key]?
            remap[idx] = first
            removed += 1
          else
            seen[key] = idx
            remap[idx] = idx
          end
        end
        {remap, removed}
      end

      private def self.dedup_samplers(root : Schema::Root) : {Hash(Int32, Int32), Int32}
        dedup_by_json(root.samplers)
      end

      private def self.dedup_by_json(items : Array(T)?) : {Hash(Int32, Int32), Int32} forall T
        remap = Hash(Int32, Int32).new
        return {remap, 0} unless items

        seen = Hash(String, Int32).new
        removed = 0
        items.each_with_index do |item, idx|
          key = item.to_json
          if first = seen[key]?
            remap[idx] = first
            removed += 1
          else
            seen[key] = idx
            remap[idx] = idx
          end
        end
        {remap, removed}
      end

      private def self.dedup_accessors(doc : Document, root : Schema::Root) : {Hash(Int32, Int32), Int32}
        remap = Hash(Int32, Int32).new
        accessors = root.accessors
        return {remap, 0} unless accessors

        views = root.buffer_views || [] of Schema::BufferView
        seen = Hash(String, Int32).new
        removed = 0

        accessors.each_with_index do |acc, idx|
          key = accessor_content_key(doc, views, acc, idx)
          if first = seen[key]?
            remap[idx] = first
            removed += 1
          else
            seen[key] = idx
            remap[idx] = idx
          end
        end

        {remap, removed}
      end

      private def self.accessor_content_key(
        doc : Document,
        views : Array(Schema::BufferView),
        acc : Schema::Accessor,
        idx : Int32,
      ) : String
        # Keep sparse or bufferView-less accessors (e.g. Draco placeholders) distinct by index
        return "unique:#{idx}" if acc.sparse

        bv_idx = acc.buffer_view
        return "unique:#{idx}" unless bv_idx
        return "unique:#{idx}" if bv_idx < 0 || bv_idx >= views.size
        bytes = doc.buffer_view_bytes(bv_idx)
        return "unique:#{idx}" unless bytes

        comp_size = AccessorView.component_byte_size(acc.component_type)
        comp_count = AccessorView.type_component_count(acc.type)
        elem_size = comp_size * comp_count
        bv = views[bv_idx]
        stride = bv.byte_stride || elem_size
        offset = acc.byte_offset || 0
        required_end = offset.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + elem_size.to_i64
        return "unique:#{idx}" if acc.count <= 0 || offset < 0 || required_end > bytes.size.to_i64

        sha = Digest::SHA256.new
        if stride == elem_size
          sha.update(bytes[offset, acc.count * elem_size])
        else
          pos = offset
          acc.count.times do
            sha.update(bytes[pos, elem_size])
            pos += stride
          end
        end
        data_hash = sha.final.hexstring

        ext_json = acc.extensions ? acc.extensions.to_json : ""
        extras_json = acc.extras ? acc.extras.to_json : ""
        "#{acc.component_type}|#{acc.type}|#{acc.normalized == true}|#{acc.count}|#{ext_json}|#{extras_json}|#{data_hash}"
      end
    end
  end
end
