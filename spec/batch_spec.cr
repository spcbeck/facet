require "./spec_helper"

describe Facet::Batch do
  it "discovers nested .glb/.gltf files while skipping .godot, .git, and node_modules" do
    FacetFixtures.with_temp_dir do |dir|
      FileUtils.mkdir_p(File.join(dir, "ships"))
      FileUtils.mkdir_p(File.join(dir, ".godot", "imported"))
      FileUtils.mkdir_p(File.join(dir, "node_modules", "pkg"))

      File.write(File.join(dir, "ships", "fighter.glb"), FacetFixtures.make_sample_glb)
      FacetFixtures.write_data_uri_gltf(File.join(dir, "ships"))
      File.write(File.join(dir, ".godot", "imported", "ignored.glb"), FacetFixtures.make_sample_glb)
      File.write(File.join(dir, "node_modules", "pkg", "ignored.gltf"), "{}")

      discovered = Facet::Batch.discover_assets([dir])
      discovered.size.should eq(2)
      discovered.any?(&.ends_with?("fighter.glb")).should be_true
      discovered.any?(&.ends_with?("inline.gltf")).should be_true
      discovered.any? { |path| path.includes?(".godot") || path.includes?("node_modules") }.should be_false
    end
  end

  it "runs batch check and batch inspect across directories via library and CLI" do
    FacetFixtures.with_temp_dir do |dir|
      FileUtils.mkdir_p(File.join(dir, "sub"))
      File.write(File.join(dir, "a.glb"), FacetFixtures.make_sample_glb(64, 64))
      File.write(File.join(dir, "sub", "b.glb"), FacetFixtures.make_sample_glb(32, 32))

      check_res = Facet::Batch.check([dir], Facet::Checker::CheckConfig.new(deep: true))
      check_res.total_files.should eq(2)
      check_res.passed_files.should eq(2)
      check_res.passed?.should be_true

      insp_res = Facet::Batch.inspect([dir])
      insp_res.total_files.should eq(2)
      insp_res.reports.sum(&.triangles).should eq(2_i64)

      # CLI check directory --deep --quiet --json
      stdout = IO::Memory.new
      err = IO::Memory.new
      Facet::CLI.run(["check", dir, "--deep", "--quiet", "--json"], stdout, err).should eq(0)
      parsed_check = JSON.parse(stdout.to_s)
      parsed_check["total_files"].as_i.should eq(2)
      parsed_check["passed"].as_bool.should be_true

      # CLI check directory failing a budget -> exit 1
      stdout.clear
      Facet::CLI.run(["check", dir, "--max-texture-size", "32", "--quiet"], stdout, err).should eq(1)
      stdout.to_s.should contain("1/2 file(s) passed")

      # CLI inspect directory --json
      stdout.clear
      Facet::CLI.run(["inspect", dir, "--json"], stdout, err).should eq(0)
      parsed_insp = JSON.parse(stdout.to_s)
      parsed_insp["total_files"].as_i.should eq(2)
    end
  end
end
