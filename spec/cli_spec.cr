require "./spec_helper"

describe Facet::CLI do
  it "prints version and help" do
    stdout = IO::Memory.new
    err = IO::Memory.new
    code = Facet::CLI.run(["--version"], stdout, err)
    code.should eq(0)
    stdout.to_s.strip.should eq("facet #{Facet::VERSION}")

    stdout.clear
    Facet::CLI.run(["--help"], stdout, err).should eq(0)
    stdout.to_s.should contain("inspect")
    stdout.to_s.should contain("pack")
    stdout.to_s.should contain("unpack")
    stdout.to_s.should contain("extract")
    stdout.to_s.should contain("check")
  end

  it "runs inspect, pack, unpack, extract, and check end-to-end with --json" do
    FacetFixtures.with_temp_dir do |dir|
      gltf_path = FacetFixtures.write_external_gltf(dir, tex_width: 64, tex_height: 64)
      glb_path = File.join(dir, "out.glb")
      unpacked_gltf = File.join(dir, "unpacked", "out.gltf")
      extract_dir = File.join(dir, "extracted")

      # pack
      stdout = IO::Memory.new
      err = IO::Memory.new
      Facet::CLI.run(["pack", gltf_path, "-o", glb_path, "--json"], stdout, err).should eq(0)
      pack_json = JSON.parse(stdout.to_s)
      pack_json["images_embedded"].as_i.should eq(1)

      # inspect --json
      stdout.clear
      Facet::CLI.run(["inspect", glb_path, "--json"], stdout, err).should eq(0)
      insp_batch = JSON.parse(stdout.to_s)
      insp_batch["total_files"].as_i.should eq(1)
      insp = insp_batch["reports"][0]
      insp["triangles"].as_i64.should eq(1_i64)
      insp["images"].as_i.should eq(1)

      # check pass
      stdout.clear
      Facet::CLI.run(["check", glb_path, "--max-triangles", "10k", "--max-texture-size", "128", "--require-pow2", "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["passed"].as_bool.should be_true

      # check fail -> exit 1
      stdout.clear
      Facet::CLI.run(["check", glb_path, "--max-texture-size", "32", "--json"], stdout, err).should eq(1)
      chk_fail = JSON.parse(stdout.to_s)
      chk_fail["passed"].as_bool.should be_false
      chk_fail["results"][0]["passed"].as_bool.should be_false

      # unpack
      stdout.clear
      Facet::CLI.run(["unpack", glb_path, "-o", unpacked_gltf, "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["bin_file"].as_s.should eq("out.bin")

      # extract
      stdout.clear
      Facet::CLI.run(["extract", glb_path, "-o", extract_dir, "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["images"].as_a.size.should eq(1)

      # check --deep
      stdout.clear
      Facet::CLI.run(["check", glb_path, "--deep", "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["passed"].as_bool.should be_true

      # prune
      pruned_glb = File.join(dir, "pruned.glb")
      stdout.clear
      Facet::CLI.run(["prune", glb_path, "-o", pruned_glb, "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["bytes_after"].as_i64.should be > 0_i64

      # dedup
      dedup_glb = File.join(dir, "dedup.glb")
      stdout.clear
      Facet::CLI.run(["dedup", glb_path, "-o", dedup_glb, "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["bytes_after"].as_i64.should be > 0_i64

      # normalize
      norm_glb = File.join(dir, "norm.glb")
      stdout.clear
      Facet::CLI.run(["normalize", glb_path, "-o", norm_glb, "--ground", "--scale-to", "2.0", "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["new_min"].as_a[1].as_f.should be_close(0.0, 1e-6)
    end
  end

  it "runs resize subcommand on a GLB with a real PNG texture" do
    FacetFixtures.with_temp_dir do |dir|
      png = FacetFixtures.make_solid_png(32, 32, 255_u8, 0_u8, 0_u8)

      bin = IO::Memory.new
      [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
      off = bin.size.to_i32
      bin.write(png)
      buf = bin.to_slice

      root = Facet::Schema::Root.new(
        scene: 0,
        scenes: [Facet::Schema::Scene.new(nodes: [0])],
        nodes: [Facet::Schema::Node.new(mesh: 0)],
        meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 0)])],
        accessors: [Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3")],
        buffer_views: [
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: off, byte_length: png.size),
        ],
        buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
        materials: [Facet::Schema::Material.new(pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0)))],
        textures: [Facet::Schema::Texture.new(source: 0)],
        images: [Facet::Schema::Image.new(buffer_view: 1, mime_type: "image/png")]
      )
      in_glb = File.join(dir, "in.glb")
      out_glb = File.join(dir, "out.glb")
      Facet::Document.new(root: root, buffers: [buf.as(Bytes?)]).write_glb(in_glb)

      stdout = IO::Memory.new
      err = IO::Memory.new
      Facet::CLI.run(["resize", in_glb, "-o", out_glb, "--max-size", "16", "--format", "jpeg", "--json"], stdout, err).should eq(0)
      rep = JSON.parse(stdout.to_s)
      rep["images_resized"].as_i.should eq(1)
      rep["images"][0]["new_width"].as_i.should eq(16)
      rep["images"][0]["new_mime"].as_s.should eq("image/jpeg")

      # weld
      welded_glb = File.join(dir, "welded.glb")
      stdout.clear
      Facet::CLI.run(["weld", in_glb, "-o", welded_glb, "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["primitives_processed"].as_i.should eq(1)

      # optimize (single file)
      opt_glb = File.join(dir, "opt.glb")
      stdout.clear
      Facet::CLI.run(["optimize", in_glb, "-o", opt_glb, "--max-size", "16", "--ground", "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["output"].as_s.should eq(opt_glb)
    end
  end

  it "runs orm-pack CLI subcommand" do
    FacetFixtures.with_temp_dir do |dir|
      ao_path = File.join(dir, "ao.png")
      orm_path = File.join(dir, "orm.png")
      File.write(ao_path, FacetFixtures.make_solid_png(8, 8, 200_u8, 200_u8, 200_u8))

      stdout = IO::Memory.new
      err = IO::Memory.new
      Facet::CLI.run(["orm-pack", "--ao", ao_path, "-o", orm_path, "--default-roughness", "128", "--json"], stdout, err).should eq(0)
      rep = JSON.parse(stdout.to_s)
      rep["width"].as_i.should eq(8)
      rep["mime_type"].as_s.should eq("image/png")
      File.exists?(orm_path).should be_true
    end
  end

  it "runs diff, join, tangents, anim, simplify, and check --config CLI commands" do
    FacetFixtures.with_temp_dir do |dir|
      in_glb = File.join(dir, "in.glb")
      tan_glb = File.join(dir, "tan.glb")
      join_glb = File.join(dir, "join.glb")
      anim_glb = File.join(dir, "anim.glb")
      simp_glb = File.join(dir, "simp.glb")
      File.write(in_glb, FacetFixtures.make_sample_glb)

      stdout = IO::Memory.new
      err = IO::Memory.new

      Facet::CLI.run(["tangents", in_glb, "-o", tan_glb, "--all", "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["primitives_updated"].as_i.should eq(1)

      stdout.clear
      Facet::CLI.run(["join", tan_glb, "-o", join_glb, "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["draw_calls_after"].as_i.should eq(1)

      stdout.clear
      Facet::CLI.run(["anim", in_glb, "-o", anim_glb, "--rename-clip", "Slide=Move", "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["clips_renamed"].as_i.should eq(1)

      stdout.clear
      Facet::CLI.run(["simplify", in_glb, "-o", simp_glb, "--ratio", "1.0", "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["primitives_processed"].as_i.should eq(1)

      stdout.clear
      Facet::CLI.run(["diff", in_glb, tan_glb, "--json"], stdout, err).should eq(0)
      JSON.parse(stdout.to_s)["triangles"]["delta"].as_i64.should eq(0_i64)

      cfg_path = File.join(dir, "budgets.json")
      File.write(cfg_path, %({"defaults":{"deep":true,"max_triangles":100}}))
      stdout.clear
      Facet::CLI.run(["check", tan_glb, "--config", cfg_path, "--json"], stdout, err).should eq(0)
      chk = JSON.parse(stdout.to_s)
      chk["passed"].as_bool.should be_true
      chk["total_files"].as_i.should eq(1)
      chk["results"][0]["passed"].as_bool.should be_true
    end
  end

  it "returns exit code 2 for usage errors and 1 for missing files" do
    stdout = IO::Memory.new
    err = IO::Memory.new
    Facet::CLI.run(["unknown-cmd"], stdout, err).should eq(2)
    Facet::CLI.run(["inspect"], stdout, err).should eq(2)
    Facet::CLI.run(["inspect", "/nonexistent/file.glb"], stdout, err).should eq(1)
  end
end
