require "./spec_helper"
require "base64"

private def write_test_glb(
  dir : String,
  name : String,
  positions : Array({Float32, Float32, Float32}),
  uvs : Array({Float32, Float32}),
  indices : Array(UInt16),
  tex_size : Int32 = 512,
  material_name : String = "TestHull",
) : String
  io = IO::Memory.new
  positions.each do |(x, y, z)|
    io.write_bytes(x, IO::ByteFormat::LittleEndian)
    io.write_bytes(y, IO::ByteFormat::LittleEndian)
    io.write_bytes(z, IO::ByteFormat::LittleEndian)
  end
  pos_byte_len = positions.size * 12

  uv_byte_offset = io.pos
  uvs.each do |(u, v)|
    io.write_bytes(u, IO::ByteFormat::LittleEndian)
    io.write_bytes(v, IO::ByteFormat::LittleEndian)
  end
  uv_byte_len = uvs.size * 8

  idx_byte_offset = io.pos
  indices.each { |idx| io.write_bytes(idx, IO::ByteFormat::LittleEndian) }
  idx_byte_len = indices.size * 2

  while (io.pos % 4) != 0
    io.write_byte(0_u8)
  end

  png_bytes = FacetFixtures.make_png(tex_size, tex_size)
  img_byte_offset = io.pos
  io.write(png_bytes)
  img_byte_len = png_bytes.size
  while (io.pos % 4) != 0
    io.write_byte(0_u8)
  end

  bin = io.to_slice
  xs = positions.map(&.[0])
  ys = positions.map(&.[1])
  zs = positions.map(&.[2])

  gltf = {
    asset:  {version: "2.0"},
    scene:  0,
    scenes: [{nodes: [0]}],
    nodes:  [{mesh: 0, name: "RootMesh"}],
    meshes: [{
      name:       "Mesh0",
      primitives: [{
        attributes: {POSITION: 0, TEXCOORD_0: 1},
        indices:    2,
        material:   0,
      }],
    }],
    materials: [{
      name:                 material_name,
      pbrMetallicRoughness: {baseColorTexture: {index: 0}},
    }],
    textures:  [{source: 0}],
    images:    [{bufferView: 3, mimeType: "image/png"}],
    accessors: [
      {
        bufferView:    0,
        componentType: 5126,
        count:         positions.size,
        type:          "VEC3",
        min:           [xs.min, ys.min, zs.min],
        max:           [xs.max, ys.max, zs.max],
      },
      {
        bufferView:    1,
        componentType: 5126,
        count:         uvs.size,
        type:          "VEC2",
      },
      {
        bufferView:    2,
        componentType: 5123,
        count:         indices.size,
        type:          "SCALAR",
      },
    ],
    bufferViews: [
      {buffer: 0, byteOffset: 0, byteLength: pos_byte_len},
      {buffer: 0, byteOffset: uv_byte_offset, byteLength: uv_byte_len},
      {buffer: 0, byteOffset: idx_byte_offset, byteLength: idx_byte_len},
      {buffer: 0, byteOffset: img_byte_offset, byteLength: img_byte_len},
    ],
    buffers: [{byteLength: bin.size}],
  }.to_json

  bin_path = File.join(dir, "#{name}.bin")
  gltf_path = File.join(dir, "#{name}.gltf")
  glb_path = File.join(dir, "#{name}.glb")

  File.write(bin_path, bin)
  gltf_ext = gltf.sub("\"buffers\":[{\"byteLength\":#{bin.size}}]", "\"buffers\":[{\"uri\":\"#{name}.bin\",\"byteLength\":#{bin.size}}]")
  File.write(gltf_path, gltf_ext)
  Facet.pack(gltf_path, glb_path)
  glb_path
end

describe "Wave A UV and mesh quality diagnostics" do
  it "analyzes clean non-overlapping UV quad with zero overlap and expected texel density" do
    FacetFixtures.with_temp_dir do |dir|
      # 2m x 2m quad spanning [0, 1] x [0, 1] on a 512x512 texture -> area_3d=2 per tri, uv_area=0.5 per tri
      # TD = sqrt(0.5 * 512^2 / 2) = 256 px/m
      glb = write_test_glb(
        dir,
        "clean_quad",
        positions: [{0.0_f32, 0.0_f32, 0.0_f32}, {2.0_f32, 0.0_f32, 0.0_f32}, {2.0_f32, 2.0_f32, 0.0_f32}, {0.0_f32, 2.0_f32, 0.0_f32}],
        uvs: [{0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32}, {0.0_f32, 1.0_f32}],
        indices: [0_u16, 1_u16, 2_u16, 0_u16, 2_u16, 3_u16],
        tex_size: 512
      )

      rep = Facet.inspect(glb, mesh_metrics: true)
      mm = rep.mesh_metrics.not_nil!
      mm.uv_coverage_fraction.should be_close(1.0, 0.01)
      mm.max_uv_overlap_fraction.should eq(0.0)
      mm.max_tri_uv_area.should be_close(0.5, 0.001)
      mm.texel_density_median.should be_close(256.0, 1.0)
      mm.non_manifold_edges.should eq(0_i64)
      mm.boundary_edges.should eq(4_i64)
      mm.acmr_16.should be > 0.0

      # CLI inspect --mesh-metrics --json
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["inspect", glb, "--mesh-metrics", "--json"], stdout, stderr)
      code.should eq(0)
      parsed = JSON.parse(stdout.to_s)
      parsed["total_files"].as_i.should eq(1)
      parsed["reports"][0]["mesh_metrics"]["max_uv_overlap_fraction"].as_f.should eq(0.0)
    end
  end

  it "detects stacked overlapping UV triangles and fails facet check --max-uv-overlap" do
    FacetFixtures.with_temp_dir do |dir|
      # Two triangles covering the exact same [0,1]x[0,1] half-square
      glb = write_test_glb(
        dir,
        "overlap_tris",
        positions: [
          {0.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32, 0.0_f32},
          {0.0_f32, 0.0_f32, 1.0_f32}, {1.0_f32, 0.0_f32, 1.0_f32}, {1.0_f32, 1.0_f32, 1.0_f32},
        ],
        uvs: [
          {0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32},
          {0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32},
        ],
        indices: [0_u16, 1_u16, 2_u16, 3_u16, 4_u16, 5_u16],
        tex_size: 256
      )

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["check", glb, "--max-uv-overlap", "0.05", "--json"], stdout, stderr)
      code.should eq(1)
      res = Facet::Batch::BatchCheckResult.from_json(stdout.to_s).results[0]
      res.passed?.should be_false
      res.issues.any? { |i| i.code == "ASSERT_UV_OVERLAP" }.should be_true
    end
  end

  it "detects non-manifold edges and texel density gates via CLI and BudgetConfig" do
    FacetFixtures.with_temp_dir do |dir|
      # Three triangles sharing edge (0 -> 1) => 1 non-manifold edge
      glb = write_test_glb(
        dir,
        "non_manifold",
        positions: [
          {0.0_f32, 0.0_f32, 0.0_f32},
          {2.0_f32, 0.0_f32, 0.0_f32},
          {1.0_f32, 2.0_f32, 0.0_f32},
          {1.0_f32, -2.0_f32, 0.0_f32},
          {1.0_f32, 0.0_f32, 2.0_f32},
        ],
        uvs: [
          {0.0_f32, 0.0_f32},
          {0.25_f32, 0.0_f32},
          {0.125_f32, 0.25_f32},
          {0.5_f32, 0.25_f32},
          {0.75_f32, 0.25_f32},
        ],
        indices: [0_u16, 1_u16, 2_u16, 0_u16, 1_u16, 3_u16, 0_u16, 1_u16, 4_u16],
        tex_size: 256
      )

      cfg_path = File.join(dir, "budgets.json")
      File.write(cfg_path, <<-JSON)
        {
          "defaults": {
            "min_texel_density": 500.0,
            "check_non_manifold": true
          }
        }
        JSON

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["check", glb, "--config", cfg_path, "--json"], stdout, stderr)
      code.should eq(1)
      res = Facet::Batch::BatchCheckResult.from_json(stdout.to_s).results[0]
      res.issues.any? { |i| i.code == "NON_MANIFOLD_EDGES" }.should be_true
      res.issues.any? { |i| i.code == "ASSERT_TEXEL_DENSITY_MIN" }.should be_true

      # Also test --max-texel-density CLI flag directly
      stdout2 = IO::Memory.new
      stderr2 = IO::Memory.new
      code2 = Facet::CLI.run(["check", glb, "--max-texel-density", "5.0", "--json"], stdout2, stderr2)
      code2.should eq(1)
      res2 = Facet::Batch::BatchCheckResult.from_json(stdout2.to_s).results[0]
      res2.issues.any? { |i| i.code == "ASSERT_TEXEL_DENSITY_MAX" }.should be_true
    end
  end

  it "renders a UV layout plot PNG via facet uv-plot with material filtering" do
    FacetFixtures.with_temp_dir do |dir|
      glb = write_test_glb(
        dir,
        "uv_plot_src",
        positions: [{0.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32, 0.0_f32}],
        uvs: [{0.1_f32, 0.1_f32}, {0.9_f32, 0.1_f32}, {0.5_f32, 0.9_f32}],
        indices: [0_u16, 1_u16, 2_u16],
        tex_size: 512,
        material_name: "CustomHullMat"
      )
      out_png = File.join(dir, "uv.png")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["uv-plot", glb, "-o", out_png, "--size", "256", "--material", "CustomHull", "--json"], stdout, stderr)
      code.should eq(0)

      rep = Facet::MeshAnalyzer::UvPlotReport.from_json(stdout.to_s)
      rep.material.should eq("CustomHullMat")
      rep.width.should eq(256)
      rep.height.should eq(256)
      rep.triangles.should eq(1_i64)
      rep.coverage_fraction.should be > 0.25
      rep.overlap_fraction.should eq(0.0)
      File.exists?(out_png).should be_true
      info = Facet::ImageInfo.inspect(File.open(out_png, "rb", &.getb_to_end))
      info.mime_type.should eq("image/png")
      info.width.should eq(256)
      info.height.should eq(256)
    end
  end
end
