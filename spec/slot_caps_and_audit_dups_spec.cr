require "./spec_helper"

private def make_slot_png(width : Int32, height : Int32, seed : Int32 = 0) : Bytes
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
