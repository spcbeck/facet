require "./spec_helper"

private def make_two_node_doc(
  mat_exts : Hash(String, JSON::Any)? = nil,
  exts_used : Array(String)? = nil,
) : Facet::Document
  bin = IO::Memory.new
  # Small node: 1 tri
  [
    0.0_f32, 0.0_f32, 0.0_f32,
    1.0_f32, 0.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16, 0_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }

  # Large node: 2 tris (6 vertices)
  [
    0.0_f32, 0.0_f32, 0.0_f32,
    2.0_f32, 0.0_f32, 0.0_f32,
    0.0_f32, 2.0_f32, 0.0_f32,
    2.0_f32, 2.0_f32, 0.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16, 1_u16, 3_u16, 2_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
  buf = bin.to_slice

  root = Facet::Schema::Root.new(
    scene: 0,
    extensions_used: exts_used,
    scenes: [Facet::Schema::Scene.new(nodes: [0, 1, 2])],
    nodes: [
      Facet::Schema::Node.new(name: "SmallPlinth", mesh: 0),
      Facet::Schema::Node.new(name: "Primary_Hull_PBR", mesh: 1),
      Facet::Schema::Node.new(name: "Special_Keep_Widget", mesh: 0, translation: [5.0, 0.0, 0.0]),
    ],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "SmallMesh",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1, material: 0)]
      ),
      Facet::Schema::Mesh.new(
        name: "LargeMesh",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 2}, indices: 3, material: 0)]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5123, count: 3, type: "SCALAR"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 4, type: "VEC3", min: [0.0, 0.0, 0.0], max: [2.0, 2.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5123, count: 6, type: "SCALAR"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 6),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 44, byte_length: 48),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 92, byte_length: 12),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "Hull_Paint",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(roughness_factor: 0.2, metallic_factor: 0.5),
        extensions: mat_exts
      ),
    ]
  )
  Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
end

describe "Facet::Transforms::Join enhancements and Facet::Transforms::Mat" do
  it "keeps the largest source node name and honors preserve_globs during join" do
    doc = make_two_node_doc
    rep = Facet::Transforms::Join.apply(
      doc,
      Facet::Transforms::JoinOptions.new(
        keep_largest_name: true,
        preserve_globs: ["*_Keep_*"]
      )
    )

    rep.merged_groups.should eq(1)
    rep.draw_calls_after.should eq(2)
    insp = Facet::Inspector.inspect(doc)
    insp.node_names.should contain("Primary_Hull_PBR")
    insp.node_names.should contain("Special_Keep_Widget")
    insp.node_names.should_not contain("SmallPlinth")
    insp.node_names.should_not contain("FacetJoinedNode_0")
  end

  it "strips default-valued KHR extensions during prune --strip-default-extensions" do
    exts = {
      "KHR_materials_ior"               => JSON.parse(%({"ior": 1.5})),
      "KHR_materials_specular"          => JSON.parse(%({"specularFactor": 1.0, "specularColorFactor": [1.0, 1.0, 1.0]})),
      "KHR_materials_emissive_strength" => JSON.parse(%({"emissiveStrength": 3.5})),
    }
    doc = make_two_node_doc(
      mat_exts: exts,
      exts_used: ["KHR_materials_ior", "KHR_materials_specular", "KHR_materials_emissive_strength"]
    )
    rep = Facet::Transforms::Prune.apply(doc, strip_default_extensions: true)
    rep.extensions_stripped.should eq(2)

    mat = doc.root.materials.not_nil![0]
    mat.extensions.not_nil!.keys.should eq(["KHR_materials_emissive_strength"])
    doc.root.extensions_used.should eq(["KHR_materials_emissive_strength"])
  end

  it "lists and patches materials via facet mat" do
    doc = make_two_node_doc(
      mat_exts: {"KHR_materials_ior" => JSON.parse(%({"ior": 1.5}))},
      exts_used: ["KHR_materials_ior"]
    )

    list_rep = Facet::Transforms::Mat.apply(doc, Facet::Transforms::MatOptions.new(list_only: true))
    list_rep.materials_matched.should eq(1)
    list_rep.materials_modified.should eq(0)
    list_rep.materials[0].roughness_factor.should eq(0.2)

    edit_rep = Facet::Transforms::Mat.apply(
      doc,
      Facet::Transforms::MatOptions.new(
        match_globs: ["Hull_*"],
        roughness_min: 0.45,
        metallic_max: 0.4,
        double_sided: true,
        alpha_mode: "MASK",
        alpha_cutoff: 0.5,
        strip_default_extensions: true
      )
    )

    edit_rep.materials_modified.should eq(1)
    edit_rep.extensions_stripped.should eq(1)
    mat = doc.root.materials.not_nil![0]
    pbr = mat.pbr_metallic_roughness.not_nil!
    pbr.roughness_factor.should eq(0.45)
    pbr.metallic_factor.should eq(0.4)
    mat.double_sided.should eq(true)
    mat.alpha_mode.should eq("MASK")
    mat.alpha_cutoff.should eq(0.5)
    mat.extensions.should be_nil
    doc.root.extensions_used.should be_nil
  end
end
