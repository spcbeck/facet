module Facet
  module CLI
    private def self.run_prune(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      strip_default_extensions = false
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet prune <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--strip-default-extensions", "Strip default-valued KHR material extensions (ior=1.5, specular=1.0, etc.)") do
          strip_default_extensions = true
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for prune: #{flag}" }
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
        stderr.puts "Usage: facet prune <input> -o <output> [options]"
        return 2
      end

      report = Facet.prune(positional[0], dest, strip_default_extensions: strip_default_extensions)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Pruned #{positional[0]} -> #{dest}"
        stdout.puts "  Removed: nodes=#{report.nodes_removed} meshes=#{report.meshes_removed} materials=#{report.materials_removed} textures=#{report.textures_removed} images=#{report.images_removed} accessors=#{report.accessors_removed} bufferViews=#{report.buffer_views_removed} exts=#{report.extensions_stripped}"
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Prune failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_dedup(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet dedup <input> -o <output> [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for dedup: #{flag}" }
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
        stderr.puts "Usage: facet dedup <input> -o <output> [--json]"
        return 2
      end

      report = Facet.dedup(positional[0], dest)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Deduplicated #{positional[0]} -> #{dest}"
        stdout.puts "  Removed: images=#{report.images_removed} samplers=#{report.samplers_removed} textures=#{report.textures_removed} materials=#{report.materials_removed} accessors=#{report.accessors_removed}"
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Dedup failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_normalize(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      center = true
      ground = false
      scale_to : Float64? = nil
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet normalize <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--ground", "Align minimum Y to 0.0") { ground = true }
        opts.on("--no-center", "Do not center X/Z (or Y) at origin") { center = false }
        opts.on("--scale-to N", "Uniformly scale largest bounding dimension to N") do |v|
          val = v.to_f64?
          if val && val > 0.0
            scale_to = val
          else
            parse_err = "Invalid --scale-to value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for normalize: #{flag}" }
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
        stderr.puts "Usage: facet normalize <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::NormalizeOptions.new(center: center, ground: ground, scale_to: scale_to)
      report = Facet.normalize(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Normalized #{positional[0]} -> #{dest}"
        stdout.puts "  Scale factor: #{report.scale_factor.round(6)}"
        stdout.puts "  Translation:  [#{format_vec(report.translation)}]"
        if (nmin = report.new_min) && (nmax = report.new_max)
          stdout.puts "  New bounds:   [#{format_vec(nmin)}] .. [#{format_vec(nmax)}]"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Normalize failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_mat(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      in_place = false
      list_only = false
      match_globs = [] of String
      roughness : Float64? = nil
      roughness_min : Float64? = nil
      roughness_max : Float64? = nil
      metallic : Float64? = nil
      metallic_min : Float64? = nil
      metallic_max : Float64? = nil
      double_sided : Bool? = nil
      alpha_mode : String? = nil
      alpha_cutoff : Float64? = nil
      strip_default_extensions = false
      remove_extensions = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet mat <input> (--list | -o <output> | --in-place) [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--in-place", "Modify input file in place") { in_place = true }
        opts.on("--list", "List materials and factors without writing an output file") { list_only = true }
        opts.on("--match GLOB", "Material name glob filter (repeatable, default: '*')") { |v| match_globs << v }
        opts.on("--roughness F", "Set roughnessFactor in [0, 1]") do |v|
          val = v.to_f64?
          val ? (roughness = val) : (parse_err ||= "Invalid --roughness value: #{v}")
        end
        opts.on("--roughness-min F", "Clamp roughnessFactor >= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (roughness_min = val) : (parse_err ||= "Invalid --roughness-min value: #{v}")
        end
        opts.on("--roughness-max F", "Clamp roughnessFactor <= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (roughness_max = val) : (parse_err ||= "Invalid --roughness-max value: #{v}")
        end
        opts.on("--metallic F", "Set metallicFactor in [0, 1]") do |v|
          val = v.to_f64?
          val ? (metallic = val) : (parse_err ||= "Invalid --metallic value: #{v}")
        end
        opts.on("--metallic-min F", "Clamp metallicFactor >= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (metallic_min = val) : (parse_err ||= "Invalid --metallic-min value: #{v}")
        end
        opts.on("--metallic-max F", "Clamp metallicFactor <= F in [0, 1]") do |v|
          val = v.to_f64?
          val ? (metallic_max = val) : (parse_err ||= "Invalid --metallic-max value: #{v}")
        end
        opts.on("--double-sided BOOL", "Set doubleSided (true/false)") do |v|
          case v.downcase
          when "true", "1", "yes" then double_sided = true
          when "false", "0", "no" then double_sided = false
          else                         parse_err ||= "Invalid --double-sided value: #{v}"
          end
        end
        opts.on("--alpha-mode MODE", "Set alphaMode (OPAQUE, MASK, or BLEND)") { |v| alpha_mode = v }
        opts.on("--alpha-cutoff F", "Set alphaCutoff (>= 0.0)") do |v|
          val = v.to_f64?
          val ? (alpha_cutoff = val) : (parse_err ||= "Invalid --alpha-cutoff value: #{v}")
        end
        opts.on("--strip-default-extensions", "Strip default-valued KHR material extensions") { strip_default_extensions = true }
        opts.on("--remove-extension NAME", "Remove named material extension (repeatable)") { |v| remove_extensions << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for mat: #{flag}" }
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
      if positional.size != 1 || (!list_only && !in_place && (dest.nil? || dest.empty?)) || (in_place && !dest.nil?)
        stderr.puts "Usage: facet mat <input> (--list | -o <output> | --in-place) [options]"
        return 2
      end

      src = positional[0]
      out_file = list_only ? nil : (in_place ? src : dest)
      opts = Transforms::MatOptions.new(
        match_globs: match_globs.empty? ? ["*"] : match_globs,
        roughness: roughness,
        roughness_min: roughness_min,
        roughness_max: roughness_max,
        metallic: metallic,
        metallic_min: metallic_min,
        metallic_max: metallic_max,
        double_sided: double_sided,
        alpha_mode: alpha_mode,
        alpha_cutoff: alpha_cutoff,
        strip_default_extensions: strip_default_extensions,
        remove_extensions: remove_extensions,
        list_only: list_only
      )

      report = Facet.mat(src, out_file, opts)
      if json_mode
        stdout.puts report.to_json
      else
        action = list_only ? "Listed" : "Updated"
        stdout.puts "#{action} #{report.total_materials} material(s) in #{src} (matched=#{report.materials_matched}, modified=#{report.materials_modified}, exts_stripped=#{report.extensions_stripped})"
        report.materials.each do |m|
          exts = m.extensions.empty? ? "-" : m.extensions.join(",")
          stdout.puts "  [#{m.index}] #{m.name || "<unnamed>"} rough=#{m.roughness_factor} metal=#{m.metallic_factor} ds=#{m.double_sided?} alpha=#{m.alpha_mode} exts=[#{exts}]"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Mat failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_anim(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      drop_clips = [] of String
      rename_clips = Hash(String, String).new
      strip_channels = [] of String
      resample = false
      tolerance = 1e-4
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet anim <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--drop-clip NAME", "Drop animation clip by name (repeatable)") { |v| drop_clips << v }
        opts.on("--rename-clip OLD=NEW", "Rename animation clip (repeatable)") do |v|
          eq = v.index('=')
          if eq && eq > 0 && eq < v.size - 1
            rename_clips[v[0...eq]] = v[(eq + 1)..]
          else
            parse_err = "Invalid --rename-clip '#{v}' (expected OLD=NEW)"
          end
        end
        opts.on("--strip-channel SPEC", "Strip channel 'CLIP:NODE' or 'CLIP:NODE:PATH' (repeatable)") { |v| strip_channels << v }
        opts.on("--resample", "Remove redundant collinear/constant keyframes") { resample = true }
        opts.on("--tolerance F", "Resample error tolerance (default: 1e-4)") do |v|
          val = v.to_f64?
          if val && val >= 0.0 && val.finite?
            tolerance = val
          else
            parse_err = "Invalid --tolerance value: #{v}"
          end
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for anim: #{flag}" }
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
        stderr.puts "Usage: facet anim <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::AnimOptions.new(
        drop_clips: drop_clips,
        rename_clips: rename_clips,
        strip_channels: strip_channels,
        resample: resample,
        tolerance: tolerance
      )
      report = Facet.anim(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Updated animations #{positional[0]} -> #{dest}"
        stdout.puts "  Clips:     #{report.clips_before} -> #{report.clips_after} (dropped=#{report.clips_dropped}, renamed=#{report.clips_renamed})"
        stdout.puts "  Channels:  stripped=#{report.channels_stripped}"
        stdout.puts "  Keyframes: #{report.keyframes_before} -> #{report.keyframes_after} (-#{report.keyframes_removed})"
        stdout.puts "  Payload:   #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Anim failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_instance(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      min_instances = 3
      preserve_prefixes = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet instance <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--min-instances N", "Minimum identical nodes required to emit EXT_mesh_gpu_instancing (default: 3)") do |v|
          val = v.to_i32?
          (val && val >= 2) ? (min_instances = val) : (parse_err ||= "Invalid --min-instances value: #{v}")
        end
        opts.on("--preserve-prefix PREFIX", "Keep matching nodes non-instanced (repeatable)") { |v| preserve_prefixes << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for instance: #{flag}" }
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
        stderr.puts "Usage: facet instance <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::InstanceOptions.new(min_instances: min_instances, preserve_prefixes: preserve_prefixes)
      rep = Facet.instance(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "GPU Instancing: #{rep.groups_created} group(s), #{rep.nodes_instanced} node(s) instanced"
        stdout.puts "  Draw calls: #{rep.draw_calls_before} -> #{rep.draw_calls_after} | Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "instance failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_scene(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      bake_negative_scale = false
      flatten_empty = false
      scale_factor : Float64? = nil
      z_up_to_y_up = false
      pivot : String? = nil
      rename_pattern : String? = nil
      rename_replace : String? = nil
      preserve_prefixes = [] of String
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet scene <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--bake-negative-scale", "Bake negative scales into geometry/normals and flip winding") { bake_negative_scale = true }
        opts.on("--flatten-empty", "Remove empty wrapper nodes and fold transforms into children") { flatten_empty = true }
        opts.on("--cm-to-m", "Scale scene by 0.01 (centimeters to meters)") { scale_factor = 0.01 }
        opts.on("--scale F", "Uniformly scale scene by factor F") do |v|
          val = v.to_f64?
          (val && val > 0.0 && val.finite?) ? (scale_factor = val) : (parse_err ||= "Invalid --scale value: #{v}")
        end
        opts.on("--z-up-to-y-up", "Rotate scene -90 deg around X to convert Z-up to glTF Y-up") { z_up_to_y_up = true }
        opts.on("--pivot MODE", "Snap world bounds pivot: center, bottom-center, or origin") { |v| pivot = v }
        opts.on("--rename REGEX", "Regex pattern to replace across node names") { |v| rename_pattern = v }
        opts.on("--replace TEXT", "Replacement string for --rename (default: empty)") { |v| rename_replace = v }
        opts.on("--preserve-prefix PREFIX", "Keep matching nodes untouched during --flatten-empty (repeatable)") { |v| preserve_prefixes << v }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for scene: #{flag}" }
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
        stderr.puts "Usage: facet scene <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::SceneOptions.new(
        bake_negative_scale: bake_negative_scale,
        flatten_empty: flatten_empty,
        scale_factor: scale_factor,
        z_up_to_y_up: z_up_to_y_up,
        pivot: pivot,
        rename_pattern: rename_pattern,
        rename_replace: rename_replace,
        preserve_prefixes: preserve_prefixes
      )
      rep = Facet.scene(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Scene Sanitized: neg_baked=#{rep.negative_scales_baked}, flattened=#{rep.empty_nodes_flattened}, renamed=#{rep.nodes_renamed}, nodes #{rep.nodes_before} -> #{rep.nodes_after}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "scene failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_skin(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      max_influences = 4
      weight_threshold = 1e-4
      prune_unused = true
      validate_ibm = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet skin <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--max-influences N", "Clamp vertex bone influences to N in 1..4 and renormalize (default: 4)") do |v|
          val = v.to_i32?
          (val && val >= 1 && val <= 4) ? (max_influences = val) : (parse_err ||= "Invalid --max-influences value: #{v}")
        end
        opts.on("--weight-threshold F", "Drop bone weights below F before renormalizing (default: 1e-4)") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val.finite?) ? (weight_threshold = val) : (parse_err ||= "Invalid --weight-threshold value: #{v}")
        end
        opts.on("--no-prune-joints", "Do not prune unused joints from skins") { prune_unused = false }
        opts.on("--no-validate-ibm", "Skip inverseBindMatrices validation/repair") { validate_ibm = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for skin: #{flag}" }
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
        stderr.puts "Usage: facet skin <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::SkinOptions.new(
        max_influences: max_influences,
        weight_threshold: weight_threshold,
        prune_unused_joints: prune_unused,
        validate_ibm: validate_ibm
      )
      rep = Facet.skin(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Skin Hygiene: #{rep.skins_processed} skin(s), joints #{rep.joints_before} -> #{rep.joints_after} (-#{rep.joints_pruned}), clamped=#{rep.weights_clamped}, renorm=#{rep.vertices_renormalized}, ibm_repaired=#{rep.ibms_repaired}"
        stdout.puts "  Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "skin failed", json_mode == true, stdout, stderr)
      1
    end
  end
end
