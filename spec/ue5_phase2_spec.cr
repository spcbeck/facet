require "./spec_helper"

private def with_temp_dir(& : String ->)
  dir = File.tempname("facet_ue5_spec")
  FileUtils.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def make_ue5_box_doc(name : String = "SM_Crate", with_uv1 : Bool = false, overlapping_uv1 : Bool = false, with_colors : Bool = false, with_tangents : Bool = false, two_materials : Bool = false) : Facet::Document
  # Simple closed 24-vertex unit cube (0..1 on each axis, 12 tris, watertight)
  faces = [
    # +Z
    { {0.0, 0.0, 1.0}, {1.0, 0.0, 1.0}, {1.0, 1.0, 1.0}, {0.0, 1.0, 1.0}, {0.0, 0.0, 1.0} },
    # -Z
    { {1.0, 0.0, 0.0}, {0.0, 0.0, 0.0}, {0.0, 1.0, 0.0}, {1.0, 1.0, 0.0}, {0.0, 0.0, -1.0} },
    # +X
    { {1.0, 0.0, 1.0}, {1.0, 0.0, 0.0}, {1.0, 1.0, 0.0}, {1.0, 1.0, 1.0}, {1.0, 0.0, 0.0} },
    # -X
    { {0.0, 0.0, 0.0}, {0.0, 0.0, 1.0}, {0.0, 1.0, 1.0}, {0.0, 1.0, 0.0}, {-1.0, 0.0, 0.0} },
    # +Y
    { {0.0, 1.0, 1.0}, {1.0, 1.0, 1.0}, {1.0, 1.0, 0.0}, {0.0, 1.0, 0.0}, {0.0, 1.0, 0.0} },
    # -Y
    { {0.0, 0.0, 0.0}, {1.0, 0.0, 0.0}, {1.0, 0.0, 1.0}, {0.0, 0.0, 1.0}, {0.0, -1.0, 0.0} },
  ]

  pos_io = IO::Memory.new
  nrm_io = IO::Memory.new
  uv0_io = IO::Memory.new
  uv1_io = IO::Memory.new
  col_io = IO::Memory.new
  tan_io = IO::Memory.new
  idx_io = IO::Memory.new

  faces.each_with_index do |face, fi|
    v0, v1, v2, v3, n = face
    col_i = fi % 3
    row_i = fi // 3
    # Non-overlapping 3x2 grid tiles for UV1, or identical [0,1] square when overlapping
    u_min = overlapping_uv1 ? 0.0 : col_i * 0.33 + 0.02
    u_max = overlapping_uv1 ? 1.0 : col_i * 0.33 + 0.30
    v_min = overlapping_uv1 ? 0.0 : row_i * 0.50 + 0.04
    v_max = overlapping_uv1 ? 1.0 : row_i * 0.50 + 0.46

    { {v0, 0.0, 0.0, u_min, v_min}, {v1, 1.0, 0.0, u_max, v_min}, {v2, 1.0, 1.0, u_max, v_max}, {v3, 0.0, 1.0, u_min, v_max} }.each do |pt, u0, v0t, u1, v1t|
      pos_io.write_bytes(pt[0].to_f32, IO::ByteFormat::LittleEndian)
      pos_io.write_bytes(pt[1].to_f32, IO::ByteFormat::LittleEndian)
      pos_io.write_bytes(pt[2].to_f32, IO::ByteFormat::LittleEndian)
      nrm_io.write_bytes(n[0].to_f32, IO::ByteFormat::LittleEndian)
      nrm_io.write_bytes(n[1].to_f32, IO::ByteFormat::LittleEndian)
      nrm_io.write_bytes(n[2].to_f32, IO::ByteFormat::LittleEndian)
      uv0_io.write_bytes(u0.to_f32, IO::ByteFormat::LittleEndian)
      uv0_io.write_bytes(v0t.to_f32, IO::ByteFormat::LittleEndian)
      uv1_io.write_bytes(u1.to_f32, IO::ByteFormat::LittleEndian)
      uv1_io.write_bytes(v1t.to_f32, IO::ByteFormat::LittleEndian)
      col_io.write_bytes(0.8_f32, IO::ByteFormat::LittleEndian)
      col_io.write_bytes(0.4_f32, IO::ByteFormat::LittleEndian)
      col_io.write_bytes(0.2_f32, IO::ByteFormat::LittleEndian)
      tan_io.write_bytes(1.0_f32, IO::ByteFormat::LittleEndian)
      tan_io.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
      tan_io.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
      tan_io.write_bytes(1.0_f32, IO::ByteFormat::LittleEndian)
    end
    base = (fi * 4).to_u16
    {base, base + 1, base + 2, base, base + 2, base + 3}.each do |iv|
      idx_io.write_bytes(iv.to_u16, IO::ByteFormat::LittleEndian)
    end
  end

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: name, mesh: 0)],
    meshes: [] of Facet::Schema::Mesh,
    materials: two_materials ? [
      Facet::Schema::Material.new(name: "M_Wood", pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_factor: [0.6, 0.4, 0.2, 1.0], metallic_factor: 0.0, roughness_factor: 0.8)),
      Facet::Schema::Material.new(name: "M_Iron", pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_factor: [0.3, 0.3, 0.35, 1.0], metallic_factor: 0.9, roughness_factor: 0.4)),
    ] : [
      Facet::Schema::Material.new(name: "M_Wood", pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(base_color_factor: [0.6, 0.4, 0.2, 1.0], metallic_factor: 0.0, roughness_factor: 0.8)),
    ],
    accessors: [] of Facet::Schema::Accessor,
    buffer_views: [] of Facet::Schema::BufferView,
    buffers: [] of Facet::Schema::Buffer
  )
  doc = Facet::Document.new(root, [] of Bytes?)
  pos_acc = doc.append_accessor(pos_io.to_slice, Facet::AccessorView::FLOAT, 24, "VEC3", target: Facet::AccessorView::ARRAY_BUFFER, min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 1.0])
  nrm_acc = doc.append_accessor(nrm_io.to_slice, Facet::AccessorView::FLOAT, 24, "VEC3", target: Facet::AccessorView::ARRAY_BUFFER)
  uv0_acc = doc.append_accessor(uv0_io.to_slice, Facet::AccessorView::FLOAT, 24, "VEC2", target: Facet::AccessorView::ARRAY_BUFFER)

  attrs = {"POSITION" => pos_acc, "NORMAL" => nrm_acc, "TEXCOORD_0" => uv0_acc}
  attrs["TEXCOORD_1"] = doc.append_accessor(uv1_io.to_slice, Facet::AccessorView::FLOAT, 24, "VEC2", target: Facet::AccessorView::ARRAY_BUFFER) if with_uv1
  attrs["COLOR_0"] = doc.append_accessor(col_io.to_slice, Facet::AccessorView::FLOAT, 24, "VEC3", target: Facet::AccessorView::ARRAY_BUFFER) if with_colors
  attrs["TANGENT"] = doc.append_accessor(tan_io.to_slice, Facet::AccessorView::FLOAT, 24, "VEC4", target: Facet::AccessorView::ARRAY_BUFFER) if with_tangents

  idx_all = idx_io.to_slice
  if two_materials
    idx_a = doc.append_accessor(idx_all[0, 36], Facet::AccessorView::UNSIGNED_SHORT, 18, "SCALAR", target: Facet::AccessorView::ELEMENT_ARRAY_BUFFER)
    idx_b = doc.append_accessor(idx_all[36, 36], Facet::AccessorView::UNSIGNED_SHORT, 18, "SCALAR", target: Facet::AccessorView::ELEMENT_ARRAY_BUFFER)
    root.meshes = [
      Facet::Schema::Mesh.new(name: name, primitives: [
        Facet::Schema::Primitive.new(attributes: attrs.dup, indices: idx_a, material: 0, mode: 4),
        Facet::Schema::Primitive.new(attributes: attrs.dup, indices: idx_b, material: 1, mode: 4),
      ]),
    ]
  else
    idx_acc = doc.append_accessor(idx_all, Facet::AccessorView::UNSIGNED_SHORT, 36, "SCALAR", target: Facet::AccessorView::ELEMENT_ARRAY_BUFFER)
    root.meshes = [
      Facet::Schema::Mesh.new(name: name, primitives: [
        Facet::Schema::Primitive.new(attributes: attrs, indices: idx_acc, material: 0, mode: 4),
      ]),
    ]
  end
  doc
end

describe "Facet UE5 Phase 2" do
  it "emits UCX/UBX/USP/UCP collider nodes without KHR_physics_rigid_bodies under convention ue5" do
    {"convex" => "UCX_", "box" => "UBX_", "sphere" => "USP_", "capsule" => "UCP_"}.each do |mode, pref|
      doc = make_ue5_box_doc("SM_Crate")
      rep = Facet::Transforms::Collider.apply(doc, Facet::Transforms::ColliderOptions.new(mode: mode, embed: true, convention: "ue5"))
      rep.convention.should eq("ue5")
      rep.khr_physics?.should be_false
      rep.node_name.should eq("#{pref}SM_Crate_01")
      rep.collider_triangles.should be > 0
      (doc.root.extensions_used || [] of String).includes?(Facet::Schema::Extensions::KHR_PHYSICS_RIGID_BODIES).should be_false
      (doc.root.extensions_used || [] of String).includes?(Facet::Schema::Extensions::KHR_IMPLICIT_SHAPES).should be_false
      col_node = doc.root.nodes.not_nil!.find { |n| n.name == "#{pref}SM_Crate_01" }
      col_node.should_not be_nil
      col_node.not_nil!.mesh.should_not be_nil
      col_node.not_nil!.extensions.should be_nil
    end
  end

  it "preserves SOCKET_* and UE5 collision nodes during join, prune, and lod" do
    with_temp_dir do |dir|
      doc = make_ue5_box_doc("SM_Crate")
      Facet::Transforms::Collider.apply(doc, Facet::Transforms::ColliderOptions.new(mode: "box", embed: true, convention: "ue5"))
      nodes = doc.root.nodes.not_nil!
      socket_idx = nodes.size
      nodes << Facet::Schema::Node.new(name: "SOCKET_Handle", translation: [0.5, 0.5, 1.0])
      doc.root.scenes.not_nil![0].nodes.not_nil! << socket_idx

      Facet::Transforms::Join.apply(doc, Facet::Transforms::JoinOptions.new)
      Facet::Transforms::Prune.apply(doc)
      names_after = doc.root.nodes.not_nil!.compact_map(&.name)
      names_after.should contain("UBX_SM_Crate_01")
      names_after.should contain("SOCKET_Handle")

      lod_rep = Facet::Transforms::Lod.generate(doc, "SM_Crate", ".glb", Facet::Transforms::LodOptions.new(
        tiers: [Facet::Transforms::LodTierSpec.new(0.25)],
        join: true,
        output_dir: dir
      ))
      lod_doc = Facet.load(lod_rep.tiers[0].output)
      lod_names = lod_doc.root.nodes.not_nil!.compact_map(&.name)
      lod_names.should contain("UBX_SM_Crate_01")
      lod_names.should contain("SOCKET_Handle")
      # Box collider stays 12 triangles (not simplified)
      col_node = lod_doc.root.nodes.not_nil!.find! { |n| n.name == "UBX_SM_Crate_01" }
      col_mesh = lod_doc.root.meshes.not_nil![col_node.mesh.not_nil!]
      Facet::DocumentMetrics.primitive_triangles(lod_doc, col_mesh.primitives[0]).should eq(12)
    end
  end

  it "applies UE5 coordinate/scale normalization preset and validates tangents" do
    doc_no_tan = make_ue5_box_doc("SM_Box", with_tangents: false)
    rep = Facet::Transforms::Normalize.apply(doc_no_tan, Facet::Transforms::NormalizeOptions.new(preset: "ue5", ground: true))
    rep.preset.should eq("ue5")
    rep.scale_factor.should eq(100.0)
    rep.rotation.should eq([0.5, 0.5, 0.5, 0.5])
    rep.tangents_valid.should be_false
    rep.missing_tangents.should eq(1)

    doc_tan = make_ue5_box_doc("SM_Box", with_tangents: true)
    rep2 = Facet::Transforms::Normalize.apply(doc_tan, Facet::Transforms::NormalizeOptions.new(preset: "ue5", ground: true))
    rep2.tangents_valid.should be_true
    rep2.missing_tangents.should eq(0)
  end

  it "skips external LOD generation when nanite is enabled in optimize" do
    with_temp_dir do |dir|
      in_path = File.join(dir, "SM_Crate.glb")
      out_path = File.join(dir, "out", "SM_Crate.glb")
      Facet::Packer.save_document(make_ue5_box_doc("SM_Crate", with_tangents: true), in_path)

      rep = Facet.optimize(in_path, out_path, Facet::Transforms::OptimizeOptions.new(
        nanite: true,
        emit_lods: true,
        lod_tiers: "0.5,0.25"
      ))
      rep.nanite?.should be_true
      rep.lod.should be_nil
      Dir.glob(File.join(dir, "out", "*_lod*.glb")).should be_empty
    end
  end

  it "runs UE5 checks for watertightness, slivers, material slots, bone influences, root bones, UV1 overlap, and tangents" do
    good_doc = make_ue5_box_doc("SM_Crate", with_uv1: true, overlapping_uv1: false, with_tangents: true, two_materials: false)
    good_res = Facet::Checker.check_document(good_doc, config: Facet::Checker::CheckConfig.new(
      check_watertight: true,
      check_sliver_tris: true,
      max_material_slots: 1,
      check_uv1_non_overlap: true,
      require_tangents: true
    ))
    good_res.passed?.should be_true, "unexpected issues: #{good_res.issues.map(&.message)}"

    bad_mat_uv = make_ue5_box_doc("SM_Bad", with_uv1: true, overlapping_uv1: true, with_tangents: false, two_materials: true)
    bad_res = Facet::Checker.check_document(bad_mat_uv, config: Facet::Checker::CheckConfig.new(
      max_material_slots: 1,
      check_uv1_non_overlap: true,
      require_tangents: true
    ))
    codes = bad_res.issues.map(&.code)
    codes.should contain("BUDGET_MAX_MATERIAL_SLOTS")
    codes.should contain("ASSERT_UV1_OVERLAP")
    codes.should contain("ASSERT_REQUIRE_TANGENTS")

    # Skeletal checks: 2 root bones and > 4 bone influences
    skel_doc = make_ue5_box_doc("SK_Bot", with_tangents: true)
    nodes = skel_doc.root.nodes.not_nil!
    j0 = nodes.size; nodes << Facet::Schema::Node.new(name: "RootA")
    j1 = nodes.size; nodes << Facet::Schema::Node.new(name: "RootB")
    skel_doc.root.skins = [Facet::Schema::Skin.new(joints: [j0, j1], name: "BotSkin")]
    nodes[0].skin = 0

    j_bytes = Bytes.new(24 * 4, 0_u8)
    w_bytes = Bytes.new(24 * 16)
    24.times do |i|
      IO::ByteFormat::LittleEndian.encode(0.2_f32, w_bytes[i * 16, 4])
      IO::ByteFormat::LittleEndian.encode(0.2_f32, w_bytes[i * 16 + 4, 4])
      IO::ByteFormat::LittleEndian.encode(0.2_f32, w_bytes[i * 16 + 8, 4])
      IO::ByteFormat::LittleEndian.encode(0.2_f32, w_bytes[i * 16 + 12, 4])
    end
    w1_bytes = Bytes.new(24 * 16)
    24.times do |i|
      IO::ByteFormat::LittleEndian.encode(0.2_f32, w1_bytes[i * 16, 4])
    end
    prim = skel_doc.root.meshes.not_nil![0].primitives[0]
    prim.attributes["JOINTS_0"] = skel_doc.append_accessor(j_bytes, Facet::AccessorView::UNSIGNED_BYTE, 24, "VEC4", target: Facet::AccessorView::ARRAY_BUFFER)
    prim.attributes["WEIGHTS_0"] = skel_doc.append_accessor(w_bytes, Facet::AccessorView::FLOAT, 24, "VEC4", target: Facet::AccessorView::ARRAY_BUFFER)
    prim.attributes["JOINTS_1"] = skel_doc.append_accessor(j_bytes, Facet::AccessorView::UNSIGNED_BYTE, 24, "VEC4", target: Facet::AccessorView::ARRAY_BUFFER)
    prim.attributes["WEIGHTS_1"] = skel_doc.append_accessor(w1_bytes, Facet::AccessorView::FLOAT, 24, "VEC4", target: Facet::AccessorView::ARRAY_BUFFER)

    sk_res = Facet::Checker.check_document(skel_doc, config: Facet::Checker::CheckConfig.new(
      max_bone_influences: 4,
      require_single_root_bone: true
    ))
    sk_codes = sk_res.issues.map(&.code)
    sk_codes.should contain("ASSERT_MAX_BONE_INFLUENCES")
    sk_codes.should contain("ASSERT_SINGLE_ROOT_BONE")

    sk_res8 = Facet::Checker.check_document(skel_doc, config: Facet::Checker::CheckConfig.new(max_bone_influences: 8))
    sk_res8.issues.map(&.code).should_not contain("ASSERT_MAX_BONE_INFLUENCES")
  end

  it "exports pure-Crystal ASCII OpenUSD (.usda) with UsdSkel, collision meshes, sockets, UV0/UV1, colors, and materials" do
    with_temp_dir do |dir|
      doc = make_ue5_box_doc("SK_Prop", with_uv1: true, with_colors: true, with_tangents: true, two_materials: true)
      Facet::Transforms::Collider.apply(doc, Facet::Transforms::ColliderOptions.new(mode: "convex", embed: true, convention: "ue5"))
      nodes = doc.root.nodes.not_nil!
      sock_i = nodes.size
      nodes << Facet::Schema::Node.new(name: "SOCKET_Muzzle", translation: [0.0, 0.5, 1.0])
      j0 = nodes.size; nodes << Facet::Schema::Node.new(name: "Root")
      j1 = nodes.size; nodes << Facet::Schema::Node.new(name: "Tip", translation: [0.0, 1.0, 0.0])
      nodes[j0].children = [j1]
      doc.root.skins = [Facet::Schema::Skin.new(joints: [j0, j1], name: "PropSkel")]
      nodes[0].skin = 0
      doc.root.scenes.not_nil![0].nodes.not_nil! << sock_i << j0

      j_bytes = Bytes.new(24 * 4, 0_u8)
      w_bytes = Bytes.new(24 * 16)
      24.times do |i|
        IO::ByteFormat::LittleEndian.encode(1.0_f32, w_bytes[i * 16, 4])
      end
      j_acc = doc.append_accessor(j_bytes, Facet::AccessorView::UNSIGNED_BYTE, 24, "VEC4", target: Facet::AccessorView::ARRAY_BUFFER)
      w_acc = doc.append_accessor(w_bytes, Facet::AccessorView::FLOAT, 24, "VEC4", target: Facet::AccessorView::ARRAY_BUFFER)
      doc.root.meshes.not_nil![0].primitives.each do |prim|
        prim.attributes["JOINTS_0"] = j_acc
        prim.attributes["WEIGHTS_0"] = w_acc
      end

      usda_path = File.join(dir, "SK_Prop.usda")
      rep = Facet::USDA.write(doc, usda_path)
      rep.skeletons.should eq(1)
      rep.collision_meshes.should eq(1)
      rep.sockets.should eq(1)
      rep.materials.should eq(2)

      text = File.read(usda_path)
      text.should contain("#usda 1.0")
      text.should contain("metersPerUnit = 0.01")
      text.should contain("upAxis = \"Z\"")
      text.should contain("def SkelRoot \"SkelRoot\"")
      text.should contain("def Skeleton \"PropSkel\"")
      text.should contain("uniform token[] joints = [\"Root\", \"Root/Tip\"]")
      text.should contain("primvars:st")
      text.should contain("primvars:st1")
      text.should contain("primvars:displayColor")
      text.should contain("primvars:tangent")
      text.should contain("def GeomSubset \"M_Wood\"")
      text.should contain("def GeomSubset \"M_Iron\"")
      text.should contain("def Mesh \"UCX_SK_Prop_01\"")
      text.should contain("def Xform \"SOCKET_Muzzle\"")
      text.should contain("SkelBindingAPI")
      text.should contain("UsdPreviewSurface")

      insp = Facet::USDA.inspect(usda_path)
      insp.up_axis.should eq("Z")
      insp.meters_per_unit.should eq(0.01)
      insp.ue5_collision_nodes.should eq(["UCX_SK_Prop_01"])
      insp.socket_nodes.should eq(["SOCKET_Muzzle"])
      insp.material_names.should eq(["M_Wood", "M_Iron"])
      insp.uv_channels.should eq(2)
      insp.skeletons.should eq(1)
    end
  end
end
