module Facet
  module CLI
    # Shared OptionParser wrapper for facet CLI subcommands.
    class CommandParser
      getter parser : OptionParser
      getter positional : Array(String) = [] of String
      property parse_err : String? = nil
      property? show_help : Bool = false
      property? json_mode : Bool = false
      property output_path : String? = nil
      property jobs : Int32 = Parallel.default_jobs

      def initialize(@cmd_name : String, banner : String)
        @parser = OptionParser.new
        @parser.banner = banner
      end

      def fail(msg : String) : Nil
        @parse_err ||= msg
      end

      def add_output(desc : String = "Output .glb or .gltf path") : Nil
        @parser.on("-o PATH", "--output=PATH", desc) { |v| @output_path = v }
      end

      def add_jobs(desc : String = "Parallel worker count (default: CPU count)") : Nil
        @parser.on("-j N", "--jobs=N", desc) do |v|
          val = v.to_i32?
          if val && val >= 1
            @jobs = val
          else
            fail("Invalid --jobs value: #{v}")
          end
        end
      end

      def add_json(desc : String = "Output JSON") : Nil
        @parser.on("--json", desc) { @json_mode = true }
      end

      def parse(args : Array(String), stdout : IO, stderr : IO) : Int32?
        @parser.on("-h", "--help", "Show help") { @show_help = true }
        @parser.unknown_args { |rest| @positional.concat(rest) }
        @parser.invalid_option { |flag| fail("Unknown option for #{@cmd_name}: #{flag}") }
        @parser.missing_option { |flag| fail("Missing argument for option: #{flag}") }
        @parser.parse(args)

        if @show_help
          stdout.puts @parser
          return 0
        end
        if err = @parse_err
          stderr.puts err
          return 2
        end
        nil
      end
    end
  end
end
