module Facet
  module Glob
    def self.match?(pattern : String, path : String) : Bool
      norm_path = path.gsub('\\', '/')
      norm_pat = pattern.gsub('\\', '/')

      target = norm_pat.includes?('/') ? norm_path : File.basename(norm_path)
      regex_str = String.build do |io|
        if norm_pat.starts_with?('/')
          io << '^'
        elsif norm_pat.includes?('/') && !norm_pat.starts_with?("**/")
          io << "(?:^|/)"
        else
          io << '^'
        end

        i = 0
        while i < norm_pat.size
          c = norm_pat[i]
          if c == '*'
            if i + 1 < norm_pat.size && norm_pat[i + 1] == '*'
              if i + 2 < norm_pat.size && norm_pat[i + 2] == '/'
                io << "(?:.*/)?"
                i += 3
                next
              else
                io << ".*"
                i += 2
                next
              end
            else
              io << "[^/]*"
            end
          elsif c == '?'
            io << "[^/]"
          else
            io << Regex.escape(c.to_s)
          end
          i += 1
        end
        io << '$'
      end

      Regex.new(regex_str).matches?(target)
    end
  end
end
