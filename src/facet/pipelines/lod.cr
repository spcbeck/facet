require "file_utils"
require "json"

module Facet
  module Transforms
    struct LodTierSpec
      getter ratio : Float64
      getter max_texture_size : Int32?
      getter suffix : String?

      def initialize(
        @ratio : Float64,
        @max_texture_size : Int32? = nil,
        @suffix : String? = nil,
      )
      end
    end

    struct LodOptions
      getter tiers : Array(LodTierSpec)
      getter error : Float64
      getter? lock_border : Bool
      getter? weld : Bool
      getter? join : Bool
      getter preserve_prefixes : Array(String)
      getter preserve_nodes : Array(String)
      getter preserve_globs : Array(String)
      getter preserve_markers : Array(String)
      getter preserve_materials : Array(String)
      getter? merge_identical_anims : Bool
      getter texture_format : String?
      getter texture_quality : Int32
      getter texture_filter : String
      getter? pow2 : Bool
      getter? lossless : Bool
      getter? lossless_data : Bool
      getter ktx2_mode : String
      getter? renormalize_normals : Bool
      getter max_texture_size : Int32?
      getter color_max_size : Int32?
      getter normal_max_size : Int32?
      getter orm_max_size : Int32?
      getter emissive_max_size : Int32?
      getter? tangents : Bool
      getter? quantize : Bool
      getter? compress : Bool
      getter skip_materials : Array(String)
      getter protect_prefixes : Array(String)
      getter output_dir : String?
      getter jobs : Int32?
      getter remesh_resolution : Int32?

      def initialize(
        @tiers : Array(LodTierSpec) = [LodTierSpec.new(0.5), LodTierSpec.new(0.25)],
        @error : Float64 = 0.01,
        @lock_border : Bool = false,
        @weld : Bool = true,
        @join : Bool = false,
        @preserve_prefixes : Array(String) = [] of String,
        @preserve_nodes : Array(String) = [] of String,
        @preserve_globs : Array(String) = [] of String,
        @preserve_markers : Array(String) = [] of String,
        @preserve_materials : Array(String) = [] of String,
        @merge_identical_anims : Bool = false,
        @texture_format : String? = nil,
        @texture_quality : Int32 = 85,
        @texture_filter : String = "bilinear",
        @pow2 : Bool = false,
        @lossless : Bool = false,
        @lossless_data : Bool = false,
        @ktx2_mode : String = "auto",
        @renormalize_normals : Bool = true,
        @max_texture_size : Int32? = nil,
        @color_max_size : Int32? = nil,
        @normal_max_size : Int32? = nil,
        @orm_max_size : Int32? = nil,
        @emissive_max_size : Int32? = nil,
        @tangents : Bool = false,
        @quantize : Bool = false,
        @compress : Bool = false,
        @skip_materials : Array(String) = [] of String,
        @protect_prefixes : Array(String) = [] of String,
        @output_dir : String? = nil,
        @jobs : Int32? = nil,
        @remesh_resolution : Int32? = nil,
      )
      end
    end

    struct LodTierResult
      include JSON::Serializable

      getter tier : Int32
      getter ratio : Float64
      getter max_texture_size : Int32?
      getter output : String
      getter triangles_before : Int64
      getter triangles_after : Int64
      getter draw_calls_before : Int32
      getter draw_calls_after : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter max_error : Float64

      def initialize(
        @tier : Int32,
        @ratio : Float64,
        @max_texture_size : Int32?,
        @output : String,
        @triangles_before : Int64,
        @triangles_after : Int64,
        @draw_calls_before : Int32,
        @draw_calls_after : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @max_error : Float64,
      )
      end
    end

    struct LodReport
      include JSON::Serializable

      getter input : String
      getter input_bytes : Int64
      getter input_triangles : Int64
      getter tiers : Array(LodTierResult)

      def initialize(
        @input : String,
        @input_bytes : Int64,
        @input_triangles : Int64,
        @tiers : Array(LodTierResult),
      )
      end
    end

    struct BatchLodReport
      include JSON::Serializable

      getter total_files : Int32
      getter skipped_files : Int32
      getter outputs_generated : Int32
      getter duration_ms : Float64
      getter reports : Array(LodReport)

      def initialize(
        @total_files : Int32,
        @skipped_files : Int32,
        @outputs_generated : Int32,
        @duration_ms : Float64,
        @reports : Array(LodReport),
      )
      end
    end

    module Lod
      def self.parse_tiers(spec : String) : Array(LodTierSpec)
        trimmed = spec.strip
        if trimmed.empty?
          raise ValidationError.new("LOD tier specification cannot be empty (e.g. '0.5,0.25' or '0.5@1024,0.2@512')")
        end

        tiers = [] of LodTierSpec
        trimmed.split(',').each do |raw_entry|
          entry = raw_entry.strip
          raise ValidationError.new("Empty LOD tier entry in '#{spec}'") if entry.empty?

          parts = entry.split('@', 2)
          ratio = parts[0].strip.to_f64?
          unless ratio && ratio.finite? && ratio > 0.0 && ratio <= 1.0
            raise ValidationError.new("Invalid LOD ratio '#{parts[0]}' (expected float in (0, 1])")
          end

          max_tex : Int32? = nil
          if parts.size == 2
            px = parts[1].strip.to_i32?
            unless px && px > 0
              raise ValidationError.new("Invalid LOD texture cap '#{parts[1]}' in '#{entry}' (expected positive integer)")
            end
            max_tex = px
          end

          tiers << LodTierSpec.new(ratio: ratio, max_texture_size: max_tex)
        end
        tiers
      end

      def self.generate(
        input_path : String,
        options : LodOptions = LodOptions.new,
        jobs_override : Int32? = nil,
      ) : LodReport
        src_doc = Document.load(input_path, strict: true)
        input_bytes = File.size(input_path).to_i64
        ext = File.extname(input_path)
        stem = File.basename(input_path, ext)
        default_dir = File.dirname(input_path)
        effective_opts = if options.output_dir
                           options
                         else
                           LodOptions.new(
                             tiers: options.tiers,
                             error: options.error,
                             lock_border: options.lock_border?,
                             weld: options.weld?,
                             join: options.join?,
                             preserve_prefixes: options.preserve_prefixes,
                             preserve_nodes: options.preserve_nodes,
                             preserve_globs: options.preserve_globs,
                             preserve_markers: options.preserve_markers,
                             preserve_materials: options.preserve_materials,
                             merge_identical_anims: options.merge_identical_anims?,
                             texture_format: options.texture_format,
                             texture_quality: options.texture_quality,
                             texture_filter: options.texture_filter,
                             pow2: options.pow2?,
                             lossless: options.lossless?,
                             lossless_data: options.lossless_data?,
                             ktx2_mode: options.ktx2_mode,
                             renormalize_normals: options.renormalize_normals?,
                             max_texture_size: options.max_texture_size,
                             color_max_size: options.color_max_size,
                             normal_max_size: options.normal_max_size,
                             orm_max_size: options.orm_max_size,
                             emissive_max_size: options.emissive_max_size,
                             tangents: options.tangents?,
                             quantize: options.quantize?,
                             compress: options.compress?,
                             skip_materials: options.skip_materials,
                             protect_prefixes: options.protect_prefixes,
                             output_dir: default_dir,
                             jobs: options.jobs,
                             remesh_resolution: options.remesh_resolution
                           )
                         end
        generate(src_doc, stem, ext, effective_opts, input_label: input_path, input_bytes: input_bytes, jobs_override: jobs_override)
      end

      def self.generate(
        src_doc : Document,
        stem : String,
        ext : String,
        options : LodOptions = LodOptions.new,
        input_label : String? = nil,
        input_bytes : Int64? = nil,
        jobs_override : Int32? = nil,
      ) : LodReport
        if options.tiers.empty?
          raise ValidationError.new("At least one LOD tier must be specified")
        end
        if options.error < 0.0 || !options.error.finite?
          raise ValidationError.new("LOD error tolerance must be >= 0.0 (got #{options.error})")
        end
        if r_res = options.remesh_resolution
          if r_res < 4 || r_res > 256
            raise ValidationError.new("LOD remesh_resolution must be in 4..256 (got #{r_res})")
          end
        end
        options.tiers.each_with_index do |tier_spec, idx|
          unless tier_spec.ratio.finite? && tier_spec.ratio > 0.0 && tier_spec.ratio <= 1.0
            raise ValidationError.new("Invalid ratio #{tier_spec.ratio} for LOD tier #{idx + 1} (expected in (0, 1])")
          end
          if max_px = tier_spec.max_texture_size
            raise ValidationError.new("Invalid max_texture_size #{max_px} for LOD tier #{idx + 1}") if max_px <= 0
          end
        end

        resolved_input_bytes = input_bytes || GraphRefs.document_payload_bytes(src_doc)
        src_insp = DocumentMetrics.summarize(src_doc)
        input_triangles = src_insp.triangles
        input_draw_calls = src_insp.draw_calls

        dest_dir = options.output_dir || (src_doc.base_dir || ".")
        FileUtils.mkdir_p(dest_dir) unless Dir.exists?(dest_dir)

        tier_results = [] of LodTierResult

        options.tiers.each_with_index do |spec, idx|
          tier_num = idx + 1
          doc = src_doc.deep_clone

          if options.join?
            Join.apply(
              doc,
              JoinOptions.new(
                preserve_prefixes: (options.preserve_prefixes + options.protect_prefixes + UE5::PRESERVED_PREFIXES).uniq,
                preserve_nodes: options.preserve_nodes,
                preserve_globs: options.preserve_globs,
                preserve_markers: options.preserve_markers,
                preserve_materials: (options.preserve_materials + options.skip_materials).uniq,
                merge_identical_anims: options.merge_identical_anims?
              )
            )
          end

          protected_prefs = (options.protect_prefixes + UE5::PRESERVED_PREFIXES).uniq
          if r_res = options.remesh_resolution
            Remesh.apply(
              doc,
              RemeshOptions.new(
                resolution: r_res,
                skip_materials: options.skip_materials,
                protect_prefixes: protected_prefs
              )
            )
          end

          simp = Simplify.apply(
            doc,
            SimplifyOptions.new(
              ratio: spec.ratio,
              error: options.error,
              lock_border: options.lock_border?,
              weld: options.weld?,
              skip_materials: options.skip_materials,
              protect_prefixes: protected_prefs
            )
          )

          if options.tangents?
            Tangents.apply(doc, Transforms::TangentsOptions.new(overwrite: true))
          end

          tier_max_tex = if spec_cap = spec.max_texture_size
                           (def_cap = options.max_texture_size) ? {spec_cap, def_cap}.min : spec_cap
                         else
                           options.max_texture_size
                         end

          need_resize = !tier_max_tex.nil? ||
                        !options.texture_format.nil? ||
                        options.pow2? ||
                        !options.color_max_size.nil? ||
                        !options.normal_max_size.nil? ||
                        !options.orm_max_size.nil? ||
                        !options.emissive_max_size.nil?
          if need_resize
            Resize.apply(
              doc,
              ResizeOptions.new(
                max_size: tier_max_tex,
                format: options.texture_format,
                quality: options.texture_quality,
                filter: options.texture_filter,
                pow2: options.pow2?,
                lossless: options.lossless?,
                lossless_data: options.lossless_data?,
                ktx2_mode: options.ktx2_mode,
                renormalize_normals: options.renormalize_normals?,
                color_max_size: options.color_max_size,
                normal_max_size: options.normal_max_size,
                orm_max_size: options.orm_max_size,
                emissive_max_size: options.emissive_max_size,
                jobs: jobs_override || options.jobs
              )
            )
          end

          if options.compress?
            MeshoptCompress.apply(doc)
          elsif options.quantize?
            Quantize.apply(doc)
          else
            Prune.apply(doc)
          end

          suffix = spec.suffix || "_lod#{tier_num}"
          out_path = File.join(dest_dir, "#{stem}#{suffix}#{ext}")
          out_bytes = Packer.save_document(doc, out_path)
          after_insp = DocumentMetrics.summarize(doc)

          tier_results << LodTierResult.new(
            tier: tier_num,
            ratio: spec.ratio,
            max_texture_size: tier_max_tex,
            output: out_path,
            triangles_before: input_triangles,
            triangles_after: after_insp.triangles,
            draw_calls_before: input_draw_calls,
            draw_calls_after: after_insp.draw_calls,
            bytes_before: resolved_input_bytes,
            bytes_after: out_bytes,
            max_error: simp.max_error
          )
        end

        LodReport.new(
          input: input_label || src_doc.source_path || "#{stem}#{ext}",
          input_bytes: resolved_input_bytes,
          input_triangles: input_triangles,
          tiers: tier_results
        )
      end

      def self.lod_tier_file?(path : String) : Bool
        low = File.basename(path).downcase
        /\A.+_lod[0-9]+\.(glb|gltf)\z/.matches?(low)
      end

      def self.generate_batch(
        input_paths : Array(String),
        options : LodOptions = LodOptions.new,
        config_resolver : Proc(String, LodOptions?)? = nil,
        exclude_filter : Proc(String, Bool)? = nil,
        jobs : Int32 = Parallel.default_jobs,
      ) : BatchLodReport
        files = Batch.discover_assets(input_paths)
        if files.empty?
          raise IOError.new("No .glb or .gltf files found in given path(s)")
        end

        t0 = Time.instant
        skipped = 0
        work = [] of {String, LodOptions}

        files.each do |file|
          if lod_tier_file?(file) || (exclude_filter && exclude_filter.call(file))
            skipped += 1
            next
          end
          resolved = config_resolver ? config_resolver.call(file) : options
          if resolved.nil?
            skipped += 1
            next
          end
          work << {file, resolved}
        end

        reports = if work.empty?
                    [] of LodReport
                  else
                    worker_count = ::Math.max(1, ::Math.min(jobs, work.size))
                    inner_jobs = worker_count > 1 ? 1 : nil
                    Parallel.map(work, jobs: jobs) do |item|
                      generate(item[0], item[1], jobs_override: inner_jobs)
                    end
                  end

        outputs_generated = reports.sum(&.tiers.size)
        duration_ms = (Time.instant - t0).total_milliseconds.round(2)

        BatchLodReport.new(
          total_files: work.size,
          skipped_files: skipped,
          outputs_generated: outputs_generated,
          duration_ms: duration_ms,
          reports: reports
        )
      end
    end
  end
end
