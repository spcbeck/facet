require "./spec_helper"

private def encode_solid_rgba_png(w : Int32, h : Int32, r : UInt8, g : UInt8, b : UInt8, a : UInt8 = 255_u8) : Bytes
  buf = Bytes.new(w * h * 4)
  (w * h).times do |i|
    off = i * 4
    buf[off] = r
    buf[off + 1] = g
    buf[off + 2] = b
    buf[off + 3] = a
  end
  Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, w, h))
end

private def build_four_material_atlas_glb(dir : String) : String
  io = IO::Memory.new

  # 4 distinct quads (4 vertices + 6 indices each => 16 vertices total)
  positions = [] of {Float32, Float32, Float32}
  uvs = [] of {Float32, Float32}
  4.times do |q|
    ox = (q * 2).to_f32
    positions << {ox, 0.0_f32, 0.0_f32}
    positions << {ox + 1.0_f32, 0.0_f32, 0.0_f32}
    positions << {ox + 1.0_f32, 1.0_f32, 0.0_f32}
    positions << {ox, 1.0_f32, 0.0_f32}
    uvs << {0.0_f32, 0.0_f32}
    uvs << {1.0_f32, 0.0_f32}
    uvs << {1.0_f32, 1.0_f32}
    uvs << {0.0_f32, 1.0_f32}
  end

  positions.each do |(x, y, z)|
    io.write_bytes(x, IO::ByteFormat::LittleEndian)
    io.write_bytes(y, IO::ByteFormat::LittleEndian)
    io.write_bytes(z, IO::ByteFormat::LittleEndian)
  end
  pos_len = positions.size * 12

  uv_off = io.pos
  uvs.each do |(u, v)|
    io.write_bytes(u, IO::ByteFormat::LittleEndian)
    io.write_bytes(v, IO::ByteFormat::LittleEndian)
  end
  uv_len = uvs.size * 8

  idx_offs = [] of Int64
  4.times do |q|
    idx_offs << io.pos
    base = (q * 4).to_u16
    [base, (base + 1).to_u16, (base + 2).to_u16, base, (base + 2).to_u16, (base + 3).to_u16].each do |vi|
      io.write_bytes(vi, IO::ByteFormat::LittleEndian)
    end
  end

  while (io.pos % 4) != 0
    io.write_byte(0_u8)
  end

  # Two real decodable PNGs (varying pixel gradients so --check-textures passes non-flat checks)
  png0_buf = Bytes.new(32 * 32 * 4)
  png1_buf = Bytes.new(32 * 32 * 4)
  (32 * 32).times do |i|
    x = i % 32
    off = i * 4
    png0_buf[off] = (180 + (x % 40)).to_u8
    png0_buf[off + 1] = 40_u8
    png0_buf[off + 2] = 40_u8
    png0_buf[off + 3] = 255_u8

    png1_buf[off] = 40_u8
    png1_buf[off + 1] = (170 + (x % 40)).to_u8
    png1_buf[off + 2] = 60_u8
    png1_buf[off + 3] = 255_u8
  end
  png0 = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(png0_buf, 32, 32))
  png1 = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(png1_buf, 32, 32))

  img0_off = io.pos
  io.write(png0)
  while (io.pos % 4) != 0
    io.write_byte(0_u8)
  end
  img1_off = io.pos
  io.write(png1)
  while (io.pos % 4) != 0
    io.write_byte(0_u8)
  end

  bin = io.to_slice
  bin_path = File.join(dir, "four_mats.bin")
  gltf_path = File.join(dir, "four_mats.gltf")
  glb_path = File.join(dir, "four_mats.glb")
  File.write(bin_path, bin)

  gltf = {
    asset:       {version: "2.0"},
    scene:       0,
    scenes:      [{nodes: [0, 1, 2, 3]}],
    nodes:       [
      {mesh: 0, name: "PartA"},
      {mesh: 1, name: "PartB"},
      {mesh: 2, name: "PartSolid"},
      {mesh: 3, name: "CanopyGlass"},
    ],
    meshes: [
      {name: "M0", primitives: [{attributes: {POSITION: 0, TEXCOORD_0: 1}, indices: 2, material: 0}]},
      {name: "M1", primitives: [{attributes: {POSITION: 0, TEXCOORD_0: 1}, indices: 3, material: 1}]},
      {name: "M2", primitives: [{attributes: {POSITION: 0, TEXCOORD_0: 1}, indices: 4, material: 2}]},
      {name: "M3", primitives: [{attributes: {POSITION: 0, TEXCOORD_0: 1}, indices: 5, material: 3}]},
    ],
    materials: [
      {name: "RedPanel", pbrMetallicRoughness: {baseColorTexture: {index: 0}}},
      {name: "GreenPanel", pbrMetallicRoughness: {baseColorTexture: {index: 1}}},
      {name: "BlueTrim", pbrMetallicRoughness: {baseColorFactor: [0.2, 0.35, 0.85, 1.0], roughnessFactor: 0.4}},
      {name: "Glass", alphaMode: "BLEND", pbrMetallicRoughness: {baseColorFactor: [0.6, 0.8, 1.0, 0.35]}},
    ],
    textures:  [{source: 0}, {source: 1}],
    images:    [
      {bufferView: 6, mimeType: "image/png", name: "red_tex"},
      {bufferView: 7, mimeType: "image/png", name: "green_tex"},
    ],
    accessors: [
      {bufferView: 0, componentType: 5126, count: 16, type: "VEC3", min: [0.0, 0.0, 0.0], max: [7.0, 1.0, 0.0]},
      {bufferView: 1, componentType: 5126, count: 16, type: "VEC2"},
      {bufferView: 2, componentType: 5123, count: 6, type: "SCALAR"},
      {bufferView: 3, componentType: 5123, count: 6, type: "SCALAR"},
      {bufferView: 4, componentType: 5123, count: 6, type: "SCALAR"},
      {bufferView: 5, componentType: 5123, count: 6, type: "SCALAR"},
    ],
    bufferViews: [
      {buffer: 0, byteOffset: 0, byteLength: pos_len},
      {buffer: 0, byteOffset: uv_off, byteLength: uv_len},
      {buffer: 0, byteOffset: idx_offs[0], byteLength: 12},
      {buffer: 0, byteOffset: idx_offs[1], byteLength: 12},
      {buffer: 0, byteOffset: idx_offs[2], byteLength: 12},
      {buffer: 0, byteOffset: idx_offs[3], byteLength: 12},
      {buffer: 0, byteOffset: img0_off, byteLength: png0.size},
      {buffer: 0, byteOffset: img1_off, byteLength: png1.size},
    ],
    buffers: [{uri: "four_mats.bin", byteLength: bin.size}],
  }.to_json

  File.write(gltf_path, gltf)
  Facet.pack(gltf_path, glb_path)
  glb_path
end

describe "Wave B texture ops, orm-unpack, and facet atlas" do
  it "dilates interior pixels outward across transparent gutters with facet tex --dilate" do
    FacetFixtures.with_temp_dir do |dir|
      buf = Bytes.new(16 * 16 * 4, 0_u8)
      (4...12).each do |y|
        (4...12).each do |x|
          off = (y * 16 + x) * 4
          buf[off] = 220_u8
          buf[off + 1] = 80_u8
          buf[off + 2] = 40_u8
          buf[off + 3] = 255_u8
        end
      end
      in_png = File.join(dir, "gutter.png")
      out_png = File.join(dir, "gutter_dilated.png")
      File.write(in_png, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, 16, 16)))

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["tex", in_png, "-o", out_png, "--dilate", "3", "--json"], stdout, stderr)
      code.should eq(0)

      rep = Facet::Transforms::TexReport.from_json(stdout.to_s)
      rep.changed?.should be_true

      dec = Facet::NativeImage.decode_rgba(File.open(out_png, "rb", &.getb_to_end)).not_nil!
      # Pixel at (2, 8) is 2px outside island (x=4..11), so 3px dilation fills it!
      off_near = (8 * 16 + 2) * 4
      dec.pixels[off_near].should eq(220_u8)
      dec.pixels[off_near + 3].should eq(255_u8)
      # Corner (0, 0) is distance 4 from (4,4), still untouched
      dec.pixels[3].should eq(0_u8)
    end
  end

  it "flips normal green channel and converts heightmaps via Scharr gradient" do
    FacetFixtures.with_temp_dir do |dir|
      in_nrm = File.join(dir, "dx_normal.png")
      out_nrm = File.join(dir, "gl_normal.png")
      File.write(in_nrm, encode_solid_rgba_png(8, 8, 128_u8, 200_u8, 255_u8))

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Facet::CLI.run(["tex", in_nrm, "-o", out_nrm, "--flip-normal-y"], stdout, stderr).should eq(0)
      dec = Facet::NativeImage.decode_rgba(File.open(out_nrm, "rb", &.getb_to_end)).not_nil!
      dec.pixels[1].should eq(55_u8)

      # Height ramp (left->right brightness slope) -> tilted -X normal
      h_buf = Bytes.new(16 * 16 * 4)
      16.times do |y|
        16.times do |x|
          off = (y * 16 + x) * 4
          v = (x * 16).clamp(0, 255).to_u8
          h_buf[off] = v
          h_buf[off + 1] = v
          h_buf[off + 2] = v
          h_buf[off + 3] = 255_u8
        end
      end
      in_h = File.join(dir, "height.png")
      out_hn = File.join(dir, "height_normal.png")
      File.write(in_h, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(h_buf, 16, 16)))

      Facet::CLI.run(["tex", in_h, "-o", out_hn, "--height-to-normal", "--normal-strength", "3.0"], stdout, stderr).should eq(0)
      dec_hn = Facet::NativeImage.decode_rgba(File.open(out_hn, "rb", &.getb_to_end)).not_nil!
      center_off = (8 * 16 + 8) * 4
      dec_hn.pixels[center_off].should be < 120_u8     # positive X slope -> -X normal < 128
      dec_hn.pixels[center_off + 2].should be > 180_u8 # Z+ up
    end
  end

  it "swizzles RGBA channels cleanly and unpacks ORM textures" do
    FacetFixtures.with_temp_dir do |dir|
      # ORM input: R=AO(210), G=Roughness(60 => smoothness=195), B=Metallic(240), A=255
      in_orm = File.join(dir, "hull_orm.png")
      File.write(in_orm, encode_solid_rgba_png(8, 8, 210_u8, 60_u8, 240_u8, 255_u8))

      unity_png = File.join(dir, "hull_unity.png")
      back_orm = File.join(dir, "hull_orm_back.png")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Facet::CLI.run(["tex", in_orm, "-o", unity_png, "--swizzle", "orm-to-unity"], stdout, stderr).should eq(0)
      u_dec = Facet::NativeImage.decode_rgba(File.open(unity_png, "rb", &.getb_to_end)).not_nil!
      u_dec.pixels[0].should eq(240_u8) # Metallic
      u_dec.pixels[1].should eq(210_u8) # AO
      u_dec.pixels[2].should eq(0_u8)
      u_dec.pixels[3].should eq(195_u8) # Smoothness (255 - 60)

      Facet::CLI.run(["tex", unity_png, "-o", back_orm, "--swizzle", "unity-to-orm"], stdout, stderr).should eq(0)
      b_dec = Facet::NativeImage.decode_rgba(File.open(back_orm, "rb", &.getb_to_end)).not_nil!
      b_dec.pixels[0].should eq(210_u8) # AO
      b_dec.pixels[1].should eq(60_u8)  # Roughness
      b_dec.pixels[2].should eq(240_u8) # Metallic
      b_dec.pixels[3].should eq(255_u8)

      unpack_dir = File.join(dir, "unpacked")
      u_out = IO::Memory.new
      u_err = IO::Memory.new
      Facet::CLI.run(["orm-pack", "--unpack", in_orm, "-o", unpack_dir, "--prefix", "ship", "--json"], u_out, u_err).should eq(0)
      u_rep = Facet::Transforms::OrmUnpackReport.from_json(u_out.to_s)
      Facet::NativeImage.decode_rgba(File.open(u_rep.ao_output, "rb", &.getb_to_end)).not_nil!.pixels[0].should eq(210_u8)
      Facet::NativeImage.decode_rgba(File.open(u_rep.roughness_output, "rb", &.getb_to_end)).not_nil!.pixels[0].should eq(60_u8)
      Facet::NativeImage.decode_rgba(File.open(u_rep.metallic_output, "rb", &.getb_to_end)).not_nil!.pixels[0].should eq(240_u8)
    end
  end

  it "packs multiple opaque materials into a texture atlas, remaps UVs, and merges draw calls" do
    FacetFixtures.with_temp_dir do |dir|
      in_glb = build_four_material_atlas_glb(dir)
      out_glb = File.join(dir, "atlased.glb")
      out_webp = File.join(dir, "atlased_webp.glb")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["atlas", in_glb, "-o", out_glb, "--padding", "4", "--json"], stdout, stderr)
      code.should eq(0)

      rep = Facet::Transforms::AtlasReport.from_json(stdout.to_s)
      rep.materials_merged.should eq(3)
      rep.materials_skipped.should eq(1)
      rep.draw_calls_before.should eq(4)
      rep.draw_calls_after.should eq(2)
      rep.atlas_images.should eq(2) # BaseColor + ORM (differing roughness/metallic factors)

      chk = Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true, check_textures: true))
      chk.passed?.should be_true
      chk.error_count.should eq(0)

      # Verify remapped UVs sample the original RedPanel, GreenPanel, and BlueTrim pixels in the BaseColor atlas
      doc = Facet.load(out_glb)
      base_bytes = doc.image_bytes(0).not_nil!
      atlas_img = Facet::NativeImage.decode_rgba(base_bytes).not_nil!

      insp = Facet.inspect(out_glb)
      insp.draw_calls.should eq(2)

      saw_red = false
      saw_green = false
      saw_blue = false
      (doc.root.meshes || [] of Facet::Schema::Mesh).each do |m|
        m.primitives.each do |prim|
          mat_idx = prim.material.not_nil!
          next if (doc.root.materials.not_nil![mat_idx].alpha_mode || "OPAQUE") == "BLEND"
          uv_acc = prim.attributes["TEXCOORD_0"].not_nil!
          uv_view = doc.accessor_view(uv_acc).not_nil!
          idx_view = prim.indices.try { |i| doc.accessor_view(i) }.not_nil!
          tri_count = idx_view.count // 3
          tri_count.times do |ti|
            # Check center of every second tri or vertex UVs shrunk inward slightly from edge
            i0 = idx_view.read_index(ti * 3).to_i32
            i1 = idx_view.read_index(ti * 3 + 1).to_i32
            i2 = idx_view.read_index(ti * 3 + 2).to_i32
            u0 = uv_view.read_vec2(i0)
            u1 = uv_view.read_vec2(i1)
            u2 = uv_view.read_vec2(i2)
            cu = ((u0.x + u1.x + u2.x) / 3.0).clamp(0.0, 1.0)
            cv = ((u0.y + u1.y + u2.y) / 3.0).clamp(0.0, 1.0)
            px = (cu * (atlas_img.width - 1)).round.to_i32
            py = (cv * (atlas_img.height - 1)).round.to_i32
            off = (py * atlas_img.width + px) * 4
            r = atlas_img.pixels[off]
            g = atlas_img.pixels[off + 1]
            b = atlas_img.pixels[off + 2]
            saw_red = true if r > 150_u8 && g < 80_u8 && b < 80_u8
            saw_green = true if g > 150_u8 && r < 80_u8 && b < 80_u8
            saw_blue = true if b > 180_u8 && r < 80_u8
          end
        end
      end
      saw_red.should be_true
      saw_green.should be_true
      saw_blue.should be_true

      # Also verify WebP output with EXT_texture_webp passes deep check
      Facet.atlas(in_glb, out_webp, Facet::Transforms::AtlasOptions.new(format: "webp"))
      chk_w = Facet.check(out_webp, Facet::Checker::CheckConfig.new(deep: true, check_textures: true))
      chk_w.passed?.should be_true
    end
  end
end
