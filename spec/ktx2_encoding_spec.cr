require "./spec_helper"

private def make_ktx2_test_png(width : Int32, height : Int32, seed : Int32 = 0) : Bytes
  FacetFixtures.make_pattern_png(width, height, seed)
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

  it "encodes custom LDR mip chains in KTX2 without regenerating mips" do
    make_solid = ->(w : Int32, h : Int32, r : UInt8, g : UInt8, b : UInt8, a : UInt8) do
      buf = Bytes.new(w * h * 4)
      (w * h).times do |i|
        off = i * 4
        buf[off] = r
        buf[off + 1] = g
        buf[off + 2] = b
        buf[off + 3] = a
      end
      Facet::NativeImage::DecodedRGBA.new(buf, w, h)
    end

    level_count = ->(ktx : Bytes) { IO::ByteFormat::LittleEndian.decode(UInt32, ktx[40, 4]) }
    dfd_transfer = ->(ktx : Bytes) do
      dfd_off = IO::ByteFormat::LittleEndian.decode(UInt32, ktx[48, 4]).to_i32
      ktx[dfd_off + 14]
    end

    # Partial 3-level chain (32x32, 16x16, 8x8) with distinct colors per level
    partial_mips = [
      make_solid.call(32, 32, 220_u8, 40_u8, 40_u8, 255_u8),
      make_solid.call(16, 16, 40_u8, 220_u8, 40_u8, 255_u8),
      make_solid.call(8, 8, 40_u8, 40_u8, 220_u8, 255_u8),
    ]

    {"uastc", "etc1s", "auto", "xuastc_4x4"}.each do |mode|
      ktx_lin = Facet::BasisU.encode_ktx2_mips(partial_mips, mode: mode, is_data: true, quality: 85, rdo: false, threads: 2)
      ktx_lin[0, 12].should eq(Facet::ImageInfo::KTX2_SIGNATURE)
      level_count.call(ktx_lin).should eq(3_u32)
      dfd_transfer.call(ktx_lin).should eq(1_u8) # KTX2_KHR_DF_TRANSFER_LINEAR

      info = Facet::ImageInfo.inspect(ktx_lin)
      info.width.should eq(32)
      info.height.should eq(32)

      ktx_srgb = Facet::BasisU.encode_ktx2_mips(partial_mips, mode: mode, is_data: false, quality: 85, rdo: true, threads: 2)
      level_count.call(ktx_srgb).should eq(3_u32)
      dfd_transfer.call(ktx_srgb).should eq(2_u8) # KTX2_KHR_DF_TRANSFER_SRGB
    end

    # Custom mip data differs from regenerating mips from mip 0 (all-red)
    red_mips = [
      make_solid.call(32, 32, 220_u8, 40_u8, 40_u8, 255_u8),
      make_solid.call(16, 16, 220_u8, 40_u8, 40_u8, 255_u8),
      make_solid.call(8, 8, 220_u8, 40_u8, 40_u8, 255_u8),
    ]
    custom_ktx = Facet::BasisU.encode_ktx2_mips(partial_mips, mode: "uastc", is_data: true, quality: 90, rdo: false, threads: 2)
    uniform_ktx = Facet::BasisU.encode_ktx2_mips(red_mips, mode: "uastc", is_data: true, quality: 90, rdo: false, threads: 2)
    custom_ktx.should_not eq(uniform_ktx)

    # Full chain down to 1x1 and single-mip chain
    full_mips = [
      make_solid.call(16, 16, 200_u8, 100_u8, 50_u8, 255_u8),
      make_solid.call(8, 8, 100_u8, 200_u8, 50_u8, 255_u8),
      make_solid.call(4, 4, 50_u8, 100_u8, 200_u8, 255_u8),
      make_solid.call(2, 2, 180_u8, 180_u8, 40_u8, 255_u8),
      make_solid.call(1, 1, 90_u8, 90_u8, 90_u8, 255_u8),
    ]
    level_count.call(Facet::BasisU.encode_ktx2_mips(full_mips, mode: "uastc", is_data: true, threads: 2)).should eq(5_u32)
    level_count.call(Facet::BasisU.encode_ktx2_mips([full_mips[0]], mode: "uastc", is_data: true, threads: 2)).should eq(1_u32)

    expect_raises(Facet::ValidationError) do
      Facet::BasisU.encode_ktx2_mips([] of Facet::NativeImage::DecodedRGBA)
    end
    expect_raises(Facet::ValidationError) do
      Facet::BasisU.encode_ktx2_mips(partial_mips, mode: "uastc_hdr_4x4")
    end
    expect_raises(Facet::ValidationError) do
      Facet::BasisU.encode_ktx2_mips([partial_mips[0], partial_mips[2]])
    end
  end

  it "encodes 2D and 6-face cubemap mip chains directly to BC7 and ETC2 blocks" do
    make_pattern = ->(w : Int32, h : Int32, seed : Int32, alpha : UInt8) do
      buf = Bytes.new(w * h * 4)
      h.times do |y|
        w.times do |x|
          off = (y * w + x) * 4
          buf[off] = ((seed * 37 + x * 13) % 256).to_u8
          buf[off + 1] = ((seed * 59 + y * 17) % 256).to_u8
          buf[off + 2] = ((seed * 83 + (x + y) * 9) % 256).to_u8
          buf[off + 3] = alpha
        end
      end
      Facet::NativeImage::DecodedRGBA.new(buf, w, h)
    end

    expected_level_bytes = ->(w : Int32, h : Int32, bpb : Int32) do
      ((w + 3) // 4) * ((h + 3) // 4) * bpb
    end

    dims = [{16, 16}, {8, 8}, {4, 4}, {2, 2}, {1, 1}]
    mips_2d = dims.map_with_index { |(w, h), lvl| [make_pattern.call(w, h, lvl + 1, (lvl.even? ? 255_u8 : 180_u8))] }
    mips_cube = dims.map_with_index do |(w, h), lvl|
      Array.new(6) { |face| make_pattern.call(w, h, (lvl + 1) * 10 + face, 200_u8) }
    end

    formats = {
      "bc7"             => 16,
      "bc7_srgb"        => 16,
      "etc2_rgb8"       => 8,
      "etc2_rgb8_srgb"  => 8,
      "etc2_rgba8"      => 16,
      "etc2_rgba8_srgb" => 16,
    }

    formats.each do |fmt, bpb|
      out_2d = Facet::BasisU.encode_blocks(mips_2d, format: fmt, quality: 85, threads: 2)
      out_2d.size.should eq(dims.size)
      dims.each_with_index do |(w, h), lvl|
        out_2d[lvl].size.should eq(1)
        out_2d[lvl][0].size.should eq(expected_level_bytes.call(w, h, bpb))
      end

      out_cube = Facet::BasisU.encode_blocks(mips_cube, format: fmt, quality: 85, threads: 2)
      out_cube.size.should eq(dims.size)
      dims.each_with_index do |(w, h), lvl|
        out_cube[lvl].size.should eq(6)
        exp = expected_level_bytes.call(w, h, bpb)
        out_cube[lvl].each(&.size.should(eq(exp)))
        out_cube[lvl].uniq.size.should be > 1
      end
    end

    # Exercise all BC7 encoder quality tiers (bc7f levels 0/1 and bc7e_scalar levels 2/4) and single/multi-threaded paths
    mips_32 = [[make_pattern.call(32, 32, 3, 255_u8)]]
    {40, 65, 85, 95}.each do |q|
      res_mt = Facet::BasisU.encode_blocks(mips_32, format: "bc7", quality: q, threads: 4)
      res_st = Facet::BasisU.encode_blocks(mips_32, format: "bc7", quality: q, threads: 1)
      res_mt[0][0].size.should eq(8 * 8 * 16)
      res_mt[0][0].should eq(res_st[0][0])
    end

    # Exercise ETC2 quality tiers
    {30, 60, 85, 95}.each do |q|
      res = Facet::BasisU.encode_blocks(mips_2d, format: "etc2_rgba8", quality: q, threads: 2)
      res.size.should eq(dims.size)
      res[0][0].size.should eq(256)
    end

    expect_raises(Facet::ValidationError) do
      Facet::BasisU.encode_blocks(mips_2d, format: "astc_4x4")
    end
    expect_raises(Facet::ValidationError) do
      Facet::BasisU.encode_blocks([mips_cube[0][0, 2]], format: "bc7")
    end
    expect_raises(Facet::ValidationError) do
      Facet::BasisU.encode_blocks([] of Array(Facet::NativeImage::DecodedRGBA), format: "bc7")
    end
    expect_raises(Facet::ValidationError) do
      Facet::BasisU.encode_blocks([mips_2d[0], mips_2d[2]], format: "bc7")
    end
  end
end
