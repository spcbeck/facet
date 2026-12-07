module Facet
  struct ImageInfo
    getter mime_type : String
    getter width : Int32?
    getter height : Int32?
    getter byte_size : Int64
    getter estimated_vram_bytes : Int64?
    getter? power_of_two : Bool?

    PNG_SIGNATURE  = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    KTX2_SIGNATURE = Bytes[0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]

    def initialize(
      @mime_type : String,
      @width : Int32?,
      @height : Int32?,
      @byte_size : Int64,
      @estimated_vram_bytes : Int64?,
      @power_of_two : Bool?,
    )
    end

    def self.inspect(bytes : Bytes, fallback_mime : String? = nil) : ImageInfo
      byte_size = bytes.size.to_i64
      mime, width, height = sniff(bytes, fallback_mime)

      vram : Int64? = nil
      pot : Bool? = nil

      if w = width
        if h = height
          pot = power_of_two_dim?(w) && power_of_two_dim?(h)
          vram = if mime == "image/ktx2"
                   byte_size
                 else
                   w.to_i64 * h.to_i64 * 4_i64
                 end
        end
      elsif mime == "image/ktx2"
        vram = byte_size
      end

      new(mime, width, height, byte_size, vram, pot)
    end

    def self.extension_for_mime(mime : String?) : String
      case mime
      when "image/png"
        ".png"
      when "image/jpeg", "image/jpg"
        ".jpg"
      when "image/webp"
        ".webp"
      when "image/ktx2"
        ".ktx2"
      else
        ".bin"
      end
    end

    def self.mime_for_extension(ext : String) : String?
      case ext.downcase
      when ".png"
        "image/png"
      when ".jpg", ".jpeg"
        "image/jpeg"
      when ".webp"
        "image/webp"
      when ".ktx2"
        "image/ktx2"
      end
    end

    private def self.power_of_two_dim?(n : Int32) : Bool
      n > 0 && (n & (n - 1)) == 0
    end

    private def self.sniff(bytes : Bytes, fallback_mime : String?) : {String, Int32?, Int32?}
      if bytes.size >= 8 && bytes[0, 8] == PNG_SIGNATURE
        w, h = parse_png(bytes)
        return {"image/png", w, h}
      end

      if bytes.size >= 2 && bytes[0] == 0xFF_u8 && bytes[1] == 0xD8_u8
        w, h = parse_jpeg(bytes)
        return {"image/jpeg", w, h}
      end

      if bytes.size >= 12 && bytes[0, 4] == "RIFF".to_slice && bytes[8, 4] == "WEBP".to_slice
        w, h = parse_webp(bytes)
        return {"image/webp", w, h}
      end

      if bytes.size >= 12 && bytes[0, 12] == KTX2_SIGNATURE
        w, h = parse_ktx2(bytes)
        return {"image/ktx2", w, h}
      end

      {fallback_mime || "application/octet-stream", nil, nil}
    end

    private def self.parse_png(bytes : Bytes) : {Int32?, Int32?}
      return {nil, nil} if bytes.size < 24
      w = IO::ByteFormat::BigEndian.decode(UInt32, bytes[16, 4])
      h = IO::ByteFormat::BigEndian.decode(UInt32, bytes[20, 4])
      return {nil, nil} if w == 0 || h == 0 || w > Int32::MAX || h > Int32::MAX
      {w.to_i32, h.to_i32}
    end

    private def self.parse_jpeg(bytes : Bytes) : {Int32?, Int32?}
      pos = 2
      len = bytes.size
      while pos < len
        # Skip non-0xFF bytes until marker prefix, then skip 0xFF fill bytes
        while pos < len && bytes[pos] != 0xFF_u8
          pos += 1
        end
        while pos < len && bytes[pos] == 0xFF_u8
          pos += 1
        end
        break if pos >= len

        marker = bytes[pos]
        pos += 1

        # Standalone markers without length
        next if marker == 0x00_u8 || marker == 0x01_u8 || (marker >= 0xD0_u8 && marker <= 0xD7_u8) || marker == 0xD8_u8
        break if marker == 0xD9_u8 || marker == 0xDA_u8 # EOI or SOS (scan data follows)

        # SOF markers carrying frame dimensions
        if sof_marker?(marker)
          # Layout after marker: length(2), precision(1), height(2), width(2)
          return {nil, nil} if pos + 7 > len
          h = IO::ByteFormat::BigEndian.decode(UInt16, bytes[pos + 3, 2]).to_i32
          w = IO::ByteFormat::BigEndian.decode(UInt16, bytes[pos + 5, 2]).to_i32
          return {nil, nil} if w == 0 || h == 0
          return {w, h}
        end

        break if pos + 2 > len
        seg_len = IO::ByteFormat::BigEndian.decode(UInt16, bytes[pos, 2]).to_i32
        break if seg_len < 2 || pos + seg_len > len
        pos += seg_len
      end
      {nil, nil}
    end

    private def self.sof_marker?(marker : UInt8) : Bool
      case marker
      when 0xC0_u8..0xC3_u8, 0xC5_u8..0xC7_u8, 0xC9_u8..0xCB_u8, 0xCD_u8..0xCF_u8
        true
      else
        false
      end
    end

    private def self.parse_webp(bytes : Bytes) : {Int32?, Int32?}
      return {nil, nil} if bytes.size < 20
      chunk = bytes[12, 4]
      if chunk == "VP8 ".to_slice
        return {nil, nil} if bytes.size < 30
        return {nil, nil} unless bytes[23] == 0x9D_u8 && bytes[24] == 0x01_u8 && bytes[25] == 0x2A_u8
        w = (IO::ByteFormat::LittleEndian.decode(UInt16, bytes[26, 2]) & 0x3FFF_u16).to_i32
        h = (IO::ByteFormat::LittleEndian.decode(UInt16, bytes[28, 2]) & 0x3FFF_u16).to_i32
        return {w, h}
      elsif chunk == "VP8L".to_slice
        return {nil, nil} if bytes.size < 25
        return {nil, nil} unless bytes[20] == 0x2F_u8
        bits = IO::ByteFormat::LittleEndian.decode(UInt32, bytes[21, 4])
        w = (bits & 0x3FFF_u32).to_i32 + 1
        h = ((bits >> 14) & 0x3FFF_u32).to_i32 + 1
        return {w, h}
      elsif chunk == "VP8X".to_slice
        return {nil, nil} if bytes.size < 30
        w = (bytes[24].to_i32 | (bytes[25].to_i32 << 8) | (bytes[26].to_i32 << 16)) + 1
        h = (bytes[27].to_i32 | (bytes[28].to_i32 << 8) | (bytes[29].to_i32 << 16)) + 1
        return {w, h}
      end
      {nil, nil}
    end

    private def self.parse_ktx2(bytes : Bytes) : {Int32?, Int32?}
      return {nil, nil} if bytes.size < 28
      w = IO::ByteFormat::LittleEndian.decode(UInt32, bytes[20, 4])
      h = IO::ByteFormat::LittleEndian.decode(UInt32, bytes[24, 4])
      return {nil, nil} if w == 0 || w > Int32::MAX || h > Int32::MAX
      # 1D textures can report pixelHeight == 0 in KTX2, treat 0 as 1 if width > 0? No, keep nil or 1?
      # In glTF textures are 2D so h > 0 normally; if h == 0 return nil.
      return {nil, nil} if h == 0
      {w.to_i32, h.to_i32}
    end
  end
end
