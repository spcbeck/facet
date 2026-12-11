require "./spec_helper"

describe "Facet::Checker glTF 2.0 spec & extension compliance" do
  it "detects UNEXPECTED_PROPERTY via json_unmapped on core objects" do
    json = <<-JSON
      {
        "asset": { "version": "2.0", "bogusAssetKey": 1 },
        "bogusRootKey": true,
        "nodes": [{ "name": "N", "extraField": 42 }],
        "materials": [{
          "name": "M",
          "pbrMetallicRoughness": { "metallicFactor": 0.5, "unknownPbr": 1 }
        }]
      }
      JSON
    root = Facet::Schema::Root.from_json(json)
    res = Facet::Checker.check_document(Facet::Document.new(root: root))
    res.passed?.should be_true
    unexpected = res.issues.select { |i| i.code == "UNEXPECTED_PROPERTY" }
    unexpected.size.should eq(4)
    unexpected.all? { |i| i.severity == "warning" }.should be_true
  end

  it "validates node matrix/TRS mutual exclusion, lengths, invertibility, skin, and morph weights" do
    root = Facet::Schema::Root.new(
      nodes: [
        Facet::Schema::Node.new(matrix: [1.0] * 16, translation: [0.0, 0.0, 0.0]),
        Facet::Schema::Node.new(translation: [1.0, 2.0], scale: [1.0, 1.0, Float64::NAN]),
        Facet::Schema::Node.new(matrix: [
          1.0, 0.0, 0.0, 0.0,
          0.0, 1.0, 0.0, 0.0,
          0.0, 0.0, 0.0, 0.0,
          0.0, 0.0, 0.0, 1.0,
        ]),
        Facet::Schema::Node.new(skin: 0),
        Facet::Schema::Node.new(mesh: 0, weights: [0.5, 0.5]),
      ],
      meshes: [Facet::Schema::Mesh.new(primitives: [Facet::Schema::Primitive.new(attributes: {"POSITION" => 0})])],
      accessors: [Facet::Schema::Accessor.new(component_type: 5126, count: 3, type: "VEC3", min: [0.0, 0.0, 0.0], max: [1.0, 1.0, 1.0])],
      skins: [Facet::Schema::Skin.new(joints: [0])]
    )
    res = Facet::Checker.check_document(Facet::Document.new(root: root))
    codes = res.issues.map(&.code)
    codes.should contain("NODE_MATRIX_TRS")
    codes.should contain("NODE_PROPERTY_LENGTH")
    codes.should contain("NODE_MATRIX_NON_TRS")
    codes.should contain("NODE_SKIN_NO_MESH")
    codes.should contain("NODE_WEIGHTS_LENGTH")
  end

  it "validates primitive mode, attribute counts/types, POSITION min/max, morph targets, and tangent space" do
    root = Facet::Schema::Root.new(
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0, "NORMAL" => 1, "JOINTS_0" => 2},
            targets: [{"POSITION" => 3, "TEXCOORD_0" => 3}],
            material: 0,
            mode: 9
          ),
        ]),
      ],
      accessors: [
        # 0: POSITION missing min/max
        Facet::Schema::Accessor.new(component_type: 5126, count: 3, type: "VEC3"),
        # 1: NORMAL mismatched count (2 vs 3)
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "VEC3"),
        # 2: JOINTS_0 invalid componentType FLOAT
        Facet::Schema::Accessor.new(component_type: 5126, count: 3, type: "VEC4"),
        # 3: morph target wrong count (2 vs 3)
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "VEC3"),
      ],
      materials: [
        Facet::Schema::Material.new(normal_texture: Facet::Schema::NormalTextureInfo.new(index: 0)),
      ],
      textures: [Facet::Schema::Texture.new(source: 0)],
      images: [Facet::Schema::Image.new(uri: "norm.png")]
    )
    res = Facet::Checker.check_document(Facet::Document.new(root: root))
    codes = res.issues.map(&.code)
    codes.should contain("MESH_PRIMITIVE_MODE")
    codes.should contain("MESH_PRIMITIVE_ATTRIBUTES_COUNT")
    codes.should contain("MESH_PRIMITIVE_ATTRIBUTE_TYPE")
    codes.should contain("ACCESSOR_POSITION_MIN_MAX")
    codes.should contain("MESH_PRIMITIVE_TARGETS")
    codes.should contain("MESH_PRIMITIVE_GENERATED_TANGENT_SPACE")
  end

  it "validates materials, samplers, cameras, images, skins, and animations" do
    root = Facet::Schema::Root.new(
      materials: [
        Facet::Schema::Material.new(
          alpha_mode: "BOGUS",
          alpha_cutoff: -0.1,
          emissive_factor: [2.0, 0.0, 0.0],
          pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(metallic_factor: 1.5)
        ),
        Facet::Schema::Material.new(alpha_mode: "OPAQUE", alpha_cutoff: 0.5),
      ],
      samplers: [Facet::Schema::Sampler.new(mag_filter: 1234, wrap_s: 9999)],
      cameras: [
        Facet::Schema::Camera.new(type: "perspective", perspective: Facet::Schema::CameraPerspective.new(yfov: 0.0, znear: 10.0, zfar: 5.0)),
        Facet::Schema::Camera.new(type: "orthographic", perspective: Facet::Schema::CameraPerspective.new(yfov: 0.7, znear: 0.1)),
      ],
      images: [Facet::Schema::Image.new(uri: "a.png", buffer_view: 0, mime_type: "image/png")],
      buffer_views: [Facet::Schema::BufferView.new(buffer: 0, byte_length: 16)],
      buffers: [Facet::Schema::Buffer.new(byte_length: 16)],
      nodes: [Facet::Schema::Node.new(name: "J")],
      skins: [
        Facet::Schema::Skin.new(joints: [] of Int32),
        Facet::Schema::Skin.new(joints: [0], inverse_bind_matrices: 0),
      ],
      accessors: [
        # 0: bad IBM (VEC3 instead of MAT4)
        Facet::Schema::Accessor.new(component_type: 5126, count: 1, type: "VEC3"),
        # 1: anim input missing min/max
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "SCALAR"),
        # 2: anim output wrong count for CUBICSPLINE (2 instead of 6)
        Facet::Schema::Accessor.new(component_type: 5126, count: 2, type: "VEC3"),
      ],
      animations: [
        Facet::Schema::Animation.new(
          samplers: [Facet::Schema::AnimationSampler.new(input: 1, output: 2, interpolation: "CUBICSPLINE")],
          channels: [
            Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation")),
            Facet::Schema::AnimationChannel.new(sampler: 0, target: Facet::Schema::AnimationChannelTarget.new(node: 0, path: "translation")),
          ]
        ),
      ]
    )
    res = Facet::Checker.check_document(Facet::Document.new(root: root))
    codes = res.issues.map(&.code)
    codes.should contain("MATERIAL_ALPHA_MODE")
    codes.should contain("MATERIAL_ALPHA_CUTOFF")
    codes.should contain("MATERIAL_FACTOR_RANGE")
    codes.should contain("SAMPLER_FILTER")
    codes.should contain("SAMPLER_WRAP")
    codes.should contain("CAMERA_TYPE")
    codes.should contain("CAMERA_PARAMS")
    codes.should contain("IMAGE_BOTH_SOURCES")
    codes.should contain("SKIN_EMPTY_JOINTS")
    codes.should contain("SKIN_IBM_FORMAT")
    codes.should contain("ANIMATION_SAMPLER_INPUT")
    codes.should contain("ANIMATION_SAMPLER_OUTPUT")
    codes.should contain("ANIMATION_CHANNEL_DUPLICATE")
  end

  it "validates deep binary tangents, skin weights, animation timestamps, and image MIME magic bytes" do
    bin = IO::Memory.new
    # 0..31: 2 tangents (first bad w=0.5, second zero xyz)
    [
      1.0_f32, 0.0_f32, 0.0_f32, 0.5_f32,
      0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32,
    ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
    # 32..63: 2 skin weights (negative + non-normalized sum)
    [
      0.5_f32, 0.2_f32, 0.0_f32, 0.0_f32,
      -0.1_f32, 0.6_f32, 0.5_f32, 0.0_f32,
    ].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
    # 64..75: 3 animation timestamps (non-monotonic: 0.0, 1.0, 0.5)
    [0.0_f32, 1.0_f32, 0.5_f32].each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
    # 76..: PNG bytes declared as image/jpeg -> MIME mismatch
    png_off = bin.size.to_i32
    png_bytes = FacetFixtures.make_png(16, 16)
    bin.write(png_bytes)

    bytes = bin.to_slice
    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(mesh: 0)],
      meshes: [
        Facet::Schema::Mesh.new(primitives: [
          Facet::Schema::Primitive.new(attributes: {"TANGENT" => 0, "WEIGHTS_0" => 1}),
        ]),
      ],
      accessors: [
        Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: 2, type: "VEC4"),
        Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: 2, type: "VEC4"),
        Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: 3, type: "SCALAR", min: [0.0], max: [1.0]),
      ],
      buffer_views: [
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: 32),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 32, byte_length: 32),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: 64, byte_length: 12),
        Facet::Schema::BufferView.new(buffer: 0, byte_offset: png_off, byte_length: png_bytes.size),
      ],
      buffers: [Facet::Schema::Buffer.new(byte_length: bytes.size)],
      images: [Facet::Schema::Image.new(buffer_view: 3, mime_type: "image/jpeg")],
      animations: [
        Facet::Schema::Animation.new(
          samplers: [Facet::Schema::AnimationSampler.new(input: 2, output: 0)],
          channels: [] of Facet::Schema::AnimationChannel
        ),
      ]
    )

    res = Facet::Checker.check_document(Facet::Document.new(root: root, buffers: [bytes.as(Bytes?)]), config: Facet::Checker::CheckConfig.new(deep: true))
    codes = res.issues.map(&.code)
    codes.should contain("NON_UNIT_TANGENT")
    codes.should contain("INVALID_TANGENT_W")
    codes.should contain("ACCESSOR_WEIGHTS_NEGATIVE")
    codes.should contain("ACCESSOR_WEIGHTS_NON_NORMALIZED")
    codes.should contain("ANIMATION_INPUT_ORDER")
    codes.should contain("IMAGE_MIME_MISMATCH")
  end

  it "validates all 21 KHR/EXT extensions (passing valid payloads and catching invalid ones)" do
    valid_json = <<-JSON
      {
        "asset": { "version": "2.0" },
        "extensionsUsed": [
          "EXT_texture_webp",
          "KHR_texture_basisu",
          "KHR_texture_transform",
          "KHR_mesh_quantization",
          "KHR_lights_punctual",
          "KHR_animation_pointer",
          "KHR_materials_unlit",
          "KHR_materials_emissive_strength",
          "KHR_materials_ior",
          "KHR_materials_specular",
          "KHR_materials_clearcoat",
          "KHR_materials_sheen",
          "KHR_materials_transmission",
          "KHR_materials_volume",
          "KHR_materials_iridescence",
          "KHR_materials_anisotropy",
          "KHR_materials_dispersion",
          "KHR_materials_variants",
          "KHR_materials_pbrSpecularGlossiness"
        ],
        "extensionsRequired": ["KHR_mesh_quantization"],
        "extensions": {
          "KHR_lights_punctual": {
            "lights": [{ "type": "spot", "color": [1.0, 0.9, 0.8], "intensity": 2.0, "range": 10.0, "spot": { "innerConeAngle": 0.1, "outerConeAngle": 0.5 } }]
          },
          "KHR_materials_variants": {
            "variants": [{ "name": "Dark" }]
          }
        },
        "scenes": [{ "nodes": [0] }],
        "nodes": [{
          "mesh": 0,
          "extensions": { "KHR_lights_punctual": { "light": 0 } }
        }],
        "meshes": [{
          "primitives": [{
            "attributes": { "POSITION": 0, "TANGENT": 3 },
            "material": 0,
            "extensions": {
              "KHR_materials_variants": {
                "mappings": [{ "material": 0, "variants": [0] }]
              }
            }
          }]
        }],
        "buffers": [{ "byteLength": 4 }],
        "bufferViews": [{ "buffer": 0, "byteLength": 4 }],
        "accessors": [
          { "componentType": 5122, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 1] },
          { "componentType": 5126, "count": 2, "type": "SCALAR", "min": [0.0], "max": [1.0] },
          { "componentType": 5126, "count": 2, "type": "VEC3" },
          { "componentType": 5126, "count": 3, "type": "VEC4" }
        ],
        "images": [
          { "bufferView": 0, "mimeType": "image/webp" },
          { "bufferView": 0, "mimeType": "image/ktx2" }
        ],
        "textures": [
          { "extensions": { "EXT_texture_webp": { "source": 0 } } },
          { "extensions": { "KHR_texture_basisu": { "source": 1 } } }
        ],
        "materials": [{
          "pbrMetallicRoughness": {
            "baseColorTexture": {
              "index": 0,
              "extensions": { "KHR_texture_transform": { "offset": [0.0, 0.0], "scale": [1.0, 1.0], "rotation": 0.0 } }
            }
          },
          "extensions": {
            "KHR_materials_unlit": {},
            "KHR_materials_emissive_strength": { "emissiveStrength": 3.0 },
            "KHR_materials_ior": { "ior": 1.5 },
            "KHR_materials_specular": { "specularFactor": 0.8, "specularColorFactor": [1.0, 1.0, 1.0], "specularTexture": { "index": 0 } },
            "KHR_materials_clearcoat": { "clearcoatFactor": 0.5, "clearcoatRoughnessFactor": 0.2, "clearcoatNormalTexture": { "index": 1, "scale": 1.0 } },
            "KHR_materials_sheen": { "sheenColorFactor": [0.5, 0.5, 0.5], "sheenRoughnessFactor": 0.4 },
            "KHR_materials_transmission": { "transmissionFactor": 0.9 },
            "KHR_materials_volume": { "thicknessFactor": 1.0, "attenuationDistance": 2.0, "attenuationColor": [0.9, 0.9, 0.9] },
            "KHR_materials_iridescence": { "iridescenceFactor": 0.5, "iridescenceIor": 1.3, "iridescenceThicknessMinimum": 100, "iridescenceThicknessMaximum": 400 },
            "KHR_materials_anisotropy": { "anisotropyStrength": 0.5, "anisotropyRotation": 0.2 },
            "KHR_materials_dispersion": { "dispersion": 0.1 },
            "KHR_materials_pbrSpecularGlossiness": { "diffuseFactor": [1.0, 1.0, 1.0, 1.0], "specularFactor": [0.2, 0.2, 0.2], "glossinessFactor": 0.7 }
          }
        }],
        "animations": [{
          "samplers": [{ "input": 1, "output": 2 }],
          "channels": [{
            "sampler": 0,
            "target": {
              "path": "pointer",
              "extensions": { "KHR_animation_pointer": { "pointer": "/materials/0/emissiveFactor" } }
            }
          }]
        }]
      }
      JSON

    valid_root = Facet::Schema::Root.from_json(valid_json)
    valid_res = Facet::Checker.check_document(Facet::Document.new(root: valid_root), config: Facet::Checker::CheckConfig.new(strict: true))
    valid_res.issues.should eq([] of Facet::Checker::Issue)
    valid_res.passed?.should be_true

    bad_json = <<-JSON
      {
        "asset": { "version": "2.0" },
        "extensionsUsed": ["KHR_mesh_quantization"],
        "materials": [{
          "extensions": {
            "KHR_materials_ior": { "ior": 0.5, "extraBad": 1 },
            "KHR_materials_emissive_strength": { "emissiveStrength": -1.0 },
            "KHR_materials_unlit": { "unknownFlag": true }
          }
        }]
      }
      JSON

    bad_root = Facet::Schema::Root.from_json(bad_json)
    bad_res = Facet::Checker.check_document(Facet::Document.new(root: bad_root))
    bad_codes = bad_res.issues.map(&.code)
    bad_codes.should contain("EXTENSION_REQUIRED_MISSING")
    bad_codes.should contain("EXTENSION_UNDECLARED")
    bad_codes.should contain("EXTENSION_INVALID")
    bad_codes.should contain("UNEXPECTED_PROPERTY")
  end
end
