module Facet
  module CLI
    private def self.run_audit_dups(args : Array(String), stdout : IO, stderr : IO) : Int32
      min_bytes = 1024_i64
      top_n = 15
      images_only = false
      external_dirs = [] of String
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet audit-dups <path...> [options]"
        opts.on("--min-bytes SIZE", "Minimum blob size to consider (e.g. 1KB, 16KB; default: 1KB)") do |v|
          min_bytes = Checker.parse_bytes(v)
        rescue ex : ArgumentError
          parse_err ||= ex.message
        end
        opts.on("--top N", "Show top N duplicate groups in text summary (default: 15)") do |v|
          val = v.to_i32?
          if val && val >= 0
            top_n = val
          else
            parse_err ||= "Invalid --top value: #{v}"
          end
        end
        opts.on("--images-only", "Only audit embedded/referenced images (skip mesh geometry hashing)") { images_only = true }
        opts.on("--external-dir DIR", "Include standalone image files in DIR when hashing images (repeatable)") { |v| external_dirs << v }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
          val = v.to_i32?
          if val && val >= 1
            jobs = val
          else
            parse_err ||= "Invalid --jobs value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for audit-dups: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end
      if err = parse_err
        stderr.puts err
        return 2
      end
      if positional.empty? && external_dirs.empty?
        stderr.puts "Usage: facet audit-dups <path...> [--external-dir DIR] [--min-bytes 1KB] [--top 15] [--images-only] [--jobs N] [--json]"
        return 2
      end

      report = Facet.audit_dups(positional, min_bytes: min_bytes, images_only: images_only, external_dirs: external_dirs, jobs: jobs)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Audited #{report.total_files} file(s) in #{report.duration_ms} ms"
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
            stdout.puts "  #{idx + 1}. #{first.name || "(unnamed)"} (#{dims} #{first.mime_type}, #{format_bytes(grp.byte_size)} x#{grp.occurrences.size}, wasted #{format_bytes(grp.wasted_bytes)}, #{scope})"
            grp.occurrences.first(4).each do |occ|
              stdout.puts "     - #{occ.file} [img #{occ.image_index}]"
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
      emit_error(ex.message || "audit-dups failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_godot_imports(args : Array(String), stdout : IO, stderr : IO) : Int32
      config_path : String? = nil
      dry_run = false
      check = false
      fail_unknown = false
      prune_orphans = false
      project_root : String? = nil
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet godot-imports <path...> --config <rules.json> [options]"
        opts.on("--config PATH", "JSON rules manifest for Godot .import normalization") { |v| config_path = v }
        opts.on("--project-root PATH", "Godot project root (default: auto-detect project.godot or cwd)") { |v| project_root = v }
        opts.on("--dry-run", "Report changes without modifying files") { dry_run = true }
        opts.on("--check", "Exit non-zero if any .import file (or orphan .ctex) needs changes") { check = true }
        opts.on("--fail-unknown", "Exit with code 2 if any .import file matches no rule kind") { fail_unknown = true }
        opts.on("--prune-orphans", "Detect/delete orphaned files in .godot/imported/ not referenced by any .import") { prune_orphans = true }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (jobs = val) : (parse_err ||= "Invalid --jobs value: #{v}")
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for godot-imports: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end
      if err = parse_err
        stderr.puts err
        return 2
      end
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
        jobs: jobs
      )
      rep = Facet.godot_imports(positional, opts)
      if json_mode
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
      emit_error(ex.message || "godot-imports failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_report(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      format = "md"
      config_path : String? = nil
      deep = false
      check_textures = false
      include_dups = true
      top_n = 15
      title = "Facet Asset Report"
      cache_dir : String? = nil
      fail_on_error = false
      jobs = Parallel.default_jobs
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet report <path...> [options]"
        opts.on("-o PATH", "--output=PATH", "Write formatted report to PATH instead of stdout") { |v| output_path = v }
        opts.on("--format FMT", "Output format: md, html, sarif, json (default: md)") { |v| format = v }
        opts.on("--config PATH", "JSON budget manifest with per-glob rules") { |v| config_path = v }
        opts.on("--deep", "Enable deep validation checks") { deep = true }
        opts.on("--check-textures", "Check embedded/external raster textures") { check_textures = true }
        opts.on("--no-dups", "Skip duplicate image/mesh hashing") { include_dups = false }
        opts.on("--top N", "Max rows in Markdown heaviest-assets table (default: 15)") do |v|
          val = v.to_i32?
          (val && val >= 0) ? (top_n = val) : (parse_err ||= "Invalid --top value: #{v}")
        end
        opts.on("--title TEXT", "Report title") { |v| title = v }
        opts.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
        opts.on("--fail-on-error", "Exit with code 1 if any checked asset fails validation") { fail_on_error = true }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (jobs = val) : (parse_err ||= "Invalid --jobs value: #{v}")
        end
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for report: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end
      if err = parse_err
        stderr.puts err
        return 2
      end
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
        jobs: jobs,
        cache_dir: cache_dir
      )
      rep = Facet.report(positional, opts)
      rendered = Report.format(rep, fmt_str, top_n: top_n)
      if dest = output_path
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
      max_cycles : Int32? = nil
      output_dir : String? = nil
      config_path : String? = nil
      cache_dir : String? = nil
      deep = false
      check_textures = false
      jobs = Parallel.default_jobs
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet watch <path...> [options]"
        opts.on("--action ACT", "Action on change: check, optimize, tex (default: check)") { |v| action = v }
        opts.on("--interval MS", "Polling interval in milliseconds (default: 500)") do |v|
          val = v.to_i32?
          (val && val >= 10) ? (interval_ms = val) : (parse_err ||= "Invalid --interval value: #{v}")
        end
        opts.on("--max-cycles N", "Stop automatically after N polling cycles") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (max_cycles = val) : (parse_err ||= "Invalid --max-cycles value: #{v}")
        end
        opts.on("-o DIR", "--output=DIR", "Output directory for optimize/tex watch mode") { |v| output_dir = v }
        opts.on("--config PATH", "Budget or pipeline config JSON") { |v| config_path = v }
        opts.on("--cache DIR", "Content-hash incremental cache directory") { |v| cache_dir = v }
        opts.on("--deep", "Enable deep validation checks (for --action check)") { deep = true }
        opts.on("--check-textures", "Check texture content (for --action check)") { check_textures = true }
        opts.on("-j N", "--jobs=N", "Parallel worker count (default: CPU count)") do |v|
          val = v.to_i32?
          (val && val >= 1) ? (jobs = val) : (parse_err ||= "Invalid --jobs value: #{v}")
        end
        opts.on("--json", "Output summary JSON on exit") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for watch: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end
      if err = parse_err
        stderr.puts err
        return 2
      end
      if positional.empty?
        stderr.puts "Usage: facet watch <path...> [--action check|optimize|tex] [--interval MS]"
        return 2
      end

      act_str = (act_val = action) ? act_val : "check"
      opts = Watch::WatchOptions.new(
        action: act_str,
        interval_ms: interval_ms,
        max_cycles: max_cycles,
        output_dir: output_dir,
        config_path: config_path,
        cache_dir: cache_dir,
        deep: deep,
        check_textures: check_textures,
        jobs: jobs
      )
      rep = Facet.watch(positional, opts, json_mode ? IO::Memory.new : stdout, stderr)
      stdout.puts rep.to_json if json_mode
      rep.failures > 0 ? 1 : 0
    rescue ex : Facet::Error
      emit_error(ex.message || "watch failed", json_mode == true, stdout, stderr)
      1
    end
  end
end
