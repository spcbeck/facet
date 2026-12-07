module Facet
  {% if flag?(:darwin) %}
    @[Link(ldflags: "#{__DIR__}/../../ext/imgproc/libfacet_imgproc.a")]
    @[Link("webp")]
  {% else %}
    @[Link(ldflags: "#{__DIR__}/../../ext/imgproc/libfacet_imgproc.a")]
    @[Link("webp")]
  {% end %}
  lib LibImgproc
    fun facet_img_has_libwebp : Int32
    fun facet_img_decode_rgba(data : UInt8*, len : Int32, out_w : Int32*, out_h : Int32*) : UInt8*
    fun facet_img_resize_rgba(src : UInt8*, sw : Int32, sh : Int32, dw : Int32, dh : Int32, filter_id : Int32) : UInt8*
    fun facet_img_encode_png(rgba : UInt8*, w : Int32, h : Int32, out_len : LibC::SizeT*) : UInt8*
    fun facet_img_encode_jpeg(rgba : UInt8*, w : Int32, h : Int32, quality : Int32, out_len : LibC::SizeT*) : UInt8*
    fun facet_img_encode_webp(rgba : UInt8*, w : Int32, h : Int32, quality : LibC::Float, lossless : Int32, out_len : LibC::SizeT*) : UInt8*
    fun facet_img_free(ptr : Void*) : Void
  end

  module NativeImage
    struct DecodedRGBA
      getter pixels : Bytes
      getter width : Int32
      getter height : Int32

      def initialize(@pixels : Bytes, @width : Int32, @height : Int32)
      end
    end

    def self.has_libwebp? : Bool
      LibImgproc.facet_img_has_libwebp != 0
    end

    def self.decode_rgba(bytes : Bytes) : DecodedRGBA?
      return nil if bytes.empty?
      w = 0_i32
      h = 0_i32
      ptr = LibImgproc.facet_img_decode_rgba(bytes.to_unsafe, bytes.size.to_i32, pointerof(w), pointerof(h))
      return nil if ptr.null? || w <= 0 || h <= 0
      begin
        byte_len = w.to_i64 * h.to_i64 * 4_i64
        out_bytes = Bytes.new(byte_len)
        out_bytes.copy_from(ptr, byte_len.to_i32)
        DecodedRGBA.new(out_bytes, w, h)
      ensure
        LibImgproc.facet_img_free(ptr.as(Void*))
      end
    end

    def self.resize_rgba(src : DecodedRGBA, target_w : Int32, target_h : Int32, filter : String = "lanczos") : DecodedRGBA
      filter_id = case filter.downcase
                  when "bilinear" then 1_i32
                  when "bicubic"  then 2_i32
                  when "nearest"  then 3_i32
                  else                 0_i32
                  end
      ptr = LibImgproc.facet_img_resize_rgba(
        src.pixels.to_unsafe,
        src.width.to_i32,
        src.height.to_i32,
        target_w.to_i32,
        target_h.to_i32,
        filter_id
      )
      raise ParseError.new("Failed to resize RGBA image from #{src.width}x#{src.height} to #{target_w}x#{target_h}") if ptr.null?
      begin
        byte_len = target_w.to_i64 * target_h.to_i64 * 4_i64
        out_bytes = Bytes.new(byte_len)
        out_bytes.copy_from(ptr, byte_len.to_i32)
        DecodedRGBA.new(out_bytes, target_w, target_h)
      ensure
        LibImgproc.facet_img_free(ptr.as(Void*))
      end
    end

    def self.encode_png(img : DecodedRGBA) : Bytes
      out_len = LibC::SizeT.new(0)
      ptr = LibImgproc.facet_img_encode_png(img.pixels.to_unsafe, img.width.to_i32, img.height.to_i32, pointerof(out_len))
      raise ParseError.new("Failed to encode PNG image (#{img.width}x#{img.height})") if ptr.null? || out_len == 0
      copy_and_free(ptr, out_len.to_i64)
    end

    def self.encode_jpeg(img : DecodedRGBA, quality : Int32 = 85) : Bytes
      out_len = LibC::SizeT.new(0)
      ptr = LibImgproc.facet_img_encode_jpeg(img.pixels.to_unsafe, img.width.to_i32, img.height.to_i32, quality.to_i32, pointerof(out_len))
      raise ParseError.new("Failed to encode JPEG image (#{img.width}x#{img.height})") if ptr.null? || out_len == 0
      copy_and_free(ptr, out_len.to_i64)
    end

    def self.encode_webp(img : DecodedRGBA, quality : Int32 = 85, lossless : Bool = false) : Bytes?
      return nil unless has_libwebp?
      out_len = LibC::SizeT.new(0)
      ptr = LibImgproc.facet_img_encode_webp(
        img.pixels.to_unsafe,
        img.width.to_i32,
        img.height.to_i32,
        quality.to_f32,
        lossless ? 1_i32 : 0_i32,
        pointerof(out_len)
      )
      return nil if ptr.null? || out_len == 0
      copy_and_free(ptr, out_len.to_i64)
    end

    private def self.copy_and_free(ptr : UInt8*, byte_len : Int64) : Bytes
      out_bytes = Bytes.new(byte_len)
      out_bytes.copy_from(ptr, byte_len.to_i32)
      out_bytes
    ensure
      LibImgproc.facet_img_free(ptr.as(Void*))
    end
  end
end
