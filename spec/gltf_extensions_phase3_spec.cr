require "./spec_helper"
require "compress/gzip"

private def make_spz_payload(num_points : UInt32) : Bytes
  raw = Bytes.new(16, 0_u8)
  IO::ByteFormat::LittleEndian.encode(0x5053474E_u32, raw[0, 4]) # NGSP magic
  IO::ByteFormat::LittleEndian.encode(2_u32, raw[4, 4])          # version
  IO::ByteFormat::LittleEndian.encode(num_points, raw[8, 4])     # numPoints
  raw[12] = 0_u8
  raw[13] = 12_u8
  gz_io = IO::Memory.new
  Compress::Gzip::Writer.open(gz_io, &.write(raw))
  gz_io.to_slice
end

private def build_tri_doc(offset_x : Float32 = 0.0_f32, offset_y : Float32 = 0.0_f32, offset_z : Float32 = 0.0_f32) : Facet::Document
  bin = IO::Memory.new
  [
    0.0_f32 + offset_x, 0.0_f32 + offset_y, 0.0_f32 + offset_z,
    2.0_f32 + offset_x, 0.0_f32 + offset_y, 0.0_f32 + offset_z,
    2.0_f32 + offset_x, 4.0_f32 + offset_y, 2.0_f32 + offset_z,
  ].each { |coord| bin.write_bytes(coord, IO::ByteFormat::LittleEndian) }
  [0_u16, 1_u16, 2_u16].each { |idx| bin.write_bytes(idx, IO::ByteFormat::LittleEndian) }
  bin_bytes = bin.to_slice

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "Box", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "BoxMesh",
        primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0}, indices: 1, mode: 4)]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(
        buffer_view: 0,
        component_type: 5126,
        count: 3,
        type: "VEC3",
        min: [0.0 + offset_x, 0.0 + offset_y, 0.0 + offset_z],
        max: [2.0 + offset_x, 4.0 + offset_y, 2.0 + offset_z]
      ),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5123, count: 3, type: "SCALAR"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 36, target: 34962),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 36, byte_length: 6, target: 34963),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: bin_bytes.size)]
  )
  Facet::Document.new(root, [bin_bytes.as(Bytes?)])
end

private def build_gaussian_splat_doc(
  compressed : Bool = false,
  nested_spz : Bool = true,
  num_points : UInt32 = 250_u32,
  mode : Int32 = 0,
  include_unused_bv : Bool = false,
) : Facet::Document
  pos_io = IO::Memory.new
  point_count = compressed ? 1 : num_points.to_i32
  point_count.times do |idx|
    pos_io.write_bytes(idx.to_f32 * 0.1_f32, IO::ByteFormat::LittleEndian)
    pos_io.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    pos_io.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
  end
  pos_bytes = pos_io.to_slice
  unused_bytes = Bytes.new(16, 0xAA_u8)
  spz_bytes = compressed ? make_spz_payload(num_points) : Bytes.empty

  bin = IO::Memory.new
  bin.write(pos_bytes)
  unused_offset = bin.size
  if include_unused_bv
    bin.write(unused_bytes)
  end
  spz_offset = bin.size
  bin.write(spz_bytes) if compressed
  total_bin = bin.to_slice

  bvs = [Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: pos_bytes.size, target: 34962)]
  if include_unused_bv
    bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: unused_offset, byte_length: unused_bytes.size)
  end
  spz_bv_idx = if compressed
                 idx = bvs.size
                 bvs << Facet::Schema::BufferView.new(buffer: 0, byte_offset: spz_offset, byte_length: spz_bytes.size)
                 idx
               end

  used = [Facet::Schema::Extensions::KHR_GAUSSIAN_SPLATTING]
  prim_exts = {} of String => JSON::Any
  if compressed && spz_bv_idx
    if nested_spz
      used << Facet::Schema::Extensions::KHR_GAUSSIAN_SPLATTING_SPZ
      prim_exts[Facet::Schema::Extensions::KHR_GAUSSIAN_SPLATTING] = JSON::Any.new({
        "extensions" => JSON::Any.new({
          Facet::Schema::Extensions::KHR_GAUSSIAN_SPLATTING_SPZ => JSON::Any.new({
            "bufferView" => JSON::Any.new(spz_bv_idx.to_i64),
          }),
        }),
      })
    else
      used << Facet::Schema::Extensions::KHR_SPZ_GAUSSIAN_SPLATS_ALT
      prim_exts[Facet::Schema::Extensions::KHR_GAUSSIAN_SPLATTING] = JSON::Any.new({} of String => JSON::Any)
      prim_exts[Facet::Schema::Extensions::KHR_SPZ_GAUSSIAN_SPLATS_ALT] = JSON::Any.new({
        "bufferView" => JSON::Any.new(spz_bv_idx.to_i64),
      })
    end
  else
    prim_exts[Facet::Schema::Extensions::KHR_GAUSSIAN_SPLATTING] = JSON::Any.new({
      "kernel" => JSON::Any.new("ellipse"),
    })
  end

  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "SplatCloud", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "SplatMesh",
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0},
            mode: mode,
            extensions: prim_exts
          ),
        ]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(
        buffer_view: 0,
        component_type: 5126,
        count: point_count,
        type: "VEC3",
        min: [0.0, 0.0, 0.0],
        max: [point_count.to_f64, 0.0, 0.0]
      ),
    ],
    buffer_views: bvs,
    buffers: [Facet::Schema::Buffer.new(byte_length: total_bin.size)],
    extensions_used: used
  )
  Facet::Document.new(root, [total_bin.as(Bytes?)])
end

describe "Phase 3 glTF extensions" do
  describe "KHR_gaussian_splatting" do
    it "inspects uncompressed and SPZ-compressed splat primitives accurately" do
      uncompressed = build_gaussian_splat_doc(compressed: false, num_points: 64_u32)
      u_rep = Facet::Inspector.inspect(uncompressed)
      u_rep.splats.should eq(64)
      u_rep.splat_primitives.should eq(1)
      u_rep.compressed_splat_primitives.should eq(0)

      nested_spz = build_gaussian_splat_doc(compressed: true, nested_spz: true, num_points: 1200_u32)
      n_rep = Facet::Inspector.inspect(nested_spz)
      n_rep.splats.should eq(1200)
      n_rep.splat_primitives.should eq(1)
      n_rep.compressed_splat_primitives.should eq(1)

      direct_spz = build_gaussian_splat_doc(compressed: true, nested_spz: false, num_points: 800_u32)
      d_rep = Facet::Inspector.inspect(direct_spz)
      d_rep.splats.should eq(800)
      d_rep.splat_primitives.should eq(1)
      d_rep.compressed_splat_primitives.should eq(1)
    end

    it "validates mode, SPZ bufferView bounds, and splat budgets" do
      valid = build_gaussian_splat_doc(compressed: true, num_points: 500_u32)
      Facet::Checker.check_document(valid, config: Facet::Checker::CheckConfig.new).passed?.should be_true

      over_budget = Facet::Checker.check_document(valid, config: Facet::Checker::CheckConfig.new(max_splats: 400_i64))
      over_budget.passed?.should be_false
      over_budget.issues.any? { |issue| issue.code == "BUDGET_MAX_SPLATS" }.should be_true

      bad_mode = build_gaussian_splat_doc(compressed: false, mode: 4)
      mode_check = Facet::Checker.check_document(bad_mode, config: Facet::Checker::CheckConfig.new)
      mode_check.passed?.should be_false
      mode_check.issues.any? { |issue| issue.code == "EXTENSION_INVALID" }.should be_true

      uncomp = build_gaussian_splat_doc(compressed: false, num_points: 32_u32)
      spz_budget = Facet::Checker.check_document(uncomp, config: Facet::Checker::CheckConfig.new(forbid_uncompressed_splats: true))
      spz_budget.passed?.should be_false
      spz_budget.issues.any? { |issue| issue.code == "BUDGET_UNCOMPRESSED_SPLATS" }.should be_true

      bad_bv = build_gaussian_splat_doc(compressed: true, num_points: 500_u32)
      gs_hash = bad_bv.root.meshes.not_nil![0].primitives[0].extensions.not_nil!["KHR_gaussian_splatting"].as_h
      gs_hash["extensions"].as_h["KHR_gaussian_splatting_compression_spz"].as_h["bufferView"] = JSON::Any.new(99_i64)
      bv_check = Facet::Checker.check_document(bad_bv, config: Facet::Checker::CheckConfig.new)
      bv_check.passed?.should be_false
      bv_check.issues.any? { |issue| issue.code == "BUFFER_VIEW_BOUNDS" }.should be_true
    end

    it "preserves splat primitives across geometry transforms and remaps SPZ bufferView during prune" do
      spz_doc = build_gaussian_splat_doc(compressed: true, num_points: 420_u32, include_unused_bv: true)
      bv_before = Facet::Schema::Extensions.spz_buffer_view(spz_doc.root.meshes.not_nil![0].primitives[0])
      bv_before.should eq(2)

      Facet::Transforms::Simplify.apply(spz_doc, Facet::Transforms::SimplifyOptions.new(ratio: 0.5))
      Facet::Transforms::Weld.apply(spz_doc)
      Facet::Transforms::Quantize.apply(spz_doc)
      Facet::Transforms::MeshoptCompress.apply(spz_doc)
      Facet::Transforms::Prune.apply(spz_doc)

      bv_after = Facet::Schema::Extensions.spz_buffer_view(spz_doc.root.meshes.not_nil![0].primitives[0])
      bv_after.should eq(1)
      Facet::Inspector.inspect(spz_doc).splats.should eq(420)
      Facet::Checker.check_document(spz_doc, config: Facet::Checker::CheckConfig.new).passed?.should be_true
    end
  end

  describe "KHR_physics_rigid_bodies and KHR_implicit_shapes" do
    it "generates box, sphere, and capsule implicit colliders with zero triangle bloat" do
      doc_box = build_tri_doc(10.0_f32, 20.0_f32, 30.0_f32)
      rep_box = Facet::Transforms::Collider.apply(
        doc_box,
        Facet::Transforms::ColliderOptions.new(mode: "box", khr_physics: true, physics_mass: 7.5, embed: true)
      )
      rep_box.khr_physics?.should be_true
      rep_box.collider_triangles.should eq(0)
      ins_box = Facet::Inspector.inspect(doc_box)
      ins_box.physics_rigid_bodies.should eq(1)
      ins_box.physics_colliders.should eq(1)
      ins_box.implicit_shapes.should eq(1)

      col_node = doc_box.root.nodes.not_nil![1]
      col_node.translation.should eq([11.0, 22.0, 31.0])
      rb = col_node.extensions.not_nil!["KHR_physics_rigid_bodies"].as_h
      rb["motion"].as_h["mass"].as_f.should eq(7.5)
      Facet::Checker.check_document(doc_box, config: Facet::Checker::CheckConfig.new(require_physics_collider: true)).passed?.should be_true

      doc_sphere = build_tri_doc
      rep_sph = Facet::Transforms::Collider.apply(doc_sphere, Facet::Transforms::ColliderOptions.new(mode: "sphere"))
      rep_sph.khr_physics?.should be_true
      rep_sph.collider_triangles.should eq(0)
      Facet::Inspector.inspect(doc_sphere).implicit_shapes.should eq(1)
      sph_roundtrip = Facet::Document.from_glb(doc_sphere.to_glb_bytes)
      Facet::Checker.check_document(sph_roundtrip, config: Facet::Checker::CheckConfig.new(require_physics_collider: true)).passed?.should be_true

      doc_cap = build_tri_doc
      rep_cap = Facet::Transforms::Collider.apply(doc_cap, Facet::Transforms::ColliderOptions.new(mode: "capsule", physics_mass: 2.0))
      rep_cap.khr_physics?.should be_true
      rep_cap.collider_triangles.should eq(0)
      Facet::Checker.check_document(doc_cap, config: Facet::Checker::CheckConfig.new(require_physics_collider: true)).passed?.should be_true
    end

    it "embeds convex mesh colliders with KHR_physics_rigid_bodies and keeps mesh refs alive in prune" do
      doc = build_tri_doc
      Facet::Transforms::Collider.apply(
        doc,
        Facet::Transforms::ColliderOptions.new(mode: "convex", embed: true, khr_physics: true, physics_mass: 4.0)
      )
      ins = Facet::Inspector.inspect(doc)
      ins.physics_rigid_bodies.should eq(1)
      ins.physics_colliders.should eq(1)
      Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(require_physics_collider: true)).passed?.should be_true

      # Move collider node reference onto an invisible physics-only helper mesh (not directly rendered on a node)
      # and insert an unused mesh at index 1 to test node-extension mesh remapping during Prune.apply.
      meshes = doc.root.meshes.not_nil!
      meshes.insert(1, Facet::Schema::Mesh.new(name: "UnusedMesh", primitives: [] of Facet::Schema::Primitive))
      col_node = doc.root.nodes.not_nil![1]
      col_node.mesh = nil
      geom = col_node.extensions.not_nil!["KHR_physics_rigid_bodies"].as_h["collider"].as_h["geometry"].as_h
      geom["mesh"] = JSON::Any.new(2_i64)

      Facet::Transforms::Prune.apply(doc)
      doc.root.meshes.not_nil!.size.should eq(2)
      updated_geom = col_node.extensions.not_nil!["KHR_physics_rigid_bodies"].as_h["collider"].as_h["geometry"].as_h
      updated_geom["mesh"].as_i64.should eq(1)
      Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(require_physics_collider: true)).passed?.should be_true
    end

    it "flags missing physics colliders and invalid implicit shape definitions" do
      plain = build_tri_doc
      missing = Facet::Checker.check_document(plain, config: Facet::Checker::CheckConfig.new(require_physics_collider: true))
      missing.passed?.should be_false
      missing.issues.any? { |issue| issue.code == "ASSERT_REQUIRE_PHYSICS_COLLIDER" }.should be_true

      Facet::Transforms::Collider.apply(plain, Facet::Transforms::ColliderOptions.new(mode: "box", khr_physics: true))
      shapes = plain.root.extensions.not_nil!["KHR_implicit_shapes"].as_h["shapes"].as_a
      shapes[0].as_h["box"].as_h["size"] = JSON::Any.new([JSON::Any.new(-1.0), JSON::Any.new(1.0), JSON::Any.new(1.0)])
      rb = plain.root.nodes.not_nil![0].extensions.not_nil!["KHR_physics_rigid_bodies"].as_h
      rb["collider"].as_h["geometry"].as_h["shape"] = JSON::Any.new(5_i64)

      bad = Facet::Checker.check_document(plain, config: Facet::Checker::CheckConfig.new)
      bad.passed?.should be_false
      bad.issues.any? { |issue| issue.code == "EXTENSION_INVALID" }.should be_true
    end
  end
end
