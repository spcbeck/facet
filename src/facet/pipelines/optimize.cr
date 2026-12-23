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
      getter simplify_skip_materials : Array(String)
      getter simplify_protect_prefixes : Array(String)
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
      getter normalize_preset : String?
      getter? nanite : Bool
      getter? quantize : Bool
      getter? compress : Bool
      getter? emit_lods : Bool
      getter lod_tiers : String?
      getter lod_error : Float64
      getter? lod_lock_border : Bool
      getter? lod_join : Bool
      getter lod_preserve_prefixes : Array(String)
      getter lod_preserve_globs : Array(String)
      getter lod_preserve_markers : Array(String)
      getter lod_preserve_materials : Array(String)
      getter? lod_merge_identical_anims : Bool
      getter lod_skip_materials : Array(String)
      getter lod_protect_prefixes : Array(String)
      getter lod_output_dir : String?
      getter lod_remesh_resolution : Int32?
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
        @simplify_skip_materials : Array(String) = [] of String,
        @simplify_protect_prefixes : Array(String) = [] of String,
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
        @normalize_preset : String? = nil,
        @nanite : Bool = false,
        @quantize : Bool = false,
        @compress : Bool = false,
        @emit_lods : Bool = false,
        @lod_tiers : String? = nil,
        @lod_error : Float64 = 0.01,
        @lod_lock_border : Bool = false,
        @lod_join : Bool = false,
        @lod_preserve_prefixes : Array(String) = [] of String,
        @lod_preserve_globs : Array(String) = [] of String,
        @lod_preserve_markers : Array(String) = [] of String,
        @lod_preserve_materials : Array(String) = [] of String,
        @lod_merge_identical_anims : Bool = false,
        @lod_skip_materials : Array(String) = [] of String,
        @lod_protect_prefixes : Array(String) = [] of String,
        @lod_output_dir : String? = nil,
        @lod_remesh_resolution : Int32? = nil,
        @jobs : Int32? = nil,
      )
      end

      def cache_signature : String
        {
          @dedup, @join, @join_keep_nodes, @join_keep_largest_name,
          @join_preserve_prefixes, @join_preserve_nodes, @join_preserve_globs,
          @join_preserve_markers, @join_preserve_materials, @join_merge_identical_anims,
          @weld, @weld_tolerance, @simplify_ratio, @simplify_error, @simplify_lock_border,
          @simplify_skip_materials, @simplify_protect_prefixes,
          @tangents, @reorder, @anim_resample, @anim_tolerance, @prune,
          @strip_default_extensions, @resize_max_size, @resize_format, @resize_quality,
          @resize_filter, @resize_pow2, @resize_lossless, @resize_lossless_data,
          @resize_ktx2_mode, @resize_color_max_size, @resize_normal_max_size,
          @resize_orm_max_size, @resize_emissive_max_size, @resize_renormalize_normals,
          @normalize, @normalize_center, @normalize_ground, @normalize_scale_to,
          @normalize_preset, @nanite,
          @quantize, @compress, @emit_lods, @lod_tiers, @lod_error, @lod_lock_border,
          @lod_join, @lod_preserve_prefixes, @lod_preserve_globs, @lod_preserve_markers,
          @lod_preserve_materials, @lod_merge_identical_anims, @lod_skip_materials,
          @lod_protect_prefixes, @lod_output_dir, @lod_remesh_resolution,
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
      @[JSON::Field(emit_null: false)]
      getter lod : LodReport? = nil
      getter? nanite : Bool = false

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
        @lod : LodReport? = nil,
        @nanite : Bool = false,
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
      getter lod_outputs_generated : Int32 = 0

      def initialize(
        @total_files : Int32,
        @input_bytes : Int64,
        @output_bytes : Int64,
        @saved_bytes : Int64,
        @saved_percent : Float64,
        @duration_ms : Float64,
        @reports : Array(OptimizeReport),
        @lod_outputs_generated : Int32 = 0,
      )
      end
    end

    module Optimize
      private record GeometryReports,
        dedup : DedupReport?,
        join : JoinReport?,
        weld : WeldReport?,
        simplify : SimplifyReport?,
        tangents : TangentsReport?,
        reorder : ReorderReport?,
        normalize : NormalizeReport?,
        anim : AnimReport?

      private def self.should_emit_lods?(input_path : String, options : OptimizeOptions) : Bool
        return false if options.nanite?
        return false if Lod.lod_tier_file?(input_path)
        return true if options.emit_lods?
        if spec = options.lod_tiers
          return !spec.strip.empty?
        end
        false
      end

      def self.run(
        input_path : String,
        output_path : String,
        options : OptimizeOptions = OptimizeOptions.new,
        cache_dir : String? = nil,
        jobs_override : Int32? = nil,
      ) : OptimizeReport
        will_emit_lods = should_emit_lods?(input_path, options)
        cache_key : String? = nil
        out_ext = File.extname(output_path).downcase
        if !will_emit_lods && (cdir = cache_dir)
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
                  prune: cached.prune,
                  lod: cached.lod
                )
              rescue JSON::Error
              end
            end
          end
        end

        doc = Document.load(input_path, strict: true)
        file_bytes = File.size(input_path).to_i64

        geom_reps = apply_geometry_and_scene(doc, options)
        lod_base_doc = will_emit_lods ? doc.deep_clone : nil
        resize_rep, prune_rep, quant_rep, comp_rep = apply_textures_and_finalize(doc, options, file_bytes, jobs_override: jobs_override)

        output_bytes = Packer.save_document(doc, output_path)
        saved_bytes = file_bytes - output_bytes
        saved_percent = file_bytes > 0 ? ((saved_bytes.to_f64 / file_bytes.to_f64) * 100.0).round(2) : 0.0

        lod_rep : LodReport? = nil
        if lod_doc = lod_base_doc
          tiers_spec = if spec = options.lod_tiers
                         spec.strip.empty? ? "0.5,0.25" : spec
                       else
                         "0.5,0.25"
                       end
          tiers = Lod.parse_tiers(tiers_spec)
          ext = File.extname(output_path)
          stem = File.basename(output_path, ext)
          lod_dir = options.lod_output_dir || File.dirname(output_path)
          skip_mats = options.lod_skip_materials.empty? ? options.simplify_skip_materials : options.lod_skip_materials
          prot_prefs = options.lod_protect_prefixes.empty? ? options.simplify_protect_prefixes : options.lod_protect_prefixes
          lod_opts = LodOptions.new(
            tiers: tiers,
            error: options.lod_error,
            lock_border: options.lod_lock_border?,
            weld: !options.weld?,
            join: options.lod_join?,
            preserve_prefixes: options.lod_preserve_prefixes.empty? ? options.join_preserve_prefixes : options.lod_preserve_prefixes,
            preserve_nodes: options.join_preserve_nodes,
            preserve_globs: options.lod_preserve_globs.empty? ? options.join_preserve_globs : options.lod_preserve_globs,
            preserve_markers: options.lod_preserve_markers.empty? ? options.join_preserve_markers : options.lod_preserve_markers,
            preserve_materials: options.lod_preserve_materials.empty? ? options.join_preserve_materials : options.lod_preserve_materials,
            merge_identical_anims: options.lod_merge_identical_anims?,
            texture_format: options.resize_format,
            texture_quality: options.resize_quality,
            texture_filter: options.resize_filter,
            pow2: options.resize_pow2?,
            lossless: options.resize_lossless?,
            lossless_data: options.resize_lossless_data?,
            ktx2_mode: options.resize_ktx2_mode,
            renormalize_normals: options.resize_renormalize_normals?,
            max_texture_size: options.resize_max_size,
            color_max_size: options.resize_color_max_size,
            normal_max_size: options.resize_normal_max_size,
            orm_max_size: options.resize_orm_max_size,
            emissive_max_size: options.resize_emissive_max_size,
            tangents: options.tangents?,
            quantize: options.quantize?,
            compress: options.compress?,
            skip_materials: skip_mats,
            protect_prefixes: prot_prefs,
            output_dir: lod_dir,
            jobs: options.jobs,
            remesh_resolution: options.lod_remesh_resolution
          )
          lod_rep = Lod.generate(lod_doc, stem, ext, lod_opts, input_label: output_path, input_bytes: output_bytes, jobs_override: jobs_override)
        end

        rep = OptimizeReport.new(
          input: input_path,
          output: output_path,
          input_bytes: file_bytes,
          output_bytes: output_bytes,
          saved_bytes: saved_bytes,
          saved_percent: saved_percent,
          dedup: geom_reps.dedup,
          join: geom_reps.join,
          weld: geom_reps.weld,
          simplify: geom_reps.simplify,
          tangents: geom_reps.tangents,
          reorder: geom_reps.reorder,
          anim: geom_reps.anim,
          resize: resize_rep,
          normalize: geom_reps.normalize,
          quantize: quant_rep,
          compress: comp_rep,
          prune: prune_rep,
          lod: lod_rep,
          nanite: options.nanite?
        )
        if !will_emit_lods && (cdir = cache_dir) && (ck = cache_key)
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
        geom_reps = apply_geometry_and_scene(doc, options)
        resize_rep, prune_rep, quant_rep, comp_rep = apply_textures_and_finalize(doc, options, bytes_before)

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
          dedup: geom_reps.dedup,
          join: geom_reps.join,
          weld: geom_reps.weld,
          simplify: geom_reps.simplify,
          tangents: geom_reps.tangents,
          reorder: geom_reps.reorder,
          anim: geom_reps.anim,
          resize: resize_rep,
          normalize: geom_reps.normalize,
          quantize: quant_rep,
          compress: comp_rep,
          prune: prune_rep,
          nanite: options.nanite?
        )
      end

      private def self.apply_geometry_and_scene(doc : Document, options : OptimizeOptions) : GeometryReports
        dedup_rep : DedupReport? = nil
        join_rep : JoinReport? = nil
        weld_rep : WeldReport? = nil
        simp_rep : SimplifyReport? = nil
        tan_rep : TangentsReport? = nil
        reorder_rep : ReorderReport? = nil
        norm_rep : NormalizeReport? = nil
        anim_rep : AnimReport? = nil

        if options.dedup?
          all_preserve_nodes = options.join_preserve_nodes + options.join_preserve_globs
          dedup_rep = Dedup.apply(
            doc,
            DedupOptions.new(
              preserve_materials: options.join_preserve_materials,
              preserve_nodes: all_preserve_nodes
            )
          )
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
              weld: !options.weld?,
              skip_materials: options.simplify_skip_materials,
              protect_prefixes: options.simplify_protect_prefixes
            )
          )
        end

        if options.tangents?
          tan_rep = Tangents.apply(doc)
        end

        if options.reorder? && options.simplify_ratio.nil?
          reorder_rep = Reorder.apply(doc)
        end

        if options.normalize? || options.normalize_ground? || !options.normalize_scale_to.nil? || !options.normalize_preset.nil?
          norm_rep = Normalize.apply(
            doc,
            NormalizeOptions.new(
              center: options.normalize_center?,
              ground: options.normalize_ground?,
              scale_to: options.normalize_scale_to,
              preset: options.normalize_preset
            )
          )
        end

        if options.anim_resample?
          anim_rep = Anim.apply(
            doc,
            AnimOptions.new(resample: true, tolerance: options.anim_tolerance)
          )
        end

        GeometryReports.new(
          dedup: dedup_rep,
          join: join_rep,
          weld: weld_rep,
          simplify: simp_rep,
          tangents: tan_rep,
          reorder: reorder_rep,
          normalize: norm_rep,
          anim: anim_rep
        )
      end

      private def self.apply_textures_and_finalize(
        doc : Document,
        options : OptimizeOptions,
        bytes_before : Int64,
        jobs_override : Int32? = nil,
      ) : {ResizeReport?, PruneReport?, QuantizeReport?, CompressReport?}
        resize_rep : ResizeReport? = nil
        prune_rep : PruneReport? = nil
        quant_rep : QuantizeReport? = nil
        comp_rep : CompressReport? = nil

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
              jobs: jobs_override || options.jobs
            )
          )
        end

        if options.prune?
          prune_rep = Prune.apply(
            doc,
            strip_default_extensions: options.strip_default_extensions?,
            preserve_materials: options.join_preserve_materials,
            preserve_nodes: options.join_preserve_nodes + options.join_preserve_globs
          )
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

        {resize_rep, prune_rep, quant_rep, comp_rep}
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
          dir_roots = input_paths.select { |p| File.directory?(p) }.map { |p| Path[p].expand.to_s.gsub('\\', '/').chomp('/') }
          files.each do |src|
            src_abs = Path[src].expand.to_s.gsub('\\', '/')
            matched_root = dir_roots.find do |r|
              prefix = "#{r}/"
              {% if flag?(:win32) %}
                src_abs.downcase.starts_with?(prefix.downcase)
              {% else %}
                src_abs.starts_with?(prefix)
              {% end %}
            end
            rel = matched_root ? src_abs[(matched_root.size + 1)..] : File.basename(src)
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

        worker_count = ::Math.max(1, ::Math.min(jobs, pairs.size))
        inner_jobs = worker_count > 1 ? 1 : nil
        reports = Parallel.map(pairs, jobs: jobs) do |pair|
          file_opts = config_resolver ? config_resolver.call(pair[0]) : options
          run(pair[0], pair[1], file_opts, cache_dir: cache_dir, jobs_override: inner_jobs)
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

        lod_outputs_generated = reports.sum { |r| r.lod.try(&.tiers.size) || 0 }

        BatchOptimizeReport.new(
          total_files: files.size,
          input_bytes: in_total,
          output_bytes: out_total,
          saved_bytes: saved,
          saved_percent: pct,
          duration_ms: duration_ms,
          reports: reports,
          lod_outputs_generated: lod_outputs_generated
        )
      end
    end
  end
end
