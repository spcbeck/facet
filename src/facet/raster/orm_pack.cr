require "json"

module Facet
  module Transforms
    struct OrmPackOptions
      getter ao_path : String?
      getter roughness_path : String?
      getter metallic_path : String?
      getter size : Int32?
      getter default_ao : UInt8
      getter default_roughness : UInt8
      getter default_metallic : UInt8
      getter format : String?
      getter quality : Int32
      getter? webp_lossless : Bool

      def initialize(
        @ao_path : String? = nil,
        @roughness_path : String? = nil,
        @metallic_path : String? = nil,
        @size : Int32? = nil,
        @default_ao : UInt8 = 255_u8,
        @default_roughness : UInt8 = 255_u8,
        @default_metallic : UInt8 = 0_u8,
        @format : String? = nil,
        @quality : Int32 = 85,
        @webp_lossless : Bool = true,
      )
      end
    end

    struct OrmPackReport
      include JSON::Serializable

      getter output : String
      getter width : Int32
      getter height : Int32
      getter mime_type : String
      getter byte_size : Int64
      getter ao_source : String?
      getter roughness_source : String?
      getter metallic_source : String?

      def initialize(
        @output : String,
        @width : Int32,
        @height : Int32,
        @mime_type : String,
        @byte_size : Int64,
        @ao_source : String?,
        @roughness_source : String?,
        @metallic_source : String?,
      )
      end
    end

    struct OrmUnpackReport
      include JSON::Serializable

      getter input : String
      getter width : Int32
      getter height : Int32
      getter ao_output : String
      getter roughness_output : String
      getter metallic_output : String

      def initialize(
        @input : String,
        @width : Int32,
        @height : Int32,
        @ao_output : String,
        @roughness_output : String,
        @metallic_output : String,
      )
      end
    end

    module OrmPack
      def self.pack_to_bytes(options : OrmPackOptions) : {Bytes, Int32, Int32, String}
        if options.ao_path.nil? && options.roughness_path.nil? && options.metallic_path.nil?
          raise ValidationError.new("At least one input map (--ao, --roughness, or --metallic) is required")
        end
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end

        target_fmt = if f = options.format
                       ImageFormat.parse(f, allow_ktx2: false)
                     else
                       ImageFormat::Png
                     end
        target_mime = target_fmt.mime_type

        ao_img = options.ao_path.try { |path| load_raster(path) }
        rough_img = options.roughness_path.try { |path| load_raster(path) }
        metal_img = options.metallic_path.try { |path| load_raster(path) }

        loaded = [ao_img, rough_img, metal_img].compact
        max_w = loaded.max_of(&.width)
        max_h = loaded.max_of(&.height)

        target_w, target_h = if limit = options.size
                               raise ValidationError.new("Target size must be > 0 (got #{limit})") if limit <= 0
                               max_dim = {max_w, max_h}.max
                               if max_dim > 0
                                 scale = limit.to_f64 / max_dim.to_f64
                                 {::Math.max(1, (max_w * scale).round.to_i32), ::Math.max(1, (max_h * scale).round.to_i32)}
                               else
                                 {limit, limit}
                               end
                             else
                               {max_w, max_h}
                             end

        ao_ch = ao_img.try { |img| extract_luma_channel(ensure_size(img, target_w, target_h)) }
        rough_ch = rough_img.try { |img| extract_luma_channel(ensure_size(img, target_w, target_h)) }
        metal_ch = metal_img.try { |img| extract_luma_channel(ensure_size(img, target_w, target_h)) }

        pixel_count = target_w * target_h
        out_pix = Bytes.new(pixel_count * 4)

        def_ao = options.default_ao
        def_rough = options.default_roughness
        def_metal = options.default_metallic

        pixel_count.times do |i|
          base = i * 4
          out_pix[base] = ao_ch ? ao_ch[i] : def_ao
          out_pix[base + 1] = rough_ch ? rough_ch[i] : def_rough
          out_pix[base + 2] = metal_ch ? metal_ch[i] : def_metal
          out_pix[base + 3] = 255_u8
        end

        packed = NativeImage::DecodedRGBA.new(out_pix, target_w, target_h)
        encoded = encode_rgba(packed, target_fmt, options.quality, webp_lossless: options.webp_lossless?)
        {encoded, target_w, target_h, target_mime}
      end

      def self.pack(output_path : String, options : OrmPackOptions) : OrmPackReport
        target_fmt = resolve_target_format(output_path, options.format)
        fmt_opts = OrmPackOptions.new(
          ao_path: options.ao_path,
          roughness_path: options.roughness_path,
          metallic_path: options.metallic_path,
          size: options.size,
          default_ao: options.default_ao,
          default_roughness: options.default_roughness,
          default_metallic: options.default_metallic,
          format: target_fmt.to_s.downcase,
          quality: options.quality,
          webp_lossless: options.webp_lossless?
        )
        encoded, target_w, target_h, target_mime = pack_to_bytes(fmt_opts)

        dir = File.dirname(output_path)
        Dir.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
        File.write(output_path, encoded)

        OrmPackReport.new(
          output: output_path,
          width: target_w,
          height: target_h,
          mime_type: target_mime,
          byte_size: encoded.size.to_i64,
          ao_source: options.ao_path,
          roughness_source: options.roughness_path,
          metallic_source: options.metallic_path
        )
      end

      def self.unpack(
        input_path : String,
        output_dir : String,
        prefix : String? = nil,
        format : String = "png",
        quality : Int32 = 90,
      ) : OrmUnpackReport
        raise IOError.new("Input ORM image not found: #{input_path}") unless File.file?(input_path)
        raise ValidationError.new("Image quality must be between 1 and 100 (got #{quality})") if quality < 1 || quality > 100

        fmt = ImageFormat.parse(format, allow_ktx2: false)
        ext = fmt.extension

        raw = File.open(input_path, "rb", &.getb_to_end)
        decoded = NativeImage.decode_rgba(raw) || raise ParseError.new("Failed to decode ORM image: #{input_path}")
        w = decoded.width
        h = decoded.height
        px = decoded.pixels
        n_pix = w * h

        stem = prefix && !prefix.empty? ? prefix : File.basename(input_path, File.extname(input_path))
        Dir.mkdir_p(output_dir) unless output_dir == "." || Dir.exists?(output_dir)

        ao_path = File.join(output_dir, "#{stem}_ao#{ext}")
        rough_path = File.join(output_dir, "#{stem}_roughness#{ext}")
        metal_path = File.join(output_dir, "#{stem}_metallic#{ext}")

        paths_and_offsets = [
          {ao_path, 0},
          {rough_path, 1},
          {metal_path, 2},
        ]

        paths_and_offsets.each do |(dest_path, ch_off)|
          buf = Bytes.new(n_pix * 4)
          n_pix.times do |i|
            v = px[i * 4 + ch_off]
            off = i * 4
            buf[off] = v
            buf[off + 1] = v
            buf[off + 2] = v
            buf[off + 3] = 255_u8
          end
          ch_img = NativeImage::DecodedRGBA.new(buf, w, h)
          encoded = encode_rgba(ch_img, fmt, quality, webp_lossless: true)
          File.write(dest_path, encoded)
        end

        OrmUnpackReport.new(
          input: input_path,
          width: w,
          height: h,
          ao_output: ao_path,
          roughness_output: rough_path,
          metallic_output: metal_path
        )
      end

      private def self.resolve_target_format(output_path : String, format : String?) : ImageFormat
        if f = format
          ImageFormat.parse(f, allow_ktx2: false)
        else
          fmt = ImageFormat.from_extension(File.extname(output_path))
          fmt.ktx2? ? ImageFormat::Png : fmt
        end
      end

      private def self.load_raster(path : String) : NativeImage::DecodedRGBA
        if !File.exists?(path) || File.directory?(path)
          raise IOError.new("Input image file not found: #{path}")
        end
        bytes = File.read(path).to_slice
        fallback_mime = ImageInfo.mime_for_extension(File.extname(path))
        info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)

        case info.mime_type
        when "image/png", "image/jpeg", "image/jpg", "image/webp"
          NativeImage.decode_rgba(bytes) || raise ParseError.new("Failed to decode image #{path}")
        else
          raise ValidationError.new("Unsupported raster image format '#{info.mime_type}' for #{path} (expected PNG, JPEG, or WebP)")
        end
      end

      private def self.ensure_size(img : NativeImage::DecodedRGBA, w : Int32, h : Int32) : NativeImage::DecodedRGBA
        return img if img.width == w && img.height == h
        NativeImage.resize_rgba(img, w, h, ResizeFilter::Bilinear)
      end

      private def self.extract_luma_channel(img : NativeImage::DecodedRGBA) : Bytes
        pixel_count = img.width * img.height
        out_bytes = Bytes.new(pixel_count)
        pix = img.pixels
        pixel_count.times do |i|
          base = i * 4
          r = pix[base].to_i32
          g = pix[base + 1].to_i32
          bl = pix[base + 2].to_i32
          out_bytes[i] = ((r * 77 + g * 150 + bl * 29) >> 8).to_u8
        end
        out_bytes
      end

      private def self.encode_rgba(img : NativeImage::DecodedRGBA, fmt : ImageFormat, quality : Int32, webp_lossless : Bool = false) : Bytes
        case fmt
        when ImageFormat::Jpeg
          NativeImage.encode_jpeg(img, quality: quality)
        when ImageFormat::Webp
          NativeImage.encode_webp(img, quality: quality, lossless: webp_lossless) ||
            raise ValidationError.new("WebP encoding requires libwebp support")
        else
          NativeImage.encode_png(img)
        end
      end
    end
  end
end
