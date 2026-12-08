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

describe "facet img-diff and montage --diff" do
  it "scores identical images with finite PSNR=100, SSIM=1.0, and zero changes" do
    FacetFixtures.with_temp_dir do |dir|
      p1 = File.join(dir, "a.png")
      p2 = File.join(dir, "b.png")
      buf = make_solid_with_box(64, 64, {20_u8, 24_u8, 30_u8}, {16, 16, 32, 32}, {180_u8, 175_u8, 165_u8})
      png = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf, 64, 64))
      File.write(p1, png)
      File.write(p2, png)

      rep = Facet.img_diff(p1, p2)
      rep.passed?.should be_true
      rep.ssim.should eq(1.0)
      rep.fg_ssim.should eq(1.0)
      rep.psnr_db.should eq(100.0)
      rep.mae.should eq(0.0)
      rep.changed_pixels.should eq(0_i64)
      rep.changed_percent.should eq(0.0)
      rep.fg_changed_percent.should eq(0.0)
      rep.resized?.should be_false
      rep.to_json.should contain("\"psnr_db\":100.0")
    end
  end

  it "separates foreground regressions from static background in fg_ssim and fg_changed_percent" do
    FacetFixtures.with_temp_dir do |dir|
      p1 = File.join(dir, "before.png")
      p2 = File.join(dir, "after.png")
      bg = {18_u8, 22_u8, 28_u8}
      buf_a = make_solid_with_box(128, 128, bg, {48, 48, 32, 32}, {150_u8, 150_u8, 150_u8})
      buf_b = make_solid_with_box(128, 128, bg, {48, 48, 32, 32}, {230_u8, 70_u8, 60_u8})

      File.write(p1, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_a, 128, 128)))
      File.write(p2, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_b, 128, 128)))

      heat = File.join(dir, "heat.png")
      out_ok = IO::Memory.new
      err_ok = IO::Memory.new
      code_ok = Facet::CLI.run(["img-diff", p1, p2, "--heatmap", heat, "--json"], out_ok, err_ok)
      code_ok.should eq(0)

      rep = Facet::ImgDiff::Report.from_json(out_ok.to_s)
      rep.fg_ssim.should be < rep.ssim
      rep.fg_changed_percent.should be > rep.changed_percent
      rep.fg_changed_percent.should be_close(100.0, 0.1)
      rep.heatmap.should eq(heat)
      File.exists?(heat).should be_true
      Facet::ImageInfo.inspect(File.open(heat, "rb", &.getb_to_end)).mime_type.should eq("image/png")

      # Enforcing strict --min-fg-ssim exits 1
      out_fail = IO::Memory.new
      err_fail = IO::Memory.new
      code_fail = Facet::CLI.run(["img-diff", p1, p2, "--min-fg-ssim", "0.99", "--json"], out_fail, err_fail)
      code_fail.should eq(1)
      fail_rep = Facet::ImgDiff::Report.from_json(out_fail.to_s)
      fail_rep.passed?.should be_false
      fail_rep.failures.empty?.should be_false
    end
  end

  it "resizes mismatched after image to match before dimensions" do
    FacetFixtures.with_temp_dir do |dir|
      p1 = File.join(dir, "a_64.png")
      p2 = File.join(dir, "b_32.png")
      buf_a = make_solid_with_box(64, 64, {20_u8, 24_u8, 30_u8}, {16, 16, 32, 32}, {140_u8, 140_u8, 140_u8})
      buf_b = make_solid_with_box(32, 32, {20_u8, 24_u8, 30_u8}, {8, 8, 16, 16}, {140_u8, 140_u8, 140_u8})
      File.write(p1, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_a, 64, 64)))
      File.write(p2, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_b, 32, 32)))

      rep = Facet.img_diff(p1, p2)
      rep.resized?.should be_true
      rep.width.should eq(64)
      rep.height.should eq(64)
    end
  end

  it "builds a 3-column BEFORE | AFTER | DIFF grid with facet montage --diff and respects fail gates" do
    FacetFixtures.with_temp_dir do |dir|
      bg = {18_u8, 22_u8, 28_u8}
      p_bf = File.join(dir, "bf.png")
      p_af = File.join(dir, "af.png")
      p_br = File.join(dir, "br.png")
      p_ar = File.join(dir, "ar.png")
      out_png = File.join(dir, "diff_grid.png")

      buf_same = make_solid_with_box(64, 48, bg, {20, 12, 24, 24}, {150_u8, 150_u8, 150_u8})
      buf_chg = make_solid_with_box(64, 48, bg, {20, 12, 24, 24}, {240_u8, 40_u8, 40_u8})

      png_same = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_same, 64, 48))
      png_chg = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_chg, 64, 48))
      File.write(p_bf, png_same)
      File.write(p_af, png_same)
      File.write(p_br, png_same)
      File.write(p_ar, png_chg)

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(
        [
          "montage", p_bf, p_af, p_br, p_ar,
          "-o", out_png,
          "--diff",
          "--min-fg-ssim", "0.95",
          "--padding", "4",
          "--title", "QA DIFF",
          "--labels", "BEFORE F,AFTER F,BEFORE R,AFTER R",
          "--json",
        ],
        stdout,
        stderr
      )
      code.should eq(1)
      File.exists?(out_png).should be_true

      rep = Facet::Transforms::MontageReport.from_json(stdout.to_s)
      rep.cols.should eq(3)
      rep.rows.should eq(2)
      rep.tiles.should eq(6)
      rep.passed?.should be_false
      diffs = rep.diffs.not_nil!
      diffs.size.should eq(2)
      diffs[0].passed?.should be_true
      diffs[1].passed?.should be_false
      rep.failures.size.should eq(1)
    end
  end
end
