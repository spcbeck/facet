require "./spec_helper"

describe "External URI path traversal protection" do
  it "allows safe relative URIs within base directory" do
    FacetFixtures.with_temp_dir do |dir|
      base_abs = File.expand_path(dir)
      Facet::Document.resolve_uri_path(dir, "mesh.bin").should eq(File.join(base_abs, "mesh.bin"))
      Facet::Document.resolve_uri_path(dir, "textures/albedo.png").should eq(File.join(base_abs, "textures", "albedo.png"))
      Facet::Document.resolve_uri_path(dir, "sub/../textures/albedo.png").should eq(File.join(base_abs, "textures", "albedo.png"))
      Facet::Document.resolve_uri_path(dir, "my%20tex.png").should eq(File.join(base_abs, "my tex.png"))
    end
  end

  it "rejects traversal, scheme, absolute, null-byte, prefix-sibling, and external symlink URIs" do
    FacetFixtures.with_temp_dir do |parent|
      asset_dir = File.join(parent, "asset")
      evil_dir = File.join(parent, "asset_evil")
      Dir.mkdir_p(asset_dir)
      Dir.mkdir_p(evil_dir)

      secret_bin = File.join(parent, "secret.bin")
      File.write(secret_bin, "SECRET")
      File.write(File.join(evil_dir, "secret.bin"), "EVIL")

      link_path = File.join(asset_dir, "linked_secret.bin")
      symlink_created = true
      {% if flag?(:win32) %}
        begin
          File.symlink(secret_bin, link_path)
        rescue File::Error
          symlink_created = false
        end
      {% else %}
        File.symlink(secret_bin, link_path)
      {% end %}

      bad_uris = [
        "../secret.bin",
        "%2e%2e%2fsecret.bin",
        "/etc/passwd",
        "file:///etc/passwd",
        "https://example.com/a.png",
        "a%00b.bin",
        "../asset_evil/secret.bin",
      ]
      bad_uris << "linked_secret.bin" if symlink_created

      bad_uris.each do |uri|
        expect_raises(Facet::ValidationError) do
          Facet::Document.resolve_uri_path(asset_dir, uri)
        end
      end
    end
  end

  it "blocks traversal URIs in Document.load, external_dependencies, and image_bytes" do
    FacetFixtures.with_temp_dir do |parent|
      asset_dir = File.join(parent, "model")
      Dir.mkdir_p(asset_dir)
      secret_bin = File.join(parent, "outside.bin")
      secret_png = File.join(parent, "outside.png")
      File.write(secret_bin, Bytes[1, 2, 3, 4])
      File.write(secret_png, FacetFixtures.make_png(4, 4))

      gltf_path = File.join(asset_dir, "evil.gltf")
      File.write(gltf_path, <<-JSON)
        {
          "asset": { "version": "2.0" },
          "buffers": [{ "uri": "../outside.bin", "byteLength": 4 }],
          "images": [{ "uri": "../outside.png" }]
        }
        JSON

      expect_raises(Facet::ValidationError) do
        Facet::Document.load(gltf_path, strict: true)
      end

      expect_raises(Facet::ValidationError) do
        Facet::Document.external_dependencies(gltf_path)
      end

      doc = Facet::Document.load(gltf_path, strict: false)
      doc.buffer_bytes(0).should be_nil
      doc.image_bytes(0, strict: false).should be_nil

      expect_raises(Facet::ValidationError) do
        doc.image_bytes(0, strict: true)
      end
    end
  end

  it "reports UNSAFE_URI errors in Checker without crashing or reading external files" do
    FacetFixtures.with_temp_dir do |parent|
      asset_dir = File.join(parent, "model")
      Dir.mkdir_p(asset_dir)
      File.write(File.join(parent, "outside.bin"), Bytes[1, 2, 3, 4])
      File.write(File.join(parent, "outside.png"), FacetFixtures.make_png(4, 4))

      gltf_path = File.join(asset_dir, "evil.gltf")
      File.write(gltf_path, <<-JSON)
        {
          "asset": { "version": "2.0" },
          "buffers": [{ "uri": "../outside.bin", "byteLength": 4 }],
          "images": [{ "uri": "%2e%2e/outside.png" }]
        }
        JSON

      res = Facet::Checker.check(gltf_path)
      res.passed?.should be_false
      res.issues.any? { |i| i.code == "UNSAFE_URI" && i.path == "buffers[0].uri" }.should be_true
      res.issues.any? { |i| i.code == "UNSAFE_URI" && i.path == "images[0].uri" }.should be_true
    end
  end
end
