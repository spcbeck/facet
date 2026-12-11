require "./spec_helper"

private def ktx2_dfd_color_model(ktx : Bytes) : UInt8
  dfd_off = IO::ByteFormat::LittleEndian.decode(UInt32, ktx[48, 4]).to_i32
  ktx[dfd_off + 12]
end

private def ktx2_supercompression(ktx : Bytes) : UInt32
  IO::ByteFormat::LittleEndian.decode(UInt32, ktx[44, 4])
end

private def ktx2_face_count(ktx : Bytes) : UInt32
  IO::ByteFormat::LittleEndian.decode(UInt32, ktx[36, 4])
end

private def ktx2_level_count(ktx : Bytes) : UInt32
  IO::ByteFormat::LittleEndian.decode(UInt32, ktx[40, 4])
end

private def make_test_hdr_bytes(w : Int32, h : Int32) : Bytes
  String.build do |io|
    io << "#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y #{h} +X #{w}\n"
    (w * h).times do |i|
      # Simple RGBE pixels (exponent 128 => scale 1.0)
      r = (((i % w) * 255) // Math.max(1, w - 1)).to_u8
      g = (((i // w) * 255) // Math.max(1, h - 1)).to_u8
      b = 128_u8
      e = 130_u8
      io.write_byte(r)
      io.write_byte(g)
      io.write_byte(b)
      io.write_byte(e)
    end
  end.to_slice
end

private def make_uncompressed_rgba32f_ktx2(w : Int32, h : Int32, faces : Int32 = 1, levels : Int32 = 1) : Bytes
  io = IO::Memory.new
  io.write(Facet::ImageInfo::KTX2_SIGNATURE)
  io.write_bytes(109_u32, IO::ByteFormat::LittleEndian) # VK_FORMAT_R32G32B32A32_SFLOAT
  io.write_bytes(4_u32, IO::ByteFormat::LittleEndian)
  io.write_bytes(w.to_u32, IO::ByteFormat::LittleEndian)
  io.write_bytes(h.to_u32, IO::ByteFormat::LittleEndian)
  io.write_bytes(0_u32, IO::ByteFormat::LittleEndian)
  io.write_bytes(0_u32, IO::ByteFormat::LittleEndian)
  io.write_bytes(faces.to_u32, IO::ByteFormat::LittleEndian)
  io.write_bytes(levels.to_u32, IO::ByteFormat::LittleEndian)
  io.write_bytes(0_u32, IO::ByteFormat::LittleEndian) # supercompressionScheme = 0
  io.write_bytes(0_u32, IO::ByteFormat::LittleEndian) # dfdByteOffset
  io.write_bytes(0_u32, IO::ByteFormat::LittleEndian) # dfdByteLength
  io.write_bytes(0_u32, IO::ByteFormat::LittleEndian) # kvdByteOffset
  io.write_bytes(0_u32, IO::ByteFormat::LittleEndian) # kvdByteLength
  io.write_bytes(0_u64, IO::ByteFormat::LittleEndian) # sgdByteOffset
  io.write_bytes(0_u64, IO::ByteFormat::LittleEndian) # sgdByteLength

  level_payloads = Array(Bytes).new(levels) do |lvl|
    mw = Math.max(1, w >> lvl)
    mh = Math.max(1, h >> lvl)
    p_io = IO::Memory.new
    faces.times do |face|
      (mw * mh).times do |px|
        p_io.write_bytes((0.4_f32 + face.to_f32 * 0.2_f32 + (px % mw).to_f32 * 0.01_f32), IO::ByteFormat::LittleEndian)
        p_io.write_bytes(0.6_f32, IO::ByteFormat::LittleEndian)
        p_io.write_bytes(1.2_f32, IO::ByteFormat::LittleEndian)
        p_io.write_bytes(1.0_f32, IO::ByteFormat::LittleEndian)
      end
    end
    p_io.to_slice
  end

  data_offset = (80 + levels * 24).to_u64
  # KTX2 stores mip levels largest-first in level index, data can follow consecutively
  offset = data_offset
  levels.times do |lvl|
    len = level_payloads[lvl].size.to_u64
    io.write_bytes(offset, IO::ByteFormat::LittleEndian)
    io.write_bytes(len, IO::ByteFormat::LittleEndian)
    io.write_bytes(len, IO::ByteFormat::LittleEndian)
    offset += len
  end
  level_payloads.each { |p| io.write(p) }
  io.to_slice
end

private def make_dense_cube_glb(subdiv : Int32 = 4) : Bytes
  verts = [] of Float32
  norms = [] of Float32
  uvs = [] of Float32
  indices = [] of UInt32

  faces = [
    { {0.0, 0.0, 1.0}, {1.0, 0.0, 0.0}, {0.0, 1.0, 0.0} },
    { {0.0, 0.0, -1.0}, {-1.0, 0.0, 0.0}, {0.0, 1.0, 0.0} },
    { {1.0, 0.0, 0.0}, {0.0, 0.0, -1.0}, {0.0, 1.0, 0.0} },
    { {-1.0, 0.0, 0.0}, {0.0, 0.0, 1.0}, {0.0, 1.0, 0.0} },
    { {0.0, 1.0, 0.0}, {1.0, 0.0, 0.0}, {0.0, 0.0, -1.0} },
    { {0.0, -1.0, 0.0}, {1.0, 0.0, 0.0}, {0.0, 0.0, 1.0} },
  ]

  faces.each do |n, u_axis, v_axis|
    base_v = (verts.size // 3).to_u32
    (subdiv + 1).times do |iy|
      ty = (iy.to_f64 / subdiv) * 2.0 - 1.0
      (subdiv + 1).times do |ix|
        tx = (ix.to_f64 / subdiv) * 2.0 - 1.0
        px = n[0] + u_axis[0] * tx + v_axis[0] * ty
        py = n[1] + u_axis[1] * tx + v_axis[1] * ty
        pz = n[2] + u_axis[2] * tx + v_axis[2] * ty
        verts << px.to_f32 << py.to_f32 << pz.to_f32
        norms << n[0].to_f32 << n[1].to_f32 << n[2].to_f32
        uvs << (ix.to_f32 / subdiv) << (iy.to_f32 / subdiv)
      end
    end
    subdiv.times do |iy|
      subdiv.times do |ix|
        row = subdiv + 1
        a = base_v + (iy * row + ix).to_u32
        b = base_v + (iy * row + ix + 1).to_u32
        c = base_v + ((iy + 1) * row + ix + 1).to_u32
        d = base_v + ((iy + 1) * row + ix).to_u32
        indices << a << b << c << a << c << d
      end
    end
  end

  bin = IO::Memory.new
  verts.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  norm_off = bin.size.to_i32
  norms.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  uv_off = bin.size.to_i32
  uvs.each { |v| bin.write_bytes(v, IO::ByteFormat::LittleEndian) }
  idx_off = bin.size.to_i32
  indices.each { |i| bin.write_bytes(i, IO::ByteFormat::LittleEndian) }
  buf = bin.to_slice

  v_count = verts.size // 3
  root = Facet::Schema::Root.new(
    scene: 0,
    scenes: [Facet::Schema::Scene.new(nodes: [0])],
    nodes: [Facet::Schema::Node.new(name: "DenseCube", mesh: 0)],
    meshes: [
      Facet::Schema::Mesh.new(
        name: "DenseCubeMesh",
        primitives: [
          Facet::Schema::Primitive.new(
            attributes: {"POSITION" => 0, "NORMAL" => 1, "TEXCOORD_0" => 2},
            indices: 3
          ),
        ]
      ),
    ],
    accessors: [
      Facet::Schema::Accessor.new(buffer_view: 0, component_type: 5126, count: v_count, type: "VEC3", min: [-1.0, -1.0, -1.0], max: [1.0, 1.0, 1.0]),
      Facet::Schema::Accessor.new(buffer_view: 1, component_type: 5126, count: v_count, type: "VEC3"),
      Facet::Schema::Accessor.new(buffer_view: 2, component_type: 5126, count: v_count, type: "VEC2"),
      Facet::Schema::Accessor.new(buffer_view: 3, component_type: 5125, count: indices.size, type: "SCALAR"),
    ],
    buffer_views: [
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: 0, byte_length: norm_off, target: 34962),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: norm_off, byte_length: uv_off - norm_off, target: 34962),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: uv_off, byte_length: idx_off - uv_off, target: 34962),
      Facet::Schema::BufferView.new(buffer: 0, byte_offset: idx_off, byte_length: buf.size - idx_off, target: 34963),
    ],
    buffers: [Facet::Schema::Buffer.new(byte_length: buf.size)]
  )

  out_io = IO::Memory.new
  Facet::GLB::Writer.write(out_io, root.to_json.to_slice, buf)
  out_io.to_slice
end

describe "Phase 1: BasisU 2.0+ (XUASTC LDR / UASTC HDR) & meshoptimizer 1.3 (remesh / clusterlod)" do
  it "encodes XUASTC LDR KTX2 with DFD color model 169" do
    pixels = Bytes.new(32 * 32 * 4) do |i|
      ((i * 19) % 256).to_u8
    end
    img = Facet::NativeImage::DecodedRGBA.new(pixels, 32, 32)

    {"xuastc_4x4", "xuastc_6x6"}.each do |mode_str|
      ktx = Facet::BasisU.encode_ktx2(img, mode: mode_str, is_data: false, quality: 75, gen_mips: true, threads: 2)
      ktx[0, 12].should eq(Facet::ImageInfo::KTX2_SIGNATURE)
      ktx2_dfd_color_model(ktx).should eq(169_u8)
    end
  end

  it "encodes UASTC HDR 4x4 and 6x6i for 2D and 6-face cubemap with pre-baked mips" do
    # 2D 16x16 HDR image containing NaN/negative/Inf to verify sanitization
    floats = Slice(Float32).new(16 * 16 * 4) do |i|
      case i % 4
      when 0 then i == 0 ? Float32::NAN : 1.5_f32
      when 1 then i == 5 ? -2.0_f32 : 0.75_f32
      when 2 then i == 10 ? Float32::INFINITY : 2.25_f32
      else        1.0_f32
      end
    end
    hdr_2d = Facet::BasisU::HdrImage.new(16, 16, floats)

    ktx_4x4 = Facet::BasisU.encode_ktx2_hdr([[hdr_2d]], mode: Facet::Ktx2Mode::UastcHdr4x4, gen_mips: true, threads: 2)
    ktx_4x4[0, 12].should eq(Facet::ImageInfo::KTX2_SIGNATURE)
    ktx2_dfd_color_model(ktx_4x4).should eq(167_u8)
    ktx2_supercompression(ktx_4x4).should eq(2_u32) # Zstd

    ktx_6x6i = Facet::BasisU.encode_ktx2_hdr([[hdr_2d]], mode: Facet::Ktx2Mode::UastcHdr6x6i, quality: 80, gen_mips: true, threads: 2)
    ktx_6x6i[0, 12].should eq(Facet::ImageInfo::KTX2_SIGNATURE)
    ktx2_dfd_color_model(ktx_6x6i).should eq(168_u8)
    ktx2_supercompression(ktx_6x6i).should eq(4_u32) # KTX2_SS_UASTC_HDR_6x6I

    # 6-face cubemap with 2 pre-baked mip levels
    lvl0 = Array.new(6) { Facet::BasisU::HdrImage.new(16, 16, floats) }
    floats_8 = Slice(Float32).new(8 * 8 * 4, 0.5_f32)
    lvl1 = Array.new(6) { Facet::BasisU::HdrImage.new(8, 8, floats_8) }
    cube_ktx = Facet::BasisU.encode_ktx2_hdr([lvl0, lvl1], mode: "uastc_hdr_4x4", gen_mips: false, threads: 2)
    cube_ktx[0, 12].should eq(Facet::ImageInfo::KTX2_SIGNATURE)
    ktx2_face_count(cube_ktx).should eq(6_u32)
    ktx2_level_count(cube_ktx).should eq(2_u32)
    ktx2_dfd_color_model(cube_ktx).should eq(167_u8)
  end

  it "runs facet tex on .hdr and uncompressed RGBA32F .ktx2 inputs" do
    FacetFixtures.with_temp_dir do |dir|
      hdr_path = File.join(dir, "sky.hdr")
      File.write(hdr_path, make_test_hdr_bytes(16, 8))
      out_hdr_ktx = File.join(dir, "sky.ktx2")

      rep1 = Facet.tex(hdr_path, out_hdr_ktx, Facet::Transforms::TexOptions.new(format: "ktx2", ktx2_mode: "uastc_hdr_4x4"))
      rep1.changed?.should be_true
      rep1.new_mime.should eq("image/ktx2")
      ktx2_dfd_color_model(File.open(out_hdr_ktx, "rb", &.getb_to_end)).should eq(167_u8)

      raw_cube_path = File.join(dir, "cube_raw.ktx2")
      File.write(raw_cube_path, make_uncompressed_rgba32f_ktx2(16, 16, faces: 6, levels: 2))
      out_cube_ktx = File.join(dir, "cube_comp.ktx2")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["tex", raw_cube_path, "-o", out_cube_ktx, "--format", "ktx2", "--ktx2-mode", "uastc_hdr_6x6i", "--json"], stdout, stderr)
      code.should eq(0), stderr.to_s
      comp_bytes = File.open(out_cube_ktx, "rb", &.getb_to_end)
      ktx2_face_count(comp_bytes).should eq(6_u32)
      ktx2_level_count(comp_bytes).should eq(2_u32)
      ktx2_dfd_color_model(comp_bytes).should eq(168_u8)
    end
  end

  it "builds voxel-remeshed colliders and remeshed LODs via meshopt_remesh" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "dense.glb")
      File.write(src_glb, make_dense_cube_glb(subdiv: 4))

      col_out = File.join(dir, "voxel_col.glb")
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["collider", src_glb, "-o", col_out, "--mode", "voxel", "--resolution", "16", "--solve", "--ratio", "1.0", "--json"], stdout, stderr)
      code.should eq(0), stderr.to_s
      col_rep = Facet::Transforms::ColliderReport.from_json(stdout.to_s)
      col_rep.mode.should eq("voxel")
      col_rep.collider_triangles.should be > 0
      col_rep.collider_vertices.should be > 0

      shell_out = File.join(dir, "voxel_shell.glb")
      shell_rep = Facet.collider(src_glb, shell_out, Facet::Transforms::ColliderOptions.new(mode: "voxel", resolution: 12, shell: true, ratio: 0.5))
      shell_rep.collider_triangles.should be > 0

      lod_dir = File.join(dir, "lods")
      lod_rep = Facet.lod(src_glb, Facet::Transforms::LodOptions.new(
        tiers: [Facet::Transforms::LodTierSpec.new(0.5)],
        remesh_resolution: 12,
        output_dir: lod_dir
      ))
      lod_rep.tiers.size.should eq(1)
      File.file?(lod_rep.tiers[0].output).should be_true
      lod_rep.tiers[0].triangles_after.should be > 0
    end
  end

  it "builds continuous cluster LOD hierarchy via clusterlod.h and writes FCLOD1 binary" do
    FacetFixtures.with_temp_dir do |dir|
      src_glb = File.join(dir, "dense.glb")
      File.write(src_glb, make_dense_cube_glb(subdiv: 12))
      bin_out = File.join(dir, "dense.clod")

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      code = Facet::CLI.run(["cluster-lod", src_glb, "--max-vertices", "64", "--max-triangles", "64", "--partition-size", "8", "--out-bin", bin_out, "--json"], stdout, stderr)
      code.should eq(0), stderr.to_s
      rep = Facet::Transforms::ClusterLodReport.from_json(stdout.to_s)
      rep.meshes_processed.should eq(1)
      rep.total_groups.should be > 0
      rep.total_clusters.should be > 0
      rep.max_depth.should be > 0
      rep.bin_bytes.should be > 12

      bin_bytes = File.open(bin_out, "rb", &.getb_to_end)
      bin_bytes[0, 8].should eq(Facet::Transforms::ClusterLod::BIN_MAGIC)
    end
  end
end
