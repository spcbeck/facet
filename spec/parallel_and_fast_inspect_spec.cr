require "./spec_helper"

private def make_anim_test_glb : Bytes
  bin = IO::Memory.new
  # 3 vertices (36 bytes)
  [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each do |v|
    bin.write_bytes(v, IO::ByteFormat::LittleEndian)
  end

  # Input timestamps [0.0, 2.0] (8 bytes)
  in_off = bin.size.to_i32
  [0.0_f32, 2.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  # Cyclic translation VEC3: [0,0,0] -> [0,0,0] (24 bytes)
  tr_cyc_off = bin.size.to_i32
  [0.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  # Cyclic antipodal quaternion rotation VEC4: [0,0,0,1] -> [0,0,0,-1] (32 bytes)
  rot_anti_off = bin.size.to_i32
  [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, -1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  # Non-cyclic translation VEC3: [0,0,0] -> [0,5,0] (24 bytes)
  tr_open_off = bin.size.to_i32
  [0.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 5.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  buf = bin.to_slice
  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0, 1])],
    nodes: [
      Facet::Schema::Node.new(name: "WingPivot", mesh: 0),
      Facet::Schema::Node.new(name: "CanopyPivot"),
    ],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "Hull",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0})]
      ),
    ],
    materials: [Facet::Schema::Material.new(name: "Alloy")],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 2, type: "SCALAR", min: [0.0], max: [2.0]),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 2, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5126, count: 2, type: "VEC4"),
      Facet::Schema::Accessor.new(buffer_view: 4, component_type: 5126, count: 2, type: "VEC3"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: in_off, byte_length: 8),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: tr_cyc_off, byte_length: 24),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: rot_anti_off, byte_length: 32),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: tr_open_off, byte_length: 24),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    animations: [
      Facet::Schema::Animation.new(
        name: "idle_loop",
        samplers: [
          Facet::Schema::AnimationSampler.new(input: 1, output: 2),
          Facet::Schema::AnimationSampler.new(input: 1, output: 3),
        ],
        channels: [
          Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation")),
          Facet::Schema::AnimationChannel.new(sampler: 1, target: Facet::Schema::AnimationChannelTarget.new(node: 1, path: "rotation")),
        ]
      ),
      Facet::Schema::Animation.new(
        name: "open_hatch",
        samplers: [Facet::Schema::AnimationSampler.new(input: 1, output: 4)],
        channels: [
          Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 1, path: "translation")),
          Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation")),
        ]
      ),
    ]
  )

  out_io = IO::Memory.new
  Facet::GLB::Writer.write(out_io, root.to_json.to_slice, buf)
  out_io.to_slice
end

describe "Parallel execution and fast animation inspection" do
  it "maps items in deterministic order across worker counts" do
    Facet::Parallel.map([] of Int32, jobs: 4) { |x| x * 2 }.should eq([] of Int32)

    input = (1..25).to_a
    seq = Facet::Parallel.map(input, jobs: 1) { |x| x * x }
    par = Facet::Parallel.map(input, jobs: 4) { |x| x * x }
    expected = input.map { |x| x * x }

    seq.should eq(expected)
    par.should eq(expected)
  end

  it "reuses the execution context pool cleanly across varying job counts" do
    input = (1..20).to_a
    expected = input.map { |x| x + 1 }

    Facet::Parallel.map(input, jobs: 2) { |x| x + 1 }.should eq(expected)
    Facet::Parallel.map(input, jobs: 4) { |x| x + 1 }.should eq(expected)
    Facet::Parallel.map(input, jobs: 2) { |x| x + 1 }.should eq(expected)
  end

  it "handles nested Parallel.map calls deterministically without deadlocking" do
    outer = (1..4).to_a
    nested = Facet::Parallel.map(outer, jobs: 4) do |row|
      Facet::Parallel.map((1..5).to_a, jobs: 4) { |col| row * 10 + col }
    end
    nested.should eq([
      [11, 12, 13, 14, 15],
      [21, 22, 23, 24, 25],
      [31, 32, 33, 34, 35],
      [41, 42, 43, 44, 45],
    ])
  end

  it "encodes opaque and semi-transparent RGBA images via libwebp in lossy and lossless modes" do
    if Facet::NativeImage.has_libwebp?
      w = 8
      h = 8
      opaque_pixels = Bytes.new(w * h * 4)
      alpha_pixels = Bytes.new(w * h * 4)
      (w * h).times do |i|
        base = i * 4
        r = ((i * 19) % 256).to_u8
        g = ((i * 37) % 256).to_u8
        b = ((i * 53) % 256).to_u8
        opaque_pixels[base] = r
        opaque_pixels[base + 1] = g
        opaque_pixels[base + 2] = b
        opaque_pixels[base + 3] = 255_u8

        alpha_pixels[base] = r
        alpha_pixels[base + 1] = g
        alpha_pixels[base + 2] = b
        alpha_pixels[base + 3] = (i < 32 ? 64_u8 : 255_u8)
      end

      opaque_img = Facet::NativeImage::DecodedRGBA.new(opaque_pixels, w, h)
      alpha_img = Facet::NativeImage::DecodedRGBA.new(alpha_pixels, w, h)

      [false, true].each do |lossless|
        enc_opaque = Facet::NativeImage.encode_webp(opaque_img, quality: 85, lossless: lossless).not_nil!
        dec_opaque = Facet::NativeImage.decode_rgba(enc_opaque).not_nil!
        dec_opaque.width.should eq(w)
        dec_opaque.height.should eq(h)
        (w * h).times do |i|
          dec_opaque.pixels[i * 4 + 3].should eq(255_u8)
        end

        enc_alpha = Facet::NativeImage.encode_webp(alpha_img, quality: 85, lossless: lossless).not_nil!
        dec_alpha = Facet::NativeImage.decode_rgba(enc_alpha).not_nil!
        dec_alpha.width.should eq(w)
        dec_alpha.height.should eq(h)
        dec_alpha.pixels[3].should be < 200_u8
      end
    end
  end

  it "matches full Inspector on animations, cyclicity (including antipodal quats), and overlaps" do
    FacetFixtures.with_temp_dir do |dir|
      glb_path = File.join(dir, "anim_ship.glb")
      File.write(glb_path, make_anim_test_glb)

      full_rep = Facet.inspect(glb_path)
      fast_rep = Facet::Inspector.inspect_animations_fast(glb_path)

      fast_rep.triangles.should eq(full_rep.triangles)
      fast_rep.node_names.should eq(full_rep.node_names)
      fast_rep.material_names.should eq(full_rep.material_names)
      fast_rep.animation_overlaps.should eq(full_rep.animation_overlaps)
      fast_rep.animation_overlaps.size.should eq(1)
      fast_rep.animation_overlaps[0].clips.should eq(["idle_loop", "open_hatch"])

      fast_rep.animation_summaries.size.should eq(2)
      fast_rep.animation_summaries[0].name.should eq("idle_loop")
      fast_rep.animation_summaries[0].cyclic?.should be_true
      fast_rep.animation_summaries[1].name.should eq("open_hatch")
      fast_rep.animation_summaries[1].cyclic?.should be_false
      fast_rep.animation_summaries.should eq(full_rep.animation_summaries)
    end
  end

  it "supports CLI --animations-only and --jobs N flags on inspect and check" do
    FacetFixtures.with_temp_dir do |dir|
      a_path = File.join(dir, "a.glb")
      b_path = File.join(dir, "b.glb")
      File.write(a_path, make_anim_test_glb)
      File.write(b_path, FacetFixtures.make_sample_glb)

      stdout = IO::Memory.new
      stderr = IO::Memory.new

      rc1 = Facet::CLI.run(["inspect", dir, "--animations-only", "--jobs", "2", "--json"], stdout, stderr)
      rc1.should eq(0)
      stderr.to_s.should be_empty
      insp_json = JSON.parse(stdout.to_s)
      insp_json["total_files"].as_i.should eq(2)

      stdout.clear
      stderr.clear
      rc2 = Facet::CLI.run(["check", dir, "--deep", "--jobs", "2", "--json"], stdout, stderr)
      rc2.should eq(0)
      stderr.to_s.should be_empty
      chk_json = JSON.parse(stdout.to_s)
      chk_json["passed"].as_bool.should be_true
      chk_json["passed_files"].as_i.should eq(2)
    end
  end
end
