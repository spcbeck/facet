require "./spec_helper"

describe "Declarative check --config assertions and --include-metrics" do
  it "evaluates all declarative contract assertions from --config budget JSON" do
    FacetFixtures.with_temp_dir do |dir|
      ships_dir = File.join(dir, "ships")
      Dir.mkdir_p(ships_dir)
      ship_glb = File.join(ships_dir, "fighter.glb")
      File.write(ship_glb, FacetFixtures.make_sample_glb(64, 64))

      # Passing config using both object and array syntax and all contract fields
      pass_cfg = File.join(dir, "pass_budgets.json")
      File.write(pass_cfg, <<-JSON
        {
          "rules": [
            {
              "match": "**/ships/*.glb",
              "require_nodes": ["TriangleNode"],
              "require_node_prefixes": ["Triangle=1"],
              "forbid_node_prefixes": ["TMP_"],
              "require_animations": ["Slide"],
              "no_anim_overlaps": true,
              "check_textures": false,
              "check_normal_maps": false,
              "min_uv_utilization": 0.1,
              "max_uv_overlap": 0.5,
              "min_texel_density": 1.0,
              "max_texel_density": 500.0
            }
          ]
        }
        JSON
      )

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc_pass = Facet::CLI.run(["check", ship_glb, "--config", pass_cfg, "--json"], stdout, stderr)
      rc_pass.should eq(0)
      res_pass = JSON.parse(stdout.to_s)
      res_pass["passed"].as_bool.should be_true
      res_pass["total_files"].as_i.should eq(1)
      res_pass["results"][0]["metrics"]?.should be_nil

      # Failing config triggering require_node_prefixes, forbid_node_prefixes, min_uv_utilization, min_texel_density
      fail_cfg = File.join(dir, "fail_budgets.json")
      File.write(fail_cfg, <<-JSON
        {
          "rules": [
            {
              "match": "**/ships/*.glb",
              "require_node_prefixes": {"MissingPref_": 1},
              "forbid_node_prefixes": ["Triangle"],
              "require_animations": ["MissingClip"],
              "min_uv_utilization": 0.99,
              "min_texel_density": 5000.0,
              "max_texel_density": 10.0
            }
          ]
        }
        JSON
      )

      stdout.clear
      rc_fail = Facet::CLI.run(["check", ship_glb, "--config", fail_cfg, "--json"], stdout, stderr)
      rc_fail.should eq(1)
      res_fail = Facet::Batch::BatchCheckResult.from_json(stdout.to_s).results[0]
      res_fail.passed?.should be_false
      codes = res_fail.issues.map(&.code)
      codes.should contain("ASSERT_REQUIRE_NODE_PREFIX")
      codes.should contain("ASSERT_FORBID_NODE_PREFIX")
      codes.should contain("ASSERT_REQUIRED_ANIMATION")
      codes.should contain("ASSERT_UV_UTILIZATION")
      codes.should contain("ASSERT_TEXEL_DENSITY_MAX")
    end
  end

  it "includes geometry, bounds, names, and VRAM metrics when --include-metrics is passed (single, batch, and cached)" do
    FacetFixtures.with_temp_dir do |dir|
      glb_path = File.join(dir, "sample.glb")
      cache_dir = File.join(dir, "cache")
      File.write(glb_path, FacetFixtures.make_sample_glb(64, 64))

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(["check", glb_path, "--include-metrics", "--cache", cache_dir, "--json"], stdout, stderr)
      rc.should eq(0)
      parsed = JSON.parse(stdout.to_s)
      parsed["passed"].as_bool.should be_true
      parsed["total_files"].as_i.should eq(1)
      m = parsed["results"][0]["metrics"]
      m["triangles"].as_i64.should eq(1_i64)
      m["draw_calls"].as_i.should eq(1)
      m["extents"].as_a[0].as_f.should be_close(2.0, 1e-4)
      m["dimensions"].as_a[0].as_f.should be_close(2.0, 1e-4)
      m["node_names"].as_a.map(&.as_s).should eq(["TriangleNode"])
      m["material_names"].as_a.map(&.as_s).should eq(["Mat0"])
      m["animation_names"].as_a.map(&.as_s).should eq(["Slide"])
      m["estimated_vram_bytes"].as_i64.should be > 0_i64

      # Second run hits cache and still returns metrics
      stdout.clear
      rc2 = Facet::CLI.run(["check", glb_path, "--include-metrics", "--cache", cache_dir, "--json"], stdout, stderr)
      rc2.should eq(0)
      JSON.parse(stdout.to_s)["results"][0]["metrics"]["triangles"].as_i64.should eq(1_i64)
    end
  end
end
