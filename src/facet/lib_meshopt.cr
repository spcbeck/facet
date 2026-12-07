module Facet
  {% if flag?(:darwin) %}
    @[Link(ldflags: "#{__DIR__}/../../ext/meshoptimizer/libmeshoptimizer.a -lc++")]
  {% else %}
    @[Link(ldflags: "#{__DIR__}/../../ext/meshoptimizer/libmeshoptimizer.a -lstdc++")]
  {% end %}
  lib LibMeshopt
    SIMPLIFY_LOCK_BORDER = 1_u32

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

    enum EncodeExpMode : Int32
      Separate        = 0
      SharedVector    = 1
      SharedComponent = 2
      Clamped         = 3
    end

    fun meshopt_encodeFilterExp(
      destination : Void*,
      count : LibC::SizeT,
      stride : LibC::SizeT,
      bits : Int32,
      data : LibC::Float*,
      mode : EncodeExpMode,
    ) : Void

    fun meshopt_quantizeHalf(v : LibC::Float) : UInt16
  end
end
