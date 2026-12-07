require "crimage"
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
      def self.pack(output_path : String, options : OrmPackOptions) : OrmPackReport
        if options.ao_path.nil? && options.roughness_path.nil? && options.metallic_path.nil?
          raise ValidationError.new("At least one input map (--ao, --roughness, or --metallic) is required")
        end
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end

        target_mime = resolve_target_mime(output_path, options.format)

        ao_img = options.ao_path.try { |path| load_raster(path) }
        rough_img = options.roughness_path.try { |path| load_raster(path) }
        metal_img = options.metallic_path.try { |path| load_raster(path) }

        loaded = [ao_img, rough_img, metal_img].compact
        max_w = loaded.max_of(&.bounds.width)
        max_h = loaded.max_of(&.bounds.height)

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

        ao_ch = ao_img.try { |img| extract_luma_channel(ensure_size(img, target_w, target_h), target_w, target_h) }
        rough_ch = rough_img.try { |img| extract_luma_channel(ensure_size(img, target_w, target_h), target_w, target_h) }
        metal_ch = metal_img.try { |img| extract_luma_channel(ensure_size(img, target_w, target_h), target_w, target_h) }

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

        packed = CrImage::RGBA.from_buffer(out_pix, target_w, target_h)
        encoded = encode_image(packed, target_mime, options.quality)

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

        norm_fmt = format.downcase
        ext, mime = case norm_fmt
                    when "png"         then {".png", "image/png"}
                    when "jpeg", "jpg" then {".jpg", "image/jpeg"}
                    when "webp"        then {".webp", "image/webp"}
                    else
                      raise ValidationError.new("Unsupported ORM unpack format '#{format}' (expected png, jpeg, or webp)")
                    end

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
          encoded = case mime
                    when "image/jpeg"
                      NativeImage.encode_jpeg(ch_img, quality: quality)
                    when "image/webp"
                      NativeImage.encode_webp(ch_img, quality: quality, lossless: true) ||
                        raise ValidationError.new("WebP encoding requires libwebp support")
                    else
                      NativeImage.encode_png(ch_img)
                    end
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

      private def self.resolve_target_mime(output_path : String, format : String?) : String
        fmt = if f = format
                f.downcase
              else
                ext = File.extname(output_path).downcase
                case ext
                when ".jpg", ".jpeg" then "jpeg"
                when ".webp"         then "webp"
                else                      "png"
                end
              end

        case fmt
        when "png"         then "image/png"
        when "jpeg", "jpg" then "image/jpeg"
        when "webp"        then "image/webp"
        else
          raise ValidationError.new("Unsupported ORM output format '#{fmt}' (expected png, jpeg, or webp)")
        end
      end

      private def self.load_raster(path : String) : CrImage::Image
        if !File.exists?(path) || File.directory?(path)
          raise IOError.new("Input image file not found: #{path}")
        end
        bytes = File.read(path).to_slice
        fallback_mime = ImageInfo.mime_for_extension(File.extname(path))
        info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
        io = IO::Memory.new(bytes)

        case info.mime_type
        when "image/png"
          CrImage::PNG.read(io)
        when "image/jpeg", "image/jpg"
          CrImage::JPEG.read(io)
        when "image/webp"
          CrImage::WEBP.read(io)
        else
          raise ValidationError.new("Unsupported raster image format '#{info.mime_type}' for #{path} (expected PNG, JPEG, or WebP)")
        end
      rescue ex : CrImage::Error
        raise ParseError.new("Failed to decode image #{path}: #{ex.message}")
      end

      private def self.ensure_size(img : CrImage::Image, w : Int32, h : Int32) : CrImage::Image
        b = img.bounds
        return img if b.width == w && b.height == h
        CrImage::Transform.resize_bilinear(img, w, h)
      end

      private def self.extract_luma_channel(img : CrImage::Image, w : Int32, h : Int32) : Bytes
        out_bytes = Bytes.new(w * h)
        b = img.bounds

        if img.is_a?(CrImage::Gray) && b.min.x == 0 && b.min.y == 0
          pix = img.pix
          stride = img.stride
          h.times do |y|
            src_row = pix[y * stride, w]
            src_row.copy_to(out_bytes[y * w, w])
          end
          return out_bytes
        end

        if (img.is_a?(CrImage::RGBA) || img.is_a?(CrImage::NRGBA)) && b.min.x == 0 && b.min.y == 0
          pix = img.pix
          stride = img.stride
          h.times do |y|
            row_off = y * stride
            dst_off = y * w
            w.times do |x|
              px = row_off + x * 4
              r = pix[px].to_i32
              g = pix[px + 1].to_i32
              bl = pix[px + 2].to_i32
              out_bytes[dst_off + x] = ((r * 77 + g * 150 + bl * 29) >> 8).to_u8
            end
          end
          return out_bytes
        end

        x0 = b.min.x
        y0 = b.min.y
        h.times do |y|
          dst_off = y * w
          w.times do |x|
            r, g, bl, _ = img.at(x0 + x, y0 + y).rgba
            luma = (((r.to_i32 >> 8) * 77 + (g.to_i32 >> 8) * 150 + (bl.to_i32 >> 8) * 29) >> 8).to_u8
            out_bytes[dst_off + x] = luma
          end
        end
        out_bytes
      end

      private def self.encode_image(img : CrImage::Image, mime : String, quality : Int32) : Bytes
        io = IO::Memory.new
        case mime
        when "image/png"
          CrImage::PNG.write(io, img)
        when "image/jpeg", "image/jpg"
          CrImage::JPEG.write(io, img, quality)
        when "image/webp"
          CrImage::WEBP.write(io, img)
        else
          raise ValidationError.new("Unsupported encode MIME type: #{mime}")
        end
        io.to_slice
      end
    end
  end
end
