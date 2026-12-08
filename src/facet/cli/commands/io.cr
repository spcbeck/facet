module Facet
  module CLI
    private def self.run_pack(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet pack <input.gltf> -o <output.glb> [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb path") { |v| output_path = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for pack: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end

      if err = parse_err
        stderr.puts err
        return 2
      end

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet pack <input.gltf> -o <output.glb> [--json]"
        return 2
      end

      res = Facet.pack(positional[0], dest)
      if json_mode
        stdout.puts res.to_json
      else
        stdout.puts "Packed #{res.input} -> #{res.output}"
        stdout.puts "  Output size:     #{format_bytes(res.output_bytes)} (#{res.output_bytes} B)"
        stdout.puts "  Buffers merged:  #{res.buffers_merged}"
        stdout.puts "  Images embedded: #{res.images_embedded}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Pack failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_unpack(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet unpack <input.glb> -o <output.gltf> [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .gltf path") { |v| output_path = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for unpack: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end

      if err = parse_err
        stderr.puts err
        return 2
      end

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet unpack <input.glb> -o <output.gltf> [--json]"
        return 2
      end

      res = Facet.unpack(positional[0], dest)
      if json_mode
        stdout.puts res.to_json
      else
        stdout.puts "Unpacked #{res.input} -> #{res.output}"
        stdout.puts "  Binary buffer:    #{res.bin_file || "(none)"}"
        stdout.puts "  Extracted images: #{res.extracted_images.size}"
        res.extracted_images.each { |img| stdout.puts "    - #{img}" }
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Unpack failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_extract(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_dir : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet extract <file> -o <dir> [--json]"
        opts.on("-o DIR", "--output=DIR", "Output directory for extracted images") { |v| output_dir = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for extract: #{flag}" }
        opts.missing_option { |flag| parse_err ||= "Missing argument for option: #{flag}" }
      end
      parser.parse(args)

      if show_help
        stdout.puts parser
        return 0
      end

      if err = parse_err
        stderr.puts err
        return 2
      end

      dir = output_dir
      if positional.size != 1 || dir.nil? || dir.empty?
        stderr.puts "Usage: facet extract <file> -o <dir> [--json]"
        return 2
      end

      res = Facet.extract(positional[0], dir)
      if json_mode
        stdout.puts res.to_json
      else
        stdout.puts "Extracted #{res.images.size} image(s) from #{res.input} -> #{res.output_dir}"
        res.images.each do |img|
          dims = (img.width && img.height) ? "#{img.width}x#{img.height}" : "?x?"
          stdout.puts "  [#{img.index}] #{img.path} (#{img.mime_type}, #{dims}, #{format_bytes(img.byte_size)})"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Extract failed", json_mode == true, stdout, stderr)
      1
    end
  end
end
