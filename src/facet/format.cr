module Facet
  module Format
    def self.bytes(bytes : Int64) : String
      sign = bytes < 0 ? "-" : ""
      abs_b = bytes < 0 ? -bytes.to_f64 : bytes.to_f64
      if abs_b < 1024.0
        "#{bytes} B"
      elsif abs_b < 1024.0 * 1024.0
        "#{sign}#{(abs_b / 1024.0).round(2)} KiB"
      elsif abs_b < 1024.0 * 1024.0 * 1024.0
        "#{sign}#{(abs_b / (1024.0 * 1024.0)).round(2)} MiB"
      else
        "#{sign}#{(abs_b / (1024.0 * 1024.0 * 1024.0)).round(2)} GiB"
      end
    end

    def self.round(val : Float64, digits : Int32) : Float64
      return 0.0 unless val.finite?
      scale = 10.0 ** digits
      (val * scale).round / scale
    end
  end
end
