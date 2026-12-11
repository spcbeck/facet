require "option_parser"
require "json"
require "./cli/options"
require "./cli/completions"
require "./cli/printers"
require "./cli/commands/inspect_check"
require "./cli/commands/io"
require "./cli/commands/geometry"
require "./cli/commands/scene_anim"
require "./cli/commands/textures"
require "./cli/commands/bake"
require "./cli/commands/raster"
require "./cli/commands/pipelines"
require "./cli/commands/ci"

module Facet
  module CLI
    def self.run(args : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      if args.empty?
        print_main_help(stdout)
        return 0
      end

      first = args[0]
      case first
      when "-v", "--version"
        stdout.puts "facet #{Facet::VERSION}"
        0
      when "-h", "--help", "help"
        if args.size > 1 && first == "help"
          return run([args[1], "--help"], stdout, stderr)
        end
        print_main_help(stdout)
        0
      when "inspect"
        run_inspect(args[1..], stdout, stderr)
      when "pack"
        run_pack(args[1..], stdout, stderr)
      when "unpack"
        run_unpack(args[1..], stdout, stderr)
      when "extract"
        run_extract(args[1..], stdout, stderr)
      when "externalize-images"
        run_externalize_images(args[1..], stdout, stderr)
      when "check"
        run_check(args[1..], stdout, stderr)
      when "prune"
        run_prune(args[1..], stdout, stderr)
      when "mat"
        run_mat(args[1..], stdout, stderr)
      when "dedup"
        run_dedup(args[1..], stdout, stderr)
      when "normalize"
        run_normalize(args[1..], stdout, stderr)
      when "resize"
        run_resize(args[1..], stdout, stderr)
      when "tex"
        run_tex(args[1..], stdout, stderr)
      when "montage"
        run_montage(args[1..], stdout, stderr)
      when "img-diff"
        run_img_diff(args[1..], stdout, stderr)
      when "uv-plot"
        run_uv_plot(args[1..], stdout, stderr)
      when "orm-pack"
        run_orm_pack(args[1..], stdout, stderr)
      when "bake"
        run_bake(args[1..], stdout, stderr)
      when "weld"
        run_weld(args[1..], stdout, stderr)
      when "optimize"
        run_optimize(args[1..], stdout, stderr)
      when "join"
        run_join(args[1..], stdout, stderr)
      when "atlas"
        run_atlas(args[1..], stdout, stderr)
      when "diff"
        run_diff(args[1..], stdout, stderr)
      when "anim"
        run_anim(args[1..], stdout, stderr)
      when "tangents"
        run_tangents(args[1..], stdout, stderr)
      when "simplify"
        run_simplify(args[1..], stdout, stderr)
      when "reorder"
        run_reorder(args[1..], stdout, stderr)
      when "replace-image"
        run_replace_image(args[1..], stdout, stderr)
      when "lod"
        run_lod(args[1..], stdout, stderr)
      when "collider"
        run_collider(args[1..], stdout, stderr)
      when "cluster-lod"
        run_cluster_lod(args[1..], stdout, stderr)
      when "instance"
        run_instance(args[1..], stdout, stderr)
      when "scene"
        run_scene(args[1..], stdout, stderr)
      when "skin"
        run_skin(args[1..], stdout, stderr)
      when "quantize"
        run_quantize(args[1..], stdout, stderr)
      when "compress"
        run_compress(args[1..], stdout, stderr)
      when "audit-dups"
        run_audit_dups(args[1..], stdout, stderr)
      when "godot-imports"
        run_godot_imports(args[1..], stdout, stderr)
      when "report"
        run_report(args[1..], stdout, stderr)
      when "watch"
        run_watch(args[1..], stdout, stderr)
      when "completions"
        run_completions(args[1..], stdout, stderr)
      else
        stderr.puts "Unknown command: '#{first}'"
        stderr.puts "Run 'facet --help' for usage."
        2
      end
    end
  end
end
