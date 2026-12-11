require "./spec_helper"

private def build_closed_cube_doc : Facet::Document
  # 8 corners of a unit cube [-1, 1]^3 with 12 triangles (outward CCW)
  positions = [
    -1.0_f32, -1.0_f32, 1.0_f32,
    1.0_f32, -1.0_f32, 1.0_f32,
    1.0_f32, 1.0_f32, 1.0_f32,
    -1.0_f32, 1.0_f32, 1.0_f32,
    -1.0_f32, -1.0_f32, -1.0_f32,
    1.0_f32, -1.0_f32, -1.0_f32,
    1.0_f32, 1.0_f32, -1.0_f32,
    -1.0_f32, 1.0_f32, -1.0_f32,
  ]
  indices = [
    0_u16, 1_u16, 2_u16, 0_u16, 2_u16, 3_u16,
    5_u16, 4_u16, 7_u16, 5_u16, 7_u16, 6_u16,
    4_u16, 0_u16, 3_u16, 4_u16, 3_u16, 7_u16,
    1_u16, 5_u16, 6_u16, 1_u16, 6_u16, 2_u16,
    3_u16, 2_u16, 6_u16, 3_u16, 6_u16, 7_u16,
    4_u16, 5_u16, 1_u16, 4_u16, 1_u16, 0_u16,
  ]

  io = IO::Memory.new
  positions.each { |v| io.write_bytes(v, IO::ByteFormat::LittleEndian) }
  idx_off = io.size.to_i32
  indices.each { |i| io.write_bytes(i, IO::ByteFormat::LittleEndian) }
  bin = io.to_slice

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "Cube", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "CubeMesh",
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0},
            indices: 1,
            mode: 4
          ),
        ]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(
        buffer_view: 0,
        byte_offset: 0,
        component_type: Facet::AccessorView::FLOAT,
        count: 8,
        type: "VEC3",
        min: [-1.0, -1.0, -1.0],
        max: [1.0, 1.0, 1.0]
      ),
      Facet::Schema::Accessor.new(
        buffer_view: 1,
        byte_offset: 0,
        component_type: Facet::AccessorView::UNSIGNED_SHORT,
        count: 36,
        type: "SCALAR"
      ),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 96, target: Facet::AccessorView::ARRAY_BUFFER),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: 72, target: Facet::AccessorView::ELEMENT_ARRAY_BUFFER),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: bin.size)]
  )
  Facet::Document.new(root: root, buffers: [bin.as(Bytes?)])
end

describe "Hardening, diagnostics, and thin-area coverage" do
  it "validates normalized sparse accessors against unnormalized min/max and rejects malformed sparse headers" do
    # 4 base VEC2 UNSIGNED_SHORT zeros (16 bytes) + 1 sparse index (1 byte + 3 pad) + 1 sparse value VEC2 UNSIGNED_SHORT (4 bytes)
    io = IO::Memory.new
    16.times { io.write_byte(0_u8) }
    io.write_byte(2_u8)
    3.times { io.write_byte(0_u8) }
    io.write_bytes(30000_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(40000_u16, IO::ByteFormat::LittleEndian)
    bin = io.to_slice

    make_sparse_doc = ->(max_arr : Array(Float64)) do
      root = Facet::Schema::Root.new(
        asset: Facet::Schema::Asset.new(version: "2.0"),
        buffers: [Facet::Schema::Buffer.new(byte_length: bin.size)],
        buffer_views: [
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 16),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 16, byte_length: 1),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 20, byte_length: 4),
        ],
        accessors: [
          Facet::Schema::Accessor.new(
            buffer_view: 0,
            component_type: Facet::AccessorView::UNSIGNED_SHORT,
            normalized: true,
            count: 4,
            type: "VEC2",
            min: [0.0, 0.0],
            max: max_arr,
            sparse: Facet::Schema::AccessorSparse.new(
              count: 1,
              indices: Facet::Schema::AccessorSparseIndices.new(
                buffer_view: 1,
                component_type: Facet::AccessorView::UNSIGNED_BYTE
              ),
              values: Facet::Schema::AccessorSparseValues.new(buffer_view: 2)
            )
          ),
        ]
      )
      Facet::Document.new(root: root, buffers: [bin.as(Bytes?)])
    end

    ok_doc = make_sparse_doc.call([30000.0, 40000.0])
    ok_res = Facet::Checker.check_document(ok_doc, config: Facet::Checker::CheckConfig.new(deep: true))
    ok_res.passed?.should be_true

    view = ok_doc.accessor_view(0).not_nil!
    view.read_raw_component(2, 0).should eq(30000.0)
    view.read_vec2(2).x.should be_close(30000.0 / 65535.0, 1e-6)

    bad_doc = make_sparse_doc.call([1.0, 1.0])
    bad_res = Facet::Checker.check_document(bad_doc, config: Facet::Checker::CheckConfig.new(deep: true))
    bad_res.passed?.should be_false
    bad_res.issues.any? { |i| i.code == "ACCESSOR_MIN_MAX_MISMATCH" }.should be_true

    neg_acc = Facet::Schema::Accessor.new(
      buffer_view: 0,
      component_type: Facet::AccessorView::FLOAT,
      count: 4,
      type: "VEC2",
      sparse: Facet::Schema::AccessorSparse.new(
        count: 1,
        indices: Facet::Schema::AccessorSparseIndices.new(
          buffer_view: 1,
          component_type: Facet::AccessorView::UNSIGNED_BYTE,
          byte_offset: -4
        ),
        values: Facet::Schema::AccessorSparseValues.new(buffer_view: 2)
      )
    )
    expect_raises(Facet::ParseError) { Facet::AccessorView.new(ok_doc, neg_acc) }

    bad_type_acc = Facet::Schema::Accessor.new(
      buffer_view: 0,
      component_type: Facet::AccessorView::FLOAT,
      count: 4,
      type: "VEC2",
      sparse: Facet::Schema::AccessorSparse.new(
        count: 1,
        indices: Facet::Schema::AccessorSparseIndices.new(
          buffer_view: 1,
          component_type: Facet::AccessorView::FLOAT
        ),
        values: Facet::Schema::AccessorSparseValues.new(buffer_view: 2)
      )
    )
    expect_raises(Facet::ParseError) { Facet::AccessorView.new(ok_doc, bad_type_acc) }
  end

  it "reports skipped Draco primitives across geometry transforms and warns in CLI" do
    payload = Bytes[1_u8, 2_u8, 3_u8, 4_u8]
    root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "2.0"),
      extensions_used: ["KHR_draco_mesh_compression"],
      extensions_required: ["KHR_draco_mesh_compression"],
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(name: "DracoNode", mesh: 0)],
      meshes: [
        Facet::Schema::Mesh.new(
          name: "DracoMesh",
          primitives: [
            Facet::Schema::Primitive.new(
              attributes: {"POSITION" => 0},
              mode: 4,
              extensions: {
                "KHR_draco_mesh_compression" => JSON::Any.new({
                  "bufferView" => JSON::Any.new(0_i64),
                  "attributes" => JSON::Any.new({"POSITION" => JSON::Any.new(0_i64)}),
                }),
              }
            ),
          ]
        ),
      ],
      accessors: [
        Facet::Schema::Accessor.new(
          buffer_view: 0,
          component_type: Facet::AccessorView::FLOAT,
          count: 3,
          type: "VEC3"
        ),
      ],
      buffer_views: [Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 4)],
      buffers: [Facet::Schema::Buffer.new(byte_length: 4)]
    )
    draco_doc = Facet::Document.new(root: root, buffers: [payload.as(Bytes?)])

    Facet::Transforms::Simplify.apply(draco_doc.deep_clone).draco_primitives_skipped.should eq(1)
    Facet::Transforms::Weld.apply(draco_doc.deep_clone).draco_primitives_skipped.should eq(1)
    Facet::Transforms::Reorder.apply(draco_doc.deep_clone).draco_primitives_skipped.should eq(1)
    Facet::Transforms::Tangents.apply(draco_doc.deep_clone).draco_primitives_skipped.should eq(1)
    Facet::Transforms::Quantize.apply(draco_doc.deep_clone).draco_primitives_skipped.should eq(1)
    Facet::Transforms::MeshoptCompress.apply(draco_doc.deep_clone).draco_primitives_skipped.should eq(1)
    Facet::Transforms::Join.apply(draco_doc.deep_clone).draco_primitives_skipped.should eq(1)

    FacetFixtures.with_temp_dir do |dir|
      in_glb = File.join(dir, "draco.glb")
      out_glb = File.join(dir, "out.glb")
      draco_doc.write_glb(in_glb)
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["weld", in_glb, "-o", out_glb], stdout, stderr)
      code.should eq(0)
      stderr.to_s.should contain("Skipped 1 Draco-compressed primitive(s)")
    end
  end

  it "handles corrupted GLB containers, overflow/cyclic glTF structures, and malformed FFI image inputs cleanly" do
    expect_raises(Facet::ParseError) { Facet::GLB::Reader.read(Bytes[0x67, 0x6C, 0x54, 0x46]) }

    bad_magic = Bytes.new(12, 0_u8)
    "NOTAGLB!".to_slice.copy_to(bad_magic[0, 8])
    expect_raises(Facet::ParseError) { Facet::GLB::Reader.read(bad_magic) }

    bad_len = Bytes.new(12, 0_u8)
    IO::ByteFormat::LittleEndian.encode(Facet::GLB::MAGIC, bad_len[0, 4])
    IO::ByteFormat::LittleEndian.encode(2_u32, bad_len[4, 4])
    IO::ByteFormat::LittleEndian.encode(999_u32, bad_len[8, 4])
    expect_raises(Facet::ParseError) { Facet::GLB::Reader.read(bad_len) }

    trunc_chunk = Bytes.new(16, 0_u8)
    IO::ByteFormat::LittleEndian.encode(Facet::GLB::MAGIC, trunc_chunk[0, 4])
    IO::ByteFormat::LittleEndian.encode(2_u32, trunc_chunk[4, 4])
    IO::ByteFormat::LittleEndian.encode(16_u32, trunc_chunk[8, 4])
    expect_raises(Facet::ParseError) { Facet::GLB::Reader.read(trunc_chunk) }

    overflow_root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "2.0"),
      buffers: [Facet::Schema::Buffer.new(byte_length: 16)],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: -8, byte_length: 16),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 8, byte_length: 1_000_000_000),
      ]
    )
    ov_res = Facet::Checker.check_document(Facet::Document.new(root: overflow_root, buffers: [Bytes.new(16).as(Bytes?)]))
    ov_res.passed?.should be_false
    ov_res.issues.any? { |i| i.code == "BUFFER_VIEW_BOUNDS" }.should be_true

    cyclic_root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "2.0"),
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [
        Facet::Schema::Node.new(name: "A", children: [1]),
        Facet::Schema::Node.new(name: "B", children: [0]),
      ]
    )
    cyc_res = Facet::Checker.check_document(Facet::Document.new(root: cyclic_root))
    cyc_res.passed?.should be_false
    cyc_res.issues.any? { |i| i.code == "NODE_CYCLE" }.should be_true

    # Corrupted / truncated image signatures and random bytes
    samples = [
      Bytes[0x89_u8, 0x50_u8, 0x4E_u8, 0x47_u8, 0x0D_u8, 0x0A_u8, 0x1A_u8, 0x0A_u8, 0xFF_u8],
      "RIFF\x10\x00\x00\x00WEBP\x00\x00".to_slice,
      Bytes[0xAB_u8, 0x4B_u8, 0x54_u8, 0x58_u8, 0x20_u8, 0x32_u8, 0x30_u8, 0xBB_u8, 0x0D_u8, 0x0A_u8, 0x1A_u8, 0x0A_u8],
      Bytes[1_u8, 2_u8, 3_u8, 4_u8, 5_u8],
    ]
    samples.each do |blob|
      info = Facet::ImageInfo.inspect(blob)
      info.width.should be_nil
      Facet::NativeImage.decode_rgba(blob).should be_nil
    end

    invalid_img = Facet::NativeImage::DecodedRGBA.new(Bytes.empty, 0, 0)
    expect_raises(Facet::ParseError) { Facet::NativeImage.resize_rgba(invalid_img, 4, 4) }
    expect_raises(Facet::ParseError) { Facet::BasisU.encode_ktx2(invalid_img) }
    Facet::NativeImage.encode_webp(invalid_img).should be_nil
  end

  it "debounces rapid file changes and exits cleanly on watch stop flag" do
    FacetFixtures.with_temp_dir do |dir|
      asset = File.join(dir, "prop.glb")
      Facet::Document.new(
        root: Facet::Schema::Root.new(asset: Facet::Schema::Asset.new(version: "2.0"))
      ).write_glb(asset)

      spawn do
        sleep 15.milliseconds
        build_closed_cube_doc.write_glb(asset)
        sleep 20.milliseconds
        build_closed_cube_doc.write_glb(asset)
      end

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rep = Facet::Watch.run(
        [dir],
        Facet::Watch::WatchOptions.new(action: "check", interval_ms: 25, debounce_ms: 80, max_cycles: 8),
        stdout,
        stderr
      )
      rep.interrupted?.should be_false
      rep.files_processed.should eq(1)
      stdout.to_s.should contain("[PASS]")

      stop_ch = Channel(Nil).new
      spawn do
        sleep 35.milliseconds
        stop_ch.close
      end

      stop_out = IO::Memory.new
      stop_rep = Facet::Watch.run(
        [dir],
        Facet::Watch::WatchOptions.new(action: "check", interval_ms: 400),
        stop_out,
        stderr,
        stop_channel: stop_ch
      )
      stop_rep.interrupted?.should be_true
      stop_out.to_s.should contain("[watch] Stopped on signal")
    end
  end

  it "covers collider modes, GPU instancing, and ORM packing edge cases" do
    cube = build_closed_cube_doc

    convex_rep = Facet::Transforms::Collider.apply(cube.deep_clone, Facet::Transforms::ColliderOptions.new(mode: "convex", embed: true))
    convex_rep.embedded?.should be_true
    convex_rep.collider_triangles.should be > 0

    box_rep = Facet::Transforms::Collider.apply(cube.deep_clone, Facet::Transforms::ColliderOptions.new(mode: "box", name: "HitBox"))
    box_rep.node_name.should eq("HitBox")
    box_rep.collider_triangles.should eq(12_i64)
    box_rep.collider_vertices.should eq(8_i64)

    tri_rep = Facet::Transforms::Collider.apply(cube.deep_clone, Facet::Transforms::ColliderOptions.new(mode: "trimesh", ratio: 0.5))
    tri_rep.mode.should eq("trimesh")

    expect_raises(Facet::ValidationError) do
      Facet::Transforms::Collider.apply(cube.deep_clone, Facet::Transforms::ColliderOptions.new(mode: "pyramid"))
    end

    # GPU Instancing: 3 identical crates + 1 preserved node
    inst_doc = build_closed_cube_doc
    inst_root = inst_doc.root
    inst_root.nodes = [
      Facet::Schema::Node.new(name: "Crate_1", mesh: 0, translation: [0.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "Crate_2", mesh: 0, translation: [3.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "Crate_3", mesh: 0, translation: [6.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "Hero_Crate", mesh: 0, translation: [9.0, 0.0, 0.0]),
    ]
    inst_root.scenes.not_nil![0].nodes = [0, 1, 2, 3]
    inst_rep = Facet::Transforms::Instance.apply(
      inst_doc,
      Facet::Transforms::InstanceOptions.new(min_instances: 3, preserve_prefixes: ["Hero_"])
    )
    inst_rep.groups_created.should eq(1)
    inst_rep.nodes_instanced.should eq(3)
    inst_rep.draw_calls_after.should eq(2)
    (inst_doc.root.extensions_used || [] of String).should contain(Facet::Schema::Extensions::EXT_MESH_GPU_INSTANCING)

    # ORM packing + validation errors
    expect_raises(Facet::ValidationError) do
      Facet::Transforms::OrmPack.pack("unused.png", Facet::Transforms::OrmPackOptions.new)
    end

    FacetFixtures.with_temp_dir do |dir|
      ao_path = File.join(dir, "ao.png")
      rough_path = File.join(dir, "rough.png")
      orm_path = File.join(dir, "orm.png")
      File.write(ao_path, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(Bytes.new(4 * 4 * 4, 200_u8), 4, 4)))
      File.write(rough_path, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(Bytes.new(4 * 4 * 4, 128_u8), 4, 4)))

      orm_rep = Facet::Transforms::OrmPack.pack(
        orm_path,
        Facet::Transforms::OrmPackOptions.new(ao_path: ao_path, roughness_path: rough_path, default_metallic: 12_u8)
      )
      orm_rep.width.should eq(4)
      orm_rep.height.should eq(4)
      decoded = Facet::NativeImage.decode_rgba(File.read(orm_path).to_slice).not_nil!
      decoded.pixels[1].should eq(128_u8)
      decoded.pixels[2].should eq(12_u8)
    end
  end

  it "emits unnormalized bounds for normalized accessors after Weld and skips EXT_mesh_gpu_instancing in Quantize" do
    # 3 vertices encoded as normalized UNSIGNED_SHORT POSITION
    io = IO::Memory.new
    [
      0_u16, 0_u16, 0_u16,
      65535_u16, 0_u16, 0_u16,
      0_u16, 65535_u16, 0_u16,
    ].each { |v| io.write_bytes(v, IO::ByteFormat::LittleEndian) }
    pos_bytes = io.to_slice
    idx_bytes = Bytes[0_u8, 1_u8, 2_u8]

    norm_root = Facet::Schema::Root.new(
      asset: Facet::Schema::Asset.new(version: "2.0"),
      extensions_used: ["KHR_mesh_quantization"],
      extensions_required: ["KHR_mesh_quantization"],
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(name: "NormMesh", mesh: 0)],
      meshes: [
        Facet::Schema::Mesh.new(
          primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1, mode: 4)]
        ),
      ],
      accessors: [
        Facet::Schema::Accessor.new(
          buffer_view: 0,
          component_type: Facet::AccessorView::UNSIGNED_SHORT,
          normalized: true,
          count: 3,
          type: "VEC3",
          min: [0.0, 0.0, 0.0],
          max: [65535.0, 65535.0, 0.0]
        ),
        Facet::Schema::Accessor.new(
          buffer_view: 1,
          component_type: Facet::AccessorView::UNSIGNED_BYTE,
          count: 3,
          type: "SCALAR"
        ),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: pos_bytes.size),
        Facet::Schema::BufferView.new(buffer: 1, byte_offset: 0, byte_length: idx_bytes.size),
      ],
      buffers: [
        Facet::Schema::Buffer.new(byte_length: pos_bytes.size),
        Facet::Schema::Buffer.new(byte_length: idx_bytes.size),
      ]
    )
    norm_doc = Facet::Document.new(root: norm_root, buffers: [pos_bytes.as(Bytes?), idx_bytes.as(Bytes?)])
    Facet::Transforms::Weld.apply(norm_doc)
    pos_acc = norm_doc.root.accessors.not_nil![0]
    pos_acc.max.should eq([65535.0, 65535.0, 0.0])
    Facet::Checker.check_document(norm_doc, config: Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true
    box = Facet::DocumentMetrics.primitive_aabb_minmax_only(norm_doc.root, norm_doc.root.meshes.not_nil![0].primitives[0])
    box.max.x.should be_close(1.0, 1e-6)

    # Quantize skips EXT_mesh_gpu_instancing nodes
    inst_doc = build_closed_cube_doc
    inst_doc.root.nodes.not_nil![0].extensions = {
      "EXT_mesh_gpu_instancing" => JSON.parse(%({"attributes":{"TRANSLATION":0}})),
    }
    q_rep = Facet::Transforms::Quantize.apply(inst_doc)
    q_rep.positions_quantized.should eq(0)
  end

  it "supports EXT_meshopt_compression fallback on buffers[0], preserves spaces in orphan ref regex, and protects Atlas AO/KTX2" do
    # EXT_meshopt_compression fallback at buffers[0]
    gltf_json = <<-JSON
      {
        "asset": {"version": "2.0"},
        "extensionsUsed": ["EXT_meshopt_compression"],
        "extensionsRequired": ["EXT_meshopt_compression"],
        "buffers": [
          {"byteLength": 36, "extensions": {"EXT_meshopt_compression": {"fallback": true}}}
        ],
        "bufferViews": [
          {"buffer": 0, "byteOffset": 0, "byteLength": 16}
        ]
      }
      JSON
    FacetFixtures.with_temp_dir do |dir|
      gltf_path = File.join(dir, "fallback0.gltf")
      File.write(gltf_path, gltf_json)
      doc = Facet::Document.load(gltf_path, strict: true)
      doc.buffers[0].should be_nil

      # ORPHAN_REF_REGEX preserves spaces inside res://.godot/imported/
      refs = "path = \"res://.godot/imported/my hero icon.png-abc123.ctex\""
      md = Facet::GodotImports::ORPHAN_REF_REGEX.match(refs)
      md.not_nil![0].should eq("res://.godot/imported/my hero icon.png-abc123.ctex")
    end

    # Atlas rejects KTX2 materials and defaults AO to 255 when occlusionTexture is nil
    mr_rgba = Bytes.new(4 * 4 * 4, 0_u8)
    (4 * 4).times do |px|
      off = px * 4
      mr_rgba[off] = 0_u8
      mr_rgba[off + 1] = 180_u8
      mr_rgba[off + 2] = 60_u8
      mr_rgba[off + 3] = 255_u8
    end
    mr_png = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(mr_rgba, 4, 4))
    doc = build_closed_cube_doc
    mesh = doc.root.meshes.not_nil![0]
    uv_io = IO::Memory.new
    8.times { uv_io.write_bytes(0.5_f32, IO::ByteFormat::LittleEndian); uv_io.write_bytes(0.5_f32, IO::ByteFormat::LittleEndian) }
    uv_acc = doc.append_accessor(uv_io.to_slice, Facet::AccessorView::FLOAT, 8, "VEC2")
    prim0 = mesh.primitives[0]
    prim0.attributes["TEXCOORD_0"] = uv_acc
    prim1 = Facet::Schema::Primitive.new(attributes: prim0.attributes.dup, indices: prim0.indices, mode: 4, material: 1)
    prim2 = Facet::Schema::Primitive.new(attributes: prim0.attributes.dup, indices: prim0.indices, mode: 4, material: 2)
    mesh.primitives = [prim0, prim1, prim2]

    mr_bv = doc.append_buffer_view(mr_png)
    ktx_bv = doc.append_buffer_view(Bytes[0xAB_u8, 0x4B_u8, 0x54_u8, 0x58_u8])
    doc.root.images = [
      Facet::Schema::Image.new(buffer_view: mr_bv, mime_type: "image/png"),
      Facet::Schema::Image.new(buffer_view: ktx_bv, mime_type: "image/ktx2"),
    ]
    doc.root.textures = [
      Facet::Schema::Texture.new(source: 0),
      Facet::Schema::Texture.new(extensions: {"KHR_texture_basisu" => JSON.parse(%({"source":1}))}),
    ]
    doc.root.materials = [
      Facet::Schema::Material.new(
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          metallic_roughness_texture: Facet::Schema::TextureInfo.new(index: 0)
        )
      ),
      Facet::Schema::Material.new(
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_factor: [0.2, 0.8, 0.2, 1.0]
        )
      ),
      Facet::Schema::Material.new(
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 1)
        )
      ),
    ]
    prim0.material = 0
    atlas_rep = Facet::Transforms::Atlas.apply(doc, Facet::Transforms::AtlasOptions.new(include_untextured: true))
    atlas_rep.materials_merged.should eq(2)
    atlas_rep.materials_skipped.should eq(1)
    atlas_mat = doc.root.materials.not_nil!.find! { |mat| mat.name == "Atlas_Merged" }
    orm_img_idx = atlas_mat.occlusion_texture.not_nil!.index
    orm_tex = doc.root.textures.not_nil![orm_img_idx]
    orm_bytes = doc.image_bytes(orm_tex.source.not_nil!).not_nil!
    decoded_orm = Facet::NativeImage.decode_rgba(orm_bytes).not_nil!
    decoded_orm.pixels[0].should eq(255_u8)
  end

  it "produces OpenGL Y+ normals in TexOps.height_to_normal and defaults OrmPackOptions#webp_lossless? to true" do
    # Top half dark (0), bottom half bright (255) -> surface slopes upward toward bottom, so OpenGL Y+ normal has ny > 128
    px = Bytes.new(4 * 4 * 4, 255_u8)
    2.times do |y|
      4.times do |x|
        off = (y * 4 + x) * 4
        px[off] = 0_u8
        px[off + 1] = 0_u8
        px[off + 2] = 0_u8
        px[off + 3] = 255_u8
      end
    end
    img = Facet::NativeImage::DecodedRGBA.new(px, 4, 4)
    nrm = Facet::Transforms::TexOps.height_to_normal(img, strength: 2.0)
    center_g = nrm.pixels[(1 * 4 + 1) * 4 + 1]
    center_g.should be > 128_u8

    Facet::Transforms::OrmPackOptions.new.webp_lossless?.should be_true
  end
end
