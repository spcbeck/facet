require "./spec_helper"

describe Facet::Transforms::Join do
  it "merges static meshes sharing material, flips winding on negative scale, and preserves animated & pivot nodes" do
    bin = IO::Memory.new
    # Triangle A: (0,0,0), (1,0,0), (0,1,0), normal (0,0,1)
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32, 0.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # Normals
    [
      0.0_f32, 0.0_f32, 1.0_f32,
      0.0_f32, 0.0_f32, 1.0_f32,
      0.0_f32, 0.0_f32, 1.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # Indices [0, 1, 2]
    [0_u16, 1_u16, 2_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
    bin.write_byte(0_u8)
    bin.write_byte(0_u8)
    # Anim input/output
    [0.0_f32, 1.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    buf = bin.to_slice

    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0, 1, 2, 3])],
      nodes: [
        # Two static mesh nodes sharing mesh 0 / material 0 (node 1 has negative X scale -> winding flip!)
        Facet::Schema::Node.new(name: "StaticA", mesh: 0, translation: [2.0, 0.0, 0.0]),
        Facet::Schema::Node.new(name: "StaticB_Mirror", mesh: 0, scale: [-1.0, 1.0, 1.0]),
        # Animated node using mesh 0 -> must NOT be merged!
        Facet::Schema::Node.new(name: "AnimTurret", mesh: 0),
        # Empty pivot node (mount point) -> must be preserved!
        Facet::Schema::Node.new(name: "Mount_Laser", translation: [0.0, 1.0, 0.0]),
      ],
      meshes: [
        Facet::Schema::Mesh.new(
          name: "Panel",
          primitives: [
            Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1}, indices: 2, material: 0),
          ]
        ),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
        Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: 3, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5126, count: 2, type: "SCALAR", min: [0.0], max: [1.0]),
        Facet::Schema::Accessor.new(buffer_view: 4, component_type: 5126, count: 2, type: "VEC3"),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 72, byte_length: 6),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 80, byte_length: 8),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 88, byte_length: 24),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
      materials: [Facet::Schema::Material.new(name: "Hull")],
      animations: [
        Facet::Schema::Animation.new(
          name: "TurretTurn",
          samplers: [Facet::Schema::AnimationSampler.new(input: 3, output: 4)],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 2, path: "translation"))]
        ),
      ]
    )

    doc = Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
    rep = Facet::Transforms::Join.apply(doc)

    rep.draw_calls_before.should eq(3)
    rep.draw_calls_after.should eq(2) # 1 merged static draw call + 1 animated draw call
    rep.merged_groups.should eq(1)

    insp = Facet::Inspector.inspect(doc)
    insp.node_names.should contain("AnimTurret")
    insp.node_names.should contain("Mount_Laser")
    insp.node_names.should_not contain("StaticA")
    insp.node_names.should_not contain("StaticB_Mirror")
    insp.triangles.should eq(3_i64) # 2 merged tris + 1 animated tri

    # Verify mirrored triangle in merged mesh has flipped indices: [0,1,2, 3,5,4]
    joined_mesh = doc.root.meshes.not_nil!.find! { |mesh| mesh.name == "FacetJoinedMesh" }
    idx_view = doc.accessor_view(joined_mesh.primitives[0].indices.not_nil!).not_nil!
    [0, 1, 2, 3, 4, 5].map { |i| idx_view.read_index(i).to_i32 }.should eq([0, 1, 2, 3, 5, 4])

    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end

  it "protects node subtrees matching preserve_prefixes and preserve_nodes from joining" do
    bin = IO::Memory.new
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32, 0.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    [0_u16, 1_u16, 2_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
    buf = bin.to_slice

    make_doc = -> do
      root = Facet::Schema::Root.new(
        scene: 0,
        scenes: [Facet::Schema::Scene.new(nodes: [0, 1, 2, 4])],
        nodes: [
          Facet::Schema::Node.new(name: "StaticA", mesh: 0, translation: [1.0, 0.0, 0.0]),
          Facet::Schema::Node.new(name: "StaticB", mesh: 0, translation: [2.0, 0.0, 0.0]),
          Facet::Schema::Node.new(name: "Variant_Nose_pointed", children: [3]),
          Facet::Schema::Node.new(name: "Nose_pointed_Hull", mesh: 0, translation: [0.0, 0.0, 3.0]),
          Facet::Schema::Node.new(name: "StaticC", mesh: 0, translation: [3.0, 0.0, 0.0]),
        ],
        meshes: [
          Facet::Schema::Mesh.new(
            name: "HullMesh",
            primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1, material: 0)]
          ),
        ],
        accessors: [
          Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
          Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5123, count: 3, type: "SCALAR"),
        ],
        buffer_views: [
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 6),
        ],
        buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
        materials: [Facet::Schema::Material.new(name: "HullMat")]
      )
      Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
    end

    # preserve_prefixes protects Variant_Nose_pointed AND its child Nose_pointed_Hull
    doc1 = make_doc.call
    rep1 = Facet::Transforms::Join.apply(doc1, Facet::Transforms::JoinOptions.new(preserve_prefixes: ["Variant_"]))
    rep1.draw_calls_before.should eq(4)
    rep1.draw_calls_after.should eq(2) # 1 joined static mesh + 1 preserved Nose_pointed_Hull
    insp1 = Facet::Inspector.inspect(doc1)
    insp1.node_names.should contain("Variant_Nose_pointed")
    insp1.node_names.should contain("Nose_pointed_Hull")
    insp1.node_names.should_not contain("StaticA")
    insp1.node_names.should_not contain("StaticB")
    insp1.node_names.should_not contain("StaticC")
    Facet::Checker.check_document(doc1, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true

    # preserve_nodes protects StaticA as well
    doc2 = make_doc.call
    rep2 = Facet::Transforms::Join.apply(
      doc2,
      Facet::Transforms::JoinOptions.new(preserve_prefixes: ["Variant_"], preserve_nodes: ["StaticA"])
    )
    rep2.draw_calls_before.should eq(4)
    rep2.draw_calls_after.should eq(3) # StaticA + Nose_pointed_Hull + joined(StaticB, StaticC)
    insp2 = Facet::Inspector.inspect(doc2)
    insp2.node_names.should contain("StaticA")
    insp2.node_names.should contain("Variant_Nose_pointed")
    insp2.node_names.should contain("Nose_pointed_Hull")
    insp2.node_names.should_not contain("StaticB")
    insp2.node_names.should_not contain("StaticC")
    Facet::Checker.check_document(doc2, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end
end
