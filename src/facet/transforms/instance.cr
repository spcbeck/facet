require "digest/sha256"
require "json"

module Facet
  module Transforms
    struct InstanceOptions
      getter min_instances : Int32
      getter preserve_prefixes : Array(String)

      def initialize(
        @min_instances : Int32 = 3,
        @preserve_prefixes : Array(String) = [] of String,
      )
      end
    end

    struct InstanceReport
      include JSON::Serializable

      getter groups_created : Int32
      getter nodes_instanced : Int32
      getter draw_calls_before : Int32
      getter draw_calls_after : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @groups_created : Int32,
        @nodes_instanced : Int32,
        @draw_calls_before : Int32,
        @draw_calls_after : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Instance
      private record Candidate,
        node_idx : Int32,
        mesh_idx : Int32,
        t : Math::Vec3,
        r : Math::Quat,
        s : Math::Vec3

      def self.apply(doc : Document, options : InstanceOptions = InstanceOptions.new) : InstanceReport
        raise ValidationError.new("--min-instances must be >= 2 (got #{options.min_instances})") if options.min_instances < 2

        root = doc.root
        before_insp = Inspector.inspect(doc)
        bytes_before = GraphRefs.document_payload_bytes(doc)

        nodes = root.nodes
        meshes = root.meshes
        scenes = root.scenes
        if nodes.nil? || meshes.nil? || scenes.nil? || nodes.empty? || meshes.empty? || scenes.empty?
          return InstanceReport.new(0, 0, before_insp.draw_calls, before_insp.draw_calls, bytes_before, bytes_before)
        end

        protected_nodes = collect_protected_nodes(root, nodes, options.preserve_prefixes)
        s_idx = root.scene || 0
        scene = (s_idx >= 0 && s_idx < scenes.size) ? scenes[s_idx] : scenes[0]
        root_nodes = scene.nodes || [] of Int32

        candidates = [] of Candidate
        stack = Set(Int32).new
        root_nodes.each do |ni|
          collect_candidates(nodes, meshes, ni, Math::Mat4.identity, protected_nodes, stack, candidates)
        end

        if candidates.size < options.min_instances
          return InstanceReport.new(0, 0, before_insp.draw_calls, before_insp.draw_calls, bytes_before, bytes_before)
        end

        mesh_sigs = Hash(Int32, String).new
        groups = Hash(String, Array(Candidate)).new { |h, k| h[k] = [] of Candidate }
        candidates.each do |cand|
          sig = mesh_sigs[cand.mesh_idx]? || begin
            s = compute_mesh_fingerprint(doc, meshes[cand.mesh_idx])
            mesh_sigs[cand.mesh_idx] = s
            s
          end
          groups[sig] << cand
        end

        eligible_groups = groups.values.select { |g| g.size >= options.min_instances }
        if eligible_groups.empty?
          return InstanceReport.new(0, 0, before_insp.draw_calls, before_insp.draw_calls, bytes_before, bytes_before)
        end

        buffers = doc.buffers.dup
        root_buffers = root.buffers ||= [] of Schema::Buffer
        views = root.buffer_views ||= [] of Schema::BufferView
        accessors = root.accessors ||= [] of Schema::Accessor

        removed_nodes = Set(Int32).new
        new_scene_nodes = [] of Int32
        groups_created = 0
        nodes_instanced = 0

        eligible_groups.each do |grp|
          canon_mesh_idx = grp[0].mesh_idx
          n = grp.size

          t_bytes = Bytes.new(n * 12)
          r_bytes = Bytes.new(n * 16)
          s_bytes = Bytes.new(n * 12)

          t_min = [Float64::MAX, Float64::MAX, Float64::MAX]
          t_max = [-Float64::MAX, -Float64::MAX, -Float64::MAX]
          s_min = [Float64::MAX, Float64::MAX, Float64::MAX]
          s_max = [-Float64::MAX, -Float64::MAX, -Float64::MAX]

          grp.each_with_index do |c, idx|
            removed_nodes << c.node_idx

            t_vals = {c.t.x, c.t.y, c.t.z}
            3.times do |k|
              v = t_vals[k]
              t_min[k] = v if v < t_min[k]
              t_max[k] = v if v > t_max[k]
              IO::ByteFormat::LittleEndian.encode(v.to_f32, t_bytes[idx * 12 + k * 4, 4])
            end

            r_vals = {c.r.x, c.r.y, c.r.z, c.r.w}
            4.times do |k|
              IO::ByteFormat::LittleEndian.encode(r_vals[k].to_f32, r_bytes[idx * 16 + k * 4, 4])
            end

            s_vals = {c.s.x, c.s.y, c.s.z}
            3.times do |k|
              v = s_vals[k]
              s_min[k] = v if v < s_min[k]
              s_max[k] = v if v > s_max[k]
              IO::ByteFormat::LittleEndian.encode(v.to_f32, s_bytes[idx * 12 + k * 4, 4])
            end
          end

          t_acc = append_accessor!(buffers, root_buffers, views, accessors, t_bytes, n, "VEC3", t_min, t_max)
          r_acc = append_accessor!(buffers, root_buffers, views, accessors, r_bytes, n, "VEC4", nil, nil)
          s_acc = append_accessor!(buffers, root_buffers, views, accessors, s_bytes, n, "VEC3", s_min, s_max)

          inst_node = Schema::Node.new(
            name: (meshes[canon_mesh_idx].name || "InstancedMesh_#{canon_mesh_idx}") + "_Instanced",
            mesh: canon_mesh_idx,
            extensions: {
              "EXT_mesh_gpu_instancing" => JSON::Any.new({
                "attributes" => JSON::Any.new({
                  "TRANSLATION" => JSON::Any.new(t_acc.to_i64),
                  "ROTATION"    => JSON::Any.new(r_acc.to_i64),
                  "SCALE"       => JSON::Any.new(s_acc.to_i64),
                }),
              }),
            }
          )
          new_node_idx = nodes.size
          nodes << inst_node
          new_scene_nodes << new_node_idx

          groups_created += 1
          nodes_instanced += n
        end

        doc.buffers = buffers

        # Detach replaced instance leaf nodes from parents and scene root lists
        nodes.each do |node|
          if ch = node.children
            filtered = ch.reject { |ci| removed_nodes.includes?(ci) }
            node.children = filtered.empty? ? nil : filtered
          end
        end
        scenes.each do |sc|
          if sn = sc.nodes
            sc.nodes = sn.reject { |ni| removed_nodes.includes?(ni) }
          end
        end
        s_list = scene.nodes ||= [] of Int32
        s_list.concat(new_scene_nodes)

        used = root.extensions_used ||= [] of String
        used << "EXT_mesh_gpu_instancing" unless used.includes?("EXT_mesh_gpu_instancing")

        Prune.apply(doc)

        after_insp = Inspector.inspect(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        InstanceReport.new(
          groups_created: groups_created,
          nodes_instanced: nodes_instanced,
          draw_calls_before: before_insp.draw_calls,
          draw_calls_after: after_insp.draw_calls,
          bytes_before: bytes_before,
          bytes_after: bytes_after
        )
      end

      private def self.collect_protected_nodes(root : Schema::Root, nodes : Array(Schema::Node), prefixes : Array(String)) : Set(Int32)
        prot = Set(Int32).new
        (root.animations || [] of Schema::Animation).each do |anim|
          anim.channels.each do |ch|
            prot << ch.target.node.not_nil! if ch.target.node
          end
        end
        (root.skins || [] of Schema::Skin).each do |skin|
          prot << skin.skeleton.not_nil! if skin.skeleton
          skin.joints.each { |j| prot << j }
        end
        nodes.each_with_index do |node, idx|
          if name = node.name
            if prefixes.any? { |pref| !pref.empty? && name.starts_with?(pref) }
              prot << idx
            end
          end
          prot << idx if !node.camera.nil? || !node.skin.nil?
          if node.extensions.try(&.has_key?("EXT_mesh_gpu_instancing"))
            prot << idx
          end
        end
        prot
      end

      private def self.collect_candidates(
        nodes : Array(Schema::Node),
        meshes : Array(Schema::Mesh),
        node_idx : Int32,
        parent_mat : Math::Mat4,
        prot : Set(Int32),
        stack : Set(Int32),
        candidates : Array(Candidate),
      ) : Nil
        return if node_idx < 0 || node_idx >= nodes.size
        return if stack.includes?(node_idx)

        stack << node_idx
        node = nodes[node_idx]
        world_mat = parent_mat * node_local_matrix(node)

        has_children = (ch = node.children) && !ch.empty?
        if !has_children && !prot.includes?(node_idx)
          if m_idx = node.mesh
            if m_idx >= 0 && m_idx < meshes.size && world_mat.det3x3 > 1e-12
              if trs = decompose_trs(world_mat)
                candidates << Candidate.new(node_idx, m_idx, trs[0], trs[1], trs[2])
              end
            end
          end
        end

        if ch = node.children
          ch.each { |c_idx| collect_candidates(nodes, meshes, c_idx, world_mat, prot, stack, candidates) }
        end
        stack.delete(node_idx)
      end

      private def self.node_local_matrix(node : Schema::Node) : Math::Mat4
        if mat = node.matrix
          return Math::Mat4.from_array(mat) if mat.size == 16
        end
        t = (tr = node.translation) && tr.size >= 3 ? Math::Vec3.new(tr[0], tr[1], tr[2]) : Math::Vec3.new
        r = (rot = node.rotation) && rot.size >= 4 ? Math::Quat.new(rot[0], rot[1], rot[2], rot[3]) : Math::Quat.identity
        s = (sc = node.scale) && sc.size >= 3 ? Math::Vec3.new(sc[0], sc[1], sc[2]) : Math::Vec3.new(1.0, 1.0, 1.0)
        Math::Mat4.from_trs(t, r, s)
      end

      private def self.decompose_trs(m : Math::Mat4) : {Math::Vec3, Math::Quat, Math::Vec3}?
        sx = ::Math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2])
        sy = ::Math.sqrt(m[4] * m[4] + m[5] * m[5] + m[6] * m[6])
        sz = ::Math.sqrt(m[8] * m[8] + m[9] * m[9] + m[10] * m[10])
        return nil if sx < 1e-8 || sy < 1e-8 || sz < 1e-8

        r00, r10, r20 = m[0] / sx, m[1] / sx, m[2] / sx
        r01, r11, r21 = m[4] / sy, m[5] / sy, m[6] / sy
        r02, r12, r22 = m[8] / sz, m[9] / sz, m[10] / sz

        trace = r00 + r11 + r22
        if trace > 0.0
          s = 0.5 / ::Math.sqrt(trace + 1.0)
          qw = 0.25 / s
          qx = (r21 - r12) * s
          qy = (r02 - r20) * s
          qz = (r10 - r01) * s
        elsif r00 > r11 && r00 > r22
          s = 2.0 * ::Math.sqrt(1.0 + r00 - r11 - r22)
          qw = (r21 - r12) / s
          qx = 0.25 * s
          qy = (r01 + r10) / s
          qz = (r02 + r20) / s
        elsif r11 > r22
          s = 2.0 * ::Math.sqrt(1.0 + r11 - r00 - r22)
          qw = (r02 - r20) / s
          qx = (r01 + r10) / s
          qy = 0.25 * s
          qz = (r12 + r21) / s
        else
          s = 2.0 * ::Math.sqrt(1.0 + r22 - r00 - r11)
          qw = (r10 - r01) / s
          qx = (r02 + r20) / s
          qy = (r12 + r21) / s
          qz = 0.25 * s
        end

        qlen = ::Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
        return nil if qlen < 1e-10
        inv_q = 1.0 / qlen

        {
          Math::Vec3.new(m[12], m[13], m[14]),
          Math::Quat.new(qx * inv_q, qy * inv_q, qz * inv_q, qw * inv_q),
          Math::Vec3.new(sx, sy, sz),
        }
      end

      private def self.compute_mesh_fingerprint(doc : Document, mesh : Schema::Mesh) : String
        digest = Digest::SHA256.new
        digest.update("prims=#{mesh.primitives.size};")
        mesh.primitives.each do |prim|
          digest.update("m=#{prim.mode || 4};mat=#{prim.material || -1};")
          if idx_acc = prim.indices
            if iv = doc.accessor_view(idx_acc)
              digest.update("idx:#{iv.count}:")
              iv.count.times do |i|
                val = iv.read_index(i)
                buf = StaticArray(UInt8, 4).new(0_u8)
                IO::ByteFormat::LittleEndian.encode(val, buf.to_slice)
                digest.update(buf.to_slice)
              end
            end
          end
          prim.attributes.keys.sort!.each do |attr|
            acc_i = prim.attributes[attr]
            digest.update("attr:#{attr}:")
            if acc = doc.root.accessors.try(&.[acc_i]?)
              if acc.type == "VEC3" || acc.type == "VEC2" || acc.type == "VEC4"
                if av = doc.accessor_view(acc_i)
                  comps = AccessorView.type_component_count(acc.type)
                  fbuf = StaticArray(UInt8, 4).new(0_u8)
                  av.count.times do |vi|
                    case comps
                    when 2
                      v2 = av.read_vec2(vi)
                      {v2.x, v2.y}.each do |c|
                        IO::ByteFormat::LittleEndian.encode(c.to_f32, fbuf.to_slice)
                        digest.update(fbuf.to_slice)
                      end
                    when 3
                      v3 = av.read_vec3(vi)
                      {v3.x, v3.y, v3.z}.each do |c|
                        IO::ByteFormat::LittleEndian.encode(c.to_f32, fbuf.to_slice)
                        digest.update(fbuf.to_slice)
                      end
                    when 4
                      v4 = av.read_vec4(vi)
                      {v4.x, v4.y, v4.z, v4.w}.each do |c|
                        IO::ByteFormat::LittleEndian.encode(c.to_f32, fbuf.to_slice)
                        digest.update(fbuf.to_slice)
                      end
                    end
                  end
                end
              end
            end
          end
        end
        digest.final.hexstring
      end

      private def self.append_accessor!(
        buffers : Array(Bytes?),
        root_buffers : Array(Schema::Buffer),
        views : Array(Schema::BufferView),
        accessors : Array(Schema::Accessor),
        bytes : Bytes,
        count : Int32,
        type : String,
        min : Array(Float64)?,
        max : Array(Float64)?,
      ) : Int32
        buf_i = buffers.size
        buffers << bytes.as(Bytes?)
        root_buffers << Schema::Buffer.new(byte_length: bytes.size)
        bv_i = views.size
        views << Schema::BufferView.new(buffer: buf_i, byte_offset: 0, byte_length: bytes.size)
        acc_i = accessors.size
        accessors << Schema::Accessor.new(
          buffer_view: bv_i,
          component_type: 5126,
          count: count,
          type: type,
          min: min,
          max: max
        )
        acc_i
      end
    end
  end
end
