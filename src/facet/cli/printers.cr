module Facet
  module CLI
    private def self.print_main_help(io : IO) : Nil
      io.puts <<-HELP
        facet #{Facet::VERSION} — Fast glTF 2.0 / GLB asset toolkit

        Usage:
          facet <command> [options]

        Commands:
          inspect <path...>            Inspect glTF/GLB file(s) or directory (geometry, textures, anims, VRAM)
          pack <input> -o <out.glb>    Pack .gltf and external resources into .glb (--external-dir supported)
          unpack <input> -o <out.gltf> Unpack .glb into .gltf, .bin, and external image files
          extract <file> -o <dir>      Extract embedded/data-URI images (--material, --slot, --format)
          externalize-images <in> ...  Link or extract embedded images to relative external URIs
          check <path...> [options]    Validate file(s) or directory (--deep, budgets, pipeline assertions)
          prune <input> -o <output>    Remove unreferenced nodes, meshes, materials, and buffer gaps
          dedup <input> -o <output>    Deduplicate identical images, samplers, textures, materials, accessors
          normalize <input> -o <out>   Center, ground (--ground), and scale scene bounds
          resize <input> -o <output>   Resize and/or convert embedded/external raster textures
          tex <input...> [options]     Resize, renormalize normals, or convert standalone image files
          replace-image <in> -o <out>  Swap or bind embedded material slot image(s)
          orm-pack -o <output>         Pack AO/Roughness/Metallic maps into an ORM texture
          bake <in> -o <out>           Bake single-mesh AO, curvature, thickness, and bent-normal maps
          weld <input> -o <output>     Merge duplicate vertices and rebuild indexed meshes
          join <input> -o <output>     Merge static meshes sharing materials into fewer draw calls
          atlas <input> -o <output>    Bin-pack opaque materials into texture atlases and remap UVs
          reorder <input> -o <output>  Optimize vertex cache, overdraw, and vertex fetch (meshopt)
          simplify <input> -o <output> Simplify mesh triangles & optimize vertex cache (meshoptimizer)
          quantize <input> -o <output> Quantize positions/normals/tangents/UVs (KHR_mesh_quantization)
          compress <input> -o <output> Quantize + compress geometry streams (EXT_meshopt_compression)
          lod <input> [-o <dir>]       Generate _lod1/_lod2 GLBs from ratio[@max_tex] tiers
          collider <in> -o <out>       Generate convex hull, trimesh, box, or voxel collider
          cluster-lod <input>          Build continuous cluster LOD hierarchy (clusterlod.h)
          instance <in> -o <out>       Collapse identical static meshes into EXT_mesh_gpu_instancing
          scene <in> -o <out>          Bake negative scales, flatten wrappers, scale, pivot, rename nodes
          skin <in> -o <out>           Clamp/renormalize bone weights, prune unused joints, repair IBMs
          report <path...> [options]   Generate CI/CD asset reports (--format md|html|sarif|json)
          watch <path...> [options]    Poll paths and auto-run check/optimize/tex on modified assets
          tangents <input> -o <output> Generate VEC4 TANGENT attributes for normal-mapped primitives
          anim <input> -o <output>     Drop/rename clips, strip channels, resample keyframes
          diff <before> <after>        Compare geometry, draw calls, bounds, VRAM, and names
          audit-dups <path...>         Find duplicate embedded images & meshes across files
          mat <input> [options]        List, patch factors/extensions, or bind PBR textures
          montage <img...> -o <out>    Stitch raster images into a labeled grid montage (--diff supported)
          img-diff <before> <after>    Compare renders (SSIM, FG-SSIM, PSNR, changed %, thermal heatmap)
          uv-plot <input> -o <out>     Render TEXCOORD_0 wireframe/overlap PNG and UV/texel-density metrics
          godot-imports <path...>      Normalize Godot .import texture params and prune orphan .ctex
          optimize <input> -o <output> Run preset (dedup -> join -> weld -> simplify -> resize -> prune)
          completions <shell>          Generate shell completion scripts (bash, zsh, fish)

        Global Options:
          -v, --version                Print version
          -h, --help                   Show this help message
        HELP
    end

    private def self.print_inspect_report(r : Inspector::Report, io : IO) : Nil
      io.puts "File:         #{r.file || "<memory>"} (#{r.format.upcase}, #{format_bytes(r.file_size)})"
      io.puts "glTF Version: #{r.gltf_version}"
      io.puts "Generator:    #{r.generator}" if r.generator
      io.puts "Copyright:    #{r.copyright}" if r.copyright

      unless r.extensions_used.empty?
        io.puts "Extensions:   #{r.extensions_used.join(", ")}"
      end
      unless r.extensions_required.empty?
        io.puts "Required Ext: #{r.extensions_required.join(", ")}"
      end

      io.puts ""
      io.puts "Scene Summary"
      io.puts "  Scenes: #{r.scenes}  Nodes: #{r.nodes}  Meshes: #{r.meshes}  Primitives: #{r.primitives}  Draw calls: #{r.draw_calls}"
      io.puts "  Triangles: #{r.triangles}  Vertices: #{r.vertices}  UV channels: #{r.uv_channels}"
      io.puts "  Materials: #{r.materials}  Textures: #{r.textures}  Images: #{r.images}  Animations: #{r.animations}  Skins: #{r.skins}  Cameras: #{r.cameras}"

      if (bmin = r.bounds_min) && (bmax = r.bounds_max) && (dims = r.dimensions)
        io.puts ""
        io.puts "Bounds (world)"
        io.puts "  Min:  [#{format_vec(bmin)}]"
        io.puts "  Max:  [#{format_vec(bmax)}]"
        io.puts "  Size: [#{format_vec(dims)}]"
      end

      unless r.mesh_summaries.empty?
        io.puts ""
        io.puts "Meshes"
        r.mesh_summaries.each do |mesh|
          label = mesh.name || "mesh_#{mesh.index}"
          io.puts "  [#{mesh.index}] #{label.ljust(24)} prims=#{mesh.primitives}  tris=#{mesh.triangles}  verts=#{mesh.vertices}  uvs=#{mesh.uv_channels}"
        end
      end

      unless r.image_summaries.empty?
        io.puts ""
        io.puts "Images"
        r.image_summaries.each do |img|
          label = img.name || "image_#{img.index}"
          dims = (img.width && img.height) ? "#{img.width}x#{img.height}" : "?x?"
          pot = img.power_of_two.nil? ? "" : (img.power_of_two ? " POT" : " non-POT")
          vram = img.estimated_vram_bytes.try { |bytes| " vram=#{format_bytes(bytes)}" } || ""
          io.puts "  [#{img.index}] #{label.ljust(20)} #{img.mime_type.ljust(12)} #{dims.ljust(11)} #{format_bytes(img.byte_size).ljust(9)} #{img.storage}#{pot}#{vram}"
        end
      end

      unless r.animation_summaries.empty?
        io.puts ""
        io.puts "Animations"
        r.animation_summaries.each do |anim|
          label = anim.name || "anim_#{anim.index}"
          cyclic_str = anim.cyclic? ? "cyclic" : "non-cyclic"
          targets = anim.target_nodes.empty? ? "" : "  targets=[#{anim.target_nodes.join(", ")}]"
          io.puts "  [#{anim.index}] #{label.ljust(22)} #{anim.duration_s}s  ch=#{anim.channels}  #{cyclic_str}#{targets}"
        end
      end

      unless r.animation_overlaps.empty?
        io.puts ""
        io.puts "Animation Overlaps"
        r.animation_overlaps.each do |overlap|
          io.puts "  #{overlap.clips.join(" <-> ")}: #{overlap.channel_count} channel(s) on [#{overlap.nodes.join(", ")}]"
        end
      end

      b = r.byte_breakdown
      io.puts ""
      io.puts "Byte Breakdown"
      io.puts "  JSON:       #{format_bytes(b.json_bytes)} (#{b.json_bytes} B)"
      io.puts "  Buffers:    #{format_bytes(b.buffer_bytes)} (#{b.buffer_bytes} B)"
      io.puts "  Geometry:   #{format_bytes(b.geometry_bytes)} (#{b.geometry_bytes} B)"
      io.puts "  Images:     #{format_bytes(b.image_bytes)} (#{b.image_bytes} B)"
      io.puts "  Est. VRAM:  #{format_bytes(b.total_estimated_vram_bytes)} (#{b.total_estimated_vram_bytes} B)"

      if mm = r.mesh_metrics
        io.puts ""
        io.puts "Mesh Quality"
        io.puts "  UV Coverage:    #{(mm.uv_coverage_fraction * 100.0).round(2)}%"
        io.puts "  UV Overlap Max: #{(mm.max_uv_overlap_fraction * 100.0).round(2)}%"
        io.puts "  Max Tri UV:     #{mm.max_tri_uv_area}"
        io.puts "  Texel Density:  min=#{mm.texel_density_min} / med=#{mm.texel_density_median} / max=#{mm.texel_density_max} px/m"
        io.puts "  Topology:       #{mm.non_manifold_edges} non-manifold, #{mm.boundary_edges} boundary edge(s) | ACMR-16: #{mm.acmr_16}"
      end
    end

    private def self.print_check_result(r : Checker::CheckResult, io : IO) : Nil
      status = r.passed? ? "PASS" : "FAIL"
      io.puts "[#{status}] #{r.file} (#{r.error_count} error(s), #{r.warning_count} warning(s))"
      if m = r.metrics
        ext_str = (d = m.extents) ? " extents=[#{format_vec(d)}]" : ""
        io.puts "  METRICS tris=#{m.triangles} dc=#{m.draw_calls} vram=#{format_bytes(m.estimated_vram_bytes)} size=#{format_bytes(m.file_size)}#{ext_str}"
      end
      r.issues.each do |issue|
        io.puts "  #{issue.severity.upcase.ljust(7)} [#{issue.code}] #{issue.path}: #{issue.message}"
      end
    end

    private def self.print_batch_check(b : Batch::BatchCheckResult, io : IO, quiet : Bool) : Nil
      b.results.each do |res|
        next if quiet && res.passed? && res.warning_count == 0
        print_check_result(res, io)
      end
      status = b.passed? ? "PASS" : "FAIL"
      io.puts "[#{status}] #{b.passed_files}/#{b.total_files} file(s) passed (#{b.total_errors} error(s), #{b.total_warnings} warning(s)) in #{b.duration_ms} ms"
    end

    private def self.print_batch_inspect(b : Batch::BatchInspectResult, io : IO) : Nil
      io.puts "Inspected #{b.total_files} file(s) in #{b.duration_ms} ms"
      io.puts ""
      b.reports.each do |report|
        name = report.file || "<memory>"
        vram = format_bytes(report.byte_breakdown.total_estimated_vram_bytes)
        io.puts "  #{name.ljust(48)} tris=#{report.triangles.to_s.rjust(7)}  dc=#{report.draw_calls.to_s.rjust(3)}  imgs=#{report.images.to_s.rjust(2)}  anims=#{report.animations.to_s.rjust(2)}  vram=#{vram.rjust(9)}  size=#{format_bytes(report.file_size)}"
      end
    end

    private def self.print_diff_report(r : Diff::DiffReport, io : IO) : Nil
      io.puts "Diff: #{r.before_file || "<before>"} -> #{r.after_file || "<after>"}"
      io.puts ""
      print_delta_line(io, "File size", r.file_size, bytes: true)
      print_delta_line(io, "Est. VRAM", r.estimated_vram_bytes, bytes: true)
      print_delta_line(io, "Triangles", r.triangles)
      print_delta_line(io, "Vertices", r.vertices)
      print_delta_line(io, "Draw calls", r.draw_calls)
      print_delta_line(io, "Meshes", r.meshes)
      print_delta_line(io, "Materials", r.materials)
      print_delta_line(io, "Images", r.images)
      print_delta_line(io, "Animations", r.animations)

      if (db = r.dimensions_before) && (da = r.dimensions_after)
        io.puts "  #{"Dimensions".ljust(14)} [#{format_vec(db)}] -> [#{format_vec(da)}]"
      end
      io.puts "  Nodes +: #{r.nodes_added.join(", ")}" unless r.nodes_added.empty?
      io.puts "  Nodes -: #{r.nodes_removed.join(", ")}" unless r.nodes_removed.empty?
      io.puts "  Anims +: #{r.animations_added.join(", ")}" unless r.animations_added.empty?
      io.puts "  Anims -: #{r.animations_removed.join(", ")}" unless r.animations_removed.empty?
    end

    private def self.print_delta_line(io : IO, label : String, d : Diff::MetricDelta, bytes : Bool = false) : Nil
      b_str = bytes ? format_bytes(d.before) : d.before.to_s
      a_str = bytes ? format_bytes(d.after) : d.after.to_s
      sign = d.delta > 0 ? "+" : ""
      d_str = bytes ? "#{sign}#{format_bytes(d.delta)}" : "#{sign}#{d.delta}"
      pct = d.percent ? " (#{d.delta > 0 ? "+" : ""}#{d.percent}%)" : ""
      io.puts "  #{label.ljust(14)} #{b_str.rjust(11)} -> #{a_str.ljust(11)}  #{d_str}#{pct}"
    end

    private def self.emit_error(message : String, json_mode : Bool, stdout : IO, stderr : IO) : Nil
      if json_mode
        stdout.puts({error: message}.to_json)
      else
        stderr.puts "Error: #{message}"
      end
    end

    private def self.format_vec(v : Array(Float64)) : String
      v.map(&.round(4).to_s).join(", ")
    end

    private def self.format_bytes(bytes : Int64) : String
      Format.bytes(bytes)
    end
  end
end
