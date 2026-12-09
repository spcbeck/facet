require "file_utils"
require "random/secure"

module Facet
  module FS
    DEFAULT_SKIP_DIRS = Set{"node_modules", ".git", ".godot", ".shards"}

    def self.atomic_write(path : String, bytes : Bytes) : Int64
      dir = File.dirname(path)
      FileUtils.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
      tmp = "#{path}.tmp.#{Random::Secure.hex(6)}"
      begin
        File.write(tmp, bytes)
        File.rename(tmp, path)
      rescue ex
        File.delete(tmp) if File.exists?(tmp)
        raise ex
      end
      bytes.size.to_i64
    end

    def self.walk_dir(
      dir : String,
      skip_dirs : Enumerable(String) = DEFAULT_SKIP_DIRS,
      skip_dotfiles : Bool = false,
      &block : String, String ->
    ) : Nil
      Dir.each_child(dir) do |entry|
        next if (skip_dotfiles && entry.starts_with?('.')) || skip_dirs.includes?(entry)
        full = File.join(dir, entry)
        if File.directory?(full)
          next if File.symlink?(full)
          walk_dir(full, skip_dirs: skip_dirs, skip_dotfiles: skip_dotfiles, &block)
        else
          yield full, entry
        end
      end
    end
  end
end
