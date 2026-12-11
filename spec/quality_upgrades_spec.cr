require "./spec_helper"

describe "Quality and compression upgrades" do
  it "preserves normals and UVs during attribute-aware mesh simplification" do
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
    pos_len = bin.size.to_i32
    rows.times do
      cols.times do |col|
        nx = (-Math.cos(col * 0.5) * 0.05).to_f32
        nz = 1.0_f32
        len = Math.sqrt(nx * nx + nz * nz).to_f32
        bin.write_bytes(nx / len, IO::ByteFormat::LittleEndian)
        bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
        bin.write_bytes(nz / len, IO::ByteFormat::LittleEndian)
      end
    end
    norm_len = bin.size.to_i32 - pos_len
    rows.times do |row|
      cols.times do |col|
        bin.write_bytes((col / 10.0).to_f32, IO::ByteFormat::LittleEndian)
        bin.write_bytes((row / 10.0).to_f32, IO::ByteFormat::LittleEndian)
      end
    end
    uv_len = bin.size.to_i32 - pos_len - norm_len

    indices = [] of UInt16
    (rows - 1).times do |row|
      (cols - 1).times do |col|
        i0 = (row * cols + col).to_u16
        i1 = (i0 + 1).to_u16
        i2 = (i0 + cols).to_u16
        i3 = (i2 + 1).to_u16
        indices << i0 << i1 << i2 << i1 << i3 << i2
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
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2},
            indices: 3
          ),
        ]),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 121, type: "VEC3", min: [0.0, 0.0, -0.1], max: [10.0, 10.0, 0.1]),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 121, type: "VEC3"),
        Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 121, type: "VEC2"),
        Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5123, count: indices.size, type: "SCALAR"),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: pos_len),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: pos_len, byte_length: norm_len),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: pos_len + norm_len, byte_length: uv_len),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: indices.size * 2),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
    )

    doc = Facet::Document.new(root: root, buffers: [buf.as(Bytes?)])
    opts = Facet::Transforms::SimplifyOptions.new(ratio: 0.4, error: 0.05)
    opts.preserve_attributes?.should be_true
    rep = Facet::Transforms::Simplify.apply(doc, opts)

    rep.triangles_before.should eq(200_i64)
    (rep.triangles_after < 200_i64).should be_true
    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end

  it "resizes sRGB textures in linear light vs linear mode for data textures" do
    w = 64
    h = 64
    pixels = Bytes.new(w * h * 4)
    h.times do |y|
      w.times do |x|
        off = (y * w + x) * 4
        v = ((x + y) % 2 == 0) ? 255_u8 : 0_u8
        pixels[off] = v
        pixels[off + 1] = v
        pixels[off + 2] = v
        pixels[off + 3] = 255_u8
      end
    end
    src = Facet::NativeImage::DecodedRGBA.new(pixels, w, h)

    srgb_out = Facet::NativeImage.resize_rgba(src, 16, 16, "lanczos", srgb: true)
    lin_out = Facet::NativeImage.resize_rgba(src, 16, 16, "lanczos", srgb: false)

    # Center pixel of 16x16 checkerboard downscale: linear-light sRGB ~186, gamma-space ~127
    mid_off = (8 * 16 + 8) * 4
    srgb_val = srgb_out.pixels[mid_off].to_i32
    lin_val = lin_out.pixels[mid_off].to_i32
    srgb_val.should be >= 175
    srgb_val.should be <= 200
    lin_val.should be >= 115
    lin_val.should be <= 140
  end

  it "strips alpha to RGB color type 2 for opaque PNGs and keeps RGBA type 6 for transparent PNGs" do
    opaque = Facet::NativeImage::DecodedRGBA.new(Facet::NativeImage.decode_rgba(FacetFixtures.make_pattern_png(32, 32)).not_nil!.pixels, 32, 32)
    png_rgb = Facet::NativeImage.encode_png(opaque)
    # PNG IHDR color type is at byte offset 25 (8 sig + 4 len + 4 "IHDR" + 4 w + 4 h + 1 depth)
    png_rgb[25].should eq(2_u8)
    dec_rgb = Facet::NativeImage.decode_rgba(png_rgb).not_nil!
    dec_rgb.pixels.should eq(opaque.pixels)

    alpha_pixels = opaque.pixels.dup
    alpha_pixels[3] = 128_u8
    png_rgba = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(alpha_pixels, 32, 32))
    png_rgba[25].should eq(6_u8)
    dec_rgba = Facet::NativeImage.decode_rgba(png_rgba).not_nil!
    dec_rgba.pixels.should eq(alpha_pixels)
  end

  it "encodes and round-trips lossy sharp-YUV and lossless WebP" do
    src = Facet::NativeImage.decode_rgba(FacetFixtures.make_pattern_png(32, 32)).not_nil!
    lossy = Facet::NativeImage.encode_webp(src, quality: 85, lossless: false).not_nil!
    lossless = Facet::NativeImage.encode_webp(src, quality: 85, lossless: true).not_nil!

    dec_lossy = Facet::NativeImage.decode_rgba(lossy).not_nil!
    dec_lossy.width.should eq(32)
    dec_lossy.height.should eq(32)

    dec_lossless = Facet::NativeImage.decode_rgba(lossless).not_nil!
    dec_lossless.pixels.should eq(src.pixels)
  end

  it "produces smaller geometry with default reorder + level 3 in MeshoptCompress" do
    cols = 15
    rows = 15
    vcount = cols * rows
    # Deliberately scramble vertex ordering (strided permutation) so Reorder improves delta coding
    perm = Array(Int32).new(vcount) { |i| (i * 73) % vcount }
    inv = Array(Int32).new(vcount, 0)
    perm.each_with_index { |orig, new_i| inv[orig] = new_i }

    bin = IO::Memory.new
    min_x = 0.0
    max_x = (cols - 1).to_f64
    min_y = 0.0
    max_y = (rows - 1).to_f64
    vcount.times do |new_i|
      orig = perm[new_i]
      col = orig % cols
      row = orig // cols
      bin.write_bytes(col.to_f32, IO::ByteFormat::LittleEndian)
      bin.write_bytes(row.to_f32, IO::ByteFormat::LittleEndian)
      bin.write_bytes((Math.sin(col * 0.4) * 0.2).to_f32, IO::ByteFormat::LittleEndian)
    end
    pos_len = bin.size.to_i32

    indices = [] of UInt16
    (rows - 1).times do |row|
      (cols - 1).times do |col|
        i0 = inv[row * cols + col].to_u16
        i1 = inv[row * cols + col + 1].to_u16
        i2 = inv[(row + 1) * cols + col].to_u16
        i3 = inv[(row + 1) * cols + col + 1].to_u16
        indices << i0 << i1 << i2 << i1 << i3 << i2
      end
    end
    idx_off = bin.size.to_i32
    indices.each { |idx| bin.write_bytes(idx, IO::ByteFormat::LittleEndian) }
    buf = bin.to_slice

    build_doc = -> do
      root = Facet::Schema::Root.new(
        scene: 0,
        scenes: [Facet::Schema::Scene.new(nodes: [0])],
        nodes: [Facet::Schema::Node.new(mesh: 0)],
        meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1)])],
        accessors: [
          Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: vcount, type: "VEC3", min: [min_x, min_y, -0.2], max: [max_x, max_y, 0.2]),
          Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5123, count: indices.size, type: "SCALAR"),
        ],
        buffer_views: [
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: pos_len),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: indices.size * 2),
        ],
        buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
      )
      Facet::Document.new(root: root, buffers: [buf.dup.as(Bytes?)])
    end

    doc_default = build_doc.call
    rep_default = Facet::Transforms::MeshoptCompress.apply(doc_default)
    doc_old = build_doc.call
    rep_old = Facet::Transforms::MeshoptCompress.apply(
      doc_old,
      Facet::Transforms::CompressOptions.new(level: 2, reorder: false)
    )

    (rep_default.geometry_bytes_after < rep_old.geometry_bytes_after).should be_true
    Facet::Checker.check_document(doc_default, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end
end
