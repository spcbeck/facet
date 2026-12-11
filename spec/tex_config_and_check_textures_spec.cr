require "./spec_helper"

private def encode_solid_png(w : Int32, h : Int32, r : UInt8, g : UInt8, b : UInt8, a : UInt8 = 255_u8) : Bytes
  buf = Bytes.new(w * h * 4)
  (w * h).times do |i|
    off = i * 4
    buf[off] = r
    buf[off + 1] = g
    buf[off + 2] = b
    buf[off + 3] = a
  end
  Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, w, h))
end

private def encode_varied_png(w : Int32, h : Int32) : Bytes
  buf = Bytes.new(w * h * 4)
  h.times do |y|
    w.times do |x|
      off = (y * w + x) * 4
      buf[off] = ((x * 31 + y * 13) % 256).to_u8
      buf[off + 1] = ((x * 17 + y * 29) % 256).to_u8
      buf[off + 2] = 180_u8
      buf[off + 3] = 255_u8
    end
  end
  Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, w, h))
end

private def save_glb_with_slots(path : String, base_bytes : Bytes?, norm_bytes : Bytes?) : Nil
  imgs = [] of Facet::Schema::Image
  texs = [] of Facet::Schema::Texture
  bvs = [] of Facet::Schema::BufferView
  bin = IO::Memory.new

  [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16, 0_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }

  bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36)
  bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36)
  bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: 72, byte_length: 24)
  bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: 96, byte_length: 6)

  base_tex_info : Facet::Schema::TextureInfo? = nil
  norm_tex_info : Facet::Schema::NormalTextureInfo? = nil

  if bb = base_bytes
    while (bin.pos % 4) != 0
      bin.write_byte(0_u8)
    end
    off = bin.pos.to_i32
    bin.write(bb)
    bv_idx = bvs.size
    bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: off, byte_length: bb.size)
    imgs << Facet::Schema::Image.new(name: "Base", mime_type: "image/png", buffer_view: bv_idx)
    texs << Facet::Schema::Texture.new(source: imgs.size - 1)
    base_tex_info = Facet::Schema::TextureInfo.new(index: texs.size - 1)
  end

  if nb = norm_bytes
    while (bin.pos % 4) != 0
      bin.write_byte(0_u8)
    end
    off = bin.pos.to_i32
    bin.write(nb)
    bv_idx = bvs.size
    bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: off, byte_length: nb.size)
    imgs << Facet::Schema::Image.new(name: "Norm", mime_type: "image/png", buffer_view: bv_idx)
    texs << Facet::Schema::Texture.new(source: imgs.size - 1)
    norm_tex_info = Facet::Schema::NormalTextureInfo.new(index: texs.size - 1)
  end

  buf = bin.to_slice
  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "MeshNode", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2},
            indices: 3,
            material: 0
          ),
        ]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 3, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5123, count: 3, type: "SCALAR"),
    ],
    buffer_views: bvs,
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "PBR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: base_tex_info),
        normal_texture: norm_tex_info
      ),
    ],
    textures: texs.empty? ? nil : texs,
    images: imgs.empty? ? nil : imgs
  )
  doc = Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
  Facet::Packer.save_document(doc, path)
end

describe "facet tex --config and facet check --check-textures" do
  it "applies per-glob PipelineConfig rules to standalone texture batches via facet tex --config" do
    FacetFixtures.with_temp_dir do |dir|
      in_dir = File.join(dir, "assets")
      wep_dir = File.join(in_dir, "models", "weapons")
      ship_dir = File.join(in_dir, "models", "ships")
      skip_dir = File.join(in_dir, "skip")
      out_dir = File.join(dir, "out")
      Dir.mkdir_p(wep_dir)
      Dir.mkdir_p(ship_dir)
      Dir.mkdir_p(skip_dir)

      File.write(File.join(wep_dir, "cannon_basecolor.png"), encode_varied_png(256, 256))
      File.write(File.join(ship_dir, "hull_basecolor.png"), encode_varied_png(256, 256))
      File.write(File.join(ship_dir, "hull_orm.png"), encode_varied_png(256, 256))
      File.write(File.join(skip_dir, "ignored.png"), encode_varied_png(256, 256))

      cfg_path = File.join(dir, "pipe.json")
      File.write(cfg_path, <<-JSON)
        {
          "exclude": ["**/skip/**"],
          "defaults": {
            "max_texture_size": 128,
            "orm_max_size": 64
          },
          "rules": [
            {
              "match": "**/models/weapons/**",
              "max_texture_size": 64
            }
          ]
        }
        JSON

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["tex", in_dir, "-o", out_dir, "--config", cfg_path, "--json"], stdout, stderr)
      code.should eq(0)
      rep = Facet::Transforms::BatchTexReport.from_json(stdout.to_s)
      rep.total_files.should eq(3)

      by_base = rep.reports.to_h { |r| {File.basename(r.output), r} }
      by_base["cannon_basecolor.png"].new_width.should eq(64)
      by_base["hull_basecolor.png"].new_width.should eq(128)
      by_base["hull_orm.png"].new_width.should eq(64)
      File.exists?(File.join(out_dir, "skip", "ignored.png")).should be_false
    end
  end

  it "detects all-black maps, flat baseColor maps, and invalid normal maps without false-positiving on flat Z+ normals" do
    # 1. Valid varied base + neutral flat tangent Z+ normal (128, 128, 255) -> PASS with 0 issues
    cfg = Facet::Checker::CheckConfig.new(check_textures: true, check_normal_maps: true)

    FacetFixtures.with_temp_dir do |dir|
      p1 = File.join(dir, "valid.glb")
      save_glb_with_slots(p1, encode_varied_png(64, 64), encode_solid_png(64, 64, 128_u8, 128_u8, 255_u8))
      r1 = Facet::Checker.check(p1, cfg)
      r1.passed?.should be_true
      r1.issues.reject { |i| i.code == "MESH_PRIMITIVE_GENERATED_TANGENT_SPACE" }.should be_empty

      # 2. All-black basecolor + inverted normal (mean Z = -1.0) -> TEXTURE_ALL_BLACK & NORMAL_MAP_INVALID_Z errors
      p2 = File.join(dir, "bad.glb")
      save_glb_with_slots(p2, encode_solid_png(64, 64, 0_u8, 0_u8, 0_u8), encode_solid_png(64, 64, 128_u8, 128_u8, 0_u8))
      r2 = Facet::Checker.check(p2, cfg)
      r2.passed?.should be_false
      codes = r2.issues.map(&.code)
      codes.should contain("TEXTURE_ALL_BLACK")
      codes.should contain("NORMAL_MAP_INVALID_Z")

      # 3. Solid gray basecolor (64x64) -> TEXTURE_FLAT warning
      p3 = File.join(dir, "flat.glb")
      save_glb_with_slots(p3, encode_solid_png(64, 64, 120_u8, 120_u8, 120_u8), nil)
      r3 = Facet::Checker.check(p3, cfg)
      r3.passed?.should be_true
      r3.issues.map(&.code).should contain("TEXTURE_FLAT")
    end
  end
end
