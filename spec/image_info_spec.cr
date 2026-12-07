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
end
