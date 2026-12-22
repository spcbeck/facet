require "./spec_helper"

private def make_untextured_vehicle_glb(
  min_y : Float32 = 0.0_f32,
  max_y : Float32 = 1.6_f32,
  cx : Float32 = 0.0_f32,
  cz : Float32 = 0.0_f32,
) : Bytes
  bin = IO::Memory.new

  # Simple quad / two triangles per mesh with UV + NORMAL
  positions = [
    cx - 1.0_f32, min_y, cz - 2.0_f32,
    cx + 1.0_f32, min_y, cz - 2.0_f32,
    cx + 1.0_f32, max_y, cz + 2.0_f32,
    cx - 1.0_f32, max_y, cz + 2.0_f32,
  ]
  positions.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  normals = [
    0.0_f32, 1.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
  ]
  normals.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  uvs = [
    0.0_f32, 0.0_f32,
    1.0_f32, 0.0_f32,
    1.0_f32, 1.0_f32,
    0.0_f32, 1.0_f32,
  ]
  uvs.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  indices = [0_u16, 1_u16, 2_u16, 0_u16, 2_u16, 3_u16]
  indices.each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }

  buf = bin.to_slice
  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0, 1, 2, 3])],
    nodes: [
      Facet::Schema::Node.new(name: "Body_A", mesh: 0),
      Facet::Schema::Node.new(name: "Body_B", mesh: 1),
      Facet::Schema::Node.new(name: "Wheel_FL", mesh: 2),
      Facet::Schema::Node.new(name: "HeroWindowNode", mesh: 3),
    ],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "BodyMeshA",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 0)]
      ),
      Facet::Schema::Mesh.new(
        name: "BodyMeshB",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 1)]
      ),
      Facet::Schema::Mesh.new(
        name: "WheelMesh",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 2)]
      ),
      Facet::Schema::Mesh.new(
        name: "WindowMesh",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 3)]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(
        buffer_view: 0,
        component_type: 5126,
        count: 4,
        type: "VEC3",
        min: [(cx - 1.0_f32).to_f64, min_y.to_f64, (cz - 2.0_f32).to_f64],
        max: [(cx + 1.0_f32).to_f64, max_y.to_f64, (cz + 2.0_f32).to_f64]
      ),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 4, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 4, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5123, count: 6, type: "SCALAR"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 48),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 48, byte_length: 48),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 96, byte_length: 32),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 128, byte_length: 12),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "Baked_Body_A",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_factor: [0.5, 0.5, 0.5, 1.0],
          metallic_factor: 0.0,
          roughness_factor: 0.8
        )
      ),
      Facet::Schema::Material.new(
        name: "Baked_Body_B",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_factor: [0.5, 0.5, 0.5, 1.0],
          metallic_factor: 0.0,
          roughness_factor: 0.8
        )
      ),
      Facet::Schema::Material.new(
        name: "ParkedBody_Trim",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_factor: [0.2, 0.2, 0.2, 1.0],
          metallic_factor: 0.9,
          roughness_factor: 0.3
        )
      ),
      Facet::Schema::Material.new(
        name: "HeroGlass",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_factor: [0.1, 0.2, 0.3, 0.5],
          metallic_factor: 0.0,
          roughness_factor: 0.1
        ),
        alpha_mode: "BLEND"
      ),
    ]
  )

  Facet::GLB::Writer.to_bytes(root.to_json.to_slice, buf)
end

private def make_multi_mat_textured_glb(unused_preserved : Bool = false) : Bytes
  bin = IO::Memory.new
  [
    0.0_f32, 0.0_f32, 0.0_f32,
    1.0_f32, 0.0_f32, 0.0_f32,
    0.0_f32, 1.0_f32, 0.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [
    0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, 1.0_f32,
    0.0_f32, 0.0_f32, 1.0_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [
    0.1_f32, 0.1_f32,
    0.9_f32, 0.1_f32,
    0.1_f32, 0.9_f32,
  ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16, 0_u16].each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }

  png_a = FacetFixtures.make_solid_png(16, 16, 200_u8, 40_u8, 40_u8)
  png_b = FacetFixtures.make_solid_png(16, 16, 40_u8, 200_u8, 40_u8)
  png_c = FacetFixtures.make_solid_png(16, 16, 40_u8, 40_u8, 200_u8)

  img_views = [] of Facet::Schema::BufferView
  [png_a, png_b, png_c].each do |blob|
    while bin.size % 4 != 0
      bin.write_byte(0_u8)
    end
    off = bin.size.to_i32
    bin.write(blob)
    img_views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: off, byte_length: blob.size)
  end

  buf = bin.to_slice
  views = [
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36),
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 36),
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 72, byte_length: 24),
    Facet::Schema::BufferView.new(buffer: 0, byte_offset: 96, byte_length: 6),
  ] + img_views

  scene_nodes = unused_preserved ? [0, 1] : [0, 1, 2, 3]

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: scene_nodes)],
    nodes: [
      Facet::Schema::Node.new(name: "Wall_A", mesh: 0),
      Facet::Schema::Node.new(name: "Wall_B", mesh: 1, translation: [2.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "Wheel_FL", mesh: 2, translation: [4.0, 0.0, 0.0]),
      Facet::Schema::Node.new(name: "Sign_Hero", mesh: 3, translation: [6.0, 0.0, 0.0]),
    ],
    meshes: [
      Facet::Schema::Mesh.new(name: "WallMeshA", primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 0)]),
      Facet::Schema::Mesh.new(name: "WallMeshB", primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 1)]),
      Facet::Schema::Mesh.new(name: "WheelMesh", primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 2)]),
      Facet::Schema::Mesh.new(name: "SignMesh", primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 3)]),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 3, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 3, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5123, count: 3, type: "SCALAR"),
    ],
    buffer_views: views,
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)],
    materials: [
      Facet::Schema::Material.new(
        name: "WallMat_A",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0),
          metallic_factor: 0.0,
          roughness_factor: 0.9
        )
      ),
      Facet::Schema::Material.new(
        name: "WallMat_B",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 1),
          metallic_factor: 0.0,
          roughness_factor: 0.9
        )
      ),
      Facet::Schema::Material.new(
        name: "WheelTire",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 2),
          metallic_factor: 0.0,
          roughness_factor: 0.7
        )
      ),
      Facet::Schema::Material.new(
        name: "HeroWindowGlow",
        pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
          base_color_texture: Facet::Schema::TextureInfo.new(index: 0),
          metallic_factor: 0.0,
          roughness_factor: 0.9
        )
      ),
    ],
    textures: [
      Facet::Schema::Texture.new(source: 0),
      Facet::Schema::Texture.new(source: 1),
      Facet::Schema::Texture.new(source: 2),
    ],
    images: [
      Facet::Schema::Image.new(name: "wall_a", buffer_view: 4, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "wall_b", buffer_view: 5, mime_type: "image/png"),
      Facet::Schema::Image.new(name: "wheel", buffer_view: 6, mime_type: "image/png"),
    ]
  )

  Facet::GLB::Writer.to_bytes(root.to_json.to_slice, buf)
end

describe "Godot 4 pipeline upgrades" do
  describe "1. Binding PBR textures onto untextured material slots" do
    it "binds basecolor, normal, emissive, and inline ORM onto untextured materials via facet mat" do
      FacetFixtures.with_temp_dir do |dir|
        in_glb = File.join(dir, "untextured.glb")
        out_glb = File.join(dir, "textured.glb")
        File.write(in_glb, make_untextured_vehicle_glb)

        bc_path = File.join(dir, "body_albedo.png")
        nrm_path = File.join(dir, "body_normal.png")
        ao_path = File.join(dir, "body_ao.png")
        rough_path = File.join(dir, "body_rough.png")
        metal_path = File.join(dir, "body_metal.png")
        emi_path = File.join(dir, "glass_emissive.png")

        File.write(bc_path, FacetFixtures.make_solid_png(16, 16, 210_u8, 30_u8, 30_u8))
        File.write(nrm_path, FacetFixtures.make_solid_png(16, 16, 128_u8, 128_u8, 255_u8))
        File.write(ao_path, FacetFixtures.make_solid_png(16, 16, 200_u8, 200_u8, 200_u8))
        File.write(rough_path, FacetFixtures.make_solid_png(16, 16, 90_u8, 90_u8, 90_u8))
        File.write(metal_path, FacetFixtures.make_solid_png(16, 16, 240_u8, 240_u8, 240_u8))
        File.write(emi_path, FacetFixtures.make_solid_png(16, 16, 255_u8, 200_u8, 80_u8))

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "mat", in_glb, "-o", out_glb,
            "--match", "Baked_Body_*",
            "--set-texture", "basecolor=#{bc_path}",
            "--set-texture", "normal=#{nrm_path}",
            "--set-texture", "HeroGlass:emissive=#{emi_path}",
            "--orm-ao", ao_path,
            "--orm-roughness", rough_path,
            "--orm-metallic", metal_path,
            "--json",
          ],
          stdout,
          stderr
        )
        rc.should eq(0), "stderr: #{stderr}"
        rep = Facet::Transforms::MatReport.from_json(stdout.to_s)
        # 2 materials match Baked_Body_* x 3 textures (basecolor, normal, orm) + 1 HeroGlass emissive = 7
        rep.textures_bound.should eq(7)
        rep.materials_modified.should eq(3)

        check_res = Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true))
        check_res.passed?.should be_true, "check issues: #{check_res.issues.map(&.message)}"

        doc = Facet.load(out_glb)
        mats = doc.root.materials.not_nil!
        m0 = mats[0]
        m1 = mats[1]
        glass = mats[3]

        # Both Baked_Body_A and Baked_Body_B share the newly embedded textures without duplication
        m0.pbr_metallic_roughness.not_nil!.base_color_texture.not_nil!.index.should eq(
          m1.pbr_metallic_roughness.not_nil!.base_color_texture.not_nil!.index
        )
        m0.pbr_metallic_roughness.not_nil!.base_color_factor.should eq([1.0, 1.0, 1.0, 1.0])
        m0.pbr_metallic_roughness.not_nil!.roughness_factor.should eq(1.0)
        m0.pbr_metallic_roughness.not_nil!.metallic_factor.should eq(1.0)
        m0.normal_texture.should_not be_nil
        m0.occlusion_texture.should_not be_nil
        mr_tex_idx = m0.pbr_metallic_roughness.not_nil!.metallic_roughness_texture.not_nil!.index
        m0.occlusion_texture.not_nil!.index.should eq(mr_tex_idx)

        glass.emissive_texture.should_not be_nil
        glass.emissive_factor.should eq([1.0, 1.0, 1.0])

        # Verify ORM channel packing in embedded image
        orm_img_idx = doc.root.textures.not_nil![mr_tex_idx].source.not_nil!
        orm_bytes = doc.image_bytes(orm_img_idx).not_nil!
        orm_rgba = Facet::NativeImage.decode_rgba(orm_bytes).not_nil!
        orm_rgba.pixels[0].should eq(200_u8) # R = AO
        orm_rgba.pixels[1].should eq(90_u8)  # G = Roughness
        orm_rgba.pixels[2].should eq(240_u8) # B = Metallic
      end
    end

    it "binds WebP and inline ORM slots onto untextured GLB via replace-image --bind-slot and --bind-orm" do
      FacetFixtures.with_temp_dir do |dir|
        in_glb = File.join(dir, "untextured.glb")
        out_glb = File.join(dir, "bound.glb")
        File.write(in_glb, make_untextured_vehicle_glb)

        bc_png = FacetFixtures.make_solid_png(16, 16, 40_u8, 180_u8, 220_u8)
        bc_webp = Facet::NativeImage.encode_webp(Facet::NativeImage.decode_rgba(bc_png).not_nil!, quality: 90, lossless: true).not_nil!
        bc_webp_path = File.join(dir, "trim_albedo.webp")
        ao_path = File.join(dir, "trim_ao.png")
        rough_path = File.join(dir, "trim_rough.png")
        File.write(bc_webp_path, bc_webp)
        File.write(ao_path, FacetFixtures.make_solid_png(16, 16, 180_u8, 180_u8, 180_u8))
        File.write(rough_path, FacetFixtures.make_solid_png(16, 16, 110_u8, 110_u8, 110_u8))

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "replace-image", in_glb, "-o", out_glb,
            "--bind-slot", "ParkedBody*:basecolor=#{bc_webp_path}",
            "--bind-orm", "ParkedBody*:ao=#{ao_path},roughness=#{rough_path}",
            "--json",
          ],
          stdout,
          stderr
        )
        rc.should eq(0), "stderr: #{stderr}"
        rep = Facet::Transforms::ReplaceImageReport.from_json(stdout.to_s)
        rep.slots_bound.should eq(2)
        rep.images_replaced.should eq(0)

        check_res = Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true))
        check_res.passed?.should be_true, "check issues: #{check_res.issues.map(&.message)}"

        doc = Facet.load(out_glb)
        doc.root.extensions_used.not_nil!.should contain("EXT_texture_webp")
        trim = doc.root.materials.not_nil![2]
        bc_tex_idx = trim.pbr_metallic_roughness.not_nil!.base_color_texture.not_nil!.index
        Facet::Schema::Extensions.texture_extension_source(doc.root.textures.not_nil![bc_tex_idx], "EXT_texture_webp").should_not be_nil
      end
    end
  end

  describe "2. Material and node preservation across optimize, join, dedup, and atlas" do
    it "preserves matching materials and nodes in dedup without collapsing or pruning them" do
      FacetFixtures.with_temp_dir do |dir|
        in_glb = File.join(dir, "dup.glb")
        out_glb = File.join(dir, "deduped.glb")
        # Scene has nodes [0, 1] only, so Wheel_FL (node 2 / WheelTire) and Baked_Body_B (same JSON as Baked_Body_A)
        File.write(in_glb, make_untextured_vehicle_glb)

        # Make Baked_Body_A and Baked_Body_B identical, and detach node 1 & 2 from scene to test prune preservation
        doc = Facet.load(in_glb)
        mats = doc.root.materials.not_nil!
        mats[1].name = "Baked_Body_A" # identical JSON to mats[0], plus another identical HeroGlass copy
        mats << Facet::Schema::Material.new(
          name: "HeroGlass",
          pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
            base_color_factor: [0.1, 0.2, 0.3, 0.5],
            metallic_factor: 0.0,
            roughness_factor: 0.1
          ),
          alpha_mode: "BLEND"
        )
        doc.root.meshes.not_nil![3].primitives[0].material = 4
        doc.root.scenes.not_nil![0].nodes = [0, 1, 3] # Wheel_FL (index 2) is detached from scene!
        Facet::Packer.save_document(doc, in_glb)

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "dedup", in_glb, "-o", out_glb,
            "--preserve-material", "Hero*",
            "--preserve-node", "Wheel_*",
            "--json",
          ],
          stdout,
          stderr
        )
        rc.should eq(0), "stderr: #{stderr}"
        out_doc = Facet.load(out_glb)
        out_mat_names = out_doc.root.materials.not_nil!.compact_map(&.name)
        out_node_names = out_doc.root.nodes.not_nil!.compact_map(&.name)

        # Unpreserved Baked_Body_A duplicate collapsed (count == 1)
        out_mat_names.count("Baked_Body_A").should eq(1)
        # Preserved HeroGlass duplicates NOT collapsed (count == 2)
        out_mat_names.count("HeroGlass").should eq(2)
        # Preserved Wheel_FL node & its ParkedBody_Trim material survived prune even though unreferenced by scene
        out_node_names.should contain("Wheel_FL")
        out_mat_names.should contain("ParkedBody_Trim")
      end
    end

    it "preserves matching materials and globbed nodes in join" do
      FacetFixtures.with_temp_dir do |dir|
        in_glb = File.join(dir, "veh.glb")
        out_glb = File.join(dir, "joined.glb")
        File.write(in_glb, make_untextured_vehicle_glb)
        doc = Facet.load(in_glb)
        # Give Body_A, Body_B, and Wheel_FL the SAME material 0 so join would merge all 3 unless preserved
        doc.root.meshes.not_nil![1].primitives[0].material = 0
        doc.root.meshes.not_nil![2].primitives[0].material = 0
        # Add another node sharing HeroGlass (mat 3) so it would merge unless preserved by material glob
        nodes = doc.root.nodes.not_nil!
        nodes << Facet::Schema::Node.new(name: "SideWindow", mesh: 3, translation: [1.0, 0.0, 0.0])
        doc.root.scenes.not_nil![0].nodes = [0, 1, 2, 3, 4]
        Facet::Packer.save_document(doc, in_glb)

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "join", in_glb, "-o", out_glb,
            "--preserve-material", "Hero*",
            "--preserve-node", "Wheel_*",
            "--json",
          ],
          stdout,
          stderr
        )
        rc.should eq(0), "stderr: #{stderr}"

        out_doc = Facet.load(out_glb)
        out_nodes = out_doc.root.nodes.not_nil!.compact_map(&.name)
        # Body_A + Body_B merged, while Wheel_FL, HeroWindowNode, and SideWindow stayed separate
        out_nodes.should contain("Wheel_FL")
        out_nodes.should contain("HeroWindowNode")
        out_nodes.should contain("SideWindow")
        out_nodes.should_not contain("Body_A")
        out_nodes.should_not contain("Body_B")
      end
    end

    it "preserves globbed materials and nodes in atlas (including post-atlas join)" do
      FacetFixtures.with_temp_dir do |dir|
        in_glb = File.join(dir, "city.glb")
        out_glb = File.join(dir, "atlased.glb")
        File.write(in_glb, make_multi_mat_textured_glb)

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "atlas", in_glb, "-o", out_glb,
            "--preserve-material", "Hero*",
            "--preserve-node", "Wheel_*",
            "--json",
          ],
          stdout,
          stderr
        )
        rc.should eq(0), "stderr: #{stderr}"
        rep = Facet::Transforms::AtlasReport.from_json(stdout.to_s)
        rep.materials_merged.should eq(2)  # WallMat_A + WallMat_B
        rep.materials_skipped.should eq(2) # WheelTire (via Wheel_FL node) + HeroWindowGlow (via Hero*)

        out_doc = Facet.load(out_glb)
        out_mats = out_doc.root.materials.not_nil!.compact_map(&.name)
        out_nodes = out_doc.root.nodes.not_nil!.compact_map(&.name)
        out_mats.should contain("Atlas_Merged")
        out_mats.should contain("HeroWindowGlow")
        out_mats.should contain("WheelTire")
        out_nodes.should contain("Wheel_FL")
      end
    end

    it "preserves matching materials and nodes across optimize pipeline" do
      FacetFixtures.with_temp_dir do |dir|
        in_glb = File.join(dir, "opt_in.glb")
        out_glb = File.join(dir, "opt_out.glb")
        File.write(in_glb, make_untextured_vehicle_glb)
        doc = Facet.load(in_glb)
        doc.root.meshes.not_nil![1].primitives[0].material = 0
        doc.root.meshes.not_nil![2].primitives[0].material = 0
        # Add duplicate material matching Hero* that should NOT be collapsed by dedup
        doc.root.materials.not_nil! << Facet::Schema::Material.new(
          name: "HeroGlass",
          pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
            base_color_factor: [0.1, 0.2, 0.3, 0.5],
            metallic_factor: 0.0,
            roughness_factor: 0.1
          ),
          alpha_mode: "BLEND"
        )
        doc.root.nodes.not_nil! << Facet::Schema::Node.new(name: "HeroGlassNode2", mesh: 3)
        doc.root.meshes.not_nil! << Facet::Schema::Mesh.new(
          name: "WindowMesh2",
          primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2}, indices: 3, material: 4)]
        )
        doc.root.nodes.not_nil!.last.mesh = 4
        doc.root.scenes.not_nil![0].nodes = [0, 1, 2, 3, 4]
        Facet::Packer.save_document(doc, in_glb)

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "optimize", in_glb, "-o", out_glb,
            "--join",
            "--no-weld",
            "--preserve-material", "Hero*",
            "--preserve-node", "Wheel_*",
            "--json",
          ],
          stdout,
          stderr
        )
        rc.should eq(0), "stderr: #{stderr}"

        out_doc = Facet.load(out_glb)
        out_nodes = out_doc.root.nodes.not_nil!.compact_map(&.name)
        out_mats = out_doc.root.materials.not_nil!.compact_map(&.name)
        out_nodes.should contain("Wheel_FL")
        out_nodes.should contain("HeroWindowNode")
        out_nodes.should contain("HeroGlassNode2")
        out_nodes.should_not contain("Body_A")
        out_mats.count("HeroGlass").should eq(2)
      end
    end
  end

  describe "3. Pivot, grounding, and material-convention assertions in facet check" do
    it "validates --min-y, --max-y, --center-x-tol, --center-z-tol, --require-material-prefix, and --forbid-untextured-materials" do
      FacetFixtures.with_temp_dir do |dir|
        good_glb = File.join(dir, "good.glb")
        bad_glb = File.join(dir, "bad.glb")
        skirt_glb = File.join(dir, "skirt.glb")

        # Grounded at Y=0, height 1.6m, centered X/Z, textured materials except HeroGlass
        File.write(good_glb, make_untextured_vehicle_glb(min_y: 0.0_f32, max_y: 1.6_f32, cx: 0.0_f32, cz: 0.0_f32))
        d_good = Facet.load(good_glb)
        d_good.root.textures = [Facet::Schema::Texture.new(source: 0)]
        png = FacetFixtures.make_solid_png(8, 8, 200_u8, 200_u8, 200_u8)
        d_good.buffers << png.as(Bytes?)
        d_good.root.buffers.not_nil! << Facet::Schema::Buffer.new(byte_length: png.size)
        d_good.root.buffer_views.not_nil! << Facet::Schema::BufferView.new(buffer: 1, byte_offset: 0, byte_length: png.size)
        d_good.root.images = [Facet::Schema::Image.new(mime_type: "image/png", buffer_view: d_good.root.buffer_views.not_nil!.size - 1)]
        d_good.root.materials.not_nil![0..2].each do |m|
          m.pbr_metallic_roughness.not_nil!.base_color_texture = Facet::Schema::TextureInfo.new(index: 0)
        end
        Facet::Packer.save_document(d_good, good_glb)

        # Bad asset: floating min_y = 0.25, off-center cx = 0.8, cz = -0.6, untextured placeholder material
        File.write(bad_glb, make_untextured_vehicle_glb(min_y: 0.25_f32, max_y: 2.1_f32, cx: 0.8_f32, cz: -0.6_f32))
        # Skirt asset: negative min_y = -1.5 (foundation skirt)
        File.write(skirt_glb, make_untextured_vehicle_glb(min_y: -1.5_f32, max_y: 4.0_f32, cx: 0.0_f32, cz: 0.0_f32))

        out_ok = IO::Memory.new
        err_ok = IO::Memory.new
        rc_ok = Facet::CLI.run(
          [
            "check", good_glb,
            "--min-y", "0", "--max-y", "1.6", "--y-tol", "0.02",
            "--center-x-tol", "0.05", "--center-z-tol", "0.05",
            "--require-material-prefix", "Baked_=2",
            "--forbid-untextured-materials",
            "--allow-untextured-material", "Hero*",
            "--json",
          ],
          out_ok,
          err_ok
        )
        rc_ok.should eq(0), "good check failed: #{out_ok}"

        # Negative --min-y test for building foundation skirt
        out_skirt = IO::Memory.new
        err_skirt = IO::Memory.new
        rc_skirt = Facet::CLI.run(
          ["check", skirt_glb, "--min-y", "-1.5", "--y-tol", "0.05", "--json"],
          out_skirt,
          err_skirt
        )
        rc_skirt.should eq(0), "skirt check failed: #{out_skirt} #{err_skirt}"

        # Failing asset reports all expected assertion codes
        out_bad = IO::Memory.new
        err_bad = IO::Memory.new
        rc_bad = Facet::CLI.run(
          [
            "check", bad_glb,
            "--min-y", "0", "--max-y", "1.6", "--y-tol", "0.02",
            "--center-x-tol", "0.05", "--center-z-tol", "0.05",
            "--require-material-prefix", "MissingPref_",
            "--forbid-untextured-materials",
            "--allow-untextured-materials", "Hero*",
            "--json",
          ],
          out_bad,
          err_bad
        )
        rc_bad.should eq(1)
        bad_res = Facet::Batch::BatchCheckResult.from_json(out_bad.to_s).results[0]
        codes = bad_res.issues.map(&.code)
        codes.should contain("ASSERT_MIN_Y")
        codes.should contain("ASSERT_MAX_Y")
        codes.should contain("ASSERT_CENTER_X")
        codes.should contain("ASSERT_CENTER_Z")
        codes.should contain("ASSERT_REQUIRE_MATERIAL_PREFIX")
        codes.should contain("ASSERT_FORBID_UNTEXTURED_MATERIAL")
      end
    end

    it "supports grounding, pivot, and material rules in check --config manifests" do
      FacetFixtures.with_temp_dir do |dir|
        veh_glb = File.join(dir, "car_sedan.glb")
        File.write(veh_glb, make_untextured_vehicle_glb(min_y: 0.3_f32, max_y: 1.5_f32, cx: 0.4_f32, cz: 0.0_f32))

        cfg_path = File.join(dir, "budgets.json")
        File.write(cfg_path, <<-JSON)
          {
            "defaults": {
              "min_y": 0.0,
              "y_tol": 0.02,
              "center_x_tol": 0.05,
              "forbid_untextured_materials": true,
              "allow_untextured_materials": ["Hero*"]
            },
            "rules": [
              {
                "match": "**/car_*.glb",
                "require_material_prefixes": ["Baked_=2"]
              }
            ]
          }
          JSON

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(["check", veh_glb, "--config", cfg_path, "--json"], stdout, stderr)
        rc.should eq(1)
        res = Facet::Batch::BatchCheckResult.from_json(stdout.to_s).results[0]
        codes = res.issues.map(&.code)
        codes.should contain("ASSERT_MIN_Y")
        codes.should contain("ASSERT_CENTER_X")
        codes.should contain("ASSERT_FORBID_UNTEXTURED_MATERIAL")
        codes.should_not contain("ASSERT_REQUIRE_MATERIAL_PREFIX")
      end
    end
  end

  describe "4. Montage auto-cols, fit modes, and label wrapping/truncation" do
    it "computes balanced grid columns with --cols auto" do
      Facet::Transforms::Montage.auto_columns(1).should eq(1)
      Facet::Transforms::Montage.auto_columns(2).should eq(2)
      Facet::Transforms::Montage.auto_columns(3).should eq(3)
      Facet::Transforms::Montage.auto_columns(4).should eq(2)
      Facet::Transforms::Montage.auto_columns(6).should eq(3)
      Facet::Transforms::Montage.auto_columns(9).should eq(3)

      FacetFixtures.with_temp_dir do |dir|
        imgs = (0...6).map do |i|
          p = File.join(dir, "angle_#{i}.png")
          File.write(p, FacetFixtures.make_solid_png(64, 48, (30 + i * 30).to_u8, 80_u8, 120_u8))
          p
        end
        out_png = File.join(dir, "sheet.png")
        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(["montage"] + imgs + ["-o", out_png, "--cols", "auto", "--json"], stdout, stderr)
        rc.should eq(0)
        rep = Facet::Transforms::MontageReport.from_json(stdout.to_s)
        rep.cols.should eq(3)
        rep.rows.should eq(2)
      end
    end

    it "preserves aspect ratio under --fit contain and --fit cover with --tile-size" do
      FacetFixtures.with_temp_dir do |dir|
        wide_path = File.join(dir, "wide.png")
        tall_path = File.join(dir, "tall.png")
        # Wide 120x40 pure red; Tall 40x120 pure blue
        File.write(wide_path, FacetFixtures.make_solid_png(120, 40, 220_u8, 20_u8, 20_u8))
        File.write(tall_path, FacetFixtures.make_solid_png(40, 120, 20_u8, 20_u8, 220_u8))

        contain_png = File.join(dir, "contain.png")
        cover_png = File.join(dir, "cover.png")

        out1 = IO::Memory.new
        err1 = IO::Memory.new
        Facet::CLI.run(
          [
            "montage", wide_path, tall_path, "-o", contain_png,
            "--cols", "2", "--padding", "4", "--tile-size", "80x80",
            "--fit", "contain", "--bg", "10,20,30", "--json",
          ],
          out1,
          err1
        ).should eq(0)

        out2 = IO::Memory.new
        err2 = IO::Memory.new
        Facet::CLI.run(
          [
            "montage", wide_path, tall_path, "-o", cover_png,
            "--cols", "2", "--padding", "4", "--tile-size", "80x80",
            "--fit", "cover", "--bg", "10,20,30", "--json",
          ],
          out2,
          err2
        ).should eq(0)

        c_img = Facet::NativeImage.decode_rgba(File.open(contain_png, "rb", &.getb_to_end)).not_nil!
        v_img = Facet::NativeImage.decode_rgba(File.open(cover_png, "rb", &.getb_to_end)).not_nil!

        # Tile 0 starts at (x=4, y=4), size 80x80.
        # In contain mode, wide 120x40 scales to 80x27 centered vertically -> top pixel (x=40, y=6) is bg (10,20,30), center (x=40, y=44) is red.
        top_contain_off = (6 * c_img.width + 40) * 4
        c_img.pixels[top_contain_off].should eq(10_u8)
        c_img.pixels[top_contain_off + 1].should eq(20_u8)
        c_img.pixels[top_contain_off + 2].should eq(30_u8)

        mid_contain_off = (44 * c_img.width + 40) * 4
        c_img.pixels[mid_contain_off].should be > 180_u8

        # In cover mode, top pixel (x=40, y=6) inside tile 0 is filled with red (no letterbox bars)
        top_cover_off = (6 * v_img.width + 40) * 4
        v_img.pixels[top_cover_off].should be > 180_u8
      end
    end

    it "wraps and truncates long labels without bleeding outside tile bounds" do
      # Short fits at scale 2; medium drops to scale 1 or wraps to 2 lines; very long truncates with "..."
      s_short, lines_short = Facet::Transforms::Montage.layout_text("FRONT", 100)
      s_short.should eq(2)
      lines_short.should eq(["FRONT"])

      s_wrap, lines_wrap = Facet::Transforms::Montage.layout_text("render_farm_camera_front_quarter_01", 100)
      s_wrap.should eq(1)
      lines_wrap.size.should eq(2)
      lines_wrap[1].should end_with("...")

      FacetFixtures.with_temp_dir do |dir|
        img_a = File.join(dir, "a.png")
        img_b = File.join(dir, "b.png")
        File.write(img_a, FacetFixtures.make_solid_png(80, 60, 100_u8, 100_u8, 100_u8))
        File.write(img_b, FacetFixtures.make_solid_png(80, 60, 100_u8, 100_u8, 100_u8))
        out_png = File.join(dir, "labels.png")

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "montage", img_a, img_b, "-o", out_png,
            "--cols", "2", "--padding", "8", "--bg", "0,0,0",
            "--labels", "extremely_long_vehicle_render_filename_front_quarter_view_0001.png,OK",
            "--json",
          ],
          stdout,
          stderr
        )
        rc.should eq(0)

        rendered = Facet::NativeImage.decode_rgba(File.open(out_png, "rb", &.getb_to_end)).not_nil!
        # Gutter between tile 0 (x=8..87) and tile 1 (x=96..175) is x=88..95.
        # Label bar spans y=8..33. Ensure gutter pixels stay pure background (0,0,0).
        (8...34).each do |y|
          (88...96).each do |x|
            off = (y * rendered.width + x) * 4
            rendered.pixels[off].should eq(0_u8)
            rendered.pixels[off + 1].should eq(0_u8)
            rendered.pixels[off + 2].should eq(0_u8)
          end
        end
      end
    end
  end
end
