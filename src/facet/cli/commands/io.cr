module Facet
  module CLI
    private def self.run_pack(args : Array(String), stdout : IO, stderr : IO) : Int32
      cmd = CommandParser.new("pack", "Usage: facet pack <input.gltf> -o <output.glb> [--json]")
      cmd.add_output("Output .glb path")
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet pack <input.gltf> -o <output.glb> [--json]"
        return 2
      end

      res = Facet.pack(positional[0], dest)
      if cmd.json_mode?
        stdout.puts res.to_json
      else
        stdout.puts "Packed #{res.input} -> #{res.output}"
        stdout.puts "  Output size:     #{format_bytes(res.output_bytes)} (#{res.output_bytes} B)"
        stdout.puts "  Buffers merged:  #{res.buffers_merged}"
        stdout.puts "  Images embedded: #{res.images_embedded}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Pack failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_unpack(args : Array(String), stdout : IO, stderr : IO) : Int32
      cmd = CommandParser.new("unpack", "Usage: facet unpack <input.glb> -o <output.gltf> [--json]")
      cmd.add_output("Output .gltf path")
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet unpack <input.glb> -o <output.gltf> [--json]"
        return 2
      end

      res = Facet.unpack(positional[0], dest)
      if cmd.json_mode?
        stdout.puts res.to_json
      else
        stdout.puts "Unpacked #{res.input} -> #{res.output}"
        stdout.puts "  Binary buffer:    #{res.bin_file || "(none)"}"
        stdout.puts "  Extracted images: #{res.extracted_images.size}"
        res.extracted_images.each { |img| stdout.puts "    - #{img}" }
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Unpack failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_extract(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_dir : String? = nil
      cmd = CommandParser.new("extract", "Usage: facet extract <file> -o <dir> [--json]")
      cmd.parser.on("-o DIR", "--output=DIR", "Output directory for extracted images") { |v| output_dir = v }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dir = output_dir
      positional = cmd.positional
      if positional.size != 1 || dir.nil? || dir.empty?
        stderr.puts "Usage: facet extract <file> -o <dir> [--json]"
        return 2
      end

      res = Facet.extract(positional[0], dir)
      if cmd.json_mode?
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
      emit_error(ex.message || "Extract failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
