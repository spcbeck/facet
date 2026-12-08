require "./lib_cpp_native"

module Facet
  lib LibCppNative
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

  alias LibBasisu = LibCppNative

  module BasisU
    VALID_MODES = {"auto", "uastc", "etc1s"}

    def self.available? : Bool
      LibBasisu.facet_basisu_available != 0
    end

    def self.encode_ktx2(
      img : NativeImage::DecodedRGBA,
      *,
      mode : Ktx2Mode | String = Ktx2Mode::Auto,
      is_data : Bool = false,
      quality : Int32 = 85,
      gen_mips : Bool = true,
      threads : Int32 = 4,
    ) : Bytes
      parsed_mode = mode.is_a?(Ktx2Mode) ? mode : Ktx2Mode.parse(mode)
      is_uastc = parsed_mode.uastc?(is_data)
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
      if ptr.null? || out_len == 0
        LibBasisu.facet_basisu_free(ptr.as(Void*)) unless ptr.null?
        raise ParseError.new("Failed to encode KTX2 image (#{img.width}x#{img.height})")
      end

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
