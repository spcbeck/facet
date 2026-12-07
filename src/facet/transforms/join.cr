require "json"

module Facet
  module Transforms
    struct JoinOptions
      getter? keep_nodes : Bool
      getter? keep_largest_name : Bool
      getter preserve_prefixes : Array(String)
      getter preserve_nodes : Array(String)
      getter preserve_globs : Array(String)
      getter preserve_markers : Array(String)
      getter preserve_materials : Array(String)
      getter? merge_identical_anims : Bool

      def initialize(
        @keep_nodes : Bool = false,
        @keep_largest_name : Bool = false,
        @preserve_prefixes : Array(String) = [] of String,
        @preserve_nodes : Array(String) = [] of String,
        @preserve_globs : Array(String) = [] of String,
        @preserve_markers : Array(String) = [] of String,
        @preserve_materials : Array(String) = [] of String,
        @merge_identical_anims : Bool = false,
      )
      end
    end

    struct JoinReport
      include JSON::Serializable

      getter draw_calls_before : Int32
      getter draw_calls_after : Int32
      getter meshes_before : Int32
      getter meshes_after : Int32
      getter merged_groups : Int32
      getter animated_groups_merged : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @draw_calls_before : Int32,
        @draw_calls_after : Int32,
        @meshes_before : Int32,
        @meshes_after : Int32,
        @merged_groups : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @animated_groups_merged : Int32 = 0,
      )
      end
    end

    module Join
      private record JoinInstance,
        scene_idx : Int32,
        node_idx : Int32,
        mesh_idx : Int32,
        prim_idx : Int32,
        prim : Schema::Primitive,
        world_mat : Math::Mat4,
        attr_sig : String

      def self.apply(doc : Document, options : JoinOptions = JoinOptions.new) : JoinReport
        root = doc.root
        before_insp = Inspector.inspect(doc)
        bytes_before = GraphRefs.document_payload_bytes(doc)

        nodes = root.nodes
        meshes = root.meshes
        accessors = root.accessors
        views = root.buffer_views
        if nodes.nil? || meshes.nil? || accessors.nil? || views.nil? || meshes.empty?
          return JoinReport.new(
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            meshes_before: before_insp.meshes,
            meshes_after: before_insp.meshes,
            merged_groups: 0,
            bytes_before: bytes_before,
            bytes_after: bytes_before
          )
        end

        protected_nodes, marker_only_nodes, manual_protected = build_protected_nodes(root, nodes, options)
        scenes = root.scenes
        if scenes.nil? || scenes.empty?
          return JoinReport.new(
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            meshes_before: before_insp.meshes,
            meshes_after: before_insp.meshes,
            merged_groups: 0,
            bytes_before: bytes_before,
            bytes_after: bytes_before
          )
        end

        materials = root.materials || [] of Schema::Material
        preserve_mats = options.preserve_materials.reject(&.empty?)

        # Count how many times each node appears across scenes (skip nodes instanced in multiple scenes)
        node_visit_count = Array(Int32).new(nodes.size, 0)
        instances_by_group = Hash(String, Array(JoinInstance)).new
        static_prot = protected_nodes | marker_only_nodes

        scenes.each_with_index do |scene, s_idx|
          active = Set(Int32).new
          (scene.nodes || [] of Int32).each do |n_idx|
            collect_join_instances(
              doc, root, nodes, meshes, materials, accessors, views,
              static_prot, preserve_mats, s_idx, n_idx, Math::Mat4.identity,
              active, node_visit_count, instances_by_group
            )
          end
        end

        # Only keep groups with >= 2 instances and where no node was visited across multiple scenes
        groups_to_merge = [] of Array(JoinInstance)
        instances_by_group.each_value do |list|
          clean = list.select { |inst| node_visit_count[inst.node_idx] == 1 }
          groups_to_merge << clean if clean.size >= 2
        end

        node_prim_counts = Hash(Int32, Int32).new(0)
        groups_to_merge.each do |grp|
          grp.each { |inst| node_prim_counts[inst.node_idx] += 1 }
        end

        final_groups = [] of Array(JoinInstance)
        groups_to_merge.each do |grp|
          eligible = grp.select do |inst|
            node_prim_counts[inst.node_idx] == meshes[inst.mesh_idx].primitives.size
          end
          final_groups << eligible if eligible.size >= 2
        end

        joined_nodes = Set(Int32).new
        prims_by_scene = Hash(Int32, Array(Schema::Primitive)).new
        node_tris_by_scene = Hash(Int32, Hash(Int32, Int64)).new

        final_groups.each do |grp|
          merged_prim = merge_group(doc, accessors, views, grp)
          next unless merged_prim

          s_idx = grp[0].scene_idx
          prims_by_scene[s_idx] ||= [] of Schema::Primitive
          prims_by_scene[s_idx] << merged_prim
          tris_map = (node_tris_by_scene[s_idx] ||= Hash(Int32, Int64).new(0_i64))
          grp.each do |inst|
            joined_nodes << inst.node_idx
            tris_map[inst.node_idx] += primitive_tri_count(inst.prim, accessors)
          end
        end

        # Capture best node name per scene before clearing/removing source nodes
        merged_name_by_scene = Hash(Int32, String).new
        if options.keep_largest_name? && !options.keep_nodes?
          node_tris_by_scene.each do |s_idx, tris_map|
            best_name : String? = nil
            best_tris = -1_i64
            tris_map.each do |n_idx, tris|
              if (nm = nodes[n_idx].name) && !nm.empty? && tris > best_tris
                best_tris = tris
                best_name = nm
              end
            end
            if bn = best_name
              merged_name_by_scene[s_idx] = bn
            end
          end
        end

        # Clear mesh reference on static joined nodes, and attach one merged node per scene
        joined_nodes.each do |n_idx|
          nodes[n_idx].mesh = nil
        end

        static_groups_merged = prims_by_scene.values.sum(&.size)
        prims_by_scene.each do |s_idx, prims|
          node_name = merged_name_by_scene[s_idx]? || "FacetJoinedNode_#{s_idx}"
          mesh_name = merged_name_by_scene[s_idx]?.try { |n| "#{n}_Mesh" } || "FacetJoinedMesh"
          new_mesh = Schema::Mesh.new(name: mesh_name, primitives: prims)
          meshes << new_mesh
          mesh_idx = meshes.size - 1

          new_node = Schema::Node.new(name: node_name, mesh: mesh_idx)
          nodes << new_node
          node_idx = nodes.size - 1

          sc = scenes[s_idx]
          sc_nodes = sc.nodes ||= [] of Int32
          sc_nodes << node_idx
        end

        anim_groups_merged = 0
        if options.merge_identical_anims?
          anim_groups_merged = merge_identical_animated_groups(
            doc, root, scenes, nodes, meshes, materials, accessors, views,
            manual_protected, marker_only_nodes, preserve_mats, joined_nodes
          )
        end

        if static_groups_merged == 0 && anim_groups_merged == 0
          return JoinReport.new(
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            meshes_before: before_insp.meshes,
            meshes_after: before_insp.meshes,
            merged_groups: 0,
            bytes_before: bytes_before,
            bytes_after: bytes_before,
            animated_groups_merged: 0
          )
        end

        unless options.keep_nodes?
          remove_empty_joined_leaves(nodes, scenes, joined_nodes, manual_protected | marker_only_nodes)
        end

        Prune.apply(doc)

        after_insp = Inspector.inspect(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        JoinReport.new(
          draw_calls_before: before_insp.draw_calls,
          draw_calls_after: after_insp.draw_calls,
          meshes_before: before_insp.meshes,
          meshes_after: after_insp.meshes,
          merged_groups: static_groups_merged + anim_groups_merged,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          animated_groups_merged: anim_groups_merged
        )
      end

      private def self.build_protected_nodes(
        root : Schema::Root,
        nodes : Array(Schema::Node),
        options : JoinOptions = JoinOptions.new,
      ) : {Set(Int32), Set(Int32), Set(Int32)}
        prot = Set(Int32).new
        manual_prot = Set(Int32).new
        marker_only = Set(Int32).new

        (root.animations || [] of Schema::Animation).each do |anim|
          anim.channels.each do |channel|
            if nid = channel.target.node
              mark_subtree(nodes, nid, prot)
            end
          end
        end

        (root.skins || [] of Schema::Skin).each do |skin|
          if skel = skin.skeleton
            if skel >= 0 && skel < nodes.size
              prot << skel
              manual_prot << skel
            end
          end
          skin.joints.each do |j_idx|
            if j_idx >= 0 && j_idx < nodes.size
              prot << j_idx
              manual_prot << j_idx
            end
          end
        end

        preserve_node_set = options.preserve_nodes.to_set
        preserve_prefixes = options.preserve_prefixes.reject(&.empty?)
        preserve_globs = options.preserve_globs.reject(&.empty?)
        preserve_markers = options.preserve_markers.reject(&.empty?)

        nodes.each_with_index do |node, idx|
          if !node.skin.nil? || !node.camera.nil?
            prot << idx
            manual_prot << idx
          end
          if name = node.name
            if preserve_node_set.includes?(name) ||
               preserve_prefixes.any? { |prefix| name.starts_with?(prefix) } ||
               preserve_globs.any? { |pat| BudgetConfig.glob_match?(pat, name) }
              mark_subtree(nodes, idx, prot)
              mark_subtree(nodes, idx, manual_prot)
            end
            if preserve_markers.any? { |marker| name == marker || name.starts_with?(marker) }
              marker_only << idx
            end
          end
        end

        {prot, marker_only, manual_prot}
      end

      private def self.primitive_tri_count(prim : Schema::Primitive, accessors : Array(Schema::Accessor)) : Int64
        if idx = prim.indices
          if idx >= 0 && idx < accessors.size
            return (accessors[idx].count // 3).to_i64
          end
        end
        if pos = prim.attributes["POSITION"]?
          if pos >= 0 && pos < accessors.size
            return (accessors[pos].count // 3).to_i64
          end
        end
        0_i64
      end

      private def self.mark_subtree(nodes : Array(Schema::Node), nid : Int32, out_set : Set(Int32)) : Nil
        return if nid < 0 || nid >= nodes.size || out_set.includes?(nid)
        out_set << nid
        if children = nodes[nid].children
          children.each { |child| mark_subtree(nodes, child, out_set) }
        end
      end

      private def self.collect_join_instances(
        doc : Document,
        root : Schema::Root,
        nodes : Array(Schema::Node),
        meshes : Array(Schema::Mesh),
        materials : Array(Schema::Material),
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        protected_nodes : Set(Int32),
        preserve_materials : Array(String),
        scene_idx : Int32,
        node_idx : Int32,
        parent_mat : Math::Mat4,
        active : Set(Int32),
        visit_count : Array(Int32),
        groups : Hash(String, Array(JoinInstance)),
      ) : Nil
        return if node_idx < 0 || node_idx >= nodes.size || active.includes?(node_idx)
        active << node_idx
        visit_count[node_idx] += 1

        node = nodes[node_idx]
        world_mat = parent_mat * node_local_matrix(node)

        if !protected_nodes.includes?(node_idx) && node.weights.nil?
          if m_idx = node.mesh
            if m_idx >= 0 && m_idx < meshes.size
              mesh = meshes[m_idx]
              if mesh_joinable?(doc, mesh, accessors, views)
                mesh.primitives.each_with_index do |prim, p_idx|
                  next if material_preserved?(prim.material, materials, preserve_materials)
                  sig = primitive_attr_signature(prim, accessors)
                  mat_key = prim.material.try(&.to_s) || "none"
                  key = "#{scene_idx}|#{mat_key}|#{sig}"
                  groups[key] ||= [] of JoinInstance
                  groups[key] << JoinInstance.new(scene_idx, node_idx, m_idx, p_idx, prim, world_mat, sig)
                end
              end
            end
          end
        end

        if children = node.children
          children.each do |c_idx|
            collect_join_instances(
              doc, root, nodes, meshes, materials, accessors, views,
              protected_nodes, preserve_materials, scene_idx, c_idx, world_mat,
              active, visit_count, groups
            )
          end
        end

        active.delete(node_idx)
      end

      private def self.material_preserved?(
        mat_idx : Int32?,
        materials : Array(Schema::Material),
        preserve_materials : Array(String),
      ) : Bool
        return false if preserve_materials.empty? || mat_idx.nil?
        return false if mat_idx < 0 || mat_idx >= materials.size
        name = materials[mat_idx].name
        return false unless name
        preserve_materials.any? { |pat| name == pat || BudgetConfig.glob_match?(pat, name) }
      end

      private def self.mesh_joinable?(
        doc : Document,
        mesh : Schema::Mesh,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
      ) : Bool
        return false if mesh.primitives.empty?
        mesh.primitives.all? do |prim|
          next false unless prim.mode.nil? || prim.mode == 4
          next false if (targets = prim.targets) && !targets.empty?
          next false if prim.extensions.try(&.has_key?("KHR_draco_mesh_compression"))

          pos_idx = prim.attributes["POSITION"]?
          next false unless pos_idx && pos_idx >= 0 && pos_idx < accessors.size
          pos_acc = accessors[pos_idx]
          next false unless pos_acc.type == "VEC3" && pos_acc.component_type == AccessorView::FLOAT && pos_acc.count > 0

          # Verify every attribute and index accessor is readable without sparse
          ok = prim.attributes.all? do |_k, a_idx|
            next false if a_idx < 0 || a_idx >= accessors.size
            acc = accessors[a_idx]
            next false if acc.sparse || acc.count != pos_acc.count
            bv = acc.buffer_view
            !bv.nil? && bv >= 0 && bv < views.size && !doc.buffer_view_bytes(bv).nil?
          end
          next false unless ok

          if idx_acc_id = prim.indices
            next false if idx_acc_id < 0 || idx_acc_id >= accessors.size
            idx_acc = accessors[idx_acc_id]
            next false if idx_acc.sparse || idx_acc.count <= 0
            bv = idx_acc.buffer_view
            next false if bv.nil? || bv < 0 || bv >= views.size || doc.buffer_view_bytes(bv).nil?
          end
          true
        end
      end

      private def self.primitive_attr_signature(prim : Schema::Primitive, accessors : Array(Schema::Accessor)) : String
        prim.attributes.keys.sort!.map do |k|
          acc = accessors[prim.attributes[k]]
          "#{k}:#{acc.component_type}:#{acc.type}:#{acc.normalized == true}"
        end.join(",")
      end

      private def self.merge_group(
        doc : Document,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        grp : Array(JoinInstance),
      ) : Schema::Primitive?
        first = grp[0].prim
        attr_names = first.attributes.keys.sort!

        total_verts = grp.sum do |inst|
          accessors[inst.prim.attributes["POSITION"]].count
        end
        return if total_verts <= 0

        merged_attrs = Hash(String, Int32).new(initial_capacity: attr_names.size)

        attr_names.each do |attr_name|
          sample_acc = accessors[first.attributes[attr_name]]
          comp_type = sample_acc.component_type
          comp_size = AccessorView.component_byte_size(comp_type)
          comp_count = AccessorView.type_component_count(sample_acc.type)
          elem_size = comp_size * comp_count

          out_bytes = Bytes.new(total_verts * elem_size)
          pos_min = Array(Float64).new(3, Float64::INFINITY)
          pos_max = Array(Float64).new(3, -Float64::INFINITY)
          v_cursor = 0

          grp.each do |inst|
            acc_id = inst.prim.attributes[attr_name]
            acc = accessors[acc_id]
            bv_idx = acc.buffer_view || raise ParseError.new("Missing bufferView for accessor #{acc_id}")
            bv = views[bv_idx]
            src_bytes = doc.buffer_view_bytes(bv_idx) || raise ParseError.new("Missing bufferView bytes for bufferView #{bv_idx}")
            stride = bv.byte_stride || elem_size
            src_off = acc.byte_offset || 0
            mat = inst.world_mat
            flip = mat.det3x3 < 0.0

            if attr_name == "POSITION" && comp_type == AccessorView::FLOAT && sample_acc.type == "VEC3"
              acc.count.times do |i|
                off = src_off + i * stride
                vx = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off, 4]).to_f64
                vy = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off + 4, 4]).to_f64
                vz = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off + 8, 4]).to_f64
                p = mat.transform_point(Math::Vec3.new(vx, vy, vz))

                pos_min[0] = p.x if p.x < pos_min[0]
                pos_min[1] = p.y if p.y < pos_min[1]
                pos_min[2] = p.z if p.z < pos_min[2]
                pos_max[0] = p.x if p.x > pos_max[0]
                pos_max[1] = p.y if p.y > pos_max[1]
                pos_max[2] = p.z if p.z > pos_max[2]

                dst = (v_cursor + i) * 12
                IO::ByteFormat::LittleEndian.encode(p.x.to_f32, out_bytes[dst, 4])
                IO::ByteFormat::LittleEndian.encode(p.y.to_f32, out_bytes[dst + 4, 4])
                IO::ByteFormat::LittleEndian.encode(p.z.to_f32, out_bytes[dst + 8, 4])
              end
            elsif attr_name == "NORMAL" && comp_type == AccessorView::FLOAT && sample_acc.type == "VEC3"
              acc.count.times do |i|
                off = src_off + i * stride
                nx = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off, 4]).to_f64
                ny = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off + 4, 4]).to_f64
                nz = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off + 8, 4]).to_f64
                n = mat.transform_normal(Math::Vec3.new(nx, ny, nz))

                dst = (v_cursor + i) * 12
                IO::ByteFormat::LittleEndian.encode(n.x.to_f32, out_bytes[dst, 4])
                IO::ByteFormat::LittleEndian.encode(n.y.to_f32, out_bytes[dst + 4, 4])
                IO::ByteFormat::LittleEndian.encode(n.z.to_f32, out_bytes[dst + 8, 4])
              end
            elsif attr_name == "TANGENT" && comp_type == AccessorView::FLOAT && sample_acc.type == "VEC4"
              acc.count.times do |i|
                off = src_off + i * stride
                tx = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off, 4]).to_f64
                ty = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off + 4, 4]).to_f64
                tz = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off + 8, 4]).to_f64
                tw = IO::ByteFormat::LittleEndian.decode(Float32, src_bytes[off + 12, 4]).to_f64
                t = mat.transform_direction(Math::Vec3.new(tx, ty, tz)).normalized
                w_out = flip ? -tw : tw

                dst = (v_cursor + i) * 16
                IO::ByteFormat::LittleEndian.encode(t.x.to_f32, out_bytes[dst, 4])
                IO::ByteFormat::LittleEndian.encode(t.y.to_f32, out_bytes[dst + 4, 4])
                IO::ByteFormat::LittleEndian.encode(t.z.to_f32, out_bytes[dst + 8, 4])
                IO::ByteFormat::LittleEndian.encode(w_out.to_f32, out_bytes[dst + 12, 4])
              end
            else
              acc.count.times do |i|
                off = src_off + i * stride
                dst = (v_cursor + i) * elem_size
                src_bytes[off, elem_size].copy_to(out_bytes[dst, elem_size])
              end
            end

            v_cursor += acc.count
          end

          buf_idx = doc.buffers.size
          doc.buffers << out_bytes.as(Bytes?)
          views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: out_bytes.size, target: 34962)
          bv_idx = views.size - 1

          acc_min = (attr_name == "POSITION") ? pos_min.map(&.to_f32.to_f64) : nil
          acc_max = (attr_name == "POSITION") ? pos_max.map(&.to_f32.to_f64) : nil

          accessors << Schema::Accessor.new(
            buffer_view: bv_idx,
            byte_offset: 0,
            component_type: comp_type,
            normalized: sample_acc.normalized,
            count: total_verts,
            type: sample_acc.type,
            min: acc_min,
            max: acc_max
          )
          merged_attrs[attr_name] = accessors.size - 1
        end

        # Merge indices (flipping triangle winding if det3x3 < 0)
        merged_indices = [] of UInt32
        v_offset = 0_u32
        grp.each do |inst|
          v_cnt = accessors[inst.prim.attributes["POSITION"]].count.to_u32
          flip = inst.world_mat.det3x3 < 0.0

          inst_indices = if idx_acc_id = inst.prim.indices
                           view = doc.accessor_view(idx_acc_id) || raise ParseError.new("Missing index accessor #{idx_acc_id}")
                           Array(UInt32).new(view.count) { |i| view.read_index(i) }
                         else
                           Array(UInt32).new(v_cnt.to_i32, &.to_u32)
                         end

          if flip
            i = 0
            while i + 2 < inst_indices.size
              merged_indices << (v_offset + inst_indices[i])
              merged_indices << (v_offset + inst_indices[i + 2])
              merged_indices << (v_offset + inst_indices[i + 1])
              i += 3
            end
          else
            inst_indices.each do |idx|
              merged_indices << (v_offset + idx)
            end
          end

          v_offset += v_cnt
        end

        idx_comp_type = total_verts <= 65534 ? AccessorView::UNSIGNED_SHORT : AccessorView::UNSIGNED_INT
        idx_elem_size = idx_comp_type == AccessorView::UNSIGNED_SHORT ? 2 : 4
        idx_bytes = Bytes.new(merged_indices.size * idx_elem_size)

        if idx_comp_type == AccessorView::UNSIGNED_SHORT
          merged_indices.each_with_index do |val, i|
            IO::ByteFormat::LittleEndian.encode(val.to_u16, idx_bytes[i * 2, 2])
          end
        else
          merged_indices.each_with_index do |val, i|
            IO::ByteFormat::LittleEndian.encode(val, idx_bytes[i * 4, 4])
          end
        end

        idx_buf = doc.buffers.size
        doc.buffers << idx_bytes.as(Bytes?)
        views << Schema::BufferView.new(buffer: idx_buf, byte_offset: 0, byte_length: idx_bytes.size, target: 34963)
        idx_bv = views.size - 1

        accessors << Schema::Accessor.new(
          buffer_view: idx_bv,
          byte_offset: 0,
          component_type: idx_comp_type,
          count: merged_indices.size,
          type: "SCALAR"
        )

        Schema::Primitive.new(
          attributes: merged_attrs,
          indices: accessors.size - 1,
          material: first.material,
          mode: 4
        )
      end

      private def self.remove_empty_joined_leaves(
        nodes : Array(Schema::Node),
        scenes : Array(Schema::Scene),
        joined_nodes : Set(Int32),
        protected_nodes : Set(Int32),
      ) : Nil
        # Iteratively prune newly empty leaf nodes that have no children, camera, skin, extras, or extensions
        loop do
          removed = Set(Int32).new
          joined_nodes.each do |n_idx|
            n = nodes[n_idx]
            next if protected_nodes.includes?(n_idx)
            next unless n.mesh.nil? && n.camera.nil? && n.skin.nil? && n.extras.nil? && n.extensions.nil?
            next if (children = n.children) && !children.empty?
            removed << n_idx
          end
          break if removed.empty?

          nodes.each do |node|
            if children = node.children
              filtered = children.reject { |child| removed.includes?(child) }
              node.children = filtered.empty? ? nil : filtered
            end
          end
          scenes.each do |scene|
            if sc_nodes = scene.nodes
              scene.nodes = sc_nodes.reject { |nid| removed.includes?(nid) }
            end
          end
          removed.each { |id| joined_nodes.delete(id) }
        end
      end

      private def self.node_local_matrix(node : Schema::Node) : Math::Mat4
        if mat = node.matrix
          return Math::Mat4.from_array(mat) if mat.size == 16
        end
        t = if tr = node.translation
              tr.size >= 3 ? Math::Vec3.new(tr[0], tr[1], tr[2]) : Math::Vec3.new
            else
              Math::Vec3.new
            end
        r = if rot = node.rotation
              rot.size >= 4 ? Math::Quat.new(rot[0], rot[1], rot[2], rot[3]) : Math::Quat.identity
            else
              Math::Quat.identity
            end
        s = if sc = node.scale
              sc.size >= 3 ? Math::Vec3.new(sc[0], sc[1], sc[2]) : Math::Vec3.new(1.0, 1.0, 1.0)
            else
              Math::Vec3.new(1.0, 1.0, 1.0)
            end
        Math::Mat4.from_trs(t, r, s)
      end

      private record AnimChannelEntry,
        anim_idx : Int32,
        ch_idx : Int32,
        path : String,
        interpolation : String,
        input_acc : Int32,
        times : Array(Float64),
        vec3_vals : Array(Math::Vec3)?,
        quat_vals : Array(Math::Quat)?

      private record AnimLeafCandidate,
        scene_idx : Int32,
        node_idx : Int32,
        mesh_idx : Int32,
        prim : Schema::Primitive,
        attr_sig : String,
        world_mat : Math::Mat4,
        parent_mat : Math::Mat4,
        tracks : Array(AnimChannelEntry),
        mode : Symbol

      private def self.merge_identical_animated_groups(
        doc : Document,
        root : Schema::Root,
        scenes : Array(Schema::Scene),
        nodes : Array(Schema::Node),
        meshes : Array(Schema::Mesh),
        materials : Array(Schema::Material),
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        manual_protected : Set(Int32),
        marker_only : Set(Int32),
        preserve_mats : Array(String),
        joined_nodes : Set(Int32),
      ) : Int32
        anims = root.animations
        return 0 if anims.nil? || anims.empty?

        anim_nodes = Set(Int32).new
        channels_by_node = Hash(Int32, Array(AnimChannelEntry)).new
        unsupported_nodes = Set(Int32).new

        anims.each_with_index do |anim, a_idx|
          anim.channels.each_with_index do |ch, c_idx|
            nid = ch.target.node
            next unless nid && nid >= 0 && nid < nodes.size
            anim_nodes << nid
            s_idx = ch.sampler
            if s_idx < 0 || s_idx >= anim.samplers.size
              unsupported_nodes << nid
              next
            end
            sampler = anim.samplers[s_idx]
            interp = sampler.interpolation || "LINEAR"
            unless interp == "LINEAR" || interp == "STEP"
              unsupported_nodes << nid
              next
            end
            t_view = doc.accessor_view(sampler.input)
            o_view = doc.accessor_view(sampler.output)
            unless t_view && o_view && t_view.count > 0 && t_view.count == o_view.count
              unsupported_nodes << nid
              next
            end
            times = Array(Float64).new(t_view.count) { |i| t_view.read_scalar(i) }
            case ch.target.path
            when "translation"
              vecs = Array(Math::Vec3).new(o_view.count) { |i| o_view.read_vec3(i) }
              (channels_by_node[nid] ||= [] of AnimChannelEntry) << AnimChannelEntry.new(
                a_idx, c_idx, "translation", interp, sampler.input, times, vecs, nil
              )
            when "rotation"
              quats = Array(Math::Quat).new(o_view.count) do |i|
                v = o_view.read_vec4(i)
                quat_norm(Math::Quat.new(v.x, v.y, v.z, v.w))
              end
              (channels_by_node[nid] ||= [] of AnimChannelEntry) << AnimChannelEntry.new(
                a_idx, c_idx, "rotation", interp, sampler.input, times, nil, quats
              )
            else
              unsupported_nodes << nid
            end
          end
        end

        visit_count = Array(Int32).new(nodes.size, 0)
        parent_mats = Hash(Int32, Math::Mat4).new
        world_mats = Hash(Int32, Math::Mat4).new
        scene_map = Hash(Int32, Int32).new
        ancestor_animated = Set(Int32).new

        scenes.each_with_index do |scene, s_idx|
          active = Set(Int32).new
          (scene.nodes || [] of Int32).each do |n_idx|
            collect_anim_graph_info(
              nodes, s_idx, n_idx, Math::Mat4.identity, false,
              anim_nodes, active, visit_count, parent_mats, world_mats, scene_map, ancestor_animated
            )
          end
        end

        # Group translation candidates directly; collect rotation candidates separately to check co-axial pivots
        trans_groups = Hash(String, Array(AnimLeafCandidate)).new
        rot_buckets = Hash(String, Array(AnimLeafCandidate)).new

        channels_by_node.each do |nid, entries|
          next if unsupported_nodes.includes?(nid) || ancestor_animated.includes?(nid)
          next if manual_protected.includes?(nid) || marker_only.includes?(nid) || joined_nodes.includes?(nid)
          next unless visit_count[nid] == 1
          node = nodes[nid]
          next unless (node.children.nil? || node.children.try(&.empty?) == true) && node.weights.nil? && node.skin.nil? && node.camera.nil?
          m_idx = node.mesh
          next unless m_idx && m_idx >= 0 && m_idx < meshes.size
          mesh = meshes[m_idx]
          next unless mesh.primitives.size == 1 && mesh_joinable?(doc, mesh, accessors, views)
          prim = mesh.primitives[0]
          next if material_preserved?(prim.material, materials, preserve_mats)
          s_idx = scene_map[nid]?
          next unless s_idx
          parent_mat = parent_mats[nid]
          world_mat = world_mats[nid]
          sig = primitive_attr_signature(prim, accessors)
          mat_key = prim.material.try(&.to_s) || "none"
          sorted_entries = entries.sort_by { |e| {e.anim_idx, e.ch_idx} }

          if sorted_entries.all? { |e| e.path == "translation" }
            rest_t = node_local_translation(node)
            parent_lin = linear_only_mat(parent_mat)
            key = String.build do |io|
              io << s_idx << '|' << mat_key << '|' << sig << "|T"
              sorted_entries.each do |e|
                io << '|' << e.anim_idx << ':' << e.interpolation << ':' << e.times.size << ':'
                e.times.each { |t| io << (t * 10000.0).round.to_i64 << ',' }
                if vecs = e.vec3_vals
                  vecs.each do |v|
                    d = parent_lin.transform_direction(v - rest_t)
                    io << (d.x * 10000.0).round.to_i64 << ',' << (d.y * 10000.0).round.to_i64 << ',' << (d.z * 10000.0).round.to_i64 << ';'
                  end
                end
              end
            end
            cand = AnimLeafCandidate.new(s_idx, nid, m_idx, prim, sig, world_mat, parent_mat, sorted_entries, :translation)
            (trans_groups[key] ||= [] of AnimLeafCandidate) << cand
          elsif sorted_entries.all? { |e| e.path == "rotation" }
            next unless linear_is_identity?(parent_mat)
            rest_q = node_local_rotation(node)
            key = String.build do |io|
              io << s_idx << '|' << mat_key << '|' << sig << "|R"
              sorted_entries.each do |e|
                io << '|' << e.anim_idx << ':' << e.interpolation << ':' << e.times.size << ':'
                e.times.each { |t| io << (t * 10000.0).round.to_i64 << ',' }
                if quats = e.quat_vals
                  quats.each do |q|
                    qd = canonical_quat(quat_mul(q, quat_conj(rest_q)))
                    io << (qd.x * 10000.0).round.to_i64 << ',' << (qd.y * 10000.0).round.to_i64 << ',' << (qd.z * 10000.0).round.to_i64 << ',' << (qd.w * 10000.0).round.to_i64 << ';'
                  end
                end
              end
            end
            cand = AnimLeafCandidate.new(s_idx, nid, m_idx, prim, sig, world_mat, parent_mat, sorted_entries, :rotation)
            (rot_buckets[key] ||= [] of AnimLeafCandidate) << cand
          end
        end

        merged_count = 0
        channels_to_drop = Hash(Int32, Set(Int32)).new

        # Execute translation merges
        trans_groups.each_value do |cands|
          next if cands.size < 2
          ref = cands[0]
          next unless anim_times_match?(cands)

          j_insts = cands.map do |c|
            JoinInstance.new(c.scene_idx, c.node_idx, c.mesh_idx, 0, c.prim, c.world_mat, c.attr_sig)
          end
          merged_prim = merge_group(doc, accessors, views, j_insts)
          next unless merged_prim

          cands.each do |c|
            nodes[c.node_idx].mesh = nil
            joined_nodes << c.node_idx
            c.tracks.each do |tr|
              (channels_to_drop[tr.anim_idx] ||= Set(Int32).new) << tr.ch_idx
            end
          end

          meshes << Schema::Mesh.new(name: "FacetJoinedAnimMesh_#{merged_count}", primitives: [merged_prim])
          new_node = Schema::Node.new(name: "FacetJoinedAnim_#{merged_count}", mesh: meshes.size - 1)
          nodes << new_node
          new_node_idx = nodes.size - 1
          (scenes[ref.scene_idx].nodes ||= [] of Int32) << new_node_idx

          ref_rest_t = node_local_translation(nodes[ref.node_idx])
          ref_parent_lin = linear_only_mat(ref.parent_mat)
          ref.tracks.each do |tr|
            vecs = tr.vec3_vals || next
            deltas = vecs.map { |v| ref_parent_lin.transform_direction(v - ref_rest_t) }
            out_acc_idx = append_vec3_accessor(doc, accessors, views, deltas)
            anim = anims[tr.anim_idx]
            anim.samplers << Schema::AnimationSampler.new(
              input: tr.input_acc,
              output: out_acc_idx,
              interpolation: tr.interpolation
            )
            anim.channels << Schema::AnimationChannel.new(
              sampler: anim.samplers.size - 1,
              target: Schema::AnimationChannelTarget.new(node: new_node_idx, path: "translation")
            )
          end

          merged_count += 1
        end

        # Execute co-axial / coincident-pivot rotation merges
        rot_buckets.each_value do |bucket|
          next if bucket.size < 2
          partition_rotation_coaxial_groups(nodes, bucket).each do |cands|
            next if cands.size < 2
            ref = cands[0]
            next unless anim_times_match?(cands)

            p0 = Math::Vec3.new(ref.world_mat[12], ref.world_mat[13], ref.world_mat[14])
            inv_p0 = Math::Mat4.from_trs(p0 * -1.0, Math::Quat.identity, Math::Vec3.new(1.0, 1.0, 1.0))

            j_insts = cands.map do |c|
              JoinInstance.new(c.scene_idx, c.node_idx, c.mesh_idx, 0, c.prim, inv_p0 * c.world_mat, c.attr_sig)
            end
            merged_prim = merge_group(doc, accessors, views, j_insts)
            next unless merged_prim

            cands.each do |c|
              nodes[c.node_idx].mesh = nil
              joined_nodes << c.node_idx
              c.tracks.each do |tr|
                (channels_to_drop[tr.anim_idx] ||= Set(Int32).new) << tr.ch_idx
              end
            end

            meshes << Schema::Mesh.new(name: "FacetJoinedAnimMesh_#{merged_count}", primitives: [merged_prim])
            new_node = Schema::Node.new(
              name: "FacetJoinedAnim_#{merged_count}",
              mesh: meshes.size - 1,
              translation: [p0.x, p0.y, p0.z]
            )
            nodes << new_node
            new_node_idx = nodes.size - 1
            (scenes[ref.scene_idx].nodes ||= [] of Int32) << new_node_idx

            ref_rest_q = node_local_rotation(nodes[ref.node_idx])
            ref.tracks.each do |tr|
              quats = tr.quat_vals || next
              q_deltas = quats.map { |q| quat_mul(q, quat_conj(ref_rest_q)) }
              out_acc_idx = append_quat_accessor(doc, accessors, views, q_deltas)
              anim = anims[tr.anim_idx]
              anim.samplers << Schema::AnimationSampler.new(
                input: tr.input_acc,
                output: out_acc_idx,
                interpolation: tr.interpolation
              )
              anim.channels << Schema::AnimationChannel.new(
                sampler: anim.samplers.size - 1,
                target: Schema::AnimationChannelTarget.new(node: new_node_idx, path: "rotation")
              )
            end

            merged_count += 1
          end
        end

        channels_to_drop.each do |a_idx, drop_set|
          anim = anims[a_idx]
          kept = [] of Schema::AnimationChannel
          anim.channels.each_with_index do |ch, c_idx|
            kept << ch unless drop_set.includes?(c_idx)
          end
          anim.channels = kept
        end

        merged_count
      end

      private def self.collect_anim_graph_info(
        nodes : Array(Schema::Node),
        scene_idx : Int32,
        node_idx : Int32,
        parent_mat : Math::Mat4,
        has_anim_ancestor : Bool,
        anim_nodes : Set(Int32),
        active : Set(Int32),
        visit_count : Array(Int32),
        parent_mats : Hash(Int32, Math::Mat4),
        world_mats : Hash(Int32, Math::Mat4),
        scene_map : Hash(Int32, Int32),
        ancestor_animated : Set(Int32),
      ) : Nil
        return if node_idx < 0 || node_idx >= nodes.size || active.includes?(node_idx)
        active << node_idx
        visit_count[node_idx] += 1

        node = nodes[node_idx]
        world_mat = parent_mat * node_local_matrix(node)
        parent_mats[node_idx] = parent_mat
        world_mats[node_idx] = world_mat
        scene_map[node_idx] = scene_idx
        ancestor_animated << node_idx if has_anim_ancestor

        next_has_anim = has_anim_ancestor || anim_nodes.includes?(node_idx)
        if children = node.children
          children.each do |c_idx|
            collect_anim_graph_info(
              nodes, scene_idx, c_idx, world_mat, next_has_anim,
              anim_nodes, active, visit_count, parent_mats, world_mats, scene_map, ancestor_animated
            )
          end
        end
        active.delete(node_idx)
      end

      private def self.anim_times_match?(cands : Array(AnimLeafCandidate)) : Bool
        ref = cands[0]
        cands[1..].all? do |c|
          next false unless c.tracks.size == ref.tracks.size
          ref.tracks.zip(c.tracks).all? do |ra, cb|
            next false unless ra.anim_idx == cb.anim_idx && ra.path == cb.path && ra.interpolation == cb.interpolation && ra.times.size == cb.times.size
            ra.times.zip(cb.times).all? { |ta, tb| (ta - tb).abs < 1e-4 }
          end
        end
      end

      private def self.partition_rotation_coaxial_groups(
        nodes : Array(Schema::Node),
        bucket : Array(AnimLeafCandidate),
      ) : Array(Array(AnimLeafCandidate))
        ref = bucket[0]
        ref_rest_q = node_local_rotation(nodes[ref.node_idx])
        axis = common_rotation_axis(ref.tracks, ref_rest_q)

        groups = [] of Array(AnimLeafCandidate)
        bucket.each do |cand|
          pos = Math::Vec3.new(cand.world_mat[12], cand.world_mat[13], cand.world_mat[14])
          placed = false
          groups.each do |grp|
            p0 = Math::Vec3.new(grp[0].world_mat[12], grp[0].world_mat[13], grp[0].world_mat[14])
            delta = pos - p0
            ok = if ax = axis
                   delta.cross(ax).length < 1e-3
                 else
                   delta.length < 1e-3
                 end
            if ok
              grp << cand
              placed = true
              break
            end
          end
          groups << [cand] unless placed
        end
        groups
      end

      private def self.common_rotation_axis(tracks : Array(AnimChannelEntry), rest_q : Math::Quat) : Math::Vec3?
        fixed_axis : Math::Vec3? = nil
        tracks.each do |tr|
          (tr.quat_vals || [] of Math::Quat).each do |q|
            qd = quat_mul(q, quat_conj(rest_q))
            v = Math::Vec3.new(qd.x, qd.y, qd.z)
            len = v.length
            next if len < 1e-5
            u = v * (1.0 / len)
            if ax = fixed_axis
              return nil if u.cross(ax).length > 1e-3
            else
              fixed_axis = u
            end
          end
        end
        fixed_axis
      end

      private def self.node_local_translation(node : Schema::Node) : Math::Vec3
        if mat = node.matrix
          return Math::Vec3.new(mat[12], mat[13], mat[14]) if mat.size == 16
        end
        if tr = node.translation
          return tr.size >= 3 ? Math::Vec3.new(tr[0], tr[1], tr[2]) : Math::Vec3.new
        end
        Math::Vec3.new
      end

      private def self.node_local_rotation(node : Schema::Node) : Math::Quat
        if rot = node.rotation
          return rot.size >= 4 ? quat_norm(Math::Quat.new(rot[0], rot[1], rot[2], rot[3])) : Math::Quat.identity
        end
        Math::Quat.identity
      end

      private def self.linear_only_mat(mat : Math::Mat4) : Math::Mat4
        arr = mat.m
        arr[12] = 0.0
        arr[13] = 0.0
        arr[14] = 0.0
        arr[15] = 1.0
        Math::Mat4.new(arr)
      end

      private def self.linear_is_identity?(mat : Math::Mat4) : Bool
        tol = 1e-4
        (mat[0] - 1.0).abs < tol && mat[1].abs < tol && mat[2].abs < tol &&
          mat[4].abs < tol && (mat[5] - 1.0).abs < tol && mat[6].abs < tol &&
          mat[8].abs < tol && mat[9].abs < tol && (mat[10] - 1.0).abs < tol
      end

      private def self.quat_norm(q : Math::Quat) : Math::Quat
        len = ::Math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
        return Math::Quat.identity if len < 1e-12
        inv = 1.0 / len
        Math::Quat.new(q.x * inv, q.y * inv, q.z * inv, q.w * inv)
      end

      private def self.quat_conj(q : Math::Quat) : Math::Quat
        Math::Quat.new(-q.x, -q.y, -q.z, q.w)
      end

      private def self.quat_mul(a : Math::Quat, b : Math::Quat) : Math::Quat
        Math::Quat.new(
          a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
          a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
          a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
          a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
        )
      end

      private def self.canonical_quat(q : Math::Quat) : Math::Quat
        if q.w < -1e-6 || (q.w.abs <= 1e-6 && (q.z < -1e-6 || (q.z.abs <= 1e-6 && (q.y < -1e-6 || (q.y.abs <= 1e-6 && q.x < 0.0)))))
          Math::Quat.new(-q.x, -q.y, -q.z, -q.w)
        else
          q
        end
      end

      private def self.append_vec3_accessor(
        doc : Document,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        vecs : Array(Math::Vec3),
      ) : Int32
        bytes = Bytes.new(vecs.size * 12)
        min_v = [Float64::INFINITY, Float64::INFINITY, Float64::INFINITY]
        max_v = [-Float64::INFINITY, -Float64::INFINITY, -Float64::INFINITY]
        vecs.each_with_index do |v, i|
          off = i * 12
          IO::ByteFormat::LittleEndian.encode(v.x.to_f32, bytes[off, 4])
          IO::ByteFormat::LittleEndian.encode(v.y.to_f32, bytes[off + 4, 4])
          IO::ByteFormat::LittleEndian.encode(v.z.to_f32, bytes[off + 8, 4])
          min_v[0] = v.x.to_f32.to_f64 if v.x < min_v[0]
          min_v[1] = v.y.to_f32.to_f64 if v.y < min_v[1]
          min_v[2] = v.z.to_f32.to_f64 if v.z < min_v[2]
          max_v[0] = v.x.to_f32.to_f64 if v.x > max_v[0]
          max_v[1] = v.y.to_f32.to_f64 if v.y > max_v[1]
          max_v[2] = v.z.to_f32.to_f64 if v.z > max_v[2]
        end
        buf_idx = doc.buffers.size
        doc.buffers << bytes.as(Bytes?)
        views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: bytes.size)
        accessors << Schema::Accessor.new(
          buffer_view: views.size - 1,
          byte_offset: 0,
          component_type: AccessorView::FLOAT,
          count: vecs.size,
          type: "VEC3",
          min: min_v,
          max: max_v
        )
        accessors.size - 1
      end

      private def self.append_quat_accessor(
        doc : Document,
        accessors : Array(Schema::Accessor),
        views : Array(Schema::BufferView),
        quats : Array(Math::Quat),
      ) : Int32
        bytes = Bytes.new(quats.size * 16)
        quats.each_with_index do |q, i|
          off = i * 16
          IO::ByteFormat::LittleEndian.encode(q.x.to_f32, bytes[off, 4])
          IO::ByteFormat::LittleEndian.encode(q.y.to_f32, bytes[off + 4, 4])
          IO::ByteFormat::LittleEndian.encode(q.z.to_f32, bytes[off + 8, 4])
          IO::ByteFormat::LittleEndian.encode(q.w.to_f32, bytes[off + 12, 4])
        end
        buf_idx = doc.buffers.size
        doc.buffers << bytes.as(Bytes?)
        views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: bytes.size)
        accessors << Schema::Accessor.new(
          buffer_view: views.size - 1,
          byte_offset: 0,
          component_type: AccessorView::FLOAT,
          count: quats.size,
          type: "VEC4"
        )
        accessors.size - 1
      end
    end
  end
end
