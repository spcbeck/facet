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

  it "strips EXT_meshopt_compression when unpacking compressed GLBs to .gltf" do
    FacetFixtures.with_temp_dir do |dir|
      # Build a 121-vertex grid GLB large enough that meshopt compression shrinks it
      bin = IO::Memory.new
      grid_n = 11
      (0...grid_n).each do |iy|
        (0...grid_n).each do |ix|
          bin.write_bytes(ix.to_f32, IO::ByteFormat::LittleEndian)
          bin.write_bytes(iy.to_f32, IO::ByteFormat::LittleEndian)
          bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
        end
      end
      idx_off = bin.size.to_i32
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
      indices.each { |idx| bin.write_bytes(idx, IO::ByteFormat::LittleEndian) }
      while bin.size % 4 != 0
        bin.write_byte(0_u8)
      end
      png_off = bin.size.to_i32
      png_bytes = FacetFixtures.make_solid_png(16, 16)
      bin.write(png_bytes)
      buf = bin.to_slice

      root = Facet::Schema::Root.new(
        scene: 0,
        scenes: [Facet::Schema::Scene.new(nodes: [0])],
        nodes: [Facet::Schema::Node.new(mesh: 0)],
        meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1, material: 0)])],
        materials: [Facet::Schema::Material.new(pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0)))],
        textures: [Facet::Schema::Texture.new(source: 0)],
        images: [Facet::Schema::Image.new(name: "albedo", buffer_view: 2, mime_type: "image/png")],
        accessors: [
          Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 121, type: "VEC3", min: [0.0, 0.0, 0.0], max: [10.0, 10.0, 0.0]),
          Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5123, count: indices.size, type: "SCALAR"),
        ],
        buffer_views: [
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: idx_off),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: indices.size * 2),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: png_off, byte_length: png_bytes.size),
        ],
        buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
      )
      out_io = IO::Memory.new
      Facet::GLB::Writer.write(out_io, root.to_json.to_slice, buf)
      src_glb = File.join(dir, "src.glb")
      File.write(src_glb, out_io.to_slice)

      doc = Facet.load(src_glb, strict: true)
      Facet::Transforms::Quantize.apply(doc)
      Facet::Transforms::MeshoptCompress.apply(doc)
      comp_glb = File.join(dir, "comp.glb")
      Facet::Packer.save_document(doc, comp_glb)
      Facet.inspect(comp_glb).extensions_required.should contain("EXT_meshopt_compression")

      out_gltf = File.join(dir, "unpacked", "meshopt.gltf")
      Facet::Packer.unpack(comp_glb, out_gltf)

      unpacked_doc = Facet.load(out_gltf, strict: true)
      (unpacked_doc.root.extensions_used || [] of String).should_not contain("EXT_meshopt_compression")
      (unpacked_doc.root.extensions_required || [] of String).should_not contain("EXT_meshopt_compression")
      (unpacked_doc.root.buffer_views || [] of Facet::Schema::BufferView).each do |bv|
        bv.extensions.try(&.has_key?("EXT_meshopt_compression")).should_not be_true
      end
      Facet.check(out_gltf, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true
    end
  end
end
