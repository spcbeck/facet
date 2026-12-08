module Facet
  module Transforms
    module Join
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
        world_mat = parent_mat * node.local_matrix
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
              return if u.cross(ax).length > 1e-3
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
