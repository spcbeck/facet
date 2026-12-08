require "./spec_helper"

describe Facet::Inspector do
  it "computes scene counts, triangle counts, world AABB, VRAM, and byte breakdown" do
    glb = FacetFixtures.make_sample_glb(tex_width: 64, tex_height: 32)
    doc = Facet::Document.from_glb(glb, source_path: "sample.glb")
    report = Facet::Inspector.inspect(doc)

    report.format.should eq("glb")
    report.gltf_version.should eq("2.0")
    report.generator.should eq("facet-test-suite")
    report.extensions_used.should eq(["CUSTOM_test_ext"])
    report.scenes.should eq(1)
    report.nodes.should eq(1)
    report.meshes.should eq(1)
    report.primitives.should eq(1)
    report.draw_calls.should eq(1)
    report.triangles.should eq(1_i64)
    report.vertices.should eq(3_i64)
    report.materials.should eq(1)
    report.textures.should eq(1)
    report.images.should eq(1)
    report.animations.should eq(1)

    # Local bounds [0..1, 0..1, 0..0], scale 2, translation (10, 0, 0) => [10..12, 0..2, 0..0]
    report.bounds_min.should eq([10.0, 0.0, 0.0])
    report.bounds_max.should eq([12.0, 2.0, 0.0])
    report.dimensions.should eq([2.0, 2.0, 0.0])

    img = report.image_summaries[0]
    img.mime_type.should eq("image/png")
    img.width.should eq(64)
    img.height.should eq(32)
    img.power_of_two.should be_true
    img.storage.should eq("embedded")
    img.estimated_vram_bytes.should eq(64_i64 * 32_i64 * 4_i64)

    report.byte_breakdown.total_estimated_vram_bytes.should eq(64_i64 * 32_i64 * 4_i64)
    report.byte_breakdown.image_bytes.should eq(img.byte_size)
    report.byte_breakdown.geometry_bytes.should eq(report.byte_breakdown.buffer_bytes - img.byte_size)
  end

  it "handles triangle strip and point primitives correctly" do
    # 5 vertices in TRIANGLE_STRIP (mode 5) -> 3 triangles; 4 vertices in POINTS (mode 0) -> 0 triangles
    root = Facet::Schema::Root.new(
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, mode: 5),
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 1}, mode: 0),
        ]),
      ],
      accessors: [
        Facet::Schema::Accessor.new(component_type: 5126, count: 5, type: "VEC3"),
        Facet::Schema::Accessor.new(component_type: 5126, count: 4, type: "VEC3"),
      ]
    )
    doc = Facet::Document.new(root: root)
    report = Facet::Inspector.inspect(doc)

    report.primitives.should eq(2)
    report.draw_calls.should eq(2)
    report.triangles.should eq(3_i64)
    report.vertices.should eq(9_i64)
  end

  it "collects node_names, material_names, and animation_summaries (duration, cyclic, sign-equivalent rotation)" do
    bin = IO::Memory.new
    # 0..7: timestamps [0.0, 1.5]
    [0.0_f32, 1.5_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # 8..39: cyclic rotation with antipodal quaternion q and -q: [0,0,0,1] -> [0,0,0,-1]
    [
      0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32,
      0.0_f32, 0.0_f32, 0.0_f32, -1.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # 40..63: non-cyclic translation [0,0,0] -> [0,5,0]
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 5.0_f32, 0.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    bytes = bin.to_slice

    root = Facet::Schema::Root.new(
      nodes: [Facet::Schema::Node.new(name: "Turret"), Facet::Schema::Node.new(name: "Barrel")],
      materials: [Facet::Schema::Material.new(name: "HullPaint")],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 2, type: "SCALAR"),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 2, type: "VEC4"),
        Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 2, type: "VEC3"),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 8),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 8, byte_length: 32),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 40, byte_length: 24),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: bytes.size)],
      animations: [
        Facet::Schema::Animation.new(
          name: "IdleSpin",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 1)],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "rotation"))]
        ),
        Facet::Schema::Animation.new(
          name: "Recoil",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 2)],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 1, path: "translation"))]
        ),
      ]
    )

    doc = Facet::Document.new(root: root, buffers: [bytes.as(Bytes?)])
    report = Facet::Inspector.inspect(doc)

    report.node_names.should eq(["Turret", "Barrel"])
    report.material_names.should eq(["HullPaint"])
    report.animation_summaries.size.should eq(2)

    idle = report.animation_summaries[0]
    idle.name.should eq("IdleSpin")
    idle.duration_s.should eq(1.5)
    idle.channels.should eq(1)
    idle.cyclic?.should be_true
    idle.target_nodes.should eq(["Turret"])

    recoil = report.animation_summaries[1]
    recoil.name.should eq("Recoil")
    recoil.duration_s.should eq(1.5)
    recoil.cyclic?.should be_false
    recoil.target_nodes.should eq(["Barrel"])
    report.animation_overlaps.should be_empty
  end

  it "detects cross-clip animation overlaps when two clips target the same node and property" do
    root = Facet::Schema::Root.new(
      nodes: [Facet::Schema::Node.new(name: "WingPivot")],
      accessors: [
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "SCALAR"),
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "VEC4"),
      ],
      animations: [
        Facet::Schema::Animation.new(
          name: "AttackFold",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 1)],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "rotation"))]
        ),
        Facet::Schema::Animation.new(
          name: "LandingFold",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 1)],
          channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "rotation"))]
        ),
      ]
    )

    report = Facet::Inspector.inspect(Facet::Document.new(root: root))
    report.animation_overlaps.size.should eq(1)
    ov = report.animation_overlaps[0]
    ov.clips.should eq(["AttackFold", "LandingFold"])
    ov.nodes.should eq(["WingPivot"])
    ov.channel_count.should eq(1)
  end

  it "matches Inspector metrics via lightweight DocumentMetrics" do
    glb = FacetFixtures.make_sample_glb(tex_width: 64, tex_height: 32)
    doc = Facet::Document.from_glb(glb, source_path: "sample.glb")
    report = Facet::Inspector.inspect(doc)

    summary = Facet::DocumentMetrics.summarize(doc)
    summary.meshes.should eq(report.meshes)
    summary.primitives.should eq(report.primitives)
    summary.draw_calls.should eq(report.draw_calls)
    summary.triangles.should eq(report.triangles)
    summary.vertices.should eq(report.vertices)

    bounded = Facet::DocumentMetrics.summarize(doc, compute_bounds: true)
    bounded.bounds_min.should eq(report.bounds_min)
    bounded.bounds_max.should eq(report.bounds_max)

    Facet::DocumentMetrics.geometry_bytes(doc).should eq(report.byte_breakdown.geometry_bytes)
  end
end
