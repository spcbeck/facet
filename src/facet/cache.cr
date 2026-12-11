require "digest/sha256"
require "file_utils"
require "random/secure"

module Facet
  module Cache
    def self.hash_file(path : String) : String
      raise IOError.new("File not found for hashing: #{path}") unless File.file?(path)
      digest = Digest::SHA256.new
      buf = Bytes.new(65536)
      File.open(path, "rb") do |io|
        while (n = io.read(buf)) > 0
          digest.update(buf[0, n])
        end
      end
      digest.final.hexstring
    end

    def self.build_key(op : String, input_path : String, options_sig : String) : String
      file_hash = hash_file(input_path)
      payload = "v=#{Facet::VERSION}|op=#{op}|opts=#{options_sig}|file=#{file_hash}"
      if File.extname(input_path).downcase == ".gltf"
        deps = begin
          Document.external_dependencies(input_path)
        rescue Facet::Error | IO::Error
          [] of String
        end
        unless deps.empty?
          dep_parts = deps.map do |dep|
            File.file?(dep) ? "#{dep}=#{hash_file(dep)}" : "#{dep}=MISSING"
          end
          payload = "#{payload}|deps=#{dep_parts.join(",")}"
        end
      end
      Digest::SHA256.hexdigest(payload)
    end

    def self.get_json(cache_dir : String, key : String) : String?
      path = shard_path(cache_dir, key, ".json")
      return unless File.file?(path)
      File.read(path)
    rescue IO::Error
      nil
    end

    def self.put_json(cache_dir : String, key : String, json_str : String) : Nil
      atomic_write(shard_path(cache_dir, key, ".json"), json_str.to_slice)
    end

    def self.restore_artifact(cache_dir : String, key : String, dest_path : String) : String?
      bin_path = shard_path(cache_dir, key, ".bin")
      meta_path = shard_path(cache_dir, key, ".meta.json")
      return unless File.file?(bin_path) && File.file?(meta_path)

      meta = File.read(meta_path)
      dir = File.dirname(dest_path)
      ensure_dir(dir)
      tmp_dest = "#{dest_path}.tmp.#{Random::Secure.hex(6)}"
      File.copy(bin_path, tmp_dest)
      File.rename(tmp_dest, dest_path)
      meta
    rescue IO::Error
      nil
    end

    def self.store_artifact(cache_dir : String, key : String, output_path : String, meta_json : String) : Nil
      return unless File.file?(output_path)
      atomic_copy(output_path, shard_path(cache_dir, key, ".bin"))
      atomic_write(shard_path(cache_dir, key, ".meta.json"), meta_json.to_slice)
    rescue IO::Error
      nil
    end

    private def self.shard_path(cache_dir : String, key : String, ext : String) : String
      shard = key.size >= 2 ? key[0, 2] : "00"
      File.join(cache_dir, shard, "#{key}#{ext}")
    end

    private def self.ensure_dir(dir : String) : Nil
      return if dir.empty? || dir == "." || dir == "/" || Dir.exists?(dir)
      parent = File.dirname(dir)
      ensure_dir(parent) if parent != dir
      begin
        Dir.mkdir(dir)
      rescue ex : File::AlreadyExistsError
        raise ex unless Dir.exists?(dir)
      end
    end

    private def self.atomic_write(dest : String, bytes : Bytes) : Nil
      dir = File.dirname(dest)
      ensure_dir(dir)
      tmp = "#{dest}.tmp.#{Random::Secure.hex(6)}"
      File.write(tmp, bytes)
      File.rename(tmp, dest)
    end

    private def self.atomic_copy(src : String, dest : String) : Nil
      dir = File.dirname(dest)
      ensure_dir(dir)
      tmp = "#{dest}.tmp.#{Random::Secure.hex(6)}"
      File.copy(src, tmp)
      File.rename(tmp, dest)
    end
  end
end
