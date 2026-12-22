module Facet
  module CLI
    private def self.run_weld(args : Array(String), stdout : IO, stderr : IO) : Int32
      tolerance = 1e-4

      cmd = CommandParser.new("weld", "Usage: facet weld <input> -o <output> [--tolerance F] [--json]")
      cmd.add_output
      cmd.parser.on("--tolerance F", "Float attribute quantization tolerance (default: 1e-4; 0 for exact)") do |v|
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
        stderr.puts "Usage: facet weld <input> -o <output> [--tolerance F] [--json]"
        return 2
      end

      report = Facet.weld(positional[0], dest, Transforms::WeldOptions.new(tolerance: tolerance))
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Welded #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives welded: #{report.primitives_welded}/#{report.primitives_processed}"
        stdout.puts "  Vertices:          #{report.vertices_before} -> #{report.vertices_after} (-#{report.vertices_removed})"
        stdout.puts "  Payload:           #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Weld failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_join(args : Array(String), stdout : IO, stderr : IO) : Int32
      keep_nodes = false
      keep_largest_name = false
      preserve_prefixes = [] of String
      preserve_nodes = [] of String
      preserve_globs = [] of String
      preserve_markers = [] of String
      preserve_materials = [] of String
      merge_identical_anims = false

      cmd = CommandParser.new("join", "Usage: facet join <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--keep-nodes", "Keep newly empty source mesh nodes instead of removing them") { keep_nodes = true }
      cmd.parser.on("--keep-largest-name", "Name each merged node after the highest-triangle source node in its scene") { keep_largest_name = true }
      cmd.parser.on("--preserve-prefix PREFIX", "Protect node subtrees matching PREFIX from merging (repeatable)") { |v| preserve_prefixes << v }
      cmd.parser.on("--preserve-node GLOB", "Protect node subtrees whose name matches GLOB from merging (repeatable)") { |v| preserve_nodes << v }
      cmd.parser.on("--preserve-glob GLOB", "Protect node subtrees whose name matches GLOB from merging (repeatable)") { |v| preserve_globs << v }
      cmd.parser.on("--preserve-markers LIST", "Comma-separated/repeatable node prefixes kept intact as empties while static children merge") do |v|
        v.split(',').each { |item| s = item.strip; preserve_markers << s unless s.empty? }
      end
      cmd.parser.on("--preserve-material GLOB", "Protect material name or glob from merging (repeatable)") { |v| preserve_materials << v unless v.empty? }
      cmd.parser.on("--preserve-materials LIST", "Comma-separated/repeatable material names or globs excluded from merging") do |v|
        v.split(',').each { |item| s = item.strip; preserve_materials << s unless s.empty? }
      end
      cmd.parser.on("--merge-identical-anims", "Also merge animated leaf meshes with identical animation tracks") { merge_identical_anims = true }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Joined #{positional[0]} -> #{dest}"
        stdout.puts "  Draw calls:    #{report.draw_calls_before} -> #{report.draw_calls_after}"
        stdout.puts "  Meshes:        #{report.meshes_before} -> #{report.meshes_after} (merged groups=#{report.merged_groups}, anim_groups=#{report.animated_groups_merged})"
        stdout.puts "  Payload:       #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Join failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_simplify(args : Array(String), stdout : IO, stderr : IO) : Int32
      ratio = 0.5
      error = 0.01
      lock_border = false
      vcache = true
      weld = true
      skip_materials = [] of String
      protect_prefixes = [] of String

      cmd = CommandParser.new("simplify", "Usage: facet simplify <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--ratio R", "Target triangle ratio in (0, 1] (default: 0.5)") do |v|
        val = v.to_f64?
        (val && val > 0.0 && val <= 1.0) ? (ratio = val) : cmd.fail("Invalid --ratio value: #{v}")
      end
      cmd.parser.on("--error E", "Max relative error (default: 0.01)") do |v|
        val = v.to_f64?
        (val && val >= 0.0) ? (error = val) : cmd.fail("Invalid --error value: #{v}")
      end
      cmd.parser.on("--lock-border", "Lock topological mesh borders") { lock_border = true }
      cmd.parser.on("--no-vcache", "Skip vertex-cache / overdraw optimization") { vcache = false }
      cmd.parser.on("--no-weld", "Skip pre-simplification vertex weld") { weld = false }
      cmd.parser.on("--skip-materials LIST", "Comma-separated/repeatable material name globs to skip decimating") do |v|
        v.split(',').each { |item| s = item.strip; skip_materials << s unless s.empty? }
      end
      cmd.parser.on("--skip-material GLOB", "Material name glob to skip decimating (repeatable)") { |v| skip_materials << v unless v.empty? }
      cmd.parser.on("--protect-prefixes LIST", "Comma-separated/repeatable node/mesh prefixes protected from simplification") do |v|
        v.split(',').each { |item| s = item.strip; protect_prefixes << s unless s.empty? }
      end
      cmd.parser.on("--protect-prefix PREFIX", "Node/mesh prefix protected from simplification (repeatable)") { |v| protect_prefixes << v unless v.empty? }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet simplify <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::SimplifyOptions.new(
        ratio: ratio,
        error: error,
        lock_border: lock_border,
        vcache: vcache,
        weld: weld,
        skip_materials: skip_materials,
        protect_prefixes: protect_prefixes
      )
      report = Facet.simplify(positional[0], dest, opts)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Simplified #{positional[0]} -> #{dest}"
        stdout.puts "  Triangles: #{report.triangles_before} -> #{report.triangles_after}"
        stdout.puts "  Vertices:  #{report.vertices_before} -> #{report.vertices_after} (max_error=#{report.max_error})"
        stdout.puts "  Protected: #{report.primitives_protected} primitive(s)" if report.primitives_protected > 0
        stdout.puts "  Payload:   #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Simplify failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_reorder(args : Array(String), stdout : IO, stderr : IO) : Int32
      vcache = true
      overdraw = true
      overdraw_threshold = 1.05
      vfetch = true

      cmd = CommandParser.new("reorder", "Usage: facet reorder <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--no-vcache", "Skip vertex cache optimization") { vcache = false }
      cmd.parser.on("--no-overdraw", "Skip overdraw optimization") { overdraw = false }
      cmd.parser.on("--overdraw-threshold F", "Overdraw optimization threshold >= 1.0 (default: 1.05)") do |v|
        val = v.to_f64?
        (val && val >= 1.0 && val.finite?) ? (overdraw_threshold = val) : cmd.fail("Invalid --overdraw-threshold value: #{v}")
      end
      cmd.parser.on("--no-vfetch", "Skip vertex fetch locality remap") { vfetch = false }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Reordered #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives: #{report.primitives_reordered}/#{report.primitives_processed}"
        stdout.puts "  Vertices:   #{report.vertices_before} -> #{report.vertices_after}"
        stdout.puts "  Payload:    #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Reorder failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_tangents(args : Array(String), stdout : IO, stderr : IO) : Int32
      all = false
      overwrite = false

      cmd = CommandParser.new("tangents", "Usage: facet tangents <input> -o <output> [--all] [--overwrite] [--json]")
      cmd.add_output
      cmd.parser.on("--all", "Generate tangents on all primitives (not just normal-mapped ones)") { all = true }
      cmd.parser.on("--overwrite", "Recompute existing TANGENT attributes") { overwrite = true }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet tangents <input> -o <output> [--all] [--overwrite] [--json]"
        return 2
      end

      report = Facet.tangents(positional[0], dest, Transforms::TangentsOptions.new(all: all, overwrite: overwrite))
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Generated tangents #{positional[0]} -> #{dest}"
        stdout.puts "  Primitives updated: #{report.primitives_updated}/#{report.primitives_processed} (#{report.vertices_updated} vertices)"
        stdout.puts "  Payload:            #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Tangents failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_quantize(args : Array(String), stdout : IO, stderr : IO) : Int32
      position_bits = 14
      quantize_positions = true
      quantize_normals = true
      quantize_tangents = true
      quantize_uvs = true

      cmd = CommandParser.new("quantize", "Usage: facet quantize <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--bits N", "Position quantization bits in 10..16 (default: 14)") do |v|
        val = v.to_i32?
        (val && val >= 10 && val <= 16) ? (position_bits = val) : cmd.fail("Invalid --bits value: #{v} (expected 10..16)")
      end
      cmd.parser.on("--no-positions", "Do not quantize POSITION attributes (leaves node transforms untouched)") { quantize_positions = false }
      cmd.parser.on("--no-normals", "Do not quantize NORMAL attributes") { quantize_normals = false }
      cmd.parser.on("--no-tangents", "Do not quantize TANGENT attributes") { quantize_tangents = false }
      cmd.parser.on("--no-uvs", "Do not quantize TEXCOORD attributes") { quantize_uvs = false }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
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
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Quantized #{positional[0]} -> #{dest}"
        stdout.puts "  Attributes quantized: pos=#{report.positions_quantized}, norm=#{report.normals_quantized}, tan=#{report.tangents_quantized}, uv=#{report.uvs_quantized}"
        stdout.puts "  Payload:              #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Quantize failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_compress(args : Array(String), stdout : IO, stderr : IO) : Int32
      quantize = true
      position_bits = 14
      quantize_positions = true
      level = 2
      filter_oct = true
      filter_exp = false
      exp_bits = 15
      compress_animations = false
      quat_bits = 12

      cmd = CommandParser.new("compress", "Usage: facet compress <input> -o <output> [options]")
      cmd.add_output
      cmd.parser.on("--no-quantize", "Compress existing attributes without applying KHR_mesh_quantization first") { quantize = false }
      cmd.parser.on("--no-positions", "Do not quantize POSITION attributes (leaves node transforms untouched)") { quantize_positions = false }
      cmd.parser.on("--bits N", "Position quantization bits in 10..16 (default: 14)") do |v|
        val = v.to_i32?
        (val && val >= 10 && val <= 16) ? (position_bits = val) : cmd.fail("Invalid --bits value: #{v} (expected 10..16)")
      end
      cmd.parser.on("--level L", "Meshopt vertex compression level 0..3 (default: 2)") do |v|
        val = v.to_i32?
        (val && val >= 0 && val <= 3) ? (level = val) : cmd.fail("Invalid --level value: #{v} (expected 0..3)")
      end
      cmd.parser.on("--no-oct-filter", "Disable OCTAHEDRAL filter encoding for quantized normals/tangents") { filter_oct = false }
      cmd.parser.on("--filter-exp", "Apply EXPONENTIAL filter encoding to unquantized FLOAT attributes") { filter_exp = true }
      cmd.parser.on("--exp-bits N", "Mantissa bit precision for EXPONENTIAL filter 1..24 (default: 15)") do |v|
        val = v.to_i32?
        (val && val >= 1 && val <= 24) ? (exp_bits = val) : cmd.fail("Invalid --exp-bits value: #{v} (expected 1..24)")
      end
      cmd.parser.on("--compress-animations", "Compress animation tracks using EXT_meshopt_compression (QUATERNION + EXPONENTIAL)") { compress_animations = true }
      cmd.parser.on("--quat-bits N", "Component bit precision for QUATERNION filter 4..16 (default: 12)") do |v|
        val = v.to_i32?
        (val && val >= 4 && val <= 16) ? (quat_bits = val) : cmd.fail("Invalid --quat-bits value: #{v} (expected 4..16)")
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet compress <input> -o <output> [options]"
        return 2
      end

      opts = Transforms::CompressOptions.new(
        quantize: quantize,
        position_bits: position_bits,
        quantize_positions: quantize_positions,
        level: level,
        filter_oct: filter_oct,
        filter_exp: filter_exp,
        exp_bits: exp_bits,
        compress_animations: compress_animations,
        quat_bits: quat_bits
      )
      report = Facet.compress(positional[0], dest, opts)
      if cmd.json_mode?
        stdout.puts report.to_json
      else
        stdout.puts "Compressed #{positional[0]} -> #{dest}"
        stdout.puts "  BufferViews compressed: #{report.views_compressed}"
        stdout.puts "  Animation views:        #{report.animation_views_compressed}" if report.animation_views_compressed > 0
        stdout.puts "  Geometry:               #{format_bytes(report.geometry_bytes_before)} -> #{format_bytes(report.geometry_bytes_after)}"
        stdout.puts "  Payload:                #{format_bytes(report.bytes_before)} -> #{format_bytes(report.bytes_after)}"
        warn_draco_skipped(report.draco_primitives_skipped, stderr)
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "Compress failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_collider(args : Array(String), stdout : IO, stderr : IO) : Int32
      mode = "convex"
      ratio = 0.15
      error = 0.05
      embed = false
      name : String? = nil
      max_verts = 64
      resolution = 32
      shell = false
      solve = false
      khr_physics = false
      physics_mass : Float64? = nil

      cmd = CommandParser.new("collider", "Usage: facet collider <input.glb|gltf> -o <output.glb|gltf> [options]")
      cmd.add_output
      cmd.parser.on("--mode MODE", "Collider mode: convex, trimesh, box, voxel, sphere, or capsule (default: convex)") { |v| mode = v }
      cmd.parser.on("--ratio R", "Target triangle ratio for --mode trimesh/voxel (default: 0.15)") do |v|
        val = v.to_f64?
        (val && val > 0.0 && val <= 1.0 && val.finite?) ? (ratio = val) : cmd.fail("Invalid --ratio value: #{v}")
      end
      cmd.parser.on("--error E", "Max error threshold for --mode trimesh/voxel (default: 0.05)") do |v|
        val = v.to_f64?
        (val && val >= 0.0 && val.finite?) ? (error = val) : cmd.fail("Invalid --error value: #{v}")
      end
      cmd.parser.on("--embed", "Embed collider node into input scene (default: standalone)") { embed = true }
      cmd.parser.on("--name NAME", "Collider node name (default: Collider-convcolonly / Collider-colonly)") { |v| name = v }
      cmd.parser.on("--max-verts N", "Max hull vertices for --mode convex (default: 64)") do |v|
        val = v.to_i32?
        (val && val >= 4) ? (max_verts = val) : cmd.fail("Invalid --max-verts value: #{v}")
      end
      cmd.parser.on("--resolution N", "Voxel grid resolution 4..256 for --mode voxel (default: 32)") do |v|
        val = v.to_i32?
        (val && val >= 4 && val <= 256) ? (resolution = val) : cmd.fail("Invalid --resolution value: #{v} (expected 4..256)")
      end
      cmd.parser.on("--shell", "Generate a two-sided shell for --mode voxel") { shell = true }
      cmd.parser.on("--solve", "Fit voxel output positions closely to source surface for --mode voxel") { solve = true }
      cmd.parser.on("--khr-physics", "Emit KHR_physics_rigid_bodies and KHR_implicit_shapes extensions") { khr_physics = true }
      cmd.parser.on("--mass M", "Rigid body mass in kg for --khr-physics (implies --khr-physics)") do |v|
        val = v.to_f64?
        if val && val > 0.0 && val.finite?
          physics_mass = val
          khr_physics = true
        else
          cmd.fail("Invalid --mass value: #{v}")
        end
      end
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      dest = cmd.output_path
      positional = cmd.positional
      if positional.size != 1 || dest.nil? || dest.empty?
        stderr.puts "Usage: facet collider <input.glb|gltf> -o <output.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::ColliderOptions.new(
        mode: mode,
        ratio: ratio,
        error: error,
        embed: embed,
        name: name,
        max_verts: max_verts,
        resolution: resolution,
        shell: shell,
        solve: solve,
        khr_physics: khr_physics,
        physics_mass: physics_mass
      )
      rep = Facet.collider(positional[0], dest, opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "Collider (#{rep.mode}, #{rep.embedded? ? "embedded" : "standalone"} '#{rep.node_name}'): #{rep.source_triangles} -> #{rep.collider_triangles} tris (#{rep.collider_vertices} verts)"
        stdout.puts "  Payload: #{format_bytes(rep.bytes_before)} -> #{format_bytes(rep.bytes_after)}"
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "collider failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.run_cluster_lod(args : Array(String), stdout : IO, stderr : IO) : Int32
      max_vertices = 64
      max_triangles = 128
      partition_size = 16
      out_bin : String? = nil

      cmd = CommandParser.new("cluster-lod", "Usage: facet cluster-lod <input.glb|gltf> [options]")
      cmd.parser.on("--max-vertices N", "Max vertices per cluster in 3..256 (default: 64)") do |v|
        val = v.to_i32?
        (val && val >= 3 && val <= 256) ? (max_vertices = val) : cmd.fail("Invalid --max-vertices value: #{v} (expected 3..256)")
      end
      cmd.parser.on("--max-triangles N", "Max triangles per cluster in 4..256 (default: 128)") do |v|
        val = v.to_i32?
        (val && val >= 4 && val <= 256) ? (max_triangles = val) : cmd.fail("Invalid --max-triangles value: #{v} (expected 4..256)")
      end
      cmd.parser.on("--partition-size N", "Target clusters per partition group in 2..128 (default: 16)") do |v|
        val = v.to_i32?
        (val && val >= 2 && val <= 128) ? (partition_size = val) : cmd.fail("Invalid --partition-size value: #{v} (expected 2..128)")
      end
      cmd.parser.on("--out-bin PATH", "Write packed binary cluster/meshlet DAG payload to PATH") { |v| out_bin = v }
      cmd.add_json
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.size != 1
        stderr.puts "Usage: facet cluster-lod <input.glb|gltf> [options]"
        return 2
      end

      opts = Transforms::ClusterLodOptions.new(
        max_vertices: max_vertices,
        max_triangles: max_triangles,
        partition_size: partition_size,
        out_bin: out_bin
      )
      rep = Facet.cluster_lod(positional[0], opts)
      if cmd.json_mode?
        stdout.puts rep.to_json
      else
        stdout.puts "Cluster LOD hierarchy for #{positional[0]}:"
        stdout.puts "  Meshes: #{rep.meshes_processed}  Groups: #{rep.total_groups}  Clusters: #{rep.total_clusters}  Max depth: #{rep.max_depth}"
        stdout.puts "  Avg tris/cluster: #{rep.avg_triangles_per_cluster}  Meshlet payload: #{format_bytes(rep.total_meshlet_bytes)}"
        if bpath = rep.bin_path
          stdout.puts "  Wrote binary archive: #{bpath} (#{format_bytes(rep.bin_bytes)})"
        end
      end
      0
    rescue ex : Facet::Error
      emit_error(ex.message || "cluster-lod failed", cmd.try(&.json_mode?) == true, stdout, stderr)
      1
    end

    private def self.warn_draco_skipped(count : Int32, stderr : IO) : Nil
      return if count <= 0
      stderr.puts "Warning: Skipped #{count} Draco-compressed primitive(s) (#{Schema::Extensions::KHR_DRACO_MESH_COMPRESSION} decoding is not supported)"
    end
  end
end
