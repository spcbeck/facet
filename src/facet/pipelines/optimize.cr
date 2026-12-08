require "json"

module Facet
  module Transforms
    struct OptimizeOptions
      getter? dedup : Bool
      getter? join : Bool
      getter? join_keep_nodes : Bool
      getter? join_keep_largest_name : Bool
      getter join_preserve_prefixes : Array(String)
      getter join_preserve_nodes : Array(String)
      getter join_preserve_globs : Array(String)
      getter join_preserve_markers : Array(String)
      getter join_preserve_materials : Array(String)
      getter? join_merge_identical_anims : Bool
      getter? weld : Bool
      getter weld_tolerance : Float64
      getter simplify_ratio : Float64?
      getter simplify_error : Float64
      getter? simplify_lock_border : Bool
      getter? tangents : Bool
      getter? reorder : Bool
      getter? anim_resample : Bool
      getter anim_tolerance : Float64
      getter? prune : Bool
      getter? strip_default_extensions : Bool
      getter resize_max_size : Int32?
      getter resize_format : String?
      getter resize_quality : Int32
      getter resize_filter : String
      getter? resize_pow2 : Bool
      getter? resize_lossless : Bool
      getter? resize_lossless_data : Bool
      getter resize_ktx2_mode : String
      getter resize_color_max_size : Int32?
      getter resize_normal_max_size : Int32?
      getter resize_orm_max_size : Int32?
      getter resize_emissive_max_size : Int32?
      getter? resize_renormalize_normals : Bool
      getter? normalize : Bool
      getter? normalize_center : Bool
      getter? normalize_ground : Bool
      getter normalize_scale_to : Float64?
      getter? quantize : Bool
      getter? compress : Bool
      getter jobs : Int32?

      def initialize(
        @dedup : Bool = true,
        @join : Bool = false,
        @join_keep_nodes : Bool = false,
        @join_keep_largest_name : Bool = false,
        @join_preserve_prefixes : Array(String) = [] of String,
        @join_preserve_nodes : Array(String) = [] of String,
        @join_preserve_globs : Array(String) = [] of String,
        @join_preserve_markers : Array(String) = [] of String,
        @join_preserve_materials : Array(String) = [] of String,
        @join_merge_identical_anims : Bool = false,
        @weld : Bool = true,
        @weld_tolerance : Float64 = 1e-4,
        @simplify_ratio : Float64? = nil,
        @simplify_error : Float64 = 0.01,
        @simplify_lock_border : Bool = false,
        @tangents : Bool = false,
        @reorder : Bool = true,
        @anim_resample : Bool = false,
        @anim_tolerance : Float64 = 1e-4,
        @prune : Bool = true,
        @strip_default_extensions : Bool = false,
        @resize_max_size : Int32? = nil,
        @resize_format : String? = nil,
        @resize_quality : Int32 = 85,
        @resize_filter : String = "lanczos",
        @resize_pow2 : Bool = false,
        @resize_lossless : Bool = false,
        @resize_lossless_data : Bool = false,
        @resize_ktx2_mode : String = "auto",
        @resize_color_max_size : Int32? = nil,
        @resize_normal_max_size : Int32? = nil,
        @resize_orm_max_size : Int32? = nil,
        @resize_emissive_max_size : Int32? = nil,
        @resize_renormalize_normals : Bool = true,
        @normalize : Bool = false,
        @normalize_center : Bool = true,
        @normalize_ground : Bool = false,
        @normalize_scale_to : Float64? = nil,
        @quantize : Bool = false,
        @compress : Bool = false,
        @jobs : Int32? = nil,
      )
      end

      def cache_signature : String
        {
          @dedup, @join, @join_keep_nodes, @join_keep_largest_name,
          @join_preserve_prefixes, @join_preserve_nodes, @join_preserve_globs,
          @join_preserve_markers, @join_preserve_materials, @join_merge_identical_anims,
          @weld, @weld_tolerance, @simplify_ratio, @simplify_error, @simplify_lock_border,
          @tangents, @reorder, @anim_resample, @anim_tolerance, @prune,
          @strip_default_extensions, @resize_max_size, @resize_format, @resize_quality,
          @resize_filter, @resize_pow2, @resize_lossless, @resize_lossless_data,
          @resize_ktx2_mode, @resize_color_max_size, @resize_normal_max_size,
          @resize_orm_max_size, @resize_emissive_max_size, @resize_renormalize_normals,
          @normalize, @normalize_center, @normalize_ground, @normalize_scale_to,
          @quantize, @compress,
        }.to_s
      end
    end

    struct OptimizeReport
      include JSON::Serializable

      getter input : String
      getter output : String
      getter input_bytes : Int64
      getter output_bytes : Int64
      getter saved_bytes : Int64
      getter saved_percent : Float64
      getter dedup : DedupReport?
      getter join : JoinReport?
      getter weld : WeldReport?
      getter simplify : SimplifyReport?
      getter tangents : TangentsReport?
      getter reorder : ReorderReport?
      getter anim : AnimReport?
      getter resize : ResizeReport?
      getter normalize : NormalizeReport?
      getter quantize : QuantizeReport?
      getter compress : CompressReport?
      getter prune : PruneReport?

      def initialize(
        @input : String,
        @output : String,
        @input_bytes : Int64,
        @output_bytes : Int64,
        @saved_bytes : Int64,
        @saved_percent : Float64,
        @dedup : DedupReport? = nil,
        @join : JoinReport? = nil,
        @weld : WeldReport? = nil,
        @simplify : SimplifyReport? = nil,
        @tangents : TangentsReport? = nil,
        @reorder : ReorderReport? = nil,
        @anim : AnimReport? = nil,
        @resize : ResizeReport? = nil,
        @normalize : NormalizeReport? = nil,
        @quantize : QuantizeReport? = nil,
        @compress : CompressReport? = nil,
        @prune : PruneReport? = nil,
      )
      end
    end

    struct BatchOptimizeReport
      include JSON::Serializable

      getter total_files : Int32
      getter input_bytes : Int64
      getter output_bytes : Int64
      getter saved_bytes : Int64
      getter saved_percent : Float64
      getter duration_ms : Float64
      getter reports : Array(OptimizeReport)

      def initialize(
        @total_files : Int32,
        @input_bytes : Int64,
        @output_bytes : Int64,
        @saved_bytes : Int64,
        @saved_percent : Float64,
        @duration_ms : Float64,
        @reports : Array(OptimizeReport),
      )
      end
    end

    module Optimize
      def self.run(
        input_path : String,
        output_path : String,
        options : OptimizeOptions = OptimizeOptions.new,
        cache_dir : String? = nil,
      ) : OptimizeReport
        cache_key : String? = nil
        out_ext = File.extname(output_path).downcase
        if cdir = cache_dir
          if out_ext != ".gltf" && File.file?(input_path)
            sig = "#{options.cache_signature}|ext=#{out_ext}"
            k = Cache.build_key("optimize", input_path, sig)
            cache_key = k
            if meta_json = Cache.restore_artifact(cdir, k, output_path)
              begin
                cached = OptimizeReport.from_json(meta_json)
                return OptimizeReport.new(
                  input: input_path,
                  output: output_path,
                  input_bytes: cached.input_bytes,
                  output_bytes: cached.output_bytes,
                  saved_bytes: cached.saved_bytes,
                  saved_percent: cached.saved_percent,
                  dedup: cached.dedup,
                  join: cached.join,
                  weld: cached.weld,
                  simplify: cached.simplify,
                  tangents: cached.tangents,
                  reorder: cached.reorder,
                  anim: cached.anim,
                  resize: cached.resize,
                  normalize: cached.normalize,
                  quantize: cached.quantize,
                  compress: cached.compress,
                  prune: cached.prune
                )
              rescue JSON::Error
              end
            end
          end
        end

        doc = Document.load(input_path, strict: true)
        file_bytes = File.size(input_path).to_i64
        in_memory_rep = apply(doc, options, input_label: input_path, output_label: output_path, input_bytes: file_bytes)

        output_bytes = Packer.save_document(doc, output_path)
        saved_bytes = file_bytes - output_bytes
        saved_percent = file_bytes > 0 ? ((saved_bytes.to_f64 / file_bytes.to_f64) * 100.0).round(2) : 0.0

        rep = OptimizeReport.new(
          input: input_path,
          output: output_path,
          input_bytes: file_bytes,
          output_bytes: output_bytes,
          saved_bytes: saved_bytes,
          saved_percent: saved_percent,
          dedup: in_memory_rep.dedup,
          join: in_memory_rep.join,
          weld: in_memory_rep.weld,
          simplify: in_memory_rep.simplify,
          tangents: in_memory_rep.tangents,
          reorder: in_memory_rep.reorder,
          anim: in_memory_rep.anim,
          resize: in_memory_rep.resize,
          normalize: in_memory_rep.normalize,
          quantize: in_memory_rep.quantize,
          compress: in_memory_rep.compress,
          prune: in_memory_rep.prune
        )
        if (cdir = cache_dir) && (ck = cache_key)
          Cache.store_artifact(cdir, ck, output_path, rep.to_json)
        end
        rep
      end

      def self.apply(
        doc : Document,
        options : OptimizeOptions = OptimizeOptions.new,
        input_label : String = "",
        output_label : String = "",
        input_bytes : Int64? = nil,
      ) : OptimizeReport
        bytes_before = input_bytes || GraphRefs.document_payload_bytes(doc)

        dedup_rep : DedupReport? = nil
        join_rep : JoinReport? = nil
        weld_rep : WeldReport? = nil
        simp_rep : SimplifyReport? = nil
        tan_rep : TangentsReport? = nil
        reorder_rep : ReorderReport? = nil
        anim_rep : AnimReport? = nil
        resize_rep : ResizeReport? = nil
        norm_rep : NormalizeReport? = nil
        quant_rep : QuantizeReport? = nil
        comp_rep : CompressReport? = nil
        prune_rep : PruneReport? = nil

        if options.dedup?
          dedup_rep = Dedup.apply(doc)
        end

        if options.join?
          join_rep = Join.apply(
            doc,
            JoinOptions.new(
              keep_nodes: options.join_keep_nodes?,
              keep_largest_name: options.join_keep_largest_name?,
              preserve_prefixes: options.join_preserve_prefixes,
              preserve_nodes: options.join_preserve_nodes,
              preserve_globs: options.join_preserve_globs,
              preserve_markers: options.join_preserve_markers,
              preserve_materials: options.join_preserve_materials,
              merge_identical_anims: options.join_merge_identical_anims?
            )
          )
        end

        if options.weld?
          weld_rep = Weld.apply(doc, WeldOptions.new(tolerance: options.weld_tolerance))
        end

        if ratio = options.simplify_ratio
          simp_rep = Simplify.apply(
            doc,
            SimplifyOptions.new(
              ratio: ratio,
              error: options.simplify_error,
              lock_border: options.simplify_lock_border?,
              weld: !options.weld?
            )
          )
        end

        if options.tangents?
          tan_rep = Tangents.apply(doc)
        end

        if options.reorder? && options.simplify_ratio.nil?
          reorder_rep = Reorder.apply(doc)
        end

        need_resize = !options.resize_max_size.nil? ||
                      !options.resize_format.nil? ||
                      options.resize_pow2? ||
                      !options.resize_color_max_size.nil? ||
                      !options.resize_normal_max_size.nil? ||
                      !options.resize_orm_max_size.nil? ||
                      !options.resize_emissive_max_size.nil?
        if need_resize
          resize_rep = Resize.apply(
            doc,
            ResizeOptions.new(
              max_size: options.resize_max_size,
              format: options.resize_format,
              quality: options.resize_quality,
              filter: options.resize_filter,
              pow2: options.resize_pow2?,
              lossless: options.resize_lossless?,
              lossless_data: options.resize_lossless_data?,
              ktx2_mode: options.resize_ktx2_mode,
              renormalize_normals: options.resize_renormalize_normals?,
              color_max_size: options.resize_color_max_size,
              normal_max_size: options.resize_normal_max_size,
              orm_max_size: options.resize_orm_max_size,
              emissive_max_size: options.resize_emissive_max_size,
              jobs: options.jobs
            )
          )
        end

        if options.normalize? || options.normalize_ground? || !options.normalize_scale_to.nil?
          norm_rep = Normalize.apply(
            doc,
            NormalizeOptions.new(
              center: options.normalize_center?,
              ground: options.normalize_ground?,
              scale_to: options.normalize_scale_to
            )
          )
        end

        if options.anim_resample?
          anim_rep = Anim.apply(
            doc,
            AnimOptions.new(resample: true, tolerance: options.anim_tolerance)
          )
        end

        if options.prune?
          prune_rep = Prune.apply(doc, strip_default_extensions: options.strip_default_extensions?)
        elsif options.strip_default_extensions?
          ext_count = Prune.strip_default_extensions!(doc)
          prune_rep = PruneReport.new(
            nodes_removed: 0,
            meshes_removed: 0,
            materials_removed: 0,
            textures_removed: 0,
            images_removed: 0,
            samplers_removed: 0,
            accessors_removed: 0,
            buffer_views_removed: 0,
            animations_removed: 0,
            skins_removed: 0,
            cameras_removed: 0,
            bytes_before: bytes_before,
            bytes_after: GraphRefs.document_payload_bytes(doc),
            extensions_stripped: ext_count
          )
        end

        if options.compress?
          comp_rep = MeshoptCompress.apply(doc)
          quant_rep = comp_rep.quantize
        elsif options.quantize?
          quant_rep = Quantize.apply(doc)
        end

        after_bytes = GraphRefs.document_payload_bytes(doc)
        saved_bytes = bytes_before - after_bytes
        saved_percent = bytes_before > 0 ? ((saved_bytes.to_f64 / bytes_before.to_f64) * 100.0).round(2) : 0.0

        OptimizeReport.new(
          input: input_label,
          output: output_label,
          input_bytes: bytes_before,
          output_bytes: after_bytes,
          saved_bytes: saved_bytes,
          saved_percent: saved_percent,
          dedup: dedup_rep,
          join: join_rep,
          weld: weld_rep,
          simplify: simp_rep,
          tangents: tan_rep,
          reorder: reorder_rep,
          anim: anim_rep,
          resize: resize_rep,
          normalize: norm_rep,
          quantize: quant_rep,
          compress: comp_rep,
          prune: prune_rep
        )
      end

      def self.run_batch(
        input_dir : String,
        output_dir : String,
        options : OptimizeOptions = OptimizeOptions.new,
        jobs : Int32 = Parallel.default_jobs,
        cache_dir : String? = nil,
      ) : BatchOptimizeReport
        unless File.directory?(input_dir)
          raise IOError.new("Input path is not a directory: #{input_dir}")
        end
        run_batch([input_dir], output_dir: output_dir, options: options, jobs: jobs, cache_dir: cache_dir)
      end

      def self.run_batch(
        input_paths : Array(String),
        output_dir : String? = nil,
        options : OptimizeOptions = OptimizeOptions.new,
        config_resolver : Proc(String, OptimizeOptions)? = nil,
        exclude_filter : Proc(String, Bool)? = nil,
        jobs : Int32 = Parallel.default_jobs,
        cache_dir : String? = nil,
      ) : BatchOptimizeReport
        all_files = Batch.discover_assets(input_paths)
        files = if ex = exclude_filter
                  all_files.reject { |f| ex.call(f) }
                else
                  all_files
                end
        if files.empty?
          raise IOError.new("No .glb or .gltf files found in given path(s)")
        end

        t0 = Time.instant
        pairs = [] of {String, String}
        if dest_root = output_dir
          dir_roots = input_paths.select { |p| File.directory?(p) }.map { |p| Path[p].expand.to_s }
          files.each do |src|
            src_abs = Path[src].expand.to_s
            matched_root = dir_roots.find { |r| src_abs.starts_with?(r + File::SEPARATOR) }
            rel = matched_root ? Path[src_abs].relative_to(Path[matched_root]).to_s : File.basename(src)
            pairs << {src, File.join(dest_root, rel)}
          end
        else
          files.each { |src| pairs << {src, src} }
        end

        # Ensure output subdirectories exist before parallel workers start writing
        pairs.each do |_, dest|
          dir = File.dirname(dest)
          Dir.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
        end

        reports = Parallel.map(pairs, jobs: jobs) do |pair|
          file_opts = config_resolver ? config_resolver.call(pair[0]) : options
          run(pair[0], pair[1], file_opts, cache_dir: cache_dir)
        end

        in_total = 0_i64
        out_total = 0_i64
        reports.each do |rep|
          in_total += rep.input_bytes
          out_total += rep.output_bytes
        end

        saved = in_total - out_total
        pct = in_total > 0 ? ((saved.to_f64 / in_total.to_f64) * 100.0).round(2) : 0.0
        duration_ms = (Time.instant - t0).total_milliseconds.round(2)

        BatchOptimizeReport.new(
          total_files: files.size,
          input_bytes: in_total,
          output_bytes: out_total,
          saved_bytes: saved,
          saved_percent: pct,
          duration_ms: duration_ms,
          reports: reports
        )
      end
    end
  end
end
