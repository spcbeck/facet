module Facet
  module CLI
    module Completions
      record CommandSpec,
        name : String,
        summary : String,
        flags : Array(String)

      COMMANDS = [
        CommandSpec.new("inspect", "Inspect glTF/GLB geometry, textures, animations, and VRAM", ["--animations-only", "--fast", "--mesh-metrics", "--jobs", "--json", "--help"]),
        CommandSpec.new("pack", "Pack .gltf and external resources into .glb", ["--output", "--external-dir", "--pixel-hash", "--link-only", "--json", "--help"]),
        CommandSpec.new("unpack", "Unpack .glb into .gltf, .bin, and images", ["--output", "--json", "--help"]),
        CommandSpec.new("extract", "Extract embedded images to a directory", ["--output", "--material", "--slot", "--format", "--quality", "--lossless", "--json", "--help"]),
        CommandSpec.new("externalize-images", "Link or extract embedded images to external URIs", ["--output", "--in-place", "--external-dir", "--pixel-hash", "--link-only", "--format", "--quality", "--lossless", "--material", "--slot", "--json", "--help"]),
        CommandSpec.new("check", "Validate glTF/GLB structure, deep data, and budgets", ["--max-triangles", "--min-triangles", "--max-draw-calls", "--max-texture-size", "--max-file-size", "--require-pow2", "--require-node", "--require-animation", "--require-normals", "--require-uvs", "--target-length", "--length-axis", "--length-tol", "--min-y", "--max-y", "--min-y-min", "--min-y-max", "--max-y-min", "--max-y-max", "--y-tol", "--center-x-tol", "--center-z-tol", "--require-material-prefix", "--require-material", "--forbid-material-prefix", "--forbid-material-regex", "--forbid-untextured-materials", "--allow-untextured-material", "--allow-untextured-materials", "--deep", "--no-anim-overlaps", "--forbid-node-prefix", "--require-node-prefix", "--check-uv-bounds", "--min-uv-utilization", "--check-degenerate-tris", "--check-textures", "--check-normal-maps", "--min-texture-std", "--max-uv-overlap", "--min-texel-density", "--max-texel-density", "--check-non-manifold", "--include-metrics", "--max-splats", "--forbid-uncompressed-splats", "--require-physics-collider", "--strict", "--config", "--cache", "--jobs", "--quiet", "--json", "--help"]),
        CommandSpec.new("prune", "Remove unreferenced resources and compact buffer gaps", ["--output", "--strip-default-extensions", "--json", "--help"]),
        CommandSpec.new("dedup", "Deduplicate images, samplers, textures, materials, and accessors", ["--output", "--preserve-material", "--preserve-materials", "--preserve-node", "--json", "--help"]),
        CommandSpec.new("normalize", "Center, ground, and scale scene bounds", ["--output", "--ground", "--no-center", "--scale-to", "--json", "--help"]),
        CommandSpec.new("resize", "Resize or re-encode glTF/GLB textures", ["--output", "--max-size", "--format", "--quality", "--filter", "--pow2", "--lossless", "--lossless-data", "--ktx2-mode", "--color-max-size", "--normal-max-size", "--orm-max-size", "--emissive-max-size", "--json", "--help"]),
        CommandSpec.new("tex", "Batch process standalone PNG/JPEG/WebP/KTX2 textures", ["--output", "--in-place", "--config", "--max-size", "--color-max-size", "--normal-max-size", "--orm-max-size", "--format", "--quality", "--filter", "--pow2", "--lossless", "--lossless-data", "--ktx2-mode", "--no-renormalize-normals", "--dilate", "--flip-normal-y", "--height-to-normal", "--normal-strength", "--swizzle", "--cache", "--jobs", "--json", "--help"]),
        CommandSpec.new("replace-image", "Swap or bind embedded material slot image(s)", ["--output", "--in-place", "--image", "--material-slot", "--bind-slot", "--bind-orm", "--target", "--with", "--name", "--rename", "--preserve-format", "--lossless", "--quality", "--json", "--help"]),
        CommandSpec.new("orm-pack", "Pack or unpack AO/Roughness/Metallic ORM textures", ["--output", "--unpack", "--prefix", "--ao", "--roughness", "--metallic", "--size", "--default-ao", "--default-roughness", "--default-metallic", "--format", "--quality", "--json", "--help"]),
        CommandSpec.new("bake", "Bake single-mesh AO, curvature, thickness, and bent-normal maps", ["--output", "--in-place", "--maps", "--map", "--size", "--samples", "--bias", "--distance", "--bleed", "--uv-set", "--material", "--merge-materials", "--per-material", "--format", "--quality", "--lossless", "--lossy", "--embed", "--no-embed", "--maps-dir", "--pack-orm", "--roughness", "--metallic", "--default-roughness", "--default-metallic", "--normal-space", "--curvature-strength", "--ao-strength", "--jobs", "--json", "--help"]),
        CommandSpec.new("weld", "Merge duplicate vertices into indexed geometry", ["--output", "--tolerance", "--json", "--help"]),
        CommandSpec.new("join", "Merge static meshes sharing materials", ["--output", "--keep-nodes", "--keep-largest-name", "--preserve-prefix", "--preserve-node", "--preserve-glob", "--preserve-markers", "--preserve-material", "--preserve-materials", "--merge-identical-anims", "--json", "--help"]),
        CommandSpec.new("atlas", "Bin-pack opaque materials into texture atlases", ["--output", "--max-size", "--padding", "--format", "--quality", "--lossless", "--lossy", "--no-join", "--no-untextured", "--preserve-material", "--preserve-materials", "--preserve-node", "--json", "--help"]),
        CommandSpec.new("reorder", "Optimize vertex cache, overdraw, and fetch locality", ["--output", "--no-vcache", "--no-overdraw", "--overdraw-threshold", "--no-vfetch", "--json", "--help"]),
        CommandSpec.new("simplify", "Simplify mesh triangles via meshoptimizer", ["--output", "--ratio", "--error", "--lock-border", "--no-vcache", "--no-weld", "--skip-materials", "--skip-material", "--protect-prefixes", "--protect-prefix", "--json", "--help"]),
        CommandSpec.new("quantize", "Quantize geometry attributes (KHR_mesh_quantization)", ["--output", "--bits", "--no-positions", "--no-normals", "--no-tangents", "--no-uvs", "--json", "--help"]),
        CommandSpec.new("compress", "Compress geometry streams (EXT_meshopt_compression)", ["--output", "--no-quantize", "--no-positions", "--bits", "--level", "--no-oct-filter", "--filter-exp", "--exp-bits", "--compress-animations", "--quat-bits", "--json", "--help"]),
        CommandSpec.new("lod", "Generate multi-tier _lodN GLB files", ["--output-dir", "--config", "--tiers", "--error", "--lock-border", "--no-weld", "--join", "--preserve-prefix", "--preserve-node", "--preserve-markers", "--preserve-material", "--preserve-materials", "--merge-identical-anims", "--skip-materials", "--skip-material", "--protect-prefixes", "--protect-prefix", "--remesh-resolution", "--format", "--quality", "--filter", "--pow2", "--lossless", "--lossless-data", "--ktx2-mode", "--color-max-size", "--normal-max-size", "--orm-max-size", "--emissive-max-size", "--tangents", "--quantize", "--compress", "--jobs", "--json", "--help"]),
        CommandSpec.new("collider", "Generate convex hull, trimesh, box, voxel, sphere, or capsule collider", ["--output", "--mode", "--ratio", "--error", "--embed", "--name", "--max-verts", "--resolution", "--shell", "--solve", "--khr-physics", "--mass", "--json", "--help"]),
        CommandSpec.new("cluster-lod", "Build continuous cluster LOD hierarchy (clusterlod.h)", ["--max-vertices", "--max-triangles", "--partition-size", "--out-bin", "--json", "--help"]),
        CommandSpec.new("instance", "Collapse identical nodes into EXT_mesh_gpu_instancing", ["--output", "--min-instances", "--preserve-prefix", "--json", "--help"]),
        CommandSpec.new("scene", "Bake negative scales, flatten wrappers, scale, or rename nodes", ["--output", "--bake-negative-scale", "--flatten-empty", "--cm-to-m", "--scale", "--z-up-to-y-up", "--pivot", "--rename", "--replace", "--preserve-prefix", "--json", "--help"]),
        CommandSpec.new("skin", "Clamp bone weights, prune joints, and repair IBMs", ["--output", "--max-influences", "--weight-threshold", "--no-prune-joints", "--no-validate-ibm", "--json", "--help"]),
        CommandSpec.new("report", "Generate Markdown, HTML, SARIF, or JSON CI reports", ["--output", "--format", "--config", "--deep", "--check-textures", "--no-dups", "--top", "--title", "--cache", "--fail-on-error", "--jobs", "--help"]),
        CommandSpec.new("watch", "Poll paths and run check, optimize, or tex on changes", ["--action", "--interval", "--debounce", "--max-cycles", "--output", "--config", "--cache", "--deep", "--check-textures", "--jobs", "--json", "--help"]),
        CommandSpec.new("tangents", "Generate VEC4 TANGENT attributes", ["--output", "--all", "--overwrite", "--json", "--help"]),
        CommandSpec.new("anim", "Drop, rename, strip, or resample animation clips", ["--output", "--drop-clip", "--rename-clip", "--strip-channel", "--resample", "--tolerance", "--json", "--help"]),
        CommandSpec.new("diff", "Compare two glTF/GLB exports", ["--json", "--help"]),
        CommandSpec.new("audit-dups", "Find duplicate images and meshes across assets", ["--min-bytes", "--top", "--images-only", "--pixel-hash", "--byte-hash", "--external-dir", "--jobs", "--json", "--help"]),
        CommandSpec.new("mat", "List, patch factors/extensions, or bind PBR textures", ["--output", "--in-place", "--list", "--match", "--roughness", "--roughness-min", "--roughness-max", "--metallic", "--metallic-min", "--metallic-max", "--double-sided", "--alpha-mode", "--alpha-cutoff", "--strip-default-extensions", "--remove-extension", "--set-texture", "--bind-slot", "--bind-orm", "--orm-ao", "--orm-roughness", "--orm-metallic", "--orm-format", "--json", "--help"]),
        CommandSpec.new("montage", "Stitch raster images into a grid montage or visual diff sheet", ["--output", "--cols", "--padding", "--tile-size", "--fit", "--bg", "--title", "--labels", "--label", "--label-from-glb", "--label-template", "--quality", "--filter", "--diff", "--diff-gain", "--pixel-threshold", "--bg-tolerance", "--min-ssim", "--min-fg-ssim", "--max-changed", "--max-fg-changed", "--max-mae", "--json", "--help"]),
        CommandSpec.new("img-diff", "Compare renders using SSIM, FG-SSIM, PSNR, and MAE", ["--pair", "--heatmap", "--heatmap-dir", "--gain", "--pixel-threshold", "--bg-tolerance", "--min-ssim", "--min-fg-ssim", "--max-changed", "--max-fg-changed", "--max-mae", "--quality", "--filter", "--jobs", "--json", "--help"]),
        CommandSpec.new("uv-plot", "Render TEXCOORD_0 wireframe/overlap PNG and UV metrics", ["--output", "--size", "--material", "--all", "--no-wireframe", "--no-overlaps", "--quality", "--json", "--help"]),
        CommandSpec.new("godot-imports", "Normalize Godot .import files and prune orphaned .ctex", ["--config", "--project-root", "--dry-run", "--check", "--fail-unknown", "--prune-orphans", "--jobs", "--json", "--help"]),
        CommandSpec.new("optimize", "Run preset optimization pipeline", ["--output", "--in-place", "--config", "--no-dedup", "--join", "--join-keep-nodes", "--keep-largest-name", "--preserve-prefix", "--preserve-node", "--preserve-glob", "--preserve-markers", "--preserve-material", "--preserve-materials", "--merge-identical-anims", "--no-weld", "--simplify-ratio", "--simplify-error", "--lock-border", "--skip-materials", "--skip-material", "--protect-prefixes", "--protect-prefix", "--tangents", "--no-reorder", "--anim-resample", "--anim-tolerance", "--no-prune", "--strip-default-extensions", "--weld-tolerance", "--max-size", "--format", "--quality", "--filter", "--pow2", "--lossless", "--lossless-data", "--ktx2-mode", "--color-max-size", "--normal-max-size", "--orm-max-size", "--emissive-max-size", "--normalize", "--ground", "--no-center", "--scale-to", "--quantize", "--compress", "--emit-lods", "--no-emit-lods", "--lod-tiers", "--lod-error", "--lod-lock-border", "--lod-output-dir", "--lod-remesh-resolution", "--cache", "--jobs", "--json", "--help"]),
        CommandSpec.new("completions", "Generate shell completions (bash, zsh, fish)", ["--help"]),
      ]

      def self.generate(shell : String) : String
        case shell.downcase
        when "bash" then generate_bash
        when "zsh"  then generate_zsh
        when "fish" then generate_fish
        else
          raise ValidationError.new("Unsupported shell '#{shell}' (expected bash, zsh, or fish)")
        end
      end

      private def self.generate_bash : String
        cmd_names = COMMANDS.map(&.name).join(" ")
        String.build do |io|
          io.puts "# Bash completion for facet"
          io.puts "_facet_completions() {"
          io.puts "  local cur cmd"
          io.puts "  COMPREPLY=()"
          io.puts "  cur=\"${COMP_WORDS[COMP_CWORD]}\""
          io.puts ""
          io.puts "  if [[ ${COMP_CWORD} -eq 1 ]]; then"
          io.puts "    if [[ \"${cur}\" == -* ]]; then"
          io.puts "      COMPREPLY=( $(compgen -W \"-v --version -h --help\" -- \"${cur}\") )"
          io.puts "    else"
          io.puts "      COMPREPLY=( $(compgen -W \"#{cmd_names} help\" -- \"${cur}\") )"
          io.puts "    fi"
          io.puts "    return 0"
          io.puts "  fi"
          io.puts ""
          io.puts "  cmd=\"${COMP_WORDS[1]}\""
          io.puts "  if [[ \"${cmd}\" == \"help\" && ${COMP_CWORD} -eq 2 ]]; then"
          io.puts "    COMPREPLY=( $(compgen -W \"#{cmd_names}\" -- \"${cur}\") )"
          io.puts "    return 0"
          io.puts "  fi"
          io.puts "  if [[ \"${cmd}\" == \"completions\" && \"${cur}\" != -* ]]; then"
          io.puts "    COMPREPLY=( $(compgen -W \"bash zsh fish\" -- \"${cur}\") )"
          io.puts "    return 0"
          io.puts "  fi"
          io.puts ""
          io.puts "  local flags=\"\""
          io.puts "  case \"${cmd}\" in"
          COMMANDS.each do |spec|
            io.puts "    #{spec.name}) flags=\"#{spec.flags.join(" ")}\" ;;"
          end
          io.puts "  esac"
          io.puts ""
          io.puts "  if [[ \"${cur}\" == -* && -n \"${flags}\" ]]; then"
          io.puts "    COMPREPLY=( $(compgen -W \"${flags}\" -- \"${cur}\") )"
          io.puts "    return 0"
          io.puts "  fi"
          io.puts ""
          io.puts "  COMPREPLY=( $(compgen -f -- \"${cur}\") )"
          io.puts "  return 0"
          io.puts "}"
          io.puts "complete -o default -F _facet_completions facet"
        end
      end

      private def self.generate_zsh : String
        String.build do |io|
          io.puts "#compdef facet"
          io.puts ""
          io.puts "_facet() {"
          io.puts "  local -a commands"
          io.puts "  commands=("
          COMMANDS.each do |spec|
            desc = spec.summary.gsub('\'', "'\\''")
            io.puts "    '#{spec.name}:#{desc}'"
          end
          io.puts "  )"
          io.puts ""
          io.puts "  if (( CURRENT == 2 )); then"
          io.puts "    _describe 'command' commands"
          io.puts "    return 0"
          io.puts "  fi"
          io.puts ""
          io.puts "  local subcmd=\"${words[2]}\""
          io.puts "  if [[ \"$subcmd\" == \"completions\" && \"${words[CURRENT]}\" != -* ]]; then"
          io.puts "    compadd -- bash zsh fish"
          io.puts "    return 0"
          io.puts "  fi"
          io.puts ""
          io.puts "  local -a flags"
          io.puts "  case \"$subcmd\" in"
          COMMANDS.each do |spec|
            flag_items = spec.flags.map { |f| "'#{f}'" }.join(" ")
            io.puts "    #{spec.name}) flags=(#{flag_items}) ;;"
          end
          io.puts "  esac"
          io.puts ""
          io.puts "  if [[ \"${words[CURRENT]}\" == -* ]]; then"
          io.puts "    compadd -a -- flags"
          io.puts "  else"
          io.puts "    _files"
          io.puts "  fi"
          io.puts "}"
          io.puts ""
          io.puts "_facet \"$@\""
        end
      end

      private def self.generate_fish : String
        String.build do |io|
          io.puts "# Fish completions for facet"
          COMMANDS.each do |spec|
            desc = spec.summary.gsub('"', "\\\"")
            io.puts "complete -c facet -f -n \"__fish_use_subcommand\" -a \"#{spec.name}\" -d \"#{desc}\""
          end
          io.puts "complete -c facet -f -n \"__fish_seen_subcommand_from completions\" -a \"bash zsh fish\""
          COMMANDS.each do |spec|
            spec.flags.each do |flag|
              long_name = flag.lchop("--")
              io.puts "complete -c facet -n \"__fish_seen_subcommand_from #{spec.name}\" -l \"#{long_name}\""
            end
          end
        end
      end
    end

    private def self.run_completions(args : Array(String), stdout : IO, stderr : IO) : Int32
      cmd = CommandParser.new("completions", "Usage: facet completions <bash|zsh|fish>")
      if code = cmd.parse(args, stdout, stderr)
        return code
      end

      positional = cmd.positional
      if positional.size != 1
        stderr.puts "Usage: facet completions <bash|zsh|fish>"
        return 2
      end

      stdout.puts Completions.generate(positional[0])
      0
    rescue ex : ValidationError
      stderr.puts ex.message || "Unsupported shell"
      2
    end
  end
end
