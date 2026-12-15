require "base64"
require "uri"

module Facet
  # In-memory representation of a glTF 2.0 or GLB asset, owning parsed JSON schema and binary buffers.
  class Document
    property root : Schema::Root
    getter buffers : Array(Bytes?)
    property source_path : String?
    property base_dir : String?
    property format : Symbol
    property file_size : Int64
    property json_byte_length : Int64
    property missing_resources : Array(String)
    property unsafe_resources : Array({String, String})

    def initialize(
      @root : Schema::Root,
      @buffers : Array(Bytes?) = [] of Bytes?,
      @source_path : String? = nil,
      @base_dir : String? = nil,
      @format : Symbol = :gltf,
      @file_size : Int64 = 0_i64,
      @json_byte_length : Int64 = 0_i64,
      @missing_resources : Array(String) = [] of String,
      @unsafe_resources : Array({String, String}) = [] of {String, String},
    )
      @decoded_meshopt_views = Hash(Int32, Bytes).new
      @meshopt_mutex = Sync::Mutex.new
    end

    def buffers=(value : Array(Bytes?)) : Array(Bytes?)
      @meshopt_mutex.synchronize { @decoded_meshopt_views.clear }
      @buffers = value
    end

    def append_buffer(bytes : Bytes) : Int32
      buf_idx = @buffers.size
      @buffers << bytes.as(Bytes?)
      root_buffers = @root.buffers ||= [] of Schema::Buffer
      root_buffers << Schema::Buffer.new(byte_length: bytes.size)
      buf_idx
    end

    def append_buffer_view(bytes : Bytes, target : Int32? = nil, byte_stride : Int32? = nil) : Int32
      buf_idx = append_buffer(bytes)
      views = @root.buffer_views ||= [] of Schema::BufferView
      bv_idx = views.size
      views << Schema::BufferView.new(
        buffer: buf_idx,
        byte_offset: 0,
        byte_length: bytes.size,
        byte_stride: byte_stride,
        target: target
      )
      bv_idx
    end

    def append_accessor(
      bytes : Bytes,
      component_type : Int32,
      count : Int32,
      type : String,
      *,
      target : Int32? = nil,
      normalized : Bool? = nil,
      min : Array(Float64)? = nil,
      max : Array(Float64)? = nil,
    ) : Int32
      bv_idx = append_buffer_view(bytes, target: target)
      accessors = @root.accessors ||= [] of Schema::Accessor
      acc_idx = accessors.size
      accessors << Schema::Accessor.new(
        buffer_view: bv_idx,
        component_type: component_type,
        count: count,
        type: type,
        normalized: normalized,
        min: min,
        max: max
      )
      acc_idx
    end

    def deep_clone : Document
      cloned_root = Schema::Root.from_json(@root.to_json)
      cloned_buffers = @buffers.map { |b| b ? b.dup : nil }
      Document.new(
        root: cloned_root,
        buffers: cloned_buffers,
        source_path: @source_path,
        base_dir: @base_dir,
        format: @format,
        file_size: @file_size,
        json_byte_length: @json_byte_length,
        missing_resources: @missing_resources.dup,
        unsafe_resources: @unsafe_resources.dup
      )
    end

    def self.external_dependencies(path : String) : Array(String)
      unless File.exists?(path)
        raise IOError.new("File not found: #{path}")
      end
      if File.directory?(path)
        raise IOError.new("Path is a directory: #{path}")
      end

      json_str = read_gltf_json_header_only(path)
      root_any = begin
        JSON.parse(json_str)
      rescue ex : JSON::ParseException
        raise ParseError.new("Invalid glTF JSON in '#{path}': #{ex.message}")
      end

      base_dir = File.dirname(path)
      deps = Set(String).new

      ["buffers", "images"].each do |section|
        entries = root_any[section]?.try(&.as_a?)
        next unless entries
        entries.each do |entry|
          uri = entry["uri"]?.try(&.as_s?)
          next if uri.nil? || uri.empty?
          next if data_uri?(uri)
          resolved = File.expand_path(resolve_uri_path(base_dir, uri))
          deps << resolved
        end
      end

      deps.to_a.sort!
    end

    private def self.read_gltf_json_header_only(path : String) : String
      File.open(path, "rb") do |file|
        hdr = Bytes.new(12)
        unless file.read_fully?(hdr)
          file.rewind
          return file.gets_to_end
        end

        unless GLB.glb?(hdr)
          file.rewind
          return file.gets_to_end
        end

        version = IO::ByteFormat::LittleEndian.decode(UInt32, hdr[4, 4])
        raise ParseError.new("Unsupported GLB version: #{version} (expected 2)") unless version == GLB::VERSION

        total_length = IO::ByteFormat::LittleEndian.decode(UInt32, hdr[8, 4])
        raise ParseError.new("Invalid GLB length: #{total_length} (< 12)") if total_length < 12_u32
        file_size = File.size(path).to_i64
        if total_length.to_i64 > file_size
          raise ParseError.new("Truncated GLB: header declares #{total_length} bytes, only #{file_size} available")
        end

        chunk_hdr = Bytes.new(8)
        raise ParseError.new("Invalid GLB: missing JSON chunk") unless file.read_fully?(chunk_hdr)
        j_len = IO::ByteFormat::LittleEndian.decode(UInt32, chunk_hdr[0, 4])
        j_type = IO::ByteFormat::LittleEndian.decode(UInt32, chunk_hdr[4, 4])
        raise ParseError.new("Invalid GLB: first chunk must be JSON, got 0x#{j_type.to_s(16)}") unless j_type == GLB::CHUNK_JSON
        if j_len.to_i64 > total_length.to_i64 - 20_i64
          raise ParseError.new("Truncated GLB JSON chunk: declares #{j_len} bytes")
        end

        json_bytes = Bytes.new(j_len)
        raise ParseError.new("Truncated GLB while reading JSON chunk") unless file.read_fully?(json_bytes)
        String.new(json_bytes)
      end
    end

    def self.meshopt_fallback_buffer?(buf : Schema::Buffer) : Bool
      Schema::Extensions.meshopt_fallback_buffer?(buf)
    end

    def self.raw_meshopt_view_bytes(doc : Document, bv : Schema::BufferView) : Bytes?
      ext = bv.extensions.try(&.[Schema::Extensions::EXT_MESHOPT]?.try(&.as_h?))
      return unless ext
      src_buf_idx = ext["buffer"]?.try(&.as_i64?.try(&.to_i32))
      src_off = ext["byteOffset"]?.try(&.as_i64?.try(&.to_i32)) || 0
      src_len = ext["byteLength"]?.try(&.as_i64?.try(&.to_i32))
      return unless src_buf_idx && src_len && src_off >= 0 && src_len >= 0

      buf = doc.buffer_bytes(src_buf_idx)
      return unless buf
      return if src_off.to_i64 + src_len.to_i64 > buf.size.to_i64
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
      unsafe = [] of {String, String}

      resolved_base = base_dir || (source_path ? File.dirname(source_path) : nil)
      buffers = resolve_buffers(
        root,
        glb_bin: container.bin_bytes,
        base_dir: resolved_base,
        strict: strict,
        missing: missing,
        unsafe: unsafe
      )

      new(
        root: root,
        buffers: buffers,
        source_path: source_path,
        base_dir: resolved_base,
        format: :glb,
        file_size: bytes.size.to_i64,
        json_byte_length: container.json_bytes.size.to_i64,
        missing_resources: missing,
        unsafe_resources: unsafe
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
      unsafe = [] of {String, String}
      resolved_base = base_dir || (source_path ? File.dirname(source_path) : nil)
      buffers = resolve_buffers(
        root,
        glb_bin: nil,
        base_dir: resolved_base,
        strict: strict,
        missing: missing,
        unsafe: unsafe
      )

      new(
        root: root,
        buffers: buffers,
        source_path: source_path,
        base_dir: resolved_base,
        format: :gltf,
        file_size: json_str.bytesize.to_i64,
        json_byte_length: json_str.bytesize.to_i64,
        missing_resources: missing,
        unsafe_resources: unsafe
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
      if Schema::Extensions.meshopt_view?(bv)
        @meshopt_mutex.synchronize do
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
      m = Schema::Extensions::MeshoptCompression.from_view(bv)
      return unless m

      src_buf_idx = m.buffer
      src_off = m.byte_offset
      src_len = m.byte_length
      stride = m.byte_stride
      count = m.count
      mode = m.mode
      filter = m.filter || "NONE"

      src_buf = buffer_bytes(src_buf_idx)
      return unless src_buf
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
          file_path = begin
            resolve_uri_path(base, uri)
          rescue ex : ValidationError
            raise ex if strict
            return
          end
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
      if @buffers.size > 1 && @buffers[1..].any? { |buf| !buf.nil? && buf.size > 0 }
        raise ValidationError.new("Cannot serialize GLB with uncompacted extra buffers (#{@buffers.size} buffers); compact buffers first")
      end
      json_bytes = @root.to_json.to_slice
      bin_bytes = @buffers.first? ? @buffers[0] : nil
      GLB::Writer.to_bytes(json_bytes, bin_bytes)
    end

    def write_glb(path : String) : Int64
      bytes = to_glb_bytes
      FS.atomic_write(path, bytes)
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
      unsafe : Array({String, String}) = [] of {String, String},
    ) : Array(Bytes?)
      schema_buffers = root.buffers
      return [] of Bytes? unless schema_buffers

      result = Array(Bytes?).new(schema_buffers.size, nil)
      schema_buffers.each_with_index do |buf, idx|
        if uri = buf.uri
          if data_uri?(uri)
            result[idx] = decode_data_uri(uri).last
          elsif base_dir
            file_path = begin
              resolve_uri_path(base_dir, uri)
            rescue ex : ValidationError
              raise ex if strict
              unsafe << {"buffers[#{idx}].uri", ex.message || "Unsafe external buffer URI: #{uri}"}
              nil
            end
            if file_path
              if File.exists?(file_path) && !File.directory?(file_path)
                result[idx] = File.read(file_path).to_slice
              else
                missing << "buffers[#{idx}] (#{uri})"
                raise IOError.new("Missing external buffer file: #{file_path}") if strict
              end
            end
          else
            missing << "buffers[#{idx}] (#{uri})"
            raise IOError.new("Cannot resolve relative buffer URI without base directory: #{uri}") if strict
          end
        elsif idx == 0 && (bin = glb_bin)
          result[idx] = bin
        elsif meshopt_fallback_buffer?(buf)
          result[idx] = nil
        elsif idx == 0
          if buf.byte_length == 0
            result[idx] = Bytes.empty
          else
            missing << "buffers[0] (missing GLB BIN chunk)"
            raise ParseError.new("GLB buffer[0] requires BIN chunk (#{buf.byte_length} bytes), but none found") if strict
          end
        else
          missing << "buffers[#{idx}] (missing uri)"
          raise ParseError.new("Buffer[#{idx}] has no URI") if strict
        end
      end

      result
    end

    def self.resolve_uri_path(base_dir : String, uri : String) : String
      if uri.includes?('\0')
        raise ValidationError.new("External URI contains null byte: #{uri}")
      end
      if uri =~ /\A[a-zA-Z][a-zA-Z0-9+\-.]*:/
        raise ValidationError.new("Unsupported external URI scheme: #{uri}")
      end

      decoded = begin
        URI.decode(uri)
      rescue ArgumentError
        raise ValidationError.new("Invalid percent-encoding in external URI: #{uri}")
      end

      if decoded.strip.empty? || decoded.includes?('\0')
        raise ValidationError.new("Invalid external URI: #{uri}")
      end
      if Path.new(decoded).absolute? || decoded.starts_with?('/') || decoded.starts_with?('\\')
        raise ValidationError.new("External URI must be relative: #{uri}")
      end

      base_raw = File.expand_path(base_dir)
      resolved_raw = File.expand_path(decoded, base_raw)
      base_abs = normalize_fs_path(base_raw)
      resolved = normalize_fs_path(resolved_raw)
      unless path_within_base?(resolved, base_abs)
        raise ValidationError.new("External URI escapes base directory: #{uri}")
      end

      if File.exists?(resolved_raw) && File.exists?(base_raw)
        real_base = normalize_fs_path(File.realpath(base_raw))
        real_resolved = normalize_fs_path(File.realpath(resolved_raw))
        unless path_within_base?(real_resolved, real_base)
          raise ValidationError.new("External URI resolves outside base directory via symlink: #{uri}")
        end
      end

      {% if flag?(:win32) %}
        resolved_raw.gsub('/', '\\')
      {% else %}
        resolved_raw
      {% end %}
    end

    private def self.normalize_fs_path(path : String) : String
      norm = path.gsub('\\', '/')
      {% if flag?(:win32) %}
        norm = norm[4..] if norm.starts_with?("//?/")
      {% end %}
      norm.size > 1 ? norm.chomp('/') : norm
    end

    private def self.path_within_base?(resolved : String, base_abs : String) : Bool
      base_prefix = base_abs.ends_with?('/') ? base_abs : "#{base_abs}/"
      {% if flag?(:win32) %}
        resolved.downcase.starts_with?(base_prefix.downcase)
      {% else %}
        resolved.starts_with?(base_prefix)
      {% end %}
    end

    private def resolve_uri_path(base_dir : String, uri : String) : String
      self.class.resolve_uri_path(base_dir, uri)
    end
  end
end
