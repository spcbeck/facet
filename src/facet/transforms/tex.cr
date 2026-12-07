require "file_utils"
require "json"

module Facet
  module Transforms
    struct TexOptions
      getter max_size : Int32?
      getter color_max_size : Int32?
      getter normal_max_size : Int32?
      getter orm_max_size : Int32?
      getter format : String?
      getter quality : Int32
      getter filter : String
      getter? pow2 : Bool
      getter? lossless : Bool
      getter? lossless_data : Bool
      getter ktx2_mode : String
      getter? renormalize_normals : Bool
      getter? in_place : Bool
      getter dilate : Int32
      getter? flip_normal_y : Bool
      getter? height_to_normal : Bool
      getter normal_strength : Float64
      getter swizzle : String?

      def initialize(
        @max_size : Int32? = nil,
        @color_max_size : Int32? = nil,
        @normal_max_size : Int32? = nil,
        @orm_max_size : Int32? = nil,
        @format : String? = nil,
        @quality : Int32 = 85,
        @filter : String = "lanczos",
        @pow2 : Bool = false,
        @lossless : Bool = false,
        @lossless_data : Bool = false,
        @ktx2_mode : String = "auto",
        @renormalize_normals : Bool = true,
        @in_place : Bool = false,
        @dilate : Int32 = 0,
        @flip_normal_y : Bool = false,
        @height_to_normal : Bool = false,
        @normal_strength : Float64 = 2.0,
        @swizzle : String? = nil,
      )
      end

      def has_pixel_ops? : Bool
        @dilate > 0 || @flip_normal_y || @height_to_normal || !@swizzle.nil?
      end

      def cache_signature : String
        {
          @max_size, @color_max_size, @normal_max_size, @orm_max_size, @format, @quality,
          @filter, @pow2, @lossless, @lossless_data, @ktx2_mode, @renormalize_normals,
          @dilate, @flip_normal_y, @height_to_normal, @normal_strength, @swizzle,
        }.to_s
      end
    end

    struct TexReport
      include JSON::Serializable

      getter input : String
      getter output : String
      getter role : String
      getter old_width : Int32?
      getter old_height : Int32?
      getter new_width : Int32?
      getter new_height : Int32?
      getter old_mime : String
      getter new_mime : String
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter? changed : Bool

      def initialize(
        @input : String,
        @output : String,
        @role : String,
        @old_width : Int32?,
        @old_height : Int32?,
        @new_width : Int32?,
        @new_height : Int32?,
        @old_mime : String,
        @new_mime : String,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @changed : Bool,
      )
      end
    end

    struct BatchTexReport
      include JSON::Serializable

      getter total_files : Int32
      getter files_changed : Int32
      getter input_bytes : Int64
      getter output_bytes : Int64
      getter saved_bytes : Int64
      getter saved_percent : Float64
      getter duration_ms : Float64
      getter reports : Array(TexReport)

      def initialize(
        @total_files : Int32,
        @files_changed : Int32,
        @input_bytes : Int64,
        @output_bytes : Int64,
        @saved_bytes : Int64,
        @saved_percent : Float64,
        @duration_ms : Float64,
        @reports : Array(TexReport),
      )
      end
    end

    module Tex
      RASTER_EXTS = {".png", ".jpg", ".jpeg", ".webp"}
      SKIP_DIRS   = Set{"node_modules", ".git", ".godot", ".shards"}
      ORM_REGEX   = /(?:^|_)orm(?:_|\.)/

      def self.classify_role(path : String) : Symbol
        bn = File.basename(path).downcase
        if bn.includes?("normal") || bn.includes?("_nrm")
          :normal
        elsif ORM_REGEX.matches?(bn)
          :orm
        else
          :color
        end
      end

      def self.discover_textures(paths : Array(String)) : Array(String)
        found = Set(String).new
        paths.each do |path|
          raise IOError.new("Path not found: #{path}") unless File.exists?(path)
          if File.directory?(path)
            walk_dir(path, found)
          elsif RASTER_EXTS.includes?(File.extname(path).downcase)
            found << path
          end
        end
        found.to_a.sort!
      end

      def self.run_file(
        input_path : String,
        output_path : String,
        options : TexOptions = TexOptions.new,
        cache_dir : String? = nil,
      ) : TexReport
        validate_options!(options)
        raise IOError.new("Input texture not found: #{input_path}") unless File.file?(input_path)

        dest_path = resolved_output_path(output_path, options.format)
        cache_key : String? = nil
        if cdir = cache_dir
          role_sig = classify_role(input_path).to_s
          sig = "#{options.cache_signature}|role=#{role_sig}|ext=#{File.extname(dest_path).downcase}"
          k = Cache.build_key("tex", input_path, sig)
          cache_key = k
          if meta_json = Cache.restore_artifact(cdir, k, dest_path)
            begin
              cached = TexReport.from_json(meta_json)
              if options.in_place? && File.expand_path(dest_path) != File.expand_path(input_path)
                File.delete?(input_path)
              end
              return TexReport.new(
                input: input_path,
                output: dest_path,
                role: cached.role,
                old_width: cached.old_width,
                old_height: cached.old_height,
                new_width: cached.new_width,
                new_height: cached.new_height,
                old_mime: cached.old_mime,
                new_mime: cached.new_mime,
                bytes_before: cached.bytes_before,
                bytes_after: cached.bytes_after,
                changed: cached.changed?
              )
            rescue
            end
          end
        end

        raw = File.open(input_path, "rb", &.getb_to_end)
        bytes_before = raw.size.to_i64
        fallback_mime = ImageInfo.mime_for_extension(File.extname(input_path))
        info = ImageInfo.inspect(raw, fallback_mime: fallback_mime)
        old_mime = info.mime_type
        role = classify_role(input_path)

        unless Resize.supported_raster_mime?(old_mime)
          raise ValidationError.new("Unsupported standalone texture MIME type '#{old_mime}' for #{input_path}")
        end

        old_w = info.width
        old_h = info.height
        unless old_w && old_h && old_w > 0 && old_h > 0
          raise ParseError.new("Unable to determine dimensions of image #{input_path}")
        end

        cap = effective_cap(role, options)
        new_w, new_h = Resize.target_dimensions(old_w, old_h, cap, options.pow2?)
        new_mime = Resize.target_mime(options.format, old_mime)
        dest_path = resolved_output_path(output_path, options.format)

        dir = File.dirname(dest_path)
        Dir.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)

        if new_w == old_w && new_h == old_h && new_mime == old_mime && !options.has_pixel_ops?
          File.write(dest_path, raw) unless File.expand_path(input_path) == File.expand_path(dest_path)
          rep = TexReport.new(
            input: input_path,
            output: dest_path,
            role: role.to_s,
            old_width: old_w,
            old_height: old_h,
            new_width: old_w,
            new_height: old_h,
            old_mime: old_mime,
            new_mime: old_mime,
            bytes_before: bytes_before,
            bytes_after: bytes_before,
            changed: false
          )
          if (cdir = cache_dir) && (ck = cache_key)
            Cache.store_artifact(cdir, ck, dest_path, rep.to_json)
          end
          return rep
        end

        src_raw = raw
        src_mime = old_mime
        if options.has_pixel_ops?
          img = NativeImage.decode_rgba(raw) || raise ParseError.new("Failed to decode raster image: #{input_path}")
          img = TexOps.height_to_normal(img, options.normal_strength) if options.height_to_normal?
          img = TexOps.flip_normal_y(img) if options.flip_normal_y?
          if sw = options.swizzle
            img = TexOps.swizzle(img, sw)
          end
          img = TexOps.dilate_rgba(img, options.dilate) if options.dilate > 0
          src_raw = NativeImage.encode_png(img)
          src_mime = "image/png"
        end

        is_normal = (role == :normal) || options.height_to_normal?
        is_data = is_normal || (role == :orm)
        use_lossless = options.lossless? || (options.lossless_data? && is_data)

        encoded = Resize.transform_image_bytes(
          raw: src_raw,
          old_mime: src_mime,
          new_mime: new_mime,
          old_w: old_w,
          old_h: old_h,
          new_w: new_w,
          new_h: new_h,
          filter: options.filter,
          quality: options.quality,
          lossless: use_lossless,
          is_data: is_data,
          ktx2_mode: options.ktx2_mode,
          is_normal: is_normal,
          renormalize_normals: options.renormalize_normals?
        )

        File.write(dest_path, encoded)
        if options.in_place? && File.expand_path(dest_path) != File.expand_path(input_path)
          File.delete?(input_path)
        end

        rep = TexReport.new(
          input: input_path,
          output: dest_path,
          role: role.to_s,
          old_width: old_w,
          old_height: old_h,
          new_width: new_w,
          new_height: new_h,
          old_mime: old_mime,
          new_mime: new_mime,
          bytes_before: bytes_before,
          bytes_after: encoded.size.to_i64,
          changed: true
        )
        if (cdir = cache_dir) && (ck = cache_key)
          Cache.store_artifact(cdir, ck, dest_path, rep.to_json)
        end
        rep
      end

      def self.run_batch(
        input_paths : Array(String),
        output_dir : String? = nil,
        options : TexOptions = TexOptions.new,
        jobs : Int32 = Parallel.default_jobs,
        cache_dir : String? = nil,
      ) : BatchTexReport
        run_batch(
          input_paths: input_paths,
          output_dir: output_dir,
          options: options,
          config_resolver: nil,
          exclude_filter: nil,
          jobs: jobs,
          cache_dir: cache_dir
        )
      end

      def self.run_batch(
        input_paths : Array(String),
        output_dir : String? = nil,
        options : TexOptions = TexOptions.new,
        config_resolver : Proc(String, TexOptions)? = nil,
        exclude_filter : Proc(String, Bool)? = nil,
        jobs : Int32 = Parallel.default_jobs,
        cache_dir : String? = nil,
      ) : BatchTexReport
        validate_options!(options) if config_resolver.nil?
        all_files = discover_textures(input_paths)
        files = if ex = exclude_filter
                  all_files.reject { |f| ex.call(f) }
                else
                  all_files
                end
        if files.empty?
          raise IOError.new("No supported raster image files found in given path(s)")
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

        pairs.each do |_, dest|
          d = File.dirname(dest)
          Dir.mkdir_p(d) unless d == "." || Dir.exists?(d)
        end

        reports = Parallel.map(pairs, jobs: jobs) do |pair|
          file_opts = config_resolver ? config_resolver.call(pair[0]) : options
          run_file(pair[0], pair[1], file_opts, cache_dir: cache_dir)
        end

        in_total = 0_i64
        out_total = 0_i64
        changed_count = 0
        reports.each do |rep|
          in_total += rep.bytes_before
          out_total += rep.bytes_after
          changed_count += 1 if rep.changed?
        end

        saved = in_total - out_total
        pct = in_total > 0 ? ((saved.to_f64 / in_total.to_f64) * 100.0).round(2) : 0.0
        duration_ms = (Time.instant - t0).total_milliseconds.round(2)

        BatchTexReport.new(
          total_files: files.size,
          files_changed: changed_count,
          input_bytes: in_total,
          output_bytes: out_total,
          saved_bytes: saved,
          saved_percent: pct,
          duration_ms: duration_ms,
          reports: reports
        )
      end

      private def self.effective_cap(role : Symbol, options : TexOptions) : Int32?
        slot = case role
               when :normal then options.normal_max_size
               when :orm    then options.orm_max_size
               else              options.color_max_size
               end
        if s = slot
          if g = options.max_size
            {s, g}.min
          else
            s
          end
        else
          options.max_size
        end
      end

      private def self.resolved_output_path(base_out : String, format : String?) : String
        return base_out unless fmt = format
        new_ext = case fmt.downcase
                  when "png"         then ".png"
                  when "jpeg", "jpg" then ".jpg"
                  when "webp"        then ".webp"
                  when "ktx2"        then ".ktx2"
                  else                    return base_out
                  end
        ext = File.extname(base_out)
        ext.empty? ? "#{base_out}#{new_ext}" : "#{base_out[0...base_out.size - ext.size]}#{new_ext}"
      end

      private def self.validate_options!(options : TexOptions) : Nil
        if fmt = options.format
          norm = fmt.downcase
          unless {"png", "jpeg", "jpg", "webp", "ktx2"}.includes?(norm)
            raise ValidationError.new("Unsupported image output format '#{fmt}' (expected png, jpeg, webp, or ktx2)")
          end
          if norm == "ktx2" && !BasisU.available? && Process.find_executable("toktx").nil?
            raise ValidationError.new("KTX2 encoding requires native BasisU support or 'toktx' (KTX-Software) on PATH")
          end
        end
        unless BasisU::VALID_MODES.includes?(options.ktx2_mode.downcase)
          raise ValidationError.new("Unsupported ktx2_mode '#{options.ktx2_mode}' (expected auto, uastc, or etc1s)")
        end
        unless {"lanczos", "bilinear", "bicubic", "nearest"}.includes?(options.filter.downcase)
          raise ValidationError.new("Unsupported resize filter '#{options.filter}' (expected lanczos, bilinear, bicubic, or nearest)")
        end
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end
        if options.dilate < 0
          raise ValidationError.new("--dilate must be >= 0 (got #{options.dilate})")
        end
        if options.normal_strength <= 0.0 || !options.normal_strength.finite?
          raise ValidationError.new("--normal-strength must be positive (got #{options.normal_strength})")
        end
        if sw = options.swizzle
          TexOps.validate_swizzle!(sw)
        end
      end

      private def self.walk_dir(dir : String, found : Set(String)) : Nil
        Dir.each_child(dir) do |entry|
          next if entry.starts_with?('.') || SKIP_DIRS.includes?(entry)
          full = File.join(dir, entry)
          if File.directory?(full)
            walk_dir(full, found)
          elsif RASTER_EXTS.includes?(File.extname(entry).downcase)
            found << full
          end
        end
      end
    end
  end
end
