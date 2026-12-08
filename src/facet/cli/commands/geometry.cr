module Facet
  module CLI
    private def self.run_weld(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      tolerance = 1e-4
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet weld <input> -o <output> [--tolerance F] [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--tolerance F", "Float attribute quantization tolerance (default: 1e-4; 0 for exact)") do |v|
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
        opts.invalid_option { |flag| parse_err ||= "Unknown option for weld: #{flag}" }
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
        stderr.puts "Usage: facet weld <input> -o <output> [--tolerance F] [--json]"
        return 2
      end

      report = Facet.weld(positional[0], dest, Transforms::WeldOptions.new(tolerance: tolerance))
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Welded #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives welded: #{report.primitives_welded}/#{report.primitives_processed}"
        stdout.puts "  Vertices:          #{report.vertices_before} -> #{report.vertices_after} (-#{report.vertices_removed})"
        stdout.puts "  Payload:           #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Weld failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_join(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      keep_nodes = false
      keep_largest_name = false
      preserve_prefixes = [] of String
      preserve_nodes = [] of String
      preserve_globs = [] of String
      preserve_markers = [] of String
      preserve_materials = [] of String
      merge_identical_anims = false
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet join <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--keep-nodes", "Keep newly empty source mesh nodes instead of removing them") { keep_nodes = true }
        opts.on("--keep-largest-name", "Name each merged node after the highest-triangle source node in its scene") { keep_largest_name = true }
        opts.on("--preserve-prefix PREFIX", "Protect node subtrees matching PREFIX from merging (repeatable)") { |v| preserve_prefixes << v }
        opts.on("--preserve-node NAME", "Protect named node subtree from merging (repeatable)") { |v| preserve_nodes << v }
        opts.on("--preserve-glob GLOB", "Protect node subtrees whose name matches GLOB from merging (repeatable)") { |v| preserve_globs << v }
        opts.on("--preserve-markers LIST", "Comma-separated/repeatable node prefixes kept intact as empties while static children merge") do |v|
          v.split(',').each { |item| s = item.strip; preserve_markers << s unless s.empty? }
        end
        opts.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from merging") do |v|
          v.split(',').each { |item| s = item.strip; preserve_materials << s unless s.empty? }
        end
        opts.on("--merge-identical-anims", "Also merge animated leaf meshes with identical animation tracks") { merge_identical_anims = true }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for join: #{flag}" }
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
        stderr.puts "Usage: facet join <input> -o <output> [options]"
        return 2
      end

      join_opts = Transforms::JoinOptions.new(
        keep_nodes: keep_nodes,
        keep_largest_name: keep_largest_name,
        preserve_prefixes: preserve_prefixes,
        preserve_nodes: preserve_nodes,
        preserve_globs: preserve_globs,
        preserve_markers: preserve_markers,
        preserve_materials: preserve_materials,
        merge_identical_anims: merge_identical_anims
      )
      report = Facet.join(positional[0], dest, join_opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Joined #{positional[0]} -> #{dest}"
        stdout.puts "  Draw calls:    #{report.draw_calls_before} -> #{report.draw_calls_after}"
        stdout.puts "  Meshes:        #{report.meshes_before} -> #{report.meshes_after} (merged groups=#{report.merged_groups}, anim_groups=#{report.animated_groups_merged})"
        stdout.puts "  Payload:       #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Join failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_simplify(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      ratio = 0.5
      error = 0.01
      lock_border = false
      vcache = true
      weld = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet simplify <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--ratio R", "Target triangle ratio in (0, 1] (default: 0.5)") do |v|
          val = v.to_f64?
          if val && val > 0.0 && val <= 1.0
            ratio = val
          else
            parse_err = "Invalid --ratio value: #{v}"
          end
        end
        opts.on("--error E", "Max relative error (default: 0.01)") do |v|
          val = v.to_f64?
          if val && val >= 0.0
            error = val
          else
            parse_err = "Invalid --error value: #{v}"
          end
        end
        opts.on("--lock-border", "Lock topological mesh borders") { lock_border = true }
        opts.on("--no-vcache", "Skip vertex-cache / overdraw optimization") { vcache = false }
        opts.on("--no-weld", "Skip pre-simplification vertex weld") { weld = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for simplify: #{flag}" }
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
        stderr.puts "Usage: facet simplify <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::SimplifyOptions.new(
        ratio: ratio,
        error: error,
        lock_border: lock_border,
        vcache: vcache,
        weld: weld
      )
      report = Facet.simplify(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Simplified #{positional[0]} -> #{dest}"
        stdout.puts "  Triangles: #{report.triangles_before} -> #{report.triangles_after}"
        stdout.puts "  Vertices:  #{report.vertices_before} -> #{report.vertices_after} (max_error=#{report.max_error})"
        stdout.puts "  Payload:   #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Simplify failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_reorder(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      vcache = true
      overdraw = true
      overdraw_threshold = 1.05
      vfetch = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet reorder <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--no-vcache", "Skip vertex cache optimization") { vcache = false }
        opts.on("--no-overdraw", "Skip overdraw optimization") { overdraw = false }
        opts.on("--overdraw-threshold F", "Overdraw optimization threshold >= 1.0 (default: 1.05)") do |v|
          val = v.to_f64?
          if val && val >= 1.0 && val.finite?
            overdraw_threshold = val
          else
            parse_err ||= "Invalid --overdraw-threshold value: #{v}"
          end
        end
        opts.on("--no-vfetch", "Skip vertex fetch locality remap") { vfetch = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for reorder: #{flag}" }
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
        stderr.puts "Usage: facet reorder <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::ReorderOptions.new(
        vcache: vcache,
        overdraw: overdraw,
        overdraw_threshold: overdraw_threshold,
        vfetch: vfetch
      )
      report = Facet.reorder(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Reordered #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives: #{report.primitives_reordered}/#{report.primitives_processed}"
        stdout.puts "  Vertices:   #{report.vertices_before} -> #{report.vertices_after}"
        stdout.puts "  Payload:    #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Reorder failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_tangents(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      all = false
      overwrite = false
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet tangents <input> -o <output> [--all] [--overwrite] [--json]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--all", "Generate tangents on all primitives (not just normal-mapped ones)") { all = true }
        opts.on("--overwrite", "Recompute existing TANGENT attributes") { overwrite = true }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for tangents: #{flag}" }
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
        stderr.puts "Usage: facet tangents <input> -o <output> [--all] [--overwrite] [--json]"
        return 2
      end

      report = Facet.tangents(positional[0], dest, Transforms::TangentsOptions.new(all: all, overwrite: overwrite))
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Generated tangents #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives updated: #{report.primitives_updated}/#{report.primitives_processed} (#{report.vertices_updated} vertices)"
        stdout.puts "  Payload:            #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Tangents failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_quantize(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      position_bits = 14
      quantize_positions = true
      quantize_normals = true
      quantize_tangents = true
      quantize_uvs = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet quantize <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--bits N", "Position quantization bits in 10..16 (default: 14)") do |v|
          val = v.to_i32?
          if val && val >= 10 && val <= 16
            position_bits = val
          else
            parse_err ||= "Invalid --bits value: #{v} (expected 10..16)"
          end
        end
        opts.on("--no-positions", "Do not quantize POSITION attributes (leaves node transforms untouched)") { quantize_positions = false }
        opts.on("--no-normals", "Do not quantize NORMAL attributes") { quantize_normals = false }
        opts.on("--no-tangents", "Do not quantize TANGENT attributes") { quantize_tangents = false }
        opts.on("--no-uvs", "Do not quantize TEXCOORD attributes") { quantize_uvs = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for quantize: #{flag}" }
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
        stderr.puts "Usage: facet quantize <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::QuantizeOptions.new(
        position_bits: position_bits,
        quantize_positions: quantize_positions,
        quantize_normals: quantize_normals,
        quantize_tangents: quantize_tangents,
        quantize_uvs: quantize_uvs
      )
      report = Facet.quantize(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Quantized #{positional[0]} -> #{dest}"
        stdout.puts "  Attributes quantized: pos=#{report.positions_quantized}, norm=#{report.normals_quantized}, tan=#{report.tangents_quantized}, uv=#{report.uvs_quantized}"
        stdout.puts "  Payload:              #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Quantize failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_compress(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      quantize = true
      position_bits = 14
      quantize_positions = true
      level = 2
      filter_oct = true
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet compress <input> -o <output> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--no-quantize", "Compress existing attributes without applying KHR_mesh_quantization first") { quantize = false }
        opts.on("--no-positions", "Do not quantize POSITION attributes (leaves node transforms untouched)") { quantize_positions = false }
        opts.on("--bits N", "Position quantization bits in 10..16 (default: 14)") do |v|
          val = v.to_i32?
          if val && val >= 10 && val <= 16
            position_bits = val
          else
            parse_err ||= "Invalid --bits value: #{v} (expected 10..16)"
          end
        end
        opts.on("--level L", "Meshopt vertex compression level 0..3 (default: 2)") do |v|
          val = v.to_i32?
          if val && val >= 0 && val <= 3
            level = val
          else
            parse_err ||= "Invalid --level value: #{v} (expected 0..3)"
          end
        end
        opts.on("--no-oct-filter", "Disable OCTAHEDRAL filter encoding for quantized normals/tangents") { filter_oct = false }
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for compress: #{flag}" }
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
        stderr.puts "Usage: facet compress <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::CompressOptions.new(
        quantize: quantize,
        position_bits: position_bits,
        quantize_positions: quantize_positions,
        level: level,
        filter_oct: filter_oct
      )
      report = Facet.compress(positional[0], dest, opts)
      if json_mode
        stdout.puts report.to_json
      else
        stdout.puts "Compressed #{positional[0]} -> #{dest}"
        stdout.puts "  BufferViews compressed: #{report.views_compressed}"
        stdout.puts "  Geometry:               #{format_bytes(report.geometry_bytes_before)} -> #{format_bytes(report.geometry_bytes_after)}"
        stdout.puts "  Payload:                #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Compress failed", json_mode == true, stdout, stderr)
      1
    end

    private def self.run_collider(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path : String? = nil
      mode = "convex"
      ratio = 0.15
      error = 0.05
      embed = false
      name : String? = nil
      max_verts = 64
      json_mode = false
      show_help = false
      positional = [] of String
      parse_err : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: facet collider <input.glb|gltf> -o <output.glb|gltf> [options]"
        opts.on("-o PATH", "--output=PATH", "Output .glb or .gltf path") { |v| output_path = v }
        opts.on("--mode MODE", "Collider mode: convex, trimesh, or box (default: convex)") { |v| mode = v }
        opts.on("--ratio R", "Target triangle ratio for --mode trimesh (default: 0.15)") do |v|
          val = v.to_f64?
          (val && val > 0.0 && val <= 1.0 && val.finite?) ? (ratio = val) : (parse_err ||= "Invalid --ratio value: #{v}")
        end
        opts.on("--error E", "Max error threshold for --mode trimesh (default: 0.05)") do |v|
          val = v.to_f64?
          (val && val >= 0.0 && val.finite?) ? (error = val) : (parse_err ||= "Invalid --error value: #{v}")
        end
        opts.on("--embed", "Embed collider node into input scene (default: standalone)") { embed = true }
        opts.on("--name NAME", "Collider node name (default: Collider-convcolonly / Collider-colonly)") { |v| name = v }
        opts.on("--max-verts N", "Max hull vertices for --mode convex (default: 64)") do |v|
          val = v.to_i32?
          (val && val >= 4) ? (max_verts = val) : (parse_err ||= "Invalid --max-verts value: #{v}")
        end
        opts.on("--json", "Output JSON") { json_mode = true }
        opts.on("-h", "--help", "Show help") { show_help = true }
        opts.unknown_args { |rest| positional.concat(rest) }
        opts.invalid_option { |flag| parse_err ||= "Unknown option for collider: #{flag}" }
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
        stderr.puts "Usage: facet collider <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::ColliderOptions.new(mode: mode, ratio: ratio, error: error, embed: embed, name: name, max_verts: max_verts)
      rep = Facet.collider(positional[0], dest, opts)
      if json_mode
        stdout.puts rep.to_json
      else
        stdout.puts "Collider (#{rep.mode}, #{rep.embedded? ? "embedded" : "standalone"} '#{rep.node_name}'): #{rep.source_triangles} -> #{rep.collider_triangles} tris (#{rep.collider_vertices} verts)"
        stdout.puts "  Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "collider failed", json_mode == true, stdout, stderr)
      1
    end
  end
end
