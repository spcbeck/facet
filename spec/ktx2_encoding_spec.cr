require "./spec_helper"

private def make_ktx2_test_png(width : Int32, height : Int32, seed : Int32 = 0) : Bytes
  img = CrImage::RGBA.new(CrImage.rect(0, 0, width, height))
  (0...height).each do |y|
    (0...width).each do |x|
      r = ((x * 5 + y * 3 + seed * 17) % 256).to_u8
      g = ((x * 7 + y * 11 + seed * 29) % 256).to_u8
      b = ((x * 13 + y * 19 + seed * 43) % 256).to_u8
      img.set(x, y, CrImage::Color::RGBA.new(r, g, b, 255_u8))
    end
  end
  io = IO::Memory.new
  CrImage::PNG.write(io, img)
  io.to_slice
end

private def make_ktx2_test_glb(seed_base : Int32 = 1) : Bytes
  bin = IO::Memory.new
  [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each do |v|
    bin.write_bytes(v, IO::ByteFormat::LittleEndian)
  end
  norm_off = bin.size.to_i32
  [0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32].each do |v|
    bin.write_bytes(v, IO::ByteFormat::LittleEndian)
  end
  uv_off = bin.size.to_i32
  [0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32].each do |v|
    bin.write_bytes(v, IO::ByteFormat::LittleEndian)
  end

  p0 = make_ktx2_test_png(64, 64, seed_base)
  p1 = make_ktx2_test_png(64, 64, seed_base + 1)
  p2 = make_ktx2_test_png(64, 64, seed_base + 2)

  o0 = bin.size.to_i32
  bin.write(p0)
  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end
  o1 = bin.size.to_i32
  bin.write(p1)
  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end
  o2 = bin.size.to_i32
  bin.write(p2)
  buf = bin.to_slice

  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "ShipMesh", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "Hull",
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2},
            material: 0
          ),
        ]
      ),
    ],
    materials: [
      Facet::Schema::Material.new(
        name: "HullPBR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0),
          metallic_roughness_texture: Facet::Schema::TextureInfo.new(index: 2)
        ),
        normal_texture: Facet::Schema::NormalTextureInfo.new(index: 1),
        occlusion_texture: Facet::Schema::OcclusionTextureInfo.new(index: 2)
      ),
    ],
    textures: [
      Facet::Schema::Texture.new(source: 0),
      Facet::Schema::Texture.new(source: 1),
      Facet::Schema::Texture.new(source: 2),
    ],
    images: [
      Facet::Schema::Image.new(name: "albedo", buffer_view: 3, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "normal", buffer_view: 4, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "orm", buffer_view: 5, mime_type: "image/png"),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 3, type: "VEC2"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: norm_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: norm_off, byte_length: uv_off - norm_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: uv_off, byte_length: o0 - uv_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: o0, byte_length: p0.size),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: o1, byte_length: p1.size),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: o2, byte_length: p2.size),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
  )

  out_io = IO::Memory.new
  Facet::GLB::Writer.write(out_io, root.to_json.to_slice, buf)
  out_io.to_slice
end

describe "Native BasisU KTX2 encoding" do
  it "reports BasisU as available and encodes valid KTX2 headers in uastc and etc1s modes" do
    Facet::BasisU.available?.should be_true

    pixels = Bytes.new(64 * 64 * 4)
    (0...64).each do |y|
      (0...64).each do |x|
        off = (y * 64 + x) * 4
        pixels[off] = ((x * 4) % 256).to_u8
        pixels[off + 1] = ((y * 4) % 256).to_u8
        pixels[off + 2] = 180_u8
        pixels[off + 3] = 255_u8
      end
    end
    img = Facet::NativeImage::DecodedRGBA.new(pixels, 64, 64)

    {"uastc" => false, "etc1s" => false, "auto" => true}.each do |mode, is_data|
      ktx = Facet::BasisU.encode_ktx2(img, mode: mode, is_data: is_data, quality: 85, threads: 2)
      ktx.size.should be > 64
      ktx[0, 12].should eq(Facet::ImageInfo::KTX2_SIGNATURE)

      info = Facet::ImageInfo.inspect(ktx)
      info.mime_type.should eq("image/ktx2")
      info.width.should eq(64)
      info.height.should eq(64)
    end
  end

  it "converts GLB color, normal, and ORM textures to KTX2 with KHR_texture_basisu metadata" do
    FacetFixtures.with_temp_dir do |dir|
      src = File.join(dir, "ship.glb")
      dest = File.join(dir, "ship_ktx2.glb")
      File.write(src, make_ktx2_test_glb(5))

      rep = Facet.resize(
        src,
        dest,
        Facet::Transforms::ResizeOptions.new(format: "ktx2", ktx2_mode: "auto", quality: 85)
      )
      rep.images_processed.should eq(3)
      rep.images_resized.should eq(3)

      doc = Facet.load(dest)
      imgs = doc.root.images.not_nil!
      imgs.size.should eq(3)
      imgs.each(&.mime_type.should(eq("image/ktx2")))

      texs = doc.root.textures.not_nil!
      texs.each_with_index do |tex, idx|
        tex.source.should be_nil
        ext = tex.extensions.not_nil!
        ext["KHR_texture_basisu"].as_h["source"].as_i.should eq(idx)
      end

      doc.root.extensions_used.not_nil!.should contain("KHR_texture_basisu")
      doc.root.extensions_required.not_nil!.should contain("KHR_texture_basisu")

      chk = Facet.check(dest, Facet::Checker::CheckConfig.new(deep: true))
      chk.passed?.should be_true
      chk.error_count.should eq(0)
    end
  end

  it "supports CLI facet resize --format ktx2 --ktx2-mode uastc" do
    FacetFixtures.with_temp_dir do |dir|
      src = File.join(dir, "ship.glb")
      dest = File.join(dir, "ship_uastc.glb")
      File.write(src, make_ktx2_test_glb(7))

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(["resize", src, "-o", dest, "--format", "ktx2", "--ktx2-mode", "uastc", "--json"], stdout, stderr)
      rc.should eq(0)
      stderr.to_s.should be_empty

      res = JSON.parse(stdout.to_s)
      res["images_resized"].as_i.should eq(3)
      res["images"].as_a.each do |img|
        img["new_mime"].as_s.should eq("image/ktx2")
      end
    end
  end
end
