require "./spec_helper"

private def make_real_png(width : Int32, height : Int32) : Bytes
  FacetFixtures.make_solid_png(width, height)
end

describe Facet::Transforms do
  it "prunes unreachable nodes, meshes, materials, textures, images, accessors, and compacts buffers" do
    bin = IO::Memory.new
    # 0..35: used positions
    [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # 36..71: unused positions
    [9.0_f32, 9.0_f32, 9.0_f32, 9.0_f32, 9.0_f32, 9.0_f32, 9.0_f32, 9.0_f32, 9.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # 72..: unused PNG then used PNG
    unused_png = FacetFixtures.make_png(16, 16)
    used_png = FacetFixtures.make_png(32, 32)
    unused_png_off = bin.size.to_i32
    bin.write(unused_png)
    used_png_off = bin.size.to_i32
    bin.write(used_png)
    bytes = bin.to_slice

    root = Facet::Schema::Root.new(
      extensions_used: ["KHR_materials_transmission"],
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [1])], # node 0 is orphaned!
      nodes: [
      Facet::Schema::Node.new(name: "Orphan", mesh: 0),
      Facet::Schema::Node.new(name: "Active", mesh: 1),
    ],
      meshes: [
        Facet::Schema::Mesh.new(name: "UnusedMesh", primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 1}, material: 0)]),
        Facet::Schema::Mesh.new(name: "UsedMesh", primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 1)]),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3", min: [9.0, 9.0, 9.0], max: [9.0, 9.0, 9.0]),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: unused_png_off, byte_length: unused_png.size),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: used_png_off, byte_length: used_png.size),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: bytes.size)],
      materials: [
        Facet::Schema::Material.new(name: "UnusedMat", pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0))),
        Facet::Schema::Material.new(
          name: "UsedMat",
          extensions: {
            "KHR_materials_transmission" => JSON::Any.new({
              "transmissionTexture" => JSON::Any.new({"index" => JSON::Any.new(1_i64)}),
            }),
          }
        ),
      ],
      textures: [
        Facet::Schema::Texture.new(source: 0),
        Facet::Schema::Texture.new(source: 1),
      ],
      images: [
        Facet::Schema::Image.new(name: "unused_img", buffer_view: 2, mime_type: "image/png"),
        Facet::Schema::Image.new(name: "used_img", buffer_view: 3, mime_type: "image/png"),
      ]
    )

    doc = Facet::Document.new(root: root, buffers: [bytes.as(Bytes?)])
    report = Facet::Transforms::Prune.apply(doc)

    report.nodes_removed.should eq(1)
    report.meshes_removed.should eq(1)
    report.materials_removed.should eq(1)
    report.textures_removed.should eq(1)
    report.images_removed.should eq(1)
    report.accessors_removed.should eq(1)
    report.buffer_views_removed.should eq(2)
    (report.bytes_after < report.bytes_before).should be_true

    doc.root.meshes.not_nil!.size.should eq(1)
    doc.root.meshes.not_nil![0].name.should eq("UsedMesh")
    # Extension texture index must be remapped from 1 -> 0
    ext_tex = doc.root.materials.not_nil![0].extensions.not_nil!["KHR_materials_transmission"]["transmissionTexture"]["index"].as_i
    ext_tex.should eq(0)

    check = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true))
    check.passed?.should be_true
  end

  it "deduplicates identical images, textures, materials, and accessors" do
    bin = IO::Memory.new
    tri = [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32]
    # Two identical position blocks
    tri.each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    tri.each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    # Two identical PNGs
    png = FacetFixtures.make_png(16, 16)
    off_png1 = bin.size.to_i32
    bin.write(png)
    off_png2 = bin.size.to_i32
    bin.write(png)
    bytes = bin.to_slice

    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 0),
          Facet::Schema::Primitive.new(attributes: {"POSITION" => 1}, material: 1),
        ]),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: off_png1, byte_length: png.size),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: off_png2, byte_length: png.size),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: bytes.size)],
      materials: [
        Facet::Schema::Material.new(pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0))),
        Facet::Schema::Material.new(pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 1))),
      ],
      textures: [
        Facet::Schema::Texture.new(source: 0),
        Facet::Schema::Texture.new(source: 1),
      ],
      images: [
        Facet::Schema::Image.new(buffer_view: 2, mime_type: "image/png"),
        Facet::Schema::Image.new(buffer_view: 3, mime_type: "image/png"),
      ]
    )

    doc = Facet::Document.new(root: root, buffers: [bytes.as(Bytes?)])
    report = Facet::Transforms::Dedup.apply(doc)

    report.images_removed.should eq(1)
    report.textures_removed.should eq(1)
    report.materials_removed.should eq(1)
    report.accessors_removed.should eq(1)
    (report.bytes_after < report.bytes_before).should be_true

    doc.root.images.not_nil!.size.should eq(1)
    doc.root.materials.not_nil!.size.should eq(1)
    doc.root.accessors.not_nil!.size.should eq(1)
    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end

  it "normalizes scene bounds with centering, grounding, and scaling" do
    doc = Facet::Document.from_glb(FacetFixtures.make_sample_glb)
    # Sample GLB world bounds: [10..12, 0..2, 0..0], extent 2
    report = Facet::Transforms::Normalize.apply(
      doc,
      Facet::Transforms::NormalizeOptions.new(center: true, ground: true, scale_to: 4.0)
    )

    report.scale_factor.should be_close(2.0, 1e-6)
    nmin = report.new_min.not_nil!
    nmax = report.new_max.not_nil!
    nmin[0].should be_close(-2.0, 1e-6)
    nmax[0].should be_close(2.0, 1e-6)
    nmin[1].should be_close(0.0, 1e-6)
    nmax[1].should be_close(4.0, 1e-6)
  end

  it "resizes and converts embedded PNG textures via NativeImage including WebP extension" do
    png_bytes = make_real_png(64, 32)
    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 0)])],
      accessors: [Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3")],
      materials: [
        Facet::Schema::Material.new(
          pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
            base_color_texture: Facet::Schema::TextureInfo.new(index: 0)
          )
        ),
      ],
      textures: [Facet::Schema::Texture.new(source: 0)],
      images: [Facet::Schema::Image.new(name: "albedo", buffer_view: 1, mime_type: "image/png")]
    )

    bin = IO::Memory.new
    [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    png_off = bin.size.to_i32
    bin.write(png_bytes)
    buf_bytes = bin.to_slice

    root.buffer_views = [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: png_off, byte_length: png_bytes.size),
    ]
    root.buffers = [Facet::Schema::Buffer.new(byte_length: buf_bytes.size)]

    doc = Facet::Document.new(root: root, buffers: [buf_bytes.as(Bytes?)])
    rep = Facet::Transforms::Resize.apply(
      doc,
      Facet::Transforms::ResizeOptions.new(max_size: 16, format: "webp", filter: "lanczos")
    )

    rep.images_resized.should eq(1)
    rep.images[0].new_width.should eq(16)
    rep.images[0].new_height.should eq(8)
    rep.images[0].new_mime.should eq("image/webp")
    doc.root.extensions_used.not_nil!.should contain("EXT_texture_webp")
    doc.root.textures.not_nil![0].source.should be_nil
    doc.root.textures.not_nil![0].extensions.not_nil!["EXT_texture_webp"]["source"].as_i.should eq(0)

    info = doc.image_info(0).not_nil!
    info.mime_type.should eq("image/webp")
    info.width.should eq(16)
    info.height.should eq(8)
  end

  it "preserves and remaps KHR_materials_variants materials across Prune and Dedup" do
    bin = IO::Memory.new
    [0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    buf_bytes = bin.to_slice

    root = Facet::Schema::Root.new(
      extensions_used: ["KHR_materials_variants"],
      extensions: {
        "KHR_materials_variants" => JSON::Any.new({
          "variants" => JSON::Any.new([
            JSON::Any.new({"name" => JSON::Any.new("V0")}),
            JSON::Any.new({"name" => JSON::Any.new("V1")}),
          ]),
        }),
      },
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0},
            material: 1,
            extensions: {
              "KHR_materials_variants" => JSON::Any.new({
                "mappings" => JSON::Any.new([
                  JSON::Any.new({"material" => JSON::Any.new(2_i64), "variants" => JSON::Any.new([JSON::Any.new(0_i64)])}),
                  JSON::Any.new({"material" => JSON::Any.new(3_i64), "variants" => JSON::Any.new([JSON::Any.new(1_i64)])}),
                ]),
              }),
            }
          ),
        ]),
      ],
      accessors: [Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0])],
      buffer_views: [Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36)],
      buffers: [Facet::Schema::Buffer.new(byte_length: buf_bytes.size)],
      materials: [
        Facet::Schema::Material.new(name: "UnusedMat"),
        Facet::Schema::Material.new(name: "BaseMat"),
        Facet::Schema::Material.new(name: "VariantMat"),
        Facet::Schema::Material.new(name: "VariantMat"), # duplicate of index 2
      ]
    )

    doc = Facet::Document.new(root: root, buffers: [buf_bytes.as(Bytes?)])

    prune_rep = Facet::Transforms::Prune.apply(doc)
    prune_rep.materials_removed.should eq(1) # UnusedMat removed; BaseMat(0), VariantMat(1), VariantMat(2) kept
    mappings = doc.root.meshes.not_nil![0].primitives[0].extensions.not_nil!["KHR_materials_variants"]["mappings"].as_a
    mappings[0]["material"].as_i.should eq(1)
    mappings[1]["material"].as_i.should eq(2)

    dedup_rep = Facet::Transforms::Dedup.apply(doc)
    dedup_rep.materials_removed.should eq(1) # duplicate VariantMat merged into index 1
    doc.root.materials.not_nil!.size.should eq(2)
    mappings_after = doc.root.meshes.not_nil![0].primitives[0].extensions.not_nil!["KHR_materials_variants"]["mappings"].as_a
    mappings_after[0]["material"].as_i.should eq(1)
    mappings_after[1]["material"].as_i.should eq(1)

    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end

  it "packs AO, Roughness, and Metallic maps into an ORM texture with auto-resize and defaults" do
    FacetFixtures.with_temp_dir do |dir|
      ao_path = File.join(dir, "ao.png")
      rough_path = File.join(dir, "rough.png")
      out_png = File.join(dir, "orm.png")
      out_webp = File.join(dir, "orm.webp")

      # Write 8x8 AO (val=100) and 4x4 Roughness (val=180); Metallic omitted -> default 40
      File.write(ao_path, FacetFixtures.make_solid_png(8, 8, 100_u8, 100_u8, 100_u8))
      File.write(rough_path, FacetFixtures.make_solid_png(4, 4, 180_u8, 180_u8, 180_u8))

      rep = Facet::Transforms::OrmPack.pack(
        out_png,
        Facet::Transforms::OrmPackOptions.new(
          ao_path: ao_path,
          roughness_path: rough_path,
          default_metallic: 40_u8,
          size: 8
        )
      )
      rep.width.should eq(8)
      rep.height.should eq(8)
      rep.mime_type.should eq("image/png")

      decoded = Facet::NativeImage.decode_rgba(File.read(out_png).to_slice).not_nil!
      off = (4 * decoded.width + 4) * 4
      decoded.pixels[off].should eq(100_u8)
      decoded.pixels[off + 1].should be_close(180_u8, 2)
      decoded.pixels[off + 2].should eq(40_u8)
      decoded.pixels[off + 3].should eq(255_u8)

      rep_w = Facet::Transforms::OrmPack.pack(
        out_webp,
        Facet::Transforms::OrmPackOptions.new(ao_path: ao_path, default_metallic: 12_u8)
      )
      rep_w.mime_type.should eq("image/webp")
      File.exists?(out_webp).should be_true
    end
  end

  it "welds duplicate vertices into indexed geometry and updates min/max bounds" do
    # Two triangles sharing an edge (6 unindexed vertices -> 4 unique vertices)
    # Vertex 4 has tiny offset 1e-5 (within tolerance 1e-4 of vertex 1)
    verts = [
      0.0_f32, 0.0_f32, 0.0_f32,
      1.0_f32, 0.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32, 0.0_f32,
      0.0_f32, 1.0_f32, 0.0_f32,     # exact duplicate of 2
      1.00001_f32, 0.0_f32, 0.0_f32, # within 1e-4 of 1
      1.0_f32, 1.0_f32, 0.0_f32,
    ]
    bin = IO::Memory.new
    verts.each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
    buf_bytes = bin.to_slice

    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0})])],
      accessors: [Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 6, type: "VEC3")],
      buffer_views: [Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: buf_bytes.size)],
      buffers: [Facet::Schema::Buffer.new(byte_length: buf_bytes.size)]
    )

    doc = Facet::Document.new(root: root, buffers: [buf_bytes.as(Bytes?)])
    rep = Facet::Transforms::Weld.apply(doc, Facet::Transforms::WeldOptions.new(tolerance: 1e-4))

    rep.primitives_welded.should eq(1)
    rep.vertices_before.should eq(6_i64)
    rep.vertices_after.should eq(4_i64)
    rep.vertices_removed.should eq(2_i64)

    prim = doc.root.meshes.not_nil![0].primitives[0]
    prim.indices.should_not be_nil
    idx_view = doc.accessor_view(prim.indices.not_nil!).not_nil!
    idx_view.count.should eq(6)
    idx_view.read_index(3).should eq(idx_view.read_index(2))
    idx_view.read_index(4).should eq(idx_view.read_index(1))

    pos_acc = doc.root.accessors.not_nil![prim.attributes["POSITION"]]
    pos_acc.min.should eq([0.0, 0.0, 0.0])
    pos_acc.max.should eq([1.0, 1.0, 0.0])

    Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
  end

  it "runs end-to-end Optimize single-file and batch pipelines" do
    FacetFixtures.with_temp_dir do |dir|
      in_dir = File.join(dir, "in")
      out_dir = File.join(dir, "out")
      FileUtils.mkdir_p(File.join(in_dir, "sub"))

      png = make_real_png(32, 32)
      bin = IO::Memory.new
      [
        0.0_f32, 0.0_f32, 0.0_f32,
        1.0_f32, 0.0_f32, 0.0_f32,
        0.0_f32, 1.0_f32, 0.0_f32,
        0.0_f32, 1.0_f32, 0.0_f32,
        1.0_f32, 0.0_f32, 0.0_f32,
        1.0_f32, 1.0_f32, 0.0_f32,
      ].each { |val| bin.write_bytes(val, IO::ByteFormat::LittleEndian) }
      png_off = bin.size.to_i32
      bin.write(png)
      buf = bin.to_slice

      root = Facet::Schema::Root.new(
        scene: 0,
        scenes: [Facet::Schema::Scene.new(nodes: [0])],
        nodes: [Facet::Schema::Node.new(mesh: 0)],
        meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, material: 0)])],
        accessors: [Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 6, type: "VEC3")],
        buffer_views: [
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 72),
          Facet::Schema::BufferView.new(buffer: 0, byte_offset: png_off, byte_length: png.size),
        ],
        buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
        materials: [Facet::Schema::Material.new(pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_texture: Facet::Schema::TextureInfo.new(index: 0)))],
        textures: [Facet::Schema::Texture.new(source: 0)],
        images: [Facet::Schema::Image.new(buffer_view: 1, mime_type: "image/png")]
      )

      model_a = File.join(in_dir, "a.glb")
      model_b = File.join(in_dir, "sub", "b.glb")
      Facet::Document.new(root: root, buffers: [buf.as(Bytes?)]).write_glb(model_a)
      File.copy(model_a, model_b)

      opts = Facet::Transforms::OptimizeOptions.new(
        resize_max_size: 16,
        normalize: true,
        normalize_ground: true
      )
      batch_rep = Facet::Transforms::Optimize.run_batch(in_dir, out_dir, opts)
      batch_rep.total_files.should eq(2)

      out_a = File.join(out_dir, "a.glb")
      out_b = File.join(out_dir, "sub", "b.glb")
      File.exists?(out_a).should be_true
      File.exists?(out_b).should be_true

      Facet::Checker.check(out_a, Facet::Checker::CheckConfig.new(deep: true, strict: true)).passed?.should be_true
      insp = Facet.inspect(out_a)
      insp.vertices.should eq(4_i64)
      insp.image_summaries[0].width.should eq(16)
      insp.bounds_min.not_nil![1].should be_close(0.0, 1e-6)
    end
  end
end
