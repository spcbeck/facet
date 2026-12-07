require "./spec_helper"

private def make_grid_glb : Bytes
  # 4 vertices, 2 triangles with intentionally suboptimal vertex fetch order (3,2,1, 1,2,0)
  bin = IO::Memory.new
  [
    1.0_f32, 1.0_f32, 0.0_f32, # v0
    1.0_f32, 0.0_f32, 0.0_f32, # v1
    0.0_f32, 1.0_f32, 0.0_f32, # v2
    0.0_f32, 0.0_f32, 0.0_f32, # v3
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [
    0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, 1.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [3_u16, 2_u16, 1_u16, 1_u16, 2_u16, 0_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
  bin_bytes = bin.to_slice

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "Grid", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "GridMesh",
        primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1}, indices: 2),
        ]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 4, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 4, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: 6, type: "SCALAR"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 48),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 48, byte_length: 48),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 96, byte_length: 12),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: bin_bytes.size)]
  )
  Facet::GLB::Writer.to_bytes(root.to_json.to_slice, bin_bytes)
end

private def build_marker_and_material_doc : Facet::Document
  bin = IO::Memory.new
  [
    0.0_f32, 0.0_f32, 0.0_f32,
    1.0_f32, 0.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [
    0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, 1.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
  bin.write_byte(0_u8)
  bin.write_byte(0_u8)
  buf = bin.to_slice

  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0, 3])],
    nodes: [
      # Node 0: marker empty parent holding two static hull children
      Facet::Schema::Node.new(name: "Marker_Bay", translation: [1.0, 2.0, 3.0], children: [1, 2]),
      Facet::Schema::Node.new(name: "HullPartA", mesh: 0),
      Facet::Schema::Node.new(name: "HullPartB", mesh: 0, translation: [2.0, 0.0, 0.0]),
      # Node 3: canopy mesh using a material matched by preserve_materials
      Facet::Schema::Node.new(name: "CanopyNode", mesh: 1),
    ],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "HullMesh",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1}, indices: 2, material: 0)]
      ),
      Facet::Schema::Mesh.new(
        name: "CanopyMesh",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1}, indices: 2, material: 1)]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5123, count: 3, type: "SCALAR"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 72, byte_length: 6),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(name: "Hull"),
      Facet::Schema::Material.new(name: "CanopyGlass"),
    ]
  )
  Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
end

private def build_animated_group_doc : Facet::Document
  bin = IO::Memory.new
  [
    0.0_f32, 0.0_f32, 0.0_f32,
    1.0_f32, 0.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
  bin.write_byte(0_u8)
  bin.write_byte(0_u8)

  # acc 2: times [0, 1]
  [0.0_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  # acc 3: DoorA translation [1,0,0] -> [1,2,0] (delta = [0,2,0])
  [1.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 2.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  # acc 4: DoorB translation [5,0,0] -> [5,2,0] (same delta = [0,2,0]!)
  [5.0_f32, 0.0_f32, 0.0_f32, 5.0_f32, 2.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  # acc 5: DoorOther translation [0,0,0] -> [0,5,0] (different delta!)
  [0.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 5.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  # acc 6: Radar1 & Radar2 coaxial identical Z rotation (0 deg -> 90 deg)
  s45 = Math.sin(Math::PI / 4.0).to_f32
  c45 = Math.cos(Math::PI / 4.0).to_f32
  [
    0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, s45, c45,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  buf = bin.to_slice
  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0, 1, 2, 3, 4])],
    nodes: [
      Facet::Schema::Node.new(name: "DoorA", mesh: 0, translation: [1.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "DoorB", mesh: 0, translation: [5.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "DoorOther", mesh: 0, translation: [0.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "Radar1", mesh: 0, translation: [0.0, 0.0, 1.0]),
      Facet::Schema::Node.new(name: "Radar2", mesh: 0, translation: [0.0, 0.0, 4.0]),
    ],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "Panel",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1, material: 0)]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5123, count: 3, type: "SCALAR"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 2, type: "SCALAR"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5126, count: 2, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 4, component_type: 5126, count: 2, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 5, component_type: 5126, count: 2, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 6, component_type: 5126, count: 2, type: "VEC4"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 6),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 44, byte_length: 8),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 52, byte_length: 24),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 76, byte_length: 24),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 100, byte_length: 24),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 124, byte_length: 32),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [Facet::Schema::Material.new(name: "Hull")],
    animations: [
      Facet::Schema::Animation.new(
        name: "SlideOpen",
        samplers: [
          Facet::Schema::AnimationSampler.new(input: 2, output: 3),
          Facet::Schema::AnimationSampler.new(input: 2, output: 4),
          Facet::Schema::AnimationSampler.new(input: 2, output: 5),
          Facet::Schema::AnimationSampler.new(input: 2, output: 6),
        ],
        channels: [
          Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation")),
          Facet::Schema::AnimationChannel.new(sampler: 1, target: Facet::Schema::AnimationChannelTarget.new(node: 1, path: "translation")),
          Facet::Schema::AnimationChannel.new(sampler: 2, target: Facet::Schema::AnimationChannelTarget.new(node: 2, path: "translation")),
          Facet::Schema::AnimationChannel.new(sampler: 3, target: Facet::Schema::AnimationChannelTarget.new(node: 3, path: "rotation")),
          Facet::Schema::AnimationChannel.new(sampler: 3, target: Facet::Schema::AnimationChannelTarget.new(node: 4, path: "rotation")),
        ]
      ),
    ]
  )
  Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
end

describe "Reorder and Enhanced Join" do
  it "reorders primitives with meshopt, preserves bounds, and wires into Optimize" do
    FacetFixtures.with_temp_dir do |dir|
      in_path = File.join(dir, "grid.glb")
      out_path = File.join(dir, "reordered.glb")
      opt_reordered = File.join(dir, "opt_reordered.glb")
      opt_skipped = File.join(dir, "opt_skipped.glb")
      File.write(in_path, make_grid_glb)

      rep = Facet.reorder(in_path, out_path)
      rep.primitives_processed.should eq(1)
      rep.primitives_reordered.should eq(1)
      rep.vertices_before.should eq(4_i64)
      rep.vertices_after.should eq(4_i64)

      insp = Facet.inspect(out_path)
      insp.triangles.should eq(2_i64)
      insp.bounds_min.not_nil!.should eq([0.0, 0.0, 0.0])
      insp.bounds_max.not_nil!.should eq([1.0, 1.0, 0.0])
      Facet.check(out_path, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true

      opt_on = Facet.optimize(in_path, opt_reordered, Facet::Transforms::OptimizeOptions.new(reorder: true))
      opt_on.reorder.not_nil!.primitives_reordered.should eq(1)

      opt_off = Facet.optimize(in_path, opt_skipped, Facet::Transforms::OptimizeOptions.new(reorder: false))
      opt_off.reorder.should be_nil
    end
  end

  it "preserves marker empties while merging child meshes and isolates preserve_materials" do
    doc = build_marker_and_material_doc
    rep = Facet::Transforms::Join.apply(
      doc,
      Facet::Transforms::JoinOptions.new(
        preserve_markers: ["Marker_Bay"],
        preserve_materials: ["Canopy*"]
      )
    )

    rep.draw_calls_before.should eq(3)
    rep.draw_calls_after.should eq(2)
    rep.merged_groups.should eq(1)

    insp = Facet::Inspector.inspect(doc)
    insp.node_names.should contain("Marker_Bay")
    insp.node_names.should contain("CanopyNode")
    insp.node_names.should_not contain("HullPartA")
    insp.node_names.should_not contain("HullPartB")
    insp.triangles.should eq(3_i64)
  end

  it "merges identically animated translation and coaxial rotation groups without merging differing curves" do
    doc = build_animated_group_doc
    rep = Facet::Transforms::Join.apply(
      doc,
      Facet::Transforms::JoinOptions.new(merge_identical_anims: true)
    )

    # DoorA + DoorB share identical translation delta; Radar1 + Radar2 share coaxial Z rotation around (0,0,*).
    # DoorOther has a different translation curve so it stays separate.
    rep.animated_groups_merged.should eq(2)
    rep.draw_calls_before.should eq(5)
    rep.draw_calls_after.should eq(3)

    insp = Facet::Inspector.inspect(doc)
    insp.triangles.should eq(5_i64)
    insp.node_names.should contain("DoorOther")
  end
end
