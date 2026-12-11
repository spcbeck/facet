#include "facet_clusterlod.h"
#include "meshoptimizer.h"

#define CLUSTERLOD_IMPLEMENTATION
#include "clusterlod.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace {

struct ClodCollector {
    std::vector<FacetClodGroup> groups;
    std::vector<FacetClodCluster> clusters;
    std::vector<uint32_t> meshlet_vertices;
    std::vector<uint8_t> meshlet_triangles;
    int32_t max_depth = 0;

    int on_group(clodGroup group, const clodCluster* grp_clusters, size_t count) {
        const int32_t gid = static_cast<int32_t>(groups.size());
        if (group.depth > max_depth) {
            max_depth = group.depth;
        }

        FacetClodGroup fg{};
        fg.depth = group.depth;
        fg.cluster_count = static_cast<int32_t>(count);
        fg.simplified_center[0] = group.simplified.center[0];
        fg.simplified_center[1] = group.simplified.center[1];
        fg.simplified_center[2] = group.simplified.center[2];
        fg.simplified_radius = group.simplified.radius;
        fg.simplified_error = group.simplified.error;
        groups.push_back(fg);

        for (size_t i = 0; i < count; ++i) {
            const clodCluster& c = grp_clusters[i];
            const size_t tri_count = c.index_count / 3;
            const size_t v_off = meshlet_vertices.size();
            const size_t t_off = meshlet_triangles.size();

            meshlet_vertices.resize(v_off + c.vertex_count);
            meshlet_triangles.resize(t_off + c.index_count);

            const size_t unique_v = clodLocalIndices(
                meshlet_vertices.data() + v_off,
                meshlet_triangles.data() + t_off,
                c.indices,
                c.index_count
            );

            FacetClodCluster fc{};
            fc.group_id = gid;
            fc.refined_group_id = c.refined;
            fc.vertex_count = static_cast<uint32_t>(unique_v);
            fc.triangle_count = static_cast<uint32_t>(tri_count);
            fc.vertex_offset = static_cast<uint32_t>(v_off);
            fc.triangle_offset = static_cast<uint32_t>(t_off);
            fc.center[0] = c.bounds.center[0];
            fc.center[1] = c.bounds.center[1];
            fc.center[2] = c.bounds.center[2];
            fc.radius = c.bounds.radius;
            fc.error = c.bounds.error;
            clusters.push_back(fc);
        }

        return gid;
    }
};

template <typename T>
T* alloc_copy(const std::vector<T>& vec) {
    if (vec.empty()) return nullptr;
    const size_t bytes = vec.size() * sizeof(T);
    T* dst = static_cast<T*>(std::malloc(bytes));
    if (!dst) return nullptr;
    std::memcpy(dst, vec.data(), bytes);
    return dst;
}

}  // namespace

extern "C" {

int facet_build_cluster_lod(
    const unsigned int* indices,
    size_t index_count,
    const float* vertex_positions,
    size_t vertex_count,
    size_t vertex_positions_stride,
    size_t max_vertices,
    size_t max_triangles,
    size_t partition_size,
    FacetClodResult* out_result
) {
    if (!indices || !vertex_positions || !out_result || index_count < 3 || vertex_count == 0) {
        return 0;
    }
    std::memset(out_result, 0, sizeof(FacetClodResult));

    const size_t clamped_tris = std::clamp<size_t>(max_triangles == 0 ? 128 : max_triangles, 4, 256);
    const size_t clamped_verts = std::clamp<size_t>(max_vertices == 0 ? 64 : max_vertices, 3, 256);
    const size_t clamped_part = std::clamp<size_t>(partition_size == 0 ? 16 : partition_size, 2, 128);

    clodConfig config = clodDefaultConfig(clamped_tris);
    config.max_vertices = clamped_verts;
    config.min_triangles = std::max<size_t>(1, clamped_tris / 3);
    config.max_triangles = clamped_tris;
    config.partition_size = clamped_part;

    clodMesh mesh = {};
    mesh.indices = indices;
    mesh.index_count = index_count;
    mesh.vertex_count = vertex_count;
    mesh.vertex_positions = vertex_positions;
    mesh.vertex_positions_stride = vertex_positions_stride;

    ClodCollector collector;
    clodBuild(config, mesh, [&](clodGroup group, const clodCluster* clusters, size_t count) -> int {
        return collector.on_group(group, clusters, count);
    });

    out_result->groups = alloc_copy(collector.groups);
    out_result->group_count = collector.groups.size();
    out_result->clusters = alloc_copy(collector.clusters);
    out_result->cluster_count = collector.clusters.size();
    out_result->meshlet_vertices = alloc_copy(collector.meshlet_vertices);
    out_result->meshlet_vertex_count = collector.meshlet_vertices.size();
    out_result->meshlet_triangles = alloc_copy(collector.meshlet_triangles);
    out_result->meshlet_triangle_bytes = collector.meshlet_triangles.size();
    out_result->max_depth = collector.max_depth;

    if ((out_result->group_count > 0 && !out_result->groups) ||
        (out_result->cluster_count > 0 && !out_result->clusters) ||
        (out_result->meshlet_vertex_count > 0 && !out_result->meshlet_vertices) ||
        (out_result->meshlet_triangle_bytes > 0 && !out_result->meshlet_triangles)) {
        facet_free_cluster_lod(out_result);
        return 0;
    }

    return 1;
}

void facet_free_cluster_lod(FacetClodResult* result) {
    if (!result) return;
    std::free(result->groups);
    std::free(result->clusters);
    std::free(result->meshlet_vertices);
    std::free(result->meshlet_triangles);
    std::memset(result, 0, sizeof(FacetClodResult));
}

}  // extern "C"
