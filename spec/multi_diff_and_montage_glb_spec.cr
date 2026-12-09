require "./spec_helper"

private def make_solid_with_box(w : Int32, h : Int32, bg : {UInt8, UInt8, UInt8}, box_rect : {Int32, Int32, Int32, Int32}, fg : {UInt8, UInt8, UInt8}) : Bytes
  buf = Bytes.new(w * h * 4)
  h.times do |y|
    w.times do |x|
      off = (y * w + x) * 4
      inside = x >= box_rect[0] && x < (box_rect[0] + box_rect[2]) &&
               y >= box_rect[1] && y < (box_rect[1] + box_rect[3])
      c = inside ? fg : bg
      buf[off] = c[0]
      buf[off + 1] = c[1]
      buf[off + 2] = c[2]
      buf[off + 3] = 255_u8
    end
  end
  buf
end

describe "Multi-pair img-diff and GLB-metric montage headers" do
  it "diffs multiple named camera pairs in one invocation and writes heatmaps" do
    FacetFixtures.with_temp_dir do |dir|
      bg = {18_u8, 22_u8, 28_u8}
      same_png = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(
        make_solid_with_box(64, 64, bg, {16, 16, 32, 32}, {160_u8, 160_u8, 160_u8}), 64, 64
      ))
      diff_png = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(
        make_solid_with_box(64, 64, bg, {16, 16, 32, 32}, {245_u8, 40_u8, 40_u8}), 64, 64
      ))

      f_b = File.join(dir, "front_b.png")
      f_a = File.join(dir, "front_a.png")
      r_b = File.join(dir, "rear_b.png")
      r_a = File.join(dir, "rear_a.png")
      File.write(f_b, same_png)
      File.write(f_a, same_png)
      File.write(r_b, same_png)
      File.write(r_a, diff_png)

      heat_dir = File.join(dir, "heatmaps")
      stdout = IO::Memory.new
      stderr = IO::Memory.new

      # Both identical -> exit 0
      rc_ok = Facet::CLI.run(
        [
          "img-diff",
          "--pair", "front=#{f_b}:#{f_a}",
          "--pair", "rear=#{r_b}:#{r_b}",
          "--heatmap-dir", heat_dir,
          "--min-fg-ssim", "0.95",
          "--json",
        ],
        stdout,
        stderr
      )
      rc_ok.should eq(0)
      rep_ok = Facet::ImgDiff::MultiReport.from_json(stdout.to_s)
      rep_ok.total_pairs.should eq(2)
      rep_ok.passed_pairs.should eq(2)
      rep_ok.passed?.should be_true
      File.exists?(File.join(heat_dir, "front_diff.png")).should be_true
      File.exists?(File.join(heat_dir, "rear_diff.png")).should be_true

      # Rear fails -> exit 1
      stdout.clear
      rc_fail = Facet::CLI.run(
        [
          "img-diff",
          "--pair", "front=#{f_b}:#{f_a}",
          "--pair", "rear=#{r_b}:#{r_a}",
          "--min-fg-ssim", "0.95",
          "--json",
        ],
        stdout,
        stderr
      )
      rc_fail.should eq(1)
      rep_fail = Facet::ImgDiff::MultiReport.from_json(stdout.to_s)
      rep_fail.total_pairs.should eq(2)
      rep_fail.passed_pairs.should eq(1)
      rep_fail.failed_pairs.should eq(1)
      rep_fail.passed?.should be_false
      rep_fail.failures.size.should eq(1)
      rep_fail.failures[0].should contain("rear:")
    end
  end

  it "stamps GLB metrics onto montage labels and title via --label-from-glb" do
    FacetFixtures.with_temp_dir do |dir|
      glb_a = File.join(dir, "before.glb")
      glb_b = File.join(dir, "after.glb")
      File.write(glb_a, FacetFixtures.make_sample_glb(64, 64))
      File.write(glb_b, FacetFixtures.make_sample_glb(32, 32))

      img_a = File.join(dir, "a.png")
      img_b = File.join(dir, "b.png")
      png = FacetFixtures.make_solid_png(128, 64, 40_u8, 80_u8, 120_u8)
      File.write(img_a, png)
      File.write(img_b, png)
      out_png = File.join(dir, "qa_sheet.png")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      rc = Facet::CLI.run(
        [
          "montage", img_a, img_b, "-o", out_png,
          "--diff",
          "--label-from-glb", glb_a,
          "--label-from-glb", glb_b,
          "--title", "QA {name} ({tris} TRIS)",
          "--labels", "BEFORE,AFTER",
          "--json",
        ],
        stdout,
        stderr
      )
      rc.should eq(0)
      rep = Facet::Transforms::MontageReport.from_json(stdout.to_s)
      rep.resolved_title.should eq("QA before (1 TRIS)")
      labels = rep.resolved_labels.not_nil!
      labels.size.should eq(3)
      labels[0].should contain("BEFORE | 1 TRIS | 1 DC")
      labels[1].should contain("AFTER | 1 TRIS | 1 DC")
      labels[2].should contain("DIFF | SSIM 1.000")
      File.exists?(out_png).should be_true
    end
  end
end
