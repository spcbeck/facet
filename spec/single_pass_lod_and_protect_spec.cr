require "./spec_helper"

private def append_grid_primitive(
  bin : IO::Memory,
  views : Array(Facet::Schema::BufferView),
  accessors : Array(Facet::Schema::Accessor),
  mat_idx : Int32,
  z_offset : Float32 = 0.0_f32,
) : Facet::Schema::Primitive
  grid_n = 9
  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end
  pos_off = bin.size.to_i32
  min_z = Float32::INFINITY
  max_z = -Float32::INFINITY
  (0...grid_n).each do |iy|
    (0...grid_n).each do |ix|
      fx = ix.to_f32
      fy = iy.to_f32
      fz = (::Math.sin(fx * 0.4) * 0.1).to_f32 + z_offset
      min_z = fz if fz < min_z
      max_z = fz if fz > max_z
      bin.write_bytes(fx, IO::ByteFormat::LittleEndian)
      bin.write_bytes(fy, IO::ByteFormat::LittleEndian)
      bin.write_bytes(fz, IO::ByteFormat::LittleEndian)
    end
  end
  pos_len = bin.size.to_i32 - pos_off

  uv_off = bin.size.to_i32
  (0...grid_n).each do |iy|
    (0...grid_n).each do |ix|
      bin.write_bytes(ix.to_f32 / 8.0_f32, IO::ByteFormat::LittleEndian)
      bin.write_bytes(iy.to_f32 / 8.0_f32, IO::ByteFormat::LittleEndian)
    end
  end
  uv_len = bin.size.to_i32 - uv_off

  indices = [] of UInt16
  (0...8).each do |iy|
    (0...8).each do |ix|
      a = (iy * grid_n + ix).to_u16
      b = (iy * grid_n + ix + 1).to_u16
      c = ((iy + 1) * grid_n + ix).to_u16
      d = ((iy + 1) * grid_n + ix + 1).to_u16
      indices << a << b << c << b << d << c
    end
  end
  idx_off = bin.size.to_i32
  indices.each { |idx| bin.write_bytes(idx, IO::ByteFormat::LittleEndian) }
  idx_len = indices.size * 2

  pos_bv = views.size
  views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: pos_off, byte_length: pos_len)
  uv_bv = views.size
  views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: uv_off, byte_length: uv_len)
  idx_bv = views.size
  views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: idx_len)

  pos_acc = accessors.size
  accessors << Facet::Schema::Accessor.new(
    buffer_view: pos_bv,
    component_type: 5126,
    count: grid_n * grid_n,
    type: "VEC3",
    min: [0.0, 0.0, min_z.to_f64],
    max: [8.0, 8.0, max_z.to_f64]
  )
  uv_acc = accessors.size
  accessors << Facet::Schema::Accessor.new(buffer_view: uv_bv, component_type: 5126, count: grid_n * grid_n, type: "VEC2")
  idx_acc = accessors.size
  accessors << Facet::Schema::Accessor.new(buffer_view: idx_bv, component_type: 5123, count: indices.size, type: "SCALAR")

  Facet::Schema::Primitive.new(
    attributes: {"POSITION" => pos_acc, "TEXCOORD_0" => uv_acc},
    indices: idx_acc,
    material: mat_idx
  )
end

private def make_ship_with_canopy_and_beacon : Bytes
  bin = IO::Memory.new
  views = [] of Facet::Schema::BufferView
  accessors = [] of Facet::Schema::Accessor

  hull_prim = append_grid_primitive(bin, views, accessors, mat_idx: 0, z_offset: 0.0_f32)
  glass_prim = append_grid_primitive(bin, views, accessors, mat_idx: 1, z_offset: 1.0_f32)
  beacon_prim = append_grid_primitive(bin, views, accessors, mat_idx: 2, z_offset: 2.0_f32)

  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end
  png = FacetFixtures.make_pattern_png(64, 64, seed: 5)
  img_off = bin.size.to_i32
  bin.write(png)
  img_bv = views.size
  views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: img_off, byte_length: png.size)

  buf = bin.to_slice
  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0, 1, 2])],
    nodes: [
      Facet::Schema::Node.new(name: "Hull_Body", mesh: 0),
      Facet::Schema::Node.new(name: "Canopy_Main", mesh: 1),
      Facet::Schema::Node.new(name: "Beacon_Wingtip", mesh: 2),
    ],
    meshes: [
      Facet::Schema::Mesh.new(name: "HullMesh", primitives: [hull_prim]),
      Facet::Schema::Mesh.new(name: "GlassMesh", primitives: [glass_prim]),
      Facet::Schema::Mesh.new(name: "BeaconMesh", primitives: [beacon_prim]),
    ],
    accessors: accessors,
    buffer_views: views,
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "Hull_PBR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0))
      ),
      Facet::Schema::Material.new(name: "Canopy_Glass"),
      Facet::Schema::Material.new(name: "Beacon_Emissive"),
    ],
    textures: [Facet::Schema::Texture.new(source: 0)],
    images: [Facet::Schema::Image.new(name: "hull_tex", buffer_view: img_bv, mime_type: "image/png")]
  )
  Facet::GLB::Writer.to_bytes(root.to_json.to_slice, buf)
end

describe "Silhouette-safe LOD protection and single-pass optimize + lod" do
  it "protects matching materials and prefixes in simplify and lod" do
    FacetFixtures.with_temp_dir do |dir|
      src = File.join(dir, "ship.glb")
      File.write(src, make_ship_with_canopy_and_beacon)

      simp_out = File.join(dir, "ship_simp.glb")
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(
        [
          "simplify", src, "-o", simp_out,
          "--ratio", "0.25",
          "--error", "0.2",
          "--skip-materials", "*Glass*",
          "--protect-prefixes", "Beacon_",
          "--json",
        ],
        stdout,
        stderr
      )
      rc.should eq(0)
      rep = Facet::Transforms::SimplifyReport.from_json(stdout.to_s)
      rep.primitives_protected.should eq(2)
      rep.primitives_simplified.should eq(1)

      simp_insp = Facet.inspect(simp_out)
      simp_insp.mesh_summaries[0].triangles.should be < 128_i64 # Hull simplified
      simp_insp.mesh_summaries[1].triangles.should eq(128_i64)  # Canopy_Glass skipped
      simp_insp.mesh_summaries[2].triangles.should eq(128_i64)  # Beacon_Wingtip protected

      lod_dir = File.join(dir, "lods")
      stdout.clear
      rc_lod = Facet::CLI.run(
        [
          "lod", src, "-o", lod_dir,
          "--tiers", "0.25@32",
          "--error", "0.2",
          "--skip-materials", "*Glass*,*Beacon*",
          "--json",
        ],
        stdout,
        stderr
      )
      rc_lod.should eq(0)
      lod_insp = Facet.inspect(File.join(lod_dir, "ship_lod1.glb"))
      lod_insp.mesh_summaries[0].triangles.should be < 128_i64
      lod_insp.mesh_summaries[1].triangles.should eq(128_i64)
      lod_insp.mesh_summaries[2].triangles.should eq(128_i64)
    end
  end

  it "emits compressed LODs from unquantized in-memory GLB during single-pass optimize" do
    FacetFixtures.with_temp_dir do |dir|
      src = File.join(dir, "fighter.glb")
      out_path = File.join(dir, "dist", "fighter.glb")
      File.write(src, make_ship_with_canopy_and_beacon)

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(
        [
          "optimize", src, "-o", out_path,
          "--max-size", "64",
          "--format", "webp",
          "--compress",
          "--emit-lods=0.5@32,0.25@16",
          "--lod-error", "0.2",
          "--skip-materials", "*Glass*",
          "--protect-prefixes", "Beacon_",
          "--json",
        ],
        stdout,
        stderr
      )
      rc.should eq(0)
      stderr.to_s.should be_empty

      opt_rep = Facet::Transforms::OptimizeReport.from_json(stdout.to_s)
      opt_rep.compress.should_not be_nil
      lod_rep = opt_rep.lod.not_nil!
      lod_rep.tiers.size.should eq(2)

      lod1_path = File.join(dir, "dist", "fighter_lod1.glb")
      lod2_path = File.join(dir, "dist", "fighter_lod2.glb")
      File.exists?(out_path).should be_true
      File.exists?(lod1_path).should be_true
      File.exists?(lod2_path).should be_true

      # LOD1 & LOD2 actually reduced hull triangles (only possible from pre-quantization FLOAT snapshot)
      # while preserving Canopy_Glass and Beacon_Wingtip!
      lod1_insp = Facet.inspect(lod1_path)
      lod1_insp.extensions_required.should contain("EXT_meshopt_compression")
      lod1_insp.image_summaries[0].width.should eq(32)
      lod1_insp.image_summaries[0].mime_type.should eq("image/webp")
      lod1_insp.mesh_summaries[0].triangles.should be < 128_i64
      lod1_insp.mesh_summaries[1].triangles.should eq(128_i64)
      lod1_insp.mesh_summaries[2].triangles.should eq(128_i64)

      lod2_insp = Facet.inspect(lod2_path)
      lod2_insp.image_summaries[0].width.should eq(16)
      (lod2_insp.triangles < lod1_insp.triangles).should be_true

      Facet.check(out_path, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
      Facet.check(lod1_path, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
      Facet.check(lod2_path, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end

  it "emits LODs automatically in batch optimize when PipelineConfig defines lod_tiers" do
    FacetFixtures.with_temp_dir do |dir|
      in_dir = File.join(dir, "raw")
      out_dir = File.join(dir, "dist")
      Dir.mkdir_p(in_dir)
      File.write(File.join(in_dir, "fighter.glb"), make_ship_with_canopy_and_beacon)

      cfg_path = File.join(dir, "pipeline.json")
      File.write(cfg_path, <<-JSON
        {
          "defaults": {
            "compress": true,
            "lod_error": 0.2,
            "lod_skip_materials": ["*Glass*"],
            "lod_protect_prefixes": ["Beacon_"]
          },
          "rules": [
            {
              "match": "**/fighter.glb",
              "lod_tiers": "0.5@32"
            }
          ]
        }
        JSON
      )

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(
        ["optimize", in_dir, "-o", out_dir, "--config", cfg_path, "--jobs", "1", "--json"],
        stdout,
        stderr
      )
      rc.should eq(0)
      batch = Facet::Transforms::BatchOptimizeReport.from_json(stdout.to_s)
      batch.total_files.should eq(1)
      batch.lod_outputs_generated.should eq(1)
      File.exists?(File.join(out_dir, "fighter.glb")).should be_true
      File.exists?(File.join(out_dir, "fighter_lod1.glb")).should be_true
    end
  end
end
