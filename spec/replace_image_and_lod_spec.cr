require "./spec_helper"

private def make_solid_png(width : Int32, height : Int32, r : UInt8 = 40_u8, g : UInt8 = 120_u8, b : UInt8 = 220_u8) : Bytes
  FacetFixtures.make_solid_png(width, height, r, g, b)
end

private def make_textured_grid_glb(tex_width : Int32 = 64, tex_height : Int32 = 64) : Bytes
  bin = IO::Memory.new
  grid_n = 11
  positions = [] of Float32
  min_z = Float32::INFINITY
  max_z = -Float32::INFINITY
  (0...grid_n).each do |iy|
    (0...grid_n).each do |ix|
      fx = ix.to_f32
      fy = iy.to_f32
      fz = ::Math.sin(fx * 0.5).to_f32 * 0.1_f32
      min_z = fz if fz < min_z
      max_z = fz if fz > max_z
      positions << fx << fy << fz
    end
  end
  positions.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  uv_off = bin.size.to_i32
  (0...grid_n).each do |iy|
    (0...grid_n).each do |ix|
      bin.write_bytes(ix.to_f32 / 10.0_f32, IO::ByteFormat::LittleEndian)
      bin.write_bytes(iy.to_f32 / 10.0_f32, IO::ByteFormat::LittleEndian)
    end
  end

  indices = [] of UInt16
  (0...10).each do |iy|
    (0...10).each do |ix|
      a = (iy * grid_n + ix).to_u16
      b = (iy * grid_n + ix + 1).to_u16
      c = ((iy + 1) * grid_n + ix).to_u16
      d = ((iy + 1) * grid_n + ix + 1).to_u16
      indices << a << b << c << b << d << c
    end
  end
  idx_off = bin.size.to_i32
  indices.each { |idx| bin.write_bytes(idx, IO::ByteFormat::LittleEndian) }
  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end

  png_bytes = make_solid_png(tex_width, tex_height)
  png_off = bin.size.to_i32
  bin.write(png_bytes)
  buf = bin.to_slice

  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "GridShip", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "GridMesh",
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0, "TEXCOORD_0" => 1},
            indices: 2,
            material: 0
          ),
        ]
      ),
    ],
    materials: [
      Facet::Schema::Material.new(
        name: "GridMat",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0)
        )
      ),
    ],
    textures: [Facet::Schema::Texture.new(source: 0)],
    images: [Facet::Schema::Image.new(name: "GridAlbedo", buffer_view: 3, mime_type: "image/png")],
    accessors: [
      Facet::Schema::Accessor.new(
        buffer_view: 0,
        component_type: 5126,
        count: 121,
        type: "VEC3",
        min: [0.0, 0.0, min_z.to_f64],
        max: [10.0, 10.0, max_z.to_f64]
      ),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 121, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: indices.size, type: "SCALAR"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: uv_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: uv_off, byte_length: idx_off - uv_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: indices.size * 2),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: png_off, byte_length: png_bytes.size),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
  )

  out_io = IO::Memory.new
  Facet::GLB::Writer.write(out_io, root.to_json.to_slice, buf)
  out_io.to_slice
end

describe Facet::Transforms::ReplaceImage do
  it "replaces an embedded image by name or index, updates WebP/PNG extensions cleanly, and passes deep checks" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "sample.glb")
      File.write(src_glb, make_textured_grid_glb(64, 64))

      png_128 = File.join(dir, "livery_128.png")
      File.write(png_128, make_solid_png(128, 128, 200_u8, 40_u8, 40_u8))

      webp_32 = File.join(dir, "livery_32.webp")
      File.write(webp_32, FacetFixtures.make_webp_vp8(32, 32))

      out_png = File.join(dir, "out_png.glb")
      rep_png = Facet.replace_image(
        src_glb,
        out_png,
        Facet::Transforms::ReplaceImageOptions.new([
          Facet::Transforms::ImageReplacement.new("GridAlbedo", png_128, "LiveryRed"),
        ])
      )
      rep_png.images_replaced.should eq(1)
      rep_png.replacements[0].old_width.should eq(64)
      rep_png.replacements[0].new_width.should eq(128)
      rep_png.replacements[0].new_name.should eq("LiveryRed")

      insp = Facet.inspect(out_png)
      insp.image_summaries[0].name.should eq("LiveryRed")
      insp.image_summaries[0].width.should eq(128)
      Facet.check(out_png, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true

      # Swap PNG -> WebP (adds EXT_texture_webp and clears tex.source)
      out_webp = File.join(dir, "out_webp.glb")
      Facet.replace_image(
        out_png,
        out_webp,
        Facet::Transforms::ReplaceImageOptions.new([
          Facet::Transforms::ImageReplacement.new("0", webp_32),
        ])
      )
      webp_doc = Facet.load(out_webp)
      webp_doc.root.extensions_used.not_nil!.should contain("EXT_texture_webp")
      webp_tex = webp_doc.root.textures.not_nil![0]
      webp_tex.source.should be_nil
      webp_tex.extensions.not_nil!["EXT_texture_webp"]["source"].as_i.should eq(0)
      Facet.check(out_webp, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true

      # Swap WebP -> PNG (removes EXT_texture_webp and restores tex.source)
      out_back_png = File.join(dir, "out_back_png.glb")
      Facet.replace_image(
        out_webp,
        out_back_png,
        Facet::Transforms::ReplaceImageOptions.new([
          Facet::Transforms::ImageReplacement.new("LiveryRed", png_128),
        ])
      )
      back_doc = Facet.load(out_back_png)
      (back_doc.root.extensions_used || [] of String).should_not contain("EXT_texture_webp")
      back_tex = back_doc.root.textures.not_nil![0]
      back_tex.source.should eq(0)
      Facet.check(out_back_png, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true

      expect_raises(Facet::ValidationError, /not found/) do
        Facet.replace_image(
          src_glb,
          File.join(dir, "bad.glb"),
          Facet::Transforms::ReplaceImageOptions.new([
            Facet::Transforms::ImageReplacement.new("NoSuchImage", png_128),
          ])
        )
      end
    end
  end
end

describe Facet::Transforms::Lod do
  it "parses ratio and ratio@max_tex tier specifications" do
    tiers = Facet::Transforms::Lod.parse_tiers("0.5@1024, 0.25@512, 0.1")
    tiers.size.should eq(3)
    tiers[0].ratio.should eq(0.5)
    tiers[0].max_texture_size.should eq(1024)
    tiers[1].ratio.should eq(0.25)
    tiers[1].max_texture_size.should eq(512)
    tiers[2].ratio.should eq(0.1)
    tiers[2].max_texture_size.should be_nil

    expect_raises(Facet::ValidationError) { Facet::Transforms::Lod.parse_tiers("") }
    expect_raises(Facet::ValidationError) { Facet::Transforms::Lod.parse_tiers("1.5") }
    expect_raises(Facet::ValidationError) { Facet::Transforms::Lod.parse_tiers("0.5@0") }
  end

  it "generates validated LOD GLBs with mesh simplification and optional texture downscaling" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "ship.glb")
      File.write(src_glb, make_textured_grid_glb(64, 64))

      lod_dir = File.join(dir, "lods")
      rep = Facet.lod(
        src_glb,
        Facet::Transforms::LodOptions.new(
          tiers: Facet::Transforms::Lod.parse_tiers("0.5,0.25@32"),
          error: 0.05,
          output_dir: lod_dir
        )
      )

      rep.input_triangles.should eq(200_i64)
      rep.tiers.size.should eq(2)

      lod1_path = File.join(lod_dir, "ship_lod1.glb")
      lod2_path = File.join(lod_dir, "ship_lod2.glb")
      File.exists?(lod1_path).should be_true
      File.exists?(lod2_path).should be_true

      (rep.tiers[0].triangles_after < 200_i64).should be_true
      (rep.tiers[1].triangles_after <= rep.tiers[0].triangles_after).should be_true

      insp1 = Facet.inspect(lod1_path)
      insp1.image_summaries[0].width.should eq(64)

      insp2 = Facet.inspect(lod2_path)
      insp2.image_summaries[0].width.should eq(32)

      Facet.check(lod1_path, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
      Facet.check(lod2_path, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end

  it "supports CLI invocations for join --preserve-prefix, replace-image, and lod" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "ship.glb")
      File.write(src_glb, make_textured_grid_glb(64, 64))
      alt_png = File.join(dir, "alt.png")
      File.write(alt_png, make_solid_png(32, 32, 10_u8, 200_u8, 80_u8))

      stdout = IO::Memory.new
      stderr = IO::Memory.new

      swapped = File.join(dir, "swapped.glb")
      rc1 = Facet::CLI.run(["replace-image", src_glb, "-o", swapped, "--target", "GridAlbedo", "--with", alt_png, "--json"], stdout, stderr)
      rc1.should eq(0)
      stderr.to_s.should be_empty
      JSON.parse(stdout.to_s)["images_replaced"].as_i.should eq(1)

      stdout.clear
      stderr.clear
      lod_out = File.join(dir, "cli_lods")
      rc2 = Facet::CLI.run(["lod", src_glb, "-o", lod_out, "--tiers", "0.5@32", "--error", "0.05", "--json"], stdout, stderr)
      rc2.should eq(0)
      stderr.to_s.should be_empty
      lod_json = JSON.parse(stdout.to_s)
      lod_json["tiers"].as_a.size.should eq(1)
      File.exists?(File.join(lod_out, "ship_lod1.glb")).should be_true

      stdout.clear
      stderr.clear
      joined = File.join(dir, "joined.glb")
      rc3 = Facet::CLI.run(["join", src_glb, "-o", joined, "--preserve-prefix", "Variant_", "--json"], stdout, stderr)
      rc3.should eq(0)
      stderr.to_s.should be_empty
    end
  end

  it "deep-clones Documents, inspects external_dependencies, and generates simplified LODs from unquantized Document state" do
    FacetFixtures.with_temp_dir do |dir|
      # 1. External dependencies helper on .gltf (ignores data URIs)
      bin_path = File.join(dir, "mesh.bin")
      File.write(bin_path, "dummy-bin")
      png_path = File.join(dir, "albedo.png")
      File.write(png_path, make_solid_png(16, 16))
      gltf_path = File.join(dir, "scene.gltf")
      File.write(gltf_path, {
        "asset"   => {"version" => "2.0"},
        "buffers" => [
          {"uri" => "mesh.bin", "byteLength" => 9},
          {"uri" => "data:application/octet-stream;base64,AAAA", "byteLength" => 3},
        ],
        "images" => [
          {"uri" => "albedo.png"},
          {"uri" => "data:image/png;base64,iVBORw0KGgo="},
        ],
      }.to_json)

      deps = Facet.external_dependencies(gltf_path)
      deps.should eq([File.expand_path(bin_path), File.expand_path(png_path)].sort!)

      # 2. Document#deep_clone isolation + Optimize.apply + Lod.generate(doc) with quantize & compress
      src_glb = File.join(dir, "ship.glb")
      File.write(src_glb, make_textured_grid_glb(64, 64))

      base_doc = Facet.load(src_glb, strict: true)
      cloned = base_doc.deep_clone
      cloned.root.nodes.not_nil![0].name = "MutatedNode"
      base_doc.root.nodes.not_nil![0].name.should eq("GridShip")

      prep_opts = Facet::Transforms::OptimizeOptions.new(
        weld: true,
        reorder: true,
        resize_renormalize_normals: false,
        quantize: false,
        compress: false,
        jobs: 1
      )
      Facet::Transforms::Optimize.apply(base_doc, prep_opts)

      lod_dir = File.join(dir, "doc_lods")
      lod_rep = Facet::Transforms::Lod.generate(
        base_doc,
        stem: "ship",
        ext: ".glb",
        options: Facet::Transforms::LodOptions.new(
          tiers: Facet::Transforms::Lod.parse_tiers("0.5@32"),
          error: 0.05,
          weld: false,
          max_texture_size: 16,
          renormalize_normals: false,
          quantize: true,
          compress: true,
          output_dir: lod_dir,
          jobs: 1
        )
      )

      lod_rep.tiers.size.should eq(1)
      (lod_rep.tiers[0].triangles_after < lod_rep.input_triangles).should be_true
      lod1_path = File.join(lod_dir, "ship_lod1.glb")
      File.exists?(lod1_path).should be_true
      insp1 = Facet.inspect(lod1_path)
      insp1.extensions_required.should contain("EXT_meshopt_compression")
      insp1.image_summaries[0].width.should eq(16)
      Facet.check(lod1_path, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true

      # Verify Optimize.apply with quantize/compress works independently on cloned doc
      comp_doc = base_doc.deep_clone
      comp_rep = Facet::Transforms::Optimize.apply(
        comp_doc,
        Facet::Transforms::OptimizeOptions.new(
          resize_max_size: 32,
          resize_renormalize_normals: false,
          quantize: true,
          compress: true,
          jobs: 1
        )
      )
      comp_rep.compress.should_not be_nil
      comp_rep.resize.not_nil!.images[0].new_width.should eq(32)
    end
  end

  it "regenerates existing TANGENT attributes when Lod runs with tangents: true" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "ship.glb")
      File.write(src_glb, make_textured_grid_glb(64, 64))

      doc = Facet.load(src_glb, strict: true)
      prim_before = doc.root.meshes.not_nil![0].primitives[0]
      v_cnt = doc.root.accessors.not_nil![prim_before.attributes["POSITION"]].count
      norm_bytes = Bytes.new(v_cnt * 12)
      v_cnt.times do |vi|
        IO::ByteFormat::LittleEndian.encode(0.0_f32, norm_bytes[vi * 12, 4])
        IO::ByteFormat::LittleEndian.encode(0.0_f32, norm_bytes[vi * 12 + 4, 4])
        IO::ByteFormat::LittleEndian.encode(1.0_f32, norm_bytes[vi * 12 + 8, 4])
      end
      prim_before.attributes["NORMAL"] = doc.append_accessor(norm_bytes, Facet::AccessorView::FLOAT, v_cnt, "VEC3")

      Facet::Transforms::Tangents.apply(doc, Facet::Transforms::TangentsOptions.new(all: true))
      prim_before.attributes.has_key?("TANGENT").should be_true

      # Replace existing TANGENT with sentinel [9.0, 0, 0, 1] to verify overwrite
      tan_idx = prim_before.attributes["TANGENT"]
      cnt = doc.root.accessors.not_nil![tan_idx].count
      sentinel = Bytes.new(cnt * 16)
      cnt.times do |i|
        IO::ByteFormat::LittleEndian.encode(9.0_f32, sentinel[i * 16, 4])
        IO::ByteFormat::LittleEndian.encode(1.0_f32, sentinel[i * 16 + 12, 4])
      end
      prim_before.attributes["TANGENT"] = doc.append_accessor(sentinel, Facet::AccessorView::FLOAT, cnt, "VEC4")

      # Give material a normal_texture so Tangents.apply runs on LOD
      norm_tex_mat = doc.root.materials.not_nil![0]
      norm_tex_mat.normal_texture = Facet::Schema::NormalTextureInfo.new(index: 0)

      lod_dir = File.join(dir, "lods_tan")
      Facet::Transforms::Lod.generate(
        doc,
        stem: "ship",
        ext: ".glb",
        options: Facet::Transforms::LodOptions.new(
          tiers: Facet::Transforms::Lod.parse_tiers("0.5@32"),
          tangents: true,
          output_dir: lod_dir,
          jobs: 1
        )
      )

      lod_doc = Facet.load(File.join(lod_dir, "ship_lod1.glb"), strict: true)
      lod_tan_idx = lod_doc.root.meshes.not_nil![0].primitives[0].attributes["TANGENT"]
      tv = lod_doc.accessor_view(lod_tan_idx).not_nil!
      tv.read_vec4(0).x.should be < 2.0
    end
  end
end
