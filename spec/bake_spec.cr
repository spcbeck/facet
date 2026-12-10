require "./spec_helper"

private def build_bake_glb(
  dir : String,
  filename : String,
  positions : Array({Float32, Float32, Float32}),
  normals : Array({Float32, Float32, Float32}),
  uvs : Array({Float32, Float32}),
  primitives : Array({indices: Array(UInt16), material: Int32?}),
  materials : Array(Facet::Schema::Material) = [] of Facet::Schema::Material,
  images : Array({name: String, bytes: Bytes, mime: String}) = [] of {name: String, bytes: Bytes, mime: String},
  textures : Array(Int32) = [] of Int32,
  nodes : Array(Facet::Schema::Node)? = nil,
  meshes : Array(Facet::Schema::Mesh)? = nil,
) : String
  bin = IO::Memory.new

  positions.each do |(x, y, z)|
    bin.write_bytes(x, IO::ByteFormat::LittleEndian)
    bin.write_bytes(y, IO::ByteFormat::LittleEndian)
    bin.write_bytes(z, IO::ByteFormat::LittleEndian)
  end
  pos_len = positions.size * 12

  norm_off = bin.pos.to_i32
  normals.each do |(x, y, z)|
    bin.write_bytes(x, IO::ByteFormat::LittleEndian)
    bin.write_bytes(y, IO::ByteFormat::LittleEndian)
    bin.write_bytes(z, IO::ByteFormat::LittleEndian)
  end
  norm_len = normals.size * 12

  uv_off = bin.pos.to_i32
  uvs.each do |(u, v)|
    bin.write_bytes(u, IO::ByteFormat::LittleEndian)
    bin.write_bytes(v, IO::ByteFormat::LittleEndian)
  end
  uv_len = uvs.size * 8

  views = [
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: pos_len, target: 34962),
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: norm_off, byte_length: norm_len, target: 34962),
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: uv_off, byte_length: uv_len, target: 34962),
  ]

  min_p = [
    positions.min_of(&.[0]).to_f64,
    positions.min_of(&.[1]).to_f64,
    positions.min_of(&.[2]).to_f64,
  ]
  max_p = [
    positions.max_of(&.[0]).to_f64,
    positions.max_of(&.[1]).to_f64,
    positions.max_of(&.[2]).to_f64,
  ]

  accessors = [
    Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: positions.size, type: "VEC3", min: min_p, max: max_p),
    Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: normals.size, type: "VEC3"),
    Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: uvs.size, type: "VEC2"),
  ]

  schema_prims = [] of Facet::Schema::Primitive
  primitives.each do |p|
    while (bin.pos % 4) != 0
      bin.write_byte(0_u8)
    end
    idx_off = bin.pos.to_i32
    p[:indices].each { |vi| bin.write_bytes(vi, IO::ByteFormat::LittleEndian) }
    idx_len = p[:indices].size * 2

    bv_idx = views.size
    views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: idx_len, target: 34963)
    acc_idx = accessors.size
    accessors << Facet::Schema::Accessor.new(buffer_view: bv_idx, component_type: 5123, count: p[:indices].size, type: "SCALAR")

    schema_prims << Facet::Schema::Primitive.new(
      attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2},
      indices: acc_idx,
      material: p[:material]
    )
  end

  schema_images = [] of Facet::Schema::Image
  images.each do |img|
    while (bin.pos % 4) != 0
      bin.write_byte(0_u8)
    end
    img_off = bin.pos.to_i32
    bin.write(img[:bytes])
    bv_idx = views.size
    views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: img_off, byte_length: img[:bytes].size)
    schema_images << Facet::Schema::Image.new(name: img[:name], mime_type: img[:mime], buffer_view: bv_idx)
  end

  while (bin.pos % 4) != 0
    bin.write_byte(0_u8)
  end
  bin_bytes = bin.to_slice

  schema_textures = textures.map { |src_idx| Facet::Schema::Texture.new(source: src_idx) }
  built_meshes = meshes || [Facet::Schema::Mesh.new(name: "BakeMesh", primitives: schema_prims)]
  built_nodes = nodes || [Facet::Schema::Node.new(name: "Root", mesh: 0)]
  scene_nodes = (0...built_nodes.size).to_a

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: scene_nodes)],
    nodes: built_nodes,
    meshes: built_meshes,
    materials: materials.empty? ? nil : materials,
    textures: schema_textures.empty? ? nil : schema_textures,
    images: schema_images.empty? ? nil : schema_images,
    accessors: accessors,
    buffer_views: views,
    buffers: [Facet::Schema::Buffer.new(byte_length: bin_bytes.size)]
  )

  doc = Facet::Document.new(root: root, buffers: [bin_bytes.as(Bytes?)])
  out_path = File.join(dir, filename)
  Facet::Packer.save_document(doc, out_path)
  out_path
end

private def build_closed_box_glb(dir : String, filename : String, sx : Float32, sy : Float32, sz : Float32) : String
  hx = sx * 0.5_f32
  hy = sy * 0.5_f32
  hz = sz * 0.5_f32

  # 6 distinct faces packed into a 3x2 UV grid so every face has unique non-overlapping UVs
  faces = [
    # Front (+Z) -> tile (0, 0)
    {
      [{-hx, -hy, hz}, {hx, -hy, hz}, {hx, hy, hz}, {-hx, hy, hz}],
      {0.0_f32, 0.0_f32, 1.0_f32},
      0, 0,
    },
    # Back (-Z) -> tile (1, 0)
    {
      [{hx, -hy, -hz}, {-hx, -hy, -hz}, {-hx, hy, -hz}, {hx, hy, -hz}],
      {0.0_f32, 0.0_f32, -1.0_f32},
      1, 0,
    },
    # Right (+X) -> tile (2, 0)
    {
      [{hx, -hy, hz}, {hx, -hy, -hz}, {hx, hy, -hz}, {hx, hy, hz}],
      {1.0_f32, 0.0_f32, 0.0_f32},
      2, 0,
    },
    # Left (-X) -> tile (0, 1)
    {
      [{-hx, -hy, -hz}, {-hx, -hy, hz}, {-hx, hy, hz}, {-hx, hy, -hz}],
      {-1.0_f32, 0.0_f32, 0.0_f32},
      0, 1,
    },
    # Top (+Y) -> tile (1, 1)
    {
      [{-hx, hy, hz}, {hx, hy, hz}, {hx, hy, -hz}, {-hx, hy, -hz}],
      {0.0_f32, 1.0_f32, 0.0_f32},
      1, 1,
    },
    # Bottom (-Y) -> tile (2, 1)
    {
      [{-hx, -hy, -hz}, {hx, -hy, -hz}, {hx, -hy, hz}, {-hx, -hy, hz}],
      {0.0_f32, -1.0_f32, 0.0_f32},
      2, 1,
    },
  ]

  positions = [] of {Float32, Float32, Float32}
  normals = [] of {Float32, Float32, Float32}
  uvs = [] of {Float32, Float32}
  indices = [] of UInt16

  faces.each_with_index do |(pts, n, gx, gy), fi|
    base = (fi * 4).to_u16
    pts.each do |pt|
      positions << pt
      normals << n
    end
    u0 = gx.to_f32 / 3.0_f32 + 0.02_f32
    u1 = (gx + 1).to_f32 / 3.0_f32 - 0.02_f32
    v0 = gy.to_f32 / 2.0_f32 + 0.02_f32
    v1 = (gy + 1).to_f32 / 2.0_f32 - 0.02_f32
    uvs << {u0, v1} << {u1, v1} << {u1, v0} << {u0, v0}
    indices << base << (base + 1) << (base + 2) << base << (base + 2) << (base + 3)
  end

  mat = Facet::Schema::Material.new(
    name: "BoxMat",
    pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
      metallic_factor: 0.25,
      roughness_factor: 0.65
    )
  )
  build_bake_glb(dir, filename, positions, normals, uvs, [{indices: indices, material: 0}], materials: [mat])
end

private def build_l_bracket_glb(dir : String, filename : String = "l_bracket.glb") : String
  # Concave 90-degree L-bracket:
  # Floor in XZ plane: x in [0, 1], z in [0, 1], y = 0, normal +Y -> UV in [0.05, 0.45] x [0.05, 0.95]
  # Wall in YZ plane: x = 0, y in [0, 1], z in [0, 1], normal +X -> UV in [0.55, 0.95] x [0.05, 0.95]
  positions = [
    # Floor (0..3)
    {0.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 1.0_f32},
    {0.0_f32, 0.0_f32, 1.0_f32},
    # Wall (4..7)
    {0.0_f32, 0.0_f32, 0.0_f32},
    {0.0_f32, 0.0_f32, 1.0_f32},
    {0.0_f32, 1.0_f32, 1.0_f32},
    {0.0_f32, 1.0_f32, 0.0_f32},
  ]
  normals = [
    {0.0_f32, 1.0_f32, 0.0_f32},
    {0.0_f32, 1.0_f32, 0.0_f32},
    {0.0_f32, 1.0_f32, 0.0_f32},
    {0.0_f32, 1.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 0.0_f32},
  ]
  uvs = [
    # Floor: u=0.05 is the corner x=0, u=0.45 is the exposed edge x=1
    {0.05_f32, 0.05_f32},
    {0.45_f32, 0.05_f32},
    {0.45_f32, 0.95_f32},
    {0.05_f32, 0.95_f32},
    # Wall: v=0.05 is the corner y=0, v=0.95 is the exposed top y=1
    {0.55_f32, 0.05_f32},
    {0.95_f32, 0.05_f32},
    {0.95_f32, 0.95_f32},
    {0.55_f32, 0.95_f32},
  ]
  indices = [
    0_u16, 2_u16, 1_u16, 0_u16, 3_u16, 2_u16,
    4_u16, 6_u16, 5_u16, 4_u16, 7_u16, 6_u16,
  ]
  mat = Facet::Schema::Material.new(
    name: "BracketMat",
    pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
      roughness_factor: 0.5,
      metallic_factor: 0.1
    )
  )
  build_bake_glb(dir, filename, positions, normals, uvs, [{indices: indices, material: 0}], materials: [mat])
end

private def decode_png_luma(path : String, x : Int32, y : Int32) : {UInt8, UInt8, UInt8, UInt8}
  bytes = File.open(path, "rb", &.getb_to_end)
  dec = Facet::NativeImage.decode_rgba(bytes).not_nil!
  off = (y * dec.width + x) * 4
  {dec.pixels[off], dec.pixels[off + 1], dec.pixels[off + 2], dec.pixels[off + 3]}
end

describe Facet::Transforms::Bake do
  it "intersects triangles accurately in the CPU BVH including axis-aligned zero-component rays" do
    tris = [
      Facet::Transforms::Bake::RayTri.new(
        Facet::Math::Vec3.new(0.0, 0.0, 0.0),
        Facet::Math::Vec3.new(1.0, 0.0, 0.0),
        Facet::Math::Vec3.new(0.0, 1.0, 0.0),
        0
      ),
      Facet::Transforms::Bake::RayTri.new(
        Facet::Math::Vec3.new(0.0, 0.0, 2.0),
        Facet::Math::Vec3.new(1.0, 0.0, 0.0),
        Facet::Math::Vec3.new(0.0, 1.0, 0.0),
        1
      ),
    ]
    bvh = Facet::Transforms::Bake::BVH.new(tris)

    orig = Facet::Math::Vec3.new(0.2, 0.2, -1.0)
    dir = Facet::Math::Vec3.new(0.0, 0.0, 1.0)

    bvh.any_hit?(orig, dir, 0.01, 5.0).should be_true
    hit = bvh.closest_hit(orig, dir, 0.01, 5.0).not_nil!
    hit.tri_id.should eq(0)
    hit.t.should be_close(1.0, 1e-6)

    # Ignoring tri 0 finds tri 1 at t = 3.0
    hit2 = bvh.closest_hit(orig, dir, 0.01, 5.0, ignore_tri_id: 0).not_nil!
    hit2.tri_id.should eq(1)
    hit2.t.should be_close(3.0, 1e-6)

    # Distance clamp misses both
    bvh.any_hit?(orig, dir, 0.01, 0.5).should be_false
  end

  it "conservatively rasterizes sub-pixel UV slivers and dilates zero-value island pixels outward" do
    # Thin UV sliver 0.15px wide across a 32x32 map (falls between pixel centers!)
    sliver = Facet::Transforms::Bake::BakeTriangle.new(
      tri_id: 0,
      p0: Facet::Math::Vec3.new(0.0, 0.0, 0.0),
      p1: Facet::Math::Vec3.new(1.0, 0.0, 0.0),
      p2: Facet::Math::Vec3.new(0.0, 1.0, 0.0),
      geo_normal: Facet::Math::Vec3.new(0.0, 0.0, 1.0),
      n0: Facet::Math::Vec3.new(0.0, 0.0, 1.0),
      n1: Facet::Math::Vec3.new(0.0, 0.0, 1.0),
      n2: Facet::Math::Vec3.new(0.0, 0.0, 1.0),
      tangent: Facet::Math::Vec3.new(1.0, 0.0, 0.0),
      bitangent_up: Facet::Math::Vec3.new(0.0, 1.0, 0.0),
      u0: Facet::Math::Vec2.new(0.250, 0.25),
      u1: Facet::Math::Vec2.new(0.254, 0.25),
      u2: Facet::Math::Vec2.new(0.252, 0.75),
      c0: 0.5, c1: 0.5, c2: 0.5,
      material_index: 0,
      material_group: 0
    )

    gbuf, covered = Facet::Transforms::Bake::UvRasterizer.rasterize([sliver], 32, 32)
    covered.should be > 0_i64

    # Fill white background, then write 0 (pure black occluded AO) on all covered sliver pixels
    rgba = Bytes.new(32 * 32 * 4, 255_u8)
    gbuf.each_with_index do |ge, i|
      next if ge.cov == Facet::Transforms::Bake::UvRasterizer::COV_EMPTY
      b0 = ge.b0
      b1 = ge.b1
      b2 = ge.b2
      (b0 + b1 + b2).should be_close(1.0_f32, 1e-4_f32)
      b0.should be >= 0.0_f32
      b1.should be >= 0.0_f32
      b2.should be >= 0.0_f32

      off = i * 4
      rgba[off] = 0_u8
      rgba[off + 1] = 0_u8
      rgba[off + 2] = 0_u8
      rgba[off + 3] = 255_u8
    end

    dilated = Facet::Transforms::Bake::UvRasterizer.dilate_with_mask(rgba, gbuf, 32, 32, 2)
    dilated.should be > 0_i64
    # A neighbor pixel next to the covered sliver should have dilated to 0 (not stayed 255!)
    sliver_px = (16 * 32 + 8)
    gbuf[sliver_px].cov.should_not eq(Facet::Transforms::Bake::UvRasterizer::COV_EMPTY)
    rgba[(16 * 32 + 7) * 4].should eq(0_u8)
    rgba[(16 * 32 + 2) * 4].should eq(255_u8)
  end

  it "bakes deterministic self-AO, concave/convex curvature, and tangent bent normals" do
    FacetFixtures.with_temp_dir do |dir|
      in_glb = build_l_bracket_glb(dir)
      out_a = File.join(dir, "maps_a")
      out_b = File.join(dir, "maps_b")

      opts = Facet::Transforms::BakeOptions.new(
        maps: ["ao", "curvature", "bent_normal"],
        size: 64,
        samples: 24,
        bleed: 4,
        distance: 1.5
      )
      rep_a = Facet.bake(in_glb, out_a, opts)
      rep_b = Facet.bake(in_glb, out_b, opts)
      rep_b.outputs.size.should eq(3)

      rep_a.outputs.size.should eq(3)
      rep_a.texels_covered.should be > 0_i64
      rep_a.texels_bleed.should be > 0_i64

      ao_a = File.join(out_a, "l_bracket_ao.png")
      ao_b = File.join(out_b, "l_bracket_ao.png")
      curv_a = File.join(out_a, "l_bracket_curvature.png")
      bent_a = File.join(out_a, "l_bracket_bent_normal.png")

      # Determinism check across runs
      File.read(ao_a).should eq(File.read(ao_b))

      # Corner near u=0.07 (x=4..5 on 64x64) is strongly occluded vs exposed edge u=0.43 (x=27)
      corner_ao = decode_png_luma(ao_a, 5, 32)[0]
      exposed_ao = decode_png_luma(ao_a, 27, 32)[0]
      corner_ao.should be < exposed_ao
      corner_ao.should be < 185_u8
      exposed_ao.should be > 215_u8

      # Concave corner curvature < 115, outer edge closer to neutral 128
      corner_curv = decode_png_luma(curv_a, 5, 32)[0]
      exposed_curv = decode_png_luma(curv_a, 27, 32)[0]
      corner_curv.should be < 115_u8
      exposed_curv.should be > corner_curv

      # Bent normal near wall (-X blocked -> tilts toward +X/+Z in tangent space)
      bn_r, _bn_g, bn_b, _bn_a = decode_png_luma(bent_a, 6, 32)
      bn_r.should be > 135_u8
      bn_b.should be > 160_u8

      # Convex closed box curvature should be >= 128 on corners
      box_glb = build_closed_box_glb(dir, "cube.glb", 1.0_f32, 1.0_f32, 1.0_f32)
      box_dir = File.join(dir, "box_maps")
      Facet.bake(box_glb, box_dir, Facet::Transforms::BakeOptions.new(maps: ["curvature"], size: 48, bleed: 2))
      box_curv_dec = Facet::NativeImage.decode_rgba(File.open(File.join(box_dir, "cube_curvature.png"), "rb", &.getb_to_end)).not_nil!
      max_box_curv = (0...(48 * 48)).max_of { |i| box_curv_dec.pixels[i * 4] }
      max_box_curv.should be > 155_u8
    end
  end

  it "bakes thickness via inverted-normal raycast distinguishing thin vs thick geometry" do
    FacetFixtures.with_temp_dir do |dir|
      thin_glb = build_closed_box_glb(dir, "thin.glb", 2.0_f32, 2.0_f32, 0.16_f32)
      thick_glb = build_closed_box_glb(dir, "thick.glb", 2.0_f32, 2.0_f32, 1.6_f32)

      thin_dir = File.join(dir, "thin_maps")
      thick_dir = File.join(dir, "thick_maps")
      opts = Facet::Transforms::BakeOptions.new(maps: ["thickness"], size: 48, samples: 16, distance: 2.0, bleed: 2)

      Facet.bake(thin_glb, thin_dir, opts)
      Facet.bake(thick_glb, thick_dir, opts)

      # Center of front (+Z) face is in tile (0, 0) -> u in [0, 1/3], v in [0, 1/2] => pixel (8, 12)
      thin_val = decode_png_luma(File.join(thin_dir, "thin_thickness.png"), 8, 12)[0]
      thick_val = decode_png_luma(File.join(thick_dir, "thick_thickness.png"), 8, 12)[0]
      thin_val.should be < 90_u8
      thick_val.should be > 150_u8
      thin_val.should be < thick_val
    end
  end

  it "embeds AO or packed ORM into GLB/WebP, merges existing metallicRoughnessTexture, and passes deep check" do
    FacetFixtures.with_temp_dir do |dir|
      # 1. Embed ORM onto untextured L-bracket (WebP)
      l_glb = build_l_bracket_glb(dir)
      out_webp_glb = File.join(dir, "l_baked_orm.glb")

      opts = Facet::Transforms::BakeOptions.new(
        maps: ["ao", "curvature"],
        size: 32,
        samples: 12,
        bleed: 2,
        format: "webp",
        lossless: true,
        pack_orm: true
      )
      rep = Facet.bake(l_glb, out_webp_glb, opts)
      rep.outputs.any? { |o| o.map == "orm" && o.embedded? && o.mime_type == "image/webp" }.should be_true
      File.file?(File.join(dir, "l_baked_orm_curvature.webp")).should be_true

      chk = Facet.check(out_webp_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true))
      chk.passed?.should be_true

      doc = Facet.load(out_webp_glb)
      mat = doc.root.materials.not_nil![0]
      mat.occlusion_texture.should_not be_nil
      mr_tex = mat.pbr_metallic_roughness.not_nil!.metallic_roughness_texture.not_nil!
      mr_tex.index.should eq(mat.occlusion_texture.not_nil!.index)
      doc.root.extensions_used.not_nil!.should contain("EXT_texture_webp")

      # Decode embedded ORM and verify R=AO varies while G=128 (roughness 0.5) and B=26 (metallic 0.1)
      img_bytes = doc.image_bytes(0).not_nil!
      orm_dec = Facet::NativeImage.decode_rgba(img_bytes).not_nil!
      # Pixel (2, 16) is near concave corner on floor
      off = (16 * 32 + 2) * 4
      orm_dec.pixels[off].should be < 200_u8
      orm_dec.pixels[off + 1].should eq(128_u8)
      orm_dec.pixels[off + 2].should eq(26_u8)

      # 2. Merge AO into an existing metallicRoughnessTexture (G=100, B=210)
      mr_buf = Bytes.new(16 * 16 * 4)
      (16 * 16).times do |i|
        o = i * 4
        mr_buf[o] = 255_u8
        mr_buf[o + 1] = 100_u8
        mr_buf[o + 2] = 210_u8
        mr_buf[o + 3] = 255_u8
      end
      mr_png = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(mr_buf, 16, 16))
      mr_mat = Facet::Schema::Material.new(
        name: "ExistingMR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          metallic_roughness_texture: Facet::Schema::TextureInfo.new(index: 0),
          metallic_factor: 1.0,
          roughness_factor: 1.0
        )
      )
      existing_glb = build_bake_glb(
        dir,
        "with_mr.glb",
        [
          {0.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 1.0_f32}, {0.0_f32, 0.0_f32, 1.0_f32},
          {0.0_f32, 0.0_f32, 0.0_f32}, {0.0_f32, 0.0_f32, 1.0_f32}, {0.0_f32, 1.0_f32, 1.0_f32}, {0.0_f32, 1.0_f32, 0.0_f32},
        ],
        [
          {0.0_f32, 1.0_f32, 0.0_f32}, {0.0_f32, 1.0_f32, 0.0_f32}, {0.0_f32, 1.0_f32, 0.0_f32}, {0.0_f32, 1.0_f32, 0.0_f32},
          {1.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32},
        ],
        [
          {0.05_f32, 0.05_f32}, {0.45_f32, 0.05_f32}, {0.45_f32, 0.95_f32}, {0.05_f32, 0.95_f32},
          {0.55_f32, 0.05_f32}, {0.95_f32, 0.05_f32}, {0.95_f32, 0.95_f32}, {0.55_f32, 0.95_f32},
        ],
        [{indices: [0_u16, 2_u16, 1_u16, 0_u16, 3_u16, 2_u16, 4_u16, 5_u16, 6_u16, 4_u16, 6_u16, 7_u16], material: 0}],
        materials: [mr_mat],
        images: [{name: "old_mr", bytes: mr_png, mime: "image/png"}],
        textures: [0]
      )

      merged_glb = File.join(dir, "merged_mr.glb")
      Facet.bake(existing_glb, merged_glb, Facet::Transforms::BakeOptions.new(maps: ["ao"], size: 32, samples: 12, pack_orm: true))

      Facet.check(merged_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
      merged_doc = Facet.load(merged_glb)
      merged_doc.root.images.not_nil!.size.should eq(1) # Old MR texture pruned cleanly
      m_dec = Facet::NativeImage.decode_rgba(merged_doc.image_bytes(0).not_nil!).not_nil!
      m_dec.pixels[off].should be < 200_u8
      m_dec.pixels[off + 1].should eq(100_u8)
      m_dec.pixels[off + 2].should eq(210_u8)
    end
  end

  it "exposes facet bake CLI with JSON report, --no-embed external linking, multi-material split, and validation" do
    FacetFixtures.with_temp_dir do |dir|
      # Overlapping multi-material GLB (two mats both occupying [0, 1] UV space)
      mats = [
        Facet::Schema::Material.new(name: "MatA"),
        Facet::Schema::Material.new(name: "MatB"),
      ]
      multi_glb = build_bake_glb(
        dir,
        "multi.glb",
        [
          {0.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32, 0.0_f32}, {0.0_f32, 1.0_f32, 0.0_f32},
        ],
        [
          {0.0_f32, 0.0_f32, 1.0_f32}, {0.0_f32, 0.0_f32, 1.0_f32}, {0.0_f32, 0.0_f32, 1.0_f32}, {0.0_f32, 0.0_f32, 1.0_f32},
        ],
        [
          {0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32}, {0.0_f32, 1.0_f32},
        ],
        [
          {indices: [0_u16, 1_u16, 2_u16], material: 0},
          {indices: [0_u16, 2_u16, 3_u16], material: 1},
        ],
        materials: mats
      )

      ext_out_glb = File.join(dir, "multi_ext.glb")
      maps_dir = File.join(dir, "ext_maps")
      stdout = IO::Memory.new
      stderr = IO::Memory.new

      code = Facet::CLI.run([
        "bake", multi_glb,
        "-o", ext_out_glb,
        "--maps", "ao,bent_normal",
        "--size", "32",
        "--samples", "8",
        "--bleed", "2",
        "--no-embed",
        "--maps-dir", maps_dir,
        "--json",
      ], stdout, stderr)
      code.should eq(0)

      rep = Facet::Transforms::BakeReport.from_json(stdout.to_s)
      rep.outputs.size.should eq(4) # MatA ao/bent_normal + MatB ao/bent_normal
      rep.outputs.all? { |o| !o.embedded? && o.path && File.file?(o.path.not_nil!) }.should be_true

      ext_doc = Facet.load(ext_out_glb, strict: true)
      ext_doc.root.materials.not_nil![0].occlusion_texture.should_not be_nil
      ext_doc.root.materials.not_nil![1].occlusion_texture.should_not be_nil
      ext_doc.root.images.not_nil![0].uri.not_nil!.should start_with("ext_maps/")
      Facet.check(ext_out_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true

      # Help text & invalid arguments
      help_out = IO::Memory.new
      help_err = IO::Memory.new
      Facet::CLI.run(["bake", "--help"], help_out, help_err).should eq(0)
      help_out.to_s.should contain("--pack-orm")

      bad_out = IO::Memory.new
      bad_err = IO::Memory.new
      Facet::CLI.run(["bake", multi_glb, "-o", File.join(dir, "x"), "--maps", "bogus"], bad_out, bad_err).should eq(1)

      # Standalone ORM pack with explicit --roughness and --metallic + --in-place GLB + world bent_normal
      r_png = File.join(dir, "rough.png")
      m_png = File.join(dir, "metal.png")
      r_buf = Bytes.new(16 * 16 * 4)
      m_buf = Bytes.new(16 * 16 * 4)
      (16 * 16).times do |i|
        o = i * 4
        r_buf[o] = 180_u8; r_buf[o + 1] = 180_u8; r_buf[o + 2] = 180_u8; r_buf[o + 3] = 255_u8
        m_buf[o] = 50_u8; m_buf[o + 1] = 50_u8; m_buf[o + 2] = 50_u8; m_buf[o + 3] = 255_u8
      end
      File.write(r_png, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(r_buf, 16, 16)))
      File.write(m_png, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(m_buf, 16, 16)))

      ext_orm_dir = File.join(dir, "orm_ext")
      l_glb = build_l_bracket_glb(dir, "inplace_l.glb")
      Facet::CLI.run([
        "bake", l_glb, "-o", ext_orm_dir,
        "--maps", "ao,bent_normal", "--normal-space", "world",
        "--pack-orm", "--roughness", r_png, "--metallic", m_png,
        "--size", "32", "--samples", "8", "--bleed", "2",
      ], stdout, stderr).should eq(0)

      orm_pix = decode_png_luma(File.join(ext_orm_dir, "inplace_l_orm.png"), 10, 16)
      orm_pix[1].should eq(180_u8)
      orm_pix[2].should eq(50_u8)

      # --in-place embeds directly into input GLB
      Facet::CLI.run(["bake", l_glb, "--in-place", "--size", "32", "--samples", "8"], stdout, stderr).should eq(0)
      Facet.load(l_glb).root.materials.not_nil![0].occlusion_texture.should_not be_nil
      Facet.check(l_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end
end
