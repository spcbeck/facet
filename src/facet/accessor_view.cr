module Facet
  class AccessorView
    BYTE           = 5120
    UNSIGNED_BYTE  = 5121
    SHORT          = 5122
    UNSIGNED_SHORT = 5123
    UNSIGNED_INT   = 5125
    FLOAT          = 5126

    ARRAY_BUFFER         = 34962
    ELEMENT_ARRAY_BUFFER = 34963

    getter accessor : Schema::Accessor

    @component_size : Int32
    @component_count : Int32
    @element_byte_size : Int32
    @normalized : Bool
    @base_offset : Int32
    @view_bytes : Bytes?
    @stride : Int32
    @sparse_map : Hash(Int32, Int32)?
    @sparse_values_bytes : Bytes?
    @sparse_values_offset : Int32

    def initialize(@document : Document, @accessor : Schema::Accessor)
      @component_size = self.class.component_byte_size(@accessor.component_type)
      @component_count = self.class.type_component_count(@accessor.type)
      @element_byte_size = @component_size * @component_count
      @normalized = @accessor.normalized == true
      @base_offset = @accessor.byte_offset || 0

      if bv_idx = @accessor.buffer_view
        @view_bytes = @document.buffer_view_bytes(bv_idx)
        views = @document.root.buffer_views
        bv = (views && bv_idx >= 0 && bv_idx < views.size) ? views[bv_idx] : nil
        @stride = bv.try(&.byte_stride) || @element_byte_size
      else
        @view_bytes = nil
        @stride = @element_byte_size
      end

      @sparse_map = nil
      @sparse_values_bytes = nil
      @sparse_values_offset = 0
      init_sparse
    end

    def count : Int32
      @accessor.count
    end

    def self.valid_component_type?(component_type : Int32) : Bool
      case component_type
      when BYTE, UNSIGNED_BYTE, SHORT, UNSIGNED_SHORT, UNSIGNED_INT, FLOAT
        true
      else
        false
      end
    end

    def self.component_byte_size(component_type : Int32) : Int32
      case component_type
      when BYTE, UNSIGNED_BYTE
        1
      when SHORT, UNSIGNED_SHORT
        2
      when UNSIGNED_INT, FLOAT
        4
      else
        raise ParseError.new("Unsupported accessor componentType: #{component_type}")
      end
    end

    def self.type_component_count(type : String) : Int32
      case type
      when "SCALAR"
        1
      when "VEC2"
        2
      when "VEC3"
        3
      when "VEC4", "MAT2"
        4
      when "MAT3"
        9
      when "MAT4"
        16
      else
        raise ParseError.new("Unsupported accessor type: #{type}")
      end
    end

    def read_index(index : Int32) : UInt32
      validate_index!(index)
      if (slot = sparse_slot(index)) && (bytes = @sparse_values_bytes)
        offset = @sparse_values_offset + slot * @element_byte_size
        return read_raw_uint(bytes, offset, @accessor.component_type)
      end

      bytes = @view_bytes
      return 0_u32 unless bytes
      offset = @base_offset + index * @stride
      read_raw_uint(bytes, offset, @accessor.component_type)
    end

    def read_scalar(index : Int32) : Float64
      read_component(index, 0)
    end

    def read_raw_component(index : Int32, comp : Int32) : Float64
      read_component(index, comp, normalized: false)
    end

    def read_vec2(index : Int32) : Math::Vec2
      Math::Vec2.new(
        read_component(index, 0),
        read_component(index, 1)
      )
    end

    def read_vec3(index : Int32) : Math::Vec3
      Math::Vec3.new(
        read_component(index, 0),
        read_component(index, 1),
        read_component(index, 2)
      )
    end

    def read_vec4(index : Int32) : Math::Vec4
      Math::Vec4.new(
        read_component(index, 0),
        read_component(index, 1),
        read_component(index, 2),
        read_component(index, 3)
      )
    end

    def read_mat4(index : Int32) : Math::Mat4
      arr = StaticArray(Float64, 16).new(0.0)
      16.times { |c| arr[c] = read_component(index, c) }
      Math::Mat4.new(arr)
    end

    def each_vec3(& : Math::Vec3 ->) : Nil
      count.times do |i|
        yield read_vec3(i)
      end
    end

    def compute_aabb : Math::AABB
      box = Math::AABB.empty
      each_vec3 do |v|
        box = box.expand(v)
      end
      box
    end

    private def init_sparse : Nil
      sparse = @accessor.sparse
      return unless sparse

      raise ParseError.new("Invalid sparse accessor count: #{sparse.count}") if sparse.count < 0

      idx_offset = sparse.indices.byte_offset || 0
      val_offset = sparse.values.byte_offset || 0
      if idx_offset < 0 || val_offset < 0
        raise ParseError.new("Invalid negative sparse byteOffset")
      end

      comp_type = sparse.indices.component_type
      unless comp_type == UNSIGNED_BYTE || comp_type == UNSIGNED_SHORT || comp_type == UNSIGNED_INT
        raise ParseError.new("Invalid sparse index componentType: #{comp_type}")
      end

      idx_bv = sparse.indices.buffer_view
      val_bv = sparse.values.buffer_view
      idx_bytes = @document.buffer_view_bytes(idx_bv)
      val_bytes = @document.buffer_view_bytes(val_bv)
      return unless idx_bytes && val_bytes

      idx_stride = self.class.component_byte_size(comp_type)
      map = Hash(Int32, Int32).new(initial_capacity: sparse.count)

      sparse.count.times do |slot|
        pos = idx_offset + slot * idx_stride
        break if pos + idx_stride > idx_bytes.size
        elem_idx = read_raw_uint(idx_bytes, pos, comp_type).to_i32
        map[elem_idx] = slot
      end

      @sparse_map = map
      @sparse_values_bytes = val_bytes
      @sparse_values_offset = val_offset
    end

    private def sparse_slot(index : Int32) : Int32?
      if map = @sparse_map
        map[index]?
      end
    end

    private def validate_index!(index : Int32) : Nil
      if index < 0 || index >= @accessor.count
        raise IndexError.new("Accessor index #{index} out of bounds (count=#{@accessor.count})")
      end
    end

    private def read_component(index : Int32, comp : Int32, normalized : Bool = @normalized) : Float64
      validate_index!(index)
      raise IndexError.new("Component #{comp} out of bounds for #{@accessor.type}") if comp >= @component_count

      if (slot = sparse_slot(index)) && (bytes = @sparse_values_bytes)
        offset = @sparse_values_offset + slot * @element_byte_size + comp * @component_size
        return read_raw_float(bytes, offset, normalized)
      end

      bytes = @view_bytes
      return 0.0 unless bytes
      offset = @base_offset + index * @stride + comp * @component_size
      read_raw_float(bytes, offset, normalized)
    end

    private def read_raw_float(bytes : Bytes, offset : Int32, normalized : Bool = @normalized) : Float64
      if offset < 0 || offset + @component_size > bytes.size
        raise ParseError.new("Accessor read out of bufferView bounds (offset=#{offset}, size=#{bytes.size})")
      end

      slice = bytes[offset, @component_size]
      case @accessor.component_type
      when FLOAT
        IO::ByteFormat::LittleEndian.decode(Float32, slice).to_f64
      when UNSIGNED_BYTE
        v = slice[0].to_f64
        normalized ? (v / 255.0) : v
      when BYTE
        v = slice[0].to_i8!.to_f64
        normalized ? ::Math.max(v / 127.0, -1.0) : v
      when UNSIGNED_SHORT
        v = IO::ByteFormat::LittleEndian.decode(UInt16, slice).to_f64
        normalized ? (v / 65535.0) : v
      when SHORT
        v = IO::ByteFormat::LittleEndian.decode(Int16, slice).to_f64
        normalized ? ::Math.max(v / 32767.0, -1.0) : v
      when UNSIGNED_INT
        IO::ByteFormat::LittleEndian.decode(UInt32, slice).to_f64
      else
        raise ParseError.new("Unsupported accessor componentType: #{@accessor.component_type}")
      end
    end

    private def read_raw_uint(bytes : Bytes, offset : Int32, comp_type : Int32) : UInt32
      size = self.class.component_byte_size(comp_type)
      if offset < 0 || offset + size > bytes.size
        raise ParseError.new("Index accessor read out of bufferView bounds (offset=#{offset}, size=#{bytes.size})")
      end

      slice = bytes[offset, size]
      case comp_type
      when UNSIGNED_BYTE
        slice[0].to_u32
      when UNSIGNED_SHORT
        IO::ByteFormat::LittleEndian.decode(UInt16, slice).to_u32
      when UNSIGNED_INT
        IO::ByteFormat::LittleEndian.decode(UInt32, slice)
      else
        raise ParseError.new("Invalid index componentType: #{comp_type}")
      end
    end

    def self.compute_min_max(
      data : Bytes,
      count : Int32,
      comp_type : Int32,
      comp_count : Int32,
      normalized : Bool,
    ) : {Array(Float64)?, Array(Float64)?}
      return {nil, nil} if count <= 0 || comp_count <= 0

      min_vals = Array(Float64).new(comp_count, Float64::INFINITY)
      max_vals = Array(Float64).new(comp_count, -Float64::INFINITY)
      comp_size = component_byte_size(comp_type)
      elem_size = comp_size * comp_count

      count.times do |i|
        base = i * elem_size
        comp_count.times do |comp|
          v = decode_numeric(data, base + comp * comp_size, comp_type, normalized)
          return {nil, nil} unless v.finite?
          min_vals[comp] = v if v < min_vals[comp]
          max_vals[comp] = v if v > max_vals[comp]
        end
      end

      {min_vals, max_vals}
    end

    def self.decode_numeric(bytes : Bytes, offset : Int32, comp_type : Int32, normalized : Bool) : Float64
      case comp_type
      when FLOAT
        IO::ByteFormat::LittleEndian.decode(Float32, bytes[offset, 4]).to_f64
      when UNSIGNED_BYTE
        v = bytes[offset].to_f64
        normalized ? (v / 255.0) : v
      when BYTE
        v = bytes[offset].to_i8!.to_f64
        normalized ? ::Math.max(v / 127.0, -1.0) : v
      when UNSIGNED_SHORT
        v = IO::ByteFormat::LittleEndian.decode(UInt16, bytes[offset, 2]).to_f64
        normalized ? (v / 65535.0) : v
      when SHORT
        v = IO::ByteFormat::LittleEndian.decode(Int16, bytes[offset, 2]).to_f64
        normalized ? ::Math.max(v / 32767.0, -1.0) : v
      when UNSIGNED_INT
        IO::ByteFormat::LittleEndian.decode(UInt32, bytes[offset, 4]).to_f64
      else
        0.0
      end
    end
  end
end
