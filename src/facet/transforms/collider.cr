require "json"

module Facet
  module Transforms
    struct ColliderOptions
      getter mode : String
      getter ratio : Float64
      getter error : Float64
      getter? embed : Bool
      getter name : String?
      getter max_verts : Int32
      getter resolution : Int32
      getter? shell : Bool
      getter? solve : Bool
      getter? khr_physics : Bool
      getter physics_mass : Float64?
      getter convention : String

      def initialize(
        @mode : String = "convex",
        @ratio : Float64 = 0.15,
        @error : Float64 = 0.05,
        @embed : Bool = false,
        @name : String? = nil,
        @max_verts : Int32 = 64,
        @resolution : Int32 = 32,
        @shell : Bool = false,
        @solve : Bool = false,
        @khr_physics : Bool = false,
        @physics_mass : Float64? = nil,
        @convention : String = "gltf",
      )
      end
    end

    struct ColliderReport
      include JSON::Serializable

      getter mode : String
      getter? embedded : Bool
      getter node_name : String
      getter source_triangles : Int64
      getter collider_triangles : Int64
      getter collider_vertices : Int64
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter? khr_physics : Bool
      getter convention : String = "gltf"

      def initialize(
        @mode : String,
        @embedded : Bool,
        @node_name : String,
        @source_triangles : Int64,
        @collider_triangles : Int64,
        @collider_vertices : Int64,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @khr_physics : Bool = false,
        @convention : String = "gltf",
      )
      end
    end

    module Collider
      private record QKey, x : Int64, y : Int64, z : Int64

      private struct HullFace
        property a : Int32
        property b : Int32
        property c : Int32
        property normal : Math::Vec3
        property? alive : Bool

        def initialize(@a : Int32, @b : Int32, @c : Int32, @normal : Math::Vec3, @alive : Bool = true)
        end
      end

      def self.apply(doc : Document, options : ColliderOptions = ColliderOptions.new) : ColliderReport
        mode = options.mode.downcase
        unless {"convex", "trimesh", "box", "voxel", "sphere", "capsule"}.includes?(mode)
          raise ValidationError.new("Unsupported collider mode '#{options.mode}' (expected convex, trimesh, box, voxel, sphere, or capsule)")
        end
        if options.ratio <= 0.0 || options.ratio > 1.0 || !options.ratio.finite?
          raise ValidationError.new("Collider --ratio must be in (0.0, 1.0] (got #{options.ratio})")
        end
        if options.error < 0.0 || !options.error.finite?
          raise ValidationError.new("Collider --error must be >= 0.0 (got #{options.error})")
        end
        if options.max_verts < 4
          raise ValidationError.new("Collider --max-verts must be >= 4 (got #{options.max_verts})")
        end
        if options.resolution < 4 || options.resolution > 256
          raise ValidationError.new("Collider --resolution must be in 4..256 (got #{options.resolution})")
        end
        if mass = options.physics_mass
          if mass <= 0.0 || !mass.finite?
            raise ValidationError.new("Collider --mass must be > 0.0 (got #{mass})")
          end
        end

        convention = options.convention.strip.downcase
        unless {"gltf", "ue5"}.includes?(convention)
          raise ValidationError.new("Unsupported collider convention '#{options.convention}' (expected gltf or ue5)")
        end
        ue5_mode = convention == "ue5"
        use_khr_physics = !ue5_mode && (options.khr_physics? || mode == "sphere" || mode == "capsule")
        implicit_mode = use_khr_physics && {"box", "sphere", "capsule"}.includes?(mode)

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)

        src_verts, src_indices, world_aabb = collect_world_geometry(doc, root)
        source_tris = (src_indices.size // 3).to_i64
        if src_verts.empty? || (source_tris == 0 && !implicit_mode)
          raise ValidationError.new("Document contains no geometry for collider generation")
        end

        node_name = if ue5_mode
                      options.name || UE5.unique_collision_name(root, mode)
                    else
                      options.name || (mode == "convex" ? "Collider-convcolonly" : "Collider-colonly")
                    end

        if implicit_mode
          col_tris = 0_i64
          col_v_cnt = 0_i64
          apply_implicit_khr_collider!(doc, root, mode, world_aabb, src_verts, node_name, options.embed?, options.physics_mass)
        else
          col_verts, col_indices = case mode
                                   when "box"
                                     build_box_collider(world_aabb)
                                   when "sphere"
                                     build_sphere_collider(world_aabb, src_verts)
                                   when "capsule"
                                     build_capsule_collider(world_aabb)
                                   when "trimesh"
                                     build_trimesh_collider(src_verts, src_indices, options.ratio, options.error, world_aabb)
                                   when "voxel"
                                     build_voxel_collider(
                                       src_verts,
                                       src_indices,
                                       options.resolution,
                                       options.shell?,
                                       options.solve?,
                                       options.ratio,
                                       options.error,
                                       world_aabb
                                     )
                                   else
                                     build_convex_hull_collider(src_verts, world_aabb, options.max_verts)
                                   end

          col_tris = (col_indices.size // 3).to_i64
          col_v_cnt = col_verts.size.to_i64

          if options.embed?
            embed_collider!(doc, root, col_verts, col_indices, node_name, use_khr_physics, mode == "convex", options.physics_mass)
          else
            replace_with_standalone_collider!(doc, root, col_verts, col_indices, node_name, use_khr_physics, mode == "convex", options.physics_mass)
            Prune.apply(doc)
          end
        end

        bytes_after = GraphRefs.document_payload_bytes(doc)
        ColliderReport.new(
          mode: mode,
          embedded: options.embed?,
          node_name: node_name,
          source_triangles: source_tris,
          collider_triangles: col_tris,
          collider_vertices: col_v_cnt,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          khr_physics: use_khr_physics,
          convention: convention
        )
      end

      private def self.collect_world_geometry(doc : Document, root : Schema::Root) : {Array(Math::Vec3), Array(UInt32), Math::AABB}
        meshes = root.meshes || [] of Schema::Mesh
        nodes = root.nodes || [] of Schema::Node
        verts = [] of Math::Vec3
        indices = [] of UInt32
        aabb = Math::AABB.empty

        collision_meshes = Set(Int32).new
        nodes.each do |node|
          if (mi = node.mesh) && UE5.collision_node_name?(node.name)
            collision_meshes << mi
          end
        end

        mesh_mats = MeshAnalyzer.mesh_world_matrices(root, meshes.size)

        meshes.each_with_index do |mesh, m_idx|
          next if collision_meshes.includes?(m_idx) || UE5.collision_node_name?(mesh.name)
          mats = nodes.empty? ? [Math::Mat4.identity] : (mesh_mats[m_idx]? || [] of Math::Mat4)
          mats.each do |wmat|
            mesh.primitives.each do |prim|
              next unless prim.mode.nil? || prim.mode == 4
              pos_acc = prim.attributes["POSITION"]?
              next unless pos_acc
              pos_view = doc.accessor_view(pos_acc)
              next unless pos_view && pos_view.count > 0

              base_v = verts.size.to_u32
              pos_view.count.times do |vi|
                wp = wmat.transform_point(pos_view.read_vec3(vi))
                verts << wp
                aabb = aabb.expand(wp)
              end

              if idx_acc = prim.indices
                if idx_view = doc.accessor_view(idx_acc)
                  tri_cnt = idx_view.count // 3
                  (tri_cnt * 3).times do |ii|
                    local_i = idx_view.read_index(ii).to_i32
                    next if local_i >= pos_view.count
                    indices << (base_v + local_i.to_u32)
                  end
                end
              else
                tri_cnt = pos_view.count // 3
                (tri_cnt * 3).times do |ii|
                  indices << (base_v + ii.to_u32)
                end
              end
            end
          end
        end

        {verts, indices, aabb}
      end

      private def self.build_box_collider(aabb : Math::AABB) : {Array(Math::Vec3), Array(UInt32)}
        mn = aabb.min
        mx = aabb.max
        ex = (mx.x - mn.x).abs < 1e-4 ? 0.01 : 0.0
        ey = (mx.y - mn.y).abs < 1e-4 ? 0.01 : 0.0
        ez = (mx.z - mn.z).abs < 1e-4 ? 0.01 : 0.0
        verts = [
          Math::Vec3.new(mn.x - ex, mn.y - ey, mn.z - ez),
          Math::Vec3.new(mx.x + ex, mn.y - ey, mn.z - ez),
          Math::Vec3.new(mx.x + ex, mx.y + ey, mn.z - ez),
          Math::Vec3.new(mn.x - ex, mx.y + ey, mn.z - ez),
          Math::Vec3.new(mn.x - ex, mn.y - ey, mx.z + ez),
          Math::Vec3.new(mx.x + ex, mn.y - ey, mx.z + ez),
          Math::Vec3.new(mx.x + ex, mx.y + ey, mx.z + ez),
          Math::Vec3.new(mn.x - ex, mx.y + ey, mx.z + ez),
        ]
        idx = [
          0_u32, 3_u32, 2_u32, 0_u32, 2_u32, 1_u32,
          4_u32, 5_u32, 6_u32, 4_u32, 6_u32, 7_u32,
          0_u32, 1_u32, 5_u32, 0_u32, 5_u32, 4_u32,
          3_u32, 7_u32, 6_u32, 3_u32, 6_u32, 2_u32,
          0_u32, 4_u32, 7_u32, 0_u32, 7_u32, 3_u32,
          1_u32, 2_u32, 6_u32, 1_u32, 6_u32, 5_u32,
        ]
        {verts, idx}
      end

      private def self.build_sphere_collider(aabb : Math::AABB, src_verts : Array(Math::Vec3), stacks : Int32 = 8, slices : Int32 = 12) : {Array(Math::Vec3), Array(UInt32)}
        center = aabb.center
        max_r2 = 0.0
        src_verts.each do |vert|
          dx = vert.x - center.x
          dy = vert.y - center.y
          dz = vert.z - center.z
          d2 = dx * dx + dy * dy + dz * dz
          max_r2 = d2 if d2 > max_r2
        end
        radius = ::Math.max(::Math.sqrt(max_r2), 0.01)

        verts = [Math::Vec3.new(center.x, center.y + radius, center.z)]
        (1...stacks).each do |st|
          phi = ::Math::PI * st.to_f64 / stacks.to_f64
          y = center.y + radius * ::Math.cos(phi)
          ring_r = radius * ::Math.sin(phi)
          slices.times do |sl|
            theta = (::Math::PI * 2.0) * sl.to_f64 / slices.to_f64
            verts << Math::Vec3.new(center.x + ring_r * ::Math.cos(theta), y, center.z + ring_r * ::Math.sin(theta))
          end
        end
        bottom_idx = verts.size.to_u32
        verts << Math::Vec3.new(center.x, center.y - radius, center.z)

        idx = [] of UInt32
        slices.times do |sl|
          nxt = (sl + 1) % slices
          idx << 0_u32 << (1 + nxt).to_u32 << (1 + sl).to_u32
        end
        (0...(stacks - 2)).each do |st|
          r0 = 1 + st * slices
          r1 = r0 + slices
          slices.times do |sl|
            nxt = (sl + 1) % slices
            a = (r0 + sl).to_u32
            b = (r0 + nxt).to_u32
            c = (r1 + sl).to_u32
            d = (r1 + nxt).to_u32
            idx << a << b << d << a << d << c
          end
        end
        last_ring = 1 + (stacks - 2) * slices
        slices.times do |sl|
          nxt = (sl + 1) % slices
          idx << (last_ring + sl).to_u32 << (last_ring + nxt).to_u32 << bottom_idx
        end
        {verts, idx}
      end

      private def self.build_capsule_collider(aabb : Math::AABB, hemi_stacks : Int32 = 4, slices : Int32 = 12) : {Array(Math::Vec3), Array(UInt32)}
        center = aabb.center
        sz = aabb.size
        radius = ::Math.max(::Math.max(sz.x * 0.5, sz.z * 0.5), 0.01)
        half_cyl = ::Math.max((sz.y - 2.0 * radius) * 0.5, 0.0)

        verts = [Math::Vec3.new(center.x, center.y + half_cyl + radius, center.z)]
        rings = 0

        # Upper hemisphere
        (1..hemi_stacks).each do |st|
          phi = (::Math::PI * 0.5) * st.to_f64 / hemi_stacks.to_f64
          y = center.y + half_cyl + radius * ::Math.cos(phi)
          ring_r = radius * ::Math.sin(phi)
          slices.times do |sl|
            theta = (::Math::PI * 2.0) * sl.to_f64 / slices.to_f64
            verts << Math::Vec3.new(center.x + ring_r * ::Math.cos(theta), y, center.z + ring_r * ::Math.sin(theta))
          end
          rings += 1
        end

        # Lower hemisphere
        (0...hemi_stacks).each do |st|
          phi = (::Math::PI * 0.5) + (::Math::PI * 0.5) * st.to_f64 / hemi_stacks.to_f64
          y = center.y - half_cyl + radius * ::Math.cos(phi)
          ring_r = radius * ::Math.sin(phi)
          slices.times do |sl|
            theta = (::Math::PI * 2.0) * sl.to_f64 / slices.to_f64
            verts << Math::Vec3.new(center.x + ring_r * ::Math.cos(theta), y, center.z + ring_r * ::Math.sin(theta))
          end
          rings += 1
        end

        bottom_idx = verts.size.to_u32
        verts << Math::Vec3.new(center.x, center.y - half_cyl - radius, center.z)

        idx = [] of UInt32
        slices.times do |sl|
          nxt = (sl + 1) % slices
          idx << 0_u32 << (1 + nxt).to_u32 << (1 + sl).to_u32
        end
        (0...(rings - 1)).each do |ri|
          r0 = 1 + ri * slices
          r1 = r0 + slices
          slices.times do |sl|
            nxt = (sl + 1) % slices
            a = (r0 + sl).to_u32
            b = (r0 + nxt).to_u32
            c = (r1 + sl).to_u32
            d = (r1 + nxt).to_u32
            idx << a << b << d << a << d << c
          end
        end
        last_ring = 1 + (rings - 1) * slices
        slices.times do |sl|
          nxt = (sl + 1) % slices
          idx << (last_ring + sl).to_u32 << (last_ring + nxt).to_u32 << bottom_idx
        end
        {verts, idx}
      end

      private def self.build_trimesh_collider(
        src_verts : Array(Math::Vec3),
        src_indices : Array(UInt32),
        ratio : Float64,
        target_error : Float64,
        world_aabb : Math::AABB,
      ) : {Array(Math::Vec3), Array(UInt32)}
        # Weld quantized vertices so simplify cleans boundaries cleanly
        q_map = Hash(QKey, UInt32).new
        w_verts = [] of Math::Vec3
        remap = Array(UInt32).new(src_verts.size) do |i|
          v = src_verts[i]
          k = QKey.new((v.x * 1e4).round.to_i64, (v.y * 1e4).round.to_i64, (v.z * 1e4).round.to_i64)
          q_map[k]? || begin
            ni = w_verts.size.to_u32
            w_verts << v
            q_map[k] = ni
            ni
          end
        end

        w_indices = [] of UInt32
        tri_cnt = src_indices.size // 3
        tri_cnt.times do |ti|
          i0 = remap[src_indices[ti * 3].to_i32]
          i1 = remap[src_indices[ti * 3 + 1].to_i32]
          i2 = remap[src_indices[ti * 3 + 2].to_i32]
          next if i0 == i1 || i1 == i2 || i2 == i0
          w_indices << i0 << i1 << i2
        end

        return build_box_collider(world_aabb) if w_indices.size < 12 || w_verts.size < 4

        pos_f = Slice(LibC::Float).new(w_verts.size * 3)
        w_verts.each_with_index do |v, i|
          pos_f[i * 3] = v.x.to_f32
          pos_f[i * 3 + 1] = v.y.to_f32
          pos_f[i * 3 + 2] = v.z.to_f32
        end

        target_cnt = (((w_indices.size.to_f64 * ratio).to_i32 // 3) * 3).clamp(12, w_indices.size)
        dest_idx = Slice(UInt32).new(w_indices.size)
        in_slice = Slice(UInt32).new(w_indices.size) { |i| w_indices[i] }
        res_err : LibC::Float = 0.0_f32

        kept = LibMeshopt.meshopt_simplify(
          dest_idx.to_unsafe,
          in_slice.to_unsafe,
          w_indices.size.to_u64,
          pos_f.to_unsafe,
          w_verts.size.to_u64,
          12_u64,
          target_cnt.to_u64,
          target_error.to_f32,
          0_u32,
          pointerof(res_err)
        )

        final_cnt = kept.to_i32
        return compact_indexed_mesh(w_verts, w_indices) if final_cnt < 12
        compact_indexed_mesh(w_verts, dest_idx[0, final_cnt].to_a)
      end

      private def self.build_voxel_collider(
        src_verts : Array(Math::Vec3),
        src_indices : Array(UInt32),
        resolution : Int32,
        shell : Bool,
        solve : Bool,
        ratio : Float64,
        target_error : Float64,
        world_aabb : Math::AABB,
      ) : {Array(Math::Vec3), Array(UInt32)}
        vox_verts, vox_indices = Remesh.remesh_geometry(
          src_verts,
          src_indices,
          resolution,
          shell: shell,
          solve: solve
        )
        return build_box_collider(world_aabb) if vox_verts.size < 4 || vox_indices.size < 12
        if ratio < 1.0
          return build_trimesh_collider(vox_verts, vox_indices, ratio, target_error, world_aabb)
        end
        compact_indexed_mesh(vox_verts, vox_indices)
      end

      private def self.build_convex_hull_collider(src_verts : Array(Math::Vec3), world_aabb : Math::AABB, max_verts : Int32 = 64) : {Array(Math::Vec3), Array(UInt32)}
        seen = Set(QKey).new
        pts = [] of Math::Vec3
        src_verts.each do |v|
          k = QKey.new((v.x * 1e4).round.to_i64, (v.y * 1e4).round.to_i64, (v.z * 1e4).round.to_i64)
          next if seen.includes?(k)
          seen << k
          pts << v
        end
        return build_box_collider(world_aabb) if pts.size < 4

        aabb_sz = world_aabb.size
        max_extent = {aabb_sz.x, aabb_sz.y, aabb_sz.z}.max
        eps = ::Math.max(1e-5, max_extent * 1e-4)

        # Initial simplex tetrahedron
        i0 = 0
        pts.each_with_index { |p, idx| i0 = idx if p.x < pts[i0].x }

        i1 = -1
        best_d2 = -1.0
        pts.each_with_index do |p, idx|
          next if idx == i0
          d = (p - pts[i0]).length
          if d * d > best_d2
            best_d2 = d * d
            i1 = idx
          end
        end
        return build_box_collider(world_aabb) if i1 < 0 || best_d2 < eps * eps

        line_dir = (pts[i1] - pts[i0]).normalized
        i2 = -1
        best_line_d = -1.0
        pts.each_with_index do |p, idx|
          next if idx == i0 || idx == i1
          d = (p - pts[i0]).cross(line_dir).length
          if d > best_line_d
            best_line_d = d
            i2 = idx
          end
        end
        return build_box_collider(world_aabb) if i2 < 0 || best_line_d < eps

        plane_n = (pts[i1] - pts[i0]).cross(pts[i2] - pts[i0]).normalized
        i3 = -1
        best_plane_d = -1.0
        pts.each_with_index do |p, idx|
          next if idx == i0 || idx == i1 || idx == i2
          d = (p - pts[i0]).dot(plane_n).abs
          if d > best_plane_d
            best_plane_d = d
            i3 = idx
          end
        end
        return build_box_collider(world_aabb) if i3 < 0 || best_plane_d < eps

        centroid = (pts[i0] + pts[i1] + pts[i2] + pts[i3]) * 0.25
        faces = [
          make_outward_face(pts, i0, i1, i2, centroid),
          make_outward_face(pts, i0, i1, i3, centroid),
          make_outward_face(pts, i1, i2, i3, centroid),
          make_outward_face(pts, i2, i0, i3, centroid),
        ]

        outside_pts = [] of Int32
        pts.each_with_index do |p, idx|
          next if idx == i0 || idx == i1 || idx == i2 || idx == i3
          is_out = false
          faces.each do |f|
            if (p - pts[f.a]).dot(f.normal) > eps
              is_out = true
              break
            end
          end
          outside_pts << idx if is_out
        end

        hull_verts = 4
        while !outside_pts.empty? && hull_verts < max_verts
          best_pi = -1
          best_dist = eps
          next_outside = [] of Int32

          outside_pts.each do |pi|
            p = pts[pi]
            max_d = -Float64::MAX
            faces.each do |f|
              d = (p - pts[f.a]).dot(f.normal)
              max_d = d if d > max_d
            end
            if max_d > eps
              next_outside << pi
              if max_d > best_dist
                best_dist = max_d
                best_pi = pi
              end
            end
          end

          break if best_pi < 0

          p_best = pts[best_pi]
          visible_ids = [] of Int32
          faces.each_with_index do |f, fi|
            visible_ids << fi if (p_best - pts[f.a]).dot(f.normal) > eps
          end
          break if visible_ids.empty?

          dir_edges = Set({Int32, Int32}).new
          visible_ids.each do |fi|
            f = faces[fi]
            dir_edges << {f.a, f.b}
            dir_edges << {f.b, f.c}
            dir_edges << {f.c, f.a}
            f.alive = false
            faces[fi] = f
          end

          faces.reject! { |f| !f.alive? }
          dir_edges.each do |(u, v)|
            next if dir_edges.includes?({v, u})
            faces << make_outward_face(pts, u, v, best_pi, centroid)
          end

          next_outside.delete(best_pi)
          outside_pts = next_outside
          hull_verts += 1
        end

        hull_idx = [] of UInt32
        faces.each do |f|
          hull_idx << f.a.to_u32 << f.b.to_u32 << f.c.to_u32
        end
        return build_box_collider(world_aabb) if hull_idx.size < 12

        compact_indexed_mesh(pts, hull_idx)
      end

      private def self.make_outward_face(pts : Array(Math::Vec3), a : Int32, b : Int32, c : Int32, interior : Math::Vec3) : HullFace
        pa, pb, pc = pts[a], pts[b], pts[c]
        n = (pb - pa).cross(pc - pa)
        len = n.length
        n = len > 1e-12 ? (n * (1.0 / len)) : Math::Vec3.new(0.0, 1.0, 0.0)
        if (pa - interior).dot(n) < 0.0
          HullFace.new(a, c, b, n * -1.0, true)
        else
          HullFace.new(a, b, c, n, true)
        end
      end

      private def self.compact_indexed_mesh(verts : Array(Math::Vec3), indices : Array(UInt32)) : {Array(Math::Vec3), Array(UInt32)}
        remap = Hash(UInt32, UInt32).new
        out_verts = [] of Math::Vec3
        out_idx = Array(UInt32).new(indices.size)
        indices.each do |old_i|
          ni = remap[old_i]? || begin
            idx = out_verts.size.to_u32
            out_verts << verts[old_i.to_i32]
            remap[old_i] = idx
            idx
          end
          out_idx << ni
        end
        {out_verts, out_idx}
      end

      private def self.build_collider_mesh_and_node(
        doc : Document,
        root : Schema::Root,
        verts : Array(Math::Vec3),
        indices : Array(UInt32),
        node_name : String,
        khr_physics : Bool = false,
        convex_hull : Bool = false,
        physics_mass : Float64? = nil,
      ) : {Int32, Int32}
        meshes = root.meshes ||= [] of Schema::Mesh
        nodes = root.nodes ||= [] of Schema::Node

        pos_bytes = Bytes.new(verts.size * 12)
        min_v = [Float64::MAX, Float64::MAX, Float64::MAX]
        max_v = [-Float64::MAX, -Float64::MAX, -Float64::MAX]
        verts.each_with_index do |v, i|
          x, y, z = v.x, v.y, v.z
          min_v[0] = x if x < min_v[0]; max_v[0] = x if x > max_v[0]
          min_v[1] = y if y < min_v[1]; max_v[1] = y if y > max_v[1]
          min_v[2] = z if z < min_v[2]; max_v[2] = z if z > max_v[2]
          IO::ByteFormat::LittleEndian.encode(x.to_f32, pos_bytes[i * 12, 4])
          IO::ByteFormat::LittleEndian.encode(y.to_f32, pos_bytes[i * 12 + 4, 4])
          IO::ByteFormat::LittleEndian.encode(z.to_f32, pos_bytes[i * 12 + 8, 4])
        end

        pos_acc_i = doc.append_accessor(
          pos_bytes,
          AccessorView::FLOAT,
          verts.size,
          "VEC3",
          target: AccessorView::ARRAY_BUFFER,
          min: min_v,
          max: max_v
        )

        use_u16 = verts.size <= 65535
        idx_bytes = Bytes.new(indices.size * (use_u16 ? 2 : 4))
        indices.each_with_index do |iv, i|
          if use_u16
            IO::ByteFormat::LittleEndian.encode(iv.to_u16, idx_bytes[i * 2, 2])
          else
            IO::ByteFormat::LittleEndian.encode(iv, idx_bytes[i * 4, 4])
          end
        end

        idx_acc_i = doc.append_accessor(
          idx_bytes,
          use_u16 ? AccessorView::UNSIGNED_SHORT : AccessorView::UNSIGNED_INT,
          indices.size,
          "SCALAR",
          target: AccessorView::ELEMENT_ARRAY_BUFFER
        )

        mesh_i = meshes.size
        meshes << Schema::Mesh.new(
          name: node_name,
          primitives: [Schema::Primitive.new(attributes: {"POSITION" => pos_acc_i}, indices: idx_acc_i, mode: 4)]
        )

        node_exts = if khr_physics
                      ensure_extension_used!(root, Schema::Extensions::KHR_PHYSICS_RIGID_BODIES)
                      geom_hash = {"mesh" => JSON::Any.new(mesh_i.to_i64)}
                      geom_hash["convexHull"] = JSON::Any.new(true) if convex_hull
                      build_physics_node_extensions(geom_hash, physics_mass)
                    end

        node_i = nodes.size
        nodes << Schema::Node.new(name: node_name, mesh: mesh_i, extensions: node_exts)
        {mesh_i, node_i}
      end

      private def self.embed_collider!(
        doc : Document,
        root : Schema::Root,
        verts : Array(Math::Vec3),
        indices : Array(UInt32),
        node_name : String,
        khr_physics : Bool = false,
        convex_hull : Bool = false,
        physics_mass : Float64? = nil,
      ) : Nil
        _, node_i = build_collider_mesh_and_node(doc, root, verts, indices, node_name, khr_physics, convex_hull, physics_mass)
        append_scene_node!(root, node_i)
      end

      private def self.replace_with_standalone_collider!(
        doc : Document,
        root : Schema::Root,
        verts : Array(Math::Vec3),
        indices : Array(UInt32),
        node_name : String,
        khr_physics : Bool = false,
        convex_hull : Bool = false,
        physics_mass : Float64? = nil,
      ) : Nil
        reset_scene_for_standalone!(doc, root)

        _, node_i = build_collider_mesh_and_node(doc, root, verts, indices, node_name, khr_physics, convex_hull, physics_mass)
        root.scene = 0
        root.scenes = [Schema::Scene.new(nodes: [node_i])]
      end

      private def self.apply_implicit_khr_collider!(
        doc : Document,
        root : Schema::Root,
        mode : String,
        world_aabb : Math::AABB,
        src_verts : Array(Math::Vec3),
        node_name : String,
        embed : Bool,
        physics_mass : Float64?,
      ) : Nil
        reset_scene_for_standalone!(doc, root) unless embed

        mn = world_aabb.min
        mx = world_aabb.max
        center = Math::Vec3.new((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, (mn.z + mx.z) * 0.5)
        sx = ::Math.max(mx.x - mn.x, 1e-4)
        sy = ::Math.max(mx.y - mn.y, 1e-4)
        sz = ::Math.max(mx.z - mn.z, 1e-4)

        shape_obj = case mode
                    when "sphere"
                      max_r2 = 0.0
                      src_verts.each do |vert|
                        dx = vert.x - center.x
                        dy = vert.y - center.y
                        dz = vert.z - center.z
                        d2 = dx * dx + dy * dy + dz * dz
                        max_r2 = d2 if d2 > max_r2
                      end
                      radius = ::Math.max(::Math.sqrt(max_r2), 1e-4)
                      {
                        "type"   => JSON::Any.new("sphere"),
                        "sphere" => JSON::Any.new({"radius" => JSON::Any.new(radius)}),
                      }
                    when "capsule"
                      radius = ::Math.max(::Math.max(sx * 0.5, sz * 0.5), 1e-4)
                      cyl_h = ::Math.max(sy - 2.0 * radius, 1e-4)
                      {
                        "type"    => JSON::Any.new("capsule"),
                        "capsule" => JSON::Any.new({
                          "height"       => JSON::Any.new(cyl_h),
                          "radiusTop"    => JSON::Any.new(radius),
                          "radiusBottom" => JSON::Any.new(radius),
                        }),
                      }
                    else
                      {
                        "type" => JSON::Any.new("box"),
                        "box"  => JSON::Any.new({"size" => JSON::Any.new([JSON::Any.new(sx), JSON::Any.new(sy), JSON::Any.new(sz)])}),
                      }
                    end

        root_exts = root.extensions ||= {} of String => JSON::Any
        existing_implicit = root_exts[Schema::Extensions::KHR_IMPLICIT_SHAPES]?.try(&.as_h?) || {} of String => JSON::Any
        shapes_arr = existing_implicit["shapes"]?.try(&.as_a?).try(&.dup) || [] of JSON::Any
        shape_idx = shapes_arr.size
        shapes_arr << JSON::Any.new(shape_obj)
        existing_implicit["shapes"] = JSON::Any.new(shapes_arr)
        root_exts[Schema::Extensions::KHR_IMPLICIT_SHAPES] = JSON::Any.new(existing_implicit)

        ensure_extension_used!(root, Schema::Extensions::KHR_IMPLICIT_SHAPES)
        ensure_extension_used!(root, Schema::Extensions::KHR_PHYSICS_RIGID_BODIES)

        node_exts = build_physics_node_extensions({"shape" => JSON::Any.new(shape_idx.to_i64)}, physics_mass)

        nodes = root.nodes ||= [] of Schema::Node
        node_i = nodes.size
        nodes << Schema::Node.new(
          name: node_name,
          translation: [center.x, center.y, center.z],
          extensions: node_exts
        )

        if embed
          append_scene_node!(root, node_i)
        else
          root.scene = 0
          root.scenes = [Schema::Scene.new(nodes: [node_i])]
        end
      end

      private def self.build_physics_node_extensions(
        geom_hash : Hash(String, JSON::Any),
        physics_mass : Float64?,
      ) : Hash(String, JSON::Any)
        rb_hash = {"collider" => JSON::Any.new({"geometry" => JSON::Any.new(geom_hash)})}
        if mass = physics_mass
          rb_hash["motion"] = JSON::Any.new({"mass" => JSON::Any.new(mass)})
        end
        {Schema::Extensions::KHR_PHYSICS_RIGID_BODIES => JSON::Any.new(rb_hash)}
      end

      private def self.append_scene_node!(root : Schema::Root, node_i : Int32) : Nil
        scenes = root.scenes ||= [Schema::Scene.new(nodes: [] of Int32)]
        s_idx = root.scene || 0
        scene = (s_idx >= 0 && s_idx < scenes.size) ? scenes[s_idx] : scenes[0]
        s_nodes = scene.nodes ||= [] of Int32
        s_nodes << node_i
      end

      private def self.reset_scene_for_standalone!(doc : Document, root : Schema::Root) : Nil
        root.nodes = [] of Schema::Node
        root.meshes = [] of Schema::Mesh
        root.accessors = [] of Schema::Accessor
        root.buffer_views = [] of Schema::BufferView
        root.buffers = [] of Schema::Buffer
        doc.buffers = [] of Bytes?
        root.materials = nil
        root.textures = nil
        root.images = nil
        root.samplers = nil
        root.animations = nil
        root.skins = nil
        root.cameras = nil
        root.extensions = nil
        root.extensions_used = nil
        root.extensions_required = nil
      end

      private def self.ensure_extension_used!(root : Schema::Root, ext_name : String) : Nil
        used = root.extensions_used ||= [] of String
        used << ext_name unless used.includes?(ext_name)
      end
    end
  end
end
