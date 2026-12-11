require "json"

module Facet
  module Transforms
    struct ResizeOptions
      getter max_size : Int32?
      getter format : String?
      getter quality : Int32
      getter filter : String
      getter? pow2 : Bool
      getter? lossless : Bool
      getter? lossless_data : Bool
      getter ktx2_mode : String
      getter? renormalize_normals : Bool
      getter color_max_size : Int32?
      getter normal_max_size : Int32?
      getter orm_max_size : Int32?
      getter emissive_max_size : Int32?
      getter jobs : Int32?

      def initialize(
        @max_size : Int32? = nil,
        @format : String? = nil,
        @quality : Int32 = 85,
        @filter : String = "lanczos",
        @pow2 : Bool = false,
        @lossless : Bool = false,
        @lossless_data : Bool = false,
        @ktx2_mode : String = "auto",
        @renormalize_normals : Bool = true,
        @color_max_size : Int32? = nil,
        @normal_max_size : Int32? = nil,
        @orm_max_size : Int32? = nil,
        @emissive_max_size : Int32? = nil,
        @jobs : Int32? = nil,
      )
      end
    end

    struct ResizedImageInfo
      include JSON::Serializable

      getter index : Int32
      getter name : String?
      getter old_width : Int32?
      getter old_height : Int32?
      getter new_width : Int32?
      getter new_height : Int32?
      getter old_mime : String
      getter new_mime : String
      getter old_bytes : Int64
      getter new_bytes : Int64
      getter? changed : Bool

      def initialize(
        @index : Int32,
        @name : String?,
        @old_width : Int32?,
        @old_height : Int32?,
        @new_width : Int32?,
        @new_height : Int32?,
        @old_mime : String,
        @new_mime : String,
        @old_bytes : Int64,
        @new_bytes : Int64,
        @changed : Bool,
      )
      end
    end

    struct ResizeReport
      include JSON::Serializable

      getter images_processed : Int32
      getter images_resized : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter images : Array(ResizedImageInfo)

      def initialize(
        @images_processed : Int32,
        @images_resized : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @images : Array(ResizedImageInfo),
      )
      end
    end

    module Resize
      private record ImageTask,
        idx : Int32,
        name : String?,
        raw : Bytes,
        old_mime : String,
        new_mime : String,
        old_w : Int32,
        old_h : Int32,
        new_w : Int32,
        new_h : Int32,
        old_bytes : Int64,
        use_lossless : Bool,
        is_data_tex : Bool,
        is_normal_tex : Bool,
        is_emissive_tex : Bool

      def self.apply(doc : Document, options : ResizeOptions = ResizeOptions.new) : ResizeReport
        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)

        images = root.images
        if images.nil? || images.empty?
          return ResizeReport.new(0, 0, bytes_before, bytes_before, [] of ResizedImageInfo)
        end

        validate_options!(options)

        views = root.buffer_views ||= [] of Schema::BufferView
        new_buffers = doc.buffers.dup
        results_by_idx = Array(ResizedImageInfo?).new(images.size, nil)
        tasks = [] of ImageTask
        resized_count = 0
        slot_roles = image_slot_roles(root)
        converted_image_mimes = Hash(Int32, String).new

        # 1. Metadata scan (sequential)
        images.each_with_index do |img, idx|
          raw = doc.image_bytes(idx)
          unless raw
            results_by_idx[idx] = ResizedImageInfo.new(idx, img.name, nil, nil, nil, nil, img.mime_type || "application/octet-stream", img.mime_type || "application/octet-stream", 0_i64, 0_i64, false)
            next
          end

          fallback_mime = img.mime_type || img.uri.try { |uri| ImageInfo.mime_for_extension(File.extname(uri)) }
          info = ImageInfo.inspect(raw, fallback_mime: fallback_mime)
          old_mime = info.mime_type

          unless supported_raster_mime?(old_mime)
            results_by_idx[idx] = ResizedImageInfo.new(idx, img.name, info.width, info.height, info.width, info.height, old_mime, old_mime, info.byte_size, info.byte_size, false)
            next
          end

          old_w = info.width
          old_h = info.height
          unless old_w && old_h && old_w > 0 && old_h > 0
            results_by_idx[idx] = ResizedImageInfo.new(idx, img.name, old_w, old_h, old_w, old_h, old_mime, old_mime, info.byte_size, info.byte_size, false)
            next
          end

          cap = effective_max_size(idx, slot_roles, options)
          new_w, new_h = target_dimensions(old_w, old_h, cap, options.pow2?)
          new_mime = target_mime(options.format, old_mime)

          if new_w == old_w && new_h == old_h && new_mime == old_mime
            results_by_idx[idx] = ResizedImageInfo.new(idx, img.name, old_w, old_h, old_w, old_h, old_mime, old_mime, info.byte_size, info.byte_size, false)
            next
          end

          roles = slot_roles[idx]?
          is_normal_tex = !roles.nil? && roles.includes?(:normal)
          is_data_tex = !roles.nil? && (roles.includes?(:normal) || roles.includes?(:orm))
          is_emissive_tex = !roles.nil? && roles.includes?(:emissive) && !roles.includes?(:color) && !roles.includes?(:normal) && !roles.includes?(:orm)
          use_lossless = options.lossless? || (options.lossless_data? && is_data_tex)

          tasks << ImageTask.new(
            idx: idx,
            name: img.name,
            raw: raw,
            old_mime: old_mime,
            new_mime: new_mime,
            old_w: old_w,
            old_h: old_h,
            new_w: new_w,
            new_h: new_h,
            old_bytes: info.byte_size,
            use_lossless: use_lossless,
            is_data_tex: is_data_tex,
            is_normal_tex: is_normal_tex,
            is_emissive_tex: is_emissive_tex
          )
        end

        # 2. Decode / resize / encode across worker pool (guarded against nested pools)
        effective_jobs = options.jobs || Parallel.default_jobs
        ktx2_threads = effective_jobs <= 1 ? 1 : (tasks.size > 1 ? 1 : {effective_jobs, 4}.min)
        encoded_list = Parallel.map(tasks, jobs: effective_jobs) do |task|
          transform_image_bytes(
            raw: task.raw,
            old_mime: task.old_mime,
            new_mime: task.new_mime,
            old_w: task.old_w,
            old_h: task.old_h,
            new_w: task.new_w,
            new_h: task.new_h,
            filter: options.filter,
            quality: options.quality,
            lossless: task.use_lossless,
            is_data: task.is_data_tex,
            ktx2_mode: options.ktx2_mode,
            is_normal: task.is_normal_tex,
            renormalize_normals: options.renormalize_normals?,
            ktx2_threads: ktx2_threads,
            is_emissive: task.is_emissive_tex
          )
        end

        # 3. Document mutation in deterministic image index order
        tasks.each_with_index do |task, task_i|
          encoded = encoded_list[task_i]
          img = images[task.idx]

          # Append encoded bytes as a new standalone buffer entry, then compact_buffers merges cleanly
          new_buf_idx = new_buffers.size
          new_buffers << encoded.as(Bytes?)
          views << Schema::BufferView.new(buffer: new_buf_idx, byte_offset: 0, byte_length: encoded.size)
          img.buffer_view = views.size - 1
          img.mime_type = task.new_mime
          img.uri = nil

          converted_image_mimes[task.idx] = task.new_mime
          resized_count += 1

          results_by_idx[task.idx] = ResizedImageInfo.new(
            index: task.idx,
            name: task.name,
            old_width: task.old_w,
            old_height: task.old_h,
            new_width: task.new_w,
            new_height: task.new_h,
            old_mime: task.old_mime,
            new_mime: task.new_mime,
            old_bytes: task.old_bytes,
            new_bytes: encoded.size.to_i64,
            changed: true
          )
        end

        results = results_by_idx.compact
        doc.buffers = new_buffers
        sync_texture_extensions(root, converted_image_mimes)

        # Purge orphaned image bufferViews from replaced images
        Prune.apply(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        ResizeReport.new(
          images_processed: results.size,
          images_resized: resized_count,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          images: results
        )
      end

      private def self.validate_options!(options : ResizeOptions) : Nil
        if fmt = options.format
          parsed_fmt = ImageFormat.parse(fmt)
          if parsed_fmt.ktx2? && !BasisU.available?
            raise ValidationError.new("KTX2 encoding requires native BasisU support")
          end
        end
        Ktx2Mode.parse(options.ktx2_mode)
        ResizeFilter.parse(options.filter)
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end
        if j = options.jobs
          raise ValidationError.new("Job count must be >= 1 (got #{j})") if j < 1
        end
        {
          {"color_max_size", options.color_max_size},
          {"normal_max_size", options.normal_max_size},
          {"orm_max_size", options.orm_max_size},
          {"emissive_max_size", options.emissive_max_size},
        }.each do |label, val|
          if val && val <= 0
            raise ValidationError.new("#{label} must be > 0 (got #{val})")
          end
        end
      end

      def self.supported_raster_mime?(mime : String) : Bool
        case mime
        when "image/png", "image/jpeg", "image/jpg", "image/webp"
          true
        else
          false
        end
      end

      def self.target_mime(format : String?, old_mime : String) : String
        return old_mime unless format
        ImageFormat.parse(format).mime_type
      end

      def self.target_dimensions(w : Int32, h : Int32, max_size : Int32?, pow2 : Bool) : {Int32, Int32}
        new_w = w
        new_h = h

        if limit = max_size
          max_dim = {w, h}.max
          if max_dim > limit && limit > 0
            scale = limit.to_f64 / max_dim.to_f64
            new_w = ::Math.max(1, (w * scale).round.to_i32)
            new_h = ::Math.max(1, (h * scale).round.to_i32)
          end
        end

        if pow2
          new_w = floor_pow2(new_w)
          new_h = floor_pow2(new_h)
        end

        {new_w, new_h}
      end

      private def self.floor_pow2(n : Int32) : Int32
        return 1 if n <= 1
        p = 1
        while (p << 1) <= n
          p <<= 1
        end
        p
      end

      def self.transform_image_bytes(
        raw : Bytes,
        old_mime : String,
        new_mime : String,
        old_w : Int32,
        old_h : Int32,
        new_w : Int32,
        new_h : Int32,
        filter : String,
        quality : Int32,
        lossless : Bool,
        is_data : Bool,
        ktx2_mode : String = "auto",
        is_normal : Bool = false,
        renormalize_normals : Bool = true,
        ktx2_threads : Int32 = 4,
        is_emissive : Bool = false,
      ) : Bytes
        decoded = NativeImage.decode_rgba(raw)
        unless decoded
          hint = (old_mime == "image/webp" && !NativeImage.has_libwebp?) ? " (WebP decoding requires libwebp support)" : ""
          raise ParseError.new("Failed to decode #{old_mime} image#{hint}")
        end
        was_resized = (new_w != old_w || new_h != old_h)
        resized = if !was_resized
                    decoded
                  elsif is_emissive && (new_w < old_w || new_h < old_h) && new_w <= old_w && new_h <= old_h
                    downsample_emissive_rgba(decoded, new_w, new_h)
                  else
                    NativeImage.resize_rgba(decoded, new_w, new_h, filter, srgb: !is_data)
                  end
        if was_resized && is_normal && renormalize_normals
          renormalize_rgba_normals!(resized.pixels)
        end
        case new_mime
        when "image/png"
          NativeImage.encode_png(resized)
        when "image/jpeg", "image/jpg"
          NativeImage.encode_jpeg(resized, quality)
        when "image/webp"
          NativeImage.encode_webp(resized, quality: quality, lossless: lossless) ||
            raise ValidationError.new("WebP encoding requires libwebp support")
        when "image/ktx2"
          if BasisU.available?
            BasisU.encode_ktx2(resized, mode: ktx2_mode, is_data: is_data, quality: quality, threads: ktx2_threads)
          else
            raise ValidationError.new("KTX2 encoding requires native BasisU support")
          end
        else
          raise ValidationError.new("Unsupported encode MIME type: #{new_mime}")
        end
      end

      SRGB_TO_LINEAR_LUT = begin
        lut = StaticArray(Float64, 256).new(0.0)
        256.times do |i|
          s = i.to_f64 / 255.0
          lut[i] = s <= 0.04045 ? (s / 12.92) : (((s + 0.055) / 1.055) ** 2.4)
        end
        lut
      end

      private def self.linear_to_srgb_u8(v : Float64) : UInt8
        return 0_u8 if v <= 0.0
        c = v >= 1.0 ? 1.0 : v
        s = c <= 0.0031308 ? (c * 12.92) : (1.055 * (c ** (1.0 / 2.4)) - 0.055)
        (s * 255.0).round.clamp(0.0, 255.0).to_u8
      end

      # Downsample sparse emissive maps in linear light using sqrt(lin_mean * lin_max)
      # so 1px glowing dots survive multi-tier LOD reduction without blowing out dense panels.
      def self.downsample_emissive_rgba(
        src : NativeImage::DecodedRGBA,
        target_w : Int32,
        target_h : Int32,
      ) : NativeImage::DecodedRGBA
        sw = src.width
        sh = src.height
        spix = src.pixels
        out_pixels = Bytes.new(target_w.to_i64 * target_h.to_i64 * 4_i64)
        lut = SRGB_TO_LINEAR_LUT

        target_h.times do |dy|
          y0 = (dy.to_i64 * sh // target_h).to_i32
          y1 = {((dy + 1).to_i64 * sh // target_h).to_i32, y0 + 1}.max.clamp(1, sh)
          target_w.times do |dx|
            x0 = (dx.to_i64 * sw // target_w).to_i32
            x1 = {((dx + 1).to_i64 * sw // target_w).to_i32, x0 + 1}.max.clamp(1, sw)

            sum_r = 0.0
            sum_g = 0.0
            sum_b = 0.0
            sum_a = 0.0
            max_r = 0.0
            max_g = 0.0
            max_b = 0.0
            count = 0

            y = y0
            while y < y1
              row_off = y.to_i64 * sw
              x = x0
              while x < x1
                p = (row_off + x) * 4
                lr = lut[spix[p].to_i32]
                lg = lut[spix[p + 1].to_i32]
                lb = lut[spix[p + 2].to_i32]
                sum_r += lr
                sum_g += lg
                sum_b += lb
                sum_a += spix[p + 3].to_f64
                max_r = lr if lr > max_r
                max_g = lg if lg > max_g
                max_b = lb if lb > max_b
                count += 1
                x += 1
              end
              y += 1
            end

            inv_n = 1.0 / count.to_f64
            di = (dy.to_i64 * target_w + dx) * 4
            out_pixels[di] = linear_to_srgb_u8(::Math.sqrt((sum_r * inv_n) * max_r))
            out_pixels[di + 1] = linear_to_srgb_u8(::Math.sqrt((sum_g * inv_n) * max_g))
            out_pixels[di + 2] = linear_to_srgb_u8(::Math.sqrt((sum_b * inv_n) * max_b))
            out_pixels[di + 3] = (sum_a * inv_n).round.clamp(0.0, 255.0).to_u8
          end
        end

        NativeImage::DecodedRGBA.new(out_pixels, target_w, target_h)
      end

      def self.renormalize_rgba_normals!(pixels : Bytes) : Nil
        count = pixels.size // 4
        count.times do |i|
          base = i * 4
          nx = (pixels[base].to_f64 / 255.0) * 2.0 - 1.0
          ny = (pixels[base + 1].to_f64 / 255.0) * 2.0 - 1.0
          nz = (pixels[base + 2].to_f64 / 255.0) * 2.0 - 1.0
          len = ::Math.sqrt(nx * nx + ny * ny + nz * nz)
          if len < 1e-6
            ux, uy, uz = 0.0, 0.0, 1.0
          else
            inv = 1.0 / len
            ux, uy, uz = nx * inv, ny * inv, nz * inv
          end
          pixels[base] = ((ux * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
          pixels[base + 1] = ((uy * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
          pixels[base + 2] = ((uz * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
        end
      end

      private def self.image_slot_roles(root : Schema::Root) : Hash(Int32, Set(Symbol))
        roles = Hash(Int32, Set(Symbol)).new
        textures = root.textures
        materials = root.materials
        return roles unless textures && materials

        materials.each do |mat|
          if bc = mat.pbr_metallic_roughness.try(&.base_color_texture)
            add_role_for_texture(textures, bc.index, :color, roles)
          end
          if mr = mat.pbr_metallic_roughness.try(&.metallic_roughness_texture)
            add_role_for_texture(textures, mr.index, :orm, roles)
          end
          if ot = mat.occlusion_texture
            add_role_for_texture(textures, ot.index, :orm, roles)
          end
          if nt = mat.normal_texture
            add_role_for_texture(textures, nt.index, :normal, roles)
          end
          if et = mat.emissive_texture
            add_role_for_texture(textures, et.index, :emissive, roles)
          end
        end
        roles
      end

      private def self.add_role_for_texture(
        textures : Array(Schema::Texture),
        tex_idx : Int32,
        role : Symbol,
        roles : Hash(Int32, Set(Symbol)),
      ) : Nil
        return if tex_idx < 0 || tex_idx >= textures.size
        tex = textures[tex_idx]
        if src = tex.source
          if src >= 0
            (roles[src] ||= Set(Symbol).new) << role
          end
        elsif ext = tex.extensions
          {"EXT_texture_webp", "KHR_texture_basisu"}.each do |k|
            if src = ext[k]?.try(&.as_h?.try(&.["source"]?.try(&.as_i64?.try(&.to_i32))))
              if src >= 0
                (roles[src] ||= Set(Symbol).new) << role
              end
            end
          end
        end
      end

      private def self.effective_max_size(
        img_idx : Int32,
        slot_roles : Hash(Int32, Set(Symbol)),
        options : ResizeOptions,
      ) : Int32?
        slot_cap : Int32? = nil
        if roles = slot_roles[img_idx]?
          caps = [] of Int32
          if roles.includes?(:color) && (c = options.color_max_size)
            caps << c
          end
          if roles.includes?(:normal) && (c = options.normal_max_size)
            caps << c
          end
          if roles.includes?(:orm) && (c = options.orm_max_size)
            caps << c
          end
          if roles.includes?(:emissive) && (c = options.emissive_max_size)
            caps << c
          end
          slot_cap = caps.max unless caps.empty?
        end

        if sc = slot_cap
          if gc = options.max_size
            {gc, sc}.min
          else
            sc
          end
        else
          options.max_size
        end
      end

      private def self.sync_texture_extensions(root : Schema::Root, converted_mimes : Hash(Int32, String)) : Nil
        return if converted_mimes.empty?
        textures = root.textures
        return unless textures

        textures.each do |tex|
          img_idx = Schema::Extensions.texture_effective_source(tex)
          next unless img_idx
          new_mime = converted_mimes[img_idx]?
          next unless new_mime

          Schema::Extensions.set_texture_mime_extension!(tex, img_idx, new_mime)
        end

        Schema::Extensions.sync_root_texture_extensions!(root)
      end
    end
  end
end
