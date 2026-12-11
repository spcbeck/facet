module Facet
  enum ImageFormat
    Png
    Jpeg
    Webp
    Ktx2

    def self.parse(str : String, *, allow_ktx2 : Bool = true) : self
      case str.downcase
      when "png"
        Png
      when "jpeg", "jpg"
        Jpeg
      when "webp"
        Webp
      when "ktx2"
        if allow_ktx2
          Ktx2
        else
          raise ValidationError.new("Unsupported image format '#{str}' (expected png, jpeg, or webp)")
        end
      else
        expected = allow_ktx2 ? "png, jpeg, webp, or ktx2" : "png, jpeg, or webp"
        raise ValidationError.new("Unsupported image format '#{str}' (expected #{expected})")
      end
    end

    def self.from_mime?(mime : String) : self?
      case mime.downcase
      when "image/png"
        Png
      when "image/jpeg", "image/jpg"
        Jpeg
      when "image/webp"
        Webp
      when "image/ktx2"
        Ktx2
      end
    end

    def self.from_extension(ext : String) : self
      case ext.downcase
      when ".jpg", ".jpeg"
        Jpeg
      when ".webp"
        Webp
      when ".ktx2"
        Ktx2
      else
        Png
      end
    end

    def mime_type : String
      case self
      when Png  then "image/png"
      when Jpeg then "image/jpeg"
      when Webp then "image/webp"
      when Ktx2 then "image/ktx2"
      else           "image/png"
      end
    end

    def extension : String
      case self
      when Png  then ".png"
      when Jpeg then ".jpg"
      when Webp then ".webp"
      when Ktx2 then ".ktx2"
      else           ".png"
      end
    end
  end

  enum ResizeFilter : Int32
    Lanczos  = 0
    Bilinear = 1
    Bicubic  = 2
    Nearest  = 3

    def self.parse(str : String) : self
      case str.downcase
      when "lanczos"  then Lanczos
      when "bilinear" then Bilinear
      when "bicubic"  then Bicubic
      when "nearest"  then Nearest
      else
        raise ValidationError.new("Unsupported resize filter '#{str}' (expected lanczos, bilinear, bicubic, or nearest)")
      end
    end

    def self.parse_or_default(str : String, default : self = Lanczos) : self
      case str.downcase
      when "lanczos"  then Lanczos
      when "bilinear" then Bilinear
      when "bicubic"  then Bicubic
      when "nearest"  then Nearest
      else                 default
      end
    end

    def filter_id : Int32
      value
    end
  end

  enum Ktx2Mode
    Auto
    Uastc
    Etc1s
    Xuastc4x4
    Xuastc5x4
    Xuastc5x5
    Xuastc6x5
    Xuastc6x6
    Xuastc8x5
    Xuastc8x6
    Xuastc10x5
    Xuastc10x6
    Xuastc8x8
    Xuastc10x8
    Xuastc10x10
    Xuastc12x10
    Xuastc12x12
    UastcHdr4x4
    UastcHdr6x6i

    def self.parse(str : String) : self
      case str.strip.downcase
      when "auto"                            then Auto
      when "uastc"                           then Uastc
      when "etc1s"                           then Etc1s
      when "xuastc", "xuastc_6x6"            then Xuastc6x6
      when "xuastc_4x4"                      then Xuastc4x4
      when "xuastc_5x4"                      then Xuastc5x4
      when "xuastc_5x5"                      then Xuastc5x5
      when "xuastc_6x5"                      then Xuastc6x5
      when "xuastc_8x5"                      then Xuastc8x5
      when "xuastc_8x6"                      then Xuastc8x6
      when "xuastc_10x5"                     then Xuastc10x5
      when "xuastc_10x6"                     then Xuastc10x6
      when "xuastc_8x8"                      then Xuastc8x8
      when "xuastc_10x8"                     then Xuastc10x8
      when "xuastc_10x10"                    then Xuastc10x10
      when "xuastc_12x10"                    then Xuastc12x10
      when "xuastc_12x12"                    then Xuastc12x12
      when "uastc_hdr", "uastc_hdr_4x4"      then UastcHdr4x4
      when "uastc_hdr_6x6i", "uastc_hdr_6x6" then UastcHdr6x6i
      else
        raise ValidationError.new(
          "Unsupported ktx2_mode '#{str}' (expected auto, uastc, etc1s, xuastc[_WxH], uastc_hdr_4x4, or uastc_hdr_6x6i)"
        )
      end
    end

    def label : String
      case self
      in Auto         then "auto"
      in Uastc        then "uastc"
      in Etc1s        then "etc1s"
      in Xuastc4x4    then "xuastc_4x4"
      in Xuastc5x4    then "xuastc_5x4"
      in Xuastc5x5    then "xuastc_5x5"
      in Xuastc6x5    then "xuastc_6x5"
      in Xuastc6x6    then "xuastc_6x6"
      in Xuastc8x5    then "xuastc_8x5"
      in Xuastc8x6    then "xuastc_8x6"
      in Xuastc10x5   then "xuastc_10x5"
      in Xuastc10x6   then "xuastc_10x6"
      in Xuastc8x8    then "xuastc_8x8"
      in Xuastc10x8   then "xuastc_10x8"
      in Xuastc10x10  then "xuastc_10x10"
      in Xuastc12x10  then "xuastc_12x10"
      in Xuastc12x12  then "xuastc_12x12"
      in UastcHdr4x4  then "uastc_hdr_4x4"
      in UastcHdr6x6i then "uastc_hdr_6x6i"
      end
    end

    def hdr? : Bool
      self == UastcHdr4x4 || self == UastcHdr6x6i
    end

    def xuastc? : Bool
      case self
      when Xuastc4x4, Xuastc5x4, Xuastc5x5, Xuastc6x5, Xuastc6x6,
           Xuastc8x5, Xuastc8x6, Xuastc10x5, Xuastc10x6, Xuastc8x8,
           Xuastc10x8, Xuastc10x10, Xuastc12x10, Xuastc12x12
        true
      else
        false
      end
    end

    def uastc?(is_data : Bool) : Bool
      case self
      when Etc1s then false
      when Auto  then is_data
      else            true
      end
    end

    def native_mode_id(is_data : Bool = false) : Int32
      case self
      in Auto         then is_data ? 1 : 0
      in Etc1s        then 0
      in Uastc        then 1
      in Xuastc4x4    then 2
      in Xuastc5x4    then 3
      in Xuastc5x5    then 4
      in Xuastc6x5    then 5
      in Xuastc6x6    then 6
      in Xuastc8x5    then 7
      in Xuastc8x6    then 8
      in Xuastc10x5   then 9
      in Xuastc10x6   then 10
      in Xuastc8x8    then 11
      in Xuastc10x8   then 12
      in Xuastc10x10  then 13
      in Xuastc12x10  then 14
      in Xuastc12x12  then 15
      in UastcHdr4x4  then 20
      in UastcHdr6x6i then 21
      end
    end
  end
end
