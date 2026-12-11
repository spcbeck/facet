require "json"

module Facet
  module Transforms
    struct ClusterLodOptions
      getter max_vertices : Int32
      getter max_triangles : Int32
      getter partition_size : Int32
      getter out_bin : String?

      def initialize(
        @max_vertices : Int32 = 64,
        @max_triangles : Int32 = 128,
        @partition_size : Int32 = 16,
        @out_bin : String? = nil,
      )
      end
    end

    struct ClusterLodMeshSummary
      include JSON::Serializable

      getter mesh_index : Int32
      getter primitive_index : Int32
      getter mesh_name : String?
      getter source_triangles : Int64
      getter group_count : Int32
      getter cluster_count : Int32
      getter max_depth : Int32
      getter avg_triangles_per_cluster : Float64
      getter meshlet_bytes : Int64

      def initialize(
        @mesh_index : Int32,
        @primitive_index : Int32,
        @mesh_name : String?,
        @source_triangles : Int64,
        @group_count : Int32,
        @cluster_count : Int32,
        @max_depth : Int32,
        @avg_triangles_per_cluster : Float64,
        @meshlet_bytes : Int64,
      )
      end
    end

    struct ClusterLodReport
      include JSON::Serializable

      getter meshes_processed : Int32
      getter total_groups : Int32
      getter total_clusters : Int32
      getter max_depth : Int32
      getter avg_triangles_per_cluster : Float64
      getter total_meshlet_bytes : Int64
      getter bin_path : String?
      getter bin_bytes : Int64
      getter meshes : Array(ClusterLodMeshSummary)

      def initialize(
        @meshes_processed : Int32,
        @total_groups : Int32,
        @total_clusters : Int32,
        @max_depth : Int32,
        @avg_triangles_per_cluster : Float64,
        @total_meshlet_bytes : Int64,
        @bin_path : String?,
        @bin_bytes : Int64,
        @meshes : Array(ClusterLodMeshSummary),
      )
      end
    end

    module ClusterLod
      BIN_MAGIC = "FCLOD1\0\0".to_slice

      def self.apply(doc : Document, options : ClusterLodOptions = ClusterLodOptions.new) : ClusterLodReport
        if options.max_vertices < 3 || options.max_vertices > 256
          raise ValidationError.new("Cluster LOD --max-vertices must be in 3..256 (got #{options.max_vertices})")
        end
        if options.max_triangles < 4 || options.max_triangles > 256
          raise ValidationError.new("Cluster LOD --max-triangles must be in 4..256 (got #{options.max_triangles})")
        end
        if options.partition_size < 2 || options.partition_size > 128
          raise ValidationError.new("Cluster LOD --partition-size must be in 2..128 (got #{options.partition_size})")
        end

        root = doc.root
        meshes = root.meshes || [] of Schema::Mesh
        summaries = [] of ClusterLodMeshSummary
        total_groups = 0
        total_clusters = 0
        max_depth = 0
        total_cluster_tris = 0_i64
        total_meshlet_bytes = 0_i64
        bin_chunks = [] of Bytes

        meshes.each_with_index do |mesh, m_idx|
          mesh.primitives.each_with_index do |prim, p_idx|
            next unless prim.mode.nil? || prim.mode == 4
            next if Schema::Extensions.draco_primitive?(prim) || Schema::Extensions.gaussian_splat_primitive?(prim)

            pos_idx = prim.attributes["POSITION"]?
            next unless pos_idx
            pos_view = doc.accessor_view(pos_idx)
            next unless pos_view && pos_view.count > 0

            indices = if idx_acc = prim.indices
                        idx_view = doc.accessor_view(idx_acc)
                        next unless idx_view
                        tri_cnt = idx_view.count // 3
                        Array(UInt32).new(tri_cnt * 3) { |ii| idx_view.read_index(ii) }
                      else
                        tri_cnt = pos_view.count // 3
                        Array(UInt32).new(tri_cnt * 3, &.to_u32)
                      end
            next if indices.size < 3

            pos_f = Slice(LibC::Float).new(pos_view.count * 3)
            pos_view.count.times do |vi|
              v = pos_view.read_vec3(vi)
              pos_f[vi * 3] = v.x.to_f32
              pos_f[vi * 3 + 1] = v.y.to_f32
              pos_f[vi * 3 + 2] = v.z.to_f32
            end

            idx_slice = Slice(UInt32).new(indices.size) { |i| indices[i] }
            res = LibMeshopt::FacetClodResult.new
            ok = LibMeshopt.facet_build_cluster_lod(
              idx_slice.to_unsafe,
              idx_slice.size.to_u64,
              pos_f.to_unsafe,
              pos_view.count.to_u64,
              12_u64,
              options.max_vertices.to_u64,
              options.max_triangles.to_u64,
              options.partition_size.to_u64,
              pointerof(res)
            )
            if ok == 0
              raise ParseError.new("Failed to build cluster LOD hierarchy for mesh #{m_idx} primitive #{p_idx}")
            end

            begin
              g_cnt = res.group_count.to_i32
              c_cnt = res.cluster_count.to_i32
              v_cnt = res.meshlet_vertex_count.to_i64
              t_cnt = res.meshlet_triangle_bytes.to_i64
              m_bytes = (g_cnt.to_i64 * sizeof(LibMeshopt::FacetClodGroup)) +
                        (c_cnt.to_i64 * sizeof(LibMeshopt::FacetClodCluster)) +
                        (v_cnt * 4_i64) +
                        t_cnt

              prim_tris = 0_i64
              c_cnt.times do |ci|
                prim_tris += res.clusters[ci].triangle_count.to_i64
              end

              avg_tris = c_cnt > 0 ? (prim_tris.to_f64 / c_cnt.to_f64).round(2) : 0.0
              summaries << ClusterLodMeshSummary.new(
                mesh_index: m_idx,
                primitive_index: p_idx,
                mesh_name: mesh.name,
                source_triangles: (indices.size // 3).to_i64,
                group_count: g_cnt,
                cluster_count: c_cnt,
                max_depth: res.max_depth,
                avg_triangles_per_cluster: avg_tris,
                meshlet_bytes: m_bytes
              )

              total_groups += g_cnt
              total_clusters += c_cnt
              total_cluster_tris += prim_tris
              total_meshlet_bytes += m_bytes
              max_depth = res.max_depth if res.max_depth > max_depth

              if options.out_bin
                bin_chunks << serialize_primitive_bin(m_idx, p_idx, pointerof(res))
              end
            ensure
              LibMeshopt.facet_free_cluster_lod(pointerof(res))
            end
          end
        end

        bin_bytes = 0_i64
        if out_path = options.out_bin
          payload = build_binary_archive(bin_chunks)
          FS.atomic_write(out_path, payload)
          bin_bytes = payload.size.to_i64
        end

        overall_avg = total_clusters > 0 ? (total_cluster_tris.to_f64 / total_clusters.to_f64).round(2) : 0.0
        ClusterLodReport.new(
          meshes_processed: summaries.size,
          total_groups: total_groups,
          total_clusters: total_clusters,
          max_depth: max_depth,
          avg_triangles_per_cluster: overall_avg,
          total_meshlet_bytes: total_meshlet_bytes,
          bin_path: options.out_bin,
          bin_bytes: bin_bytes,
          meshes: summaries
        )
      end

      private def self.serialize_primitive_bin(m_idx : Int32, p_idx : Int32, res : LibMeshopt::FacetClodResult*) : Bytes
        r = res.value
        io = IO::Memory.new
        io.write_bytes(m_idx.to_i32, IO::ByteFormat::LittleEndian)
        io.write_bytes(p_idx.to_i32, IO::ByteFormat::LittleEndian)
        io.write_bytes(r.group_count.to_u32, IO::ByteFormat::LittleEndian)
        io.write_bytes(r.cluster_count.to_u32, IO::ByteFormat::LittleEndian)
        io.write_bytes(r.meshlet_vertex_count.to_u32, IO::ByteFormat::LittleEndian)
        io.write_bytes(r.meshlet_triangle_bytes.to_u32, IO::ByteFormat::LittleEndian)
        io.write_bytes(r.max_depth.to_i32, IO::ByteFormat::LittleEndian)

        if r.group_count > 0 && !r.groups.null?
          g_bytes = r.group_count.to_i32 * sizeof(LibMeshopt::FacetClodGroup)
          io.write(Slice.new(r.groups.as(UInt8*), g_bytes))
        end
        if r.cluster_count > 0 && !r.clusters.null?
          c_bytes = r.cluster_count.to_i32 * sizeof(LibMeshopt::FacetClodCluster)
          io.write(Slice.new(r.clusters.as(UInt8*), c_bytes))
        end
        if r.meshlet_vertex_count > 0 && !r.meshlet_vertices.null?
          v_bytes = r.meshlet_vertex_count.to_i32 * 4
          io.write(Slice.new(r.meshlet_vertices.as(UInt8*), v_bytes))
        end
        if r.meshlet_triangle_bytes > 0 && !r.meshlet_triangles.null?
          io.write(Slice.new(r.meshlet_triangles, r.meshlet_triangle_bytes.to_i32))
        end
        io.to_slice
      end

      private def self.build_binary_archive(chunks : Array(Bytes)) : Bytes
        io = IO::Memory.new
        io.write(BIN_MAGIC)
        io.write_bytes(chunks.size.to_u32, IO::ByteFormat::LittleEndian)
        chunks.each { |chunk| io.write(chunk) }
        io.to_slice
      end
    end
  end
end
