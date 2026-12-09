module Facet
  module CLI
    private def self.run_pack(args : Array(String), stdout : IO, stderr : IO) : Int32
      external_dir : String? = nil
      pixel_hash = false
      link_only = false

      cmd = CommandParser.new("pack", "Usage: facet pack <input.gltf> -o <output.glb> [options]")
      cmd.add_output("Output .glb path")
      cmd.parser.on("--external-dir DIR", "Keep/link matching textures as external URIs relative to output instead of embedding") { |v| external_dir = v }
      cmd.parser.on("--pixel-hash", "Match images against --external-dir using decoded RGBA8 pixel hash") { pixel_hash = true }
      cmd.parser.on("--link-only", "Only externalize images that match an existing file in --external-dir; embed others") { link_only = true }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet pack <input.gltf> -o <output.glb> [--external-dir DIR] [--pixel-hash] [--link-only] [--json]"
        return 2
      end

      res = Facet.pack(positional[0], dest, external_dir: external_dir, pixel_hash: pixel_hash, link_only: link_only)
      if cmd.json_mode?
        stdout.puts res.to_json
      else
        stdout.puts "Packed #{res.input} -> #{res.output}"
        stdout.puts "  Output size:     #{format_bytes(res.output_bytes)} (#{res.output_bytes} B)"
        stdout.puts "  Buffers merged:  #{res.buffers_merged}"
        stdout.puts "  Images embedded: #{res.images_embedded}"
        if res.images_linked > 0 || res.images_externalized > 0
          stdout.puts "  Images external: linked=#{res.images_linked}, extracted=#{res.images_externalized}"
        end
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
      materials = [] of String
      slots = [] of String
      format = "keep"
      quality = 90
      lossless = false

      cmd = CommandParser.new("extract", "Usage: facet extract <file> -o <dir> [options]")
      cmd.parser.on("-o DIR", "--output=DIR", "Output directory for extracted images") { |v| output_dir = v }
      cmd.parser.on("--material GLOB", "Filter images by material name glob (repeatable)") { |v| materials << v }
      cmd.parser.on("--slot SLOT", "Filter by material slot: basecolor, orm, normal, emissive (repeatable)") { |v| slots << v }
      cmd.parser.on("--format FMT", "Output format: keep, png, webp (default: keep)") { |v| format = v }
      cmd.parser.on("--quality Q", "WebP quality 1..100 when --format webp (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.parser.on("--lossless", "Encode WebP output losslessly when --format webp") { lossless = true }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dir = output_dir
      positional = cmd.positional
      if positional.size != 1 || dir.nil? || dir.empty?
        stderr.puts "Usage: facet extract <file> -o <dir> [--material GLOB] [--slot SLOT] [--format keep|png|webp] [--json]"
        return 2
      end

      opts = Packer::ExtractOptions.new(
        materials: materials,
        slots: slots,
        format: format,
        quality: quality,
        lossless: lossless
      )
      res = Facet.extract(positional[0], dir, opts)
      if cmd.json_mode?
        stdout.puts res.to_json
      else
        stdout.puts "Extracted #{res.images.size} image(s) from #{res.input} -> #{res.output_dir}"
        res.images.each do |img|
          dims = (img.width && img.height) ? "#{img.width}x#{img.height}" : "?x?"
          slot_note = img.slots.empty? ? "" : " slots=#{img.slots.join(",")}"
          stdout.puts "  [#{img.index}] #{img.path} (#{img.mime_type}, #{dims}, #{format_bytes(img.byte_size)}#{slot_note})"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Extract failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_externalize_images(args : Array(String), stdout : IO, stderr : IO) : Int32
      in_place = false
      external_dir : String? = nil
      pixel_hash = false
      link_only = false
      format = "keep"
      quality = 90
      lossless = false
      materials = [] of String
      slots = [] of String

      cmd = CommandParser.new("externalize-images", "Usage: facet externalize-images <input> (-o <output> | --in-place) [options]")
      cmd.add_output
      cmd.parser.on("--in-place", "Atomically overwrite input file in place") { in_place = true }
      cmd.parser.on("--external-dir DIR", "Directory of shared external textures to link against (or extract into)") { |v| external_dir = v }
      cmd.parser.on("--pixel-hash", "Match embedded images against --external-dir via decoded RGBA8 pixel hash") { pixel_hash = true }
      cmd.parser.on("--link-only", "Only externalize images matching an existing file in --external-dir; keep unmatched embedded") { link_only = true }
      cmd.parser.on("--format FMT", "Transcode newly extracted images: keep, png, webp (default: keep)") { |v| format = v }
      cmd.parser.on("--quality Q", "WebP quality 1..100 when --format webp (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.parser.on("--lossless", "Encode WebP output losslessly when --format webp") { lossless = true }
      cmd.parser.on("--material GLOB", "Filter images by material name glob (repeatable)") { |v| materials << v }
      cmd.parser.on("--slot SLOT", "Filter by material slot: basecolor, orm, normal, emissive (repeatable)") { |v| slots << v }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || (!in_place && (dest.nil? || dest.empty?)) || (in_place && !dest.nil?)
        stderr.puts "Usage: facet externalize-images <input> (-o <output> | --in-place) [--external-dir DIR] [--pixel-hash] [--link-only] [--json]"
        return 2
      end

      out_file = in_place ? positional[0] : dest
      unless out_file
        stderr.puts "Usage: facet externalize-images <input> (-o <output> | --in-place) [options]"
        return 2
      end

      opts = Transforms::ExternalizeImagesOptions.new(
        external_dir: external_dir,
        pixel_hash: pixel_hash,
        link_only: link_only,
        format: format,
        quality: quality,
        lossless: lossless,
        materials: materials,
        slots: slots
      )
      rep = Facet.externalize_images(positional[0], out_file, opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "Externalized images #{rep.input} -> #{rep.output}"
        stdout.puts "  Linked: #{rep.images_linked} | Extracted: #{rep.images_extracted} | Kept embedded: #{rep.images_kept_embedded}"
        stdout.puts "  Size:   #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)} (saved #{format_bytes(rep.saved_bytes)})"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "externalize-images failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
