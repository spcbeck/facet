require "./spec_helper"

private def make_multi_slot_webp_glb : Bytes
  bin = IO::Memory.new
  [
    0.0_f32, 0.0_f32, 0.0_f32,
    1.0_f32, 0.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
  bin.write_byte(0_u8)
  bin.write_byte(0_u8)

  hull_bc_png = FacetFixtures.make_solid_png(32, 32, 200_u8, 40_u8, 40_u8)
  hull_bc_webp = Facet::NativeImage.encode_webp(Facet::NativeImage.decode_rgba(hull_bc_png).not_nil!, quality: 90, lossless: true).not_nil!
  hull_orm_png = FacetFixtures.make_solid_png(32, 32, 255_u8, 128_u8, 0_u8)
  hull_norm_png = FacetFixtures.make_solid_png(32, 32, 128_u8, 128_u8, 255_u8)
  hull_emit_png = FacetFixtures.make_solid_png(32, 32, 240_u8, 180_u8, 20_u8)
  glass_bc_png = FacetFixtures.make_solid_png(16, 16, 80_u8, 160_u8, 220_u8)

  img_blobs = [hull_bc_webp, hull_orm_png, hull_norm_png, hull_emit_png, glass_bc_png]
  img_views = [] of Facet::Schema::BufferView
  img_blobs.each do |blob|
    while bin.size % 4 != 0
      bin.write_byte(0_u8)
    end
    off = bin.size.to_i32
    bin.write(blob)
    img_views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: off, byte_length: blob.size)
  end

  buf = bin.to_slice
  views = [
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 24),
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 60, byte_length: 6),
  ] + img_views

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    extensions_used: ["EXT_texture_webp"],
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "Ship", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "ShipMesh",
        primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "TEXCOORD_0" => 1}, indices: 2, material: 0),
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "TEXCOORD_0" => 1}, indices: 2, material: 1),
        ]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: 3, type: "SCALAR"),
    ],
    buffer_views: views,
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "Hull_PBR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0),
          metallic_roughness_texture: Facet::Schema::TextureInfo.new(index: 1)
        ),
        occlusion_texture: Facet::Schema::OcclusionTextureInfo.new(index: 1),
        normal_texture: Facet::Schema::NormalTextureInfo.new(index: 2),
        emissive_texture: Facet::Schema::TextureInfo.new(index: 3)
      ),
      Facet::Schema::Material.new(
        name: "Glass_PBR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 4)
        )
      ),
    ],
    textures: [
      Facet::Schema::Texture.new(
        extensions: {"EXT_texture_webp" => JSON::Any.new({"source" => JSON::Any.new(0_i64)})}
      ),
      Facet::Schema::Texture.new(source: 1),
      Facet::Schema::Texture.new(source: 2),
      Facet::Schema::Texture.new(source: 3),
      Facet::Schema::Texture.new(source: 4),
    ],
    images: [
      Facet::Schema::Image.new(name: "hull_basecolor", buffer_view: 3, mime_type: "image/webp"),
      Facet::Schema::Image.new(name: "hull_orm", buffer_view: 4, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "hull_normal", buffer_view: 5, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "hull_emissive", buffer_view: 6, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "glass_basecolor", buffer_view: 7, mime_type: "image/png"),
    ]
  )

  Facet::GLB::Writer.to_bytes(root.to_json.to_slice, buf)
end

describe "Material-slot & format-preserving extract and replace-image" do
  it "extracts filtered material/slot images and transcodes WebP to PNG with --format png" do
    FacetFixtures.with_temp_dir do |dir|
      glb_path = File.join(dir, "ship.glb")
      File.write(glb_path, make_multi_slot_webp_glb)

      keep_dir = File.join(dir, "keep_out")
      stdout = IO::Memory.new
      stderr = IO::Memory.new

      # Default --format keep preserves WebP for *Hull*:basecolor
      rc1 = Facet::CLI.run(
        ["extract", glb_path, "-o", keep_dir, "--material", "*Hull*", "--slot", "basecolor", "--json"],
        stdout,
        stderr
      )
      rc1.should eq(0)
      rep1 = Facet::Packer::ExtractResult.from_json(stdout.to_s)
      rep1.images.size.should eq(1)
      rep1.images[0].mime_type.should eq("image/webp")
      rep1.images[0].materials.should eq(["Hull_PBR"])
      rep1.images[0].slots.should eq(["basecolor"])
      File.extname(rep1.images[0].path).should eq(".webp")

      # --format png transcodes WebP -> PNG and supports repeatable --slot
      png_dir = File.join(dir, "png_out")
      stdout.clear
      stderr.clear
      rc2 = Facet::CLI.run(
        ["extract", glb_path, "-o", png_dir, "--material", "*Hull*", "--slot", "basecolor", "--slot", "normal", "--format", "png", "--json"],
        stdout,
        stderr
      )
      rc2.should eq(0)
      rep2 = Facet::Packer::ExtractResult.from_json(stdout.to_s)
      rep2.images.size.should eq(2)
      rep2.images.all? { |img| img.mime_type == "image/png" }.should be_true
      rep2.images.all? { |img| File.extname(img.path) == ".png" }.should be_true
      rep2.images.map(&.index).sort!.should eq([0, 2])
      decoded = Facet::NativeImage.decode_rgba(File.read(rep2.images[0].path).to_slice).not_nil!
      decoded.width.should eq(32)
      decoded.pixels[0].should eq(200_u8)

      # Invalid slot exits non-zero
      stdout.clear
      stderr.clear
      Facet::CLI.run(["extract", glb_path, "-o", png_dir, "--slot", "bogus"], stdout, stderr).should eq(1)
    end
  end

  it "replaces images via --material-slot, --in-place, and --preserve-format (PNG -> lossless WebP)" do
    FacetFixtures.with_temp_dir do |dir|
      glb_path = File.join(dir, "ship.glb")
      File.write(glb_path, make_multi_slot_webp_glb)

      new_albedo = File.join(dir, "painted_albedo.png")
      File.write(new_albedo, FacetFixtures.make_solid_png(64, 64, 30_u8, 210_u8, 90_u8))

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(
        [
          "replace-image", glb_path,
          "--in-place",
          "--material-slot", "*Hull_PBR:basecolor=#{new_albedo}",
          "--preserve-format",
          "--lossless",
          "--json",
        ],
        stdout,
        stderr
      )
      rc.should eq(0)
      stderr.to_s.should be_empty

      rep = Facet::Transforms::ReplaceImageReport.from_json(stdout.to_s)
      rep.images_replaced.should eq(1)
      info = rep.replacements[0]
      info.old_mime.should eq("image/webp")
      info.new_mime.should eq("image/webp")
      info.new_width.should eq(64)
      info.material_slots.should eq(["Hull_PBR:basecolor"])

      doc = Facet.load(glb_path, strict: true)
      doc.root.extensions_used.not_nil!.should contain("EXT_texture_webp")
      tex0 = doc.root.textures.not_nil![0]
      tex0.source.should be_nil
      tex0.extensions.not_nil!["EXT_texture_webp"]["source"].as_i.should eq(0)

      decoded = Facet::NativeImage.decode_rgba(doc.image_bytes(0).not_nil!).not_nil!
      decoded.width.should eq(64)
      decoded.pixels[0].should eq(30_u8)
      decoded.pixels[1].should eq(210_u8)
      decoded.pixels[2].should eq(90_u8)

      Facet.check(glb_path, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end

  it "isolates shared textures/images when --material-slot targets only one material" do
    FacetFixtures.with_temp_dir do |dir|
      bin = IO::Memory.new
      [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
      [0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
      shared_png = FacetFixtures.make_solid_png(16, 16, 100_u8, 100_u8, 100_u8)
      img_off = bin.size.to_i32
      bin.write(shared_png)
      buf = bin.to_slice

      root = Facet::Schema::Root.new(
        asset: Facet::Schema::Asset.new(version: "2.0"),
        scene: 0,
        scenes: [Facet::Schema::Scene.new(nodes: [0])],
        nodes: [Facet::Schema::Node.new(mesh: 0)],
        meshes: [
          Facet::Schema::Mesh.new(
            primitives: [
              Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "TEXCOORD_0" => 1}, material: 0),
              Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "TEXCOORD_0" => 1}, material: 1),
            ]
          ),
        ],
        accessors: [
          Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3"),
          Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC2"),
        ],
        buffer_views: [
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 24),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: img_off, byte_length: shared_png.size),
        ],
        buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
        materials: [
          Facet::Schema::Material.new(name: "Hull_PBR", pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0))),
          Facet::Schema::Material.new(name: "Trim_PBR", pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0))),
        ],
        textures: [Facet::Schema::Texture.new(source: 0)],
        images: [Facet::Schema::Image.new(name: "shared_albedo", buffer_view: 2, mime_type: "image/png")]
      )

      src = File.join(dir, "shared.glb")
      out_path = File.join(dir, "split.glb")
      File.write(src, Facet::GLB::Writer.to_bytes(root.to_json.to_slice, buf))

      hull_new = File.join(dir, "hull_new.png")
      File.write(hull_new, FacetFixtures.make_solid_png(16, 16, 220_u8, 20_u8, 20_u8))

      Facet.replace_image(
        src,
        out_path,
        Facet::Transforms::ReplaceImageOptions.new(
          material_slots: [Facet::Transforms::MaterialSlotReplacement.new("Hull_PBR", "basecolor", hull_new)]
        )
      )

      out_doc = Facet.load(out_path, strict: true)
      mats = out_doc.root.materials.not_nil!
      texs = out_doc.root.textures.not_nil!
      hull_img_idx = texs[mats[0].pbr_metallic_roughness.not_nil!.base_color_texture.not_nil!.index].source.not_nil!
      trim_img_idx = texs[mats[1].pbr_metallic_roughness.not_nil!.base_color_texture.not_nil!.index].source.not_nil!
      hull_img_idx.should_not eq(trim_img_idx)
      Facet::NativeImage.decode_rgba(out_doc.image_bytes(hull_img_idx).not_nil!).not_nil!.pixels[0].should eq(220_u8)
      Facet::NativeImage.decode_rgba(out_doc.image_bytes(trim_img_idx).not_nil!).not_nil!.pixels[0].should eq(100_u8)
    end
  end
end
