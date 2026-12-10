module Facet
  module CLI
    private def self.run_bake(args : Array(String), stdout : IO, stderr : IO) : Int32
      maps = [] of String
      size = 1024
      samples = 32
      bias : Float64? = nil
      distance : Float64? = nil
      bleed = 8
      uv_set = 0
      material : String? = nil
      merge_materials = false
      per_material = false
      format = "png"
      quality = 90
      lossless = true
      embed : Bool? = nil
      maps_dir : String? = nil
      pack_orm = false
      roughness_path : String? = nil
      metallic_path : String? = nil
      default_roughness : UInt8? = nil
      default_metallic : UInt8? = nil
      normal_space = "tangent"
      curvature_strength = 1.0
      ao_strength = 1.0
      in_place = false

      cmd = CommandParser.new("bake", "Usage: facet bake <input.glb|gltf> (-o <out_dir_or_glb> | --in-place) [options]")
      cmd.add_output("Output directory for baked maps or output .glb/.gltf path")
      cmd.parser.on("--in-place", "Bake and embed AO/ORM directly back into the input .glb/.gltf") { in_place = true }
      cmd.parser.on("--maps LIST", "Comma-separated maps: ao, curvature, thickness, bent_normal, all (default: ao)") do |v|
        v.split(',').each { |item| s = item.strip; maps << s unless s.empty? }
      end
      cmd.parser.on("--map NAME", "Single map to bake (repeatable: ao, curvature, thickness, bent_normal)") do |v|
        maps << v.strip unless v.strip.empty?
      end
      cmd.parser.on("--size N", "Square map resolution in pixels 8..8192 (default: 1024)") do |v|
        val = v.to_i32?
        (val && val >= 8 && val <= 8192) ? (size = val) : cmd.fail("Invalid --size value: #{v} (expected 8..8192)")
      end
      cmd.parser.on("--samples N", "Ray samples per texel for ao/thickness/bent_normal (default: 32)") do |v|
        val = v.to_i32?
        (val && val >= 1) ? (samples = val) : cmd.fail("Invalid --samples value: #{v}")
      end
      cmd.parser.on("--bias F", "Ray origin normal offset bias (default: auto from scene bounds)") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val.finite?) ? (bias = val) : cmd.fail("Invalid --bias value: #{v}")
      end
      cmd.parser.on("--distance F", "Max ray distance for AO/thickness (default: auto from scene bounds)") do |v|
        val = v.to_f64?
        (val && val > 0.0 && val.finite?) ? (distance = val) : cmd.fail("Invalid --distance value: #{v}")
      end
      cmd.parser.on("--bleed PX", "UV island margin dilation radius in pixels (default: 8)") do |v|
        val = v.to_i32?
        (val && val >= 0) ? (bleed = val) : cmd.fail("Invalid --bleed value: #{v}")
      end
      cmd.parser.on("--uv-set N", "TEXCOORD_<N> UV attribute index (default: 0)") do |v|
        val = v.to_i32?
        (val && val >= 0) ? (uv_set = val) : cmd.fail("Invalid --uv-set value: #{v}")
      end
      cmd.parser.on("--material SPEC", "Material index, glob, or case-insensitive name substring") { |v| material = v }
      cmd.parser.on("--merge-materials", "Bake all selected materials onto one shared map set") { merge_materials = true }
      cmd.parser.on("--per-material", "Bake separate map sets for each material") { per_material = true }
      cmd.parser.on("--format FMT", "Output image format: png or webp (default: png)") { |v| format = v }
      cmd.parser.on("--quality Q", "WebP quality 1..100 when --lossy is set (default: 90)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 100) ? (quality = val) : cmd.fail("Invalid --quality value: #{v}")
      end
      cmd.parser.on("--lossless", "Encode WebP output losslessly (default)") { lossless = true }
      cmd.parser.on("--lossy", "Encode WebP output lossily using --quality") { lossless = false }
      cmd.parser.on("--embed", "Embed baked AO/ORM into output .glb/.gltf") { embed = true }
      cmd.parser.on("--no-embed", "Write external map files instead of embedding into .glb/.gltf") { embed = false }
      cmd.parser.on("--maps-dir DIR", "Directory for external or sidecar baked maps (default: beside output)") { |v| maps_dir = v }
      cmd.parser.on("--pack-orm", "Pack baked AO into R channel of an ORM texture (merging roughness/metallic)") { pack_orm = true }
      cmd.parser.on("--roughness PATH", "Optional roughness image path for G channel when --pack-orm is set") { |v| roughness_path = v }
      cmd.parser.on("--metallic PATH", "Optional metallic image path for B channel when --pack-orm is set") { |v| metallic_path = v }
      cmd.parser.on("--default-roughness N", "Fallback G byte 0..255 when --pack-orm has no roughness map") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (default_roughness = val.to_u8) : cmd.fail("Invalid --default-roughness value: #{v}")
      end
      cmd.parser.on("--default-metallic N", "Fallback B byte 0..255 when --pack-orm has no metallic map") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 255) ? (default_metallic = val.to_u8) : cmd.fail("Invalid --default-metallic value: #{v}")
      end
      cmd.parser.on("--normal-space SPACE", "Space for bent_normal map: tangent or world (default: tangent)") { |v| normal_space = v }
      cmd.parser.on("--curvature-strength F", "Curvature contrast multiplier > 0 (default: 1.0)") do |v|
        val = v.to_f64?
        (val && val > 0.0 && val.finite?) ? (curvature_strength = val) : cmd.fail("Invalid --curvature-strength value: #{v}")
      end
      cmd.parser.on("--ao-strength F", "glTF occlusionTexture strength in 0..1 (default: 1.0)") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val <= 1.0 && val.finite?) ? (ao_strength = val) : cmd.fail("Invalid --ao-strength value: #{v}")
      end
      cmd.add_jobs
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      out_target = in_place ? positional[0] : dest
      if positional.size != 1 || out_target.nil? || out_target.empty? || (in_place && !dest.nil?)
        stderr.puts "Usage: facet bake <input.glb|gltf> (-o <out_dir_or_glb> | --in-place) [options]"
        return 2
      end
      effective_maps = maps.empty? ? ["ao"] : maps
      effective_embed = in_place ? (embed.nil? ? true : embed) : embed

      opts = Transforms::BakeOptions.new(
        maps: effective_maps,
        size: size,
        samples: samples,
        bias: bias,
        distance: distance,
        bleed: bleed,
        uv_set: uv_set,
        material: material,
        merge_materials: merge_materials,
        per_material: per_material,
        format: format,
        quality: quality,
        lossless: lossless,
        embed: effective_embed,
        maps_dir: maps_dir,
        pack_orm: pack_orm,
        roughness_path: roughness_path,
        metallic_path: metallic_path,
        default_roughness: default_roughness,
        default_metallic: default_metallic,
        normal_space: normal_space,
        curvature_strength: curvature_strength,
        ao_strength: ao_strength,
        jobs: cmd.jobs
      )

      report = Facet.bake(positional[0], out_target, opts)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Baked #{positional[0]} -> #{report.output} (#{report.size}x#{report.size}, #{report.samples} samples, bleed=#{report.bleed}px, #{report.duration_ms} ms)"
        stdout.puts "  Triangles: #{report.triangles_baked}/#{report.triangles_total} | Texels: #{report.texels_covered} covered + #{report.texels_bleed} bleed"
        report.outputs.each do |o|
          loc = o.embedded? ? "embedded image[#{o.image_index}]" : (o.path || "<memory>")
          stdout.puts "  [#{o.map}] #{o.material} -> #{loc} (#{o.mime_type}, #{format_bytes(o.byte_size)})"
        end
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Bake failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
