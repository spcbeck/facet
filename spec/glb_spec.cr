require "./spec_helper"

describe Facet::GLB do
  it "round-trips JSON and BIN chunks with proper 4-byte alignment" do
    json = %({"asset":{"version":"2.0"}}).to_slice # 25 bytes -> pads with 3 spaces to 28
    bin = Bytes[1, 2, 3, 4, 5]                     # 5 bytes -> pads with 3 zeroes to 8

    glb = Facet::GLB::Writer.to_bytes(json, bin)
    Facet::GLB.glb?(glb).should be_true
    (glb.size % 4).should eq(0)

    container = Facet::GLB::Reader.read(glb)
    String.new(container.json_bytes).strip.should eq(String.new(json))
    # Padding bytes on JSON should be spaces (0x20)
    container.json_bytes[-1].should eq(0x20_u8)

    parsed_bin = container.bin_bytes.not_nil!
    parsed_bin[0, 5].should eq(bin)
    parsed_bin[5, 3].should eq(Bytes[0, 0, 0])
  end

  it "preserves unknown extensions and extras without emitting null fields" do
    glb = FacetFixtures.make_sample_glb
    doc = Facet::Document.from_glb(glb)

    doc.root.extensions.not_nil!["CUSTOM_test_ext"]["enabled"].as_bool.should be_true
    doc.root.extras.not_nil!["author"].as_s.should eq("facet")
    doc.root.nodes.not_nil![0].extras.not_nil!["tag"].as_s.should eq("hero")

    serialized = doc.root.to_json
    parsed = JSON.parse(serialized)
    parsed["cameras"]?.should be_nil
    parsed["skins"]?.should be_nil
    parsed["extensions"]["CUSTOM_test_ext"]["enabled"].as_bool.should be_true
  end

  it "raises Facet::ParseError on corrupt or truncated GLB files" do
    expect_raises(Facet::ParseError) do
      Facet::GLB::Reader.read(Bytes[1, 2, 3])
    end

    bad_magic = Bytes.new(20, 0_u8)
    expect_raises(Facet::ParseError) do
      Facet::GLB::Reader.read(bad_magic)
    end

    # Valid header, wrong first chunk type
    bad_chunk = IO::Memory.new
    bad_chunk.write_bytes(Facet::GLB::MAGIC, IO::ByteFormat::LittleEndian)
    bad_chunk.write_bytes(2_u32, IO::ByteFormat::LittleEndian)
    bad_chunk.write_bytes(24_u32, IO::ByteFormat::LittleEndian)
    bad_chunk.write_bytes(4_u32, IO::ByteFormat::LittleEndian)
    bad_chunk.write_bytes(Facet::GLB::CHUNK_BIN, IO::ByteFormat::LittleEndian)
    bad_chunk.write(Bytes[0, 0, 0, 0])
    expect_raises(Facet::ParseError) do
      Facet::GLB::Reader.read(bad_chunk.to_slice)
    end
  end
end
