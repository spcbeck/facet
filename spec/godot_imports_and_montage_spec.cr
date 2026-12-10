require "./spec_helper"

private def sample_import_text(mode : Int32 = 2, norm : Int32 = 0, mips : Bool = true, limit : Int32 = 0) : String
  <<-IMP
    [remap]

    importer="texture"
    type="CompressedTexture2D"
    uid="uid://test123"
    path="res://.godot/imported/kept_asset.png-1234.ctex"

    [deps]

    source_file="res://packs/test/kept_asset.png"
    dest_files=["res://.godot/imported/kept_asset.png-1234.ctex"]

    [params]

    compress/mode=#{mode}
    compress/normal_map=#{norm}
    mipmaps/generate=#{mips ? "true" : "false"}
    process/size_limit=#{limit}
    custom/keep_me=42
    IMP
end

describe "facet godot-imports and facet montage" do
  it "normalizes .png.import params according to config rules and prunes orphan .ctex files" do
    FacetFixtures.with_temp_dir do |proj|
      File.write(File.join(proj, "project.godot"), "config_version=5\n")
      ui_dir = File.join(proj, "packs", "gcw", "assets", "textures", "portraits")
      wep_dir = File.join(proj, "packs", "gcw", "assets", "models", "weapons")
      ship_dir = File.join(proj, "packs", "gcw", "assets", "models", "ships")
      imp_dir = File.join(proj, ".godot", "imported")
      [ui_dir, wep_dir, ship_dir, imp_dir].each { |d| Dir.mkdir_p(d) }

      # 1. Portrait (wrongly set to mode=2, mips=true) -> should become mode=0, mips=false, size_limit=0
      p_ui = File.join(ui_dir, "pilot.png")
      File.write(p_ui, FacetFixtures.make_png(512, 512))
      File.write(p_ui + ".import", sample_import_text(mode: 2, mips: true, limit: 256))

      # 2. Fighter weapon 2048px -> cap 512 => size_limit=512, normal_map=0
      p_wep = File.join(wep_dir, "weapon_laser.png")
      File.write(p_wep, FacetFixtures.make_png(2048, 2048))
      File.write(p_wep + ".import", sample_import_text(mode: 0, norm: 0, mips: false, limit: 0))

      # 3. Ship normal 2048px + ship ORM 2048px (ORM clamped to 1024, normal stays 2048 => size_limit=0)
      p_norm = File.join(ship_dir, "corvette_normal.png")
      File.write(p_norm, FacetFixtures.make_png(2048, 2048))
      File.write(p_norm + ".import", sample_import_text(mode: 2, norm: 0, mips: true, limit: 0))

      p_orm = File.join(ship_dir, "corvette_orm.png")
      File.write(p_orm, FacetFixtures.make_png(2048, 2048))
      File.write(p_orm + ".import", sample_import_text(mode: 2, norm: 0, mips: true, limit: 0))

      # Referenced vs orphaned .ctex files
      File.write(File.join(imp_dir, "kept_asset.png-1234.ctex"), "KEEP")
      orphan_path = File.join(imp_dir, "stale_asset.png-9999.ctex")
      File.write(orphan_path, "STALE_BYTES")

      cfg_path = File.join(proj, "godot_imports.json")
      File.write(cfg_path, <<-JSON)
        {
          "rules": [
            { "match": "**/assets/textures/portraits/**", "kind": "2d_ui" },
            { "match": "**/assets/models/**", "kind": "3d_auto", "max_size": 2048, "orm_max_size": 1024 },
            { "match": "**/assets/models/weapons/**", "kind": "3d_auto", "max_size": 1024, "orm_max_size": 1024 },
            { "match": "**/assets/models/weapons/weapon_*", "kind": "3d_auto", "max_size": 512, "orm_max_size": 512 }
          ]
        }
        JSON

      # --check fails with exit code 1 before fixing
      chk_out = IO::Memory.new
      chk_err = IO::Memory.new
      chk_code = Facet::CLI.run(
        ["godot-imports", File.join(proj, "packs"), "--config", cfg_path, "--project-root", proj, "--check", "--fail-unknown", "--prune-orphans", "--json"],
        chk_out,
        chk_err
      )
      chk_code.should eq(1)
      chk_rep = Facet::GodotImports::GodotImportsReport.from_json(chk_out.to_s)
      chk_rep.modified_files.should eq(4)
      chk_rep.orphans_found.should eq(1)
      chk_rep.orphans_removed.should eq(0)
      File.exists?(orphan_path).should be_true

      # Fix in place + prune orphans
      fix_out = IO::Memory.new
      fix_err = IO::Memory.new
      fix_code = Facet::CLI.run(
        ["godot-imports", File.join(proj, "packs"), "--config", cfg_path, "--project-root", proj, "--fail-unknown", "--prune-orphans", "--json"],
        fix_out,
        fix_err
      )
      fix_code.should eq(0)
      fix_rep = Facet::GodotImports::GodotImportsReport.from_json(fix_out.to_s)
      fix_rep.modified_files.should eq(4)
      fix_rep.orphans_found.should eq(1)
      fix_rep.orphans_removed.should eq(1)
      File.exists?(orphan_path).should be_false
      File.exists?(File.join(imp_dir, "kept_asset.png-1234.ctex")).should be_true

      ui_txt = File.read(p_ui + ".import")
      ui_txt.should contain("compress/mode=0")
      ui_txt.should contain("mipmaps/generate=false")
      ui_txt.should contain("custom/keep_me=42")

      wep_txt = File.read(p_wep + ".import")
      wep_txt.should contain("process/size_limit=512")

      norm_txt = File.read(p_norm + ".import")
      norm_txt.should contain("compress/normal_map=1")
      norm_txt.should contain("process/size_limit=0")

      orm_txt = File.read(p_orm + ".import")
      orm_txt.should contain("compress/normal_map=0")
      orm_txt.should contain("process/size_limit=1024")

      # Second --check is clean (exit 0)
      rechk_out = IO::Memory.new
      rechk_code = Facet::CLI.run(
        ["godot-imports", File.join(proj, "packs"), "--config", cfg_path, "--project-root", proj, "--check", "--fail-unknown", "--prune-orphans"],
        rechk_out,
        chk_err
      )
      rechk_code.should eq(0)
    end
  end

  it "emits a newline before appending missing [params] keys when .import lacks a trailing newline" do
    targets = {
      "compress/mode"      => "2",
      "mipmaps/generate"   => "true",
      "process/size_limit" => "0",
    }

    # 1. File without trailing newline and missing key
    no_nl = "[remap]\n\nimporter=\"texture\"\n\n[params]\n\ncompress/mode=2\nmipmaps/generate=true"
    updated, changed = Facet::GodotImports.update_params_section(no_nl, targets)
    changed.should be_true
    updated.should eq("[remap]\n\nimporter=\"texture\"\n\n[params]\n\ncompress/mode=2\nmipmaps/generate=true\nprocess/size_limit=0\n")
    updated.should_not contain("mipmaps/generate=trueprocess/size_limit=0")

    # 2. File without trailing newline where last existing key is modified AND missing key is appended
    mod_no_nl = "[params]\n\ncompress/mode=2\nmipmaps/generate=false"
    updated_mod, changed_mod = Facet::GodotImports.update_params_section(mod_no_nl, targets)
    changed_mod.should be_true
    updated_mod.should eq("[params]\n\ncompress/mode=2\nmipmaps/generate=true\nprocess/size_limit=0\n")

    # 3. File ending with [params] (no trailing newline) and missing keys
    only_header = "[remap]\nimporter=\"texture\"\n\n[params]"
    updated_hdr, changed_hdr = Facet::GodotImports.update_params_section(only_header, {"compress/mode" => "2"})
    changed_hdr.should be_true
    updated_hdr.should eq("[remap]\nimporter=\"texture\"\n\n[params]\ncompress/mode=2\n")

    # 4. File without trailing newline where all target keys already match -> unchanged
    already_ok = "[params]\n\ncompress/mode=2\nmipmaps/generate=true\nprocess/size_limit=0"
    updated_ok, changed_ok = Facet::GodotImports.update_params_section(already_ok, targets)
    changed_ok.should be_false
    updated_ok.should eq(already_ok)

    # 5. File WITH trailing newline and missing key -> appends directly without blank line
    with_nl = "[params]\n\ncompress/mode=2\nmipmaps/generate=true\n"
    updated_nl, changed_nl = Facet::GodotImports.update_params_section(with_nl, targets)
    changed_nl.should be_true
    updated_nl.should eq("[params]\n\ncompress/mode=2\nmipmaps/generate=true\nprocess/size_limit=0\n")
  end

  it "accepts an in-memory GodotImportConfigFile in GodotImportOptions" do
    FacetFixtures.with_temp_dir do |proj|
      File.write(File.join(proj, "project.godot"), "config_version=5\n")
      ui_dir = File.join(proj, "assets", "ui")
      Dir.mkdir_p(ui_dir)

      icon_png = File.join(ui_dir, "badge.png")
      File.write(icon_png, FacetFixtures.make_png(256, 256))
      File.write(icon_png + ".import", sample_import_text(mode: 2, mips: true, limit: 128))

      cfg = Facet::GodotImports::GodotImportConfigFile.new(
        rules: [
          Facet::GodotImports::GodotImportRule.new(match: "**/assets/ui/**", kind: "2d_ui"),
        ]
      )
      opts = Facet::GodotImports::GodotImportOptions.new(
        config_path: File.join(proj, "nonexistent.json"),
        project_root: proj,
        config: cfg
      )
      rep = Facet.godot_imports([File.join(proj, "assets")], opts)
      rep.total_files.should eq(1)
      rep.modified_files.should eq(1)
      rep.compliant_files.should eq(0)
      rep.unknown_files.should eq(0)

      txt = File.read(icon_png + ".import")
      txt.should contain("compress/mode=0")
      txt.should contain("mipmaps/generate=false")
      txt.should contain("process/size_limit=0")
    end
  end

  it "discovers .webp.import by default, supports kind 3d_orm, reports modified_paths, and handles dangling .import files" do
    FacetFixtures.with_temp_dir do |proj|
      File.write(File.join(proj, "project.godot"), "config_version=5\n")
      tex_dir = File.join(proj, "assets", "textures")
      Dir.mkdir_p(tex_dir)

      # WebP asset (not named _orm, but targeted by explicit kind: "3d_orm")
      webp_tex = File.join(tex_dir, "hull_packed.webp")
      File.write(webp_tex, FacetFixtures.make_webp_vp8(2048, 2048))
      File.write(webp_tex + ".import", sample_import_text(mode: 0, norm: 0, mips: false, limit: 0))

      # Dangling .import without backing .png
      dangling_imp = File.join(tex_dir, "deleted_tex.png.import")
      File.write(dangling_imp, sample_import_text(mode: 2, mips: true, limit: 0))

      cfg = Facet::GodotImports::GodotImportConfigFile.new(
        rules: [
          Facet::GodotImports::GodotImportRule.new(
            match: "**/hull_packed.webp.import",
            kind: "3d_orm",
            max_size: 2048,
            orm_max_size: 512
          ),
        ]
      )
      chk_opts = Facet::GodotImports::GodotImportOptions.new(
        check: true,
        project_root: proj,
        config: cfg
      )
      chk_rep = Facet.godot_imports([File.join(proj, "assets")], chk_opts)
      chk_rep.total_files.should eq(2)
      chk_rep.modified_files.should eq(1)
      chk_rep.modified_paths.should eq(["assets/textures/hull_packed.webp.import"])
      chk_rep.missing_asset_files.should eq(1)
      chk_rep.missing_asset_paths.should eq(["assets/textures/deleted_tex.png.import"])

      # CLI --check should exit 1 when missing_asset_files > 0 even after fixing valid .import
      fix_opts = Facet::GodotImports::GodotImportOptions.new(
        check: false,
        project_root: proj,
        config: cfg
      )
      fix_rep = Facet.godot_imports([File.join(proj, "assets")], fix_opts)
      fix_rep.modified_files.should eq(1)
      fix_rep.by_kind["3d_orm"]?.should eq(1)

      txt = File.read(webp_tex + ".import")
      txt.should contain("compress/mode=2")
      txt.should contain("compress/normal_map=0")
      txt.should contain("mipmaps/generate=true")
      txt.should contain("process/size_limit=512")

      cfg_path = File.join(proj, "rules.json")
      File.write(cfg_path, cfg.to_json)
      cli_out = IO::Memory.new
      cli_err = IO::Memory.new
      rc = Facet::CLI.run(
        ["godot-imports", File.join(proj, "assets"), "--config", cfg_path, "--project-root", proj, "--check"],
        cli_out,
        cli_err
      )
      rc.should eq(1)
      cli_out.to_s.should contain("Missing assets: 1")
    end
  end

  it "stitches multiple images into a titled and labeled montage grid" do
    FacetFixtures.with_temp_dir do |dir|
      buf_a = Bytes.new(64 * 48 * 4, 200_u8)
      buf_b = Bytes.new(64 * 48 * 4, 90_u8)
      p_a = File.join(dir, "a.png")
      p_b = File.join(dir, "b.png")
      out_png = File.join(dir, "grid.png")

      File.write(p_a, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_a, 64, 48)))
      File.write(p_b, Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(buf_b, 64, 48)))

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(
        ["montage", p_a, p_b, "-o", out_png, "--cols", "2", "--padding", "4", "--title", "TEST GRID", "--labels", "BEFORE,AFTER", "--json"],
        stdout,
        stderr
      )
      code.should eq(0)
      rep = Facet::Transforms::MontageReport.from_json(stdout.to_s)
      rep.tiles.should eq(2)
      rep.cols.should eq(2)
      rep.rows.should eq(1)
      # width = 4 + 2*(64+4) = 140; height = 42 + 4 + 1*(26+48+4) = 124
      rep.width.should eq(140)
      rep.height.should eq(124)

      info = Facet::ImageInfo.inspect(File.open(out_png, "rb", &.getb_to_end))
      info.mime_type.should eq("image/png")
      info.width.should eq(140)
      info.height.should eq(124)
    end
  end

  it "appends missing [params] header and detects _nor_gl as 3d_normal" do
    FacetFixtures.with_temp_dir do |dir|
      proj = File.join(dir, "proj")
      tex_dir = File.join(proj, "textures")
      FileUtils.mkdir_p(tex_dir)
      File.write(File.join(proj, "project.godot"), "config_version=5\n")

      nor_png = File.join(tex_dir, "hull_nor_gl.png")
      File.write(nor_png, FacetFixtures.make_png(64, 64))
      File.write("#{nor_png}.import", "[remap]\nimporter=\"texture\"\n")

      cfg_path = File.join(proj, "godot_imports.json")
      File.write(cfg_path, %({"defaults": {"kind": "3d_auto", "compress_mode": 2, "mipmaps": true, "max_size": 2048}}))

      out_io = IO::Memory.new
      err_io = IO::Memory.new
      rc = Facet::CLI.run(
        ["godot-imports", tex_dir, "--config", cfg_path, "--project-root", proj, "--json"],
        out_io,
        err_io
      )
      rc.should eq(0)
      rep = Facet::GodotImports::GodotImportsReport.from_json(out_io.to_s)
      rep.modified_files.should eq(1)
      rep.by_kind["3d_normal"]?.should eq(1)

      txt = File.read("#{nor_png}.import")
      txt.should contain("[params]\n")
      txt.should contain("compress/normal_map=1")
      txt.should contain("compress/mode=2")

      # Re-checking passes cleanly
      out_io.clear
      Facet::CLI.run(
        ["godot-imports", tex_dir, "--config", cfg_path, "--project-root", proj, "--check", "--json"],
        out_io,
        err_io
      ).should eq(0)
    end
  end

  it "preserves live Godot 4 .md5 sidecars during orphan pruning while removing dead .md5 and .ctex files" do
    FacetFixtures.with_temp_dir do |proj|
      File.write(File.join(proj, "project.godot"), "config_version=5\n")
      tex_dir = File.join(proj, "assets", "textures")
      imp_dir = File.join(proj, ".godot", "imported")
      [tex_dir, imp_dir].each { |d| Dir.mkdir_p(d) }

      live_png = File.join(tex_dir, "hull_basecolor.png")
      File.write(live_png, FacetFixtures.make_png(64, 64))
      hash_hex = "0123456789abcdef0123456789abcdef"
      dead_hex = "fedcba9876543210fedcba9876543210"

      File.write(
        "#{live_png}.import",
        <<-IMP
          [remap]
          importer="texture"
          path="res://.godot/imported/hull_basecolor.png-#{hash_hex}.s3tc.ctex"

          [deps]
          source_file="res://assets/textures/hull_basecolor.png"
          dest_files=["res://.godot/imported/hull_basecolor.png-#{hash_hex}.s3tc.ctex", "res://.godot/imported/hull_basecolor.png-#{hash_hex}.etc2.ctex"]

          [params]
          compress/mode=2
          compress/normal_map=0
          mipmaps/generate=true
          process/size_limit=0
          IMP
      )

      live_s3tc = File.join(imp_dir, "hull_basecolor.png-#{hash_hex}.s3tc.ctex")
      live_md5 = File.join(imp_dir, "hull_basecolor.png-#{hash_hex}.md5")
      dead_md5 = File.join(imp_dir, "deleted_ship.png-#{dead_hex}.md5")
      dead_ctex = File.join(imp_dir, "deleted_ship.png-#{dead_hex}.ctex")
      [live_s3tc, live_md5, dead_md5, dead_ctex].each { |p| File.write(p, "data") }

      cfg_path = File.join(proj, "godot_imports.json")
      File.write(cfg_path, %({"defaults": {"kind": "3d_auto", "compress_mode": 2, "mipmaps": true, "max_size": 2048}}))

      out_io = IO::Memory.new
      err_io = IO::Memory.new
      rc = Facet::CLI.run(
        ["godot-imports", tex_dir, "--config", cfg_path, "--project-root", proj, "--prune-orphans", "--json"],
        out_io,
        err_io
      )
      rc.should eq(0)
      rep = Facet::GodotImports::GodotImportsReport.from_json(out_io.to_s)
      rep.orphans_found.should eq(2)
      rep.orphans_removed.should eq(2)

      File.exists?(live_s3tc).should be_true
      File.exists?(live_md5).should be_true
      File.exists?(dead_md5).should be_false
      File.exists?(dead_ctex).should be_false
    end
  end

  it "emits 2d_ui detect_3d/fix_alpha_border, 3d_auto PBR suffix classification, normal_map_invert_y=false, and .tga support" do
    FacetFixtures.with_temp_dir do |proj|
      File.write(File.join(proj, "project.godot"), "config_version=5\n")
      ui_dir = File.join(proj, "assets", "ui")
      tex_dir = File.join(proj, "assets", "textures")
      [ui_dir, tex_dir].each { |d| Dir.mkdir_p(d) }

      btn_png = File.join(ui_dir, "button.png")
      File.write(btn_png, FacetFixtures.make_png(64, 64))
      File.write("#{btn_png}.import", sample_import_text(mode: 2, mips: true, limit: 0))

      rough_png = File.join(tex_dir, "hull_roughness.png")
      File.write(rough_png, FacetFixtures.make_png(2048, 2048))
      File.write("#{rough_png}.import", sample_import_text(mode: 0, mips: false, limit: 0))

      nrm_png = File.join(tex_dir, "hull_normal.png")
      File.write(nrm_png, FacetFixtures.make_png(512, 512))
      File.write("#{nrm_png}.import", sample_import_text(mode: 2, norm: 0, mips: true, limit: 0))

      cfg = Facet::GodotImports::GodotImportConfigFile.new(
        defaults: Facet::GodotImports::GodotImportRule.new(
          kind: "3d_auto",
          compress_mode: 2,
          mipmaps: true,
          max_size: 2048,
          orm_max_size: 512
        ),
        rules: [
          Facet::GodotImports::GodotImportRule.new(match: "**/assets/ui/**", kind: "2d_ui"),
        ]
      )
      rep = Facet.godot_imports(
        [File.join(proj, "assets")],
        Facet::GodotImports::GodotImportOptions.new(project_root: proj, config: cfg, jobs: 2)
      )
      rep.modified_files.should eq(3)

      ui_imp = File.read("#{btn_png}.import")
      ui_imp.should contain("detect_3d/compress_to=0")
      ui_imp.should contain("process/fix_alpha_border=true")

      rough_imp = File.read("#{rough_png}.import")
      rough_imp.should contain("process/size_limit=512")

      nrm_imp = File.read("#{nrm_png}.import")
      nrm_imp.should contain("compress/normal_map=1")
      nrm_imp.should contain("process/normal_map_invert_y=false")
    end
  end
end
