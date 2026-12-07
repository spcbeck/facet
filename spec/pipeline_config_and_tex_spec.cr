require "./spec_helper"

private def make_rgba_png_bytes(width : Int32, height : Int32, r : UInt8, g : UInt8, b : UInt8, a : UInt8 = 255_u8) : Bytes
  img = CrImage.rgba(width, height, CrImage::Color.rgba(r, g, b, a))
  io = IO::Memory.new
  CrImage::PNG.write(io, img)
  io.to_slice
end

private def make_nonunit_normal_png(width : Int32, height : Int32) : Bytes
  # Alternating steep tilt normal pixels so bilinear/lanczos downscale would shorten vectors without renormalization
  img = CrImage::RGBA.new(CrImage.rect(0, 0, width, height))
  height.times do |y|
    width.times do |x|
      if (x + y).even?
        img[x, y] = CrImage::Color.rgba(255_u8, 128_u8, 128_u8, 255_u8) # (+1, 0, 0)
      else
        img[x, y] = CrImage::Color.rgba(0_u8, 128_u8, 128_u8, 255_u8)   # (-1, 0, 0)
      end
    end
  end
  io = IO::Memory.new
  CrImage::PNG.write(io, img)
  io.to_slice
end

private def make_textured_anim_glb(png_bytes : Bytes, mesh_name : String = "ShipHull") : Bytes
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

  # Collinear keyframes t = [0.0, 0.5, 1.0] -> (0,0,0), (1,0,0), (2,0,0) so anim_resample collapses middle keyframe
  t_off = bin.size.to_i32
  [0.0_f32, 0.5_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  v_off = bin.size.to_i32
  [
    0.0_f32, 0.0_f32, 0.0_f32,
    1.0_f32, 0.0_f32, 0.0_f32,
    2.0_f32, 0.0_f32, 0.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  img_off = bin.size.to_i32
  bin.write(png_bytes)
  bin_bytes = bin.to_slice

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: mesh_name, mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: mesh_name,
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "TEXCOORD_0" => 1}, indices: 2, material: 0)]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: 3, type: "SCALAR"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5126, count: 3, type: "SCALAR"),
      Facet::Schema::Accessor.new(buffer_view: 4, component_type: 5126, count: 3, type: "VEC3"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 24),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 60, byte_length: 6),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: t_off, byte_length: 12),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: v_off, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: img_off, byte_length: png_bytes.size),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: bin_bytes.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "HullMat",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0)
        )
      ),
    ],
    textures: [Facet::Schema::Texture.new(source: 0)],
    images: [Facet::Schema::Image.new(buffer_view: 5, mime_type: "image/png")],
    animations: [
      Facet::Schema::Animation.new(
        name: "Slide",
        samplers: [Facet::Schema::AnimationSampler.new(input: 3, output: 4)],
        channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation"))]
      ),
    ]
  )
  Facet::GLB::Writer.to_bytes(root.to_json.to_slice, bin_bytes)
end

describe "PipelineConfig, Tex, Batch LOD, and AuditDups External Dirs" do
  it "loads PipelineConfig rules with last-match-wins precedence and resolves optimize and lod options" do
    FacetFixtures.with_temp_dir do |dir|
      cfg_path = File.join(dir, "pipeline.json")
      File.write(cfg_path, <<-JSON
        {
          "exclude": ["**/excluded/**"],
          "defaults": {
            "color_max_size": 2048,
            "orm_max_size": 1024,
            "anim_resample": true
          },
          "rules": [
            {
              "match": "**/ships/*.glb",
              "color_max_size": 1024,
              "lod_tiers": "0.5@512"
            },
            {
              "match": "**/ships/hero_*.glb",
              "color_max_size": 4096
            }
          ]
        }
        JSON
      )

      cfg = Facet::PipelineConfig.load(cfg_path)
      Facet::PipelineConfig.excluded?(File.join(dir, "excluded/skip.glb"), cfg).should be_true
      Facet::PipelineConfig.excluded?(File.join(dir, "ships/xwing.glb"), cfg).should be_false

      cli_opt = Facet::Transforms::OptimizeOptions.new
      ship_opt = Facet::PipelineConfig.resolve_optimize(File.join(dir, "ships/xwing.glb"), cfg, cli_opt, Set(String).new)
      ship_opt.resize_color_max_size.should eq(1024)
      ship_opt.resize_orm_max_size.should eq(1024)
      ship_opt.anim_resample?.should be_true

      hero_opt = Facet::PipelineConfig.resolve_optimize(File.join(dir, "ships/hero_ds1.glb"), cfg, cli_opt, Set(String).new)
      hero_opt.resize_color_max_size.should eq(4096)

      cli_lod = Facet::Transforms::LodOptions.new(tiers: [] of Facet::Transforms::LodTierSpec)
      ship_lod = Facet::PipelineConfig.resolve_lod(File.join(dir, "ships/xwing.glb"), cfg, cli_lod, Set(String).new)
      ship_lod.not_nil!.tiers.size.should eq(1)
      ship_lod.not_nil!.tiers[0].ratio.should eq(0.5)

      prop_lod = Facet::PipelineConfig.resolve_lod(File.join(dir, "props/crate.glb"), cfg, cli_lod, Set(String).new)
      prop_lod.should be_nil
    end
  end

  it "runs Optimize.run_batch in-place with anim_resample and generates batch LODs skipping _lod1 files" do
    FacetFixtures.with_temp_dir do |dir|
      ships_dir = File.join(dir, "ships")
      props_dir = File.join(dir, "props")
      Dir.mkdir_p(ships_dir)
      Dir.mkdir_p(props_dir)

      png = make_rgba_png_bytes(64, 64, 180_u8, 60_u8, 40_u8)
      ship_glb = File.join(ships_dir, "corvette.glb")
      ship_lod1 = File.join(ships_dir, "corvette_lod1.glb")
      prop_glb = File.join(props_dir, "crate.glb")
      File.write(ship_glb, make_textured_anim_glb(png, "Corvette"))
      File.write(ship_lod1, make_textured_anim_glb(png, "CorvetteLOD1"))
      File.write(prop_glb, make_textured_anim_glb(png, "Crate"))

      cfg_path = File.join(dir, "pipeline.json")
      File.write(cfg_path, <<-JSON
        {
          "defaults": { "anim_resample": true },
          "rules": [
            { "match": "**/ships/*.glb", "max_texture_size": 32, "lod_tiers": "0.5@16" },
            { "match": "**/props/*.glb", "max_texture_size": 16 }
          ]
        }
        JSON
      )
      cfg = Facet::PipelineConfig.load(cfg_path)
      cli_opt = Facet::Transforms::OptimizeOptions.new
      opt_batch = Facet::Transforms::Optimize.run_batch(
        [ships_dir, props_dir],
        output_dir: nil,
        options: cli_opt,
        config_resolver: ->(p : String) { Facet::PipelineConfig.resolve_optimize(p, cfg, cli_opt, Set(String).new) },
        exclude_filter: ->(p : String) { Facet::Transforms::Lod.lod_tier_file?(p) },
        jobs: 2
      )

      # 2 base GLBs optimized in-place (_lod1 was skipped)
      opt_batch.total_files.should eq(2)
      ship_insp = Facet.inspect(ship_glb)
      ship_insp.image_summaries[0].width.should eq(32)
      # Collinear animation keyframe collapsed from 3 -> 2
      ship_doc = Facet.load(ship_glb)
      t_acc = ship_doc.root.accessors.not_nil![ship_doc.root.animations.not_nil![0].samplers[0].input]
      t_acc.count.should eq(2)

      prop_insp = Facet.inspect(prop_glb)
      prop_insp.image_summaries[0].width.should eq(16)

      cli_lod = Facet::Transforms::LodOptions.new(tiers: [] of Facet::Transforms::LodTierSpec)
      lod_batch = Facet::Transforms::Lod.generate_batch(
        [ships_dir, props_dir],
        cli_lod,
        config_resolver: ->(p : String) { Facet::PipelineConfig.resolve_lod(p, cfg, cli_lod, Set(String).new) },
        jobs: 2
      )

      # Only ship gets _lod1 regenerated; both pre-existing _lod1 and prop (nil config) are skipped
      lod_batch.outputs_generated.should eq(1)
      lod_batch.skipped_files.should eq(2)
      Facet.inspect(ship_lod1).image_summaries[0].width.should eq(16)
    end
  end

  it "classifies texture roles, renormalizes resized normal maps, and audits duplicates against external dirs" do
    FacetFixtures.with_temp_dir do |dir|
      tex_dir = File.join(dir, "textures")
      out_dir = File.join(dir, "out_tex")
      Dir.mkdir_p(tex_dir)

      Facet::Transforms::Tex.classify_role("hull_albedo.png").should eq(:color)
      Facet::Transforms::Tex.classify_role("hull_normal.png").should eq(:normal)
      Facet::Transforms::Tex.classify_role("hull_orm.png").should eq(:orm)

      color_src = File.join(tex_dir, "hull_albedo.png")
      normal_src = File.join(tex_dir, "hull_normal.png")
      orm_src = File.join(tex_dir, "hull_orm.png")
      dup_color_bytes = make_rgba_png_bytes(16, 16, 20_u8, 140_u8, 220_u8)
      File.write(color_src, dup_color_bytes)
      File.write(normal_src, make_nonunit_normal_png(16, 16))
      File.write(orm_src, make_rgba_png_bytes(16, 16, 255_u8, 128_u8, 0_u8))

      batch = Facet::Transforms::Tex.run_batch(
        [tex_dir],
        output_dir: out_dir,
        options: Facet::Transforms::TexOptions.new(
          color_max_size: 8,
          normal_max_size: 8,
          orm_max_size: 4,
          format: "webp",
          lossless_data: true,
          renormalize_normals: true
        ),
        jobs: 2
      )
      batch.total_files.should eq(3)
      batch.files_changed.should eq(3)

      normal_out = File.join(out_dir, "hull_normal.webp")
      File.exists?(normal_out).should be_true
      resized_nrm = CrImage::WEBP.read(normal_out)
      Facet::ImageInfo.inspect(File.read(normal_out).to_slice).width.should eq(8)
      px = resized_nrm[0, 0]
      nx = (px.r.to_f64 / 255.0) * 2.0 - 1.0
      ny = (px.g.to_f64 / 255.0) * 2.0 - 1.0
      nz = (px.b.to_f64 / 255.0) * 2.0 - 1.0
      Math.sqrt(nx * nx + ny * ny + nz * nz).should be_close(1.0, 0.05)

      orm_out = File.join(out_dir, "hull_orm.webp")
      Facet::ImageInfo.inspect(File.read(orm_out).to_slice).width.should eq(4)

      # Verify audit-dups detects shared image between GLB and external tex_dir
      glb_path = File.join(dir, "ship.glb")
      File.write(glb_path, make_textured_anim_glb(dup_color_bytes, "Ship"))
      dups = Facet.audit_dups([glb_path], min_bytes: 32_i64, images_only: true, external_dirs: [tex_dir])
      dups.duplicate_image_groups.should eq(1)
      dups.image_groups[0].occurrences.any? { |o| o.image_index == -1 }.should be_true
    end
  end
end
