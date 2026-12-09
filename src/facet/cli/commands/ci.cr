module Facet
  module CLI
    private def self.run_audit_dups(args : Array(String), stdout : IO, stderr : IO) : Int32
      min_bytes = 1024_i64
      top_n = 15
      images_only = false
      pixel_hash = false
      external_dirs = [] of String

      cmd = CommandParser.new("audit-dups", "Usage: facet audit-dups <path...> [options]")
      cmd.parser.on("--min-bytes SIZE", "Minimum blob size to consider (e.g. 1KB, 16KB; default: 1KB)") do |v|
        min_bytes = Checker.parse_bytes(v)
      rescue ex : ArgumentError
        cmd.fail(ex.message || "Invalid --min-bytes value: #{v}")
      end
      cmd.parser.on("--top N", "Show top N duplicate groups in text summary (default: 15)") do |v|
        val = v.to_i32?
        if val && val >= 0
          top_n = val
        else
          cmd.fail("Invalid --top value: #{v}")
        end
      end
      cmd.parser.on("--images-only", "Only audit embedded/referenced images (skip mesh geometry hashing)") { images_only = true }
      cmd.parser.on("--pixel-hash", "Hash decoded RGBA8 pixels + dimensions (catches identical WebP/PNG textures)") { pixel_hash = true }
      cmd.parser.on("--byte-hash", "Hash raw encoded container bytes (default)") { pixel_hash = false }
      cmd.parser.on("--external-dir DIR", "Include standalone image files in DIR when hashing images (repeatable)") { |v| external_dirs << v }
      cmd.add_jobs
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.empty? && external_dirs.empty?
        stderr.puts "Usage: facet audit-dups <path...> [--external-dir DIR] [--pixel-hash|--byte-hash] [--min-bytes 1KB] [--top 15] [--images-only] [--jobs N] [--json]"
        return 2
      end

      report = Facet.audit_dups(positional, min_bytes: min_bytes, images_only: images_only, external_dirs: external_dirs, jobs: cmd.jobs, pixel_hash: pixel_hash)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Audited #{report.total_files} file(s) in #{report.duration_ms} ms (image hash=#{report.hash_mode})"
        stdout.puts "  Images scanned:     #{report.total_images} (#{report.duplicate_image_groups} duplicate group(s), wasted #{format_bytes(report.duplicate_image_wasted_bytes)}, cross-file #{format_bytes(report.cross_file_image_wasted_bytes)})"
        unless images_only
          stdout.puts "  Primitives scanned: #{report.total_primitives} (#{report.duplicate_mesh_groups} duplicate group(s), wasted #{format_bytes(report.duplicate_mesh_wasted_bytes)}, cross-file #{format_bytes(report.cross_file_mesh_wasted_bytes)})"
        end

        if top_n > 0 && !report.image_groups.empty?
          stdout.puts ""
          stdout.puts "Top Duplicate Images:"
          report.image_groups.first(top_n).each_with_index do |grp, idx|
            first = grp.occurrences[0]
            dims = (first.width && first.height) ? "#{first.width}x#{first.height}" : "?x?"
            scope = grp.cross_file? ? "cross-file" : "same-file"
            fmts = grp.format_breakdown.keys.sort!.join("+")
            stdout.puts "  #{idx + 1}. #{first.name || "(unnamed)"} (#{dims} #{fmts}, min #{format_bytes(grp.byte_size)} x#{grp.occurrences.size}, wasted #{format_bytes(grp.wasted_bytes)}, #{scope})"
            grp.occurrences.first(4).each do |occ|
              stdout.puts "     - #{occ.file} [img #{occ.image_index}, #{occ.mime_type}, #{format_bytes(occ.byte_size)}]"
            end
            if grp.occurrences.size > 4
              stdout.puts "     - ... (+#{grp.occurrences.size - 4} more)"
            end
          end
        end

        if top_n > 0 && !images_only && !report.mesh_groups.empty?
          stdout.puts ""
          stdout.puts "Top Duplicate Meshes:"
          report.mesh_groups.first(top_n).each_with_index do |grp, idx|
            first = grp.occurrences[0]
            scope = grp.cross_file? ? "cross-file" : "same-file"
            stdout.puts "  #{idx + 1}. #{first.name || "(unnamed)"} (#{first.triangles} tris, #{format_bytes(grp.byte_size)} x#{grp.occurrences.size}, wasted #{format_bytes(grp.wasted_bytes)}, #{scope})"
            grp.occurrences.first(4).each do |occ|
              stdout.puts "     - #{occ.file} [mesh #{occ.mesh_index}.#{occ.primitive_index}]"
            end
            if grp.occurrences.size > 4
              stdout.puts "     - ... (+#{grp.occurrences.size - 4} more)"
            end
          end
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "audit-dups failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_godot_imports(args : Array(String), stdout : IO, stderr : IO) : Int32
      config_path : String? = nil
      dry_run = false
      check = false
      fail_unknown = false
      prune_orphans = false
      project_root : String? = nil

      cmd = CommandParser.new("godot-imports", "Usage: facet godot-imports <path...> --config <rules.json> [options]")
      cmd.parser.on("--config PATH", "JSON rules manifest for Godot .import normalization") { |v| config_path = v }
      cmd.parser.on("--project-root PATH", "Godot project root (default: auto-detect project.godot or cwd)") { |v| project_root = v }
      cmd.parser.on("--dry-run", "Report changes without modifying files") { dry_run = true }
      cmd.parser.on("--check", "Exit non-zero if any .import file (or orphan .ctex) needs changes") { check = true }
      cmd.parser.on("--fail-unknown", "Exit with code 2 if any .import file matches no rule kind") { fail_unknown = true }
      cmd.parser.on("--prune-orphans", "Detect/delete orphaned files in .godot/imported/ not referenced by any .import") { prune_orphans = true }
      cmd.add_jobs
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.empty?
        stderr.puts "Usage: facet godot-imports <path...> --config <rules.json> [options]"
        return 2
      end

      opts = GodotImports::GodotImportOptions.new(
        config_path: config_path,
        dry_run: dry_run,
        check: check,
        fail_unknown: fail_unknown,
        prune_orphans: prune_orphans,
        project_root: project_root,
        jobs: cmd.jobs
      )
      rep = Facet.godot_imports(positional, opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        mode_tag = dry_run ? " (dry-run)" : (check ? " (check)" : "")
        stdout.puts "Godot import normalization summary#{mode_tag} (#{rep.duration_ms} ms):"
        stdout.puts "  Total .import files: #{rep.total_files}"
        stdout.puts "  3D color/ORM: #{rep.by_kind["3d_color_changed"]? || 0} modified, #{rep.by_kind["3d_color_ok"]? || 0} already compliant"
        if (rep.by_kind["3d_orm"]? || 0) > 0
          stdout.puts "  3D ORM:       #{rep.by_kind["3d_orm_changed"]? || 0} modified, #{rep.by_kind["3d_orm_ok"]? || 0} already compliant"
        end
        stdout.puts "  3D normal:    #{rep.by_kind["3d_normal_changed"]? || 0} modified, #{rep.by_kind["3d_normal_ok"]? || 0} already compliant"
        stdout.puts "  2D UI:        #{rep.by_kind["2d_ui_changed"]? || 0} modified, #{rep.by_kind["2d_ui_ok"]? || 0} already compliant"
        stdout.puts "  Size limits:  #{rep.size_limits}"
        stdout.puts "  Changed caps: #{rep.changed_caps}"
        if prune_orphans
          stdout.puts "  Orphans:      found=#{rep.orphans_found} removed=#{rep.orphans_removed} freed=#{format_bytes(rep.orphan_bytes_freed)}"
        end
        if rep.missing_asset_files > 0
          stdout.puts "  Missing assets: #{rep.missing_asset_files} -> #{rep.missing_asset_paths.first(10)}"
        end
        if rep.unknown_files > 0
          stdout.puts "  Unknown:      #{rep.unknown_files} -> #{rep.unknown_paths.first(10)}"
        end
      end

      if fail_unknown && rep.unknown_files > 0
        return 2
      end
      if check && (rep.modified_files > 0 || rep.missing_asset_files > 0 || (prune_orphans && rep.orphans_found > 0))
        return 1
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "godot-imports failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_report(args : Array(String), stdout : IO, stderr : IO) : Int32
      format = "md"
      config_path : String? = nil
      deep = false
      check_textures = false
      include_dups = true
      top_n = 15
      title = "Facet Asset Report"
      cache_dir : String? = nil
      fail_on_error = false

      cmd = CommandParser.new("report", "Usage: facet report <path...> [options]")
      cmd.parser.on("-o PATH", "--output=PATH", "Write formatted report to PATH instead of stdout") { |v| cmd.output_path = v }
      cmd.parser.on("--format FMT", "Output format: md, html, sarif, json (default: md)") { |v| format = v }
      cmd.parser.on("--config PATH", "JSON budget manifest with per-glob rules") { |v| config_path = v }
      cmd.parser.on("--deep", "Enable deep validation checks") { deep = true }
      cmd.parser.on("--check-textures", "Check embedded/external raster textures") { check_textures = true }
      cmd.parser.on("--no-dups", "Skip duplicate image/mesh hashing") { include_dups = false }
      cmd.parser.on("--top N", "Max rows in Markdown heaviest-assets table (default: 15)") do |v|
        val = v.to_i32?
        (val && val >= 0) ? (top_n = val) : cmd.fail("Invalid --top value: #{v}")
      end
      cmd.parser.on("--title TEXT", "Report title") { |v| title = v }
      cmd.parser.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
      cmd.parser.on("--fail-on-error", "Exit with code 1 if any checked asset fails validation") { fail_on_error = true }
      cmd.add_jobs
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.empty?
        stderr.puts "Usage: facet report <path...> [--format md|html|sarif|json] [-o <output>]"
        return 2
      end

      fmt_str = (fmt_val = format) ? fmt_val : "md"
      title_str = (title_val = title) ? title_val : "Facet Asset Report"
      opts = Report::ReportOptions.new(
        format: fmt_str,
        config_path: config_path,
        deep: deep,
        check_textures: check_textures,
        include_dups: include_dups,
        top_n: top_n,
        title: title_str,
        jobs: cmd.jobs,
        cache_dir: cache_dir
      )
      rep = Facet.report(positional, opts)
      rendered = Report.format(rep, fmt_str, top_n: top_n)
      if dest = cmd.output_path
        dir = File.dirname(dest)
        FileUtils.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
        File.write(dest, rendered)
        stdout.puts "Wrote #{fmt_str.upcase} report (#{rep.passed_files}/#{rep.total_files} passed, #{format_bytes(rendered.bytesize.to_i64)}) -> #{dest}"
      else
        stdout.puts rendered
      end
      (fail_on_error && !rep.passed?) ? 1 : 0
    rescue ex : Facet::Error
      emit_error(ex.message || "report failed", format == "json", stdout, stderr)
      1
    end

    private def self.run_watch(args : Array(String), stdout : IO, stderr : IO) : Int32
      action = "check"
      interval_ms = 500
      debounce_ms : Int32? = nil
      max_cycles : Int32? = nil
      output_dir : String? = nil
      config_path : String? = nil
      cache_dir : String? = nil
      deep = false
      check_textures = false

      cmd = CommandParser.new("watch", "Usage: facet watch <path...> [options]")
      cmd.parser.on("--action ACT", "Action on change: check, optimize, tex (default: check)") { |v| action = v }
      cmd.parser.on("--interval MS", "Polling interval in milliseconds (default: 500)") do |v|
        val = v.to_i32?
        (val && val >= 10) ? (interval_ms = val) : cmd.fail("Invalid --interval value: #{v}")
      end
      cmd.parser.on("--debounce MS", "Debounce quiet window in milliseconds (default: min(interval, 150))") do |v|
        val = v.to_i32?
        (val && val >= 0) ? (debounce_ms = val) : cmd.fail("Invalid --debounce value: #{v}")
      end
      cmd.parser.on("--max-cycles N", "Stop automatically after N polling cycles") do |v|
        val = v.to_i32?
        (val && val >= 1) ? (max_cycles = val) : cmd.fail("Invalid --max-cycles value: #{v}")
      end
      cmd.parser.on("-o DIR", "--output=DIR", "Output directory for optimize/tex watch mode") { |v| output_dir = v }
      cmd.parser.on("--config PATH", "Budget or pipeline config JSON") { |v| config_path = v }
      cmd.parser.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
      cmd.parser.on("--deep", "Enable deep validation checks (for --action check)") { deep = true }
      cmd.parser.on("--check-textures", "Check texture content (for --action check)") { check_textures = true }
      cmd.add_jobs
      cmd.add_json("Output summary JSON on exit")
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.empty?
        stderr.puts "Usage: facet watch <path...> [--action check|optimize|tex] [--interval MS]"
        return 2
      end

      act_str = (act_val = action) ? act_val : "check"
      opts = Watch::WatchOptions.new(
        action: act_str,
        interval_ms: interval_ms,
        debounce_ms: debounce_ms,
        max_cycles: max_cycles,
        output_dir: output_dir,
        config_path: config_path,
        cache_dir: cache_dir,
        deep: deep,
        check_textures: check_textures,
        jobs: cmd.jobs
      )
      rep = Facet.watch(positional, opts, cmd.json_mode? ? IO::Memory.new : stdout, stderr)
      stdout.puts rep.to_json if cmd.json_mode?
      rep.failures > 0 ? 1 : 0
    rescue ex : Facet::Error
      emit_error(ex.message || "watch failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
