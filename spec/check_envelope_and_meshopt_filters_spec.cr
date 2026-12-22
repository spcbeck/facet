require "./spec_helper"

private def make_anim_filters_glb(
  kf_count : Int32 = 32,
  include_mesh : Bool = true,
) : Bytes
  bin = IO::Memory.new

  mesh_json = "null"
  accessors = [] of String
  buffer_views = [] of String

  nodes_json = if include_mesh
                 # Grid of vertices (5x5 = 25 verts) so float POSITION compresses well with EXPONENTIAL
                 verts = 25
                 pos_off = bin.pos.to_i32
                 5.times do |z|
                   5.times do |x|
                     bin.write_bytes((x * 0.5_f32 - 1.0_f32), IO::ByteFormat::LittleEndian)
                     bin.write_bytes(0.125_f32 * ::Math.sin((x + z).to_f64).to_f32, IO::ByteFormat::LittleEndian)
                     bin.write_bytes((z * 0.5_f32 - 1.0_f32), IO::ByteFormat::LittleEndian)
                   end
                 end
                 pos_len = bin.pos.to_i32 - pos_off
                 buffer_views << %({"buffer":0,"byteOffset":#{pos_off},"byteLength":#{pos_len},"target":34962})
                 pos_bv = buffer_views.size - 1
                 accessors << %({"bufferView":#{pos_bv},"componentType":5126,"count":#{verts},"type":"VEC3","min":[-1.0,-0.2,-1.0],"max":[1.0,0.2,1.0]})
                 pos_acc = accessors.size - 1

                 # Indices (4x4x2 = 32 tris = 96 indices)
                 idx_off = bin.pos.to_i32
                 4.times do |z|
                   4.times do |x|
                     a = (z * 5 + x).to_u16
                     b = (a + 1).to_u16
                     c = (a + 5).to_u16
                     d = (c + 1).to_u16
                     [a, c, b, b, c, d].each { |idx| bin.write_bytes(idx, IO::ByteFormat::LittleEndian) }
                   end
                 end
                 idx_len = bin.pos.to_i32 - idx_off
                 while (bin.pos % 4) != 0
                   bin.write_byte(0_u8)
                 end
                 buffer_views << %({"buffer":0,"byteOffset":#{idx_off},"byteLength":#{idx_len},"target":34963})
                 idx_bv = buffer_views.size - 1
                 accessors << %({"bufferView":#{idx_bv},"componentType":5123,"count":96,"type":"SCALAR"})
                 idx_acc = accessors.size - 1

                 mesh_json = %([{"name":"Grid","primitives":[{"attributes":{"POSITION":#{pos_acc}},"indices":#{idx_acc}}]}])
                 %([{"name":"GridNode","mesh":0,"translation":[0,0,0],"rotation":[0,0,0,1],"scale":[1,1,1]}])
               else
                 %([{"name":"RigNode","translation":[0,0,0],"rotation":[0,0,0,1],"scale":[1,1,1]}])
               end

  # Input timestamps (SCALAR FLOAT)
  in_off = bin.pos.to_i32
  kf_count.times do |i|
    t = i.to_f32 / (kf_count - 1).to_f32
    bin.write_bytes(t, IO::ByteFormat::LittleEndian)
  end
  in_len = bin.pos.to_i32 - in_off
  buffer_views << %({"buffer":0,"byteOffset":#{in_off},"byteLength":#{in_len}})
  in_bv = buffer_views.size - 1
  accessors << %({"bufferView":#{in_bv},"componentType":5126,"count":#{kf_count},"type":"SCALAR","min":[0.0],"max":[1.0]})
  in_acc = accessors.size - 1

  # Translation track (VEC3 FLOAT, LINEAR)
  tr_off = bin.pos.to_i32
  kf_count.times do |i|
    t = i.to_f64 / (kf_count - 1).to_f64
    bin.write_bytes((t * 2.0).to_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes((::Math.sin(t * ::Math::PI) * 0.5).to_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
  end
  tr_len = bin.pos.to_i32 - tr_off
  buffer_views << %({"buffer":0,"byteOffset":#{tr_off},"byteLength":#{tr_len}})
  tr_bv = buffer_views.size - 1
  accessors << %({"bufferView":#{tr_bv},"componentType":5126,"count":#{kf_count},"type":"VEC3"})
  tr_acc = accessors.size - 1

  # Scale track (VEC3 FLOAT, LINEAR)
  sc_off = bin.pos.to_i32
  kf_count.times do |i|
    t = i.to_f64 / (kf_count - 1).to_f64
    s = (1.0 + 0.1 * ::Math.sin(t * ::Math::PI)).to_f32
    bin.write_bytes(s, IO::ByteFormat::LittleEndian)
    bin.write_bytes(s, IO::ByteFormat::LittleEndian)
    bin.write_bytes(s, IO::ByteFormat::LittleEndian)
  end
  sc_len = bin.pos.to_i32 - sc_off
  buffer_views << %({"buffer":0,"byteOffset":#{sc_off},"byteLength":#{sc_len}})
  sc_bv = buffer_views.size - 1
  accessors << %({"bufferView":#{sc_bv},"componentType":5126,"count":#{kf_count},"type":"VEC3"})
  sc_acc = accessors.size - 1

  # Rotation track (VEC4 FLOAT, LINEAR) - smooth Y rotation quaternions
  rot_off = bin.pos.to_i32
  kf_count.times do |i|
    angle = (i.to_f64 / (kf_count - 1).to_f64) * ::Math::PI
    half = angle * 0.5
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(::Math.sin(half).to_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(::Math.cos(half).to_f32, IO::ByteFormat::LittleEndian)
  end
  rot_len = bin.pos.to_i32 - rot_off
  buffer_views << %({"buffer":0,"byteOffset":#{rot_off},"byteLength":#{rot_len}})
  rot_bv = buffer_views.size - 1
  accessors << %({"bufferView":#{rot_bv},"componentType":5126,"count":#{kf_count},"type":"VEC4"})
  rot_acc = accessors.size - 1

  # CUBICSPLINE rotation track (3 * kf_count VEC4 FLOAT, non-unit tangents)
  cs_off = bin.pos.to_i32
  cs_count = kf_count * 3
  kf_count.times do |i|
    angle = (i.to_f64 / (kf_count - 1).to_f64) * ::Math::PI
    half = angle * 0.5
    # in-tangent (non-unit)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.25_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    # value
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(::Math.sin(half).to_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(::Math.cos(half).to_f32, IO::ByteFormat::LittleEndian)
    # out-tangent (non-unit)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.25_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
    bin.write_bytes(0.0_f32, IO::ByteFormat::LittleEndian)
  end
  cs_len = bin.pos.to_i32 - cs_off
  buffer_views << %({"buffer":0,"byteOffset":#{cs_off},"byteLength":#{cs_len}})
  cs_bv = buffer_views.size - 1
  accessors << %({"bufferView":#{cs_bv},"componentType":5126,"count":#{cs_count},"type":"VEC4"})
  cs_acc = accessors.size - 1

  meshes_entry = include_mesh ? %("meshes":#{mesh_json},) : ""
  json = <<-JSON
    {
      "asset": {"version": "2.0"},
      "scene": 0,
      "scenes": [{"nodes": [0]}],
      "nodes": #{nodes_json},
      #{meshes_entry}
      "animations": [
        {
          "name": "LinearClip",
          "samplers": [
            {"input": #{in_acc}, "output": #{tr_acc}, "interpolation": "LINEAR"},
            {"input": #{in_acc}, "output": #{sc_acc}, "interpolation": "LINEAR"},
            {"input": #{in_acc}, "output": #{rot_acc}, "interpolation": "LINEAR"}
          ],
          "channels": [
            {"sampler": 0, "target": {"node": 0, "path": "translation"}},
            {"sampler": 1, "target": {"node": 0, "path": "scale"}},
            {"sampler": 2, "target": {"node": 0, "path": "rotation"}}
          ]
        },
        {
          "name": "CubicClip",
          "samplers": [
            {"input": #{in_acc}, "output": #{cs_acc}, "interpolation": "CUBICSPLINE"}
          ],
          "channels": [
            {"sampler": 0, "target": {"node": 0, "path": "rotation"}}
          ]
        }
      ],
      "buffers": [{"byteLength": #{bin.pos}}],
      "bufferViews": [#{buffer_views.join(",")}],
      "accessors": [#{accessors.join(",")}]
    }
    JSON

  Facet::GLB::Writer.to_bytes(json.to_slice, bin.to_slice)
end

private def make_mat_bounds_glb(
  min_y : Float32,
  max_y : Float32,
  mat_names : Array(String),
) : Bytes
  bin = IO::Memory.new
  pos_data = [
    0.0_f32, min_y, 0.0_f32,
    1.0_f32, min_y, 0.0_f32,
    0.5_f32, max_y, 0.0_f32,
  ]
  pos_data.each { |f| bin.write_bytes(f, IO::ByteFormat::LittleEndian) }
  mats_json = mat_names.map { |n| %({"name":"#{n}"}) }.join(",")

  json = <<-JSON
    {
      "asset": {"version": "2.0"},
      "scene": 0,
      "scenes": [{"nodes": [0]}],
      "nodes": [{"name": "Asset", "mesh": 0}],
      "materials": [#{mats_json}],
      "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "material": 0}]}],
      "buffers": [{"byteLength": #{bin.pos}}],
      "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": #{bin.pos}, "target": 34962}],
      "accessors": [{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0.0, #{min_y}, 0.0], "max": [1.0, #{max_y}, 0.0]}]
    }
    JSON
  Facet::GLB::Writer.to_bytes(json.to_slice, bin.to_slice)
end

describe "Facet check contracts, unified JSON envelopes, and meshopt filter/animation compression" do
  describe "1. Material contracts and strict Y-bound inequalities in facet check" do
    it "enforces --require-material, --forbid-material-prefix, --forbid-material-regex, and strict Y-bound inequalities" do
      FacetFixtures.with_temp_dir do |dir|
        pass_glb = File.join(dir, "pass.glb")
        fail_glb = File.join(dir, "fail.glb")
        File.write(pass_glb, make_mat_bounds_glb(-0.5_f32, 3.0_f32, ["ParkedBody", "ParkedHeadlight", "HeroGlass"]))
        File.write(fail_glb, make_mat_bounds_glb(-0.24_f32, 1.5_f32, ["Baked_HeroGlass", "Tmp_Debug1", "Tmp_Debug2", "Other"]))

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          [
            "check", pass_glb,
            "--require-material", "ParkedBody",
            "--require-material", "ParkedHeadlight",
            "--forbid-material-prefix", "Tmp_",
            "--forbid-material-regex", "^Baked_.*HeroGlass",
            "--min-y-max", "-0.25",
            "--min-y-min", "-1.0",
            "--max-y-min", "2.0",
            "--max-y-max", "4.0",
            "--json",
          ],
          stdout, stderr
        )
        rc.should eq(0), "expected pass: #{stdout} #{stderr}"
        JSON.parse(stdout.to_s)["passed"].as_bool.should be_true

        # Strict inequality check: min_y = -0.24 fails --min-y-max -0.25 even with large --y-tol
        stdout.clear
        stderr.clear
        rc2 = Facet::CLI.run(
          [
            "check", fail_glb,
            "--require-material", "ParkedBody",
            "--forbid-material-prefix", "Tmp_",
            "--forbid-material-regex", "^Baked_.*HeroGlass",
            "--min-y-max", "-0.25",
            "--max-y-min", "2.0",
            "--y-tol", "0.5",
            "--json",
          ],
          stdout, stderr
        )
        rc2.should eq(1)
        res = Facet::Batch::BatchCheckResult.from_json(stdout.to_s).results[0]
        codes = res.issues.map(&.code)
        codes.should contain("ASSERT_REQUIRE_MATERIAL")
        codes.should contain("ASSERT_FORBID_MATERIAL_PREFIX")
        codes.should contain("ASSERT_FORBID_MATERIAL_REGEX")
        codes.should contain("ASSERT_MIN_Y_MAX")
        codes.should contain("ASSERT_MAX_Y_MIN")
        # One error per offending material for prefix/regex rules
        res.issues.count { |i| i.code == "ASSERT_FORBID_MATERIAL_PREFIX" }.should eq(2)
        res.issues.select { |i| i.code == "ASSERT_FORBID_MATERIAL_PREFIX" }.map(&.path).should eq(["materials[1]", "materials[2]"])
        res.issues.select { |i| i.code == "ASSERT_FORBID_MATERIAL_REGEX" }.map(&.path).should eq(["materials[0]"])

        # --min-y-min and --max-y-max failures
        stdout.clear
        rc3 = Facet::CLI.run(
          ["check", pass_glb, "--min-y-min", "-0.1", "--max-y-max", "2.5", "--json"],
          stdout, stderr
        )
        rc3.should eq(1)
        codes3 = Facet::Batch::BatchCheckResult.from_json(stdout.to_s).results[0].issues.map(&.code)
        codes3.should contain("ASSERT_MIN_Y_MIN")
        codes3.should contain("ASSERT_MAX_Y_MAX")
      end
    end

    it "fails on empty bounds for Y-bound inequality checks" do
      json = %({"asset":{"version":"2.0"}})
      doc = Facet::Document.from_glb(Facet::GLB::Writer.to_bytes(json.to_slice, Bytes.empty))
      cfg = Facet::Checker::CheckConfig.new(
        min_y_min: -1.0, min_y_max: 0.0, max_y_min: 1.0, max_y_max: 2.0
      )
      res = Facet::Checker.check_document(doc, "empty.glb", cfg)
      res.passed?.should be_false
      codes = res.issues.map(&.code)
      codes.should contain("ASSERT_MIN_Y_MIN")
      codes.should contain("ASSERT_MIN_Y_MAX")
      codes.should contain("ASSERT_MAX_Y_MIN")
      codes.should contain("ASSERT_MAX_Y_MAX")
    end

    it "supports new rules in --config JSON and invalidates --cache when they change" do
      FacetFixtures.with_temp_dir do |dir|
        glb = File.join(dir, "asset.glb")
        cache_dir = File.join(dir, "cache")
        File.write(glb, make_mat_bounds_glb(-0.5_f32, 2.5_f32, ["ParkedBody", "Baked_HeroWindowGlow"]))

        cfg_path = File.join(dir, "budgets.json")
        File.write(cfg_path, <<-JSON)
          {
            "defaults": {
              "require_materials": ["ParkedBody"],
              "forbid_material_prefixes": ["Unused_"],
              "forbid_material_regexes": ["^Baked_.*HeroWindowGlow$"],
              "min_y_max": -0.25,
              "max_y_min": 2.0
            }
          }
          JSON

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(["check", glb, "--config", cfg_path, "--cache", cache_dir, "--json"], stdout, stderr)
        rc.should eq(1)
        codes = Facet::Batch::BatchCheckResult.from_json(stdout.to_s).results[0].issues.map(&.code)
        codes.should eq(["ASSERT_FORBID_MATERIAL_REGEX"])

        # Same file with passing rule set must NOT hit stale failing cache entry
        pass_cfg = File.join(dir, "pass.json")
        File.write(pass_cfg, %({"defaults":{"require_materials":["ParkedBody"],"min_y_max":-0.25}}))
        stdout.clear
        rc2 = Facet::CLI.run(["check", glb, "--config", pass_cfg, "--cache", cache_dir, "--json"], stdout, stderr)
        rc2.should eq(0)
        Facet::Batch::BatchCheckResult.from_json(stdout.to_s).passed?.should be_true
      end
    end

    it "rejects invalid regex patterns and contradictory Y-bound ranges" do
      FacetFixtures.with_temp_dir do |dir|
        glb = File.join(dir, "a.glb")
        File.write(glb, make_mat_bounds_glb(0.0_f32, 1.0_f32, ["Mat"]))
        stdout = IO::Memory.new
        stderr = IO::Memory.new

        Facet::CLI.run(["check", glb, "--forbid-material-regex", "[unclosed"], stdout, stderr).should eq(2)
        stderr.clear
        Facet::CLI.run(["check", glb, "--min-y-min", "1.0", "--min-y-max", "0.0"], stdout, stderr).should eq(2)
        stderr.clear
        Facet::CLI.run(["check", glb, "--max-y-min", "3.0", "--max-y-max", "2.0"], stdout, stderr).should eq(2)
      end
    end
  end

  describe "2. Unified --json envelope for inspect and check" do
    it "wraps single-file inspect/check --json in batch envelopes, reports LOAD_ERROR in results[0], and preserves human text output" do
      FacetFixtures.with_temp_dir do |dir|
        glb = File.join(dir, "sample.glb")
        corrupt = File.join(dir, "corrupt.glb")
        File.write(glb, FacetFixtures.make_sample_glb(32, 32))
        File.write(corrupt, "not a valid glb")

        stdout = IO::Memory.new
        stderr = IO::Memory.new

        Facet::CLI.run(["inspect", glb, "--json"], stdout, stderr).should eq(0)
        insp = Facet::Batch::BatchInspectResult.from_json(stdout.to_s)
        insp.total_files.should eq(1)
        insp.reports.size.should eq(1)

        # Non-JSON single-file inspect stays detailed human-readable report
        stdout.clear
        Facet::CLI.run(["inspect", glb], stdout, stderr).should eq(0)
        stdout.to_s.should contain("Scene Summary")

        # Single-file corrupt check --json emits LOAD_ERROR inside results[0]
        stdout.clear
        Facet::CLI.run(["check", corrupt, "--json"], stdout, stderr).should eq(1)
        chk = Facet::Batch::BatchCheckResult.from_json(stdout.to_s)
        chk.total_files.should eq(1)
        chk.passed?.should be_false
        chk.results[0].issues.map(&.code).should contain("LOAD_ERROR")

        # Non-JSON single-file check keeps human-readable output
        stdout.clear
        Facet::CLI.run(["check", glb], stdout, stderr).should eq(0)
        stdout.to_s.should contain("[PASS]")
      end
    end
  end

  describe "3. Opt-in meshopt EXPONENTIAL filter and animation track compression" do
    it "compresses unquantized FLOAT attributes with --filter-exp and preserves valid min/max" do
      FacetFixtures.with_temp_dir do |dir|
        src_glb = File.join(dir, "anim_src.glb")
        out_glb = File.join(dir, "exp_out.glb")
        File.write(src_glb, make_anim_filters_glb)

        orig_doc = Facet.load(src_glb)
        orig_pos_idx = orig_doc.root.meshes.not_nil![0].primitives[0].attributes["POSITION"]
        orig_view = orig_doc.accessor_view(orig_pos_idx).not_nil!
        orig_positions = Array(Facet::Math::Vec3).new(orig_view.count) { |i| orig_view.read_vec3(i) }

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          ["compress", src_glb, "-o", out_glb, "--no-positions", "--filter-exp", "--exp-bits", "15", "--json"],
          stdout, stderr
        )
        rc.should eq(0), "compress failed: #{stdout} #{stderr}"

        comp_doc = Facet.load(out_glb)
        pos_idx = comp_doc.root.meshes.not_nil![0].primitives[0].attributes["POSITION"]
        pos_acc = comp_doc.root.accessors.not_nil![pos_idx]
        pos_acc.component_type.should eq(Facet::AccessorView::FLOAT)
        pos_acc.min.should_not be_nil
        pos_acc.max.should_not be_nil

        pos_bv = comp_doc.root.buffer_views.not_nil![pos_acc.buffer_view.not_nil!]
        m_ext = Facet::Schema::Extensions::MeshoptCompression.from_view(pos_bv).not_nil!
        m_ext.filter.should eq("EXPONENTIAL")

        dec_view = comp_doc.accessor_view(pos_idx).not_nil!
        dec_view.count.should eq(orig_positions.size)
        # Reorder runs during compress by default, so match each original vertex to its closest decoded vertex.
        dec_positions = Array(Facet::Math::Vec3).new(dec_view.count) { |i| dec_view.read_vec3(i) }
        orig_positions.each do |p|
          best_err = dec_positions.min_of do |d|
            {(d.x - p.x).abs, (d.y - p.y).abs, (d.z - p.z).abs}.max
          end
          best_err.should be < 1e-3
        end

        chk = Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true))
        chk.error_count.should eq(0), "deep check errors: #{chk.issues.map(&.message)}"
      end
    end

    it "compresses animation tracks with --compress-animations (QUATERNION + EXPONENTIAL)" do
      FacetFixtures.with_temp_dir do |dir|
        src_glb = File.join(dir, "anim_src.glb")
        out_glb = File.join(dir, "anim_comp.glb")
        File.write(src_glb, make_anim_filters_glb)

        orig_doc = Facet.load(src_glb)
        orig_rot_view = orig_doc.accessor_view(orig_doc.root.animations.not_nil![0].samplers[2].output).not_nil!
        orig_quats = Array(Facet::Math::Vec4).new(orig_rot_view.count) { |i| orig_rot_view.read_vec4(i) }

        # Default compress leaves animation tracks untouched
        def_glb = File.join(dir, "def_comp.glb")
        def_rep = Facet.compress(src_glb, def_glb)
        def_rep.animation_views_compressed.should eq(0)

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        rc = Facet::CLI.run(
          ["compress", src_glb, "-o", out_glb, "--compress-animations", "--quat-bits", "12", "--exp-bits", "15", "--json"],
          stdout, stderr
        )
        rc.should eq(0), "compress failed: #{stdout} #{stderr}"
        rep = JSON.parse(stdout.to_s)
        rep["animation_views_compressed"].as_i.should eq(5)
        (rep["bytes_after"].as_i64 < rep["bytes_before"].as_i64).should be_true

        comp_doc = Facet.load(out_glb)
        accessors = comp_doc.root.accessors.not_nil!
        views = comp_doc.root.buffer_views.not_nil!
        anims = comp_doc.root.animations.not_nil!

        # LINEAR input, translation, scale use EXPONENTIAL with target: nil, byte_stride: nil
        [anims[0].samplers[0].input, anims[0].samplers[0].output, anims[0].samplers[1].output].each do |acc_idx|
          acc = accessors[acc_idx]
          bv = views[acc.buffer_view.not_nil!]
          bv.target.should be_nil
          bv.byte_stride.should be_nil
          Facet::Schema::Extensions::MeshoptCompression.from_view(bv).not_nil!.filter.should eq("EXPONENTIAL")
        end
        accessors[anims[0].samplers[0].input].min.should_not be_nil
        accessors[anims[0].samplers[0].input].max.should_not be_nil

        # LINEAR rotation uses QUATERNION + SHORT + normalized: true
        rot_acc = accessors[anims[0].samplers[2].output]
        rot_acc.component_type.should eq(Facet::AccessorView::SHORT)
        rot_acc.normalized.should be_true
        rot_bv = views[rot_acc.buffer_view.not_nil!]
        rot_bv.target.should be_nil
        rot_bv.byte_stride.should be_nil
        Facet::Schema::Extensions::MeshoptCompression.from_view(rot_bv).not_nil!.filter.should eq("QUATERNION")

        # Round-trip decode accounting for q == -q sign equivalence
        dec_rot = comp_doc.accessor_view(anims[0].samplers[2].output).not_nil!
        orig_quats.each_with_index do |q, i|
          dq = dec_rot.read_vec4(i)
          len = ::Math.sqrt(dq.x * dq.x + dq.y * dq.y + dq.z * dq.z + dq.w * dq.w)
          len.should be_close(1.0, 1e-2)
          dot = (q.x * dq.x + q.y * dq.y + q.z * dq.z + q.w * dq.w).abs
          dot.should be > 0.999
        end

        # CUBICSPLINE rotation stays FLOAT with EXPONENTIAL (never QUATERNION)
        cs_acc = accessors[anims[1].samplers[0].output]
        cs_acc.component_type.should eq(Facet::AccessorView::FLOAT)
        cs_bv = views[cs_acc.buffer_view.not_nil!]
        Facet::Schema::Extensions::MeshoptCompression.from_view(cs_bv).not_nil!.filter.should eq("EXPONENTIAL")

        chk = Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true))
        chk.error_count.should eq(0), "deep check errors: #{chk.issues.map(&.message)}"
      end
    end

    it "compresses animation-only GLBs with no meshes and validates exp-bits / quat-bits" do
      FacetFixtures.with_temp_dir do |dir|
        src_glb = File.join(dir, "anim_only.glb")
        out_glb = File.join(dir, "anim_only_comp.glb")
        File.write(src_glb, make_anim_filters_glb(include_mesh: false))

        rep = Facet.compress(src_glb, out_glb, Facet::Transforms::CompressOptions.new(compress_animations: true))
        rep.animation_views_compressed.should eq(5)
        Facet.check(out_glb, Facet::Checker::CheckConfig.new(deep: true)).error_count.should eq(0)

        stdout = IO::Memory.new
        stderr = IO::Memory.new
        Facet::CLI.run(["compress", src_glb, "-o", out_glb, "--exp-bits", "0"], stdout, stderr).should eq(2)
        stderr.clear
        Facet::CLI.run(["compress", src_glb, "-o", out_glb, "--exp-bits", "25"], stdout, stderr).should eq(2)
        stderr.clear
        Facet::CLI.run(["compress", src_glb, "-o", out_glb, "--quat-bits", "3"], stdout, stderr).should eq(2)
        stderr.clear
        Facet::CLI.run(["compress", src_glb, "-o", out_glb, "--quat-bits", "17"], stdout, stderr).should eq(2)
      end
    end
  end
end
