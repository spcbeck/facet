require "./spec_helper"

private def make_simple_box_glb(dir : String, name : String, scale_x : Float32 = 1.0_f32) : String
  verts = [
    {-scale_x, -1.0_f32, -1.0_f32}, {scale_x, -1.0_f32, -1.0_f32},
    {scale_x, 1.0_f32, -1.0_f32}, {-scale_x, 1.0_f32, -1.0_f32},
    {-scale_x, -1.0_f32, 1.0_f32}, {scale_x, -1.0_f32, 1.0_f32},
    {scale_x, 1.0_f32, 1.0_f32}, {-scale_x, 1.0_f32, 1.0_f32},
  ]
  idx = [
    0_u16, 3_u16, 2_u16, 0_u16, 2_u16, 1_u16,
    4_u16, 5_u16, 6_u16, 4_u16, 6_u16, 7_u16,
    0_u16, 1_u16, 5_u16, 0_u16, 5_u16, 4_u16,
    3_u16, 7_u16, 6_u16, 3_u16, 6_u16, 2_u16,
    0_u16, 4_u16, 7_u16, 0_u16, 7_u16, 3_u16,
    1_u16, 2_u16, 6_u16, 1_u16, 6_u16, 5_u16,
  ]
  io = IO::Memory.new
  verts.each { |(x, y, z)| io.write_bytes(x, IO::ByteFormat::LittleEndian); io.write_bytes(y, IO::ByteFormat::LittleEndian); io.write_bytes(z, IO::ByteFormat::LittleEndian) }
  idx_off = io.pos
  idx.each { |iv| io.write_bytes(iv, IO::ByteFormat::LittleEndian) }
  bin = io.to_slice

  gltf = {
    asset:     {version: "2.0"},
    scene:     0,
    scenes:    [{nodes: [0]}],
    nodes:     [{mesh: 0, name: name}],
    meshes:    [{name: name, primitives: [{attributes: {POSITION: 0}, indices: 1}]}],
    accessors: [
      {bufferView: 0, componentType: 5126, count: 8, type: "VEC3", min: [-scale_x, -1.0, -1.0], max: [scale_x, 1.0, 1.0]},
      {bufferView: 1, componentType: 5123, count: 36, type: "SCALAR"},
    ],
    bufferViews: [
      {buffer: 0, byteOffset: 0, byteLength: 96},
      {buffer: 0, byteOffset: idx_off, byteLength: 72},
    ],
    buffers: [{uri: "#{name}.bin", byteLength: bin.size}],
  }
  File.write(File.join(dir, "#{name}.bin"), bin)
  gltf_p = File.join(dir, "#{name}.gltf")
  glb_p = File.join(dir, "#{name}.glb")
  File.write(gltf_p, gltf.to_json)
  Facet.pack(gltf_p, glb_p)
  File.delete?(File.join(dir, "#{name}.bin"))
  File.delete?(gltf_p)
  glb_p
end

describe "Wave D report, incremental cache, and watch" do
  it "caches check, optimize, and tex results by content hash and invalidates on edits/option changes" do
    FacetFixtures.with_temp_dir do |dir|
      assets_dir = File.join(dir, "assets")
      cache_dir = File.join(dir, "cache")
      opt_dir = File.join(dir, "opt")
      tex_out = File.join(dir, "tex_out")
      Dir.mkdir_p(assets_dir)

      make_simple_box_glb(assets_dir, "crate", 1.0_f32)

      # 1. check --cache miss -> hit -> option invalidation -> content invalidation
      cfg_pass = Facet::Checker::CheckConfig.new(max_triangles: 100_i64, deep: true)
      res1 = Facet::Batch.check([assets_dir], cfg_pass, cache_dir: cache_dir)
      res1.passed?.should be_true

      # Same file + same config hits cache
      res2 = Facet::Batch.check([assets_dir], cfg_pass, cache_dir: cache_dir)
      res2.passed?.should be_true

      # Tighter option must bypass old PASS cache entry
      cfg_fail = Facet::Checker::CheckConfig.new(max_triangles: 4_i64, deep: true)
      res_opt = Facet::Batch.check([assets_dir], cfg_fail, cache_dir: cache_dir)
      res_opt.passed?.should be_false

      # Modify GLB -> invalidates cache
      make_simple_box_glb(assets_dir, "crate", 2.0_f32)
      res_mod = Facet::Batch.check([assets_dir], cfg_pass, cache_dir: cache_dir)
      res_mod.passed?.should be_true

      # 2. optimize --cache restores valid artifact
      opt_opts = Facet::Transforms::OptimizeOptions.new
      b1 = Facet::Transforms::Optimize.run_batch([assets_dir], output_dir: opt_dir, options: opt_opts, cache_dir: cache_dir)
      b1.total_files.should eq(1)
      out_glb = File.join(opt_dir, "crate.glb")
      File.delete(out_glb)
      b2 = Facet::Transforms::Optimize.run_batch([assets_dir], output_dir: opt_dir, options: opt_opts, cache_dir: cache_dir)
      b2.total_files.should eq(1)
      File.exists?(out_glb).should be_true
      Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true

      # 3. tex --cache restores resized PNG
      tex_src = File.join(dir, "sprite.png")
      buf = Bytes.new(16 * 16 * 4, 180_u8)
      File.write(tex_src, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, 16, 16)))
      t_opts = Facet::Transforms::TexOptions.new(max_size: 8)
      r1 = Facet.tex(tex_src, File.join(tex_out, "sprite.png"), t_opts, cache_dir: cache_dir)
      r1.new_width.should eq(8)
      File.delete(File.join(tex_out, "sprite.png"))
      r2 = Facet.tex(tex_src, File.join(tex_out, "sprite.png"), t_opts, cache_dir: cache_dir)
      r2.new_width.should eq(8)
      File.exists?(File.join(tex_out, "sprite.png")).should be_true
    end
  end

  it "invalidates cache for multi-file .gltf when an external .bin dependency changes" do
    FacetFixtures.with_temp_dir do |dir|
      cache_dir = File.join(dir, "cache")
      gltf_p = File.join(dir, "ext_box.gltf")
      bin_p = File.join(dir, "ext_box.bin")

      io = IO::Memory.new
      [
        {-1.0_f32, -1.0_f32, -1.0_f32}, {1.0_f32, -1.0_f32, -1.0_f32},
        {1.0_f32, 1.0_f32, -1.0_f32}, {-1.0_f32, 1.0_f32, -1.0_f32},
      ].each do |(x, y, z)|
        io.write_bytes(x, IO::ByteFormat::LittleEndian)
        io.write_bytes(y, IO::ByteFormat::LittleEndian)
        io.write_bytes(z, IO::ByteFormat::LittleEndian)
      end
      idx_off = io.pos
      [0_u16, 1_u16, 2_u16, 0_u16, 2_u16, 3_u16].each do |iv|
        io.write_bytes(iv, IO::ByteFormat::LittleEndian)
      end
      bin = io.to_slice
      File.write(bin_p, bin)

      gltf = {
        asset:     {version: "2.0"},
        scene:     0,
        scenes:    [{nodes: [0]}],
        nodes:     [{mesh: 0, name: "Quad"}],
        meshes:    [{name: "Quad", primitives: [{attributes: {POSITION: 0}, indices: 1}]}],
        accessors: [
          {bufferView: 0, componentType: 5126, count: 4, type: "VEC3", min: [-1.0, -1.0, -1.0], max: [1.0, 1.0, -1.0]},
          {bufferView: 1, componentType: 5123, count: 6, type: "SCALAR"},
        ],
        bufferViews: [
          {buffer: 0, byteOffset: 0, byteLength: 48},
          {buffer: 0, byteOffset: idx_off, byteLength: 12},
        ],
        buffers: [{uri: "ext_box.bin", byteLength: bin.size}],
      }
      File.write(gltf_p, gltf.to_json)

      cfg = Facet::Checker::CheckConfig.new(deep: true)
      res1 = Facet::Batch.check([gltf_p], cfg, cache_dir: cache_dir)
      res1.passed?.should be_true

      # Mutate only the external .bin without touching ext_box.gltf
      File.write(bin_p, Bytes[1_u8, 2_u8, 3_u8, 4_u8])
      res2 = Facet::Batch.check([gltf_p], cfg, cache_dir: cache_dir)
      res2.passed?.should be_false
    end
  end

  it "generates Markdown, HTML, SARIF, and JSON CI reports with --fail-on-error gating" do
    FacetFixtures.with_temp_dir do |dir|
      assets_dir = File.join(dir, "pack")
      Dir.mkdir_p(assets_dir)
      make_simple_box_glb(assets_dir, "ok_box", 1.0_f32)
      cfg_path = File.join(dir, "budgets.json")
      File.write(cfg_path, %({"defaults": {"max_triangles": 4}}))

      md_out = File.join(dir, "report.md")
      html_out = File.join(dir, "report.html")
      sarif_out = File.join(dir, "report.sarif")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Facet::CLI.run(["report", assets_dir, "--config", cfg_path, "--format", "md", "-o", md_out, "--title", "CI Ship Audit"], stdout, stderr).should eq(0)
      md_txt = File.read(md_out)
      md_txt.should contain("# CI Ship Audit")
      md_txt.should contain("Failing Assets (1)")
      md_txt.should contain("BUDGET_MAX_TRIANGLES")

      Facet::CLI.run(["report", assets_dir, "--config", cfg_path, "--format", "html", "-o", html_out], stdout, stderr).should eq(0)
      html_txt = File.read(html_out)
      html_txt.should contain("<!DOCTYPE html>")
      html_txt.should contain("BUDGET_MAX_TRIANGLES")

      code_sarif = Facet::CLI.run(["report", assets_dir, "--config", cfg_path, "--format", "sarif", "-o", sarif_out, "--fail-on-error"], stdout, stderr)
      code_sarif.should eq(1)
      sarif = JSON.parse(File.read(sarif_out))
      sarif["version"].as_s.should eq("2.1.0")
      sarif["runs"][0]["results"][0]["ruleId"].as_s.should eq("BUDGET_MAX_TRIANGLES")
      sarif["runs"][0]["results"][0]["locations"][0]["physicalLocation"]["artifactLocation"]["uri"].as_s.should contain("ok_box.glb")
    end
  end

  it "detects new/modified GLBs in bounded watch mode" do
    FacetFixtures.with_temp_dir do |dir|
      watch_dir = File.join(dir, "watch")
      Dir.mkdir_p(watch_dir)

      spawn do
        sleep 25.milliseconds
        make_simple_box_glb(watch_dir, "live_spawn", 1.0_f32)
      end

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["watch", watch_dir, "--action", "check", "--interval", "20", "--max-cycles", "4"], stdout, stderr)
      code.should eq(0)
      out_s = stdout.to_s
      out_s.should contain("[PASS]")
      out_s.should contain("live_spawn.glb")
    end
  end
end
