require "./spec_helper"

describe Facet::Checker do
  it "parses count and byte size suffixes" do
    Facet::Checker.parse_count("500").should eq(500_i64)
    Facet::Checker.parse_count("50k").should eq(50_000_i64)
    Facet::Checker.parse_count("1.5m").should eq(1_500_000_i64)

    Facet::Checker.parse_bytes("1024").should eq(1024_i64)
    Facet::Checker.parse_bytes("500KB").should eq(512_000_i64)
    Facet::Checker.parse_bytes("5MB").should eq(5_242_880_i64)
    Facet::Checker.parse_bytes("2MiB").should eq(2_097_152_i64)
  end

  it "passes valid GLB within budgets and fails when budgets are exceeded" do
    FacetFixtures.with_temp_dir do |dir|
      glb_path = File.join(dir, "model.glb")
      File.write(glb_path, FacetFixtures.make_sample_glb(300, 200))

      Facet::Checker.check(glb_path).passed?.should be_true

      # Non-POT check fails for 300x200
      pow2_res = Facet::Checker.check(glb_path, Facet::Checker::CheckConfig.new(require_pow2: true))
      pow2_res.passed?.should be_false
      pow2_res.issues.any? { |i| i.code == "BUDGET_REQUIRE_POW2" }.should be_true

      # Max texture size check fails for 300 > 256
      tex_res = Facet::Checker.check(glb_path, Facet::Checker::CheckConfig.new(max_texture_size: 256))
      tex_res.passed?.should be_false
      tex_res.issues.any? { |i| i.code == "BUDGET_MAX_TEXTURE_SIZE" }.should be_true

      # Max triangles budget fails when max_triangles: 0
      tri_res = Facet::Checker.check(glb_path, Facet::Checker::CheckConfig.new(max_triangles: 0_i64))
      tri_res.passed?.should be_false
      tri_res.issues.any? { |i| i.code == "BUDGET_MAX_TRIANGLES" }.should be_true

      # Max draw calls fails when max_draw_calls: 0
      dc_res = Facet::Checker.check(glb_path, Facet::Checker::CheckConfig.new(max_draw_calls: 0))
      dc_res.passed?.should be_false
      dc_res.issues.any? { |i| i.code == "BUDGET_MAX_DRAW_CALLS" }.should be_true

      # Max file size fails when max_file_size: 100
      size_res = Facet::Checker.check(glb_path, Facet::Checker::CheckConfig.new(max_file_size: 100_i64))
      size_res.passed?.should be_false
      size_res.issues.any? { |i| i.code == "BUDGET_MAX_FILE_SIZE" }.should be_true
    end
  end

  it "detects structural errors: out-of-bounds refs, node cycles, missing extensionsUsed, missing resources" do
    # Node cycle + out-of-bounds mesh + missing extensionsUsed + bad asset version
    root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "1.0"),
      extensions_used: [] of String,
      extensions_required: ["KHR_draco_mesh_compression"],
      nodes: [
        Facet::Schema::Node.new(children: [1], mesh: 99),
        Facet::Schema::Node.new(children: [0]),
      ],
      images: [
        Facet::Schema::Image.new(buffer_view: 42),
      ]
    )
    doc = Facet::Document.new(root: root)
    res = Facet::Checker.check_document(doc)

    res.passed?.should be_false
    codes = res.issues.map(&.code)
    codes.should contain("ASSET_VERSION")
    codes.should contain("EXTENSIONS_REQUIRED")
    codes.should contain("NODE_REFS")
    codes.should contain("NODE_CYCLE")
    codes.should contain("IMAGE_SOURCE")
  end

  it "detects missing external buffer and image files" do
    FacetFixtures.with_temp_dir do |dir|
      gltf_path = File.join(dir, "broken.gltf")
      root = Facet::Schema::Root.new(
        asset: Facet::Schema::Asset.new(version: "2.0"),
        buffers: [Facet::Schema::Buffer.new(uri: "missing.bin", byte_length: 12)],
        images: [Facet::Schema::Image.new(uri: "missing.png")]
      )
      File.write(gltf_path, root.to_json)

      res = Facet::Checker.check(gltf_path)
      res.passed?.should be_false
      res.issues.count { |i| i.code == "MISSING_RESOURCE" }.should eq(2)
    end
  end

  it "treats warnings as errors only when strict is true" do
    root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "2.0"),
      meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"NORMAL" => 0})])],
      accessors: [Facet::Schema::Accessor.new(component_type: 5126, count: 3, type: "VEC3")]
    )
    doc = Facet::Document.new(root: root)

    non_strict = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(strict: false))
    non_strict.passed?.should be_true
    non_strict.warning_count.should eq(1)

    strict = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(strict: true))
    strict.passed?.should be_false
    strict.warning_count.should eq(1)
  end

  it "passes a clean sample GLB under deep validation" do
    doc = Facet::Document.from_glb(FacetFixtures.make_sample_glb(64, 64))
    res = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true))
    res.passed?.should be_true
    res.error_count.should eq(0)
    res.warning_count.should eq(0)
  end

  it "detects deep binary validation errors (alignment, NaN, min/max mismatch, OOB/restart indices, normals, rotations, unused)" do
    bin = IO::Memory.new
    # 0..35: 3 positions, includes NaN in vertex 2 -> mismatch + non-finite
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      Float32::NAN, 1.0_f32, 0.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # 36..71: 3 normals (one zero normal, one non-unit)
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 0.0_f32, 1.0_f32,
      0.0_f32, 0.0_f32, 1.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # 72..77: 3 UInt16 indices: [0, 99 (OOB), 65535 (restart)]
    [0_u16, 99_u16, 65535_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
    # 78..91: unaligned float (offset 78 % 4 != 0) + extra bytes for min/max mismatch
    bin.write_byte(0_u8)
    bin.write_byte(0_u8)
    [0.0_f32, 5.0_f32, 10.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # 92..103: clean float32 vec3 with wrong min/max
    [0.0_f32, 1.0_f32, 2.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }

    bytes = bin.to_slice
    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0, rotation: [0.0, 0.0, 0.0, 2.0])],
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1}, indices: 2),
        ]),
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 4}),
        ]),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3"),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
        Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: 3, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 3, byte_offset: 2, component_type: 5126, count: 3, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 4, component_type: 5126, count: 3, type: "SCALAR", min: [-9.0], max: [99.0]),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 72, byte_length: 6),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 78, byte_length: 14),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 92, byte_length: 12),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: bytes.size)]
    )

    doc = Facet::Document.new(root: root, buffers: [bytes.as(Bytes?)])
    res = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true))
    res.passed?.should be_false

    codes = res.issues.map(&.code)
    codes.should contain("ACCESSOR_NON_FINITE")
    codes.should contain("NON_UNIT_NORMAL")
    codes.should contain("PRIMITIVE_INDEX_OOB")
    codes.should contain("PRIMITIVE_INDEX_RESTART")
    codes.should contain("ACCESSOR_ALIGNMENT")
    codes.should contain("ACCESSOR_MIN_MAX_MISMATCH")
    codes.should contain("NON_UNIT_ROTATION")
    codes.should contain("UNUSED_OBJECT")
  end

  it "enforces pipeline assertions (min_triangles, require_nodes, require_animations, require_normals, require_uvs, target_length)" do
    doc = Facet::Document.from_glb(FacetFixtures.make_sample_glb(64, 64))
    # Sample GLB: 1 triangle, node "TriangleNode", anim "Slide", has NORMAL & TEXCOORD_0, dimensions [2.0, 2.0, 0.0]

    pass_cfg = Facet::Checker::CheckConfig.new(
      min_triangles: 1_i64,
      require_nodes: ["TriangleNode"],
      require_animations: ["Slide"],
      require_normals: true,
      require_uvs: "all",
      target_length: 2.0,
      length_axis: 0,
      length_tol: 0.1
    )
    Facet::Checker.check_document(doc, config: pass_cfg).passed?.should be_true

    fail_cfg = Facet::Checker::CheckConfig.new(
      min_triangles: 10_i64,
      require_nodes: ["MissingPivot"],
      require_animations: ["LandingGear"],
      target_length: 5.0,
      length_axis: 0,
      length_tol: 0.1
    )
    fail_res = Facet::Checker.check_document(doc, config: fail_cfg)
    fail_res.passed?.should be_false
    fail_codes = fail_res.issues.map(&.code)
    fail_codes.should contain("BUDGET_MIN_TRIANGLES")
    fail_codes.should contain("ASSERT_REQUIRED_NODE")
    fail_codes.should contain("ASSERT_REQUIRED_ANIMATION")
    fail_codes.should contain("ASSERT_TARGET_LENGTH")
  end

  it "distinguishes --require-uvs textured vs all and checks --require-normals" do
    root = Facet::Schema::Root.new(
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          # Textured material, missing TEXCOORD_0 and NORMAL
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 0),
          # Untextured material, missing TEXCOORD_0 and NORMAL
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 1),
        ]),
      ],
      accessors: [Facet::Schema::Accessor.new(component_type: 5126, count: 3, type: "VEC3")],
      materials: [
        Facet::Schema::Material.new(pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0))),
        Facet::Schema::Material.new,
      ],
      textures: [Facet::Schema::Texture.new(source: 0)],
      images: [Facet::Schema::Image.new(uri: "tex.png")]
    )
    doc = Facet::Document.new(root: root)

    tex_res = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(require_uvs: "textured", require_normals: true))
    tex_res.passed?.should be_false
    tex_res.issues.count { |i| i.code == "ASSERT_REQUIRE_UVS" }.should eq(1)
    tex_res.issues.count { |i| i.code == "ASSERT_REQUIRE_NORMALS" }.should eq(2)

    all_res = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(require_uvs: "all"))
    all_res.passed?.should be_false
    all_res.issues.count { |i| i.code == "ASSERT_REQUIRE_UVS" }.should eq(2)
  end

  it "fails when check_animation_overlaps is true and clips overlap" do
    root = Facet::Schema::Root.new(
      nodes: [Facet::Schema::Node.new(name: "Turret")],
      accessors: [
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "SCALAR"),
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "VEC3"),
      ],
      animations: [
        Facet::Schema::Animation.new(
          name: "ClipA",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 1)],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation"))]
        ),
        Facet::Schema::Animation.new(
          name: "ClipB",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 1)],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation"))]
        ),
      ]
    )
    doc = Facet::Document.new(root: root)

    res = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(check_animation_overlaps: true))
    res.passed?.should be_false
    res.issues.any? { |i| i.code == "ASSERT_ANIMATION_OVERLAP" }.should be_true
  end

  it "validates forbid_node_prefixes, require_node_prefixes, UV bounds/utilization, and degenerate triangles" do
    bin = IO::Memory.new
    # Triangle 0: unit triangle; Triangle 1: degenerate collinear triangle
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32, 0.0_f32,
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      2.0_f32, 0.0_f32, 0.0_f32,
    ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
    # UVs: tiny island in [0..0.05] plus a tiny out-of-range island outside [0,1]
    [
      0.0_f32, 0.0_f32,
      0.05_f32, 0.0_f32,
      0.0_f32, 0.05_f32,
      -3.0_f32, -3.0_f32,
      -2.95_f32, -3.0_f32,
      -3.0_f32, -2.95_f32,
    ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
    [0_u16, 1_u16, 2_u16, 3_u16, 4_u16, 5_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
    buf = bin.to_slice

    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0, 1])],
      nodes: [
        Facet::Schema::Node.new(name: "ShipHull", mesh: 0),
        Facet::Schema::Node.new(name: "Light_Sun"),
      ],
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "TEXCOORD_0" => 1}, indices: 2, material: 0),
        ]),
      ],
      materials: [
        Facet::Schema::Material.new(
          pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
            base_color_texture: Facet::Schema::TextureInfo.new(index: 0)
          )
        ),
      ],
      textures: [Facet::Schema::Texture.new(source: 0)],
      images: [Facet::Schema::Image.new(uri: "tex.png")],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 6, type: "VEC3", min: [0.0, 0.0, 0.0], max: [2.0, 1.0, 0.0]),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 6, type: "VEC2"),
        Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: 6, type: "SCALAR"),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 72),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 72, byte_length: 48),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 120, byte_length: 12),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
    )
    doc = Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])

    cfg = Facet::Checker::CheckConfig.new(
      forbid_node_prefixes: ["Light_", "Camera_"],
      require_node_prefixes: {"HP_" => 2},
      check_uv_bounds: true,
      min_uv_utilization: 0.2,
      check_degenerate_tris: true,
      strict: true
    )
    res = Facet::Checker.check_document(doc, config: cfg)
    res.passed?.should be_false
    codes = res.issues.map(&.code)
    codes.should contain("ASSERT_FORBID_NODE_PREFIX")
    codes.should contain("ASSERT_REQUIRE_NODE_PREFIX")
    codes.should contain("UV_OUT_OF_RANGE")
    codes.should contain("ASSERT_UV_UTILIZATION")
    codes.should contain("DEGENERATE_TRIANGLES")
  end
end
