require "./spec_helper"

private def make_slot_png(width : Int32, height : Int32, seed : Int32 = 0) : Bytes
  FacetFixtures.make_pattern_png(width, height, seed)
end

private def make_3tex_glb(seed_base : Int32 = 1) : Bytes
  bin = IO::Memory.new
  # Triangle positions, normals, uvs (minimum size for geometry hash >= 64B)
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

  p0 = make_slot_png(64, 64, seed_base)
  p1 = make_slot_png(64, 64, seed_base + 1)
  p2 = make_slot_png(64, 64, seed_base + 2)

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

describe "Per-slot texture caps and cross-repo duplicate audit" do
  it "applies per-slot caps so ORM downscales while color and normal stay at full resolution" do
    FacetFixtures.with_temp_dir do |dir|
      src = File.join(dir, "ship.glb")
      dest = File.join(dir, "ship_capped.glb")
      File.write(src, make_3tex_glb(1))

      rep = Facet.resize(
        src,
        dest,
        Facet::Transforms::ResizeOptions.new(
          color_max_size: 64,
          normal_max_size: 64,
          orm_max_size: 32,
          filter: "bilinear"
        )
      )

      rep.images_resized.should eq(1)
      insp = Facet.inspect(dest)
      insp.image_summaries[0].width.should eq(64) # albedo
      insp.image_summaries[1].width.should eq(64) # normal
      insp.image_summaries[2].width.should eq(32) # orm
      Facet.check(dest, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end

  it "audits duplicate embedded images and meshes across directories" do
    FacetFixtures.with_temp_dir do |dir|
      f1 = File.join(dir, "ship_a.glb")
      f2 = File.join(dir, "ship_b.glb")
      f3 = File.join(dir, "ship_unique.glb")

      shared_bytes = make_3tex_glb(1)
      unique_bytes = make_3tex_glb(50)
      File.write(f1, shared_bytes)
      File.write(f2, shared_bytes)
      File.write(f3, unique_bytes)

      # Replaceship_unique geometry? Actually unique_bytes has identical geometry bytes to shared_bytes, so mesh_groups == 1 with 3 occurrences
      rep = Facet.audit_dups([dir], min_bytes: 64_i64, images_only: false, jobs: 2)
      rep.total_files.should eq(3)
      rep.total_images.should eq(9)
      rep.duplicate_image_groups.should eq(3) # 3 images shared across f1 and f2
      rep.image_groups.all?(&.cross_file?).should be_true
      (rep.cross_file_image_wasted_bytes > 0).should be_true
      rep.duplicate_mesh_groups.should eq(1)
      rep.mesh_groups[0].occurrences.size.should eq(3)

      rep_imgs = Facet.audit_dups([dir], min_bytes: 64_i64, images_only: true, jobs: 2)
      rep_imgs.duplicate_mesh_groups.should eq(0)
    end
  end

  it "supports CLI --orm-max-size and audit-dups" do
    FacetFixtures.with_temp_dir do |dir|
      src = File.join(dir, "ship.glb")
      dup = File.join(dir, "ship_copy.glb")
      dest = File.join(dir, "out.glb")
      data = make_3tex_glb(3)
      File.write(src, data)
      File.write(dup, data)

      stdout = IO::Memory.new
      stderr = IO::Memory.new

      rc1 = Facet::CLI.run(["resize", src, "-o", dest, "--orm-max-size", "32", "--json"], stdout, stderr)
      rc1.should eq(0)
      stderr.to_s.should be_empty
      JSON.parse(stdout.to_s)["images_resized"].as_i.should eq(1)

      stdout.clear
      stderr.clear
      rc2 = Facet::CLI.run(["audit-dups", dir, "--min-bytes", "64", "--json"], stdout, stderr)
      rc2.should eq(0)
      stderr.to_s.should be_empty
      audit_json = JSON.parse(stdout.to_s)
      audit_json["duplicate_image_groups"].as_i.should eq(3)
    end
  end
end

private def make_sparse_emissive_glb(size : Int32 = 16) : Bytes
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

  pix = Bytes.new(size * size * 4, 0_u8)
  (size * size).times { |i| pix[i * 4 + 3] = 255_u8 }
  # Sparse 1px warm-amber pinpoint at (1, 1)
  dot_i = (1 * size + 1) * 4
  pix[dot_i] = 216_u8
  pix[dot_i + 1] = 160_u8
  pix[dot_i + 2] = 64_u8
  em_png = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(pix, size, size))

  o0 = bin.size.to_i32
  bin.write(em_png)
  buf = bin.to_slice

  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "EmissiveMesh", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "Surface",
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
        name: "SurfacePBR",
        emissive_factor: [1.0, 1.0, 1.0],
        emissive_texture: Facet::Schema::TextureInfo.new(index: 0)
      ),
    ],
    textures: [Facet::Schema::Texture.new(source: 0)],
    images: [Facet::Schema::Image.new(name: "surface_emissive", buffer_view: 3, mime_type: "image/png")],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 3, type: "VEC2"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: norm_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: norm_off, byte_length: uv_off - norm_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: uv_off, byte_length: o0 - uv_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: o0, byte_length: em_png.size),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
  )

  out_io = IO::Memory.new
  Facet::GLB::Writer.write(out_io, root.to_json.to_slice, buf)
  out_io.to_slice
end

describe "Linear peak-preserving emissive downsampling" do
  it "keeps solid glowing blocks identical and pure black blocks zero" do
    solid = Bytes.new(4 * 4 * 4)
    black = Bytes.new(4 * 4 * 4)
    16.times do |i|
      p = i * 4
      solid[p] = 216_u8
      solid[p + 1] = 160_u8
      solid[p + 2] = 64_u8
      solid[p + 3] = 255_u8
      black[p + 3] = 255_u8
    end

    out_solid = Facet::Transforms::Resize.downsample_emissive_rgba(
      Facet::NativeImage::DecodedRGBA.new(solid, 4, 4), 1, 1
    )
    out_solid.pixels[0].should eq(216_u8)
    out_solid.pixels[1].should eq(160_u8)
    out_solid.pixels[2].should eq(64_u8)
    out_solid.pixels[3].should eq(255_u8)

    out_black = Facet::Transforms::Resize.downsample_emissive_rgba(
      Facet::NativeImage::DecodedRGBA.new(black, 4, 4), 1, 1
    )
    out_black.pixels[0].should eq(0_u8)
    out_black.pixels[1].should eq(0_u8)
    out_black.pixels[2].should eq(0_u8)
    out_black.pixels[3].should eq(255_u8)
  end

  it "preserves sparse 1px warm-amber pinpoint brightness and hue at 4x downscale" do
    pix = Bytes.new(4 * 4 * 4, 0_u8)
    16.times { |i| pix[i * 4 + 3] = 255_u8 }
    dot_i = (1 * 4 + 2) * 4
    pix[dot_i] = 216_u8
    pix[dot_i + 1] = 160_u8
    pix[dot_i + 2] = 64_u8

    out = Facet::Transforms::Resize.downsample_emissive_rgba(
      Facet::NativeImage::DecodedRGBA.new(pix, 4, 4), 1, 1
    )
    r, g, b = out.pixels[0], out.pixels[1], out.pixels[2]
    r.should be >= 105_u8
    (r > g && g > b && b > 0_u8).should be_true
  end

  it "preserves sparse emissive peaks through Resize.apply on GLB emissiveTexture" do
    FacetFixtures.with_temp_dir do |dir|
      src = File.join(dir, "emissive.glb")
      dst = File.join(dir, "emissive_4x.glb")
      File.write(src, make_sparse_emissive_glb(16))

      Facet.resize(src, dst, Facet::Transforms::ResizeOptions.new(max_size: 4, filter: "bilinear"))
      doc = Facet::Document.load(dst)
      raw = doc.image_bytes(0).not_nil!
      dec = Facet::NativeImage.decode_rgba(raw).not_nil!
      dec.width.should eq(4)
      dec.height.should eq(4)
      max_r = (0...(dec.width * dec.height)).max_of { |i| dec.pixels[i * 4] }
      max_r.should be >= 105_u8
    end
  end
end
