require "./spec_helper"

private def make_textured_png(width : Int32, height : Int32, seed_offset : Int32 = 0) : Bytes
  buf = Bytes.new(width * height * 4)
  (0...height).each do |y|
    (0...width).each do |x|
      v1 = (::Math.sin((x + seed_offset) * 0.23) * ::Math.cos((y + seed_offset) * 0.19) * 90.0 + 128.0).to_i
      v2 = (::Math.sin((x * 0.13 + y * 0.29 + seed_offset)) * 80.0 + 128.0).to_i
      n = (((x * 197 + y * 313 + seed_offset * 419) ^ ((x &* 37) + (y &* 59))) & 0x3F)
      off = (y * width + x) * 4
      buf[off] = (v1 + n).clamp(0, 255).to_u8
      buf[off + 1] = (v2 + (n // 2)).clamp(0, 255).to_u8
      buf[off + 2] = (((v1 + v2) // 2) + (63 - n)).clamp(0, 255).to_u8
      buf[off + 3] = 255_u8
    end
  end
  Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, width, height))
end

private def make_rich_mesh_glb(tex_width : Int32 = 64, tex_height : Int32 = 64) : Bytes
  bin = IO::Memory.new
  grid_n = 11

  positions = [] of Float32
  normals = [] of Float32
  tangents = [] of Float32
  uvs = [] of Float32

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

      nx = -::Math.cos(fx * 0.5).to_f32 * 0.05_f32
      ny = 0.0_f32
      nz = 1.0_f32
      len = ::Math.sqrt(nx * nx + ny * ny + nz * nz).to_f32
      normals << (nx / len) << (ny / len) << (nz / len)

      tangents << (1.0_f32) << 0.0_f32 << 0.0_f32 << 1.0_f32
      uvs << (ix.to_f32 / 10.0_f32) << (iy.to_f32 / 10.0_f32)
    end
  end

  pos_off = 0
  positions.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  norm_off = bin.size.to_i32
  normals.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  tan_off = bin.size.to_i32
  tangents.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  uv_off = bin.size.to_i32
  uvs.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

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
  indices.each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end

  # Anim keyframes for AnimatedNode
  anim_in_off = bin.size.to_i32
  [0.0_f32, 1.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  anim_out_off = bin.size.to_i32
  [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }

  color_png = make_textured_png(tex_width, tex_height, 0)
  color_off = bin.size.to_i32
  bin.write(color_png)
  while bin.size % 4 != 0
    bin.write_byte(0_u8)
  end

  normal_png = make_textured_png(tex_width, tex_height, 97)
  normal_off = bin.size.to_i32
  bin.write(normal_png)
  buf = bin.to_slice

  v_count = grid_n * grid_n
  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0, 1, 2])],
    nodes: [
      Facet::Schema::Node.new(name: "StaticHull", mesh: 0, translation: [1.0, 2.0, 3.0]),
      Facet::Schema::Node.new(name: "AnimatedDoor", mesh: 1, translation: [-5.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "ParentWithSocket", mesh: 1, children: [3]),
      Facet::Schema::Node.new(name: "HardpointSocket", translation: [0.0, 1.0, 0.0]),
    ],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "StaticMesh",
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0, "NORMAL" => 1, "TANGENT" => 2, "TEXCOORD_0" => 3},
            indices: 4,
            material: 0
          ),
        ]
      ),
      Facet::Schema::Mesh.new(
        name: "SharedAnimMesh",
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 5, "NORMAL" => 6, "TEXCOORD_0" => 7},
            indices: 4,
            material: 1
          ),
        ]
      ),
    ],
    materials: [
      Facet::Schema::Material.new(
        name: "HullPBR",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0)
        ),
        normal_texture: Facet::Schema::NormalTextureInfo.new(index: 1)
      ),
      Facet::Schema::Material.new(name: "AnimPlainMat"),
    ],
    textures: [
      Facet::Schema::Texture.new(source: 0),
      Facet::Schema::Texture.new(source: 1),
    ],
    images: [
      Facet::Schema::Image.new(name: "albedo", buffer_view: 8, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "normal", buffer_view: 9, mime_type: "image/png"),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: v_count, type: "VEC3", min: [0.0, 0.0, min_z.to_f64], max: [10.0, 10.0, max_z.to_f64]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: v_count, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: v_count, type: "VEC4"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5126, count: v_count, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 4, component_type: 5123, count: indices.size, type: "SCALAR"),
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: v_count, type: "VEC3", min: [0.0, 0.0, min_z.to_f64], max: [10.0, 10.0, max_z.to_f64]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: v_count, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5126, count: v_count, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 5, component_type: 5126, count: 2, type: "SCALAR", min: [0.0], max: [1.0]),
      Facet::Schema::Accessor.new(buffer_view: 6, component_type: 5126, count: 2, type: "VEC3"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: pos_off, byte_length: norm_off - pos_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: norm_off, byte_length: tan_off - norm_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: tan_off, byte_length: uv_off - tan_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: uv_off, byte_length: idx_off - uv_off),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: indices.size * 2),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: anim_in_off, byte_length: 8),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: anim_out_off, byte_length: 24),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 4), # unused padding view pruned
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: color_off, byte_length: color_png.size),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: normal_off, byte_length: normal_png.size),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    animations: [
      Facet::Schema::Animation.new(
        name: "DoorSlide",
        samplers: [Facet::Schema::AnimationSampler.new(input: 8, output: 9)],
        channels: [Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 1, path: "translation"))]
      ),
    ]
  )

  out_io = IO::Memory.new
  Facet::GLB::Writer.write(out_io, root.to_json.to_slice, buf)
  out_io.to_slice
end

describe "NativeImage, Quantize, and MeshoptCompress" do
  it "decodes, SIMD-resizes, and encodes PNG, JPEG, and lossy/lossless WebP via C library" do
    Facet::NativeImage.has_libwebp?.should be_true

    png = make_textured_png(64, 64)
    dec = Facet::NativeImage.decode_rgba(png).not_nil!
    dec.width.should eq(64)
    dec.height.should eq(64)

    resized = Facet::NativeImage.resize_rgba(dec, 32, 32, "lanczos")
    resized.width.should eq(32)
    resized.height.should eq(32)

    out_png = Facet::NativeImage.encode_png(resized)
    Facet::ImageInfo.inspect(out_png).mime_type.should eq("image/png")

    out_jpg = Facet::NativeImage.encode_jpeg(resized, 80)
    Facet::ImageInfo.inspect(out_jpg).mime_type.should eq("image/jpeg")

    lossy_webp = Facet::NativeImage.encode_webp(resized, 75, lossless: false).not_nil!
    lossless_webp = Facet::NativeImage.encode_webp(resized, 75, lossless: true).not_nil!
    Facet::ImageInfo.inspect(lossy_webp).mime_type.should eq("image/webp")
    Facet::ImageInfo.inspect(lossless_webp).mime_type.should eq("image/webp")
    (lossy_webp.size < out_png.size).should be_true

    # Round-trip decode WebP
    redec = Facet::NativeImage.decode_rgba(lossless_webp).not_nil!
    redec.width.should eq(32)
    redec.height.should eq(32)
    redec.pixels.should eq(resized.pixels)
  end

  it "converts color textures to lossy WebP and data textures to lossless WebP with --lossless-data" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "rich.glb")
      out_glb = File.join(dir, "webp.glb")
      File.write(src_glb, make_rich_mesh_glb(128, 128))

      doc = Facet.load(src_glb)
      rep = Facet::Transforms::Resize.apply(
        doc,
        Facet::Transforms::ResizeOptions.new(format: "webp", quality: 75, filter: "bilinear", lossless_data: true)
      )
      rep.images_resized.should eq(2)
      # Color (albedo) should shrink aggressively via lossy WebP vs PNG, while lossless WebP normal retains exact pixels
      (rep.images[0].new_bytes < rep.images[0].old_bytes).should be_true
      rep.images[0].new_mime.should eq("image/webp")
      rep.images[1].new_mime.should eq("image/webp")

      Facet::Packer.save_document(doc, out_glb)
      reloaded = Facet.load(out_glb)
      normal_bytes = reloaded.image_bytes(1).not_nil!
      decoded_norm = Facet::NativeImage.decode_rgba(normal_bytes).not_nil!
      orig_norm = Facet::NativeImage.decode_rgba(make_textured_png(128, 128, 97)).not_nil!
      decoded_norm.pixels.should eq(orig_norm.pixels)

      Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end

  it "quantizes static leaf positions, normals, tangents, and UVs while preserving animated nodes, sockets, and bounds" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "rich.glb")
      out_glb = File.join(dir, "quant.glb")
      File.write(src_glb, make_rich_mesh_glb(32, 32))

      before_insp = Facet.inspect(src_glb)
      rep = Facet.quantize(src_glb, out_glb)

      # Only StaticHull's position accessor is safe for position quantization; SharedAnimMesh is on AnimatedDoor + ParentWithSocket
      rep.positions_quantized.should eq(1)
      (rep.normals_quantized >= 1).should be_true
      rep.tangents_quantized.should eq(1)
      (rep.uvs_quantized >= 1).should be_true
      (rep.bytes_after < rep.bytes_before).should be_true

      q_doc = Facet.load(out_glb)
      q_doc.root.extensions_used.not_nil!.should contain("KHR_mesh_quantization")
      q_doc.root.extensions_required.not_nil!.should contain("KHR_mesh_quantization")

      static_mesh = q_doc.root.meshes.not_nil![0]
      pos_acc = q_doc.root.accessors.not_nil![static_mesh.primitives[0].attributes["POSITION"]]
      pos_acc.component_type.should eq(Facet::AccessorView::UNSIGNED_SHORT)
      norm_acc = q_doc.root.accessors.not_nil![static_mesh.primitives[0].attributes["NORMAL"]]
      norm_acc.component_type.should eq(Facet::AccessorView::BYTE)
      norm_acc.normalized.should be_true

      # Animated & parent socket nodes keep original transforms
      anim_node = q_doc.root.nodes.not_nil![1]
      anim_node.translation.should eq([-5.0, 0.0, 0.0])
      socket_node = q_doc.root.nodes.not_nil![3]
      socket_node.translation.should eq([0.0, 1.0, 0.0])

      after_insp = Facet.inspect(out_glb)
      before_dims = before_insp.dimensions.not_nil!
      after_dims = after_insp.dimensions.not_nil!
      3.times do |i|
        (before_dims[i] - after_dims[i]).abs.should be < 1e-2
      end

      Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
    end
  end

  it "compresses geometry with EXT_meshopt_compression and round-trips cleanly through save/load/check" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "rich.glb")
      out_glb = File.join(dir, "comp.glb")
      File.write(src_glb, make_rich_mesh_glb(32, 32))

      rep = Facet.compress(src_glb, out_glb)
      (rep.views_compressed > 0).should be_true
      (rep.geometry_bytes_after < rep.geometry_bytes_before).should be_true

      reloaded = Facet.load(out_glb)
      reloaded.root.extensions_used.not_nil!.should contain("EXT_meshopt_compression")
      reloaded.root.extensions_required.not_nil!.should contain("EXT_meshopt_compression")
      reloaded.root.buffers.not_nil!.size.should eq(2)
      Facet::Document.meshopt_fallback_buffer?(reloaded.root.buffers.not_nil![1]).should be_true

      # Decoding compressed POSITION accessor works seamlessly
      static_pos_idx = reloaded.root.meshes.not_nil![0].primitives[0].attributes["POSITION"]
      pos_view = reloaded.accessor_view(static_pos_idx).not_nil!
      pos_view.count.should eq(121)

      chk = Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true, strict: true))
      chk.passed?.should be_true
      chk.error_count.should eq(0)
    end
  end

  it "supports CLI invocations for quantize, compress, and resize --format webp --lossless-data" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "rich.glb")
      File.write(src_glb, make_rich_mesh_glb(32, 32))

      stdout = IO::Memory.new
      stderr = IO::Memory.new

      q_out = File.join(dir, "q_cli.glb")
      rc1 = Facet::CLI.run(["quantize", src_glb, "-o", q_out, "--json"], stdout, stderr)
      rc1.should eq(0)
      stderr.to_s.should be_empty

      stdout.clear
      stderr.clear
      c_out = File.join(dir, "c_cli.glb")
      rc2 = Facet::CLI.run(["compress", src_glb, "-o", c_out, "--json"], stdout, stderr)
      rc2.should eq(0)
      stderr.to_s.should be_empty
      (JSON.parse(stdout.to_s)["views_compressed"].as_i > 0).should be_true

      stdout.clear
      stderr.clear
      w_out = File.join(dir, "w_cli.glb")
      rc3 = Facet::CLI.run(["resize", src_glb, "-o", w_out, "--format", "webp", "--quality", "80", "--lossless-data", "--json"], stdout, stderr)
      rc3.should eq(0)
      stderr.to_s.should be_empty
      JSON.parse(stdout.to_s)["images_resized"].as_i.should eq(2)
    end
  end
end
