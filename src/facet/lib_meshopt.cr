require "./lib_cpp_native"

module Facet
  lib LibCppNative
    SIMPLIFY_LOCK_BORDER = 1_u32
    REMESH_SHELL         = 1_u32
    REMESH_SOLVE         = 2_u32

    struct MeshoptMeshlet
      vertex_offset : LibC::UInt
      triangle_offset : LibC::UInt
      vertex_count : LibC::UInt
      triangle_count : LibC::UInt
    end

    struct FacetClodGroup
      depth : Int32
      cluster_count : Int32
      simplified_center : StaticArray(LibC::Float, 3)
      simplified_radius : LibC::Float
      simplified_error : LibC::Float
    end

    struct FacetClodCluster
      group_id : Int32
      refined_group_id : Int32
      vertex_count : UInt32
      triangle_count : UInt32
      vertex_offset : UInt32
      triangle_offset : UInt32
      center : StaticArray(LibC::Float, 3)
      radius : LibC::Float
      error : LibC::Float
    end

    struct FacetClodResult
      groups : FacetClodGroup*
      group_count : LibC::SizeT
      clusters : FacetClodCluster*
      cluster_count : LibC::SizeT
      meshlet_vertices : UInt32*
      meshlet_vertex_count : LibC::SizeT
      meshlet_triangles : UInt8*
      meshlet_triangle_bytes : LibC::SizeT
      max_depth : Int32
    end

    fun meshopt_simplify(
      destination : UInt32*,
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_positions : LibC::Float*,
      vertex_count : LibC::SizeT,
      vertex_positions_stride : LibC::SizeT,
      target_index_count : LibC::SizeT,
      target_error : LibC::Float,
      options : LibC::UInt,
      result_error : LibC::Float*,
    ) : LibC::SizeT

    fun meshopt_simplifyWithAttributes(
      destination : UInt32*,
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_positions : LibC::Float*,
      vertex_count : LibC::SizeT,
      vertex_positions_stride : LibC::SizeT,
      vertex_attributes : LibC::Float*,
      vertex_attributes_stride : LibC::SizeT,
      attribute_weights : LibC::Float*,
      attribute_count : LibC::SizeT,
      vertex_lock : UInt8*,
      target_index_count : LibC::SizeT,
      target_error : LibC::Float,
      options : LibC::UInt,
      result_error : LibC::Float*,
    ) : LibC::SizeT

    fun meshopt_optimizeVertexCache(
      destination : UInt32*,
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_count : LibC::SizeT,
    ) : Void

    fun meshopt_optimizeOverdraw(
      destination : UInt32*,
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_positions : LibC::Float*,
      vertex_count : LibC::SizeT,
      vertex_positions_stride : LibC::SizeT,
      threshold : LibC::Float,
    ) : Void

    fun meshopt_optimizeVertexFetchRemap(
      destination : UInt32*,
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_count : LibC::SizeT,
    ) : LibC::SizeT

    fun meshopt_remapVertexBuffer(
      destination : Void*,
      vertices : Void*,
      vertex_count : LibC::SizeT,
      vertex_size : LibC::SizeT,
      remap : UInt32*,
    ) : Void

    fun meshopt_remapIndexBuffer(
      destination : UInt32*,
      indices : UInt32*,
      index_count : LibC::SizeT,
      remap : UInt32*,
    ) : Void

    fun meshopt_encodeIndexBuffer(
      buffer : UInt8*,
      buffer_size : LibC::SizeT,
      indices : UInt32*,
      index_count : LibC::SizeT,
    ) : LibC::SizeT

    fun meshopt_encodeIndexBufferBound(
      index_count : LibC::SizeT,
      vertex_count : LibC::SizeT,
    ) : LibC::SizeT

    fun meshopt_decodeIndexBuffer(
      destination : Void*,
      index_count : LibC::SizeT,
      index_size : LibC::SizeT,
      buffer : UInt8*,
      buffer_size : LibC::SizeT,
    ) : Int32

    fun meshopt_encodeIndexSequence(
      buffer : UInt8*,
      buffer_size : LibC::SizeT,
      indices : UInt32*,
      index_count : LibC::SizeT,
    ) : LibC::SizeT

    fun meshopt_encodeIndexSequenceBound(
      index_count : LibC::SizeT,
      vertex_count : LibC::SizeT,
    ) : LibC::SizeT

    fun meshopt_decodeIndexSequence(
      destination : Void*,
      index_count : LibC::SizeT,
      index_size : LibC::SizeT,
      buffer : UInt8*,
      buffer_size : LibC::SizeT,
    ) : Int32

    fun meshopt_encodeVertexBufferLevel(
      buffer : UInt8*,
      buffer_size : LibC::SizeT,
      vertices : Void*,
      vertex_count : LibC::SizeT,
      vertex_size : LibC::SizeT,
      level : Int32,
      version : Int32,
    ) : LibC::SizeT

    fun meshopt_encodeVertexBufferBound(
      vertex_count : LibC::SizeT,
      vertex_size : LibC::SizeT,
    ) : LibC::SizeT

    fun meshopt_decodeVertexBuffer(
      destination : Void*,
      vertex_count : LibC::SizeT,
      vertex_size : LibC::SizeT,
      buffer : UInt8*,
      buffer_size : LibC::SizeT,
    ) : Int32

    fun meshopt_decodeFilterOct(buffer : Void*, count : LibC::SizeT, stride : LibC::SizeT) : Void
    fun meshopt_decodeFilterQuat(buffer : Void*, count : LibC::SizeT, stride : LibC::SizeT) : Void
    fun meshopt_decodeFilterExp(buffer : Void*, count : LibC::SizeT, stride : LibC::SizeT) : Void

    enum MeshoptEncodeExpMode
      Separate        = 0
      SharedVector    = 1
      SharedComponent = 2
      Clamped         = 3
    end

    fun meshopt_encodeFilterOct(
      destination : Void*,
      count : LibC::SizeT,
      stride : LibC::SizeT,
      bits : Int32,
      data : LibC::Float*,
    ) : Void

    fun meshopt_encodeFilterQuat(
      destination : Void*,
      count : LibC::SizeT,
      stride : LibC::SizeT,
      bits : Int32,
      data : LibC::Float*,
    ) : Void

    fun meshopt_encodeFilterExp(
      destination : Void*,
      count : LibC::SizeT,
      stride : LibC::SizeT,
      bits : Int32,
      data : LibC::Float*,
      mode : MeshoptEncodeExpMode,
    ) : Void

    fun meshopt_remesh(
      destination : LibC::Float*,
      max_triangle_count : LibC::SizeT,
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_positions : LibC::Float*,
      vertex_count : LibC::SizeT,
      vertex_positions_stride : LibC::SizeT,
      resolution : Int32,
      options : LibC::UInt,
    ) : LibC::SizeT

    fun meshopt_buildMeshlets(
      meshlets : MeshoptMeshlet*,
      meshlet_vertices : LibC::UInt*,
      meshlet_triangles : UInt8*,
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_positions : LibC::Float*,
      vertex_count : LibC::SizeT,
      vertex_positions_stride : LibC::SizeT,
      max_vertices : LibC::SizeT,
      max_triangles : LibC::SizeT,
      cone_weight : LibC::Float,
    ) : LibC::SizeT

    fun meshopt_buildMeshletsBound(
      index_count : LibC::SizeT,
      max_vertices : LibC::SizeT,
      max_triangles : LibC::SizeT,
    ) : LibC::SizeT

    fun facet_build_cluster_lod(
      indices : UInt32*,
      index_count : LibC::SizeT,
      vertex_positions : LibC::Float*,
      vertex_count : LibC::SizeT,
      vertex_positions_stride : LibC::SizeT,
      max_vertices : LibC::SizeT,
      max_triangles : LibC::SizeT,
      partition_size : LibC::SizeT,
      out_result : FacetClodResult*,
    ) : Int32

    fun facet_free_cluster_lod(result : FacetClodResult*) : Void
  end

  alias LibMeshopt = LibCppNative
end
