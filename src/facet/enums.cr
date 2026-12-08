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

    def self.parse(str : String) : self
      case str.downcase
      when "auto"  then Auto
      when "uastc" then Uastc
      when "etc1s" then Etc1s
      else
        raise ValidationError.new("Unsupported ktx2_mode '#{str}' (expected auto, uastc, or etc1s)")
      end
    end

    def uastc?(is_data : Bool) : Bool
      case self
      when Uastc then true
      when Etc1s then false
      else            is_data
      end
    end
  end
end
