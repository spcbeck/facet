require "./spec_helper"

describe Facet::Diff do
  it "computes deltas and added/removed names between two models" do
    FacetFixtures.with_temp_dir do |dir|
      a_path = File.join(dir, "a.glb")
      b_path = File.join(dir, "b.glb")
      File.write(a_path, FacetFixtures.make_sample_glb(64, 64))
      Facet.normalize(a_path, b_path, Facet::Transforms::NormalizeOptions.new(scale_to: 4.0))

      diff = Facet::Diff.compare(a_path, b_path)
      diff.triangles.delta.should eq(0_i64)
      diff.dimensions_before.not_nil![0].should be_close(2.0, 1e-4)
      diff.dimensions_after.not_nil![0].should be_close(4.0, 1e-4)
      diff.nodes_added.should eq(["FacetNormalizedRoot"])
      diff.nodes_removed.should be_empty
    end
  end

  it "formats negative byte deltas in human units in CLI diff output" do
    FacetFixtures.with_temp_dir do |dir|
      a_path = File.join(dir, "larger.glb")
      b_path = File.join(dir, "smaller.glb")
      File.write(b_path, FacetFixtures.make_sample_glb(64, 64))

      doc = Facet.load(b_path)
      doc.root.extras = JSON::Any.new({"padding" => JSON::Any.new("x" * 4096)})
      Facet::Packer.save_document(doc, a_path)

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["diff", a_path, b_path], stdout, stderr)
      code.should eq(0)
      out_s = stdout.to_s
      out_s.should contain("File size")
      out_s.should match(/-\d+(?:\.\d+)? KiB/)
      out_s.should_not match(/-\d{4,} B/)
    end
  end
end

describe Facet::BudgetConfig do
  it "matches glob rules and merges defaults, category rules, and CLI overrides" do
    FacetFixtures.with_temp_dir do |dir|
      ships_dir = File.join(dir, "ships")
      props_dir = File.join(dir, "props")
      FileUtils.mkdir_p(ships_dir)
      FileUtils.mkdir_p(props_dir)

      fighter = File.join(ships_dir, "fighter_x.glb")
      crate = File.join(props_dir, "crate.glb")
      File.write(fighter, FacetFixtures.make_sample_glb(128, 128))
      File.write(crate, FacetFixtures.make_sample_glb(64, 64))

      cfg_path = File.join(dir, "budgets.json")
      File.write(cfg_path, <<-JSON
        {
          "defaults": {
            "deep": true,
            "require_pow2": true,
            "max_texture_size": 256
          },
          "rules": [
            {
              "match": "ships/fighter_*.glb",
              "max_texture_size": 64,
              "require_nodes": ["TriangleNode"]
            },
            {
              "match": "props/*.glb",
              "max_texture_size": 64
            }
          ]
        }
        JSON
      )

      cfg_file = Facet::BudgetConfig.load(cfg_path)
      resolver = ->(path : String) { Facet::BudgetConfig.resolve_for(path, cfg_file) }
      res = Facet::Batch.check([dir], config_resolver: resolver)

      # fighter_x (128x128) fails max_texture_size 64; crate (64x64) passes
      res.total_files.should eq(2)
      res.passed_files.should eq(1)
      res.failed_files.should eq(1)

      # CLI override max_texture_size=256 overrides rule's 64
      cli_overrides = Facet::Checker::CheckConfig.new(max_texture_size: 256)
      cli_set = Set{"max_texture_size"}
      res_override = Facet::Batch.check(
        [dir],
        config_resolver: ->(p : String) { Facet::BudgetConfig.resolve_for(p, cfg_file, cli_overrides, cli_set) }
      )
      res_override.passed?.should be_true
    end
  end

  it "matches glob patterns and formats bytes/rounds numbers consistently" do
    Facet::Glob.match?("*.glb", "assets/ships/fighter.glb").should be_true
    Facet::Glob.match?("ships/**/fighter_?.glb", "assets/ships/a/b/fighter_1.glb").should be_true
    Facet::Glob.match?("ships/*.glb", "assets/ships/sub/fighter.glb").should be_false

    Facet::Format.bytes(512_i64).should eq("512 B")
    Facet::Format.bytes(2048_i64).should eq("2.0 KiB")
    Facet::Format.bytes(-204_800_i64).should eq("-200.0 KiB")
    Facet::Format.bytes(1024_i64 * 1024_i64 * 2_i64).should eq("2.0 MiB")

    Facet::Format.round(1.23456, 3).should eq(1.235)
    Facet::Format.round(Float64::NAN, 2).should eq(0.0)
    Facet::Format.round(Float64::INFINITY, 2).should eq(0.0)
  end
end
