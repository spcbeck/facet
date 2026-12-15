require "./spec_helper"

describe "CLI shell completions" do
  it "keeps Completions::COMMANDS in parity with CLI command dispatch" do
    cli_source = File.read(File.join(__DIR__, "../src/facet/cli.cr"))
    dispatched = cli_source.scan(/when "([a-z0-9-]+)"/)
      .map(&.[1])
      .reject { |c| c == "-v" || c == "-h" }
      .to_set

    defined = Facet::CLI::Completions::COMMANDS.map(&.name).to_set
    defined.should eq(dispatched)
  end

  it "generates valid bash, zsh, and fish completion scripts" do
    ["bash", "zsh", "fish"].each do |shell|
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["completions", shell], stdout, stderr)
      code.should eq(0)
      stderr.to_s.should be_empty

      script = stdout.to_s
      script.should contain("inspect")
      script.should contain("optimize")
      script.should contain("completions")
      script.should contain("godot-imports")

      case shell
      when "bash"
        script.should contain("complete -o default -F _facet_completions facet")
        {% unless flag?(:win32) %}
          bash_status = Process.run("bash", ["-n"], input: IO::Memory.new(script))
          bash_status.success?.should be_true
        {% end %}
      when "zsh"
        script.should contain("#compdef facet")
      when "fish"
        script.should contain("complete -c facet")
      end
    end
  end

  it "handles help, missing shell argument, and unsupported shell errors" do
    help_out = IO::Memory.new
    help_err = IO::Memory.new
    Facet::CLI.run(["completions", "--help"], help_out, help_err).should eq(0)
    help_out.to_s.should contain("Usage: facet completions")

    missing_out = IO::Memory.new
    missing_err = IO::Memory.new
    Facet::CLI.run(["completions"], missing_out, missing_err).should eq(2)

    bad_out = IO::Memory.new
    bad_err = IO::Memory.new
    Facet::CLI.run(["completions", "powershell"], bad_out, bad_err).should eq(2)
    bad_err.to_s.should contain("Unsupported shell")
  end
end
