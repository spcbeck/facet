require "./spec_helper"

describe Facet::Packer do
  it "packs external .gltf + .bin + .png into self-contained .glb" do
    FacetFixtures.with_temp_dir do |dir|
      gltf_path = FacetFixtures.write_external_gltf(dir, tex_width: 32, tex_height: 32)
      glb_path = File.join(dir, "packed.glb")

      res = Facet::Packer.pack(gltf_path, glb_path)
      res.images_embedded.should eq(1)
      res.buffers_merged.should eq(1)
      File.exists?(glb_path).should be_true

      # Load packed GLB independently after deleting source directory references
      doc = Facet::Document.load(glb_path)
      doc.format.should eq(:glb)
      doc.root.images.not_nil![0].uri.should be_nil
      doc.root.images.not_nil![0].buffer_view.should_not be_nil
      doc.image_info(0).not_nil!.width.should eq(32)
      doc.accessor_view(0).not_nil!.read_vec3(1).should eq(Facet::Math::Vec3.new(2.0, 0.0, 0.0))
    end
  end

  it "packs data-URI .gltf into .glb" do
    FacetFixtures.with_temp_dir do |dir|
      gltf_path = FacetFixtures.write_data_uri_gltf(dir)
      glb_path = File.join(dir, "from_data_uri.glb")

      res = Facet::Packer.pack(gltf_path, glb_path)
      res.images_embedded.should eq(1)

      doc = Facet::Document.load(glb_path)
      doc.image_info(0).not_nil!.width.should eq(16)
      Facet::Checker.check(glb_path).passed?.should be_true
    end
  end

  it "unpacks .glb into .gltf + .bin + extracted images and round-trips cleanly" do
    FacetFixtures.with_temp_dir do |dir|
      glb_path = File.join(dir, "sample.glb")
      File.write(glb_path, FacetFixtures.make_sample_glb(64, 64))

      unpacked_dir = File.join(dir, "unpacked")
      gltf_path = File.join(unpacked_dir, "scene.gltf")

      res = Facet::Packer.unpack(glb_path, gltf_path)
      res.bin_file.should eq("scene.bin")
      res.extracted_images.size.should eq(1)
      File.exists?(gltf_path).should be_true
      File.exists?(File.join(unpacked_dir, "scene.bin")).should be_true
      File.exists?(File.join(unpacked_dir, res.extracted_images[0])).should be_true

      # Unpacked glTF should pass structural checks and preserve geometry & extensions
      check = Facet::Checker.check(gltf_path)
      check.passed?.should be_true

      report = Facet.inspect(gltf_path)
      report.triangles.should eq(1_i64)
      report.images.should eq(1)
      report.image_summaries[0].storage.should eq("external")
      report.image_summaries[0].width.should eq(64)
    end
  end

  it "extracts images with metadata" do
    FacetFixtures.with_temp_dir do |dir|
      glb_path = File.join(dir, "sample.glb")
      File.write(glb_path, FacetFixtures.make_sample_glb(128, 64))
      out_dir = File.join(dir, "textures")

      res = Facet::Packer.extract(glb_path, out_dir)
      res.images.size.should eq(1)
      img = res.images[0]
      img.mime_type.should eq("image/png")
      img.width.should eq(128)
      img.height.should eq(64)
      File.exists?(img.path).should be_true
    end
  end
end
