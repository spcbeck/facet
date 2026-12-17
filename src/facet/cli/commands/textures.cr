module Facet
  module CLI
    private def self.run_resize(args : Array(String), stdout : IO, stderr : IO) : Int32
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

      cmd = CommandParser.new("resize", "Usage: facet resize <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--max-size PX", "Maximum texture width or height in pixels") do |v|
        val = v.to_i32?
        (val && val > 0) ? (max_size = val) : cmd.fail("Invalid --max-size value: #{v}")
      end
      cmd.parser.on("--format FMT", "Convert image format (png, jpeg, webp, ktx2)") { |v| format = v }
      cmd.parser.on("--quality Q", "JPEG/WebP quality 1..100 (default: 85)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.parser.on("--filter NAME", "Resampling filter: lanczos, bilinear, bicubic, nearest (default: lanczos)") { |v| filter = v }
      cmd.parser.on("--pow2", "Floor dimensions to nearest power-of-two") { pow2 = true }
      cmd.parser.on("--lossless", "Encode WebP output losslessly for all images") { lossless = true }
      cmd.parser.on("--lossless-data", "Encode normal/ORM data textures losslessly in WebP while using --quality for color") { lossless_data = true }
      cmd.parser.on("--ktx2-mode MODE", "BasisU KTX2 encoding mode: auto, uastc, etc1s, xuastc[_WxH] (default: auto)") { |v| ktx2_mode = v }
      cmd.parser.on("--color-max-size PX", "Cap baseColorTexture dimensions at PX") do |v|
        val = v.to_i32?
        (val && val > 0) ? (color_max_size = val) : cmd.fail("Invalid --color-max-size value: #{v}")
      end
      cmd.parser.on("--normal-max-size PX", "Cap normalTexture dimensions at PX") do |v|
        val = v.to_i32?
        (val && val > 0) ? (normal_max_size = val) : cmd.fail("Invalid --normal-max-size value: #{v}")
      end
      cmd.parser.on("--orm-max-size PX", "Cap occlusion/metallicRoughness texture dimensions at PX") do |v|
        val = v.to_i32?
        (val && val > 0) ? (orm_max_size = val) : cmd.fail("Invalid --orm-max-size value: #{v}")
      end
      cmd.parser.on("--emissive-max-size PX", "Cap emissiveTexture dimensions at PX") do |v|
        val = v.to_i32?
        (val && val > 0) ? (emissive_max_size = val) : cmd.fail("Invalid --emissive-max-size value: #{v}")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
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
      emit_error(ex.message || "Resize failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_replace_image(args : Array(String), stdout : IO, stderr : IO) : Int32
      image_pairs = [] of {String, String}
      material_slots = [] of Transforms::MaterialSlotReplacement
      bind_slots = [] of Transforms::SlotBindingSpec
      bind_orms = [] of Transforms::OrmBindingSpec
      renames = Hash(String, String).new
      single_target : String? = nil
      single_with : String? = nil
      single_name : String? = nil
      in_place = false
      preserve_format = false
      lossless = false
      quality = 90

      cmd = CommandParser.new("replace-image", "Usage: facet replace-image <input> (-o <output> | --in-place) [options]")
      cmd.add_output
      cmd.parser.on("--in-place", "Atomically overwrite the input file in place") { in_place = true }
      cmd.parser.on("--image SPEC", "Replace image by TARGET=FILE (repeatable)") do |v|
        idx = v.index('=')
        if idx && idx > 0 && idx < v.size - 1
          image_pairs << {v[0...idx], v[(idx + 1)..]}
        else
          cmd.fail("Invalid --image specification '#{v}' (expected TARGET=FILE)")
        end
      end
      cmd.parser.on("--material-slot SPEC", "Replace image by MAT_GLOB:SLOT=FILE (repeatable, e.g. '*Hull*:basecolor=albedo.png')") do |v|
        mat_glob, slot, file_path = MaterialSlots.parse_material_slot_spec(v)
        material_slots << Transforms::MaterialSlotReplacement.new(mat_glob, slot, file_path)
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --material-slot specification '#{v}'")
      end
      cmd.parser.on("--bind-slot SPEC", "Bind image to MAT_GLOB:SLOT=FILE even when untextured (repeatable; slots: basecolor, normal, orm, metallic_roughness, occlusion, emissive)") do |v|
        mat_glob, slot, file_path = MaterialSlots.parse_bind_slot_spec(v)
        bind_slots << Transforms::SlotBindingSpec.new(mat_glob, slot, file_path)
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --bind-slot specification '#{v}'")
      end
      cmd.parser.on("--bind-orm SPEC", "Pack AO/roughness/metallic inline and bind to MAT_GLOB (e.g. 'Car*:ao=ao.png,roughness=r.png,metallic=m.png')") do |v|
        mat_glob, ao_p, rough_p, metal_p = MaterialSlots.parse_bind_orm_spec(v)
        bind_orms << Transforms::OrmBindingSpec.new(mat_glob, ao_path: ao_p, roughness_path: rough_p, metallic_path: metal_p)
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --bind-orm specification '#{v}'")
      end
      cmd.parser.on("--target TARGET", "Single image name or index to replace") { |v| single_target = v }
      cmd.parser.on("--with FILE", "Replacement image file path (used with --target)") { |v| single_with = v }
      cmd.parser.on("--name NAME", "Optional new image name (used with --target)") { |v| single_name = v }
      cmd.parser.on("--rename SPEC", "Rename replaced image via TARGET=NEW_NAME (repeatable)") do |v|
        idx = v.index('=')
        if idx && idx > 0 && idx < v.size - 1
          renames[v[0...idx]] = v[(idx + 1)..]
        else
          cmd.fail("Invalid --rename specification '#{v}' (expected TARGET=NEW_NAME)")
        end
      end
      cmd.parser.on("--preserve-format", "Re-encode replacement image to match the existing slot's MIME format (e.g. PNG -> WebP)") { preserve_format = true }
      cmd.parser.on("--lossless", "Encode WebP replacements losslessly when --preserve-format transcodes to WebP") { lossless = true }
      cmd.parser.on("--quality Q", "JPEG/WebP quality 1..100 when --preserve-format transcodes (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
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

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || (!in_place && (dest.nil? || dest.empty?)) || (in_place && !dest.nil?) || (replacements.empty? && material_slots.empty? && bind_slots.empty? && bind_orms.empty?)
        stderr.puts "Usage: facet replace-image <input> (-o <output> | --in-place) (--image TARGET=FILE | --material-slot MAT_GLOB:SLOT=FILE | --bind-slot MAT_GLOB:SLOT=FILE | --bind-orm SPEC | --target NAME_OR_INDEX --with FILE)"
        return 2
      end

      out_file = in_place ? positional[0] : dest
      unless out_file
        stderr.puts "Usage: facet replace-image <input> (-o <output> | --in-place) [options]"
        return 2
      end

      opts = Transforms::ReplaceImageOptions.new(
        replacements: replacements,
        material_slots: material_slots,
        bind_slots: bind_slots,
        bind_orms: bind_orms,
        preserve_format: preserve_format,
        lossless: lossless,
        quality: quality
      )
      report = Facet.replace_image(positional[0], out_file, opts)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Updated #{positional[0]} -> #{out_file} (replaced=#{report.images_replaced}, bound=#{report.slots_bound})"
        report.replacements.each do |rep|
          old_dims = (rep.old_width && rep.old_height) ? "#{rep.old_width}x#{rep.old_height}" : "?x?"
          new_dims = (rep.new_width && rep.new_height) ? "#{rep.new_width}x#{rep.new_height}" : "?x?"
          label = rep.old_name || "image_#{rep.index}"
          slots_str = rep.material_slots.empty? ? "" : " [#{rep.material_slots.join(", ")}]"
          stdout.puts "  [#{rep.index}] #{label}#{slots_str}: #{old_dims} #{rep.old_mime} (#{format_bytes(rep.old_bytes)}) -> #{new_dims} #{rep.new_mime} (#{format_bytes(rep.new_bytes)})"
        end
        report.bound_slots.each do |bs|
          dims = (bs.width && bs.height) ? "#{bs.width}x#{bs.height}" : "?x?"
          mat_lbl = bs.material_name || "mat_#{bs.material_index}"
          stdout.puts "  Bound [#{mat_lbl}:#{bs.slot}] -> tex=#{bs.texture_index} img=#{bs.image_index} (#{dims} #{bs.mime_type}, #{format_bytes(bs.byte_size)})"
        end
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "replace-image failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_atlas(args : Array(String), stdout : IO, stderr : IO) : Int32
      max_size = 4096
      padding = 4
      format = "png"
      quality = 90
      lossless = true
      join = true
      include_untextured = true
      preserve_materials = [] of String
      preserve_nodes = [] of String

      cmd = CommandParser.new("atlas", "Usage: facet atlas <input.glb|gltf> -o <output.glb|gltf> [options]")
      cmd.add_output
      cmd.parser.on("--max-size PX", "Maximum atlas width/height in pixels (default: 4096)") do |v|
        val = v.to_i32?
        (val && val >= 64) ? (max_size = val) : cmd.fail("Invalid --max-size value: #{v}")
      end
      cmd.parser.on("--padding PX", "Edge-extrusion gutter padding per tile in pixels (default: 4)") do |v|
        val = v.to_i32?
        (val && val >= 0) ? (padding = val) : cmd.fail("Invalid --padding value: #{v}")
      end
      cmd.parser.on("--format FMT", "Atlas image format: png, webp, jpeg (default: png)") { |v| format = v }
      cmd.parser.on("--quality Q", "Lossy quality 1..100 when --lossy is set (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.parser.on("--lossless", "Encode WebP atlas losslessly (default)") { lossless = true }
      cmd.parser.on("--lossy", "Encode WebP baseColor/emissive atlas using --quality") { lossless = false }
      cmd.parser.on("--no-join", "Skip post-atlas static mesh joining") { join = false }
      cmd.parser.on("--no-untextured", "Exclude untextured solid-color materials from atlas merging") { include_untextured = false }
      cmd.parser.on("--preserve-material GLOB", "Exclude material glob, name, or index from atlas merging (repeatable)") { |v| preserve_materials << v unless v.empty? }
      cmd.parser.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from atlas merging") do |v|
        v.split(',').each { |item| s = item.strip; preserve_materials << s unless s.empty? }
      end
      cmd.parser.on("--preserve-node GLOB", "Keep nodes matching GLOB and their materials out of the atlas and post-atlas join (repeatable)") { |v| preserve_nodes << v unless v.empty? }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
        preserve_materials: preserve_materials,
        preserve_nodes: preserve_nodes
      )
      rep = Facet.atlas(positional[0], dest, opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "Atlas merged #{rep.materials_merged} material(s) (#{rep.materials_skipped} skipped) into #{rep.atlas_width}x#{rep.atlas_height} (#{rep.atlas_images} map(s))"
        stdout.puts "  Draw calls: #{rep.draw_calls_before} -> #{rep.draw_calls_after} | Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "atlas failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_uv_plot(args : Array(String), stdout : IO, stderr : IO) : Int32
      size = 1024
      material : String? = nil
      all_materials = false
      wireframe = true
      show_overlaps = true
      quality = 90

      cmd = CommandParser.new("uv-plot", "Usage: facet uv-plot <input.glb|gltf> -o <output.png|webp|jpg> [options]")
      cmd.add_output("Output image path")
      cmd.parser.on("--size N", "Square raster resolution in px (64..8192, default: 1024)") do |v|
        val = v.to_i32?
        (val && val >= 64 && val <= 8192) ? (size = val) : cmd.fail("Invalid --size value: #{v}")
      end
      cmd.parser.on("--material SPEC", "Material index or case-insensitive name substring") { |v| material = v }
      cmd.parser.on("--all", "Plot all UV-mapped materials onto one canvas") { all_materials = true }
      cmd.parser.on("--no-wireframe", "Omit UV triangle wireframe overlay") { wireframe = false }
      cmd.parser.on("--no-overlaps", "Do not highlight overlapping UV texels") { show_overlaps = false }
      cmd.parser.on("--quality Q", "JPEG/WebP quality 1..100 (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "UV plot [#{rep.material}] (#{rep.width}x#{rep.height}, #{rep.triangles} tris) -> #{rep.output} (#{format_bytes(rep.bytes)})"
        stdout.puts "  Coverage: #{(rep.coverage_fraction * 100.0).round(2)}% | Overlap: #{(rep.overlap_fraction * 100.0).round(2)}% | MaxTriUV: #{rep.max_tri_uv_area} | MedianTD: #{rep.texel_density_median} px/m"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "uv-plot failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
