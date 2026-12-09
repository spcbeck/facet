require "./spec_helper"

private def make_glb_with_two_textures(img0 : Bytes, mime0 : String, img1 : Bytes, mime1 : String) : Bytes
  bin = IO::Memory.new
  [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end
  o0 = bin.size.to_i32
  bin.write(img0)
  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end
  o1 = bin.size.to_i32
  bin.write(img1)
  buf = bin.to_slice

  tex0 = mime0 == "image/webp" ? Facet::Schema::Texture.new(extensions: {"EXT_texture_webp" => JSON::Any.new({"source" => JSON::Any.new(0_i64)})}) : Facet::Schema::Texture.new(source: 0)
  tex1 = mime1 == "image/webp" ? Facet::Schema::Texture.new(extensions: {"EXT_texture_webp" => JSON::Any.new({"source" => JSON::Any.new(1_i64)})}) : Facet::Schema::Texture.new(source: 1)
  exts = (mime0 == "image/webp" || mime1 == "image/webp") ? ["EXT_texture_webp"] : nil

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    extensions_used: exts,
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "Ship", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "Hull",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "TEXCOORD_0" => 1}, material: 0)]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC2"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 24),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: o0, byte_length: img0.size),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: o1, byte_length: img1.size),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "Hull_PBR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0),
          metallic_roughness_texture: Facet::Schema::TextureInfo.new(index: 1)
        )
      ),
    ],
    textures: [tex0, tex1],
    images: [
      Facet::Schema::Image.new(name: "hull_albedo", buffer_view: 2, mime_type: mime0),
      Facet::Schema::Image.new(name: "hull_orm", buffer_view: 3, mime_type: mime1),
    ]
  )

  Facet::GLB::Writer.to_bytes(root.to_json.to_slice, buf)
end

describe "Decoded-pixel duplicate audit and externalize-images" do
  it "detects identical pixels between lossless WebP in GLB and PNG on disk with --pixel-hash" do
    FacetFixtures.with_temp_dir do |dir|
      ext_dir = File.join(dir, "textures")
      Dir.mkdir_p(ext_dir)

      albedo_png = FacetFixtures.make_pattern_png(64, 64, seed: 7)
      albedo_webp = Facet::NativeImage.encode_webp(Facet::NativeImage.decode_rgba(albedo_png).not_nil!, quality: 100, lossless: true).not_nil!
      orm_png = FacetFixtures.make_pattern_png(64, 64, seed: 99)

      glb_path = File.join(dir, "ship.glb")
      File.write(glb_path, make_glb_with_two_textures(albedo_webp, "image/webp", orm_png, "image/png"))
      File.write(File.join(ext_dir, "hull_albedo.png"), albedo_png)

      # Byte hash reports 0 duplicates because WebP bytes != PNG bytes
      byte_rep = Facet.audit_dups([glb_path], min_bytes: 64_i64, images_only: true, external_dirs: [ext_dir], pixel_hash: false)
      byte_rep.hash_mode.should eq("byte")
      byte_rep.duplicate_image_groups.should eq(0)

      # Pixel hash detects the lossless WebP <-> PNG match and reports format breakdown
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(
        ["audit-dups", glb_path, "--external-dir", ext_dir, "--pixel-hash", "--images-only", "--min-bytes", "64", "--json"],
        stdout,
        stderr
      )
      rc.should eq(0)
      rep = Facet::AuditDups::AuditDupsReport.from_json(stdout.to_s)
      rep.hash_mode.should eq("pixel")
      rep.duplicate_image_groups.should eq(1)
      grp = rep.image_groups[0]
      grp.hash_mode.should eq("pixel")
      grp.cross_file?.should be_true
      grp.occurrences.size.should eq(2)
      grp.format_breakdown["image/webp"].count.should eq(1)
      grp.format_breakdown["image/png"].count.should eq(1)
      rep.image_format_breakdown["image/png"].count.should eq(2)
      rep.image_format_breakdown["image/webp"].count.should eq(1)
      rep.duplicate_format_breakdown["image/webp"].count.should eq(1)
    end
  end

  it "links embedded GLB images to matching --external-dir files and extracts or keeps others" do
    FacetFixtures.with_temp_dir do |dir|
      tex_dir = File.join(dir, "textures")
      Dir.mkdir_p(tex_dir)

      albedo_png = FacetFixtures.make_pattern_png(64, 64, seed: 3)
      albedo_webp = Facet::NativeImage.encode_webp(Facet::NativeImage.decode_rgba(albedo_png).not_nil!, quality: 100, lossless: true).not_nil!
      orm_png = FacetFixtures.make_pattern_png(64, 64, seed: 11)

      src_glb = File.join(dir, "ship.glb")
      File.write(src_glb, make_glb_with_two_textures(albedo_webp, "image/webp", orm_png, "image/png"))
      File.write(File.join(tex_dir, "shared_albedo.png"), albedo_png)

      # 1. --link-only links WebP albedo -> textures/shared_albedo.png and keeps orm embedded
      linked_only_glb = File.join(dir, "ship_link_only.glb")
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc1 = Facet::CLI.run(
        [
          "externalize-images", src_glb, "-o", linked_only_glb,
          "--external-dir", tex_dir, "--pixel-hash", "--link-only", "--json",
        ],
        stdout,
        stderr
      )
      rc1.should eq(0)
      rep1 = Facet::Transforms::ExternalizeImagesReport.from_json(stdout.to_s)
      rep1.images_linked.should eq(1)
      rep1.images_extracted.should eq(0)
      rep1.images_kept_embedded.should eq(1)
      (rep1.bytes_after < rep1.bytes_before).should be_true

      doc1 = Facet.load(linked_only_glb, strict: true)
      doc1.root.images.not_nil![0].uri.should eq("textures/shared_albedo.png")
      doc1.root.images.not_nil![0].buffer_view.should be_nil
      doc1.root.images.not_nil![1].buffer_view.should_not be_nil
      (doc1.root.extensions_used || [] of String).should_not contain("EXT_texture_webp")
      Facet.check(linked_only_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true

      # 2. Full externalize-images extracts unmatched orm into tex_dir and links albedo
      full_glb = File.join(dir, "ship_full_ext.glb")
      stdout.clear
      rc2 = Facet::CLI.run(
        ["externalize-images", src_glb, "-o", full_glb, "--external-dir", tex_dir, "--pixel-hash", "--json"],
        stdout,
        stderr
      )
      rc2.should eq(0)
      rep2 = Facet::Transforms::ExternalizeImagesReport.from_json(stdout.to_s)
      rep2.images_linked.should eq(1)
      rep2.images_extracted.should eq(1)
      rep2.images_kept_embedded.should eq(0)
      File.exists?(File.join(tex_dir, "hull_orm.png")).should be_true
      Facet.check(full_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end

  it "packs .gltf with --external-dir keeping matching textures as relative external URIs" do
    FacetFixtures.with_temp_dir do |dir|
      tex_dir = File.join(dir, "textures")
      Dir.mkdir_p(tex_dir)
      gltf_path = FacetFixtures.write_external_gltf(dir, tex_width: 32, tex_height: 32)
      File.copy(File.join(dir, "tex.png"), File.join(tex_dir, "shared_tex.png"))

      out_glb = File.join(dir, "packed_shared.glb")
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(
        ["pack", gltf_path, "-o", out_glb, "--external-dir", tex_dir, "--pixel-hash", "--json"],
        stdout,
        stderr
      )
      rc.should eq(0)
      res = Facet::Packer::PackResult.from_json(stdout.to_s)
      res.images_embedded.should eq(0)
      res.images_linked.should eq(1)
      res.buffers_merged.should eq(1)

      doc = Facet.load(out_glb, strict: true)
      doc.root.images.not_nil![0].uri.should eq("textures/shared_tex.png")
      doc.root.images.not_nil![0].buffer_view.should be_nil
      Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end
end
