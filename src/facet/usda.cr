require "json"

module Facet
  # Pure-Crystal ASCII OpenUSD (`.usda`) exporter and lightweight inspector targeting UE 5.5+ Interchange.
  module USDA
    struct WriteOptions
      getter up_axis : String
      getter meters_per_unit : Float64
      getter? convert_coords : Bool
      getter default_prim : String

      def initialize(
        @up_axis : String = "Z",
        @meters_per_unit : Float64 = 0.01,
        @convert_coords : Bool = true,
        @default_prim : String = "Root",
      )
      end
    end

    struct UsdaReport
      include JSON::Serializable

      getter output : String
      getter bytes : Int64
      getter meshes : Int32
      getter triangles : Int64
      getter materials : Int32
      getter skeletons : Int32
      getter collision_meshes : Int32
      getter sockets : Int32

      def initialize(
        @output : String,
        @bytes : Int64,
        @meshes : Int32,
        @triangles : Int64,
        @materials : Int32,
        @skeletons : Int32,
        @collision_meshes : Int32,
        @sockets : Int32,
      )
      end
    end

    struct UsdaInspectReport
      include JSON::Serializable

      getter file : String
      getter file_size : Int64
      getter up_axis : String?
      getter meters_per_unit : Float64?
      getter meshes : Int32
      getter triangles : Int64
      getter materials : Int32
      getter skeletons : Int32
      getter uv_channels : Int32
      getter mesh_names : Array(String)
      getter material_names : Array(String)
      getter ue5_collision_nodes : Array(String)
      getter socket_nodes : Array(String)

      def initialize(
        @file : String,
        @file_size : Int64,
        @up_axis : String?,
        @meters_per_unit : Float64?,
        @meshes : Int32,
        @triangles : Int64,
        @materials : Int32,
        @skeletons : Int32,
        @uv_channels : Int32,
        @mesh_names : Array(String),
        @material_names : Array(String),
        @ue5_collision_nodes : Array(String),
        @socket_nodes : Array(String),
      )
      end
    end

    private class NameAllocator
      @used = Set(String).new

      def allocate(raw : String?, fallback : String) : String
        base = UE5.sanitize_identifier(raw || "", fallback)
        candidate = base
        idx = 1
        while @used.includes?(candidate)
          candidate = "#{base}_#{idx}"
          idx += 1
        end
        @used << candidate
        candidate
      end
    end

    private struct MergedMeshData
      getter points : Array(Math::Vec3)
      getter normals : Array(Math::Vec3)?
      getter uv0 : Array(Math::Vec2)?
      getter uv1 : Array(Math::Vec2)?
      getter colors : Array(Math::Vec3)?
      getter opacities : Array(Float64)?
      getter tangents : Array(Math::Vec4)?
      getter joint_indices : Array(Int32)?
      getter joint_weights : Array(Float64)?
      getter joint_element_size : Int32
      getter face_indices : Array(Int32)
      getter subsets : Array({Int32?, Array(Int32)})

      def initialize(
        @points : Array(Math::Vec3),
        @normals : Array(Math::Vec3)?,
        @uv0 : Array(Math::Vec2)?,
        @uv1 : Array(Math::Vec2)?,
        @colors : Array(Math::Vec3)?,
        @opacities : Array(Float64)?,
        @tangents : Array(Math::Vec4)?,
        @joint_indices : Array(Int32)?,
        @joint_weights : Array(Float64)?,
        @joint_element_size : Int32,
        @face_indices : Array(Int32),
        @subsets : Array({Int32?, Array(Int32)}),
      )
      end
    end

    def self.render(doc : Document, options : WriteOptions = WriteOptions.new) : {String, UsdaReport}
      root = doc.root
      io = IO::Memory.new
      default_prim = UE5.sanitize_identifier(options.default_prim, "Root")
      scale = options.convert_coords? ? (1.0 / options.meters_per_unit) : 1.0

      io.puts "#usda 1.0"
      io.puts "("
      io.puts "    defaultPrim = #{usd_string(default_prim)}"
      io.puts "    metersPerUnit = #{fmt_float(options.meters_per_unit)}"
      io.puts "    upAxis = #{usd_string(options.up_axis)}"
      io.puts ")"
      io.puts
      io.puts "def Xform #{usd_string(default_prim)}"
      io.puts "{"

      mat_alloc = NameAllocator.new
      mat_paths = [] of String
      materials = root.materials || [] of Schema::Material
      unless materials.empty?
        io.puts "    def Scope \"Materials\""
        io.puts "    {"
        materials.each_with_index do |mat, m_idx|
          m_name = mat_alloc.allocate(mat.name, "Material_#{m_idx}")
          mat_path = "/#{default_prim}/Materials/#{m_name}"
          mat_paths << mat_path
          write_material(io, root, mat, m_name, mat_path, "        ")
        end
        io.puts "    }"
        io.puts
      end

      nodes = root.nodes || [] of Schema::Node
      meshes = root.meshes || [] of Schema::Mesh
      skins = root.skins || [] of Schema::Skin
      scenes = root.scenes || [] of Schema::Scene

      root_indices = if !scenes.empty?
                       s_idx = root.scene || 0
                       sc = (s_idx >= 0 && s_idx < scenes.size) ? scenes[s_idx] : scenes[0]
                       sc.nodes || [] of Int32
                     else
                       used_as_child = Set(Int32).new
                       nodes.each { |n| n.children.try(&.each { |c| used_as_child << c }) }
                       (0...nodes.size).reject { |i| used_as_child.includes?(i) }
                     end

      joint_nodes = Set(Int32).new
      skins.each do |skin|
        skin.joints.each { |j| joint_nodes << j }
        if sk = skin.skeleton
          joint_nodes << sk
        end
      end

      skin_paths = {} of Int32 => String
      mesh_count = 0
      tri_count = 0_i64
      collision_count = 0
      socket_count = 0
      skeleton_count = 0
      has_skins = !skins.empty?

      if has_skins
        skel_root_name = "SkelRoot"
        io.puts "    def SkelRoot #{usd_string(skel_root_name)}"
        io.puts "    {"
        skel_alloc = NameAllocator.new
        skins.each_with_index do |skin, sk_idx|
          sk_name = skel_alloc.allocate(skin.name, "Skeleton_#{sk_idx}")
          sk_path = "/#{default_prim}/#{skel_root_name}/#{sk_name}"
          skin_paths[sk_idx] = sk_path
          write_skeleton(io, doc, root, skin, sk_name, "        ", options.convert_coords?, scale)
          skeleton_count += 1
        end
        child_alloc = NameAllocator.new
        root_indices.each do |n_idx|
          next if n_idx < 0 || n_idx >= nodes.size
          next if joint_nodes.includes?(n_idx) && nodes[n_idx].mesh.nil?
          m_c, t_c, c_c, s_c = write_node(
            io, doc, root, nodes, meshes, mat_paths, skin_paths, joint_nodes,
            n_idx, child_alloc, "        ", options.convert_coords?, scale
          )
          mesh_count += m_c
          tri_count += t_c
          collision_count += c_c
          socket_count += s_c
        end
        io.puts "    }"
      else
        child_alloc = NameAllocator.new
        root_indices.each do |n_idx|
          next if n_idx < 0 || n_idx >= nodes.size
          m_c, t_c, c_c, s_c = write_node(
            io, doc, root, nodes, meshes, mat_paths, skin_paths, joint_nodes,
            n_idx, child_alloc, "    ", options.convert_coords?, scale
          )
          mesh_count += m_c
          tri_count += t_c
          collision_count += c_c
          socket_count += s_c
        end
      end

      # Emit standalone meshes when glTF has meshes without scene nodes
      if nodes.empty? && !meshes.empty?
        mesh_alloc = NameAllocator.new
        meshes.each_with_index do |mesh, m_idx|
          m_name = mesh_alloc.allocate(mesh.name, "Mesh_#{m_idx}")
          t_c = write_mesh_prim(io, doc, root, mesh, m_name, nil, nil, nil, mat_paths, nil, "    ", options.convert_coords?, scale)
          mesh_count += 1
          tri_count += t_c
          collision_count += 1 if UE5.collision_node_name?(m_name)
        end
      end

      io.puts "}"
      text = io.to_s
      report = UsdaReport.new(
        output: "",
        bytes: text.bytesize.to_i64,
        meshes: mesh_count,
        triangles: tri_count,
        materials: materials.size,
        skeletons: skeleton_count,
        collision_meshes: collision_count,
        sockets: socket_count
      )
      {text, report}
    end

    def self.write(doc : Document, output_path : String, options : WriteOptions = WriteOptions.new) : UsdaReport
      text, rep = render(doc, options)
      bytes = text.to_slice
      FS.atomic_write(output_path, bytes)
      UsdaReport.new(
        output: output_path,
        bytes: bytes.size.to_i64,
        meshes: rep.meshes,
        triangles: rep.triangles,
        materials: rep.materials,
        skeletons: rep.skeletons,
        collision_meshes: rep.collision_meshes,
        sockets: rep.sockets
      )
    end

    # Lightweight parser extracting UE5 metadata and counts from an exported `.usda` file.
    def self.inspect(path : String) : UsdaInspectReport
      raise IOError.new("USDA file not found: #{path}") unless File.file?(path)
      content = File.read(path)
      file_size = File.size(path).to_i64

      up_axis : String? = nil
      meters_per_unit : Float64? = nil
      mesh_names = [] of String
      material_names = [] of String
      socket_nodes = [] of String
      collision_nodes = [] of String
      uv_channels = 0
      triangles = 0_i64

      if md = content.match(/^\s*upAxis\s*=\s*"([^"]+)"/m)
        up_axis = md[1]
      end
      if md = content.match(/^\s*metersPerUnit\s*=\s*([0-9eE.+\-]+)/m)
        meters_per_unit = md[1].to_f64?
      end

      content.scan(/^\s*def\s+Mesh\s+"([^"]+)"/m) do |match|
        nm = match[1]
        mesh_names << nm
        collision_nodes << nm if UE5.collision_node_name?(nm)
      end
      content.scan(/^\s*def\s+Material\s+"([^"]+)"/m) do |match|
        material_names << match[1]
      end
      content.scan(/^\s*def\s+Xform\s+"([^"]+)"/m) do |match|
        nm = match[1]
        socket_nodes << nm if UE5.socket_node_name?(nm)
      end
      skeletons = content.scan(/^\s*def\s+Skeleton\s+"/m).size

      has_st = content.includes?("primvars:st ") || content.includes?("primvars:st=")
      has_st1 = content.includes?("primvars:st1 ") || content.includes?("primvars:st1=")
      uv_channels += 1 if has_st
      uv_channels += 1 if has_st1

      content.scan(/int\[\]\s+faceVertexCounts\s*=\s*\[([^\]]*)\]/m) do |match|
        body = match[1].strip
        next if body.empty?
        triangles += (body.count(',') + 1).to_i64
      end

      UsdaInspectReport.new(
        file: path,
        file_size: file_size,
        up_axis: up_axis,
        meters_per_unit: meters_per_unit,
        meshes: mesh_names.size,
        triangles: triangles,
        materials: material_names.size,
        skeletons: skeletons,
        uv_channels: uv_channels,
        mesh_names: mesh_names,
        material_names: material_names,
        ue5_collision_nodes: collision_nodes,
        socket_nodes: socket_nodes
      )
    end

    private def self.write_material(
      io : IO,
      root : Schema::Root,
      mat : Schema::Material,
      mat_name : String,
      mat_path : String,
      indent : String,
    ) : Nil
      pbr = mat.pbr_metallic_roughness
      bc = pbr.try(&.base_color_factor) || [1.0, 1.0, 1.0, 1.0]
      metallic = pbr.try(&.metallic_factor) || 1.0
      roughness = pbr.try(&.roughness_factor) || 1.0
      emissive = mat.emissive_factor
      alpha_mode = mat.alpha_mode || "OPAQUE"

      textures = root.textures || [] of Schema::Texture
      images = root.images || [] of Schema::Image

      resolve_tex_uri = ->(tex_ref : Schema::TextureRef?) : String? do
        return unless tex_ref
        ti = tex_ref.index
        return if ti < 0 || ti >= textures.size
        src = textures[ti].source
        return unless src && src >= 0 && src < images.size
        uri = images[src].uri
        return if uri.nil? || uri.empty? || Document.data_uri?(uri)
        uri.gsub('\\', '/')
      end

      diffuse_uri = resolve_tex_uri.call(pbr.try(&.base_color_texture))
      normal_uri = resolve_tex_uri.call(mat.normal_texture)

      io.puts "#{indent}def Material #{usd_string(mat_name)}"
      io.puts "#{indent}{"
      io.puts "#{indent}    token outputs:surface.connect = <#{mat_path}/PreviewSurface.outputs:surface>"
      io.puts "#{indent}    def Shader \"PreviewSurface\""
      io.puts "#{indent}    {"
      io.puts "#{indent}        uniform token info:id = \"UsdPreviewSurface\""
      if diffuse_uri
        io.puts "#{indent}        color3f inputs:diffuseColor.connect = <#{mat_path}/Tex_BaseColor.outputs:rgb>"
      else
        io.puts "#{indent}        color3f inputs:diffuseColor = (#{fmt_float(bc[0])}, #{fmt_float(bc[1])}, #{fmt_float(bc[2])})"
      end
      if normal_uri
        io.puts "#{indent}        normal3f inputs:normal.connect = <#{mat_path}/Tex_Normal.outputs:rgb>"
      end
      io.puts "#{indent}        float inputs:metallic = #{fmt_float(metallic)}"
      io.puts "#{indent}        float inputs:roughness = #{fmt_float(roughness)}"
      if alpha_mode == "BLEND" || alpha_mode == "MASK"
        opacity = bc.size >= 4 ? bc[3] : 1.0
        io.puts "#{indent}        float inputs:opacity = #{fmt_float(opacity)}"
        if alpha_mode == "MASK"
          io.puts "#{indent}        float inputs:opacityThreshold = #{fmt_float(mat.alpha_cutoff || 0.5)}"
        end
      end
      if em = emissive
        if em.size >= 3 && (em[0] > 0.0 || em[1] > 0.0 || em[2] > 0.0)
          io.puts "#{indent}        color3f inputs:emissiveColor = (#{fmt_float(em[0])}, #{fmt_float(em[1])}, #{fmt_float(em[2])})"
        end
      end
      io.puts "#{indent}        token outputs:surface"
      io.puts "#{indent}    }"

      if diffuse_uri || normal_uri
        io.puts "#{indent}    def Shader \"UVReader\""
        io.puts "#{indent}    {"
        io.puts "#{indent}        uniform token info:id = \"UsdPrimvarReader_float2\""
        io.puts "#{indent}        token inputs:varname = \"st\""
        io.puts "#{indent}        float2 outputs:result"
        io.puts "#{indent}    }"
      end
      if diffuse_uri
        write_uv_texture_shader(io, "Tex_BaseColor", diffuse_uri, "sRGB", mat_path, "#{indent}    ")
      end
      if normal_uri
        write_uv_texture_shader(io, "Tex_Normal", normal_uri, "raw", mat_path, "#{indent}    ")
      end
      io.puts "#{indent}}"
    end

    private def self.write_uv_texture_shader(
      io : IO,
      shader_name : String,
      uri : String,
      color_space : String,
      mat_path : String,
      indent : String,
    ) : Nil
      io.puts "#{indent}def Shader #{usd_string(shader_name)}"
      io.puts "#{indent}{"
      io.puts "#{indent}    uniform token info:id = \"UsdUVTexture\""
      io.puts "#{indent}    asset inputs:file = @#{uri.gsub('@', "")}@"
      io.puts "#{indent}    token inputs:sourceColorSpace = #{usd_string(color_space)}"
      io.puts "#{indent}    float2 inputs:st.connect = <#{mat_path}/UVReader.outputs:result>"
      io.puts "#{indent}    float3 outputs:rgb"
      io.puts "#{indent}}"
    end

    private def self.write_skeleton(
      io : IO,
      doc : Document,
      root : Schema::Root,
      skin : Schema::Skin,
      skel_name : String,
      indent : String,
      convert_coords : Bool,
      scale : Float64,
    ) : Nil
      nodes = root.nodes || [] of Schema::Node
      joint_list = skin.joints
      joint_set = joint_list.to_set

      parent_of = Hash(Int32, Int32).new
      nodes.each_with_index do |node, p_idx|
        (node.children || [] of Int32).each do |c_idx|
          parent_of[c_idx] = p_idx if joint_set.includes?(c_idx) && joint_set.includes?(p_idx)
        end
      end

      alloc = NameAllocator.new
      joint_short = {} of Int32 => String
      joint_list.each do |j_idx|
        raw_name = (j_idx >= 0 && j_idx < nodes.size) ? nodes[j_idx].name : nil
        joint_short[j_idx] = alloc.allocate(raw_name, "Joint_#{j_idx}")
      end

      joint_path_memo = {} of Int32 => String
      resolve_path = uninitialized Proc(Int32, String)
      resolve_path = ->(j_idx : Int32) : String do
        if cached = joint_path_memo[j_idx]?
          return cached
        end
        short = joint_short[j_idx]
        full = if p_idx = parent_of[j_idx]?
                 "#{resolve_path.call(p_idx)}/#{short}"
               else
                 short
               end
        joint_path_memo[j_idx] = full
        full
      end

      ibm_view = skin.inverse_bind_matrices.try { |acc_i| doc.accessor_view(acc_i) }
      joint_tokens = [] of String
      bind_mats = [] of String
      rest_mats = [] of String

      joint_list.each_with_index do |j_idx, arr_i|
        joint_tokens << usd_string(resolve_path.call(j_idx))
        local_mat = (j_idx >= 0 && j_idx < nodes.size) ? nodes[j_idx].local_matrix : Math::Mat4.identity
        bind_mat = if iv = ibm_view
                     arr_i < iv.count ? UE5.invert_mat4(iv.read_mat4(arr_i)) : Math::Mat4.identity
                   else
                     Math::Mat4.identity
                   end
        bind_mats << fmt_mat4_usd(bind_mat, convert_coords, scale)
        rest_mats << fmt_mat4_usd(local_mat, convert_coords, scale)
      end

      io.puts "#{indent}def Skeleton #{usd_string(skel_name)}"
      io.puts "#{indent}{"
      io.puts "#{indent}    uniform token[] joints = [#{joint_tokens.join(", ")}]"
      io.puts "#{indent}    uniform matrix4d[] bindTransforms = [#{bind_mats.join(", ")}]"
      io.puts "#{indent}    uniform matrix4d[] restTransforms = [#{rest_mats.join(", ")}]"
      io.puts "#{indent}}"
    end

    private def self.write_node(
      io : IO,
      doc : Document,
      root : Schema::Root,
      nodes : Array(Schema::Node),
      meshes : Array(Schema::Mesh),
      mat_paths : Array(String),
      skin_paths : Hash(Int32, String),
      joint_nodes : Set(Int32),
      node_idx : Int32,
      sibling_alloc : NameAllocator,
      indent : String,
      convert_coords : Bool,
      scale : Float64,
    ) : {Int32, Int64, Int32, Int32}
      node = nodes[node_idx]
      node_name = sibling_alloc.allocate(node.name, "Node_#{node_idx}")
      children = (node.children || [] of Int32).select do |c|
        c >= 0 && c < nodes.size && !(joint_nodes.includes?(c) && nodes[c].mesh.nil?)
      end
      mesh_idx = node.mesh
      mesh_obj : Schema::Mesh? = (mesh_idx && mesh_idx >= 0 && mesh_idx < meshes.size) ? meshes[mesh_idx] : nil
      is_socket = UE5.socket_node_name?(node.name)
      is_collision = UE5.collision_node_name?(node.name)

      mesh_count = 0
      tri_count = 0_i64
      collision_count = 0
      socket_count = 0

      if mesh_obj && children.empty?
        skel_path = node.skin.try { |si| skin_paths[si]? }
        tri_count = write_mesh_prim(
          io, doc, root, mesh_obj, node_name, node,
          skel_path, node.local_matrix, mat_paths, node.name, indent, convert_coords, scale
        )
        mesh_count = 1
        collision_count = 1 if is_collision
        return {mesh_count, tri_count, collision_count, socket_count}
      end

      io.puts "#{indent}def Xform #{usd_string(node_name)}"
      io.puts "#{indent}{"
      if is_socket
        io.puts "#{indent}    custom bool ue5:isSocket = true"
        socket_count = 1
      end
      write_xform_ops(io, node, "#{indent}    ", convert_coords, scale)

      child_alloc = NameAllocator.new
      if mesh_obj
        mesh_name = child_alloc.allocate(mesh_obj.name || node_name, "#{node_name}_Mesh")
        skel_path = node.skin.try { |si| skin_paths[si]? }
        tri_count += write_mesh_prim(
          io, doc, root, mesh_obj, mesh_name, nil,
          skel_path, node.local_matrix, mat_paths, node.name, "#{indent}    ", convert_coords, scale
        )
        mesh_count += 1
        collision_count += 1 if is_collision || UE5.collision_node_name?(mesh_name)
      end

      children.each do |c_idx|
        mc, tc, cc, sc = write_node(
          io, doc, root, nodes, meshes, mat_paths, skin_paths, joint_nodes,
          c_idx, child_alloc, "#{indent}    ", convert_coords, scale
        )
        mesh_count += mc
        tri_count += tc
        collision_count += cc
        socket_count += sc
      end

      io.puts "#{indent}}"
      {mesh_count, tri_count, collision_count, socket_count}
    end

    private def self.write_mesh_prim(
      io : IO,
      doc : Document,
      root : Schema::Root,
      mesh : Schema::Mesh,
      prim_name : String,
      xform_node : Schema::Node?,
      skel_path : String?,
      geom_bind_mat : Math::Mat4?,
      mat_paths : Array(String),
      original_name : String?,
      indent : String,
      convert_coords : Bool,
      scale : Float64,
    ) : Int64
      merged = merge_mesh_primitives(doc, mesh)
      tri_count = (merged.face_indices.size // 3).to_i64
      is_collision = UE5.collision_node_name?(original_name || prim_name)
      has_skin = !skel_path.nil? && !merged.joint_indices.nil? && !merged.joint_weights.nil?

      io.puts "#{indent}def Mesh #{usd_string(prim_name)}"
      if has_skin
        io.puts "#{indent}("
        io.puts "#{indent}    prepend apiSchemas = [\"SkelBindingAPI\"]"
        io.puts "#{indent})"
      end
      io.puts "#{indent}{"

      if is_collision
        io.puts "#{indent}    custom bool ue5:isCollision = true"
      end
      io.puts "#{indent}    uniform token subdivisionScheme = \"none\""
      if xn = xform_node
        write_xform_ops(io, xn, "#{indent}    ", convert_coords, scale)
      end

      face_counts = Array(String).new(tri_count.to_i32, "3")
      io.puts "#{indent}    int[] faceVertexCounts = [#{face_counts.join(", ")}]"
      io.puts "#{indent}    int[] faceVertexIndices = [#{merged.face_indices.join(", ")}]"

      pts_str = merged.points.map do |p|
        cp = convert_coords ? UE5.to_ue5_point(p, scale) : p
        "(#{fmt_float(cp.x)}, #{fmt_float(cp.y)}, #{fmt_float(cp.z)})"
      end
      io.puts "#{indent}    point3f[] points = [#{pts_str.join(", ")}]"

      if norms = merged.normals
        n_str = norms.map do |n|
          cn = convert_coords ? UE5.to_ue5_dir(n) : n
          "(#{fmt_float(cn.x)}, #{fmt_float(cn.y)}, #{fmt_float(cn.z)})"
        end
        io.puts "#{indent}    normal3f[] normals = [#{n_str.join(", ")}] ("
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
      end

      if uv0 = merged.uv0
        uv_str = uv0.map { |uv| "(#{fmt_float(uv.x)}, #{fmt_float(1.0 - uv.y)})" }
        io.puts "#{indent}    texCoord2f[] primvars:st = [#{uv_str.join(", ")}] ("
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
      end

      if uv1 = merged.uv1
        uv_str = uv1.map { |uv| "(#{fmt_float(uv.x)}, #{fmt_float(1.0 - uv.y)})" }
        io.puts "#{indent}    texCoord2f[] primvars:st1 = [#{uv_str.join(", ")}] ("
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
      end

      if cols = merged.colors
        c_str = cols.map { |c| "(#{fmt_float(c.x)}, #{fmt_float(c.y)}, #{fmt_float(c.z)})" }
        io.puts "#{indent}    color3f[] primvars:displayColor = [#{c_str.join(", ")}] ("
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
      end

      if opac = merged.opacities
        o_str = opac.map { |v| fmt_float(v) }
        io.puts "#{indent}    float[] primvars:displayOpacity = [#{o_str.join(", ")}] ("
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
      end

      if tans = merged.tangents
        t_str = tans.map do |t|
          ct = convert_coords ? UE5.to_ue5_dir(Math::Vec3.new(t.x, t.y, t.z)) : Math::Vec3.new(t.x, t.y, t.z)
          "(#{fmt_float(ct.x)}, #{fmt_float(ct.y)}, #{fmt_float(ct.z)}, #{fmt_float(t.w)})"
        end
        io.puts "#{indent}    float4[] primvars:tangent = [#{t_str.join(", ")}] ("
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
      end

      if has_skin && (sp = skel_path) && (j_idx = merged.joint_indices) && (j_wts = merged.joint_weights)
        io.puts "#{indent}    rel skel:skeleton = <#{sp}>"
        io.puts "#{indent}    int[] primvars:skel:jointIndices = [#{j_idx.join(", ")}] ("
        io.puts "#{indent}        elementSize = #{merged.joint_element_size}"
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
        wt_str = j_wts.map { |w| fmt_float(w) }
        io.puts "#{indent}    float[] primvars:skel:jointWeights = [#{wt_str.join(", ")}] ("
        io.puts "#{indent}        elementSize = #{merged.joint_element_size}"
        io.puts "#{indent}        interpolation = \"vertex\""
        io.puts "#{indent}    )"
        gb = geom_bind_mat || Math::Mat4.identity
        io.puts "#{indent}    matrix4d primvars:skel:geomBindTransform = #{fmt_mat4_usd(gb, convert_coords, scale)}"
      end

      if merged.subsets.size == 1
        mat_i = merged.subsets[0][0]
        if mat_i && mat_i >= 0 && mat_i < mat_paths.size
          io.puts "#{indent}    rel material:binding = <#{mat_paths[mat_i]}>"
        end
      elsif merged.subsets.size > 1
        materials = root.materials || [] of Schema::Material
        sub_alloc = NameAllocator.new
        merged.subsets.each_with_index do |(mat_i, face_ids), s_idx|
          next if face_ids.empty?
          raw_mat_name = (mat_i && mat_i >= 0 && mat_i < materials.size) ? materials[mat_i].name : nil
          sub_name = sub_alloc.allocate(raw_mat_name, "Subset_#{s_idx}")
          io.puts "#{indent}    def GeomSubset #{usd_string(sub_name)}"
          io.puts "#{indent}    {"
          io.puts "#{indent}        uniform token elementType = \"face\""
          io.puts "#{indent}        uniform token familyName = \"materialBind\""
          io.puts "#{indent}        int[] indices = [#{face_ids.join(", ")}]"
          if mat_i && mat_i >= 0 && mat_i < mat_paths.size
            io.puts "#{indent}        rel material:binding = <#{mat_paths[mat_i]}>"
          end
          io.puts "#{indent}    }"
        end
      end

      io.puts "#{indent}}"
      tri_count
    end

    private def self.merge_mesh_primitives(doc : Document, mesh : Schema::Mesh) : MergedMeshData
      points = [] of Math::Vec3
      normals = [] of Math::Vec3
      uv0 = [] of Math::Vec2
      uv1 = [] of Math::Vec2
      colors = [] of Math::Vec3
      opacities = [] of Float64
      tangents = [] of Math::Vec4
      joint_indices = [] of Int32
      joint_weights = [] of Float64
      face_indices = [] of Int32
      subsets = [] of {Int32?, Array(Int32)}

      has_normals = mesh.primitives.any?(&.attributes.has_key?("NORMAL"))
      has_uv0 = mesh.primitives.any?(&.attributes.has_key?("TEXCOORD_0"))
      has_uv1 = mesh.primitives.any?(&.attributes.has_key?("TEXCOORD_1"))
      has_color = mesh.primitives.any?(&.attributes.has_key?("COLOR_0"))
      has_alpha = false
      has_tangents = mesh.primitives.any?(&.attributes.has_key?("TANGENT"))
      has_skin = mesh.primitives.any? { |p| p.attributes.has_key?("JOINTS_0") && p.attributes.has_key?("WEIGHTS_0") }
      has_skin8 = mesh.primitives.any? { |p| p.attributes.has_key?("JOINTS_1") && p.attributes.has_key?("WEIGHTS_1") }
      joint_elem_size = has_skin8 ? 8 : 4

      if has_color
        mesh.primitives.each do |prim|
          if c_acc_i = prim.attributes["COLOR_0"]?
            if acc = doc.root.accessors.try(&.[c_acc_i]?)
              has_alpha = true if acc.type == "VEC4"
            end
          end
        end
      end

      face_cursor = 0
      mesh.primitives.each do |prim|
        next unless prim.mode.nil? || prim.mode == 4
        pos_i = prim.attributes["POSITION"]?
        next unless pos_i
        pos_view = doc.accessor_view(pos_i)
        next unless pos_view && pos_view.count > 0

        vcount = pos_view.count
        v_base = points.size

        norm_view = prim.attributes["NORMAL"]?.try { |i| doc.accessor_view(i) }
        uv0_view = prim.attributes["TEXCOORD_0"]?.try { |i| doc.accessor_view(i) }
        uv1_view = prim.attributes["TEXCOORD_1"]?.try { |i| doc.accessor_view(i) }
        col_view = prim.attributes["COLOR_0"]?.try { |i| doc.accessor_view(i) }
        col_acc = prim.attributes["COLOR_0"]?.try { |i| doc.root.accessors.try(&.[i]?) }
        tan_view = prim.attributes["TANGENT"]?.try { |i| doc.accessor_view(i) }
        j0_view = prim.attributes["JOINTS_0"]?.try { |i| doc.accessor_view(i) }
        w0_view = prim.attributes["WEIGHTS_0"]?.try { |i| doc.accessor_view(i) }
        j1_view = prim.attributes["JOINTS_1"]?.try { |i| doc.accessor_view(i) }
        w1_view = prim.attributes["WEIGHTS_1"]?.try { |i| doc.accessor_view(i) }

        vcount.times do |vi|
          points << pos_view.read_vec3(vi)
          if has_normals
            normals << ((nv = norm_view) && vi < nv.count ? nv.read_vec3(vi) : Math::Vec3.new(0.0, 1.0, 0.0))
          end
          if has_uv0
            uv0 << ((uv = uv0_view) && vi < uv.count ? uv.read_vec2(vi) : Math::Vec2.new)
          end
          if has_uv1
            uv1 << ((uv = uv1_view) && vi < uv.count ? uv.read_vec2(vi) : Math::Vec2.new)
          end
          if has_color
            if (cv = col_view) && vi < cv.count && (ca = col_acc)
              if ca.type == "VEC4"
                c4 = cv.read_vec4(vi)
                colors << Math::Vec3.new(c4.x, c4.y, c4.z)
                opacities << c4.w if has_alpha
              else
                colors << cv.read_vec3(vi)
                opacities << 1.0 if has_alpha
              end
            else
              colors << Math::Vec3.new(1.0, 1.0, 1.0)
              opacities << 1.0 if has_alpha
            end
          end
          if has_tangents
            tangents << ((tv = tan_view) && vi < tv.count ? tv.read_vec4(vi) : Math::Vec4.new(1.0, 0.0, 0.0, 1.0))
          end
          if has_skin
            if (jv = j0_view) && (wv = w0_view) && vi < jv.count && vi < wv.count
              j4 = jv.read_vec4(vi)
              w4 = wv.read_vec4(vi)
              joint_indices << j4.x.round.to_i32 << j4.y.round.to_i32 << j4.z.round.to_i32 << j4.w.round.to_i32
              joint_weights << w4.x << w4.y << w4.z << w4.w
            else
              joint_indices << 0 << 0 << 0 << 0
              joint_weights << 1.0 << 0.0 << 0.0 << 0.0
            end
            if has_skin8
              if (jv = j1_view) && (wv = w1_view) && vi < jv.count && vi < wv.count
                j4 = jv.read_vec4(vi)
                w4 = wv.read_vec4(vi)
                joint_indices << j4.x.round.to_i32 << j4.y.round.to_i32 << j4.z.round.to_i32 << j4.w.round.to_i32
                joint_weights << w4.x << w4.y << w4.z << w4.w
              else
                joint_indices << 0 << 0 << 0 << 0
                joint_weights << 0.0 << 0.0 << 0.0 << 0.0
              end
            end
          end
        end

        idx_view = prim.indices.try { |i| doc.accessor_view(i) }
        tri_cnt = idx_view ? (idx_view.count // 3) : (vcount // 3)
        prim_faces = [] of Int32
        tri_cnt.times do |ti|
          if iv = idx_view
            i0 = iv.read_index(ti * 3).to_i32
            i1 = iv.read_index(ti * 3 + 1).to_i32
            i2 = iv.read_index(ti * 3 + 2).to_i32
          else
            i0, i1, i2 = ti * 3, ti * 3 + 1, ti * 3 + 2
          end
          next if i0 >= vcount || i1 >= vcount || i2 >= vcount
          face_indices << (v_base + i0) << (v_base + i1) << (v_base + i2)
          prim_faces << face_cursor
          face_cursor += 1
        end
        subsets << {prim.material, prim_faces} unless prim_faces.empty?
      end

      MergedMeshData.new(
        points: points,
        normals: has_normals ? normals : nil,
        uv0: has_uv0 ? uv0 : nil,
        uv1: has_uv1 ? uv1 : nil,
        colors: has_color ? colors : nil,
        opacities: (has_color && has_alpha) ? opacities : nil,
        tangents: has_tangents ? tangents : nil,
        joint_indices: has_skin ? joint_indices : nil,
        joint_weights: has_skin ? joint_weights : nil,
        joint_element_size: joint_elem_size,
        face_indices: face_indices,
        subsets: subsets
      )
    end

    private def self.write_xform_ops(
      io : IO,
      node : Schema::Node,
      indent : String,
      convert_coords : Bool,
      scale : Float64,
    ) : Nil
      if mat_arr = node.matrix
        if mat_arr.size == 16
          io.puts "#{indent}matrix4d xformOp:transform = #{fmt_mat4_usd(Math::Mat4.from_array(mat_arr), convert_coords, scale)}"
          io.puts "#{indent}uniform token[] xformOpOrder = [\"xformOp:transform\"]"
          return
        end
      end

      ops = [] of String
      if tr = node.translation
        if tr.size >= 3
          v = Math::Vec3.new(tr[0], tr[1], tr[2])
          cv = convert_coords ? UE5.to_ue5_point(v, scale) : v
          io.puts "#{indent}double3 xformOp:translate = (#{fmt_float(cv.x)}, #{fmt_float(cv.y)}, #{fmt_float(cv.z)})"
          ops << "\"xformOp:translate\""
        end
      end
      if rot = node.rotation
        if rot.size >= 4
          q = Math::Quat.new(rot[0], rot[1], rot[2], rot[3])
          cq = convert_coords ? UE5.to_ue5_quat(q) : q
          # USD quatf order is (real/w, i/x, j/y, k/z)
          io.puts "#{indent}quatf xformOp:orient = (#{fmt_float(cq.w)}, #{fmt_float(cq.x)}, #{fmt_float(cq.y)}, #{fmt_float(cq.z)})"
          ops << "\"xformOp:orient\""
        end
      end
      if sc = node.scale
        if sc.size >= 3
          sv = Math::Vec3.new(sc[0], sc[1], sc[2])
          cs = convert_coords ? UE5.to_ue5_scale(sv) : sv
          io.puts "#{indent}float3 xformOp:scale = (#{fmt_float(cs.x)}, #{fmt_float(cs.y)}, #{fmt_float(cs.z)})"
          ops << "\"xformOp:scale\""
        end
      end
      unless ops.empty?
        io.puts "#{indent}uniform token[] xformOpOrder = [#{ops.join(", ")}]"
      end
    end

    private def self.fmt_mat4_usd(mat : Math::Mat4, convert_coords : Bool, scale : Float64) : String
      rows = UE5.to_usd_matrix_rows(mat, convert_coords, scale)
      r0 = "(#{fmt_float(rows[0])}, #{fmt_float(rows[1])}, #{fmt_float(rows[2])}, #{fmt_float(rows[3])})"
      r1 = "(#{fmt_float(rows[4])}, #{fmt_float(rows[5])}, #{fmt_float(rows[6])}, #{fmt_float(rows[7])})"
      r2 = "(#{fmt_float(rows[8])}, #{fmt_float(rows[9])}, #{fmt_float(rows[10])}, #{fmt_float(rows[11])})"
      r3 = "(#{fmt_float(rows[12])}, #{fmt_float(rows[13])}, #{fmt_float(rows[14])}, #{fmt_float(rows[15])})"
      "( #{r0}, #{r1}, #{r2}, #{r3} )"
    end

    private def self.fmt_float(val : Float64) : String
      return "0" unless val.finite?
      clean = val.abs < 1e-12 ? 0.0 : val.round(6)
      clean == -0.0 ? "0" : clean.to_s
    end

    private def self.usd_string(val : String) : String
      escaped = val.gsub('\\', "\\\\").gsub('"', "\\\"")
      "\"#{escaped}\""
    end
  end
end
