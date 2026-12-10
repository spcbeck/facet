require "html"
require "json"

module Facet
  module Report
    struct ReportOptions
      getter format : String
      getter config_path : String?
      getter? deep : Bool
      getter? check_textures : Bool
      getter? include_dups : Bool
      getter top_n : Int32
      getter title : String
      getter jobs : Int32
      getter cache_dir : String?

      def initialize(
        @format : String = "md",
        @config_path : String? = nil,
        @deep : Bool = false,
        @check_textures : Bool = false,
        @include_dups : Bool = true,
        @top_n : Int32 = 15,
        @title : String = "Facet Asset Report",
        @jobs : Int32 = Parallel.default_jobs,
        @cache_dir : String? = nil,
      )
      end
    end

    struct AssetRow
      include JSON::Serializable

      getter file : String
      getter file_size : Int64
      getter estimated_vram_bytes : Int64
      getter triangles : Int64
      getter vertices : Int64
      getter draw_calls : Int32
      getter images : Int32
      getter animations : Int32
      getter? passed : Bool
      getter error_count : Int32
      getter warning_count : Int32
      getter issues : Array(Checker::Issue)

      def initialize(
        @file : String,
        @file_size : Int64,
        @estimated_vram_bytes : Int64,
        @triangles : Int64,
        @vertices : Int64,
        @draw_calls : Int32,
        @images : Int32,
        @animations : Int32,
        @passed : Bool,
        @error_count : Int32,
        @warning_count : Int32,
        @issues : Array(Checker::Issue),
      )
      end
    end

    struct AssetReport
      include JSON::Serializable

      getter title : String
      getter total_files : Int32
      getter passed_files : Int32
      getter failed_files : Int32
      getter total_errors : Int32
      getter total_warnings : Int32
      getter total_file_bytes : Int64
      getter total_vram_bytes : Int64
      getter total_triangles : Int64
      getter total_draw_calls : Int32
      getter duplicate_image_wasted_bytes : Int64
      getter duplicate_mesh_wasted_bytes : Int64
      getter duration_ms : Float64
      getter? passed : Bool
      getter assets : Array(AssetRow)

      def initialize(
        @title : String,
        @total_files : Int32,
        @passed_files : Int32,
        @failed_files : Int32,
        @total_errors : Int32,
        @total_warnings : Int32,
        @total_file_bytes : Int64,
        @total_vram_bytes : Int64,
        @total_triangles : Int64,
        @total_draw_calls : Int32,
        @duplicate_image_wasted_bytes : Int64,
        @duplicate_mesh_wasted_bytes : Int64,
        @duration_ms : Float64,
        @passed : Bool,
        @assets : Array(AssetRow),
      )
      end
    end

    def self.generate(paths : Array(String), options : ReportOptions = ReportOptions.new) : AssetReport
      t0 = Time.instant

      cli_set = Set(String).new
      cli_set << "deep" if options.deep?
      cli_set << "check_textures" if options.check_textures?
      base_cfg = Checker::CheckConfig.new(deep: options.deep?, check_textures: options.check_textures?)

      budget_cfg = options.config_path.try { |p| BudgetConfig.load(p) }
      resolver : Proc(String, Checker::CheckConfig)? = if bc = budget_cfg
        ->(file_path : String) { BudgetConfig.resolve_for(file_path, bc, base_cfg, cli_set) }
      end

      insp_by_file = Hash(String, Inspector::Report).new
      dups_rep = options.include_dups? ? AuditDups.run(paths, images_only: false, jobs: options.jobs) : nil

      chk_results, total_files, passed_files, failed_files, total_errors, total_warnings, batch_passed =
        if options.cache_dir.nil?
          files = Batch.discover_assets(paths)
          pairs = Parallel.map(files, jobs: options.jobs) do |file|
            file_cfg = resolver ? resolver.call(file) : base_cfg
            begin
              doc = Document.load(file, strict: false)
              res = Checker.check_document(doc, file, file_cfg)
              insp = begin
                Inspector.inspect(doc)
              rescue Facet::Error
                nil
              end
              {res, insp}
            rescue ex : Facet::Error
              res = Checker::CheckResult.new(
                file: file,
                passed: false,
                error_count: 1,
                warning_count: 0,
                issues: [Checker::Issue.new("error", "LOAD_ERROR", "file", ex.message || "Failed to load asset")]
              )
              {res, nil}
            end
          end

          res_list = Array(Checker::CheckResult).new(pairs.size)
          p_files = 0
          f_files = 0
          t_err = 0
          t_warn = 0
          pairs.each do |(res, insp)|
            res_list << res
            if insp && (f = insp.file)
              insp_by_file[f] = insp
            end
            if res.passed?
              p_files += 1
            else
              f_files += 1
            end
            t_err += res.error_count
            t_warn += res.warning_count
          end
          {res_list, files.size, p_files, f_files, t_err, t_warn, f_files == 0 && !files.empty?}
        else
          chk_batch = Batch.check(paths, base_cfg, config_resolver: resolver, jobs: options.jobs, cache_dir: options.cache_dir)
          insp_batch = Batch.inspect(paths, jobs: options.jobs)
          insp_batch.reports.each do |r|
            if f = r.file
              insp_by_file[f] = r
            end
          end
          {
            chk_batch.results,
            chk_batch.total_files,
            chk_batch.passed_files,
            chk_batch.failed_files,
            chk_batch.total_errors,
            chk_batch.total_warnings,
            chk_batch.passed?,
          }
        end

      rows = [] of AssetRow
      total_file_bytes = 0_i64
      total_vram_bytes = 0_i64
      total_triangles = 0_i64
      total_draw_calls = 0

      chk_results.each do |res|
        insp = insp_by_file[res.file]?
        fsize = insp ? insp.file_size : (File.file?(res.file) ? File.size(res.file).to_i64 : 0_i64)
        vram = insp ? insp.byte_breakdown.total_estimated_vram_bytes : 0_i64
        tris = insp ? insp.triangles : 0_i64
        verts = insp ? insp.vertices : 0_i64
        dc = insp ? insp.draw_calls : 0
        imgs = insp ? insp.images : 0
        anims = insp ? insp.animations : 0

        total_file_bytes += fsize
        total_vram_bytes += vram
        total_triangles += tris
        total_draw_calls += dc

        rows << AssetRow.new(
          file: res.file,
          file_size: fsize,
          estimated_vram_bytes: vram,
          triangles: tris,
          vertices: verts,
          draw_calls: dc,
          images: imgs,
          animations: anims,
          passed: res.passed?,
          error_count: res.error_count,
          warning_count: res.warning_count,
          issues: res.issues
        )
      end

      rows.sort_by! { |r| {-r.estimated_vram_bytes, -r.file_size, r.file} }
      duration_ms = (Time.instant - t0).total_milliseconds.round(2)

      AssetReport.new(
        title: options.title,
        total_files: total_files,
        passed_files: passed_files,
        failed_files: failed_files,
        total_errors: total_errors,
        total_warnings: total_warnings,
        total_file_bytes: total_file_bytes,
        total_vram_bytes: total_vram_bytes,
        total_triangles: total_triangles,
        total_draw_calls: total_draw_calls,
        duplicate_image_wasted_bytes: dups_rep ? dups_rep.duplicate_image_wasted_bytes : 0_i64,
        duplicate_mesh_wasted_bytes: dups_rep ? dups_rep.duplicate_mesh_wasted_bytes : 0_i64,
        duration_ms: duration_ms,
        passed: batch_passed,
        assets: rows
      )
    end

    def self.format(report : AssetReport, fmt : String, top_n : Int32 = 15) : String
      case fmt.downcase
      when "json"  then report.to_json
      when "md"    then render_markdown(report, top_n)
      when "html"  then render_html(report, top_n)
      when "sarif" then render_sarif(report)
      else
        raise ValidationError.new("Unsupported report format '#{fmt}' (expected md, html, sarif, or json)")
      end
    end

    private def self.render_markdown(report : AssetReport, top_n : Int32) : String
      String.build do |io|
        io.puts "# #{report.title}"
        io.puts ""
        io.puts "| Metric | Value |"
        io.puts "| :--- | :--- |"
        io.puts "| Status | #{report.passed? ? "PASS" : "FAIL"} (#{report.passed_files}/#{report.total_files} passed) |"
        io.puts "| Issues | #{report.total_errors} error(s), #{report.total_warnings} warning(s) |"
        io.puts "| Total Payload | #{Format.bytes(report.total_file_bytes)} |"
        io.puts "| Total Est. VRAM | #{Format.bytes(report.total_vram_bytes)} |"
        io.puts "| Total Triangles / Draw Calls | #{report.total_triangles} tris / #{report.total_draw_calls} DC |"
        if report.duplicate_image_wasted_bytes > 0 || report.duplicate_mesh_wasted_bytes > 0
          io.puts "| Duplicate Waste | Images: #{Format.bytes(report.duplicate_image_wasted_bytes)}, Meshes: #{Format.bytes(report.duplicate_mesh_wasted_bytes)} |"
        end
        io.puts "| Scan Duration | #{report.duration_ms} ms |"

        failing = report.assets.reject(&.passed?)
        unless failing.empty?
          io.puts ""
          io.puts "## Failing Assets (#{failing.size})"
          io.puts ""
          failing.each do |row|
            io.puts "- **#{row.file}** (#{row.error_count} error(s), #{row.warning_count} warning(s))"
            row.issues.each do |iss|
              io.puts "  - `#{iss.severity.upcase}` `[#{iss.code}]` #{iss.path}: #{iss.message}"
            end
          end
        end

        limit = top_n > 0 ? ::Math.min(top_n, report.assets.size) : report.assets.size
        if limit > 0
          io.puts ""
          io.puts "## Top #{limit} Assets by VRAM"
          io.puts ""
          io.puts "| File | Triangles | Draw Calls | File Size | Est. VRAM | Status |"
          io.puts "| :--- | ---: | ---: | ---: | ---: | :---: |"
          report.assets.first(limit).each do |row|
            st = row.passed? ? "PASS" : "FAIL (#{row.error_count}E/#{row.warning_count}W)"
            io.puts "| `#{row.file}` | #{row.triangles} | #{row.draw_calls} | #{Format.bytes(row.file_size)} | #{Format.bytes(row.estimated_vram_bytes)} | #{st} |"
          end
        end
      end
    end

    private def self.render_html(report : AssetReport, top_n : Int32) : String
      status_cls = report.passed? ? "ok" : "fail"
      status_txt = report.passed? ? "PASS" : "FAIL"
      dup_total = report.duplicate_image_wasted_bytes + report.duplicate_mesh_wasted_bytes

      String.build do |io|
        io.puts <<-HTML
          <!DOCTYPE html>
          <html lang="en">
          <head>
          <meta charset="utf-8">
          <title>#{HTML.escape(report.title)}</title>
          <style>
            * { box-sizing: border-box; }
            body { margin: 0; padding: 28px; font-family: -apple-system, BlinkMacSystemFont, "Inter", "Segoe UI", sans-serif; background: #f4f4f0; color: #111; }
            .wrap { max-width: 1200px; margin: 0 auto; }
            header { display: flex; justify-content: space-between; align-items: center; border-bottom: 2px solid #111; padding-bottom: 14px; margin-bottom: 20px; }
            h1 { margin: 0; font-size: 22px; letter-spacing: -0.02em; }
            .pill { padding: 4px 12px; font-weight: 700; font-size: 13px; border: 2px solid #111; }
            .pill.ok { background: #1e7e34; color: #fff; }
            .pill.fail { background: #c92a2a; color: #fff; }
            .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: 12px; margin-bottom: 24px; }
            .card { background: #fff; border: 2px solid #111; padding: 14px; }
            .card .k { font-size: 11px; text-transform: uppercase; letter-spacing: 0.06em; color: #555; margin-bottom: 6px; }
            .card .v { font-size: 20px; font-weight: 700; font-variant-numeric: tabular-nums; }
            table { width: 100%; border-collapse: collapse; background: #fff; border: 2px solid #111; font-size: 13px; }
            th, td { border: 1px solid #d0d0c8; padding: 8px 10px; text-align: left; font-variant-numeric: tabular-nums; }
            th { background: #111; color: #fff; font-weight: 600; text-transform: uppercase; font-size: 11px; letter-spacing: 0.05em; }
            td.num, th.num { text-align: right; }
            tr.row-fail { background: #fff5f5; }
            .issues { margin: 4px 0 0 0; padding-left: 18px; color: #a61e1e; font-size: 12px; }
            code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }
          </style>
          </head>
          <body>
          <div class="wrap">
            <header>
              <h1>#{HTML.escape(report.title)}</h1>
              <span class="pill #{status_cls}">#{status_txt} (#{report.passed_files}/#{report.total_files})</span>
            </header>
            <section class="grid">
              <div class="card"><div class="k">Total Size</div><div class="v">#{HTML.escape(Format.bytes(report.total_file_bytes))}</div></div>
              <div class="card"><div class="k">Est. VRAM</div><div class="v">#{HTML.escape(Format.bytes(report.total_vram_bytes))}</div></div>
              <div class="card"><div class="k">Triangles</div><div class="v">#{report.total_triangles}</div></div>
              <div class="card"><div class="k">Draw Calls</div><div class="v">#{report.total_draw_calls}</div></div>
              <div class="card"><div class="k">Errors / Warnings</div><div class="v">#{report.total_errors} / #{report.total_warnings}</div></div>
              <div class="card"><div class="k">Dup Waste</div><div class="v">#{HTML.escape(Format.bytes(dup_total))}</div></div>
            </section>
            <table>
              <thead>
                <tr><th>Asset</th><th class="num">Triangles</th><th class="num">DC</th><th class="num">File Size</th><th class="num">Est. VRAM</th><th>Status</th></tr>
              </thead>
              <tbody>
          HTML

        limit = top_n > 0 ? ::Math.min(top_n, report.assets.size) : report.assets.size
        report.assets.first(limit).each do |row|
          r_cls = row.passed? ? "" : " class=\"row-fail\""
          st = row.passed? ? "PASS" : "FAIL (#{row.error_count}E/#{row.warning_count}W)"
          io.puts "      <tr#{r_cls}>"
          io.print "        <td><code>#{HTML.escape(row.file)}</code>"
          unless row.issues.empty?
            io.puts "<ul class=\"issues\">"
            row.issues.each do |iss|
              io.puts "<li><b>#{HTML.escape(iss.code)}</b>: #{HTML.escape(iss.message)}</li>"
            end
            io.print "</ul>"
          end
          io.puts "</td>"
          io.puts "        <td class=\"num\">#{row.triangles}</td><td class=\"num\">#{row.draw_calls}</td><td class=\"num\">#{HTML.escape(Format.bytes(row.file_size))}</td><td class=\"num\">#{HTML.escape(Format.bytes(row.estimated_vram_bytes))}</td><td>#{HTML.escape(st)}</td>"
          io.puts "      </tr>"
        end

        io.puts <<-HTML
              </tbody>
            </table>
          </div>
          </body>
          </html>
          HTML
      end
    end

    private def self.render_sarif(report : AssetReport) : String
      rules_seen = Hash(String, String).new
      results = [] of JSON::Any

      report.assets.each do |row|
        uri = row.file.gsub('\\', '/')
        row.issues.each do |iss|
          rules_seen[iss.code] ||= iss.message
          lvl = case iss.severity.downcase
                when "error"   then "error"
                when "warning" then "warning"
                else                "note"
                end
          results << JSON::Any.new({
            "ruleId"    => JSON::Any.new(iss.code),
            "level"     => JSON::Any.new(lvl),
            "message"   => JSON::Any.new({"text" => JSON::Any.new("#{iss.path}: #{iss.message}")}),
            "locations" => JSON::Any.new([
              JSON::Any.new({
                "physicalLocation" => JSON::Any.new({
                  "artifactLocation" => JSON::Any.new({"uri" => JSON::Any.new(uri)}),
                }),
              }),
            ]),
          })
        end
      end

      rules = rules_seen.keys.sort!.map do |code|
        JSON::Any.new({
          "id"               => JSON::Any.new(code),
          "shortDescription" => JSON::Any.new({"text" => JSON::Any.new(code)}),
        })
      end

      sarif = {
        "$schema" => "https://raw.githubusercontent.com/oasis-tcs/sarif-spec/master/Schemata/sarif-schema-2.1.0.json",
        "version" => "2.1.0",
        "runs"    => [
          {
            "tool" => {
              "driver" => {
                "name"    => "facet",
                "version" => Facet::VERSION,
                "rules"   => rules,
              },
            },
            "results" => results,
          },
        ],
      }
      sarif.to_json
    end
  end
end
