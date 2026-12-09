module Facet
  module Schema
    module Extensions
      EXT_MESHOPT                = "EXT_meshopt_compression"
      EXT_TEXTURE_WEBP           = "EXT_texture_webp"
      KHR_TEXTURE_BASISU         = "KHR_texture_basisu"
      EXT_MESH_GPU_INSTANCING    = "EXT_mesh_gpu_instancing"
      KHR_MESH_QUANTIZATION      = "KHR_mesh_quantization"
      KHR_TEXTURE_TRANSFORM      = "KHR_texture_transform"
      KHR_DRACO_MESH_COMPRESSION = "KHR_draco_mesh_compression"

      TEXTURE_SOURCE_EXTENSIONS = {EXT_TEXTURE_WEBP, KHR_TEXTURE_BASISU}

      struct MeshoptCompression
        getter buffer : Int32
        getter byte_offset : Int32
        getter byte_length : Int32
        getter byte_stride : Int32
        getter count : Int32
        getter mode : String
        getter filter : String?

        def initialize(
          @buffer : Int32,
          @byte_offset : Int32,
          @byte_length : Int32,
          @byte_stride : Int32,
          @count : Int32,
          @mode : String,
          @filter : String? = nil,
        )
        end

        def self.from_hash(ext : Hash(String, JSON::Any)) : self?
          buf = ext["buffer"]?.try(&.as_i64?.try(&.to_i32))
          off = ext["byteOffset"]?.try(&.as_i64?.try(&.to_i32)) || 0
          len = ext["byteLength"]?.try(&.as_i64?.try(&.to_i32))
          stride = ext["byteStride"]?.try(&.as_i64?.try(&.to_i32))
          cnt = ext["count"]?.try(&.as_i64?.try(&.to_i32))
          mode = ext["mode"]?.try(&.as_s?)
          filter = ext["filter"]?.try(&.as_s?)

          return unless buf && len && stride && cnt && mode
          return if buf < 0 || off < 0 || len < 0 || stride <= 0 || cnt < 0

          new(
            buffer: buf,
            byte_offset: off,
            byte_length: len,
            byte_stride: stride,
            count: cnt,
            mode: mode,
            filter: filter
          )
        end

        def self.from_view(view : BufferView) : self?
          ext = view.extensions.try(&.[EXT_MESHOPT]?.try(&.as_h?))
          return unless ext
          from_hash(ext)
        end

        def with_buffer(buffer : Int32, byte_offset : Int32? = nil) : self
          self.class.new(
            buffer: buffer,
            byte_offset: byte_offset || @byte_offset,
            byte_length: @byte_length,
            byte_stride: @byte_stride,
            count: @count,
            mode: @mode,
            filter: @filter
          )
        end

        def to_json_any : JSON::Any
          obj = Hash(String, JSON::Any).new
          obj["buffer"] = JSON::Any.new(@buffer.to_i64)
          obj["byteOffset"] = JSON::Any.new(@byte_offset.to_i64)
          obj["byteLength"] = JSON::Any.new(@byte_length.to_i64)
          obj["byteStride"] = JSON::Any.new(@byte_stride.to_i64)
          obj["count"] = JSON::Any.new(@count.to_i64)
          obj["mode"] = JSON::Any.new(@mode)
          if (flt = @filter) && flt != "NONE"
            obj["filter"] = JSON::Any.new(flt)
          end
          JSON::Any.new(obj)
        end
      end

      def self.meshopt_view?(view : BufferView) : Bool
        view.extensions.try(&.has_key?(EXT_MESHOPT)) == true
      end

      def self.meshopt_fallback_buffer?(buf : Buffer) : Bool
        buf.extensions.try(&.[EXT_MESHOPT]?.try(&.as_h?.try(&.["fallback"]?.try(&.as_bool?)))) == true
      end

      def self.meshopt_fallback_buffer_ext : Hash(String, JSON::Any)
        {EXT_MESHOPT => JSON::Any.new({"fallback" => JSON::Any.new(true)})}
      end

      def self.set_meshopt!(view : BufferView, ext : MeshoptCompression) : Nil
        v_ext = view.extensions ||= Hash(String, JSON::Any).new
        v_ext[EXT_MESHOPT] = ext.to_json_any
      end

      def self.texture_extension_source(tex : Texture, ext_name : String) : Int32?
        tex.extensions.try(&.[ext_name]?.try(&.as_h?.try(&.["source"]?.try(&.as_i64?.try(&.to_i32)))))
      end

      def self.texture_effective_source(tex : Texture) : Int32?
        tex.source ||
          texture_extension_source(tex, EXT_TEXTURE_WEBP) ||
          texture_extension_source(tex, KHR_TEXTURE_BASISU)
      end

      def self.set_texture_mime_extension!(tex : Texture, img_idx : Int32, mime : String) : Nil
        case mime
        when "image/webp"
          ext = tex.extensions ||= Hash(String, JSON::Any).new
          ext[EXT_TEXTURE_WEBP] = JSON::Any.new({"source" => JSON::Any.new(img_idx.to_i64)})
          ext.delete(KHR_TEXTURE_BASISU)
          tex.source = nil
        when "image/ktx2"
          ext = tex.extensions ||= Hash(String, JSON::Any).new
          ext[KHR_TEXTURE_BASISU] = JSON::Any.new({"source" => JSON::Any.new(img_idx.to_i64)})
          ext.delete(EXT_TEXTURE_WEBP)
          tex.source = nil
        else
          if ext = tex.extensions
            ext.delete(EXT_TEXTURE_WEBP)
            ext.delete(KHR_TEXTURE_BASISU)
            tex.extensions = nil if ext.empty?
          end
          tex.source = img_idx
        end
      end

      def self.ensure_extension_used!(root : Root, ext_name : String, required : Bool = false) : Nil
        used = root.extensions_used ||= [] of String
        used << ext_name unless used.includes?(ext_name)
        if required
          req = root.extensions_required ||= [] of String
          req << ext_name unless req.includes?(ext_name)
        end
      end

      def self.sync_root_texture_extensions!(root : Root, mark_basisu_required : Bool = true) : Nil
        textures = root.textures || [] of Texture
        TEXTURE_SOURCE_EXTENSIONS.each do |ext_name|
          any_tex = textures.any? { |tex| !texture_extension_source(tex, ext_name).nil? }
          if any_tex
            req_flag = mark_basisu_required && ext_name == KHR_TEXTURE_BASISU &&
                       textures.any? { |tex| !texture_extension_source(tex, ext_name).nil? && tex.source.nil? }
            ensure_extension_used!(root, ext_name, required: req_flag)
          else
            if used = root.extensions_used
              used.delete(ext_name)
              root.extensions_used = nil if used.empty?
            end
            if req = root.extensions_required
              req.delete(ext_name)
              root.extensions_required = nil if req.empty?
            end
          end
        end
      end

      def self.draco_primitive?(prim : Primitive) : Bool
        prim.extensions.try(&.has_key?(KHR_DRACO_MESH_COMPRESSION)) == true
      end

      def self.count_draco_primitives(root : Root) : Int32
        count = 0
        (root.meshes || [] of Mesh).each do |mesh|
          mesh.primitives.each do |prim|
            count += 1 if draco_primitive?(prim)
          end
        end
        count
      end
    end
  end
end
