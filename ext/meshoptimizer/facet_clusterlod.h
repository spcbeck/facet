#ifndef FACET_CLUSTERLOD_H
#define FACET_CLUSTERLOD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FacetClodGroup {
    int32_t depth;
    int32_t cluster_count;
    float simplified_center[3];
    float simplified_radius;
    float simplified_error;
} FacetClodGroup;

typedef struct FacetClodCluster {
    int32_t group_id;
    int32_t refined_group_id;
    uint32_t vertex_count;
    uint32_t triangle_count;
    uint32_t vertex_offset;
    uint32_t triangle_offset;
    float center[3];
    float radius;
    float error;
} FacetClodCluster;

typedef struct FacetClodResult {
    FacetClodGroup* groups;
    size_t group_count;
    FacetClodCluster* clusters;
    size_t cluster_count;
    uint32_t* meshlet_vertices;
    size_t meshlet_vertex_count;
    uint8_t* meshlet_triangles;
    size_t meshlet_triangle_bytes;
    int32_t max_depth;
} FacetClodResult;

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
);

void facet_free_cluster_lod(FacetClodResult* result);

#ifdef __cplusplus
}
#endif

#endif
