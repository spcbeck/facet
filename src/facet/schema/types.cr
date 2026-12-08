require "json"

module Facet
  module Schema
    class Asset
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property version : String
      property generator : String?
      property copyright : String?

      @[JSON::Field(key: "minVersion")]
      property min_version : String?

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @version : String = "2.0",
        @generator : String? = nil,
        @copyright : String? = nil,
        @min_version : String? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Scene
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property nodes : Array(Int32)?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @name : String? = nil,
        @nodes : Array(Int32)? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Node
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property camera : Int32?
      property children : Array(Int32)?
      property skin : Int32?
      property matrix : Array(Float64)?
      property mesh : Int32?
      property rotation : Array(Float64)?
      property scale : Array(Float64)?
      property translation : Array(Float64)?
      property weights : Array(Float64)?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @name : String? = nil,
        @camera : Int32? = nil,
        @children : Array(Int32)? = nil,
        @skin : Int32? = nil,
        @matrix : Array(Float64)? = nil,
        @mesh : Int32? = nil,
        @rotation : Array(Float64)? = nil,
        @scale : Array(Float64)? = nil,
        @translation : Array(Float64)? = nil,
        @weights : Array(Float64)? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end

      def local_matrix : Math::Mat4
        if mat = @matrix
          return Math::Mat4.from_array(mat) if mat.size == 16
        end
        t = (tr = @translation) && tr.size >= 3 ? Math::Vec3.new(tr[0], tr[1], tr[2]) : Math::Vec3.new
        r = (rot = @rotation) && rot.size >= 4 ? Math::Quat.new(rot[0], rot[1], rot[2], rot[3]) : Math::Quat.identity
        s = (sc = @scale) && sc.size >= 3 ? Math::Vec3.new(sc[0], sc[1], sc[2]) : Math::Vec3.new(1.0, 1.0, 1.0)
        Math::Mat4.from_trs(t, r, s)
      end
    end

    class Primitive
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property attributes : Hash(String, Int32)
      property indices : Int32?
      property material : Int32?
      property mode : Int32?
      property targets : Array(Hash(String, Int32))?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @attributes : Hash(String, Int32) = Hash(String, Int32).new,
        @indices : Int32? = nil,
        @material : Int32? = nil,
        @mode : Int32? = nil,
        @targets : Array(Hash(String, Int32))? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Mesh
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property primitives : Array(Primitive)
      property weights : Array(Float64)?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @primitives : Array(Primitive) = [] of Primitive,
        @name : String? = nil,
        @weights : Array(Float64)? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class AccessorSparseIndices
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      @[JSON::Field(key: "bufferView")]
      property buffer_view : Int32

      @[JSON::Field(key: "byteOffset")]
      property byte_offset : Int32?

      @[JSON::Field(key: "componentType")]
      property component_type : Int32

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @buffer_view : Int32,
        @component_type : Int32,
        @byte_offset : Int32? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class AccessorSparseValues
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      @[JSON::Field(key: "bufferView")]
      property buffer_view : Int32

      @[JSON::Field(key: "byteOffset")]
      property byte_offset : Int32?

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @buffer_view : Int32,
        @byte_offset : Int32? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class AccessorSparse
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property count : Int32
      property indices : AccessorSparseIndices
      property values : AccessorSparseValues
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @count : Int32,
        @indices : AccessorSparseIndices,
        @values : AccessorSparseValues,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Accessor
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?

      @[JSON::Field(key: "bufferView")]
      property buffer_view : Int32?

      @[JSON::Field(key: "byteOffset")]
      property byte_offset : Int32?

      @[JSON::Field(key: "componentType")]
      property component_type : Int32

      property normalized : Bool?
      property count : Int32
      property type : String
      property max : Array(Float64)?
      property min : Array(Float64)?
      property sparse : AccessorSparse?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @component_type : Int32,
        @count : Int32,
        @type : String,
        @buffer_view : Int32? = nil,
        @byte_offset : Int32? = nil,
        @normalized : Bool? = nil,
        @max : Array(Float64)? = nil,
        @min : Array(Float64)? = nil,
        @sparse : AccessorSparse? = nil,
        @name : String? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class BufferView
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property buffer : Int32

      @[JSON::Field(key: "byteOffset")]
      property byte_offset : Int32?

      @[JSON::Field(key: "byteLength")]
      property byte_length : Int32

      @[JSON::Field(key: "byteStride")]
      property byte_stride : Int32?

      property target : Int32?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @buffer : Int32,
        @byte_length : Int32,
        @byte_offset : Int32? = nil,
        @byte_stride : Int32? = nil,
        @target : Int32? = nil,
        @name : String? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Buffer
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property uri : String?

      @[JSON::Field(key: "byteLength")]
      property byte_length : Int32

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @byte_length : Int32,
        @uri : String? = nil,
        @name : String? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    module TextureRef
      abstract def index : Int32
      abstract def index=(index : Int32)
      abstract def extensions : Hash(String, JSON::Any)?
    end

    class TextureInfo
      include JSON::Serializable
      include JSON::Serializable::Unmapped
      include TextureRef

      property index : Int32

      @[JSON::Field(key: "texCoord")]
      property tex_coord : Int32?

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @index : Int32,
        @tex_coord : Int32? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class NormalTextureInfo
      include JSON::Serializable
      include JSON::Serializable::Unmapped
      include TextureRef

      property index : Int32

      @[JSON::Field(key: "texCoord")]
      property tex_coord : Int32?

      property scale : Float64?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @index : Int32,
        @tex_coord : Int32? = nil,
        @scale : Float64? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class OcclusionTextureInfo
      include JSON::Serializable
      include JSON::Serializable::Unmapped
      include TextureRef

      property index : Int32

      @[JSON::Field(key: "texCoord")]
      property tex_coord : Int32?

      property strength : Float64?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @index : Int32,
        @tex_coord : Int32? = nil,
        @strength : Float64? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class PBRMetallicRoughness
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      @[JSON::Field(key: "baseColorFactor")]
      property base_color_factor : Array(Float64)?

      @[JSON::Field(key: "baseColorTexture")]
      property base_color_texture : TextureInfo?

      @[JSON::Field(key: "metallicFactor")]
      property metallic_factor : Float64?

      @[JSON::Field(key: "roughnessFactor")]
      property roughness_factor : Float64?

      @[JSON::Field(key: "metallicRoughnessTexture")]
      property metallic_roughness_texture : TextureInfo?

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @base_color_factor : Array(Float64)? = nil,
        @base_color_texture : TextureInfo? = nil,
        @metallic_factor : Float64? = nil,
        @roughness_factor : Float64? = nil,
        @metallic_roughness_texture : TextureInfo? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Material
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?

      @[JSON::Field(key: "pbrMetallicRoughness")]
      property pbr_metallic_roughness : PBRMetallicRoughness?

      @[JSON::Field(key: "normalTexture")]
      property normal_texture : NormalTextureInfo?

      @[JSON::Field(key: "occlusionTexture")]
      property occlusion_texture : OcclusionTextureInfo?

      @[JSON::Field(key: "emissiveTexture")]
      property emissive_texture : TextureInfo?

      @[JSON::Field(key: "emissiveFactor")]
      property emissive_factor : Array(Float64)?

      @[JSON::Field(key: "alphaMode")]
      property alpha_mode : String?

      @[JSON::Field(key: "alphaCutoff")]
      property alpha_cutoff : Float64?

      @[JSON::Field(key: "doubleSided")]
      property double_sided : Bool?

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @name : String? = nil,
        @pbr_metallic_roughness : PBRMetallicRoughness? = nil,
        @normal_texture : NormalTextureInfo? = nil,
        @occlusion_texture : OcclusionTextureInfo? = nil,
        @emissive_texture : TextureInfo? = nil,
        @emissive_factor : Array(Float64)? = nil,
        @alpha_mode : String? = nil,
        @alpha_cutoff : Float64? = nil,
        @double_sided : Bool? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Texture
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property sampler : Int32?
      property source : Int32?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @name : String? = nil,
        @sampler : Int32? = nil,
        @source : Int32? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Image
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property uri : String?

      @[JSON::Field(key: "mimeType")]
      property mime_type : String?

      @[JSON::Field(key: "bufferView")]
      property buffer_view : Int32?

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @name : String? = nil,
        @uri : String? = nil,
        @mime_type : String? = nil,
        @buffer_view : Int32? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Sampler
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?

      @[JSON::Field(key: "magFilter")]
      property mag_filter : Int32?

      @[JSON::Field(key: "minFilter")]
      property min_filter : Int32?

      @[JSON::Field(key: "wrapS")]
      property wrap_s : Int32?

      @[JSON::Field(key: "wrapT")]
      property wrap_t : Int32?

      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @name : String? = nil,
        @mag_filter : Int32? = nil,
        @min_filter : Int32? = nil,
        @wrap_s : Int32? = nil,
        @wrap_t : Int32? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Skin
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?

      @[JSON::Field(key: "inverseBindMatrices")]
      property inverse_bind_matrices : Int32?

      property skeleton : Int32?
      property joints : Array(Int32)
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @joints : Array(Int32) = [] of Int32,
        @inverse_bind_matrices : Int32? = nil,
        @skeleton : Int32? = nil,
        @name : String? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class CameraPerspective
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      @[JSON::Field(key: "aspectRatio")]
      property aspect_ratio : Float64?

      property yfov : Float64
      property zfar : Float64?
      property znear : Float64
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @yfov : Float64,
        @znear : Float64,
        @aspect_ratio : Float64? = nil,
        @zfar : Float64? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class CameraOrthographic
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property xmag : Float64
      property ymag : Float64
      property zfar : Float64
      property znear : Float64
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @xmag : Float64,
        @ymag : Float64,
        @zfar : Float64,
        @znear : Float64,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Camera
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property type : String
      property perspective : CameraPerspective?
      property orthographic : CameraOrthographic?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @type : String,
        @name : String? = nil,
        @perspective : CameraPerspective? = nil,
        @orthographic : CameraOrthographic? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class AnimationChannelTarget
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property node : Int32?
      property path : String
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @path : String,
        @node : Int32? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class AnimationChannel
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property sampler : Int32
      property target : AnimationChannelTarget
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @sampler : Int32,
        @target : AnimationChannelTarget,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class AnimationSampler
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property input : Int32
      property interpolation : String?
      property output : Int32
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @input : Int32,
        @output : Int32,
        @interpolation : String? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Animation
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property name : String?
      property channels : Array(AnimationChannel)
      property samplers : Array(AnimationSampler)
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @channels : Array(AnimationChannel) = [] of AnimationChannel,
        @samplers : Array(AnimationSampler) = [] of AnimationSampler,
        @name : String? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end

    class Root
      include JSON::Serializable
      include JSON::Serializable::Unmapped

      property asset : Asset

      @[JSON::Field(key: "extensionsUsed")]
      property extensions_used : Array(String)?

      @[JSON::Field(key: "extensionsRequired")]
      property extensions_required : Array(String)?

      property scene : Int32?
      property scenes : Array(Scene)?
      property nodes : Array(Node)?
      property meshes : Array(Mesh)?
      property accessors : Array(Accessor)?

      @[JSON::Field(key: "bufferViews")]
      property buffer_views : Array(BufferView)?

      property buffers : Array(Buffer)?
      property materials : Array(Material)?
      property textures : Array(Texture)?
      property images : Array(Image)?
      property samplers : Array(Sampler)?
      property skins : Array(Skin)?
      property cameras : Array(Camera)?
      property animations : Array(Animation)?
      property extensions : Hash(String, JSON::Any)?
      property extras : JSON::Any?

      def initialize(
        @asset : Asset = Asset.new,
        @extensions_used : Array(String)? = nil,
        @extensions_required : Array(String)? = nil,
        @scene : Int32? = nil,
        @scenes : Array(Scene)? = nil,
        @nodes : Array(Node)? = nil,
        @meshes : Array(Mesh)? = nil,
        @accessors : Array(Accessor)? = nil,
        @buffer_views : Array(BufferView)? = nil,
        @buffers : Array(Buffer)? = nil,
        @materials : Array(Material)? = nil,
        @textures : Array(Texture)? = nil,
        @images : Array(Image)? = nil,
        @samplers : Array(Sampler)? = nil,
        @skins : Array(Skin)? = nil,
        @cameras : Array(Camera)? = nil,
        @animations : Array(Animation)? = nil,
        @extensions : Hash(String, JSON::Any)? = nil,
        @extras : JSON::Any? = nil,
      )
      end
    end
  end
end
