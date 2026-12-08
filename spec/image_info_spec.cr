require "./spec_helper"

describe Facet::ImageInfo do
  it "sniffs PNG dimensions and power-of-two" do
    bytes = FacetFixtures.make_png(512, 256)
    info = Facet::ImageInfo.inspect(bytes)
    info.mime_type.should eq("image/png")
    info.width.should eq(512)
    info.height.should eq(256)
    info.power_of_two?.should be_true
    info.estimated_vram_bytes.should eq(512_i64 * 256_i64 * 4_i64)
  end

  it "sniffs JPEG SOF0 dimensions and detects non-POT" do
    bytes = FacetFixtures.make_jpeg(300, 200)
    info = Facet::ImageInfo.inspect(bytes)
    info.mime_type.should eq("image/jpeg")
    info.width.should eq(300)
    info.height.should eq(200)
    info.power_of_two?.should be_false
    info.estimated_vram_bytes.should eq(300_i64 * 200_i64 * 4_i64)
  end

  it "sniffs WebP VP8, VP8L, and VP8X dimensions" do
    vp8 = Facet::ImageInfo.inspect(FacetFixtures.make_webp_vp8(640, 480))
    vp8.mime_type.should eq("image/webp")
    vp8.width.should eq(640)
    vp8.height.should eq(480)

    vp8l = Facet::ImageInfo.inspect(FacetFixtures.make_webp_vp8l(128, 256))
    vp8l.mime_type.should eq("image/webp")
    vp8l.width.should eq(128)
    vp8l.height.should eq(256)
    vp8l.power_of_two?.should be_true

    vp8x = Facet::ImageInfo.inspect(FacetFixtures.make_webp_vp8x(1920, 1080))
    vp8x.mime_type.should eq("image/webp")
    vp8x.width.should eq(1920)
    vp8x.height.should eq(1080)
  end

  it "sniffs KTX2 dimensions and estimates VRAM as compressed byte_size" do
    bytes = FacetFixtures.make_ktx2(1024, 1024)
    info = Facet::ImageInfo.inspect(bytes)
    info.mime_type.should eq("image/ktx2")
    info.width.should eq(1024)
    info.height.should eq(1024)
    info.power_of_two?.should be_true
    info.estimated_vram_bytes.should eq(bytes.size.to_i64)
  end

  it "handles truncated or unknown payloads safely" do
    info = Facet::ImageInfo.inspect(Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    info.mime_type.should eq("image/png")
    info.width.should be_nil
    info.height.should be_nil
    info.power_of_two?.should be_nil

    unknown = Facet::ImageInfo.inspect(Bytes[1, 2, 3, 4], fallback_mime: "image/custom")
    unknown.mime_type.should eq("image/custom")
    unknown.width.should be_nil
  end

  it "parses ImageFormat, ResizeFilter, and Ktx2Mode domain enums" do
    Facet::ImageFormat.parse("JPG").should eq(Facet::ImageFormat::Jpeg)
    Facet::ImageFormat.parse("webp").mime_type.should eq("image/webp")
    Facet::ImageFormat.parse("ktx2").extension.should eq(".ktx2")
    Facet::ImageFormat.from_extension(".jpeg").should eq(Facet::ImageFormat::Jpeg)
    expect_raises(Facet::ValidationError) { Facet::ImageFormat.parse("ktx2", allow_ktx2: false) }
    expect_raises(Facet::ValidationError) { Facet::ImageFormat.parse("bmp") }

    Facet::ResizeFilter.parse("Bilinear").filter_id.should eq(1)
    Facet::ResizeFilter.parse("nearest").filter_id.should eq(3)
    expect_raises(Facet::ValidationError) { Facet::ResizeFilter.parse("cubic") }

    Facet::Ktx2Mode.parse("auto").uastc?(false).should be_false
    Facet::Ktx2Mode.parse("auto").uastc?(true).should be_true
    Facet::Ktx2Mode.parse("uastc").uastc?(false).should be_true
    Facet::Ktx2Mode.parse("etc1s").uastc?(true).should be_false
    expect_raises(Facet::ValidationError) { Facet::Ktx2Mode.parse("astc") }
  end

  it "round-trips Schema::Extensions helpers for meshopt and texture extensions" do
    bv = Facet::Schema::BufferView.new(buffer: 1, byte_offset: 0, byte_length: 48)
    m_ext = Facet::Schema::Extensions::MeshoptCompression.new(
      buffer: 0,
      byte_offset: 16,
      byte_length: 24,
      byte_stride: 12,
      count: 4,
      mode: "ATTRIBUTES",
      filter: "OCTAHEDRAL"
    )
    Facet::Schema::Extensions.set_meshopt!(bv, m_ext)
    Facet::Schema::Extensions.meshopt_view?(bv).should be_true

    parsed = Facet::Schema::Extensions::MeshoptCompression.from_view(bv).not_nil!
    parsed.buffer.should eq(0)
    parsed.byte_offset.should eq(16)
    parsed.filter.should eq("OCTAHEDRAL")
    parsed.with_buffer(2, 64).byte_offset.should eq(64)

    fb = Facet::Schema::Buffer.new(byte_length: 48, extensions: Facet::Schema::Extensions.meshopt_fallback_buffer_ext)
    Facet::Schema::Extensions.meshopt_fallback_buffer?(fb).should be_true

    tex = Facet::Schema::Texture.new(source: 0)
    root = Facet::Schema::Root.new(textures: [tex])
    Facet::Schema::Extensions.set_texture_mime_extension!(tex, 0, "image/webp")
    tex.source.should be_nil
    Facet::Schema::Extensions.texture_effective_source(tex).should eq(0)
    Facet::Schema::Extensions.sync_root_texture_extensions!(root)
    root.extensions_used.not_nil!.should contain("EXT_texture_webp")

    Facet::Schema::Extensions.set_texture_mime_extension!(tex, 0, "image/ktx2")
    Facet::Schema::Extensions.sync_root_texture_extensions!(root)
    root.extensions_used.not_nil!.should_not contain("EXT_texture_webp")
    root.extensions_used.not_nil!.should contain("KHR_texture_basisu")
    root.extensions_required.not_nil!.should contain("KHR_texture_basisu")

    Facet::Schema::Extensions.set_texture_mime_extension!(tex, 0, "image/png")
    Facet::Schema::Extensions.sync_root_texture_extensions!(root)
    tex.source.should eq(0)
    root.extensions_used.should be_nil
    root.extensions_required.should be_nil
  end
end
