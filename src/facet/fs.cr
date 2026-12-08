module Facet
  module FS
    DEFAULT_SKIP_DIRS = Set{"node_modules", ".git", ".godot", ".shards"}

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
