require "base64"
require "uri"

module Facet
  class Document
    property root : Schema::Root
    getter buffers : Array(Bytes?)
    property source_path : String?
    property base_dir : String?
    property format : Symbol
    property file_size : Int64
    property json_byte_length : Int64
    property missing_resources : Array(String)

    def initialize(
      @root : Schema::Root,
      @buffers : Array(Bytes?) = [] of Bytes?,
      @source_path : String? = nil,
      @base_dir : String? = nil,
      @format : Symbol = :gltf,
      @file_size : Int64 = 0_i64,
      @json_byte_length : Int64 = 0_i64,
      @missing_resources : Array(String) = [] of String,
    )
      @decoded_meshopt_views = Hash(Int32, Bytes).new
    end

    def buffers=(value : Array(Bytes?)) : Array(Bytes?)
      @decoded_meshopt_views.clear
      @buffers = value
    end

    def self.meshopt_fallback_buffer?(buf : Schema::Buffer) : Bool
      ext = buf.extensions
      return false unless ext
      meshopt = ext["EXT_meshopt_compression"]?.try(&.as_h?)
      return false unless meshopt
      meshopt["fallback"]?.try(&.as_bool?) == true
    end

    def self.raw_meshopt_view_bytes(doc : Document, bv : Schema::BufferView) : Bytes?
      ext = bv.extensions.try(&.["EXT_meshopt_compression"]?.try(&.as_h?))
      return nil unless ext
      src_buf_idx = ext["buffer"]?.try(&.as_i64?.try(&.to_i32))
      src_off = ext["byteOffset"]?.try(&.as_i64?.try(&.to_i32)) || 0
      src_len = ext["byteLength"]?.try(&.as_i64?.try(&.to_i32))
      return nil unless src_buf_idx && src_len && src_off >= 0 && src_len >= 0

      buf = doc.buffer_bytes(src_buf_idx)
      return nil unless buf
      return nil if src_off.to_i64 + src_len.to_i64 > buf.size.to_i64
      buf[src_off, src_len]
    end

    def self.load(path : String, strict : Bool = true) : Document
      unless File.exists?(path)
        raise IOError.new("File not found: #{path}")
      end
      if File.directory?(path)
        raise IOError.new("Path is a directory: #{path}")
      end

      raw = File.read(path).to_slice
      base_dir = File.dirname(path)

      if GLB.glb?(raw)
        doc = from_glb(raw, source_path: path, base_dir: base_dir, strict: strict)
        doc.file_size = raw.size.to_i64
        doc
      else
        json_str = String.new(raw)
        doc = from_gltf(json_str, base_dir: base_dir, source_path: path, strict: strict)
        doc.file_size = raw.size.to_i64
        doc
      end
    end

    def self.from_glb(
      bytes : Bytes,
      source_path : String? = nil,
      base_dir : String? = nil,
      strict : Bool = true,
    ) : Document
      container = GLB::Reader.read(bytes)
      json_str = String.new(container.json_bytes)
      root = parse_root(json_str)
      missing = [] of String

      resolved_base = base_dir || (source_path ? File.dirname(source_path) : nil)
      buffers = resolve_buffers(
        root,
        glb_bin: container.bin_bytes,
        base_dir: resolved_base,
        strict: strict,
        missing: missing
      )

      new(
        root: root,
        buffers: buffers,
        source_path: source_path,
        base_dir: resolved_base,
        format: :glb,
        file_size: bytes.size.to_i64,
        json_byte_length: container.json_bytes.size.to_i64,
        missing_resources: missing
      )
    end

    def self.from_gltf(
      json_str : String,
      base_dir : String? = nil,
      source_path : String? = nil,
      strict : Bool = true,
    ) : Document
      root = parse_root(json_str)
      missing = [] of String
      resolved_base = base_dir || (source_path ? File.dirname(source_path) : nil)
      buffers = resolve_buffers(
        root,
        glb_bin: nil,
        base_dir: resolved_base,
        strict: strict,
        missing: missing
      )

      new(
        root: root,
        buffers: buffers,
        source_path: source_path,
        base_dir: resolved_base,
        format: :gltf,
        file_size: json_str.bytesize.to_i64,
        json_byte_length: json_str.bytesize.to_i64,
        missing_resources: missing
      )
    end

    def buffer_bytes(index : Int32) : Bytes?
      return if index < 0 || index >= @buffers.size
      @buffers[index]
    end

    def buffer_view_bytes(index : Int32) : Bytes?
      views = @root.buffer_views
      return unless views
      return if index < 0 || index >= views.size

      bv = views[index]
      if bv.extensions.try(&.has_key?("EXT_meshopt_compression"))
        buf = buffer_bytes(bv.buffer)
        if buf.nil?
          if cached = @decoded_meshopt_views[index]?
            return cached
          end
          if decoded = decode_meshopt_buffer_view(bv, index)
            @decoded_meshopt_views[index] = decoded
            return decoded
          end
        end
      end

      buf = buffer_bytes(bv.buffer)
      return unless buf

      offset = bv.byte_offset || 0
      length = bv.byte_length
      return if offset < 0 || length < 0 || offset.to_i64 + length.to_i64 > buf.size.to_i64

      buf[offset, length]
    end

    private def decode_meshopt_buffer_view(bv : Schema::BufferView, index : Int32) : Bytes?
      ext = bv.extensions.try(&.["EXT_meshopt_compression"]?.try(&.as_h?))
      return nil unless ext

      src_buf_idx = ext["buffer"]?.try(&.as_i64?.try(&.to_i32))
      src_off = ext["byteOffset"]?.try(&.as_i64?.try(&.to_i32)) || 0
      src_len = ext["byteLength"]?.try(&.as_i64?.try(&.to_i32))
      stride = ext["byteStride"]?.try(&.as_i64?.try(&.to_i32))
      count = ext["count"]?.try(&.as_i64?.try(&.to_i32))
      mode = ext["mode"]?.try(&.as_s?)
      filter = ext["filter"]?.try(&.as_s?) || "NONE"

      return nil unless src_buf_idx && src_len && stride && count && mode
      return nil if src_off < 0 || src_len < 0 || stride <= 0 || count < 0

      src_buf = buffer_bytes(src_buf_idx)
      return nil unless src_buf
      if src_off.to_i64 + src_len.to_i64 > src_buf.size.to_i64
        raise ParseError.new("EXT_meshopt_compression on bufferViews[#{index}] exceeds buffer[#{src_buf_idx}]")
      end

      comp = src_buf[src_off, src_len]
      out_size = count.to_i64 * stride.to_i64
      dest = Bytes.new(out_size)
      return dest if count == 0

      rc = case mode
           when "ATTRIBUTES"
             LibMeshopt.meshopt_decodeVertexBuffer(
               dest.to_unsafe.as(Void*),
               LibC::SizeT.new(count),
               LibC::SizeT.new(stride),
               comp.to_unsafe,
               LibC::SizeT.new(comp.size)
             )
           when "TRIANGLES"
             LibMeshopt.meshopt_decodeIndexBuffer(
               dest.to_unsafe.as(Void*),
               LibC::SizeT.new(count),
               LibC::SizeT.new(stride),
               comp.to_unsafe,
               LibC::SizeT.new(comp.size)
             )
           when "INDICES"
             LibMeshopt.meshopt_decodeIndexSequence(
               dest.to_unsafe.as(Void*),
               LibC::SizeT.new(count),
               LibC::SizeT.new(stride),
               comp.to_unsafe,
               LibC::SizeT.new(comp.size)
             )
           else
             raise ParseError.new("Unsupported EXT_meshopt_compression mode '#{mode}' on bufferViews[#{index}]")
           end

      if rc != 0
        raise ParseError.new("Failed to decode EXT_meshopt_compression stream on bufferViews[#{index}] (rc=#{rc})")
      end

      if mode == "ATTRIBUTES"
        case filter
        when "NONE"
          # no-op
        when "OCTAHEDRAL"
          LibMeshopt.meshopt_decodeFilterOct(dest.to_unsafe.as(Void*), LibC::SizeT.new(count), LibC::SizeT.new(stride))
        when "QUATERNION"
          LibMeshopt.meshopt_decodeFilterQuat(dest.to_unsafe.as(Void*), LibC::SizeT.new(count), LibC::SizeT.new(stride))
        when "EXPONENTIAL"
          LibMeshopt.meshopt_decodeFilterExp(dest.to_unsafe.as(Void*), LibC::SizeT.new(count), LibC::SizeT.new(stride))
        else
          raise ParseError.new("Unsupported EXT_meshopt_compression filter '#{filter}' on bufferViews[#{index}]")
        end
      end

      dest
    end

    def image_bytes(index : Int32, strict : Bool = false) : Bytes?
      images = @root.images
      return unless images
      return if index < 0 || index >= images.size

      img = images[index]
      if bv_idx = img.buffer_view
        return buffer_view_bytes(bv_idx)
      end

      if uri = img.uri
        if data_uri?(uri)
          return decode_data_uri(uri).last
        end

        if base = @base_dir
          file_path = resolve_uri_path(base, uri)
          if File.exists?(file_path) && !File.directory?(file_path)
            return File.read(file_path).to_slice
          elsif strict
            raise IOError.new("Missing external image file: #{file_path}")
          end
        elsif strict
          raise IOError.new("Cannot resolve relative image URI without base directory: #{uri}")
        end
      end

      nil
    end

    def image_info(index : Int32) : ImageInfo?
      images = @root.images
      return unless images
      return if index < 0 || index >= images.size

      img = images[index]
      bytes = image_bytes(index)
      return unless bytes

      fallback_mime = img.mime_type || img.uri.try { |uri| ImageInfo.mime_for_extension(File.extname(uri)) }
      ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
    end

    def accessor_view(index : Int32) : AccessorView?
      accessors = @root.accessors
      return unless accessors
      return if index < 0 || index >= accessors.size
      AccessorView.new(self, accessors[index])
    end

    def to_glb_bytes : Bytes
      json_bytes = @root.to_json.to_slice
      bin_bytes = @buffers.first? ? @buffers[0] : nil
      GLB::Writer.to_bytes(json_bytes, bin_bytes)
    end

    def write_glb(path : String) : Int64
      dir = File.dirname(path)
      Dir.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
      bytes = to_glb_bytes
      File.write(path, bytes)
      bytes.size.to_i64
    end

    def to_gltf_json(pretty : Bool = true) : String
      if pretty
        JSON.parse(@root.to_json).to_pretty_json
      else
        @root.to_json
      end
    end

    def self.data_uri?(uri : String) : Bool
      uri.starts_with?("data:")
    end

    def self.decode_data_uri(uri : String) : {String?, Bytes}
      comma = uri.index(',')
      raise ParseError.new("Invalid data URI: missing comma separator") unless comma

      header = uri[5...comma]
      payload = uri[(comma + 1)..]

      is_base64 = false
      mime : String? = nil

      parts = header.split(';')
      if parts.size > 0 && !parts[0].empty?
        mime = parts[0]
      end
      if parts.includes?("base64")
        is_base64 = true
      end

      bytes = if is_base64
                Base64.decode(payload)
              else
                URI.decode(payload).to_slice
              end
      {mime, bytes}
    rescue ex : Base64::Error
      raise ParseError.new("Invalid base64 data URI: #{ex.message}")
    end

    private def data_uri?(uri : String) : Bool
      self.class.data_uri?(uri)
    end

    private def decode_data_uri(uri : String) : {String?, Bytes}
      self.class.decode_data_uri(uri)
    end

    private def self.parse_root(json_str : String) : Schema::Root
      Schema::Root.from_json(json_str)
    rescue ex : JSON::Error
      raise ParseError.new("Invalid glTF JSON: #{ex.message}")
    end

    private def self.resolve_buffers(
      root : Schema::Root,
      glb_bin : Bytes?,
      base_dir : String?,
      strict : Bool,
      missing : Array(String),
    ) : Array(Bytes?)
      schema_buffers = root.buffers
      return [] of Bytes? unless schema_buffers

      result = Array(Bytes?).new(schema_buffers.size, nil)
      schema_buffers.each_with_index do |buf, idx|
        if uri = buf.uri
          if data_uri?(uri)
            result[idx] = decode_data_uri(uri).last
          elsif base_dir
            file_path = resolve_uri_path(base_dir, uri)
            if File.exists?(file_path) && !File.directory?(file_path)
              result[idx] = File.read(file_path).to_slice
            else
              missing << "buffers[#{idx}] (#{uri})"
              raise IOError.new("Missing external buffer file: #{file_path}") if strict
            end
          else
            missing << "buffers[#{idx}] (#{uri})"
            raise IOError.new("Cannot resolve relative buffer URI without base directory: #{uri}") if strict
          end
        elsif idx == 0
          if bin = glb_bin
            result[idx] = bin
          elsif buf.byte_length == 0
            result[idx] = Bytes.empty
          else
            missing << "buffers[0] (missing GLB BIN chunk)"
            raise ParseError.new("GLB buffer[0] requires BIN chunk (#{buf.byte_length} bytes), but none found") if strict
          end
        elsif meshopt_fallback_buffer?(buf)
          result[idx] = nil
        else
          missing << "buffers[#{idx}] (missing uri)"
          raise ParseError.new("Buffer[#{idx}] has no URI") if strict
        end
      end

      result
    end

    def self.resolve_uri_path(base_dir : String, uri : String) : String
      decoded = URI.decode(uri)
      File.join(base_dir, decoded)
    end

    private def resolve_uri_path(base_dir : String, uri : String) : String
      self.class.resolve_uri_path(base_dir, uri)
    end
  end
end
