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
    fun facet_basisu_encode_ktx2_ex(
      rgba : UInt8*,
      w : Int32,
      h : Int32,
      mode : Int32,
      is_srgb : Int32,
      quality : Int32,
      effort : Int32,
      gen_mips : Int32,
      rdo : Int32,
      threads : Int32,
      out_len : LibC::SizeT*,
    ) : UInt8*
    fun facet_basisu_encode_ktx2_mips(
      level_rgba : UInt8**,
      level_widths : Int32*,
      level_heights : Int32*,
      num_levels : Int32,
      mode : Int32,
      is_srgb : Int32,
      quality : Int32,
      effort : Int32,
      rdo : Int32,
      threads : Int32,
      out_len : LibC::SizeT*,
    ) : UInt8*
    fun facet_basisu_encode_blocks(
      level_face_rgba : UInt8**,
      level_widths : Int32*,
      level_heights : Int32*,
      num_levels : Int32,
      num_faces : Int32,
      block_format : Int32,
      quality : Int32,
      threads : Int32,
      out_len : LibC::SizeT*,
    ) : UInt8*
    fun facet_basisu_encode_ktx2_hdr(
      level_face_rgba : LibC::Float**,
      level_widths : Int32*,
      level_heights : Int32*,
      num_levels : Int32,
      num_faces : Int32,
      mode : Int32,
      quality : Int32,
      effort : Int32,
      gen_mips : Int32,
      threads : Int32,
      out_len : LibC::SizeT*,
    ) : UInt8*
    fun facet_basisu_free(ptr : Void*) : Void
  end

  alias LibBasisu = LibCppNative

  module BasisU
    VALID_MODES = {
      "auto", "uastc", "etc1s",
      "xuastc", "xuastc_4x4", "xuastc_5x4", "xuastc_5x5", "xuastc_6x5", "xuastc_6x6",
      "xuastc_8x5", "xuastc_8x6", "xuastc_10x5", "xuastc_10x6", "xuastc_8x8",
      "xuastc_10x8", "xuastc_10x10", "xuastc_12x10", "xuastc_12x12",
      "uastc_hdr_4x4", "uastc_hdr_6x6i",
    }

    struct HdrImage
      getter width : Int32
      getter height : Int32
      getter pixels : Slice(Float32)

      def initialize(@width : Int32, @height : Int32, @pixels : Slice(Float32))
        expected = @width.to_i64 * @height.to_i64 * 4_i64
        if @width <= 0 || @height <= 0 || @pixels.size.to_i64 != expected
          raise ValidationError.new("Invalid HDR image buffer (#{@width}x#{@height}, #{@pixels.size} floats)")
        end
      end
    end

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
      rdo : Bool = true,
      effort : Int32 = -1,
    ) : Bytes
      parsed_mode = mode.is_a?(Ktx2Mode) ? mode : Ktx2Mode.parse(mode)
      if parsed_mode.hdr?
        raise ValidationError.new("KTX2 mode '#{parsed_mode.label}' requires HDR float image input (use BasisU.encode_ktx2_hdr)")
      end

      native_mode = parsed_mode.native_mode_id(is_data)
      is_srgb = !is_data
      eff = effort >= 0 ? effort.clamp(0, 10).to_i32 : -1_i32

      out_len = LibC::SizeT.new(0)
      ptr = LibBasisu.facet_basisu_encode_ktx2_ex(
        img.pixels.to_unsafe,
        img.width.to_i32,
        img.height.to_i32,
        native_mode.to_i32,
        is_srgb ? 1_i32 : 0_i32,
        quality.clamp(1, 100).to_i32,
        eff,
        gen_mips ? 1_i32 : 0_i32,
        rdo ? 1_i32 : 0_i32,
        threads.clamp(1, 64).to_i32,
        pointerof(out_len)
      )
      copy_and_free_ktx2(ptr, out_len, "#{img.width}x#{img.height}")
    end

    def self.encode_ktx2_mips(
      mips : Array(NativeImage::DecodedRGBA),
      *,
      mode : Ktx2Mode | String = Ktx2Mode::Auto,
      is_data : Bool = false,
      quality : Int32 = 85,
      rdo : Bool = true,
      threads : Int32 = 4,
      effort : Int32 = -1,
    ) : Bytes
      parsed_mode = mode.is_a?(Ktx2Mode) ? mode : Ktx2Mode.parse(mode)
      if parsed_mode.hdr?
        raise ValidationError.new("KTX2 mode '#{parsed_mode.label}' requires HDR float image input (use BasisU.encode_ktx2_hdr)")
      end
      raise ValidationError.new("KTX2 custom-mip encoding requires at least one mip level") if mips.empty?

      base_w = mips[0].width
      base_h = mips[0].height
      num_levels = mips.size
      ptrs = Slice(UInt8*).new(num_levels, Pointer(UInt8).null)
      widths = Slice(Int32).new(num_levels)
      heights = Slice(Int32).new(num_levels)

      mips.each_with_index do |img, lvl|
        validate_rgba_image(img, "KTX2 mip #{lvl}")
        expected_w = ::Math.max(1, base_w >> lvl)
        expected_h = ::Math.max(1, base_h >> lvl)
        if img.width != expected_w || img.height != expected_h
          raise ValidationError.new("KTX2 mip #{lvl} dimensions #{img.width}x#{img.height} do not match expected #{expected_w}x#{expected_h}")
        end
        ptrs[lvl] = img.pixels.to_unsafe
        widths[lvl] = img.width.to_i32
        heights[lvl] = img.height.to_i32
      end

      native_mode = parsed_mode.native_mode_id(is_data)
      is_srgb = !is_data
      eff = effort >= 0 ? effort.clamp(0, 10).to_i32 : -1_i32

      out_len = LibC::SizeT.new(0)
      ptr = LibBasisu.facet_basisu_encode_ktx2_mips(
        ptrs.to_unsafe,
        widths.to_unsafe,
        heights.to_unsafe,
        num_levels.to_i32,
        native_mode.to_i32,
        is_srgb ? 1_i32 : 0_i32,
        quality.clamp(1, 100).to_i32,
        eff,
        rdo ? 1_i32 : 0_i32,
        threads.clamp(1, 64).to_i32,
        pointerof(out_len)
      )
      copy_and_free_ktx2(ptr, out_len, "#{base_w}x#{base_h} (#{num_levels} mips)")
    end

    def self.encode_blocks(
      mip_levels : Array(Array(NativeImage::DecodedRGBA)),
      *,
      format : String,
      quality : Int32 = 90,
      threads : Int32 = 4,
    ) : Array(Array(Bytes))
      format_id, bytes_per_block = parse_block_format(format)
      raise ValidationError.new("Block encoding requires at least one mip level") if mip_levels.empty?

      num_levels = mip_levels.size
      num_faces = mip_levels[0].size
      unless num_faces == 1 || num_faces == 6
        raise ValidationError.new("Block encoding supports 1 (2D) or 6 (cubemap) faces, got #{num_faces}")
      end

      base_w = mip_levels[0][0].width
      base_h = mip_levels[0][0].height
      ptrs = Slice(UInt8*).new(num_levels * num_faces, Pointer(UInt8).null)
      widths = Slice(Int32).new(num_levels)
      heights = Slice(Int32).new(num_levels)
      level_sizes = Array(Int64).new(num_levels, 0_i64)
      expected_total = 0_i64

      mip_levels.each_with_index do |faces, lvl|
        if faces.size != num_faces
          raise ValidationError.new("Block encoding mip level #{lvl} has #{faces.size} faces, expected #{num_faces}")
        end
        exp_w = ::Math.max(1, base_w >> lvl)
        exp_h = ::Math.max(1, base_h >> lvl)
        widths[lvl] = exp_w.to_i32
        heights[lvl] = exp_h.to_i32

        bx = (exp_w.to_i64 + 3_i64) // 4_i64
        by = (exp_h.to_i64 + 3_i64) // 4_i64
        lvl_bytes = bx * by * bytes_per_block.to_i64
        level_sizes[lvl] = lvl_bytes
        expected_total += lvl_bytes * num_faces.to_i64

        faces.each_with_index do |img, face|
          validate_rgba_image(img, "Block encoding mip #{lvl} face #{face}")
          if img.width != exp_w || img.height != exp_h
            raise ValidationError.new("Block encoding mip #{lvl} face #{face} dimensions #{img.width}x#{img.height} do not match expected #{exp_w}x#{exp_h}")
          end
          ptrs[lvl * num_faces + face] = img.pixels.to_unsafe
        end
      end

      out_len = LibC::SizeT.new(0)
      ptr = LibBasisu.facet_basisu_encode_blocks(
        ptrs.to_unsafe,
        widths.to_unsafe,
        heights.to_unsafe,
        num_levels.to_i32,
        num_faces.to_i32,
        format_id,
        quality.clamp(1, 100).to_i32,
        threads.clamp(1, 64).to_i32,
        pointerof(out_len)
      )
      if ptr.null? || out_len.to_i64 != expected_total
        LibBasisu.facet_basisu_free(ptr.as(Void*)) unless ptr.null?
        raise ParseError.new("Failed to encode #{format} blocks (#{base_w}x#{base_h}, #{num_levels} mips, #{num_faces} faces)")
      end

      begin
        offset = 0_i64
        Array(Array(Bytes)).new(num_levels) do |lvl|
          lvl_bytes = level_sizes[lvl]
          Array(Bytes).new(num_faces) do
            out_bytes = Bytes.new(lvl_bytes)
            out_bytes.copy_from(ptr + offset, lvl_bytes.to_i32)
            offset += lvl_bytes
            out_bytes
          end
        end
      ensure
        LibBasisu.facet_basisu_free(ptr.as(Void*))
      end
    end

    def self.encode_ktx2_hdr(
      mip_levels : Array(Array(HdrImage)),
      *,
      mode : Ktx2Mode | String = Ktx2Mode::UastcHdr4x4,
      quality : Int32 = 85,
      effort : Int32 = -1,
      gen_mips : Bool = true,
      threads : Int32 = 4,
    ) : Bytes
      parsed_mode = mode.is_a?(Ktx2Mode) ? mode : Ktx2Mode.parse(mode)
      unless parsed_mode.hdr?
        raise ValidationError.new("HDR KTX2 encoding requires uastc_hdr_4x4 or uastc_hdr_6x6i (got '#{parsed_mode.label}')")
      end
      raise ValidationError.new("HDR KTX2 encoding requires at least one mip level") if mip_levels.empty?

      num_levels = mip_levels.size
      num_faces = mip_levels[0].size
      unless num_faces == 1 || num_faces == 6
        raise ValidationError.new("HDR KTX2 encoding supports 1 (2D) or 6 (cubemap) faces, got #{num_faces}")
      end

      mip_levels.each_with_index do |faces, lvl|
        if faces.size != num_faces
          raise ValidationError.new("HDR KTX2 mip level #{lvl} has #{faces.size} faces, expected #{num_faces}")
        end
        exp_w = faces[0].width
        exp_h = faces[0].height
        faces.each do |face|
          if face.width != exp_w || face.height != exp_h
            raise ValidationError.new("HDR KTX2 faces at mip level #{lvl} must have identical dimensions")
          end
        end
      end

      ptrs = Slice(LibC::Float*).new(num_levels * num_faces, Pointer(LibC::Float).null)
      widths = Slice(Int32).new(num_levels)
      heights = Slice(Int32).new(num_levels)

      num_levels.times do |lvl|
        widths[lvl] = mip_levels[lvl][0].width.to_i32
        heights[lvl] = mip_levels[lvl][0].height.to_i32
        num_faces.times do |face|
          ptrs[lvl * num_faces + face] = mip_levels[lvl][face].pixels.to_unsafe.as(LibC::Float*)
        end
      end

      eff = effort >= 0 ? effort.clamp(0, 10).to_i32 : -1_i32
      out_len = LibC::SizeT.new(0)
      ptr = LibBasisu.facet_basisu_encode_ktx2_hdr(
        ptrs.to_unsafe,
        widths.to_unsafe,
        heights.to_unsafe,
        num_levels.to_i32,
        num_faces.to_i32,
        parsed_mode.native_mode_id(true).to_i32,
        quality.clamp(1, 100).to_i32,
        eff,
        gen_mips ? 1_i32 : 0_i32,
        threads.clamp(1, 64).to_i32,
        pointerof(out_len)
      )
      copy_and_free_ktx2(ptr, out_len, "#{widths[0]}x#{heights[0]} HDR")
    end

    private def self.parse_block_format(format : String) : {Int32, Int32}
      case format.strip.downcase
      when "bc7"             then {0_i32, 16}
      when "bc7_srgb"        then {1_i32, 16}
      when "etc2_rgb8"       then {2_i32, 8}
      when "etc2_rgb8_srgb"  then {3_i32, 8}
      when "etc2_rgba8"      then {4_i32, 16}
      when "etc2_rgba8_srgb" then {5_i32, 16}
      else
        raise ValidationError.new(
          "Unsupported block format '#{format}' (expected bc7, bc7_srgb, etc2_rgb8, etc2_rgb8_srgb, etc2_rgba8, or etc2_rgba8_srgb)"
        )
      end
    end

    private def self.validate_rgba_image(img : NativeImage::DecodedRGBA, label : String) : Nil
      expected = img.width.to_i64 * img.height.to_i64 * 4_i64
      if img.width <= 0 || img.height <= 0 || img.pixels.size.to_i64 != expected
        raise ValidationError.new("Invalid RGBA image buffer for #{label} (#{img.width}x#{img.height}, #{img.pixels.size} bytes)")
      end
    end

    private def self.copy_and_free_ktx2(ptr : UInt8*, out_len : LibC::SizeT, desc : String) : Bytes
      if ptr.null? || out_len == 0
        LibBasisu.facet_basisu_free(ptr.as(Void*)) unless ptr.null?
        raise ParseError.new("Failed to encode KTX2 image (#{desc})")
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
