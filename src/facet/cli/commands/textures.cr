module Facet
  module CLI
    private def self.run_resize(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      max_size : Int32? = nil
      format : String? = nil
      quality = 85
      filter = "lanczos"
      pow2 = false
      lossless = false
      lossless_data = false
      ktx2_mode = "auto"
      color_max_size : Int32? = nil
      normal_max_size : Int32? = nil
      orm_max_size : Int32? = nil
      emissive_max_size : Int32? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet resize <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--max-size PX", "Maximum texture width or height in pixels") do |v|
          val = v.to_i32?
          if val && val > 0
            max_size = val
          else
            parse_err = "Invalid --max-size value: #{v}"
          end
        end
        opts.on("--format FMT", "Convert image format (png, jpeg, webp, ktx2)") { |v| format = v }
        opts.on("--quality Q", "JPEG/WebP quality 1..100 (default: 85)") do |v|
          val = v.to_i32?
          if val && val >= 1 && val <= 100
            quality = val
          else
            parse_err = "Invalid --quality value: #{v}"
          end
        end
        opts.on("--filter NAME", "Resampling filter: lanczos, bilinear, bicubic, nearest (default: lanczos)") { |v| filter = v }
        opts.on("--pow2", "Floor dimensions to nearest power-of-two") { pow2 = true }
        opts.on("--lossless", "Encode WebP output losslessly for all images") { lossless = true }
        opts.on("--lossless-data", "Encode normal/ORM data textures losslessly in WebP while using --quality for color") { lossless_data = true }
        opts.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s (default: auto)") { |v| ktx2_mode = v }
        opts.on("--color-max-size PX", "Cap baseColorTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            color_max_size = val
          else
            parse_err ||= "Invalid --color-max-size value: #{v}"
          end
        end
        opts.on("--normal-max-size PX", "Cap normalTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            normal_max_size = val
          else
            parse_err ||= "Invalid --normal-max-size value: #{v}"
          end
        end
        opts.on("--orm-max-size PX", "Cap occlusion/metallicRoughness texture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            orm_max_size = val
          else
            parse_err ||= "Invalid --orm-max-size value: #{v}"
          end
        end
        opts.on("--emissive-max-size PX", "Cap emissiveTexture dimensions at PX") do |v|
          val = v.to_i32?
          if val && val > 0
            emissive_max_size = val
          else
            parse_err ||= "Invalid --emissive-max-size value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for resize: #{flag}" }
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
        stderr.puts "Usage: facet resize <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::ResizeOptions.new(
        max_size: max_size,
        format: format,
        quality: quality,
        filter: filter,
        pow2: pow2,
        lossless: lossless,
        lossless_data: lossless_data,
        ktx2_mode: ktx2_mode,
        color_max_size: color_max_size,
        normal_max_size: normal_max_size,
        orm_max_size: orm_max_size,
        emissive_max_size: emissive_max_size
      )
      report = Facet.resize(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Resized #{positional[0]} -> #{dest}"
        stdout.puts "  Images resized: #{report.images_resized}/#{report.images_processed}"
        stdout.puts "  Payload:        #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        report.images.each do |img|
          status = img.changed? ? "#{img.old_width}x#{img.old_height} -> #{img.new_width}x#{img.new_height} (#{img.new_mime})" : "unchanged"
          stdout.puts "    [#{img.index}] #{status} (#{format_bytes(img.old_bytes)} -> #{format_bytes(img.new_bytes)})"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Resize failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_replace_image(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      image_pairs = [] of {String, String}
      renames = Hash(String, String).new
      single_target : String? = nil
      single_with : String? = nil
      single_name : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet replace-image <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--image SPEC", "Replace image by TARGET=FILE (repeatable)") do |v|
          idx = v.index('=')
          if idx && idx > 0 && idx < v.size - 1
            image_pairs << {v[0...idx], v[(idx + 1)..]}
          else
            parse_err ||= "Invalid --image specification '#{v}' (expected TARGET=FILE)"
          end
        end
        opts.on("--target TARGET", "Single image name or index to replace") { |v| single_target = v }
        opts.on("--with FILE", "Replacement image file path (used with --target)") { |v| single_with = v }
        opts.on("--name NAME", "Optional new image name (used with --target)") { |v| single_name = v }
        opts.on("--rename SPEC", "Rename replaced image via TARGET=NEW_NAME (repeatable)") do |v|
          idx = v.index('=')
          if idx && idx > 0 && idx < v.size - 1
            renames[v[0...idx]] = v[(idx + 1)..]
          else
            parse_err ||= "Invalid --rename specification '#{v}' (expected TARGET=NEW_NAME)"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for replace-image: #{flag}" }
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

      if !single_target.nil? || !single_with.nil?
        if single_target.nil? || single_target.try(&.empty?) || single_with.nil? || single_with.try(&.empty?)
          stderr.puts "Usage error: --target and --with must both be provided together."
          return 2
        end
      end

      replacements = [] of Transforms::ImageReplacement
      if (tgt = single_target) && (src_file = single_with)
        replacements << Transforms::ImageReplacement.new(
          target: tgt,
          file_path: src_file,
          new_name: single_name || renames[tgt]?
        )
      end
      image_pairs.each do |pair_tgt, pair_src|
        replacements << Transforms::ImageReplacement.new(
          target: pair_tgt,
          file_path: pair_src,
          new_name: renames[pair_tgt]?
        )
      end

      dest = output_path
      if positional.size != 1 || dest.nil? || dest.empty? || replacements.empty?
        stderr.puts "Usage: facet replace-image <input> -o <output> (--image TARGET=FILE | --target NAME_OR_INDEX --with FILE)"
        return 2
      end

      report = Facet.replace_image(positional[0], dest, Transforms::ReplaceImageOptions.new(replacements))
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Replaced #{report.images_replaced} image(s) in #{positional[0]} -> #{dest}"
        report.replacements.each do |rep|
          old_dims = (rep.old_width && rep.old_height) ? "#{rep.old_width}x#{rep.old_height}" : "?x?"
          new_dims = (rep.new_width && rep.new_height) ? "#{rep.new_width}x#{rep.new_height}" : "?x?"
          label = rep.old_name || "image_#{rep.index}"
          stdout.puts "  [#{rep.index}] #{label}: #{old_dims} #{rep.old_mime} (#{format_bytes(rep.old_bytes)}) -> #{new_dims} #{rep.new_mime} (#{format_bytes(rep.new_bytes)})"
        end
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "replace-image failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_atlas(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      max_size = 4096
      padding = 4
      format = "png"
      quality = 90
      lossless = true
      join = true
      include_untextured = true
      preserve_materials = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet atlas <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--max-size PX", "Maximum atlas width/height in pixels (default: 4096)") do |v|
          val = v.to_i32?
          (val && val >= 64) ? (max_size = val) : (parse_err ||= "Invalid --max-size value: #{v}")
        end
        opts.on("--padding PX", "Edge-extrusion gutter padding per tile in pixels (default: 4)") do |v|
          val = v.to_i32?
          (val && val >= 0) ? (padding = val) : (parse_err ||= "Invalid --padding value: #{v}")
        end
        opts.on("--format FMT", "Atlas image format: png, webp, jpeg (default: png)") { |v| format = v }
        opts.on("--quality Q", "Lossy quality 1..100 when --lossy is set (default: 90)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 100) ? (quality = val) : (parse_err ||= "Invalid --quality value: #{v}")
        end
        opts.on("--lossless", "Encode WebP atlas losslessly (default)") { lossless = true }
        opts.on("--lossy", "Encode WebP baseColor/emissive atlas using --quality") { lossless = false }
        opts.on("--no-join", "Skip post-atlas static mesh joining") { join = false }
        opts.on("--no-untextured", "Exclude untextured solid-color materials from atlas merging") { include_untextured = false }
        opts.on("--preserve-material NAME", "Exclude material name or index from atlas merging (repeatable)") { |v| preserve_materials << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for atlas: #{flag}" }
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
        stderr.puts "Usage: facet atlas <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::AtlasOptions.new(
        max_size: max_size,
        padding: padding,
        format: format,
        quality: quality,
        lossless: lossless,
        join: join,
        include_untextured: include_untextured,
        preserve_materials: preserve_materials
      )
      rep = Facet.atlas(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Atlas merged #{rep.materials_merged} material(s) (#{rep.materials_skipped} skipped) into #{rep.atlas_width}x#{rep.atlas_height} (#{rep.atlas_images} map(s))"
        stdout.puts "  Draw calls: #{rep.draw_calls_before} -> #{rep.draw_calls_after} | Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "atlas failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_uv_plot(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      size = 1024
      material : String? = nil
      all_materials = false
      wireframe = true
      show_overlaps = true
      quality = 90
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet uv-plot <input.glb|gltf> -o <output.png|webp|jpg> [options]"
        opts.on("-o PATH", "--output=PATH", "Output image path") { |v| output_path = v }
        opts.on("--size N", "Square raster resolution in px (64..8192, default: 1024)") do |v|
          val = v.to_i32?
          (val && val >= 64 && val <= 8192) ? (size = val) : (parse_err ||= "Invalid --size value: #{v}")
        end
        opts.on("--material SPEC", "Material index or case-insensitive name substring") { |v| material = v }
        opts.on("--all", "Plot all UV-mapped materials onto one canvas") { all_materials = true }
        opts.on("--no-wireframe", "Omit UV triangle wireframe overlay") { wireframe = false }
        opts.on("--no-overlaps", "Do not highlight overlapping UV texels") { show_overlaps = false }
        opts.on("--quality Q", "JPEG/WebP quality 1..100 (default: 90)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 100) ? (quality = val) : (parse_err ||= "Invalid --quality value: #{v}")
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for uv-plot: #{flag}" }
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
        stderr.puts "Usage: facet uv-plot <input.glb|gltf> -o <output.png|webp|jpg> [options]"
        return 2
      end

      opts = MeshAnalyzer::UvPlotOptions.new(
        size: size,
        material: material,
        all_materials: all_materials,
        wireframe: wireframe,
        show_overlaps: show_overlaps,
        quality: quality
      )
      rep = Facet.uv_plot(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "UV plot [#{rep.material}] (#{rep.width}x#{rep.height}, #{rep.triangles} tris) -> #{rep.output} (#{format_bytes(rep.bytes)})"
        stdout.puts "  Coverage: #{(rep.coverage_fraction * 100.0).round(2)}% | Overlap: #{(rep.overlap_fraction * 100.0).round(2)}% | MaxTriUV: #{rep.max_tri_uv_area} | MedianTD: #{rep.texel_density_median} px/m"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "uv-plot failed", json_mode == true, stdout, stderr)
      1
    end
  end
end
