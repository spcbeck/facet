require "./spec_helper"

describe Facet::AccessorView do
  it "reads interleaved attributes with byteStride" do
    # 2 vertices, stride 20 bytes: VEC3 Float32 (12B) + VEC2 Float32 (8B)
    buf = IO::Memory.new
    [1.0_f32, 2.0_f32, 3.0_f32, 0.25_f32, 0.5_f32].each { |val| buf.write_bytes(val, IO::ByteFormat::LittleEndian) }
    [4.0_f32, 5.0_f32, 6.0_f32, 0.75_f32, 1.0_f32].each { |val| buf.write_bytes(val, IO::ByteFormat::LittleEndian) }
    raw = buf.to_slice

    root = Facet::Schema::Root.new(
      buffers: [Facet::Schema::Buffer.new(byte_length: raw.size)],
      buffer_views: [Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: raw.size, byte_stride: 20)],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, byte_offset: 0, component_type: Facet::AccessorView::FLOAT, count: 2, type: "VEC3"),
        Facet::Schema::Accessor.new(buffer_view: 0, byte_offset: 12, component_type: Facet::AccessorView::FLOAT, count: 2, type: "VEC2"),
      ]
    )
    doc = Facet::Document.new(root: root, buffers: [raw.as(Bytes?)])

    pos = doc.accessor_view(0).not_nil!
    uv = doc.accessor_view(1).not_nil!

    pos.read_vec3(0).should eq(Facet::Math::Vec3.new(1.0, 2.0, 3.0))
    pos.read_vec3(1).should eq(Facet::Math::Vec3.new(4.0, 5.0, 6.0))
    uv.read_vec2(0).should eq(Facet::Math::Vec2.new(0.25, 0.5))
    uv.read_vec2(1).should eq(Facet::Math::Vec2.new(0.75, 1.0))
  end

  it "unpacks normalized signed/unsigned integers and clamps signed -1.0" do
    raw = IO::Memory.new
    # UNSIGNED_BYTE: [0, 255]
    raw.write_byte(0_u8)
    raw.write_byte(255_u8)
    # BYTE: [-128, -127, 127] -> [-1.0, -1.0, 1.0]
    raw.write_byte(0x80_u8)
    raw.write_byte(0x81_u8)
    raw.write_byte(0x7F_u8)
    # UNSIGNED_SHORT: [65535]
    raw.write_bytes(65535_u16, IO::ByteFormat::LittleEndian)
    # SHORT: [-32768] -> [-1.0]
    raw.write_bytes(-32768_i16, IO::ByteFormat::LittleEndian)
    bytes = raw.to_slice

    root = Facet::Schema::Root.new(
      buffers: [Facet::Schema::Buffer.new(byte_length: bytes.size)],
      buffer_views: [Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: bytes.size)],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, byte_offset: 0, component_type: Facet::AccessorView::UNSIGNED_BYTE, normalized: true, count: 2, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 0, byte_offset: 2, component_type: Facet::AccessorView::BYTE, normalized: true, count: 3, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 0, byte_offset: 5, component_type: Facet::AccessorView::UNSIGNED_SHORT, normalized: true, count: 1, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 0, byte_offset: 7, component_type: Facet::AccessorView::SHORT, normalized: true, count: 1, type: "SCALAR"),
      ]
    )
    doc = Facet::Document.new(root: root, buffers: [bytes.as(Bytes?)])

    u8_view = doc.accessor_view(0).not_nil!
    u8_view.read_scalar(0).should eq(0.0)
    u8_view.read_scalar(1).should eq(1.0)

    i8_view = doc.accessor_view(1).not_nil!
    i8_view.read_scalar(0).should eq(-1.0)
    i8_view.read_scalar(1).should eq(-1.0)
    i8_view.read_scalar(2).should eq(1.0)

    u16_view = doc.accessor_view(2).not_nil!
    u16_view.read_scalar(0).should eq(1.0)

    i16_view = doc.accessor_view(3).not_nil!
    i16_view.read_scalar(0).should eq(-1.0)
  end

  it "supports sparse overrides and zero-initialized accessors without bufferView" do
    buf = IO::Memory.new
    # Sparse indices (1 * UInt16): element 1
    buf.write_bytes(1_u16, IO::ByteFormat::LittleEndian)
    # Sparse values (1 * VEC3 Float32): (9, 8, 7)
    [9.0_f32, 8.0_f32, 7.0_f32].each { |val| buf.write_bytes(val, IO::ByteFormat::LittleEndian) }
    bytes = buf.to_slice

    root = Facet::Schema::Root.new(
      buffers: [Facet::Schema::Buffer.new(byte_length: bytes.size)],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 2),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 2, byte_length: 12),
      ],
      accessors: [
        Facet::Schema::Accessor.new(
          buffer_view: nil,
          component_type: Facet::AccessorView::FLOAT,
          count: 3,
          type: "VEC3",
          sparse: Facet::Schema::AccessorSparse.new(
            count: 1,
            indices: Facet::Schema::AccessorSparseIndices.new(buffer_view: 0, component_type: Facet::AccessorView::UNSIGNED_SHORT),
            values: Facet::Schema::AccessorSparseValues.new(buffer_view: 1)
          )
        ),
      ]
    )
    doc = Facet::Document.new(root: root, buffers: [bytes.as(Bytes?)])

    view = doc.accessor_view(0).not_nil!
    view.read_vec3(0).should eq(Facet::Math::Vec3.new(0.0, 0.0, 0.0))
    view.read_vec3(1).should eq(Facet::Math::Vec3.new(9.0, 8.0, 7.0))
    view.read_vec3(2).should eq(Facet::Math::Vec3.new(0.0, 0.0, 0.0))
  end
end
