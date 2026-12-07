require "json"

module Facet
  module Batch
    SKIP_DIRS = Set{"node_modules", ".git", ".godot", ".shards"}

    struct BatchCheckResult
      include JSON::Serializable

      getter total_files : Int32
      getter passed_files : Int32
      getter failed_files : Int32
      getter total_errors : Int32
      getter total_warnings : Int32
      getter? passed : Bool
      getter duration_ms : Float64
      getter results : Array(Checker::CheckResult)

      def initialize(
        @total_files : Int32,
        @passed_files : Int32,
        @failed_files : Int32,
        @total_errors : Int32,
        @total_warnings : Int32,
        @passed : Bool,
        @duration_ms : Float64,
        @results : Array(Checker::CheckResult),
      )
      end
    end

    struct BatchInspectResult
      include JSON::Serializable

      getter total_files : Int32
      getter duration_ms : Float64
      getter reports : Array(Inspector::Report)

      def initialize(
        @total_files : Int32,
        @duration_ms : Float64,
        @reports : Array(Inspector::Report),
      )
      end
    end

    def self.discover_assets(paths : Array(String)) : Array(String)
      found = Set(String).new
      paths.each do |path|
        unless File.exists?(path)
          raise IOError.new("Path not found: #{path}")
        end

        if File.directory?(path)
          walk_dir(path, found)
        else
          found << path
        end
      end
      found.to_a.sort!
    end

    def self.check(
      paths : Array(String),
      config : Checker::CheckConfig = Checker::CheckConfig.new,
      config_resolver : Proc(String, Checker::CheckConfig)? = nil,
      jobs : Int32 = Parallel.default_jobs,
      cache_dir : String? = nil,
    ) : BatchCheckResult
      files = discover_assets(paths)
      t0 = Time.instant

      results = Parallel.map(files, jobs: jobs) do |file|
        file_cfg = config_resolver ? config_resolver.call(file) : config
        begin
          if cdir = cache_dir
            key = Cache.build_key("check", file, file_cfg.cache_signature)
            if cached_json = Cache.get_json(cdir, key)
              begin
                cached_res = Checker::CheckResult.from_json(cached_json)
                if cached_res.file == file
                  next cached_res
                else
                  next Checker::CheckResult.new(
                    file: file,
                    passed: cached_res.passed?,
                    error_count: cached_res.error_count,
                    warning_count: cached_res.warning_count,
                    issues: cached_res.issues
                  )
                end
              rescue
              end
            end
            res = Checker.check(file, file_cfg)
            Cache.put_json(cdir, key, res.to_json)
            res
          else
            Checker.check(file, file_cfg)
          end
        rescue ex : Facet::Error
          Checker::CheckResult.new(
            file: file,
            passed: false,
            error_count: 1,
            warning_count: 0,
            issues: [Checker::Issue.new("error", "LOAD_ERROR", "file", ex.message || "Failed to load asset")]
          )
        end
      end

      passed_files = 0
      failed_files = 0
      total_errors = 0
      total_warnings = 0

      results.each do |res|
        if res.passed?
          passed_files += 1
        else
          failed_files += 1
        end
        total_errors += res.error_count
        total_warnings += res.warning_count
      end

      duration_ms = (Time.instant - t0).total_milliseconds.round(2)
      BatchCheckResult.new(
        total_files: files.size,
        passed_files: passed_files,
        failed_files: failed_files,
        total_errors: total_errors,
        total_warnings: total_warnings,
        passed: failed_files == 0 && files.size > 0,
        duration_ms: duration_ms,
        results: results
      )
    end

    def self.inspect(
      paths : Array(String),
      jobs : Int32 = Parallel.default_jobs,
      animations_only : Bool = false,
      mesh_metrics : Bool = false,
    ) : BatchInspectResult
      files = discover_assets(paths)
      t0 = Time.instant

      reports = Parallel.map(files, jobs: jobs) do |file|
        if animations_only
          Inspector.inspect_animations_fast(file)
        else
          doc = Document.load(file, strict: true)
          Inspector.inspect(doc, mesh_metrics: mesh_metrics)
        end
      end

      duration_ms = (Time.instant - t0).total_milliseconds.round(2)
      BatchInspectResult.new(
        total_files: files.size,
        duration_ms: duration_ms,
        reports: reports
      )
    end

    private def self.walk_dir(dir : String, found : Set(String)) : Nil
      Dir.each_child(dir) do |entry|
        next if SKIP_DIRS.includes?(entry)
        full = File.join(dir, entry)
        if File.directory?(full)
          next if File.symlink?(full)
          walk_dir(full, found)
        else
          ext = File.extname(entry).downcase
          if ext == ".glb" || ext == ".gltf"
            found << full
          end
        end
      end
    end
  end
end
