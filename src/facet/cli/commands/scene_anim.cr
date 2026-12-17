module Facet
  module CLI
    private def self.run_prune(args : Array(String), stdout : IO, stderr : IO) : Int32
      strip_default_extensions = false

      cmd = CommandParser.new("prune", "Usage: facet prune <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--strip-default-extensions", "Strip default-valued KHR material extensions (ior=1.5, specular=1.0, etc.)") do
        strip_default_extensions = true
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet prune <input> -o <output> [options]"
        return 2
      end

      report = Facet.prune(positional[0], dest, strip_default_extensions: strip_default_extensions)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Pruned #{positional[0]} -> #{dest}"
        stdout.puts "  Removed: nodes=#{report.nodes_removed} meshes=#{report.meshes_removed} materials=#{report.materials_removed} textures=#{report.textures_removed} images=#{report.images_removed} accessors=#{report.accessors_removed} bufferViews=#{report.buffer_views_removed} exts=#{report.extensions_stripped}"
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Prune failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_dedup(args : Array(String), stdout : IO, stderr : IO) : Int32
      preserve_materials = [] of String
      preserve_nodes = [] of String

      cmd = CommandParser.new("dedup", "Usage: facet dedup <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--preserve-material GLOB", "Do not collapse or prune materials matching GLOB (repeatable)") { |v| preserve_materials << v unless v.empty? }
      cmd.parser.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs to preserve") do |v|
        v.split(',').each { |item| s = item.strip; preserve_materials << s unless s.empty? }
      end
      cmd.parser.on("--preserve-node GLOB", "Keep nodes matching GLOB and their materials unmerged/unpruned (repeatable)") { |v| preserve_nodes << v unless v.empty? }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet dedup <input> -o <output> [--json]"
        return 2
      end

      opts = Transforms::DedupOptions.new(
        preserve_materials: preserve_materials,
        preserve_nodes: preserve_nodes
      )
      report = Facet.dedup(positional[0], dest, opts)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Deduplicated #{positional[0]} -> #{dest}"
        stdout.puts "  Removed: images=#{report.images_removed} samplers=#{report.samplers_removed} textures=#{report.textures_removed} materials=#{report.materials_removed} accessors=#{report.accessors_removed}"
        stdout.puts "  Payload: #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Dedup failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_normalize(args : Array(String), stdout : IO, stderr : IO) : Int32
      center = true
      ground = false
      scale_to : Float64? = nil

      cmd = CommandParser.new("normalize", "Usage: facet normalize <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--ground", "Align minimum Y to 0.0") { ground = true }
      cmd.parser.on("--no-center", "Do not center X/Z (or Y) at origin") { center = false }
      cmd.parser.on("--scale-to N", "Uniformly scale largest bounding dimension to N") do |v|
        val = v.to_f64?
        (val && val > 0.0) ? (scale_to = val) : cmd.fail("Invalid --scale-to value: #{v}")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet normalize <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::NormalizeOptions.new(center: center, ground: ground, scale_to: scale_to)
      report = Facet.normalize(positional[0], dest, opts)
      if cmd.json_mode?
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
      emit_error(ex.message || "Normalize failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_mat(args : Array(String), stdout : IO, stderr : IO) : Int32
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
      set_textures = [] of {String?, String, String}
      bind_slots = [] of Transforms::SlotBindingSpec
      bind_orms = [] of Transforms::OrmBindingSpec
      orm_ao : String? = nil
      orm_roughness : String? = nil
      orm_metallic : String? = nil
      orm_format = "png"

      cmd = CommandParser.new("mat", "Usage: facet mat <input> (--list | -o <output> | --in-place) [options]")
      cmd.add_output
      cmd.parser.on("--in-place", "Modify input file in place") { in_place = true }
      cmd.parser.on("--list", "List materials and factors without writing an output file") { list_only = true }
      cmd.parser.on("--match GLOB", "Material name glob filter (repeatable, default: '*')") { |v| match_globs << v }
      cmd.parser.on("--roughness F", "Set roughnessFactor in [0, 1]") do |v|
        val = v.to_f64?
        val ? (roughness = val) : cmd.fail("Invalid --roughness value: #{v}")
      end
      cmd.parser.on("--roughness-min F", "Clamp roughnessFactor >= F in [0, 1]") do |v|
        val = v.to_f64?
        val ? (roughness_min = val) : cmd.fail("Invalid --roughness-min value: #{v}")
      end
      cmd.parser.on("--roughness-max F", "Clamp roughnessFactor <= F in [0, 1]") do |v|
        val = v.to_f64?
        val ? (roughness_max = val) : cmd.fail("Invalid --roughness-max value: #{v}")
      end
      cmd.parser.on("--metallic F", "Set metallicFactor in [0, 1]") do |v|
        val = v.to_f64?
        val ? (metallic = val) : cmd.fail("Invalid --metallic value: #{v}")
      end
      cmd.parser.on("--metallic-min F", "Clamp metallicFactor >= F in [0, 1]") do |v|
        val = v.to_f64?
        val ? (metallic_min = val) : cmd.fail("Invalid --metallic-min value: #{v}")
      end
      cmd.parser.on("--metallic-max F", "Clamp metallicFactor <= F in [0, 1]") do |v|
        val = v.to_f64?
        val ? (metallic_max = val) : cmd.fail("Invalid --metallic-max value: #{v}")
      end
      cmd.parser.on("--double-sided BOOL", "Set doubleSided (true/false)") do |v|
        case v.downcase
        when "true", "1", "yes" then double_sided = true
        when "false", "0", "no" then double_sided = false
        else                         cmd.fail("Invalid --double-sided value: #{v}")
        end
      end
      cmd.parser.on("--alpha-mode MODE", "Set alphaMode (OPAQUE, MASK, or BLEND)") { |v| alpha_mode = v }
      cmd.parser.on("--alpha-cutoff F", "Set alphaCutoff (>= 0.0)") do |v|
        val = v.to_f64?
        val ? (alpha_cutoff = val) : cmd.fail("Invalid --alpha-cutoff value: #{v}")
      end
      cmd.parser.on("--strip-default-extensions", "Strip default-valued KHR material extensions") { strip_default_extensions = true }
      cmd.parser.on("--remove-extension NAME", "Remove named material extension (repeatable)") { |v| remove_extensions << v }
      cmd.parser.on("--set-texture SPEC", "Bind texture onto matched materials via SLOT=FILE or MAT_GLOB:SLOT=FILE (repeatable)") do |v|
        set_textures << MaterialSlots.parse_set_texture_spec(v)
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --set-texture specification '#{v}'")
      end
      cmd.parser.on("--bind-slot SPEC", "Bind texture onto MAT_GLOB:SLOT=FILE (repeatable)") do |v|
        mat_glob, slot, file_path = MaterialSlots.parse_bind_slot_spec(v)
        bind_slots << Transforms::SlotBindingSpec.new(mat_glob, slot, file_path)
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --bind-slot specification '#{v}'")
      end
      cmd.parser.on("--bind-orm SPEC", "Pack AO/roughness/metallic inline and bind to MAT_GLOB (e.g. 'Car*:ao=ao.png,roughness=r.png,metallic=m.png')") do |v|
        mat_glob, ao_p, rough_p, metal_p = MaterialSlots.parse_bind_orm_spec(v)
        bind_orms << Transforms::OrmBindingSpec.new(mat_glob, ao_path: ao_p, roughness_path: rough_p, metallic_path: metal_p, format: orm_format)
      rescue ex : ValidationError
        cmd.fail(ex.message || "Invalid --bind-orm specification '#{v}'")
      end
      cmd.parser.on("--orm-ao PATH", "AO map to pack inline into ORM texture for --match materials") { |v| orm_ao = v }
      cmd.parser.on("--orm-roughness PATH", "Roughness map to pack inline into ORM texture for --match materials") { |v| orm_roughness = v }
      cmd.parser.on("--orm-metallic PATH", "Metallic map to pack inline into ORM texture for --match materials") { |v| orm_metallic = v }
      cmd.parser.on("--orm-format FMT", "Image format for inline ORM packing: png, webp, jpeg (default: png)") { |v| orm_format = v }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || (!list_only && !in_place && (dest.nil? || dest.empty?)) || (in_place && !dest.nil?)
        stderr.puts "Usage: facet mat <input> (--list | -o <output> | --in-place) [options]"
        return 2
      end

      target_globs = match_globs.empty? ? ["*"] : match_globs
      resolved_bind_slots = bind_slots.dup
      set_textures.each do |(spec_glob, slot, file_path)|
        if mg = spec_glob
          resolved_bind_slots << Transforms::SlotBindingSpec.new(mg, slot, file_path)
        else
          target_globs.each do |glob_pat|
            resolved_bind_slots << Transforms::SlotBindingSpec.new(glob_pat, slot, file_path)
          end
        end
      end

      resolved_bind_orms = bind_orms.map do |ob|
        Transforms::OrmBindingSpec.new(
          ob.material_glob,
          ao_path: ob.ao_path,
          roughness_path: ob.roughness_path,
          metallic_path: ob.metallic_path,
          format: orm_format,
          quality: ob.quality,
          image_name: ob.image_name
        )
      end
      if !orm_ao.nil? || !orm_roughness.nil? || !orm_metallic.nil?
        target_globs.each do |mg|
          resolved_bind_orms << Transforms::OrmBindingSpec.new(
            mg,
            ao_path: orm_ao,
            roughness_path: orm_roughness,
            metallic_path: orm_metallic,
            format: orm_format
          )
        end
      end

      src = positional[0]
      out_file = list_only ? nil : (in_place ? src : dest)
      opts = Transforms::MatOptions.new(
        match_globs: target_globs,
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
        bind_slots: resolved_bind_slots,
        bind_orms: resolved_bind_orms,
        list_only: list_only
      )

      report = Facet.mat(src, out_file, opts)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        action = list_only ? "Listed" : "Updated"
        bound_note = report.textures_bound > 0 ? ", textures_bound=#{report.textures_bound}" : ""
        stdout.puts "#{action} #{report.total_materials} material(s) in #{src} (matched=#{report.materials_matched}, modified=#{report.materials_modified}, exts_stripped=#{report.extensions_stripped}#{bound_note})"
        report.materials.each do |m|
          exts = m.extensions.empty? ? "-" : m.extensions.join(",")
          stdout.puts "  [#{m.index}] #{m.name || "<unnamed>"} rough=#{m.roughness_factor} metal=#{m.metallic_factor} ds=#{m.double_sided?} alpha=#{m.alpha_mode} exts=[#{exts}]"
        end
        report.bound_slots.each do |bs|
          mat_lbl = bs.material_name || "mat_#{bs.material_index}"
          stdout.puts "  Bound [#{mat_lbl}:#{bs.slot}] -> tex=#{bs.texture_index} img=#{bs.image_index} (#{bs.mime_type}, #{format_bytes(bs.byte_size)})"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Mat failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_anim(args : Array(String), stdout : IO, stderr : IO) : Int32
      drop_clips = [] of String
      rename_clips = Hash(String, String).new
      strip_channels = [] of String
      resample = false
      tolerance = 1e-4

      cmd = CommandParser.new("anim", "Usage: facet anim <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--drop-clip NAME", "Drop animation clip by name (repeatable)") { |v| drop_clips << v }
      cmd.parser.on("--rename-clip OLD=NEW", "Rename animation clip (repeatable)") do |v|
        eq = v.index('=')
        if eq && eq > 0 && eq < v.size - 1
          rename_clips[v[0...eq]] = v[(eq + 1)..]
        else
          cmd.fail("Invalid --rename-clip '#{v}' (expected OLD=NEW)")
        end
      end
      cmd.parser.on("--strip-channel SPEC", "Strip channel 'CLIP:NODE' or 'CLIP:NODE:PATH' (repeatable)") { |v| strip_channels << v }
      cmd.parser.on("--resample", "Remove redundant collinear/constant keyframes") { resample = true }
      cmd.parser.on("--tolerance F", "Resample error tolerance (default: 1e-4)") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val.finite?) ? (tolerance = val) : cmd.fail("Invalid --tolerance value: #{v}")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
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
      emit_error(ex.message || "Anim failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_instance(args : Array(String), stdout : IO, stderr : IO) : Int32
      min_instances = 3
      preserve_prefixes = [] of String

      cmd = CommandParser.new("instance", "Usage: facet instance <input.glb|gltf> -o <output.glb|gltf> [options]")
      cmd.add_output
      cmd.parser.on("--min-instances N", "Minimum identical nodes required to emit EXT_mesh_gpu_instancing (default: 3)") do |v|
        val = v.to_i32?
        (val && val >= 2) ? (min_instances = val) : cmd.fail("Invalid --min-instances value: #{v}")
      end
      cmd.parser.on("--preserve-prefix PREFIX", "Keep matching nodes non-instanced (repeatable)") { |v| preserve_prefixes << v }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet instance <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::InstanceOptions.new(min_instances: min_instances, preserve_prefixes: preserve_prefixes)
      rep = Facet.instance(positional[0], dest, opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "GPU Instancing: #{rep.groups_created} group(s), #{rep.nodes_instanced} node(s) instanced"
        stdout.puts "  Draw calls: #{rep.draw_calls_before} -> #{rep.draw_calls_after} | Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "instance failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_scene(args : Array(String), stdout : IO, stderr : IO) : Int32
      bake_negative_scale = false
      flatten_empty = false
      scale_factor : Float64? = nil
      z_up_to_y_up = false
      pivot : String? = nil
      rename_pattern : String? = nil
      rename_replace : String? = nil
      preserve_prefixes = [] of String

      cmd = CommandParser.new("scene", "Usage: facet scene <input.glb|gltf> -o <output.glb|gltf> [options]")
      cmd.add_output
      cmd.parser.on("--bake-negative-scale", "Bake negative scales into geometry/normals and flip winding") { bake_negative_scale = true }
      cmd.parser.on("--flatten-empty", "Remove empty wrapper nodes and fold transforms into children") { flatten_empty = true }
      cmd.parser.on("--cm-to-m", "Scale scene by 0.01 (centimeters to meters)") { scale_factor = 0.01 }
      cmd.parser.on("--scale F", "Uniformly scale scene by factor F") do |v|
        val = v.to_f64?
        (val && val > 0.0 && val.finite?) ? (scale_factor = val) : cmd.fail("Invalid --scale value: #{v}")
      end
      cmd.parser.on("--z-up-to-y-up", "Rotate scene -90 deg around X to convert Z-up to glTF Y-up") { z_up_to_y_up = true }
      cmd.parser.on("--pivot MODE", "Snap world bounds pivot: center, bottom-center, or origin") { |v| pivot = v }
      cmd.parser.on("--rename REGEX", "Regex pattern to replace across node names") { |v| rename_pattern = v }
      cmd.parser.on("--replace TEXT", "Replacement string for --rename (default: empty)") { |v| rename_replace = v }
      cmd.parser.on("--preserve-prefix PREFIX", "Keep matching nodes untouched during --flatten-empty (repeatable)") { |v| preserve_prefixes << v }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "Scene Sanitized: neg_baked=#{rep.negative_scales_baked}, flattened=#{rep.empty_nodes_flattened}, renamed=#{rep.nodes_renamed}, nodes #{rep.nodes_before} -> #{rep.nodes_after}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "scene failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_skin(args : Array(String), stdout : IO, stderr : IO) : Int32
      max_influences = 4
      weight_threshold = 1e-4
      prune_unused = true
      validate_ibm = true

      cmd = CommandParser.new("skin", "Usage: facet skin <input.glb|gltf> -o <output.glb|gltf> [options]")
      cmd.add_output
      cmd.parser.on("--max-influences N", "Clamp vertex bone influences to N in 1..4 and renormalize (default: 4)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 4) ? (max_influences = val) : cmd.fail("Invalid --max-influences value: #{v}")
      end
      cmd.parser.on("--weight-threshold F", "Drop bone weights below F before renormalizing (default: 1e-4)") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val.finite?) ? (weight_threshold = val) : cmd.fail("Invalid --weight-threshold value: #{v}")
      end
      cmd.parser.on("--no-prune-joints", "Do not prune unused joints from skins") { prune_unused = false }
      cmd.parser.on("--no-validate-ibm", "Skip inverseBindMatrices validation/repair") { validate_ibm = false }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "Skin Hygiene: #{rep.skins_processed} skin(s), joints #{rep.joints_before} -> #{rep.joints_after} (-#{rep.joints_pruned}), clamped=#{rep.weights_clamped}, renorm=#{rep.vertices_renormalized}, ibm_repaired=#{rep.ibms_repaired}"
        stdout.puts "  Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "skin failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end
  end
end
