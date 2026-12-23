module Facet
  module Transforms
    module Join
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

        preserve_node_pats = options.preserve_nodes.reject(&.empty?)
        preserve_prefixes = options.preserve_prefixes.reject(&.empty?)
        preserve_globs = options.preserve_globs.reject(&.empty?)
        preserve_markers = options.preserve_markers.reject(&.empty?)

        nodes.each_with_index do |node, idx|
          if !node.skin.nil? || !node.camera.nil?
            prot << idx
            manual_prot << idx
          end
          if name = node.name
            if UE5.preserved_node_name?(name) ||
               preserve_node_pats.any? { |pat| name == pat || Glob.match?(pat, name) } ||
               preserve_prefixes.any? { |prefix| name.starts_with?(prefix) } ||
               preserve_globs.any? { |pat| Glob.match?(pat, name) }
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
        world_mat = parent_mat * node.local_matrix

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
        preserve_materials.any? { |pat| name == pat || Glob.match?(pat, name) }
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
          next false if Schema::Extensions.draco_primitive?(prim)
          next false if Schema::Extensions.gaussian_splat_primitive?(prim)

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
          views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: out_bytes.size, target: AccessorView::ARRAY_BUFFER)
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
        views << Schema::BufferView.new(buffer: idx_buf, byte_offset: 0, byte_length: idx_bytes.size, target: AccessorView::ELEMENT_ARRAY_BUFFER)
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
    end
  end
end
