require "base64"

module FacetFixtures
  def self.with_temp_dir(&) : Nil
    dir = File.tempname("facet_spec_")
    Dir.mkdir_p(dir)
    begin
      yield dir
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  def self.make_png(width : Int32, height : Int32) : Bytes
    io = IO::Memory.new
    # PNG signature
    io.write(Facet::ImageInfo::PNG_SIGNATURE)
    # IHDR chunk: length=13, type="IHDR", width(4 BE), height(4 BE), bit_depth(1), color(1), comp(1), filter(1), interlace(1), crc(4)
    io.write_bytes(13_u32, IO::ByteFormat::BigEndian)
    io.write("IHDR".to_slice)
    io.write_bytes(width.to_u32, IO::ByteFormat::BigEndian)
    io.write_bytes(height.to_u32, IO::ByteFormat::BigEndian)
    io.write_byte(8_u8) # bit depth
    io.write_byte(6_u8) # RGBA
    io.write_byte(0_u8)
    io.write_byte(0_u8)
    io.write_byte(0_u8)
    io.write_bytes(0_u32, IO::ByteFormat::BigEndian) # dummy CRC (header sniffer only checks signature + IHDR)
    io.to_slice
  end

  def self.make_jpeg(width : Int32, height : Int32) : Bytes
    io = IO::Memory.new
    # SOI
    io.write_byte(0xFF_u8)
    io.write_byte(0xD8_u8)
    # APP0 dummy segment (length=6: 2 len bytes + 4 payload bytes)
    io.write_byte(0xFF_u8)
    io.write_byte(0xE0_u8)
    io.write_bytes(6_u16, IO::ByteFormat::BigEndian)
    io.write(Bytes[0x4A, 0x46, 0x49, 0x46])
    # SOF0 segment: marker 0xFF 0xC0, len=11, precision=8, height(2 BE), width(2 BE), components=3 + 3 bytes
    io.write_byte(0xFF_u8)
    io.write_byte(0xC0_u8)
    io.write_bytes(11_u16, IO::ByteFormat::BigEndian)
    io.write_byte(8_u8)
    io.write_bytes(height.to_u16, IO::ByteFormat::BigEndian)
    io.write_bytes(width.to_u16, IO::ByteFormat::BigEndian)
    io.write_byte(1_u8)
    io.write(Bytes[1, 0x11, 0])
    io.to_slice
  end

  def self.make_webp_vp8(width : Int32, height : Int32) : Bytes
    bytes = Bytes.new(30, 0_u8)
    "RIFF".to_slice.copy_to(bytes[0, 4])
    IO::ByteFormat::LittleEndian.encode(22_u32, bytes[4, 4])
    "WEBP".to_slice.copy_to(bytes[8, 4])
    "VP8 ".to_slice.copy_to(bytes[12, 4])
    IO::ByteFormat::LittleEndian.encode(10_u32, bytes[16, 4])
    bytes[23] = 0x9D_u8
    bytes[24] = 0x01_u8
    bytes[25] = 0x2A_u8
    IO::ByteFormat::LittleEndian.encode(width.to_u16, bytes[26, 2])
    IO::ByteFormat::LittleEndian.encode(height.to_u16, bytes[28, 2])
    bytes
  end

  def self.make_webp_vp8l(width : Int32, height : Int32) : Bytes
    bytes = Bytes.new(25, 0_u8)
    "RIFF".to_slice.copy_to(bytes[0, 4])
    IO::ByteFormat::LittleEndian.encode(17_u32, bytes[4, 4])
    "WEBP".to_slice.copy_to(bytes[8, 4])
    "VP8L".to_slice.copy_to(bytes[12, 4])
    IO::ByteFormat::LittleEndian.encode(5_u32, bytes[16, 4])
    bytes[20] = 0x2F_u8
    bits = ((width - 1).to_u32 & 0x3FFF_u32) | (((height - 1).to_u32 & 0x3FFF_u32) << 14)
    IO::ByteFormat::LittleEndian.encode(bits, bytes[21, 4])
    bytes
  end

  def self.make_webp_vp8x(width : Int32, height : Int32) : Bytes
    bytes = Bytes.new(30, 0_u8)
    "RIFF".to_slice.copy_to(bytes[0, 4])
    IO::ByteFormat::LittleEndian.encode(22_u32, bytes[4, 4])
    "WEBP".to_slice.copy_to(bytes[8, 4])
    "VP8X".to_slice.copy_to(bytes[12, 4])
    IO::ByteFormat::LittleEndian.encode(10_u32, bytes[16, 4])
    w1 = width - 1
    h1 = height - 1
    bytes[24] = (w1 & 0xFF).to_u8
    bytes[25] = ((w1 >> 8) & 0xFF).to_u8
    bytes[26] = ((w1 >> 16) & 0xFF).to_u8
    bytes[27] = (h1 & 0xFF).to_u8
    bytes[28] = ((h1 >> 8) & 0xFF).to_u8
    bytes[29] = ((h1 >> 16) & 0xFF).to_u8
    bytes
  end

  def self.make_ktx2(width : Int32, height : Int32) : Bytes
    bytes = Bytes.new(32, 0_u8)
    Facet::ImageInfo::KTX2_SIGNATURE.copy_to(bytes[0, 12])
    IO::ByteFormat::LittleEndian.encode(width.to_u32, bytes[20, 4])
    IO::ByteFormat::LittleEndian.encode(height.to_u32, bytes[24, 4])
    bytes
  end

  # Builds a rich, valid GLB containing:
  # - Triangle mesh (3 vertices, POSITION, NORMAL, TEXCOORD_0, UInt16 indices)
  # - PBR material + embedded PNG texture (default 64x64)
  # - Node with translation [10, 0, 0] and scale [2, 2, 2]
  # - Animation (2 keyframes)
  # - Custom extensions and extras
  def self.make_sample_glb(tex_width : Int32 = 64, tex_height : Int32 = 64) : Bytes
    bin = IO::Memory.new

    # 1. Positions (3 * VEC3 Float32 = 36 bytes) at offset 0
    positions = [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32, 0.0_f32,
    ]
    positions.each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }

    # 2. Normals (3 * VEC3 Float32 = 36 bytes) at offset 36
    normals = [
      0.0_f32, 0.0_f32, 1.0_f32,
      0.0_f32, 0.0_f32, 1.0_f32,
      0.0_f32, 0.0_f32, 1.0_f32,
    ]
    normals.each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }

    # 3. UVs (3 * VEC2 Float32 = 24 bytes) at offset 72
    uvs = [
      0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32,
    ]
    uvs.each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }

    # 4. Indices (3 * UInt16 = 6 bytes + 2 bytes padding = 8 bytes) at offset 96
    [0_u16, 1_u16, 2_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
    bin.write_byte(0_u8)
    bin.write_byte(0_u8)

    # 5. Animation input/output (2 * Float32 = 8 bytes, 2 * VEC3 = 24 bytes) at offsets 104, 112
    [0.0_f32, 1.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    [10.0_f32, 0.0_f32, 0.0_f32, 12.0_f32, 0.0_f32, 0.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }

    # 6. Embedded PNG image at offset 136
    png_offset = bin.size.to_i32
    png_bytes = make_png(tex_width, tex_height)
    bin.write(png_bytes)

    bin_bytes = bin.to_slice

    root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(
        version: "2.0",
        generator: "facet-test-suite",
        copyright: "MIT"
      ),
      extensions_used: ["CUSTOM_test_ext"],
      scene: 0,
      scenes: [Facet::Schema::Scene.new(name: "MainScene", nodes: [0])],
      nodes: [
        Facet::Schema::Node.new(
          name: "TriangleNode",
          mesh: 0,
          translation: [10.0, 0.0, 0.0],
          scale: [2.0, 2.0, 2.0],
          extras: JSON::Any.new({"tag" => JSON::Any.new("hero")})
        ),
      ],
      meshes: [
        Facet::Schema::Mesh.new(
          name: "TriangleMesh",
          primitives: [
            Facet::Schema::Primitive.new(
              attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2},
              indices: 3,
              material: 0,
              mode: 4
            ),
          ]
        ),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
        Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 3, type: "VEC2"),
        Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5123, count: 3, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 4, component_type: 5126, count: 2, type: "SCALAR", min: [0.0], max: [1.0]),
        Facet::Schema::Accessor.new(buffer_view: 5, component_type: 5126, count: 2, type: "VEC3"),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36, target: 34962),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36, target: 34962),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 72, byte_length: 24, target: 34962),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 96, byte_length: 6, target: 34963),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 104, byte_length: 8),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 112, byte_length: 24),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: png_offset, byte_length: png_bytes.size),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: bin_bytes.size)],
      materials: [
        Facet::Schema::Material.new(
          name: "Mat0",
          pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
            base_color_texture: Facet::Schema::TextureInfo.new(index: 0),
            metallic_factor: 0.0,
            roughness_factor: 0.8
          )
        ),
      ],
      textures: [Facet::Schema::Texture.new(sampler: 0, source: 0)],
      samplers: [Facet::Schema::Sampler.new(mag_filter: 9729, min_filter: 9987)],
      images: [Facet::Schema::Image.new(name: "albedo", buffer_view: 6, mime_type: "image/png")],
      animations: [
        Facet::Schema::Animation.new(
          name: "Slide",
          samplers: [Facet::Schema::AnimationSampler.new(input: 4, output: 5, interpolation: "LINEAR")],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation"))]
        ),
      ],
      extensions: {"CUSTOM_test_ext" => JSON::Any.new({"enabled" => JSON::Any.new(true)})},
      extras: JSON::Any.new({"author" => JSON::Any.new("facet")})
    )

    Facet::GLB::Writer.to_bytes(root.to_json.to_slice, bin_bytes)
  end

  def self.write_external_gltf(dir : String, tex_width : Int32 = 32, tex_height : Int32 = 32) : String
    bin = IO::Memory.new
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      2.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 2.0_f32, 0.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    bin_bytes = bin.to_slice
    File.write(File.join(dir, "geom.bin"), bin_bytes)

    png_bytes = make_png(tex_width, tex_height)
    File.write(File.join(dir, "tex.png"), png_bytes)

    root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "2.0"),
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [
        Facet::Schema::Mesh.new(
          primitives: [
            Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 0),
          ]
        ),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [2.0, 2.0, 0.0]),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: bin_bytes.size),
      ],
      buffers: [
        Facet::Schema::Buffer.new(uri: "geom.bin", byte_length: bin_bytes.size),
      ],
      materials: [
        Facet::Schema::Material.new(
          pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
            base_color_texture: Facet::Schema::TextureInfo.new(index: 0)
          )
        ),
      ],
      textures: [Facet::Schema::Texture.new(source: 0)],
      images: [Facet::Schema::Image.new(name: "diffuse", uri: "tex.png", mime_type: "image/png")]
    )

    gltf_path = File.join(dir, "scene.gltf")
    File.write(gltf_path, JSON.parse(root.to_json).to_pretty_json)
    gltf_path
  end

  def self.write_data_uri_gltf(dir : String) : String
    bin = IO::Memory.new
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32, 0.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    bin_bytes = bin.to_slice
    bin_uri = "data:application/octet-stream;base64,#{Base64.strict_encode(bin_bytes)}"
    png_uri = "data:image/png;base64,#{Base64.strict_encode(make_png(16, 16))}"

    root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "2.0"),
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 0)])],
      accessors: [Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0])],
      buffer_views: [Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: bin_bytes.size)],
      buffers: [Facet::Schema::Buffer.new(uri: bin_uri, byte_length: bin_bytes.size)],
      materials: [Facet::Schema::Material.new(pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0)))],
      textures: [Facet::Schema::Texture.new(source: 0)],
      images: [Facet::Schema::Image.new(uri: png_uri)]
    )

    gltf_path = File.join(dir, "inline.gltf")
    File.write(gltf_path, root.to_json)
    gltf_path
  end

  def self.make_solid_png(
    width : Int32,
    height : Int32,
    r : UInt8 = 40_u8,
    g : UInt8 = 120_u8,
    b : UInt8 = 220_u8,
    a : UInt8 = 255_u8,
  ) : Bytes
    buf = Bytes.new(width * height * 4)
    (width * height).times do |i|
      off = i * 4
      buf[off] = r
      buf[off + 1] = g
      buf[off + 2] = b
      buf[off + 3] = a
    end
    Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, width, height))
  end

  def self.make_pattern_png(width : Int32, height : Int32, seed : Int32 = 0) : Bytes
    buf = Bytes.new(width * height * 4)
    height.times do |y|
      width.times do |x|
        off = (y * width + x) * 4
        buf[off] = ((x * 5 + y * 3 + seed * 17) % 256).to_u8
        buf[off + 1] = ((x * 7 + y * 11 + seed * 29) % 256).to_u8
        buf[off + 2] = ((x * 13 + y * 19 + seed * 43) % 256).to_u8
        buf[off + 3] = 255_u8
      end
    end
    Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, width, height))
  end
end
