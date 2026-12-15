require "digest/sha256"

module Facet
  {% if flag?(:win32) %}
    {% if file_exists?("#{__DIR__}/../../ext/imgproc/libwebp.ldflags") %}
      {% webp_flags = read_file("#{__DIR__}/../../ext/imgproc/libwebp.ldflags").strip %}
      @[Link(ldflags: {{ ("\"#{__DIR__}/../../ext/imgproc/facet_imgproc.lib\" " + webp_flags).strip }})]
    {% else %}
      @[Link(ldflags: "\"#{__DIR__}/../../ext/imgproc/facet_imgproc.lib\"")]
    {% end %}
  {% else %}
    {% if file_exists?("#{__DIR__}/../../ext/imgproc/libwebp.ldflags") %}
      {% webp_flags = read_file("#{__DIR__}/../../ext/imgproc/libwebp.ldflags").strip %}
      @[Link(ldflags: {{ ("#{__DIR__}/../../ext/imgproc/libfacet_imgproc.a " + webp_flags).strip }})]
    {% else %}
      @[Link(ldflags: "#{__DIR__}/../../ext/imgproc/libfacet_imgproc.a")]
      @[Link("webp")]
    {% end %}
  {% end %}
  lib LibImgproc
    fun facet_img_has_libwebp : Int32
    fun facet_img_decode_rgba(data : UInt8*, len : Int32, out_w : Int32*, out_h : Int32*) : UInt8*
    fun facet_decode_hdr(data : UInt8*, len : Int32, out_w : Int32*, out_h : Int32*) : LibC::Float*
    fun facet_free_float(ptr : LibC::Float*) : Void
    fun facet_img_resize_rgba(src : UInt8*, sw : Int32, sh : Int32, dw : Int32, dh : Int32, filter_id : Int32) : UInt8*
    fun facet_img_resize_rgba_ex(src : UInt8*, sw : Int32, sh : Int32, dw : Int32, dh : Int32, filter_id : Int32, is_srgb : Int32) : UInt8*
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

    struct DecodedHDR
      getter pixels : Slice(Float32)
      getter width : Int32
      getter height : Int32

      def initialize(@pixels : Slice(Float32), @width : Int32, @height : Int32)
      end
    end

    def self.has_libwebp? : Bool
      LibImgproc.facet_img_has_libwebp != 0
    end

    def self.decode_hdr(bytes : Bytes) : DecodedHDR?
      return if bytes.empty?
      w = 0_i32
      h = 0_i32
      ptr = LibImgproc.facet_decode_hdr(bytes.to_unsafe, bytes.size.to_i32, pointerof(w), pointerof(h))
      return if ptr.null? || w <= 0 || h <= 0
      begin
        float_count = w.to_i64 * h.to_i64 * 4_i64
        out_floats = Slice(Float32).new(float_count)
        out_floats.copy_from(ptr.as(Float32*), float_count)
        DecodedHDR.new(out_floats, w, h)
      ensure
        LibImgproc.facet_free_float(ptr)
      end
    end

    def self.decode_rgba(bytes : Bytes) : DecodedRGBA?
      return if bytes.empty?
      w = 0_i32
      h = 0_i32
      ptr = LibImgproc.facet_img_decode_rgba(bytes.to_unsafe, bytes.size.to_i32, pointerof(w), pointerof(h))
      return if ptr.null? || w <= 0 || h <= 0
      byte_len = w.to_i64 * h.to_i64 * 4_i64
      DecodedRGBA.new(copy_and_free(ptr, byte_len), w, h)
    end

    def self.pixel_hash(bytes : Bytes) : {String, Int32, Int32}?
      decoded = decode_rgba(bytes)
      return unless decoded
      digest = Digest::SHA256.new
      digest.update("RGBA8:#{decoded.width}x#{decoded.height}:")
      digest.update(decoded.pixels)
      {digest.final.hexstring, decoded.width, decoded.height}
    end

    def self.resize_rgba(src : DecodedRGBA, target_w : Int32, target_h : Int32, filter : ResizeFilter | String = ResizeFilter::Lanczos, srgb : Bool = false) : DecodedRGBA
      rf = filter.is_a?(ResizeFilter) ? filter : ResizeFilter.parse_or_default(filter)
      ptr = LibImgproc.facet_img_resize_rgba_ex(
        src.pixels.to_unsafe,
        src.width.to_i32,
        src.height.to_i32,
        target_w.to_i32,
        target_h.to_i32,
        rf.filter_id,
        srgb ? 1_i32 : 0_i32
      )
      raise ParseError.new("Failed to resize RGBA image from #{src.width}x#{src.height} to #{target_w}x#{target_h}") if ptr.null?
      byte_len = target_w.to_i64 * target_h.to_i64 * 4_i64
      DecodedRGBA.new(copy_and_free(ptr, byte_len), target_w, target_h)
    end

    def self.encode_png(img : DecodedRGBA) : Bytes
      out_len = LibC::SizeT.new(0)
      ptr = LibImgproc.facet_img_encode_png(img.pixels.to_unsafe, img.width.to_i32, img.height.to_i32, pointerof(out_len))
      if ptr.null? || out_len == 0
        LibImgproc.facet_img_free(ptr.as(Void*)) unless ptr.null?
        raise ParseError.new("Failed to encode PNG image (#{img.width}x#{img.height})")
      end
      copy_and_free(ptr, out_len.to_i64)
    end

    def self.encode_jpeg(img : DecodedRGBA, quality : Int32 = 85) : Bytes
      out_len = LibC::SizeT.new(0)
      ptr = LibImgproc.facet_img_encode_jpeg(img.pixels.to_unsafe, img.width.to_i32, img.height.to_i32, quality.to_i32, pointerof(out_len))
      if ptr.null? || out_len == 0
        LibImgproc.facet_img_free(ptr.as(Void*)) unless ptr.null?
        raise ParseError.new("Failed to encode JPEG image (#{img.width}x#{img.height})")
      end
      copy_and_free(ptr, out_len.to_i64)
    end

    def self.encode_webp(img : DecodedRGBA, quality : Int32 = 85, lossless : Bool = false) : Bytes?
      return unless has_libwebp?
      out_len = LibC::SizeT.new(0)
      ptr = LibImgproc.facet_img_encode_webp(
        img.pixels.to_unsafe,
        img.width.to_i32,
        img.height.to_i32,
        quality.to_f32,
        lossless ? 1_i32 : 0_i32,
        pointerof(out_len)
      )
      if ptr.null? || out_len == 0
        LibImgproc.facet_img_free(ptr.as(Void*)) unless ptr.null?
        return
      end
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
