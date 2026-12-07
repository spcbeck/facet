module Facet
  {% if flag?(:darwin) %}
    @[Link(ldflags: "#{__DIR__}/../../ext/basisu/libfacet_basisu.a -lc++")]
  {% else %}
    @[Link(ldflags: "#{__DIR__}/../../ext/basisu/libfacet_basisu.a -lstdc++ -lpthread")]
  {% end %}
  lib LibBasisu
    fun facet_basisu_available : Int32
    fun facet_basisu_encode_ktx2(
      rgba : UInt8*,
      w : Int32,
      h : Int32,
      is_uastc : Int32,
      is_srgb : Int32,
      quality : Int32,
      gen_mips : Int32,
      threads : Int32,
      out_len : LibC::SizeT*,
    ) : UInt8*
    fun facet_basisu_free(ptr : Void*) : Void
  end

  module BasisU
    VALID_MODES = {"auto", "uastc", "etc1s"}

    def self.available? : Bool
      LibBasisu.facet_basisu_available != 0
    end

    def self.encode_ktx2(
      img : NativeImage::DecodedRGBA,
      *,
      mode : String = "auto",
      is_data : Bool = false,
      quality : Int32 = 85,
      gen_mips : Bool = true,
      threads : Int32 = 4,
    ) : Bytes
      norm_mode = mode.downcase
      unless VALID_MODES.includes?(norm_mode)
        raise ValidationError.new("Unsupported KTX2 mode '#{mode}' (expected auto, uastc, or etc1s)")
      end

      is_uastc = case norm_mode
                 when "uastc" then true
                 when "etc1s" then false
                 else              is_data
                 end
      is_srgb = !is_data

      out_len = LibC::SizeT.new(0)
      ptr = LibBasisu.facet_basisu_encode_ktx2(
        img.pixels.to_unsafe,
        img.width.to_i32,
        img.height.to_i32,
        is_uastc ? 1_i32 : 0_i32,
        is_srgb ? 1_i32 : 0_i32,
        quality.clamp(1, 100).to_i32,
        gen_mips ? 1_i32 : 0_i32,
        threads.clamp(1, 64).to_i32,
        pointerof(out_len)
      )
      raise ParseError.new("Failed to encode KTX2 image (#{img.width}x#{img.height})") if ptr.null? || out_len == 0

      begin
        byte_len = out_len.to_i64
        out_bytes = Bytes.new(byte_len)
        out_bytes.copy_from(ptr, byte_len.to_i32)
        out_bytes
      ensure
        LibBasisu.facet_basisu_free(ptr.as(Void*))
      end
    end
  end
end
