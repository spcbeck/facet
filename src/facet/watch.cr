require "json"

module Facet
  # Debounced file-watching loop for automatic `check`, `optimize`, and `tex` execution on asset edits.
  module Watch
    struct WatchOptions
      getter action : String
      getter interval_ms : Int32
      getter debounce_ms : Int32?
      getter max_cycles : Int32?
      getter output_dir : String?
      getter config_path : String?
      getter cache_dir : String?
      getter? deep : Bool
      getter? check_textures : Bool
      getter jobs : Int32

      def initialize(
        @action : String = "check",
        @interval_ms : Int32 = 500,
        @debounce_ms : Int32? = nil,
        @max_cycles : Int32? = nil,
        @output_dir : String? = nil,
        @config_path : String? = nil,
        @cache_dir : String? = nil,
        @deep : Bool = false,
        @check_textures : Bool = false,
        @jobs : Int32 = Parallel.default_jobs,
      )
      end
    end

    struct WatchCycleReport
      include JSON::Serializable

      getter cycles : Int32
      getter files_processed : Int32
      getter failures : Int32
      getter? interrupted : Bool

      def initialize(@cycles : Int32, @files_processed : Int32, @failures : Int32, @interrupted : Bool = false)
      end
    end

    def self.run(
      paths : Array(String),
      options : WatchOptions = WatchOptions.new,
      stdout : IO = STDOUT,
      stderr : IO = STDERR,
      stop_channel : Channel(Nil)? = nil,
    ) : WatchCycleReport
      act = options.action.downcase
      unless {"check", "optimize", "tex"}.includes?(act)
        raise ValidationError.new("Unsupported watch --action '#{options.action}' (expected check, optimize, or tex)")
      end
      if options.interval_ms < 10
        raise ValidationError.new("Watch --interval must be >= 10 ms (got #{options.interval_ms})")
      end
      if db = options.debounce_ms
        raise ValidationError.new("Watch --debounce must be >= 0 ms (got #{db})") if db < 0
      end
      if mc = options.max_cycles
        raise ValidationError.new("Watch --max-cycles must be >= 1 (got #{mc})") if mc < 1
      end

      effective_debounce = options.debounce_ms || ::Math.min(options.interval_ms, 150)
      stop_ch = stop_channel || Channel(Nil).new
      prev_snapshot = snapshot_files(paths, act)
      pending = Hash(String, Time::Instant).new
      cycles = 0
      files_processed = 0
      failures = 0
      interrupted = false

      budget_cfg = (act == "check") ? options.config_path.try { |p| BudgetConfig.load(p) } : nil
      pipe_cfg = (act != "check") ? options.config_path.try { |p| PipelineConfig.load(p) } : nil

      stdout.puts "[watch] Monitoring #{paths.join(", ")} (action=#{act}, interval=#{options.interval_ms}ms, debounce=#{effective_debounce}ms, baseline=#{prev_snapshot.size} file(s))"
      stdout.flush

      Process.on_terminate { |_reason| stop_ch.close }

      begin
        loop do
          select
          when stop_ch.receive?
            interrupted = true
            break
          when timeout(options.interval_ms.milliseconds)
          end
          cycles += 1
          now = Time.instant

          cur_snapshot = snapshot_files(paths, act)
          cur_snapshot.each do |file, meta|
            old_meta = prev_snapshot[file]?
            if old_meta.nil? || old_meta != meta
              pending[file] = now
            end
          end
          prev_snapshot = cur_snapshot
          pending.reject! { |f, _| !cur_snapshot.has_key?(f) }

          changed = [] of String
          pending.each do |file, last_seen|
            if effective_debounce == 0 || (now - last_seen).total_milliseconds >= effective_debounce
              changed << file
            end
          end
          changed.each { |f| pending.delete(f) }

          unless changed.empty?
            changed.sort!
            files_processed += changed.size
            case act
            when "check"
              cli_set = Set(String).new
              cli_set << "deep" if options.deep?
              cli_set << "check_textures" if options.check_textures?
              base_cfg = Checker::CheckConfig.new(deep: options.deep?, check_textures: options.check_textures?)
              resolver : Proc(String, Checker::CheckConfig)? = if bc_chk = budget_cfg
                ->(f : String) { BudgetConfig.resolve_for(f, bc_chk, base_cfg, cli_set) }
              end
              batch = Batch.check(changed, base_cfg, config_resolver: resolver, jobs: options.jobs, cache_dir: options.cache_dir)
              batch.results.each do |res|
                if res.passed?
                  stdout.puts "[PASS] #{res.file}"
                else
                  failures += 1
                  stdout.puts "[FAIL] #{res.file} (#{res.error_count} error(s), #{res.warning_count} warning(s))"
                end
              end
            when "optimize"
              base_opt = Transforms::OptimizeOptions.new
              resolver_opt : Proc(String, Transforms::OptimizeOptions)? = if pc_opt = pipe_cfg
                ->(f : String) { PipelineConfig.resolve_optimize(f, pc_opt, base_opt, Set(String).new) }
              end
              begin
                rep = Transforms::Optimize.run_batch(
                  changed,
                  output_dir: options.output_dir,
                  options: base_opt,
                  config_resolver: resolver_opt,
                  jobs: options.jobs,
                  cache_dir: options.cache_dir
                )
                stdout.puts "[PASS] Optimized #{rep.total_files} changed asset(s) (#{rep.saved_percent}% saved)"
              rescue ex : Facet::Error
                failures += 1
                stderr.puts "[FAIL] optimize: #{ex.message}"
              end
            when "tex"
              base_tex = Transforms::TexOptions.new
              resolver_tex : Proc(String, Transforms::TexOptions)? = if pc_tex = pipe_cfg
                ->(f : String) { PipelineConfig.resolve_tex(f, pc_tex, base_tex, Set(String).new) }
              end
              begin
                rep = Transforms::Tex.run_batch(
                  changed,
                  output_dir: options.output_dir,
                  options: base_tex,
                  config_resolver: resolver_tex,
                  jobs: options.jobs,
                  cache_dir: options.cache_dir
                )
                stdout.puts "[PASS] Processed #{rep.total_files} changed texture(s)"
              rescue ex : Facet::Error
                failures += 1
                stderr.puts "[FAIL] tex: #{ex.message}"
              end
            end
            stdout.flush
          end

          if max_c = options.max_cycles
            break if cycles >= max_c
          end
        end
      ensure
        {% unless flag?(:win32) %}
          Signal::INT.reset
          Signal::TERM.reset
        {% end %}
      end

      if interrupted
        stdout.puts "[watch] Stopped on signal (cycles=#{cycles}, files=#{files_processed}, failures=#{failures})"
        stdout.flush
      end

      WatchCycleReport.new(cycles: cycles, files_processed: files_processed, failures: failures, interrupted: interrupted)
    end

    private def self.snapshot_files(paths : Array(String), action : String) : Hash(String, {Int128, Int64})
      files = action == "tex" ? Transforms::Tex.discover_textures(paths) : Batch.discover_assets(paths)
      snap = Hash(String, {Int128, Int64}).new(initial_capacity: files.size)
      files.each do |f|
        next unless File.file?(f)
        info = File.info(f)
        snap[f] = {info.modification_time.to_unix_ns, info.size.to_i64}
      rescue IO::Error
      end
      snap
    end
  end
end
