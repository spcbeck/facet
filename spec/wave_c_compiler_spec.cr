require "./spec_helper"

private def pack_gltf_json_and_bin(dir : String, name : String, gltf_obj, bin_slice : Bytes) : String
  bin_path = File.join(dir, "#{name}.bin")
  gltf_path = File.join(dir, "#{name}.gltf")
  glb_path = File.join(dir, "#{name}.glb")
  File.write(bin_path, bin_slice)
  File.write(gltf_path, gltf_obj.to_json)
  Facet.pack(gltf_path, glb_path)
  glb_path
end

private def make_unit_cube_raw : {Array({Float32, Float32, Float32}), Array(UInt16)}
  verts = [
    {-1.0_f32, -1.0_f32, -1.0_f32}, {1.0_f32, -1.0_f32, -1.0_f32},
    {1.0_f32, 1.0_f32, -1.0_f32}, {-1.0_f32, 1.0_f32, -1.0_f32},
    {-1.0_f32, -1.0_f32, 1.0_f32}, {1.0_f32, -1.0_f32, 1.0_f32},
    {1.0_f32, 1.0_f32, 1.0_f32}, {-1.0_f32, 1.0_f32, 1.0_f32},
  ]
  idx = [
    0_u16, 3_u16, 2_u16, 0_u16, 2_u16, 1_u16,
    4_u16, 5_u16, 6_u16, 4_u16, 6_u16, 7_u16,
    0_u16, 1_u16, 5_u16, 0_u16, 5_u16, 4_u16,
    3_u16, 7_u16, 6_u16, 3_u16, 6_u16, 2_u16,
    0_u16, 4_u16, 7_u16, 0_u16, 7_u16, 3_u16,
    1_u16, 2_u16, 6_u16, 1_u16, 6_u16, 5_u16,
  ]
  {verts, idx}
end

describe "Wave C compiler transforms (collider, instance, scene, skin)" do
  it "generates convex, box, trimesh, and embedded Godot colliders that pass deep validation" do
    FacetFixtures.with_temp_dir do |dir|
      # Build a bumpy cube + interior point (should be ignored by convex hull)
      verts, idx = make_unit_cube_raw
      verts << {0.0_f32, 0.0_f32, 0.0_f32}
      verts << {0.0_f32, 2.0_f32, 0.0_f32} # pyramid peak on +Y
      idx.concat([3_u16, 7_u16, 9_u16, 7_u16, 6_u16, 9_u16, 6_u16, 2_u16, 9_u16, 2_u16, 3_u16, 9_u16])

      io = IO::Memory.new
      verts.each { |(x, y, z)| io.write_bytes(x, IO::ByteFormat::LittleEndian); io.write_bytes(y, IO::ByteFormat::LittleEndian); io.write_bytes(z, IO::ByteFormat::LittleEndian) }
      idx_off = io.pos
      idx.each { |iv| io.write_bytes(iv, IO::ByteFormat::LittleEndian) }
      bin = io.to_slice

      gltf = {
        asset:     {version: "2.0"},
        scene:     0,
        scenes:    [{nodes: [0]}],
        nodes:     [{mesh: 0, name: "Crate"}],
        meshes:    [{name: "CrateMesh", primitives: [{attributes: {POSITION: 0}, indices: 1}]}],
        accessors: [
          {bufferView: 0, componentType: 5126, count: verts.size, type: "VEC3", min: [-1.0, -1.0, -1.0], max: [1.0, 2.0, 1.0]},
          {bufferView: 1, componentType: 5123, count: idx.size, type: "SCALAR"},
        ],
        bufferViews: [
          {buffer: 0, byteOffset: 0, byteLength: verts.size * 12},
          {buffer: 0, byteOffset: idx_off, byteLength: idx.size * 2},
        ],
        buffers: [{uri: "src.bin", byteLength: bin.size}],
      }
      in_glb = pack_gltf_json_and_bin(dir, "src", gltf, bin)

      convex_glb = File.join(dir, "col_convex.glb")
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Facet::CLI.run(["collider", in_glb, "-o", convex_glb, "--mode", "convex", "--json"], stdout, stderr).should eq(0)
      rep_c = Facet::Transforms::ColliderReport.from_json(stdout.to_s)
      rep_c.mode.should eq("convex")
      rep_c.collider_triangles.should be >= 12
      rep_c.collider_vertices.should eq(9) # interior origin point excluded!
      Facet.check(convex_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true

      box_glb = File.join(dir, "col_box.glb")
      rep_b = Facet.collider(in_glb, box_glb, Facet::Transforms::ColliderOptions.new(mode: "box"))
      rep_b.collider_triangles.should eq(12)
      rep_b.collider_vertices.should eq(8)
      Facet.check(box_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true

      trimesh_glb = File.join(dir, "col_tri.glb")
      rep_t = Facet.collider(in_glb, trimesh_glb, Facet::Transforms::ColliderOptions.new(mode: "trimesh", ratio: 0.7))
      rep_t.collider_triangles.should be >= 12
      Facet.check(trimesh_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true

      embed_glb = File.join(dir, "col_embed.glb")
      rep_e = Facet.collider(in_glb, embed_glb, Facet::Transforms::ColliderOptions.new(mode: "convex", embed: true))
      rep_e.embedded?.should be_true
      insp_e = Facet.inspect(embed_glb)
      insp_e.node_names.should contain("Collider-convcolonly")
      Facet.check(embed_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true
    end
  end

  it "collapses repeated identical static meshes into EXT_mesh_gpu_instancing and survives Prune" do
    FacetFixtures.with_temp_dir do |dir|
      verts, idx = make_unit_cube_raw
      io = IO::Memory.new
      verts.each { |(x, y, z)| io.write_bytes(x, IO::ByteFormat::LittleEndian); io.write_bytes(y, IO::ByteFormat::LittleEndian); io.write_bytes(z, IO::ByteFormat::LittleEndian) }
      idx_off = io.pos
      idx.each { |iv| io.write_bytes(iv, IO::ByteFormat::LittleEndian) }
      bin = io.to_slice

      gltf = {
        asset:  {version: "2.0"},
        scene:  0,
        scenes: [{nodes: [0, 1, 2, 3]}],
        nodes:  [
          {mesh: 0, name: "Bolt_0", translation: [0.0, 0.0, 0.0]},
          {mesh: 0, name: "Bolt_1", translation: [3.0, 0.0, 0.0]},
          {mesh: 1, name: "Bolt_2", translation: [6.0, 1.0, 0.0]},
          {mesh: 1, name: "Bolt_3", translation: [9.0, 0.0, 2.0], scale: [1.5, 1.5, 1.5]},
        ],
        meshes: [
          {name: "BoltA", primitives: [{attributes: {POSITION: 0}, indices: 1}]},
          {name: "BoltB", primitives: [{attributes: {POSITION: 0}, indices: 1}]},
        ],
        accessors: [
          {bufferView: 0, componentType: 5126, count: verts.size, type: "VEC3", min: [-1.0, -1.0, -1.0], max: [1.0, 1.0, 1.0]},
          {bufferView: 1, componentType: 5123, count: idx.size, type: "SCALAR"},
        ],
        bufferViews: [
          {buffer: 0, byteOffset: 0, byteLength: verts.size * 12},
          {buffer: 0, byteOffset: idx_off, byteLength: idx.size * 2},
        ],
        buffers: [{uri: "inst.bin", byteLength: bin.size}],
      }
      in_glb = pack_gltf_json_and_bin(dir, "inst", gltf, bin)
      out_glb = File.join(dir, "instanced.glb")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Facet::CLI.run(["instance", in_glb, "-o", out_glb, "--min-instances", "3", "--json"], stdout, stderr).should eq(0)
      rep = Facet::Transforms::InstanceReport.from_json(stdout.to_s)
      rep.groups_created.should eq(1)
      rep.nodes_instanced.should eq(4)
      rep.draw_calls_before.should eq(4)
      rep.draw_calls_after.should eq(1)

      doc = Facet.load(out_glb)
      (doc.root.extensions_used || [] of String).should contain("EXT_mesh_gpu_instancing")
      inst_node = doc.root.nodes.not_nil!.first
      attrs = inst_node.extensions.not_nil!["EXT_mesh_gpu_instancing"].as_h["attributes"].as_h
      doc.accessor_view(attrs["TRANSLATION"].as_i).not_nil!.count.should eq(4)
      Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true
    end
  end

  it "sanitizes negative scales, flattens empty wrappers, scales/rotates, pivots, and renames nodes" do
    FacetFixtures.with_temp_dir do |dir|
      # Single triangle shifted in X/Y behind empty wrapper with negative X scale
      verts = [{100.0_f32, 100.0_f32, 0.0_f32}, {300.0_f32, 100.0_f32, 0.0_f32}, {200.0_f32, 300.0_f32, 0.0_f32}]
      idx = [0_u16, 1_u16, 2_u16]
      io = IO::Memory.new
      verts.each { |(x, y, z)| io.write_bytes(x, IO::ByteFormat::LittleEndian); io.write_bytes(y, IO::ByteFormat::LittleEndian); io.write_bytes(z, IO::ByteFormat::LittleEndian) }
      idx_off = io.pos
      idx.each { |iv| io.write_bytes(iv, IO::ByteFormat::LittleEndian) }
      bin = io.to_slice

      gltf = {
        asset:  {version: "2.0"},
        scene:  0,
        scenes: [{nodes: [0]}],
        nodes:  [
          {name: "EmptyWrapper_001", children: [1], translation: [10.0, 0.0, 0.0]},
          {name: "Wing_001", mesh: 0, scale: [-1.0, 1.0, 1.0]},
        ],
        meshes:    [{name: "TriMesh", primitives: [{attributes: {POSITION: 0}, indices: 1}]}],
        accessors: [
          {bufferView: 0, componentType: 5126, count: 3, type: "VEC3", min: [100.0, 100.0, 0.0], max: [300.0, 300.0, 0.0]},
          {bufferView: 1, componentType: 5123, count: 3, type: "SCALAR"},
        ],
        bufferViews: [
          {buffer: 0, byteOffset: 0, byteLength: 36},
          {buffer: 0, byteOffset: idx_off, byteLength: 6},
        ],
        buffers: [{uri: "scn.bin", byteLength: bin.size}],
      }
      in_glb = pack_gltf_json_and_bin(dir, "scn", gltf, bin)
      out_glb = File.join(dir, "scn_clean.glb")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Facet::CLI.run(
        [
          "scene", in_glb, "-o", out_glb,
          "--bake-negative-scale", "--flatten-empty", "--cm-to-m",
          "--pivot", "bottom-center", "--rename", "_001$", "--replace", "",
          "--json",
        ],
        stdout,
        stderr
      ).should eq(0)

      rep = Facet::Transforms::SceneReport.from_json(stdout.to_s)
      rep.negative_scales_baked.should eq(1)
      rep.empty_nodes_flattened.should eq(1)
      rep.nodes_renamed.should be >= 1
      rep.pivot_applied.should eq("bottom-center")
      rep.scale_applied.should eq(0.01)

      insp = Facet.inspect(out_glb)
      insp.node_names.should contain("Wing")
      bmin = insp.bounds_min.not_nil!
      bmin[1].should be_close(0.0, 1e-4) # bottom-center sets min_y == 0
      Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true
    end
  end

  it "prunes unused joints, clamps bone weights, renormalizes, and compacts IBMs with facet skin" do
    FacetFixtures.with_temp_dir do |dir|
      # 2 verts, 4 joints in skin; vertex uses joints [0, 2] and tiny threshold weight on joint 3; joint 1 unused
      io = IO::Memory.new
      [{0.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 0.0_f32, 0.0_f32}, {0.5_f32, 1.0_f32, 0.0_f32}].each do |(x, y, z)|
        io.write_bytes(x, IO::ByteFormat::LittleEndian); io.write_bytes(y, IO::ByteFormat::LittleEndian); io.write_bytes(z, IO::ByteFormat::LittleEndian)
      end
      j_off = io.pos
      # 3 vertices x 4 uint16 joints: use slots 0 and 2, plus tiny noise on slot 3, none on slot 1
      3.times do
        [0_u16, 2_u16, 3_u16, 0_u16].each { |jv| io.write_bytes(jv, IO::ByteFormat::LittleEndian) }
      end
      w_off = io.pos
      3.times do
        [0.4_f32, 0.4_f32, 0.05_f32, 0.0_f32].each { |wv| io.write_bytes(wv, IO::ByteFormat::LittleEndian) }
      end
      ibm_off = io.pos
      4.times do |ji|
        # Write 4x4 column-major matrix with translation X = ji
        m = [1.0_f32, 0.0_f32, 0.0_f32, 0.0_f32,
             0.0_f32, 1.0_f32, 0.0_f32, 0.0_f32,
             0.0_f32, 0.0_f32, 1.0_f32, 0.0_f32,
             ji.to_f32, 0.0_f32, 0.0_f32, 1.0_f32]
        m.each { |fv| io.write_bytes(fv, IO::ByteFormat::LittleEndian) }
      end
      bin = io.to_slice

      gltf = {
        asset:  {version: "2.0"},
        scene:  0,
        scenes: [{nodes: [0, 1]}],
        nodes:  [
          {name: "Character", mesh: 0, skin: 0},
          {name: "RootJoint", children: [2, 3, 4]},
          {name: "UnusedBone1"},
          {name: "UsedBone2"},
          {name: "TinyBone3"},
        ],
        meshes: [{
          name:       "SkinnedTri",
          primitives: [{attributes: {POSITION: 0, JOINTS_0: 1, WEIGHTS_0: 2}}],
        }],
        skins: [{
          name:                "Rig",
          joints:              [1, 2, 3, 4],
          inverseBindMatrices: 3,
        }],
        accessors: [
          {bufferView: 0, componentType: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 0.0]},
          {bufferView: 1, componentType: 5123, count: 3, type: "VEC4"},
          {bufferView: 2, componentType: 5126, count: 3, type: "VEC4"},
          {bufferView: 3, componentType: 5126, count: 4, type: "MAT4"},
        ],
        bufferViews: [
          {buffer: 0, byteOffset: 0, byteLength: 36},
          {buffer: 0, byteOffset: j_off, byteLength: 24},
          {buffer: 0, byteOffset: w_off, byteLength: 48},
          {buffer: 0, byteOffset: ibm_off, byteLength: 256},
        ],
        buffers: [{uri: "skin.bin", byteLength: bin.size}],
      }
      in_glb = pack_gltf_json_and_bin(dir, "skin", gltf, bin)
      out_glb = File.join(dir, "skin_clean.glb")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Facet::CLI.run(["skin", in_glb, "-o", out_glb, "--max-influences", "2", "--json"], stdout, stderr).should eq(0)
      rep = Facet::Transforms::SkinReport.from_json(stdout.to_s)
      rep.skins_processed.should eq(1)
      rep.joints_before.should eq(4)
      rep.joints_after.should eq(2)
      rep.joints_pruned.should eq(2)
      rep.weights_clamped.should eq(3_i64)
      rep.vertices_renormalized.should eq(3_i64)

      doc = Facet.load(out_glb)
      skin = doc.root.skins.not_nil![0]
      skin.joints.size.should eq(2)
      wv = doc.accessor_view(doc.root.meshes.not_nil![0].primitives[0].attributes["WEIGHTS_0"]).not_nil!
      w0 = wv.read_vec4(0)
      (w0.x + w0.y + w0.z + w0.w).should be_close(1.0, 1e-4)
      doc.accessor_view(skin.inverse_bind_matrices.not_nil!).not_nil!.count.should eq(2)
      Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true)).passed?.should be_true
    end
  end

  it "preserves child world transforms when baking negative scales down a hierarchy" do
    FacetFixtures.with_temp_dir do |dir|
      io = IO::Memory.new
      [{1.0_f32, 0.0_f32, 0.0_f32}, {2.0_f32, 0.0_f32, 0.0_f32}, {1.0_f32, 1.0_f32, 0.0_f32}].each do |(x, y, z)|
        io.write_bytes(x, IO::ByteFormat::LittleEndian)
        io.write_bytes(y, IO::ByteFormat::LittleEndian)
        io.write_bytes(z, IO::ByteFormat::LittleEndian)
      end
      bin = io.to_slice
      gltf = {
        asset:  {version: "2.0"},
        scene:  0,
        scenes: [{nodes: [0]}],
        nodes:  [
          {name: "ParentMirror", scale: [-1.0, 1.0, 1.0], children: [1]},
          {name: "ChildMesh", translation: [2.0, 3.0, 0.0], mesh: 0},
        ],
        meshes: [{
          name:       "Tri",
          primitives: [{attributes: {POSITION: 0}, mode: 4}],
        }],
        accessors: [
          {bufferView: 0, componentType: 5126, count: 3, type: "VEC3", min: [1.0, 0.0, 0.0], max: [2.0, 1.0, 0.0]},
        ],
        bufferViews: [{buffer: 0, byteOffset: 0, byteLength: bin.size}],
        buffers:     [{uri: "hier.bin", byteLength: bin.size}],
      }
      in_glb = pack_gltf_json_and_bin(dir, "hier", gltf, bin)
      doc = Facet.load(in_glb, strict: true)

      Facet::Transforms::Scene.apply(doc, Facet::Transforms::SceneOptions.new(bake_negative_scale: true))

      nodes = doc.root.nodes.not_nil!
      parent_m = Facet::Math::Mat4.from_trs(Facet::Math::Vec3.new, Facet::Math::Quat.identity, Facet::Math::Vec3.new(1.0, 1.0, 1.0))
      child_m = Facet::Math::Mat4.from_array(nodes[1].matrix.not_nil!)
      child_m.det3x3.should be > 0.0
      (nodes[0].scale.not_nil![0]).should be > 0.0

      pv = doc.accessor_view(doc.root.meshes.not_nil![nodes[1].mesh.not_nil!].primitives[0].attributes["POSITION"]).not_nil!
      world_v0 = (parent_m * child_m).transform_point(pv.read_vec3(0))
      # Original: parent (-1,1,1) * (child_trans(2,3,0) + (1,0,0)) = (-3, 3, 0)
      world_v0.x.should be_close(-3.0, 1e-5)
      world_v0.y.should be_close(3.0, 1e-5)
      world_v0.z.should be_close(0.0, 1e-5)
    end
  end
end
