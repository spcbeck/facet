require "./spec_helper"

describe "Anim, Tangents, and Simplify transforms" do
  it "drops, renames, strips channels, and resamples redundant keyframes in Anim" do
    bin = IO::Memory.new
    # 5 timestamps: 0.0, 0.25, 0.5, 0.75, 1.0
    [0.0_f32, 0.25_f32, 0.5_f32, 0.75_f32, 1.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # Collinear LINEAR translations from (0,0,0) to (4,0,0) -> intermediate 3 keyframes are redundant!
    [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      2.0_f32, 0.0_f32, 0.0_f32,
      3.0_f32, 0.0_f32, 0.0_f32,
      4.0_f32, 0.0_f32, 0.0_f32,
    ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    buf = bin.to_slice

    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0, 1])],
      nodes: [
        Facet::Schema::Node.new(name: "Body"),
        Facet::Schema::Node.new(name: "Canopy"),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 5, type: "SCALAR", min: [0.0], max: [1.0]),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 5, type: "VEC3"),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 20),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 20, byte_length: 60),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
      animations: [
        Facet::Schema::Animation.new(
          name: "idle",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 1, interpolation: "LINEAR")],
          channels: [
            Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation")),
            Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 1, path: "translation")),
          ]
        ),
        Facet::Schema::Animation.new(
          name: "junk_nla",
          samplers: [Facet::Schema::AnimationSampler.new(input: 0, output: 1)],
          channels: [
            Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 1, path: "translation")),
          ]
        ),
      ]
    )

    doc = Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
    rep = Facet::Transforms::Anim.apply(
      doc,
      Facet::Transforms::AnimOptions.new(
        drop_clips: ["junk_nla"],
        rename_clips: {"idle" => "ship_idle"},
        strip_channels: ["idle:Canopy"],
        resample: true
      )
    )

    rep.clips_before.should eq(2)
    rep.clips_after.should eq(1)
    rep.clips_dropped.should eq(1)
    rep.clips_renamed.should eq(1)
    rep.channels_stripped.should eq(1)
    rep.keyframes_after.should eq(2_i64)
    rep.keyframes_removed.should be > 0_i64

    anim = doc.root.animations.not_nil![0]
    anim.name.should eq("ship_idle")
    anim.channels.size.should eq(1)
    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end

  it "generates orthogonalized unit VEC4 TANGENT attributes including degenerate UV fallback" do
    doc = Facet::Document.from_glb(FacetFixtures.make_sample_glb)
    # Attach a normal texture to Mat0
    doc.root.materials.not_nil![0].normal_texture = Facet::Schema::NormalTextureInfo.new(index: 0)

    rep = Facet::Transforms::Tangents.apply(doc)
    rep.primitives_updated.should eq(1)
    rep.vertices_updated.should eq(3_i64)

    prim = doc.root.meshes.not_nil![0].primitives[0]
    tan_id = prim.attributes["TANGENT"].not_nil!
    tan_view = doc.accessor_view(tan_id).not_nil!
    3.times do |i|
      t = tan_view.read_vec4(i)
      len = Math.sqrt(t.x * t.x + t.y * t.y + t.z * t.z)
      len.should be_close(1.0, 1e-4)
      t.w.abs.should eq(1.0)
    end
    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end

  it "simplifies high-poly grid mesh via vendored meshoptimizer and passes deep check" do
    # Build a 10x10 subdivided plane (121 vertices, 200 triangles)
    cols = 11
    rows = 11
    bin = IO::Memory.new
    rows.times do |row|
      cols.times do |col|
        bin.write_bytes(col.to_f32, IO::ByteFormat::LittleEndian)
        bin.write_bytes(row.to_f32, IO::ByteFormat::LittleEndian)
        bin.write_bytes((Math.sin(col * 0.5) * 0.1).to_f32, IO::ByteFormat::LittleEndian)
      end
    end
    indices = [] of UInt16
    (rows - 1).times do |row|
      (cols - 1).times do |col|
        i0 = (row * cols + col).to_u16
        i1 = (i0 + 1).to_u16
        i2 = (i0 + cols).to_u16
        i3 = (i2 + 1).to_u16
        indices << i0 << i1 << i2
        indices << i1 << i3 << i2
      end
    end
    idx_off = bin.size.to_i32
    indices.each { |idx| bin.write_bytes(idx, IO::ByteFormat::LittleEndian) }
    buf = bin.to_slice

    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1),
        ]),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 121, type: "VEC3"),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5123, count: indices.size, type: "SCALAR"),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: idx_off),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: indices.size * 2),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
    )

    doc = Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
    rep = Facet::Transforms::Simplify.apply(
      doc,
      Facet::Transforms::SimplifyOptions.new(ratio: 0.4, error: 0.05)
    )

    rep.triangles_before.should eq(200_i64)
    (rep.triangles_after < 200_i64).should be_true
    (rep.vertices_after < 121_i64).should be_true
    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end
end
