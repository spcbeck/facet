require "json"

module Facet
  module Transforms
    struct SceneOptions
      getter? bake_negative_scale : Bool
      getter? flatten_empty : Bool
      getter scale_factor : Float64?
      getter? z_up_to_y_up : Bool
      getter pivot : String?
      getter rename_pattern : String?
      getter rename_replace : String?
      getter preserve_prefixes : Array(String)

      def initialize(
        @bake_negative_scale : Bool = false,
        @flatten_empty : Bool = false,
        @scale_factor : Float64? = nil,
        @z_up_to_y_up : Bool = false,
        @pivot : String? = nil,
        @rename_pattern : String? = nil,
        @rename_replace : String? = nil,
        @preserve_prefixes : Array(String) = [] of String,
      )
      end
    end

    struct SceneReport
      include JSON::Serializable

      getter negative_scales_baked : Int32
      getter empty_nodes_flattened : Int32
      getter nodes_renamed : Int32
      getter pivot_applied : String?
      getter scale_applied : Float64?
      getter? z_up_converted : Bool
      getter nodes_before : Int32
      getter nodes_after : Int32

      def initialize(
        @negative_scales_baked : Int32,
        @empty_nodes_flattened : Int32,
        @nodes_renamed : Int32,
        @pivot_applied : String?,
        @scale_applied : Float64?,
        @z_up_converted : Bool,
        @nodes_before : Int32,
        @nodes_after : Int32,
      )
      end
    end

    module Scene
      def self.apply(doc : Document, options : SceneOptions = SceneOptions.new) : SceneReport
        if sf = options.scale_factor
          raise ValidationError.new("--scale must be positive (got #{sf})") if sf <= 0.0 || !sf.finite?
        end
        if piv = options.pivot
          unless {"center", "bottom-center", "origin"}.includes?(piv.downcase)
            raise ValidationError.new("Unsupported --pivot '#{piv}' (expected center, bottom-center, or origin)")
          end
        end

        rename_rx = if pat = options.rename_pattern
                      begin
                        Regex.new(pat)
                      rescue ex : ArgumentError
                        raise ValidationError.new("Invalid --rename regex '#{pat}': #{ex.message}")
                      end
                    end

        root = doc.root
        nodes = root.nodes || [] of Schema::Node
        nodes_before = nodes.size

        nodes_renamed = 0
        if rx = rename_rx
          rep_str = options.rename_replace || ""
          nodes.each do |node|
            if nm = node.name
              updated = nm.gsub(rx, rep_str)
              if updated != nm
                node.name = updated
                nodes_renamed += 1
              end
            end
          end
        end

        neg_baked = 0
        if options.bake_negative_scale?
          neg_baked = bake_negative_scales!(doc, root)
        end

        flattened = 0
        if options.flatten_empty?
          flattened = flatten_empty_wrappers!(root, options.preserve_prefixes)
        end

        mutated = (neg_baked > 0 || flattened > 0)

        scale_val = options.scale_factor
        if options.z_up_to_y_up? || !scale_val.nil?
          rot = if options.z_up_to_y_up?
                  half = -::Math::PI * 0.25
                  [::Math.sin(half), 0.0, 0.0, ::Math.cos(half)]
                end
          sc_arr = scale_val.try { |s| [s, s, s] }
          wrap_active_roots!(root, translation: nil, rotation: rot, scale: sc_arr, name: "SceneTransformRoot")
          mutated = true
        end

        piv_applied : String? = nil
        if piv = options.pivot
          piv_norm = piv.downcase
          insp = DocumentMetrics.summarize(doc, compute_bounds: true)
          if (bmin = insp.bounds_min) && (bmax = insp.bounds_max) && bmin.size >= 3 && bmax.size >= 3
            cx = (bmin[0] + bmax[0]) * 0.5
            cy = (bmin[1] + bmax[1]) * 0.5
            cz = (bmin[2] + bmax[2]) * 0.5
            tr = case piv_norm
                 when "center"
                   [-cx, -cy, -cz]
                 when "bottom-center"
                   [-cx, -bmin[1], -cz]
                 else
                   [-bmin[0], -bmin[1], -bmin[2]]
                 end
            wrap_active_roots!(root, translation: tr, rotation: nil, scale: nil, name: "ScenePivotRoot")
            piv_applied = piv_norm
            mutated = true
          end
        end

        Prune.apply(doc) if mutated
        nodes_after = (root.nodes || [] of Schema::Node).size

        SceneReport.new(
          negative_scales_baked: neg_baked,
          empty_nodes_flattened: flattened,
          nodes_renamed: nodes_renamed,
          pivot_applied: piv_applied,
          scale_applied: scale_val,
          z_up_converted: options.z_up_to_y_up?,
          nodes_before: nodes_before,
          nodes_after: nodes_after
        )
      end

      private def self.bake_negative_scales!(doc : Document, root : Schema::Root) : Int32
        nodes = root.nodes
        meshes = root.meshes
        return 0 if nodes.nil? || meshes.nil?

        baked = 0
        accessors = root.accessors ||= [] of Schema::Accessor
        protected_nodes = animated_or_skinned_nodes(root)

        ordered_indices = top_down_node_order(root, nodes.size)
        ordered_indices.each do |node_idx|
          next if protected_nodes.includes?(node_idx)
          node = nodes[node_idx]
          signs = negative_sign_axes(node)
          next unless signs
          fx, fy, fz, flip_winding = signs

          if m_idx = node.mesh
            if m_idx >= 0 && m_idx < meshes.size
              src_mesh = meshes[m_idx]
              new_prims = src_mesh.primitives.map do |prim|
                next prim unless prim.mode.nil? || prim.mode == 4
                new_attrs = prim.attributes.dup

                if pos_acc = prim.attributes["POSITION"]?
                  if pv = doc.accessor_view(pos_acc)
                    cnt = pv.count
                    bytes = Bytes.new(cnt * 12)
                    min_v = [Float64::MAX, Float64::MAX, Float64::MAX]
                    max_v = [-Float64::MAX, -Float64::MAX, -Float64::MAX]
                    cnt.times do |i|
                      p = pv.read_vec3(i)
                      x, y, z = p.x * fx, p.y * fy, p.z * fz
                      min_v[0] = x if x < min_v[0]; max_v[0] = x if x > max_v[0]
                      min_v[1] = y if y < min_v[1]; max_v[1] = y if y > max_v[1]
                      min_v[2] = z if z < min_v[2]; max_v[2] = z if z > max_v[2]
                      IO::ByteFormat::LittleEndian.encode(x.to_f32, bytes[i * 12, 4])
                      IO::ByteFormat::LittleEndian.encode(y.to_f32, bytes[i * 12 + 4, 4])
                      IO::ByteFormat::LittleEndian.encode(z.to_f32, bytes[i * 12 + 8, 4])
                    end
                    new_attrs["POSITION"] = doc.append_accessor(bytes, AccessorView::FLOAT, cnt, "VEC3", target: AccessorView::ARRAY_BUFFER, min: min_v, max: max_v)
                  end
                end

                if nrm_acc = prim.attributes["NORMAL"]?
                  if nv = doc.accessor_view(nrm_acc)
                    cnt = nv.count
                    bytes = Bytes.new(cnt * 12)
                    cnt.times do |i|
                      n = nv.read_vec3(i)
                      nx, ny, nz = n.x * fx, n.y * fy, n.z * fz
                      len = ::Math.sqrt(nx * nx + ny * ny + nz * nz)
                      inv = len > 1e-8 ? (1.0 / len) : 1.0
                      IO::ByteFormat::LittleEndian.encode((nx * inv).to_f32, bytes[i * 12, 4])
                      IO::ByteFormat::LittleEndian.encode((ny * inv).to_f32, bytes[i * 12 + 4, 4])
                      IO::ByteFormat::LittleEndian.encode((nz * inv).to_f32, bytes[i * 12 + 8, 4])
                    end
                    new_attrs["NORMAL"] = doc.append_accessor(bytes, AccessorView::FLOAT, cnt, "VEC3", target: AccessorView::ARRAY_BUFFER)
                  end
                end

                if tan_acc = prim.attributes["TANGENT"]?
                  if tv = doc.accessor_view(tan_acc)
                    cnt = tv.count
                    bytes = Bytes.new(cnt * 16)
                    cnt.times do |i|
                      t = tv.read_vec4(i)
                      IO::ByteFormat::LittleEndian.encode((t.x * fx).to_f32, bytes[i * 16, 4])
                      IO::ByteFormat::LittleEndian.encode((t.y * fy).to_f32, bytes[i * 16 + 4, 4])
                      IO::ByteFormat::LittleEndian.encode((t.z * fz).to_f32, bytes[i * 16 + 8, 4])
                      IO::ByteFormat::LittleEndian.encode(t.w.to_f32, bytes[i * 16 + 12, 4])
                    end
                    new_attrs["TANGENT"] = doc.append_accessor(bytes, AccessorView::FLOAT, cnt, "VEC4", target: AccessorView::ARRAY_BUFFER)
                  end
                end

                new_idx = prim.indices
                if flip_winding
                  if idx_acc = prim.indices
                    if iv = doc.accessor_view(idx_acc)
                      tri_cnt = iv.count // 3
                      idx_bytes = Bytes.new(iv.count * 4)
                      (0...tri_cnt).each do |ti|
                        i0 = iv.read_index(ti * 3)
                        i1 = iv.read_index(ti * 3 + 1)
                        i2 = iv.read_index(ti * 3 + 2)
                        IO::ByteFormat::LittleEndian.encode(i0, idx_bytes[(ti * 3) * 4, 4])
                        IO::ByteFormat::LittleEndian.encode(i2, idx_bytes[(ti * 3 + 1) * 4, 4])
                        IO::ByteFormat::LittleEndian.encode(i1, idx_bytes[(ti * 3 + 2) * 4, 4])
                      end
                      new_idx = doc.append_accessor(idx_bytes, AccessorView::UNSIGNED_INT, iv.count, "SCALAR", target: AccessorView::ELEMENT_ARRAY_BUFFER)
                    end
                  elsif pos_acc = new_attrs["POSITION"]?
                    vcnt = accessors[pos_acc].count
                    tri_cnt = vcnt // 3
                    idx_bytes = Bytes.new(tri_cnt * 12)
                    tri_cnt.times do |ti|
                      base = (ti * 3).to_u32
                      IO::ByteFormat::LittleEndian.encode(base, idx_bytes[(ti * 3) * 4, 4])
                      IO::ByteFormat::LittleEndian.encode(base + 2_u32, idx_bytes[(ti * 3 + 1) * 4, 4])
                      IO::ByteFormat::LittleEndian.encode(base + 1_u32, idx_bytes[(ti * 3 + 2) * 4, 4])
                    end
                    new_idx = doc.append_accessor(idx_bytes, AccessorView::UNSIGNED_INT, tri_cnt * 3, "SCALAR", target: AccessorView::ELEMENT_ARRAY_BUFFER)
                  end
                end

                Schema::Primitive.new(
                  attributes: new_attrs,
                  indices: new_idx,
                  material: prim.material,
                  mode: prim.mode
                )
              end

              new_mesh_i = meshes.size
              meshes << Schema::Mesh.new(name: src_mesh.name, primitives: new_prims, weights: src_mesh.weights)
              node.mesh = new_mesh_i
            end
          end

          make_node_scale_positive!(node, fx, fy, fz)
          propagate_reflection_to_children!(node, nodes, protected_nodes, fx, fy, fz)
          baked += 1
        end

        baked
      end

      private def self.animated_or_skinned_nodes(root : Schema::Root) : Set(Int32)
        protected_nodes = Set(Int32).new
        (root.nodes || [] of Schema::Node).each_with_index do |node, idx|
          protected_nodes << idx unless node.skin.nil?
        end
        (root.animations || [] of Schema::Animation).each do |anim|
          anim.channels.each do |ch|
            if node_idx = ch.target.node
              protected_nodes << node_idx
            end
          end
        end
        protected_nodes
      end

      private def self.top_down_node_order(root : Schema::Root, count : Int32) : Array(Int32)
        nodes = root.nodes || [] of Schema::Node
        seen = Array(Bool).new(count, false)
        order = [] of Int32

        roots = [] of Int32
        (root.scenes || [] of Schema::Scene).each do |sc|
          (sc.nodes || [] of Int32).each { |n| roots << n }
        end

        queue = Deque(Int32).new
        roots.each do |r|
          if r >= 0 && r < count && !seen[r]
            seen[r] = true
            queue << r
          end
        end
        count.times do |i|
          unless seen[i]
            seen[i] = true
            queue << i
          end
        end

        while idx = queue.shift?
          order << idx
          (nodes[idx].children || [] of Int32).each do |ch|
            if ch >= 0 && ch < count && !seen[ch]
              seen[ch] = true
              queue << ch
            end
          end
        end

        order
      end

      private def self.propagate_reflection_to_children!(
        parent : Schema::Node,
        nodes : Array(Schema::Node),
        protected_nodes : Set(Int32),
        fx : Float64,
        fy : Float64,
        fz : Float64,
      ) : Nil
        children = parent.children
        return unless children

        children.each do |child_idx|
          next if child_idx < 0 || child_idx >= nodes.size
          next if protected_nodes.includes?(child_idx)
          child = nodes[child_idx]
          mat = node_local_mat4(child).m
          # Pre-multiply by diag(fx, fy, fz, 1) (scales rows 0, 1, 2)
          out = StaticArray(Float64, 16).new(0.0)
          4.times do |col|
            off = col * 4
            out[off] = mat[off] * fx
            out[off + 1] = mat[off + 1] * fy
            out[off + 2] = mat[off + 2] * fz
            out[off + 3] = mat[off + 3]
          end
          child.matrix = out.to_a
          child.translation = nil
          child.rotation = nil
          child.scale = nil
        end
      end

      private def self.node_local_mat4(node : Schema::Node) : Math::Mat4
        if m = node.matrix
          return Math::Mat4.from_array(m) if m.size == 16
        end
        t = if tr = node.translation
              tr.size >= 3 ? Math::Vec3.new(tr[0], tr[1], tr[2]) : Math::Vec3.new
            else
              Math::Vec3.new
            end
        r = if rt = node.rotation
              rt.size >= 4 ? Math::Quat.new(rt[0], rt[1], rt[2], rt[3]) : Math::Quat.identity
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

      private def self.negative_sign_axes(node : Schema::Node) : {Float64, Float64, Float64, Bool}?
        if mat = node.matrix
          if mat.size == 16 && Math::Mat4.from_array(mat).det3x3 < -1e-9
            return {-1.0, 1.0, 1.0, true}
          end
        end
        if sc = node.scale
          if sc.size >= 3 && (sc[0] < 0.0 || sc[1] < 0.0 || sc[2] < 0.0)
            fx = sc[0] < 0.0 ? -1.0 : 1.0
            fy = sc[1] < 0.0 ? -1.0 : 1.0
            fz = sc[2] < 0.0 ? -1.0 : 1.0
            flip = (fx * fy * fz) < 0.0
            return {fx, fy, fz, flip}
          end
        end
        nil
      end

      private def self.make_node_scale_positive!(node : Schema::Node, fx : Float64, fy : Float64, fz : Float64) : Nil
        if mat = node.matrix
          if mat.size == 16
            m = mat.dup
            0.upto(2) { |r| m[r] *= fx }
            0.upto(2) { |r| m[4 + r] *= fy }
            0.upto(2) { |r| m[8 + r] *= fz }
            node.matrix = m
          end
        end
        if sc = node.scale
          if sc.size >= 3
            node.scale = [sc[0].abs, sc[1].abs, sc[2].abs]
          end
        end
      end

      private def self.flatten_empty_wrappers!(root : Schema::Root, prefixes : Array(String)) : Int32
        nodes = root.nodes
        return 0 if nodes.nil? || nodes.empty?

        protected_nodes = Set(Int32).new
        (root.animations || [] of Schema::Animation).each do |anim|
          anim.channels.each do |ch|
            if node_idx = ch.target.node
              protected_nodes << node_idx
            end
          end
        end
        (root.skins || [] of Schema::Skin).each do |skin|
          if skel_idx = skin.skeleton
            protected_nodes << skel_idx
          end
          skin.joints.each { |j| protected_nodes << j }
        end
        nodes.each_with_index do |node, idx|
          protected_nodes << idx if !node.mesh.nil? || !node.camera.nil? || !node.skin.nil? || !node.extensions.nil? || !node.extras.nil?
          if name = node.name
            if prefixes.any? { |pref| !pref.empty? && name.starts_with?(pref) }
              protected_nodes << idx
            end
          end
        end

        flattened = 0
        scenes = root.scenes || [] of Schema::Scene

        loop do
          changed = false
          nodes.each_with_index do |node, ni|
            next if protected_nodes.includes?(ni)
            children = node.children
            next if children.nil? || children.empty?

            p_mat = node.local_matrix
            children.each do |ci|
              next if ci < 0 || ci >= nodes.size
              child = nodes[ci]
              c_mat = p_mat * child.local_matrix
              apply_mat4_to_node!(child, c_mat)
            end

            replaced_somewhere = false
            nodes.each do |parent|
              if pch = parent.children
                if pch.includes?(ni)
                  parent.children = pch.flat_map { |id| id == ni ? children : [id] }
                  replaced_somewhere = true
                end
              end
            end
            scenes.each do |sc|
              if sn = sc.nodes
                if sn.includes?(ni)
                  sc.nodes = sn.flat_map { |id| id == ni ? children : [id] }
                  replaced_somewhere = true
                end
              end
            end

            if replaced_somewhere
              node.children = nil
              flattened += 1
              changed = true
            end
          end
          break unless changed
        end

        flattened
      end

      private def self.apply_mat4_to_node!(node : Schema::Node, mat : Math::Mat4) : Nil
        arr = Array(Float64).new(16) { |i| mat[i] }
        node.matrix = arr
        node.translation = nil
        node.rotation = nil
        node.scale = nil
      end

      private def self.wrap_active_roots!(
        root : Schema::Root,
        translation : Array(Float64)?,
        rotation : Array(Float64)?,
        scale : Array(Float64)?,
        name : String,
      ) : Nil
        nodes = root.nodes
        return if nodes.nil? || nodes.empty?
        scenes = root.scenes || [Schema::Scene.new(nodes: [0])]
        s_idx = root.scene || 0
        scene = (s_idx >= 0 && s_idx < scenes.size) ? scenes[s_idx] : scenes[0]
        old_roots = scene.nodes || [] of Int32
        return if old_roots.empty?

        wrapper = Schema::Node.new(
          name: name,
          children: old_roots,
          translation: translation,
          rotation: rotation,
          scale: scale
        )
        wrapper_idx = nodes.size
        nodes << wrapper
        scene.nodes = [wrapper_idx]
        root.scenes = scenes
      end
    end
  end
end
