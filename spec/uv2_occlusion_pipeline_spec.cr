require "compress/zlib"
require "digest/crc32"
require "./spec_helper"

private def make_grayscale_png(width : Int32, height : Int32, & : Int32, Int32 -> UInt8) : Bytes
  # Build a valid 8-bit single-channel grayscale PNG (color_type = 0)
  io = IO::Memory.new
  io.write(Facet::ImageInfo::PNG_SIGNATURE)

  write_chunk = ->(chunk_type : String, payload : Bytes) do
    io.write_bytes(payload.size.to_u32, IO::ByteFormat::BigEndian)
    type_bytes = chunk_type.to_slice
    io.write(type_bytes)
    io.write(payload)
    crc = Digest::CRC32.checksum(type_bytes)
    crc = Digest::CRC32.update(payload, crc)
    io.write_bytes(crc, IO::ByteFormat::BigEndian)
  end

  ihdr = IO::Memory.new(13)
  ihdr.write_bytes(width.to_u32, IO::ByteFormat::BigEndian)
  ihdr.write_bytes(height.to_u32, IO::ByteFormat::BigEndian)
  ihdr.write_byte(8_u8) # bit depth = 8
  ihdr.write_byte(0_u8) # color type = 0 (grayscale, 1 channel)
  ihdr.write_byte(0_u8) # compression
  ihdr.write_byte(0_u8) # filter
  ihdr.write_byte(0_u8) # interlace
  write_chunk.call("IHDR", ihdr.to_slice)

  raw_rows = IO::Memory.new(height * (1 + width))
  height.times do |y|
    raw_rows.write_byte(0_u8) # filter type 0 (None)
    width.times do |x|
      raw_rows.write_byte(yield x, y)
    end
  end

  idat_io = IO::Memory.new
  Compress::Zlib::Writer.open(idat_io, &.write(raw_rows.to_slice))
  write_chunk.call("IDAT", idat_io.to_slice)
  write_chunk.call("IEND", Bytes.empty)

  io.to_slice
end

# Builds a hero-building style GLB:
# - Two adjacent triangles (left panel & right panel) meeting along a vertical UV2 seam at x = 1.0:
#     Left tri:  v0(0,0,0), v1(1,0,0), v2(1,1,0)  -> UV2 in [0.05..0.40]
#     Right tri: v3(1,0,0), v4(2,0,0), v5(1,1,0)  -> UV2 in [0.60..0.95]
#   Notice v1 & v3 share identical POSITION, NORMAL, TEXCOORD_0, and v2 & v5 share identical
#   POSITION, NORMAL, TEXCOORD_0, but they differ in TEXCOORD_1 across the UV2 chart seam.
# - Plus an extra duplicate vertex v6 identical to v0 in ALL attributes (including TEXCOORD_1),
#   referenced by a third triangle (v6, v4, v2) or optional duplicate triangle so weld has a true
#   duplicate to merge while keeping the UV2 seam vertices split.
# - Material has NO baseColorTexture: only PBR factors + occlusionTexture(texCoord: 1, strength: 0.75)
#   referencing a 1-channel grayscale AO PNG.
private def make_uv2_ao_building_doc(
  ao_width : Int32 = 64,
  ao_height : Int32 = 64,
  include_duplicate_vertex : Bool = true,
  include_texcoord_2 : Bool = false,
  include_normal_map : Bool = false,
  normal_tex_coord : Int32? = nil,
  second_node : Bool = false,
) : Facet::Document
  # Base vertices:
  # 0: (0, 0, 0) uv0=(0.0, 0.0) uv1=(0.05, 0.10)
  # 1: (1, 0, 0) uv0=(0.5, 0.0) uv1=(0.40, 0.10)  <- seam A (left chart)
  # 2: (1, 1, 0) uv0=(0.5, 1.0) uv1=(0.40, 0.45)  <- seam B (left chart)
  # 3: (1, 0, 0) uv0=(0.5, 0.0) uv1=(0.60, 0.10)  <- seam A (right chart; same pos/norm/uv0 as 1!)
  # 4: (2, 0, 0) uv0=(1.0, 0.0) uv1=(0.95, 0.10)
  # 5: (1, 1, 0) uv0=(0.5, 1.0) uv1=(0.60, 0.45)  <- seam B (right chart; same pos/norm/uv0 as 2!)
  positions = [
    {0.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 1.0_f32, 0.0_f32},
    {1.0_f32, 0.0_f32, 0.0_f32},
    {2.0_f32, 0.0_f32, 0.0_f32},
    {1.0_f32, 1.0_f32, 0.0_f32},
  ]
  normals = Array.new(6) { {0.0_f32, 0.0_f32, 1.0_f32} }
  uv0s = [
    {0.0_f32, 0.0_f32},
    {0.5_f32, 0.0_f32},
    {0.5_f32, 1.0_f32},
    {0.5_f32, 0.0_f32},
    {1.0_f32, 0.0_f32},
    {0.5_f32, 1.0_f32},
  ]
  uv1s = [
    {0.05_f32, 0.10_f32},
    {0.40_f32, 0.10_f32},
    {0.40_f32, 0.45_f32},
    {0.60_f32, 0.10_f32},
    {0.95_f32, 0.10_f32},
    {0.60_f32, 0.45_f32},
  ]
  indices = [0_u16, 1_u16, 2_u16, 3_u16, 4_u16, 5_u16]

  if include_duplicate_vertex
    # 6: exact duplicate of vertex 0 in all attributes, plus 7: (0, 1, 0)
    positions << {0.0_f32, 0.0_f32, 0.0_f32}
    positions << {0.0_f32, 1.0_f32, 0.0_f32}
    normals << {0.0_f32, 0.0_f32, 1.0_f32}
    normals << {0.0_f32, 0.0_f32, 1.0_f32}
    uv0s << {0.0_f32, 0.0_f32}
    uv0s << {0.0_f32, 1.0_f32}
    uv1s << {0.05_f32, 0.10_f32}
    uv1s << {0.05_f32, 0.45_f32}
    indices.concat([6_u16, 2_u16, 7_u16])
  end

  vcount = positions.size

  ao_png = make_grayscale_png(ao_width, ao_height) do |x, y|
    # Smooth horizontal + vertical baked AO gradient (40..240)
    u = x.to_f64 / (ao_width - 1).to_f64
    v = y.to_f64 / (ao_height - 1).to_f64
    (40.0 + 160.0 * u + 40.0 * v).round.clamp(0.0, 255.0).to_u8
  end

  bin = IO::Memory.new
  views = [] of Facet::Schema::BufferView
  accessors = [] of Facet::Schema::Accessor

  write_aligned = ->(bytes : Bytes, target : Int32?) : Int32 do
    while (bin.size % 4) != 0
      bin.write_byte(0_u8)
    end
    off = bin.size.to_i32
    bin.write(bytes)
    views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: off, byte_length: bytes.size, target: target)
    views.size - 1
  end

  pos_io = IO::Memory.new(vcount * 12)
  min_p = [Float64::INFINITY, Float64::INFINITY, Float64::INFINITY]
  max_p = [-Float64::INFINITY, -Float64::INFINITY, -Float64::INFINITY]
  positions.each do |p|
    min_p[0] = p[0].to_f64 if p[0] < min_p[0]
    min_p[1] = p[1].to_f64 if p[1] < min_p[1]
    min_p[2] = p[2].to_f64 if p[2] < min_p[2]
    max_p[0] = p[0].to_f64 if p[0] > max_p[0]
    max_p[1] = p[1].to_f64 if p[1] > max_p[1]
    max_p[2] = p[2].to_f64 if p[2] > max_p[2]
    pos_io.write_bytes(p[0], IO::ByteFormat::LittleEndian)
    pos_io.write_bytes(p[1], IO::ByteFormat::LittleEndian)
    pos_io.write_bytes(p[2], IO::ByteFormat::LittleEndian)
  end
  pos_bv = write_aligned.call(pos_io.to_slice, Facet::AccessorView::ARRAY_BUFFER)
  accessors << Facet::Schema::Accessor.new(
    buffer_view: pos_bv, component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC3", min: min_p, max: max_p
  )

  norm_io = IO::Memory.new(vcount * 12)
  normals.each do |n|
    norm_io.write_bytes(n[0], IO::ByteFormat::LittleEndian)
    norm_io.write_bytes(n[1], IO::ByteFormat::LittleEndian)
    norm_io.write_bytes(n[2], IO::ByteFormat::LittleEndian)
  end
  norm_bv = write_aligned.call(norm_io.to_slice, Facet::AccessorView::ARRAY_BUFFER)
  accessors << Facet::Schema::Accessor.new(
    buffer_view: norm_bv, component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC3"
  )

  uv0_io = IO::Memory.new(vcount * 8)
  uv0s.each do |u|
    uv0_io.write_bytes(u[0], IO::ByteFormat::LittleEndian)
    uv0_io.write_bytes(u[1], IO::ByteFormat::LittleEndian)
  end
  uv0_bv = write_aligned.call(uv0_io.to_slice, Facet::AccessorView::ARRAY_BUFFER)
  accessors << Facet::Schema::Accessor.new(
    buffer_view: uv0_bv, component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC2"
  )

  uv1_io = IO::Memory.new(vcount * 8)
  uv1s.each do |u|
    uv1_io.write_bytes(u[0], IO::ByteFormat::LittleEndian)
    uv1_io.write_bytes(u[1], IO::ByteFormat::LittleEndian)
  end
  uv1_bv = write_aligned.call(uv1_io.to_slice, Facet::AccessorView::ARRAY_BUFFER)
  accessors << Facet::Schema::Accessor.new(
    buffer_view: uv1_bv, component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC2"
  )

  attrs = {
    "POSITION"   => 0,
    "NORMAL"     => 1,
    "TEXCOORD_0" => 2,
    "TEXCOORD_1" => 3,
  }

  if include_texcoord_2
    uv2_io = IO::Memory.new(vcount * 8)
    vcount.times do |i|
      uv2_io.write_bytes((i.to_f32 / vcount.to_f32), IO::ByteFormat::LittleEndian)
      uv2_io.write_bytes(0.25_f32, IO::ByteFormat::LittleEndian)
    end
    uv2_bv = write_aligned.call(uv2_io.to_slice, Facet::AccessorView::ARRAY_BUFFER)
    accessors << Facet::Schema::Accessor.new(
      buffer_view: uv2_bv, component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC2"
    )
    attrs["TEXCOORD_2"] = accessors.size - 1
  end

  idx_io = IO::Memory.new(indices.size * 2)
  indices.each { |i| idx_io.write_bytes(i, IO::ByteFormat::LittleEndian) }
  idx_bv = write_aligned.call(idx_io.to_slice, Facet::AccessorView::ELEMENT_ARRAY_BUFFER)
  accessors << Facet::Schema::Accessor.new(
    buffer_view: idx_bv, component_type: Facet::AccessorView::UNSIGNED_SHORT, count: indices.size, type: "SCALAR"
  )
  idx_acc = accessors.size - 1

  ao_bv = write_aligned.call(ao_png, nil)
  images = [Facet::Schema::Image.new(name: "HeroBuilding_AO", mime_type: "image/png", buffer_view: ao_bv)]
  textures = [Facet::Schema::Texture.new(name: "HeroBuilding_AO_Tex", source: 0)]

  normal_tex_info : Facet::Schema::NormalTextureInfo? = nil
  if include_normal_map
    norm_rgba = Bytes.new(16 * 16 * 4)
    (16 * 16).times do |i|
      norm_rgba[i * 4] = 128_u8
      norm_rgba[i * 4 + 1] = 128_u8
      norm_rgba[i * 4 + 2] = 255_u8
      norm_rgba[i * 4 + 3] = 255_u8
    end
    norm_png = Facet::NativeImage.encode_png(Facet::NativeImage::DecodedRGBA.new(norm_rgba, 16, 16))
    norm_img_bv = write_aligned.call(norm_png, nil)
    images << Facet::Schema::Image.new(name: "HeroBuilding_Normal", mime_type: "image/png", buffer_view: norm_img_bv)
    textures << Facet::Schema::Texture.new(name: "HeroBuilding_Normal_Tex", source: 1)
    normal_tex_info = Facet::Schema::NormalTextureInfo.new(index: 1, tex_coord: normal_tex_coord)
  end

  mat = Facet::Schema::Material.new(
    name: "HeroBuilding_TriplanarAO",
    pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
      base_color_factor: [1.0, 1.0, 1.0, 1.0],
      metallic_factor: 0.0,
      roughness_factor: 0.85
    ),
    normal_texture: normal_tex_info,
    occlusion_texture: Facet::Schema::OcclusionTextureInfo.new(index: 0, tex_coord: 1, strength: 0.75)
  )

  mesh0 = Facet::Schema::Mesh.new(
    name: "HeroFacade",
    primitives: [
      Facet::Schema::Primitive.new(attributes: attrs, indices: idx_acc, material: 0, mode: 4),
    ]
  )

  nodes = [Facet::Schema::Node.new(name: "HeroFacadeNode", mesh: 0)]
  scene_nodes = [0]
  if second_node
    nodes << Facet::Schema::Node.new(name: "HeroFacadeWing", mesh: 0, translation: [4.0, 0.0, 0.0])
    scene_nodes << 1
  end

  bin_bytes = bin.to_slice
  root = Facet::Schema::Root.new(
    asset: Facet::Schema::Asset.new(version: "2.0", generator: "facet-uv2-spec"),
    scene: 0,
    scenes: [Facet::Schema::Scene.new(name: "BuildingScene", nodes: scene_nodes)],
    nodes: nodes,
    meshes: [mesh0],
    accessors: accessors,
    buffer_views: views,
    buffers: [Facet::Schema::Buffer.new(byte_length: bin_bytes.size)],
    materials: [mat],
    textures: textures,
    images: images
  )

  Facet::Document.new(root: root, buffers: [bin_bytes.as(Bytes?)])
end

# Extracts distinct UV1 values mapped to a given 3D position across a primitive.
private def uv1_values_at_position(
  doc : Facet::Document,
  prim : Facet::Schema::Primitive,
  target : {Float64, Float64, Float64},
  tol : Float64 = 1e-3,
) : Array({Float64, Float64})
  pos_view = doc.accessor_view(prim.attributes["POSITION"]).not_nil!
  uv1_view = doc.accessor_view(prim.attributes["TEXCOORD_1"]).not_nil!
  vals = [] of {Float64, Float64}
  pos_view.count.times do |i|
    p = pos_view.read_vec3(i)
    if (p.x - target[0]).abs < tol && (p.y - target[1]).abs < tol && (p.z - target[2]).abs < tol
      uv = uv1_view.read_vec2(i)
      vals << {uv.x.round(3), uv.y.round(3)}
    end
  end
  vals.sort!
end

describe "UV2 (TEXCOORD_1) & baked occlusionTexture workflow" do
  it "preserves UV2 seam vertices during weld while still welding true duplicates" do
    doc = make_uv2_ao_building_doc(include_duplicate_vertex: true)
    # 8 vertices: v6 duplicates v0 (same pos/norm/uv0/uv1), while v1/v3 and v2/v5 differ only in TEXCOORD_1
    rep = Facet::Transforms::Weld.apply(doc, Facet::Transforms::WeldOptions.new(tolerance: 1e-4))

    rep.vertices_before.should eq(8_i64)
    rep.vertices_after.should eq(7_i64)
    rep.vertices_removed.should eq(1_i64)

    prim = doc.root.meshes.not_nil![0].primitives[0]
    prim.attributes.has_key?("TEXCOORD_0").should be_true
    prim.attributes.has_key?("TEXCOORD_1").should be_true

    # Both seam positions (1,0,0) and (1,1,0) must still have two distinct UV2 coordinates
    seam_bottom = uv1_values_at_position(doc, prim, {1.0, 0.0, 0.0})
    seam_bottom.should eq([{0.4, 0.1}, {0.6, 0.1}])

    seam_top = uv1_values_at_position(doc, prim, {1.0, 1.0, 0.0})
    seam_top.should eq([{0.4, 0.45}, {0.6, 0.45}])
  end

  it "preserves TEXCOORD_1, TEXCOORD_2, and UV2 seams through reorder and tangents" do
    doc = make_uv2_ao_building_doc(include_texcoord_2: true, include_normal_map: true, normal_tex_coord: 1)

    tan_rep = Facet::Transforms::Tangents.apply(doc)
    tan_rep.primitives_updated.should eq(1)

    re_rep = Facet::Transforms::Reorder.apply(doc)
    re_rep.primitives_reordered.should eq(1)

    prim = doc.root.meshes.not_nil![0].primitives[0]
    prim.attributes.has_key?("TANGENT").should be_true
    prim.attributes.has_key?("TEXCOORD_0").should be_true
    prim.attributes.has_key?("TEXCOORD_1").should be_true
    prim.attributes.has_key?("TEXCOORD_2").should be_true

    uv1_values_at_position(doc, prim, {1.0, 0.0, 0.0}).should eq([{0.4, 0.1}, {0.6, 0.1}])

    chk = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true))
    chk.passed?.should be_true
    chk.error_count.should eq(0)
    chk.warning_count.should eq(0)
  end

  it "does not strip occlusionTexture without baseColorTexture and keeps distinct texCoord materials separate in dedup" do
    doc = make_uv2_ao_building_doc(include_duplicate_vertex: false)
    root = doc.root
    mats = root.materials.not_nil!

    # Material 1: same texture & factors as Material 0, but occlusionTexture.texCoord = 0 (must NOT dedup with Material 0!)
    mat_uv0 = Facet::Schema::Material.new(
      name: "HeroBuilding_TriplanarAO",
      pbr_metallic_roughness: Facet::Schema::PBRMetallicRoughness.new(
        base_color_factor: [1.0, 1.0, 1.0, 1.0],
        metallic_factor: 0.0,
        roughness_factor: 0.85
      ),
      occlusion_texture: Facet::Schema::OcclusionTextureInfo.new(index: 0, tex_coord: 0, strength: 0.75)
    )
    # Material 2: exact duplicate of Material 0 (texCoord: 1, strength: 0.75) -> SHOULD dedup into Material 0
    mat_dup = Facet::Schema::Material.from_json(mats[0].to_json)
    mats << mat_uv0
    mats << mat_dup

    # Reference all three materials so prune keeps reachable ones
    mesh = root.meshes.not_nil![0]
    base_prim = mesh.primitives[0]
    mesh.primitives << Facet::Schema::Primitive.new(attributes: base_prim.attributes.dup, indices: base_prim.indices, material: 1, mode: 4)
    mesh.primitives << Facet::Schema::Primitive.new(attributes: base_prim.attributes.dup, indices: base_prim.indices, material: 2, mode: 4)

    dedup_rep = Facet::Transforms::Dedup.apply(doc)
    dedup_rep.materials_removed.should eq(1)

    kept_mats = doc.root.materials.not_nil!
    kept_mats.size.should eq(2)
    kept_mats[0].pbr_metallic_roughness.not_nil!.base_color_texture.should be_nil
    kept_mats[0].occlusion_texture.not_nil!.tex_coord.should eq(1)
    kept_mats[0].occlusion_texture.not_nil!.strength.should eq(0.75)
    kept_mats[1].occlusion_texture.not_nil!.tex_coord.should eq(0)

    # Prune keeps TEXCOORD_1 and occlusionTexture intact
    Facet::Transforms::Prune.apply(doc)
    doc.root.meshes.not_nil![0].primitives[0].attributes.has_key?("TEXCOORD_1").should be_true
    doc.root.materials.not_nil![0].occlusion_texture.not_nil!.tex_coord.should eq(1)
    doc.root.images.not_nil!.size.should eq(1)
  end

  it "resizes standalone 1-channel grayscale AO PNGs cleanly under --orm-max-size and --max-size" do
    doc = make_uv2_ao_building_doc(ao_width: 64, ao_height: 64)
    raw_before = doc.image_bytes(0).not_nil!
    # Confirm fixture really is a 1-channel grayscale PNG (IHDR color_type at offset 25 == 0)
    raw_before[25].should eq(0_u8)

    res_rep = Facet::Transforms::Resize.apply(
      doc,
      Facet::Transforms::ResizeOptions.new(max_size: 64, orm_max_size: 32)
    )
    res_rep.images_resized.should eq(1)
    res_rep.images[0].old_width.should eq(64)
    res_rep.images[0].new_width.should eq(32)
    res_rep.images[0].new_height.should eq(32)

    resized_bytes = doc.image_bytes(0).not_nil!
    decoded = Facet::NativeImage.decode_rgba(resized_bytes).not_nil!
    decoded.width.should eq(32)
    decoded.height.should eq(32)

    # Grayscale integrity: R == G == B and A == 255 across pixels, and left side stays darker than right side
    pix = decoded.pixels
    (decoded.width * decoded.height).times do |i|
      r = pix[i * 4]
      g = pix[i * 4 + 1]
      b = pix[i * 4 + 2]
      a = pix[i * 4 + 3]
      g.should eq(r)
      b.should eq(r)
      a.should eq(255_u8)
    end
    left_ao = pix[(16 * 32 + 2) * 4]
    right_ao = pix[(16 * 32 + 29) * 4]
    left_ao.should be < 90_u8
    right_ao.should be > 190_u8

    # glTF occlusionTexture binding stays intact
    occ = doc.root.materials.not_nil![0].occlusion_texture.not_nil!
    occ.index.should eq(0)
    occ.tex_coord.should eq(1)
    occ.strength.should eq(0.75)

    chk = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true))
    chk.passed?.should be_true
    chk.warning_count.should eq(0)
  end

  it "preserves occlusionTexture texCoord and strength when rebinding a slot via MaterialBind" do
    FacetFixtures.with_temp_dir do |dir|
      doc = make_uv2_ao_building_doc(ao_width: 32, ao_height: 32)
      new_ao = File.join(dir, "rebaked_ao.png")
      File.write(new_ao, make_grayscale_png(32, 32) { |x, _| (80 + x * 4).clamp(0, 255).to_u8 })

      Facet::Transforms::MaterialBind.bind_slots!(
        doc,
        [Facet::Transforms::SlotBindingSpec.new("*", "occlusion", new_ao)],
        [] of Facet::Transforms::OrmBindingSpec
      )

      occ = doc.root.materials.not_nil![0].occlusion_texture.not_nil!
      occ.tex_coord.should eq(1)
      occ.strength.should eq(0.75)
    end
  end

  it "preserves UV2 seam vertices during simplify when meshopt_simplifyWithAttributes reduces triangles" do
    # Build two 3x3 planar grids meeting along x = 3.0 with continuous TEXCOORD_0
    # but a UV2 chart seam (left chart u in [0.05, 0.45], right chart u in [0.55, 0.95]).
    positions = [] of {Float32, Float32, Float32}
    normals = [] of {Float32, Float32, Float32}
    uv0s = [] of {Float32, Float32}
    uv1s = [] of {Float32, Float32}
    indices = [] of UInt16

    cols = 3
    rows = 3
    2.times do |half|
      base = positions.size
      (rows + 1).times do |r|
        (cols + 1).times do |c|
          x = (half * cols + c).to_f32
          y = r.to_f32
          positions << {x, y, 0.0_f32}
          normals << {0.0_f32, 0.0_f32, 1.0_f32}
          uv0s << {x / (cols * 2).to_f32, y / rows.to_f32}
          u1 = half == 0 ? (0.05_f32 + 0.40_f32 * (c.to_f32 / cols.to_f32)) : (0.55_f32 + 0.40_f32 * (c.to_f32 / cols.to_f32))
          v1 = 0.05_f32 + 0.90_f32 * (r.to_f32 / rows.to_f32)
          uv1s << {u1, v1}
        end
      end
      rows.times do |r|
        cols.times do |c|
          i00 = (base + r * (cols + 1) + c).to_u16
          i10 = (i00 + 1).to_u16
          i01 = (base + (r + 1) * (cols + 1) + c).to_u16
          i11 = (i01 + 1).to_u16
          indices.concat([i00, i10, i11, i00, i11, i01])
        end
      end
    end

    vcount = positions.size
    bin = IO::Memory.new
    views = [] of Facet::Schema::BufferView
    accessors = [] of Facet::Schema::Accessor
    append_bv = ->(bytes : Bytes, target : Int32) : Int32 do
      while (bin.size % 4) != 0
        bin.write_byte(0_u8)
      end
      off = bin.size.to_i32
      bin.write(bytes)
      views << Facet::Schema::BufferView.new(buffer: 0, byte_offset: off, byte_length: bytes.size, target: target)
      views.size - 1
    end

    pos_io = IO::Memory.new(vcount * 12)
    positions.each do |p|
      pos_io.write_bytes(p[0], IO::ByteFormat::LittleEndian)
      pos_io.write_bytes(p[1], IO::ByteFormat::LittleEndian)
      pos_io.write_bytes(p[2], IO::ByteFormat::LittleEndian)
    end
    accessors << Facet::Schema::Accessor.new(
      buffer_view: append_bv.call(pos_io.to_slice, Facet::AccessorView::ARRAY_BUFFER),
      component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC3",
      min: [0.0, 0.0, 0.0], max: [6.0, 3.0, 0.0]
    )

    norm_io = IO::Memory.new(vcount * 12)
    normals.each do |n|
      norm_io.write_bytes(n[0], IO::ByteFormat::LittleEndian)
      norm_io.write_bytes(n[1], IO::ByteFormat::LittleEndian)
      norm_io.write_bytes(n[2], IO::ByteFormat::LittleEndian)
    end
    accessors << Facet::Schema::Accessor.new(
      buffer_view: append_bv.call(norm_io.to_slice, Facet::AccessorView::ARRAY_BUFFER),
      component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC3"
    )

    uv0_io = IO::Memory.new(vcount * 8)
    uv0s.each do |u|
      uv0_io.write_bytes(u[0], IO::ByteFormat::LittleEndian)
      uv0_io.write_bytes(u[1], IO::ByteFormat::LittleEndian)
    end
    accessors << Facet::Schema::Accessor.new(
      buffer_view: append_bv.call(uv0_io.to_slice, Facet::AccessorView::ARRAY_BUFFER),
      component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC2"
    )

    uv1_io = IO::Memory.new(vcount * 8)
    uv1s.each do |u|
      uv1_io.write_bytes(u[0], IO::ByteFormat::LittleEndian)
      uv1_io.write_bytes(u[1], IO::ByteFormat::LittleEndian)
    end
    accessors << Facet::Schema::Accessor.new(
      buffer_view: append_bv.call(uv1_io.to_slice, Facet::AccessorView::ARRAY_BUFFER),
      component_type: Facet::AccessorView::FLOAT, count: vcount, type: "VEC2"
    )

    idx_io = IO::Memory.new(indices.size * 2)
    indices.each { |i| idx_io.write_bytes(i, IO::ByteFormat::LittleEndian) }
    accessors << Facet::Schema::Accessor.new(
      buffer_view: append_bv.call(idx_io.to_slice, Facet::AccessorView::ELEMENT_ARRAY_BUFFER),
      component_type: Facet::AccessorView::UNSIGNED_SHORT, count: indices.size, type: "SCALAR"
    )

    bin_bytes = bin.to_slice
    root = Facet::Schema::Root.new(
      scene: 0,
      scenes: [Facet::Schema::Scene.new(nodes: [0])],
      nodes: [Facet::Schema::Node.new(name: "WallGrid", mesh: 0)],
      meshes: [Facet::Schema::Mesh.new(
        name: "WallGridMesh",
        primitives: [Facet::Schema::Primitive.new(
          attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2, "TEXCOORD_1" => 3},
          indices: 4,
          mode: 4
        )]
      )],
      accessors: accessors,
      buffer_views: views,
      buffers: [Facet::Schema::Buffer.new(byte_length: bin_bytes.size)]
    )
    doc = Facet::Document.new(root: root, buffers: [bin_bytes.as(Bytes?)])

    rep = Facet::Transforms::Simplify.apply(doc, Facet::Transforms::SimplifyOptions.new(ratio: 0.5, error: 0.05))
    rep.primitives_simplified.should eq(1)
    rep.triangles_after.should be < rep.triangles_before

    prim = doc.root.meshes.not_nil![0].primitives[0]
    prim.attributes.has_key?("TEXCOORD_1").should be_true
    # Seam corner (3,0,0) and (3,3,0) must still hold both chart UV2 values (0.45 and 0.55)
    uv1_values_at_position(doc, prim, {3.0, 0.0, 0.0}).map(&.[0]).should eq([0.45, 0.55])
    uv1_values_at_position(doc, prim, {3.0, 3.0, 0.0}).map(&.[0]).should eq([0.45, 0.55])

    chk = Facet::Checker.check_document(doc, config: Facet::Checker::CheckConfig.new(deep: true, strict: true))
    chk.passed?.should be_true
    chk.warning_count.should eq(0)
  end

  it "preserves UV2 seams, TEXCOORD_1, and baked AO through the full optimize pipeline (join, weld, simplify, tangents, resize, prune) and passes check --deep" do
    FacetFixtures.with_temp_dir do |dir|
      # Build a 4x2 grid of quads (16 triangles) split across a UV2 seam at x = 2 so simplify can reduce triangles
      # while preserving TEXCOORD_1 and occlusionTexture(texCoord: 1).
      doc = make_uv2_ao_building_doc(ao_width: 64, ao_height: 64, include_duplicate_vertex: true, second_node: true)
      in_path = File.join(dir, "hero_building.glb")
      out_path = File.join(dir, "hero_building_opt.glb")
      Facet::Packer.save_document(doc, in_path)

      opt = Facet::Transforms::OptimizeOptions.new(
        dedup: true,
        join: true,
        weld: true,
        weld_tolerance: 1e-4,
        simplify_ratio: 0.9,
        simplify_error: 0.01,
        tangents: true,
        reorder: true,
        prune: true,
        resize_max_size: 64,
        resize_orm_max_size: 32,
        quantize: true
      )
      Facet::Transforms::Optimize.run(in_path, out_path, opt)

      out_doc = Facet::Document.load(out_path, strict: true)
      # Both nodes joined into one static mesh primitive
      out_doc.root.meshes.not_nil!.size.should eq(1)
      prim = out_doc.root.meshes.not_nil![0].primitives[0]
      prim.attributes.has_key?("TEXCOORD_0").should be_true
      prim.attributes.has_key?("TEXCOORD_1").should be_true

      # Verify UV2 seam vertices stayed separated on the joined first wing (at x=1, y=0..1)
      # Note: quantize bakes node translation/scale, so compare via world positions or unquantized check below.
      mat = out_doc.root.materials.not_nil![0]
      mat.pbr_metallic_roughness.not_nil!.base_color_texture.should be_nil
      occ = mat.occlusion_texture.not_nil!
      occ.tex_coord.should eq(1)
      occ.strength.should eq(0.75)

      # AO image resized to 32x32
      img_info = out_doc.image_info(0).not_nil!
      img_info.width.should eq(32)
      img_info.height.should eq(32)

      # check --deep --strict passes with zero errors and zero warnings
      chk = Facet::Checker.check(out_path, Facet::Checker::CheckConfig.new(deep: true, strict: true))
      chk.passed?.should be_true
      chk.error_count.should eq(0)
      chk.warning_count.should eq(0)

      # Also verify unquantized full optimize preserves exact float UV2 seam coordinates
      out_unq = File.join(dir, "hero_building_unq.glb")
      opt_unq = Facet::Transforms::OptimizeOptions.new(
        dedup: true,
        join: true,
        weld: true,
        tangents: true,
        reorder: true,
        prune: true,
        resize_orm_max_size: 32
      )
      Facet::Transforms::Optimize.run(in_path, out_unq, opt_unq)
      unq_doc = Facet::Document.load(out_unq, strict: true)
      unq_prim = unq_doc.root.meshes.not_nil![0].primitives[0]
      uv1_values_at_position(unq_doc, unq_prim, {1.0, 0.0, 0.0}).should eq([{0.4, 0.1}, {0.6, 0.1}])
      uv1_values_at_position(unq_doc, unq_prim, {5.0, 0.0, 0.0}).should eq([{0.4, 0.1}, {0.6, 0.1}])

      unq_chk = Facet::Checker.check(out_unq, Facet::Checker::CheckConfig.new(deep: true, strict: true))
      unq_chk.passed?.should be_true
      unq_chk.error_count.should eq(0)
      unq_chk.warning_count.should eq(0)
    end
  end

  it "surfaces UV channel count in facet inspect (API, fast inspect, JSON, and CLI) and flags missing referenced TEXCOORD_1" do
    FacetFixtures.with_temp_dir do |dir|
      doc = make_uv2_ao_building_doc
      glb_path = File.join(dir, "hero.glb")
      Facet::Packer.save_document(doc, glb_path)

      report = Facet::Inspector.inspect(doc)
      report.uv_channels.should eq(2)
      report.mesh_summaries[0].uv_channels.should eq(2)

      fast = Facet::Inspector.inspect_animations_fast(glb_path)
      fast.uv_channels.should eq(2)
      fast.mesh_summaries[0].uv_channels.should eq(2)

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["inspect", glb_path], stdout, stderr)
      code.should eq(0)
      stdout.to_s.should contain("UV channels: 2")
      stdout.to_s.should contain("uvs=2")

      json_out = IO::Memory.new
      code_json = Facet::CLI.run(["inspect", glb_path, "--json"], json_out, stderr)
      code_json.should eq(0)
      parsed = JSON.parse(json_out.to_s)
      parsed["total_files"].as_i.should eq(1)
      rep = parsed["reports"][0]
      rep["uv_channels"].as_i.should eq(2)
      rep["mesh_summaries"][0]["uv_channels"].as_i.should eq(2)

      # Removing TEXCOORD_1 while occlusionTexture still references texCoord: 1 triggers MESH_PRIMITIVE_TOO_FEW_TEXCOORDS
      doc.root.meshes.not_nil![0].primitives[0].attributes.delete("TEXCOORD_1")
      bad_chk = Facet::Checker.check_document(doc)
      bad_chk.passed?.should be_false
      bad_chk.issues.map(&.code).should contain("MESH_PRIMITIVE_TOO_FEW_TEXCOORDS")
    end
  end
end
