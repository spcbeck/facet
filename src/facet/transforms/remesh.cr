require "json"

module Facet
  module Transforms
    struct RemeshOptions
      getter resolution : Int32
      getter? shell : Bool
      getter? solve : Bool
      getter skip_materials : Array(String)
      getter protect_prefixes : Array(String)

      def initialize(
        @resolution : Int32 = 32,
        @shell : Bool = false,
        @solve : Bool = false,
        @skip_materials : Array(String) = [] of String,
        @protect_prefixes : Array(String) = [] of String,
      )
      end
    end

    struct RemeshReport
      include JSON::Serializable

      getter primitives_processed : Int32
      getter primitives_remeshed : Int32
      getter primitives_protected : Int32
      getter triangles_before : Int64
      getter triangles_after : Int64
      getter vertices_before : Int64
      getter vertices_after : Int64
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter draco_primitives_skipped : Int32

      def initialize(
        @primitives_processed : Int32,
        @primitives_remeshed : Int32,
        @primitives_protected : Int32,
        @triangles_before : Int64,
        @triangles_after : Int64,
        @vertices_before : Int64,
        @vertices_after : Int64,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @draco_primitives_skipped : Int32 = 0,
      )
      end
    end

    module Remesh
      private record QKey, x : Int64, y : Int64, z : Int64

      def self.remesh_geometry(
        verts : Array(Math::Vec3),
        indices : Array(UInt32),
        resolution : Int32 = 32,
        *,
        shell : Bool = false,
        solve : Bool = false,
      ) : {Array(Math::Vec3), Array(UInt32)}
        if resolution < 4 || resolution > 256
          raise ValidationError.new("Remesh resolution must be in 4..256 (got #{resolution})")
        end
        return {[] of Math::Vec3, [] of UInt32} if verts.empty? || indices.size < 3

        pos_f = Slice(LibC::Float).new(verts.size * 3)
        verts.each_with_index do |v, i|
          pos_f[i * 3] = v.x.to_f32
          pos_f[i * 3 + 1] = v.y.to_f32
          pos_f[i * 3 + 2] = v.z.to_f32
        end

        in_idx = Slice(UInt32).new(indices.size) { |i| indices[i] }
        opts = 0_u32
        opts |= LibMeshopt::REMESH_SHELL if shell
        opts |= LibMeshopt::REMESH_SOLVE if solve

        max_tris = LibMeshopt.meshopt_remesh(
          Pointer(LibC::Float).null,
          0_u64,
          in_idx.to_unsafe,
          in_idx.size.to_u64,
          pos_f.to_unsafe,
          verts.size.to_u64,
          12_u64,
          resolution.to_i32,
          opts
        )
        return {[] of Math::Vec3, [] of UInt32} if max_tris == 0

        tri_buf = Slice(LibC::Float).new(max_tris.to_i32 * 9)
        actual_tris = LibMeshopt.meshopt_remesh(
          tri_buf.to_unsafe,
          max_tris,
          in_idx.to_unsafe,
          in_idx.size.to_u64,
          pos_f.to_unsafe,
          verts.size.to_u64,
          12_u64,
          resolution.to_i32,
          opts
        )
        return {[] of Math::Vec3, [] of UInt32} if actual_tris == 0

        weld_triangle_soup(tri_buf, actual_tris.to_i32)
      end

      def self.apply(doc : Document, options : RemeshOptions = RemeshOptions.new) : RemeshReport
        if options.resolution < 4 || options.resolution > 256
          raise ValidationError.new("Remesh resolution must be in 4..256 (got #{options.resolution})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)
        before_insp = DocumentMetrics.summarize(doc)

        meshes = root.meshes
        accessors = root.accessors
        views = root.buffer_views
        if meshes.nil? || accessors.nil? || views.nil? || meshes.empty?
          return RemeshReport.new(
            0, 0, 0,
            before_insp.triangles, before_insp.triangles,
            before_insp.vertices, before_insp.vertices,
            bytes_before, bytes_before
          )
        end

        skip_mat_indices = resolve_skip_material_indices(root, options.skip_materials)
        protected_meshes = resolve_protected_meshes(root, meshes, options.protect_prefixes)
        skinned_meshes = resolve_skinned_meshes(root)

        primitives_processed = 0
        primitives_remeshed = 0
        primitives_protected = 0
        draco_skipped = 0
        mutated = false

        meshes.each_with_index do |mesh, m_idx|
          mesh_protected = protected_meshes.includes?(m_idx) || skinned_meshes.includes?(m_idx)
          mesh.primitives.each do |prim|
            if mesh_protected
              primitives_protected += 1
              next
            end
            if (mat_idx = prim.material) && skip_mat_indices.includes?(mat_idx)
              primitives_protected += 1
              next
            end
            if Schema::Extensions.draco_primitive?(prim)
              draco_skipped += 1
              next
            end
            next if Schema::Extensions.gaussian_splat_primitive?(prim)
            next unless prim.mode.nil? || prim.mode == 4
            next if (targets = prim.targets) && !targets.empty?

            pos_idx = prim.attributes["POSITION"]?
            next unless pos_idx && pos_idx >= 0 && pos_idx < accessors.size
            pos_view = doc.accessor_view(pos_idx)
            next unless pos_view && pos_view.count > 0

            verts = Array(Math::Vec3).new(pos_view.count) { |vi| pos_view.read_vec3(vi) }
            indices = if idx_acc = prim.indices
                        idx_view = doc.accessor_view(idx_acc)
                        next unless idx_view
                        tri_cnt = idx_view.count // 3
                        Array(UInt32).new(tri_cnt * 3) { |ii| idx_view.read_index(ii) }
                      else
                        tri_cnt = verts.size // 3
                        Array(UInt32).new(tri_cnt * 3, &.to_u32)
                      end
            next if indices.size < 3

            primitives_processed += 1
            out_verts, out_indices = remesh_geometry(
              verts,
              indices,
              options.resolution,
              shell: options.shell?,
              solve: options.solve?
            )
            next if out_verts.empty? || out_indices.size < 3

            out_normals = compute_smooth_normals(out_verts, out_indices)
            write_remeshed_primitive!(doc, prim, out_verts, out_normals, out_indices)
            primitives_remeshed += 1
            mutated = true
          end
        end

        Prune.apply(doc) if mutated
        after_insp = DocumentMetrics.summarize(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        RemeshReport.new(
          primitives_processed: primitives_processed,
          primitives_remeshed: primitives_remeshed,
          primitives_protected: primitives_protected,
          triangles_before: before_insp.triangles,
          triangles_after: after_insp.triangles,
          vertices_before: before_insp.vertices,
          vertices_after: after_insp.vertices,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          draco_primitives_skipped: draco_skipped
        )
      end

      private def self.weld_triangle_soup(tri_buf : Slice(LibC::Float), tri_count : Int32) : {Array(Math::Vec3), Array(UInt32)}
        verts = [] of Math::Vec3
        indices = Array(UInt32).new(tri_count * 3)
        q_map = Hash(QKey, UInt32).new

        vert_count = tri_count * 3
        raw_indices = Array(UInt32).new(vert_count) do |vi|
          off = vi * 3
          x = tri_buf[off].to_f64
          y = tri_buf[off + 1].to_f64
          z = tri_buf[off + 2].to_f64
          key = QKey.new((x * 1e5).round.to_i64, (y * 1e5).round.to_i64, (z * 1e5).round.to_i64)
          q_map[key]? || begin
            ni = verts.size.to_u32
            verts << Math::Vec3.new(x, y, z)
            q_map[key] = ni
            ni
          end
        end

        tri_count.times do |ti|
          i0 = raw_indices[ti * 3]
          i1 = raw_indices[ti * 3 + 1]
          i2 = raw_indices[ti * 3 + 2]
          next if i0 == i1 || i1 == i2 || i2 == i0
          indices << i0 << i1 << i2
        end

        {verts, indices}
      end

      private def self.compute_smooth_normals(verts : Array(Math::Vec3), indices : Array(UInt32)) : Array(Math::Vec3)
        acc = Array(Math::Vec3).new(verts.size) { Math::Vec3.new(0.0, 0.0, 0.0) }
        tri_cnt = indices.size // 3
        tri_cnt.times do |ti|
          i0 = indices[ti * 3].to_i32
          i1 = indices[ti * 3 + 1].to_i32
          i2 = indices[ti * 3 + 2].to_i32
          fn = (verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
          acc[i0] = acc[i0] + fn
          acc[i1] = acc[i1] + fn
          acc[i2] = acc[i2] + fn
        end
        acc.map do |n|
          len = n.length
          len > 1e-12 ? (n * (1.0 / len)) : Math::Vec3.new(0.0, 1.0, 0.0)
        end
      end

      private def self.write_remeshed_primitive!(
        doc : Document,
        prim : Schema::Primitive,
        verts : Array(Math::Vec3),
        normals : Array(Math::Vec3),
        indices : Array(UInt32),
      ) : Nil
        pos_bytes = Bytes.new(verts.size * 12)
        norm_bytes = Bytes.new(verts.size * 12)
        min_v = [Float64::MAX, Float64::MAX, Float64::MAX]
        max_v = [-Float64::MAX, -Float64::MAX, -Float64::MAX]

        verts.each_with_index do |v, i|
          min_v[0] = v.x if v.x < min_v[0]; max_v[0] = v.x if v.x > max_v[0]
          min_v[1] = v.y if v.y < min_v[1]; max_v[1] = v.y if v.y > max_v[1]
          min_v[2] = v.z if v.z < min_v[2]; max_v[2] = v.z if v.z > max_v[2]
          IO::ByteFormat::LittleEndian.encode(v.x.to_f32, pos_bytes[i * 12, 4])
          IO::ByteFormat::LittleEndian.encode(v.y.to_f32, pos_bytes[i * 12 + 4, 4])
          IO::ByteFormat::LittleEndian.encode(v.z.to_f32, pos_bytes[i * 12 + 8, 4])

          n = normals[i]
          IO::ByteFormat::LittleEndian.encode(n.x.to_f32, norm_bytes[i * 12, 4])
          IO::ByteFormat::LittleEndian.encode(n.y.to_f32, norm_bytes[i * 12 + 4, 4])
          IO::ByteFormat::LittleEndian.encode(n.z.to_f32, norm_bytes[i * 12 + 8, 4])
        end

        pos_acc = doc.append_accessor(
          pos_bytes,
          AccessorView::FLOAT,
          verts.size,
          "VEC3",
          target: AccessorView::ARRAY_BUFFER,
          min: min_v,
          max: max_v
        )
        norm_acc = doc.append_accessor(
          norm_bytes,
          AccessorView::FLOAT,
          verts.size,
          "VEC3",
          target: AccessorView::ARRAY_BUFFER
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
        idx_acc = doc.append_accessor(
          idx_bytes,
          use_u16 ? AccessorView::UNSIGNED_SHORT : AccessorView::UNSIGNED_INT,
          indices.size,
          "SCALAR",
          target: AccessorView::ELEMENT_ARRAY_BUFFER
        )

        prim.attributes.clear
        prim.attributes["POSITION"] = pos_acc
        prim.attributes["NORMAL"] = norm_acc
        prim.indices = idx_acc
      end

      private def self.resolve_skip_material_indices(root : Schema::Root, patterns : Array(String)) : Set(Int32)
        result = Set(Int32).new
        clean = patterns.reject(&.empty?)
        return result if clean.empty?
        mats = root.materials || return result
        mats.each_with_index do |mat, idx|
          name = mat.name || ""
          result << idx if clean.any? { |pat| Glob.match?(pat, name) }
        end
        result
      end

      private def self.resolve_protected_meshes(root : Schema::Root, meshes : Array(Schema::Mesh), prefixes : Array(String)) : Set(Int32)
        result = Set(Int32).new
        clean = prefixes.reject(&.empty?)
        return result if clean.empty?

        meshes.each_with_index do |mesh, m_idx|
          if (m_name = mesh.name) && clean.any? { |pref| m_name.starts_with?(pref) }
            result << m_idx
          end
        end

        nodes = root.nodes
        return result if nodes.nil? || nodes.empty?

        protected_nodes = Set(Int32).new
        nodes.each_with_index do |node, n_idx|
          if (n_name = node.name) && clean.any? { |pref| n_name.starts_with?(pref) }
            mark_node_subtree(nodes, n_idx, protected_nodes)
          end
        end
        protected_nodes.each do |n_idx|
          if m_idx = nodes[n_idx].mesh
            result << m_idx
          end
        end
        result
      end

      private def self.mark_node_subtree(nodes : Array(Schema::Node), nid : Int32, out_set : Set(Int32)) : Nil
        return if nid < 0 || nid >= nodes.size || out_set.includes?(nid)
        out_set << nid
        if children = nodes[nid].children
          children.each { |child| mark_node_subtree(nodes, child, out_set) }
        end
      end

      private def self.resolve_skinned_meshes(root : Schema::Root) : Set(Int32)
        result = Set(Int32).new
        nodes = root.nodes || return result
        nodes.each do |node|
          if !node.skin.nil? && (m_idx = node.mesh)
            result << m_idx
          end
        end
        result
      end
    end
  end
end
