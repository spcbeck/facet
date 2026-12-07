require "json"

module Facet
  module Inspector
    struct MeshSummary
      include JSON::Serializable

      getter index : Int32
      getter name : String?
      getter primitives : Int32
      getter triangles : Int64
      getter vertices : Int64

      def initialize(
        @index : Int32,
        @name : String?,
        @primitives : Int32,
        @triangles : Int64,
        @vertices : Int64,
      )
      end
    end

    struct ImageSummary
      include JSON::Serializable

      getter index : Int32
      getter name : String?
      getter mime_type : String
      getter width : Int32?
      getter height : Int32?
      getter byte_size : Int64
      getter estimated_vram_bytes : Int64?
      getter power_of_two : Bool?
      getter storage : String

      def initialize(
        @index : Int32,
        @name : String?,
        @mime_type : String,
        @width : Int32?,
        @height : Int32?,
        @byte_size : Int64,
        @estimated_vram_bytes : Int64?,
        @power_of_two : Bool?,
        @storage : String,
      )
      end
    end

    struct ByteBreakdown
      include JSON::Serializable

      getter file_size : Int64
      getter json_bytes : Int64
      getter buffer_bytes : Int64
      getter image_bytes : Int64
      getter geometry_bytes : Int64
      getter total_estimated_vram_bytes : Int64

      def initialize(
        @file_size : Int64,
        @json_bytes : Int64,
        @buffer_bytes : Int64,
        @image_bytes : Int64,
        @geometry_bytes : Int64,
        @total_estimated_vram_bytes : Int64,
      )
      end
    end

    struct AnimationSummary
      include JSON::Serializable

      getter index : Int32
      getter name : String?
      getter channels : Int32
      getter samplers : Int32
      getter duration_s : Float64
      getter? cyclic : Bool
      getter target_nodes : Array(String)

      def initialize(
        @index : Int32,
        @name : String?,
        @channels : Int32,
        @samplers : Int32,
        @duration_s : Float64,
        @cyclic : Bool,
        @target_nodes : Array(String),
      )
      end
    end

    struct AnimationOverlap
      include JSON::Serializable

      getter clips : Array(String)
      getter nodes : Array(String)
      getter channel_count : Int32

      def initialize(
        @clips : Array(String),
        @nodes : Array(String),
        @channel_count : Int32,
      )
      end
    end

    struct Report
      include JSON::Serializable

      getter file : String?
      getter format : String
      getter file_size : Int64
      getter gltf_version : String
      getter generator : String?
      getter copyright : String?
      getter extensions_used : Array(String)
      getter extensions_required : Array(String)
      getter scenes : Int32
      getter nodes : Int32
      getter meshes : Int32
      getter primitives : Int32
      getter draw_calls : Int32
      getter triangles : Int64
      getter vertices : Int64
      getter materials : Int32
      getter textures : Int32
      getter images : Int32
      getter animations : Int32
      getter skins : Int32
      getter cameras : Int32
      getter bounds_min : Array(Float64)?
      getter bounds_max : Array(Float64)?
      getter dimensions : Array(Float64)?
      getter mesh_summaries : Array(MeshSummary)
      getter image_summaries : Array(ImageSummary)
      getter animation_summaries : Array(AnimationSummary)
      getter animation_overlaps : Array(AnimationOverlap)
      getter node_names : Array(String)
      getter material_names : Array(String)
      getter byte_breakdown : ByteBreakdown
      getter mesh_metrics : MeshAnalyzer::MeshMetrics?

      def initialize(
        @file : String?,
        @format : String,
        @file_size : Int64,
        @gltf_version : String,
        @generator : String?,
        @copyright : String?,
        @extensions_used : Array(String),
        @extensions_required : Array(String),
        @scenes : Int32,
        @nodes : Int32,
        @meshes : Int32,
        @primitives : Int32,
        @draw_calls : Int32,
        @triangles : Int64,
        @vertices : Int64,
        @materials : Int32,
        @textures : Int32,
        @images : Int32,
        @animations : Int32,
        @skins : Int32,
        @cameras : Int32,
        @bounds_min : Array(Float64)?,
        @bounds_max : Array(Float64)?,
        @dimensions : Array(Float64)?,
        @mesh_summaries : Array(MeshSummary),
        @image_summaries : Array(ImageSummary),
        @animation_summaries : Array(AnimationSummary),
        @animation_overlaps : Array(AnimationOverlap),
        @node_names : Array(String),
        @material_names : Array(String),
        @byte_breakdown : ByteBreakdown,
        @mesh_metrics : MeshAnalyzer::MeshMetrics? = nil,
      )
      end
    end

    def self.inspect(doc : Document, mesh_metrics : Bool = false) : Report
      root = doc.root

      mesh_summaries = [] of MeshSummary
      mesh_aabbs = [] of Math::AABB
      total_primitives = 0
      total_triangles = 0_i64
      total_vertices = 0_i64

      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, idx|
        m_prims = mesh.primitives.size
        m_tris = 0_i64
        m_verts = 0_i64
        m_aabb = Math::AABB.empty

        mesh.primitives.each do |prim|
          m_tris += primitive_triangles(doc, prim)
          m_verts += primitive_vertices(doc, prim)
          m_aabb = m_aabb.expand(primitive_aabb(doc, prim))
        end

        total_primitives += m_prims
        total_triangles += m_tris
        total_vertices += m_verts
        mesh_aabbs << m_aabb
        mesh_summaries << MeshSummary.new(idx, mesh.name, m_prims, m_tris, m_verts)
      end

      instanced_draw_calls, world_aabb = compute_scene_metrics(root, mesh_aabbs)
      draw_calls = instanced_draw_calls > 0 ? instanced_draw_calls : total_primitives

      # Fallback AABB from defined meshes if scene hierarchy didn't yield bounds
      if world_aabb.empty?
        mesh_aabbs.each { |box| world_aabb = world_aabb.expand(box) }
      end

      bounds_min = world_aabb.empty? ? nil : world_aabb.min.to_a
      bounds_max = world_aabb.empty? ? nil : world_aabb.max.to_a
      dimensions = world_aabb.empty? ? nil : world_aabb.size.to_a

      image_summaries = [] of ImageSummary
      embedded_image_bytes = 0_i64
      total_image_bytes = 0_i64
      total_vram = 0_i64

      (root.images || [] of Schema::Image).each_with_index do |img, idx|
        storage = image_storage(img)
        info = doc.image_info(idx)
        if info
          total_image_bytes += info.byte_size
          embedded_image_bytes += info.byte_size if storage == "embedded"
          if vram = info.estimated_vram_bytes
            total_vram += vram
          end
          image_summaries << ImageSummary.new(
            index: idx,
            name: img.name,
            mime_type: info.mime_type,
            width: info.width,
            height: info.height,
            byte_size: info.byte_size,
            estimated_vram_bytes: info.estimated_vram_bytes,
            power_of_two: info.power_of_two?,
            storage: storage
          )
        else
          image_summaries << ImageSummary.new(
            index: idx,
            name: img.name,
            mime_type: img.mime_type || "application/octet-stream",
            width: nil,
            height: nil,
            byte_size: 0_i64,
            estimated_vram_bytes: nil,
            power_of_two: nil,
            storage: storage
          )
        end
      end

      buffer_bytes = 0_i64
      doc.buffers.each do |buf|
        buffer_bytes += buf.size.to_i64 if buf
      end
      geometry_bytes = ::Math.max(0_i64, buffer_bytes - embedded_image_bytes)

      breakdown = ByteBreakdown.new(
        file_size: doc.file_size,
        json_bytes: doc.json_byte_length,
        buffer_bytes: buffer_bytes,
        image_bytes: total_image_bytes,
        geometry_bytes: geometry_bytes,
        total_estimated_vram_bytes: total_vram
      )

      node_names = (root.nodes || [] of Schema::Node).compact_map(&.name)
      material_names = (root.materials || [] of Schema::Material).compact_map(&.name)
      animation_summaries = summarize_animations(doc)
      animation_overlaps = detect_animation_overlaps(root)

      Report.new(
        file: doc.source_path,
        format: doc.format.to_s,
        file_size: doc.file_size,
        gltf_version: root.asset.version,
        generator: root.asset.generator,
        copyright: root.asset.copyright,
        extensions_used: root.extensions_used || [] of String,
        extensions_required: root.extensions_required || [] of String,
        scenes: (root.scenes || [] of Schema::Scene).size,
        nodes: (root.nodes || [] of Schema::Node).size,
        meshes: (root.meshes || [] of Schema::Mesh).size,
        primitives: total_primitives,
        draw_calls: draw_calls,
        triangles: total_triangles,
        vertices: total_vertices,
        materials: (root.materials || [] of Schema::Material).size,
        textures: (root.textures || [] of Schema::Texture).size,
        images: (root.images || [] of Schema::Image).size,
        animations: (root.animations || [] of Schema::Animation).size,
        skins: (root.skins || [] of Schema::Skin).size,
        cameras: (root.cameras || [] of Schema::Camera).size,
        bounds_min: bounds_min,
        bounds_max: bounds_max,
        dimensions: dimensions,
        mesh_summaries: mesh_summaries,
        image_summaries: image_summaries,
        animation_summaries: animation_summaries,
        animation_overlaps: animation_overlaps,
        node_names: node_names,
        material_names: material_names,
        byte_breakdown: breakdown,
        mesh_metrics: mesh_metrics ? MeshAnalyzer.analyze(doc) : nil
      )
    end

    # Fast header-only GLB inspector for animations, overlaps, counts, and metadata.
    # Reads only the GLB JSON chunk plus seeked first/last float keyframes of animation outputs
    # without loading images or vertex buffers into RAM (falls back cleanly for .gltf or compressed streams).
    def self.inspect_animations_fast(path : String) : Report
      unless File.exists?(path)
        raise IOError.new("File not found: #{path}")
      end
      if File.directory?(path)
        raise IOError.new("Path is a directory: #{path}")
      end

      file_size = File.size(path).to_i64
      root : Schema::Root? = nil
      json_len = 0_i64
      bin_data_offset : Int64? = nil
      bin_len = 0_i64

      File.open(path, "rb") do |file|
        hdr = Bytes.new(12)
        unless file.read_fully?(hdr)
          return inspect(Document.load(path, strict: true))
        end

        magic = IO::ByteFormat::LittleEndian.decode(UInt32, hdr[0, 4])
        unless magic == GLB::MAGIC
          return inspect(Document.load(path, strict: true))
        end

        version = IO::ByteFormat::LittleEndian.decode(UInt32, hdr[4, 4])
        raise ParseError.new("Unsupported GLB version: #{version} (expected 2)") unless version == GLB::VERSION

        total_length = IO::ByteFormat::LittleEndian.decode(UInt32, hdr[8, 4])
        raise ParseError.new("Invalid GLB length: #{total_length} (< 12)") if total_length < 12_u32
        if total_length.to_i64 > file_size
          raise ParseError.new("Truncated GLB: header declares #{total_length} bytes, only #{file_size} available")
        end

        chunk_hdr = Bytes.new(8)
        raise ParseError.new("Invalid GLB: missing JSON chunk") unless file.read_fully?(chunk_hdr)
        j_len = IO::ByteFormat::LittleEndian.decode(UInt32, chunk_hdr[0, 4])
        j_type = IO::ByteFormat::LittleEndian.decode(UInt32, chunk_hdr[4, 4])
        raise ParseError.new("Invalid GLB: first chunk must be JSON") unless j_type == GLB::CHUNK_JSON
        raise ParseError.new("Truncated GLB JSON chunk") if file.pos + j_len.to_i64 > file_size

        json_bytes = Bytes.new(j_len)
        raise ParseError.new("Truncated GLB JSON chunk") unless file.read_fully?(json_bytes)
        json_len = j_len.to_i64
        root = begin
          Schema::Root.from_json(String.new(json_bytes).rstrip('\0'))
        rescue ex : JSON::Error
          raise ParseError.new("Invalid glTF JSON: #{ex.message}")
        end

        if file.pos + 8 <= total_length.to_i64
          if file.read_fully?(chunk_hdr)
            c_len = IO::ByteFormat::LittleEndian.decode(UInt32, chunk_hdr[0, 4])
            c_type = IO::ByteFormat::LittleEndian.decode(UInt32, chunk_hdr[4, 4])
            if c_type == GLB::CHUNK_BIN
              raise ParseError.new("Truncated GLB BIN chunk") if file.pos + c_len.to_i64 > file_size
              bin_data_offset = file.pos
              bin_len = c_len.to_i64
            end
          end
        end

        r = root.not_nil!
        fast_anims = summarize_animations_fast(r, file, bin_data_offset, bin_len)
        unless fast_anims
          return inspect(Document.load(path, strict: true))
        end

        mesh_summaries = [] of MeshSummary
        mesh_aabbs = [] of Math::AABB
        total_primitives = 0
        total_triangles = 0_i64
        total_vertices = 0_i64

        (r.meshes || [] of Schema::Mesh).each_with_index do |mesh, idx|
          m_prims = mesh.primitives.size
          m_tris = 0_i64
          m_verts = 0_i64
          m_aabb = Math::AABB.empty

          mesh.primitives.each do |prim|
            m_tris += primitive_triangles_root(r, prim)
            m_verts += primitive_vertices_root(r, prim)
            m_aabb = m_aabb.expand(primitive_aabb_minmax_only(r, prim))
          end

          total_primitives += m_prims
          total_triangles += m_tris
          total_vertices += m_verts
          mesh_aabbs << m_aabb
          mesh_summaries << MeshSummary.new(idx, mesh.name, m_prims, m_tris, m_verts)
        end

        instanced_draw_calls, world_aabb = compute_scene_metrics(r, mesh_aabbs)
        draw_calls = instanced_draw_calls > 0 ? instanced_draw_calls : total_primitives
        if world_aabb.empty?
          mesh_aabbs.each { |box| world_aabb = world_aabb.expand(box) }
        end

        image_summaries = (r.images || [] of Schema::Image).map_with_index do |img, idx|
          ImageSummary.new(
            index: idx,
            name: img.name,
            mime_type: img.mime_type || "application/octet-stream",
            width: nil,
            height: nil,
            byte_size: 0_i64,
            estimated_vram_bytes: nil,
            power_of_two: nil,
            storage: image_storage(img)
          )
        end

        return Report.new(
          file: path,
          format: "glb",
          file_size: file_size,
          gltf_version: r.asset.version,
          generator: r.asset.generator,
          copyright: r.asset.copyright,
          extensions_used: r.extensions_used || [] of String,
          extensions_required: r.extensions_required || [] of String,
          scenes: (r.scenes || [] of Schema::Scene).size,
          nodes: (r.nodes || [] of Schema::Node).size,
          meshes: (r.meshes || [] of Schema::Mesh).size,
          primitives: total_primitives,
          draw_calls: draw_calls,
          triangles: total_triangles,
          vertices: total_vertices,
          materials: (r.materials || [] of Schema::Material).size,
          textures: (r.textures || [] of Schema::Texture).size,
          images: (r.images || [] of Schema::Image).size,
          animations: (r.animations || [] of Schema::Animation).size,
          skins: (r.skins || [] of Schema::Skin).size,
          cameras: (r.cameras || [] of Schema::Camera).size,
          bounds_min: world_aabb.empty? ? nil : world_aabb.min.to_a,
          bounds_max: world_aabb.empty? ? nil : world_aabb.max.to_a,
          dimensions: world_aabb.empty? ? nil : world_aabb.size.to_a,
          mesh_summaries: mesh_summaries,
          image_summaries: image_summaries,
          animation_summaries: fast_anims,
          animation_overlaps: detect_animation_overlaps(r),
          node_names: (r.nodes || [] of Schema::Node).compact_map(&.name),
          material_names: (r.materials || [] of Schema::Material).compact_map(&.name),
          byte_breakdown: ByteBreakdown.new(
            file_size: file_size,
            json_bytes: json_len,
            buffer_bytes: bin_len,
            image_bytes: 0_i64,
            geometry_bytes: 0_i64,
            total_estimated_vram_bytes: 0_i64
          )
        )
      end
    end

    private def self.image_storage(img : Schema::Image) : String
      if !img.buffer_view.nil?
        "embedded"
      elsif uri = img.uri
        Document.data_uri?(uri) ? "data_uri" : "external"
      else
        "unknown"
      end
    end

    private def self.primitive_triangles(doc : Document, prim : Schema::Primitive) : Int64
      primitive_triangles_root(doc.root, prim)
    end

    private def self.primitive_triangles_root(root : Schema::Root, prim : Schema::Primitive) : Int64
      mode = prim.mode || 4
      count = if idx_acc = prim.indices
                accessor_count_root(root, idx_acc)
              elsif pos_acc = prim.attributes["POSITION"]?
                accessor_count_root(root, pos_acc)
              else
                0_i64
              end

      case mode
      when 4 # TRIANGLES
        count // 3
      when 5, 6 # TRIANGLE_STRIP, TRIANGLE_FAN
        count >= 3 ? (count - 2) : 0_i64
      else
        0_i64
      end
    end

    private def self.primitive_vertices(doc : Document, prim : Schema::Primitive) : Int64
      primitive_vertices_root(doc.root, prim)
    end

    private def self.primitive_vertices_root(root : Schema::Root, prim : Schema::Primitive) : Int64
      if pos_acc = prim.attributes["POSITION"]?
        accessor_count_root(root, pos_acc)
      elsif first_acc = prim.attributes.values.first?
        accessor_count_root(root, first_acc)
      else
        0_i64
      end
    end

    private def self.accessor_count_root(root : Schema::Root, index : Int32) : Int64
      accessors = root.accessors
      return 0_i64 unless accessors
      return 0_i64 if index < 0 || index >= accessors.size
      accessors[index].count.to_i64
    end

    private def self.primitive_aabb_minmax_only(root : Schema::Root, prim : Schema::Primitive) : Math::AABB
      pos_idx = prim.attributes["POSITION"]?
      return Math::AABB.empty unless pos_idx
      accessors = root.accessors
      return Math::AABB.empty unless accessors
      return Math::AABB.empty if pos_idx < 0 || pos_idx >= accessors.size

      acc = accessors[pos_idx]
      if (min_arr = acc.min) && (max_arr = acc.max) && min_arr.size >= 3 && max_arr.size >= 3
        scale = if acc.normalized == true
                  case acc.component_type
                  when AccessorView::UNSIGNED_BYTE  then 1.0 / 255.0
                  when AccessorView::BYTE           then 1.0 / 127.0
                  when AccessorView::UNSIGNED_SHORT then 1.0 / 65535.0
                  when AccessorView::SHORT          then 1.0 / 32767.0
                  else                                   1.0
                  end
                else
                  1.0
                end
        return Math::AABB.new(
          Math::Vec3.new(
            scale == 1.0 ? min_arr[0] : ::Math.max(min_arr[0] * scale, -1.0),
            scale == 1.0 ? min_arr[1] : ::Math.max(min_arr[1] * scale, -1.0),
            scale == 1.0 ? min_arr[2] : ::Math.max(min_arr[2] * scale, -1.0)
          ),
          Math::Vec3.new(
            scale == 1.0 ? max_arr[0] : ::Math.max(max_arr[0] * scale, -1.0),
            scale == 1.0 ? max_arr[1] : ::Math.max(max_arr[1] * scale, -1.0),
            scale == 1.0 ? max_arr[2] : ::Math.max(max_arr[2] * scale, -1.0)
          )
        )
      end
      Math::AABB.empty
    end

    private def self.primitive_aabb(doc : Document, prim : Schema::Primitive) : Math::AABB
      box = primitive_aabb_minmax_only(doc.root, prim)
      return box unless box.empty?

      pos_idx = prim.attributes["POSITION"]?
      return Math::AABB.empty unless pos_idx
      accessors = doc.root.accessors
      return Math::AABB.empty unless accessors
      acc = accessors[pos_idx]
      return Math::AABB.empty unless acc.type == "VEC3"
      view = doc.accessor_view(pos_idx)
      return Math::AABB.empty unless view
      view.compute_aabb
    rescue ParseError
      Math::AABB.empty
    end

    private def self.compute_scene_metrics(
      root : Schema::Root,
      mesh_aabbs : Array(Math::AABB),
    ) : {Int32, Math::AABB}
      nodes = root.nodes
      scenes = root.scenes
      meshes = root.meshes
      return {0, Math::AABB.empty} unless nodes && meshes

      root_indices = if scenes && !scenes.empty?
                       scene_idx = root.scene || 0
                       if scene_idx >= 0 && scene_idx < scenes.size
                         scenes[scene_idx].nodes || [] of Int32
                       else
                         scenes[0].nodes || [] of Int32
                       end
                     else
                       # Fallback: traverse nodes that are not children of any other node
                       is_child = Set(Int32).new
                       nodes.each do |node|
                         node.children.try(&.each { |child| is_child << child })
                       end
                       (0...nodes.size).reject { |i| is_child.includes?(i) }
                     end

      draw_calls = 0
      world_aabb = Math::AABB.empty
      active_stack = Set(Int32).new

      root_indices.each do |node_idx|
        dc, box = traverse_node(nodes, meshes, mesh_aabbs, node_idx, Math::Mat4.identity, active_stack)
        draw_calls += dc
        world_aabb = world_aabb.expand(box)
      end

      {draw_calls, world_aabb}
    end

    private def self.traverse_node(
      nodes : Array(Schema::Node),
      meshes : Array(Schema::Mesh),
      mesh_aabbs : Array(Math::AABB),
      node_idx : Int32,
      parent_mat : Math::Mat4,
      active_stack : Set(Int32),
    ) : {Int32, Math::AABB}
      return {0, Math::AABB.empty} if node_idx < 0 || node_idx >= nodes.size
      return {0, Math::AABB.empty} if active_stack.includes?(node_idx)

      active_stack << node_idx
      node = nodes[node_idx]
      world_mat = parent_mat * node_local_matrix(node)

      draw_calls = 0
      aabb = Math::AABB.empty

      if mesh_idx = node.mesh
        if mesh_idx >= 0 && mesh_idx < meshes.size
          draw_calls += meshes[mesh_idx].primitives.size
          if mesh_idx < mesh_aabbs.size && !mesh_aabbs[mesh_idx].empty?
            aabb = aabb.expand(mesh_aabbs[mesh_idx].transform(world_mat))
          end
        end
      end

      if children = node.children
        children.each do |child_idx|
          c_dc, c_box = traverse_node(nodes, meshes, mesh_aabbs, child_idx, world_mat, active_stack)
          draw_calls += c_dc
          aabb = aabb.expand(c_box)
        end
      end

      active_stack.delete(node_idx)
      {draw_calls, aabb}
    end

    private def self.node_local_matrix(node : Schema::Node) : Math::Mat4
      if mat = node.matrix
        if mat.size == 16
          return Math::Mat4.from_array(mat)
        end
      end

      t = if tr = node.translation
            tr.size >= 3 ? Math::Vec3.new(tr[0], tr[1], tr[2]) : Math::Vec3.new
          else
            Math::Vec3.new
          end
      r = if rot = node.rotation
            rot.size >= 4 ? Math::Quat.new(rot[0], rot[1], rot[2], rot[3]) : Math::Quat.identity
          else
            Math::Quat.identity
          end
      s = if sc = node.scale
            sc.size >= 3 ? Math::Vec3.new(sc[0], sc[1], sc[2]) : Math::Vec3.new(1.0, 1.0, 1.0)
          else
            Math::Vec3.new(1.0, 1.0, 1.0)
          end

      Math::Mat4.from_trs(t, r, s)
    end

    private def self.summarize_animations(doc : Document) : Array(AnimationSummary)
      root = doc.root
      anims = root.animations
      return [] of AnimationSummary if anims.nil? || anims.empty?

      nodes = root.nodes || [] of Schema::Node
      accessors = root.accessors || [] of Schema::Accessor
      summaries = [] of AnimationSummary

      anims.each_with_index do |anim, a_idx|
        max_t = 0.0
        anim.samplers.each do |smp|
          next if smp.input < 0 || smp.input >= accessors.size
          acc = accessors[smp.input]
          if (mx = acc.max) && !mx.empty?
            max_t = ::Math.max(max_t, mx[0])
          else
            begin
              if view = doc.accessor_view(smp.input)
                view.count.times do |i|
                  t = view.read_scalar(i)
                  max_t = t if t.finite? && t > max_t
                end
              end
            rescue ParseError
            end
          end
        end

        target_nodes = Set(String).new
        is_cyclic = !anim.channels.empty?

        anim.channels.each do |channel|
          if nid = channel.target.node
            if nid >= 0 && nid < nodes.size
              target_nodes << (nodes[nid].name || "node_#{nid}")
            end
          end

          next unless is_cyclic
          if channel.sampler < 0 || channel.sampler >= anim.samplers.size
            is_cyclic = false
            next
          end

          smp = anim.samplers[channel.sampler]
          unless channel_cyclic?(doc, smp, channel.target.path)
            is_cyclic = false
          end
        end

        summaries << AnimationSummary.new(
          index: a_idx,
          name: anim.name,
          channels: anim.channels.size,
          samplers: anim.samplers.size,
          duration_s: max_t.round(4),
          cyclic: is_cyclic,
          target_nodes: target_nodes.to_a.sort!
        )
      end

      summaries
    end

    private def self.channel_cyclic?(doc : Document, smp : Schema::AnimationSampler, path : String) : Bool
      accessors = doc.root.accessors
      return false unless accessors
      return false if smp.output < 0 || smp.output >= accessors.size

      out_acc = accessors[smp.output]
      out_view = doc.accessor_view(smp.output)
      return false unless out_view

      cnt = out_view.count
      return false if cnt == 0
      return true if cnt == 1

      interp = smp.interpolation || "LINEAR"
      if path == "weights"
        in_count = (smp.input >= 0 && smp.input < accessors.size) ? accessors[smp.input].count : 0
        return true if in_count <= 1
        stride = cnt // in_count
        return false if stride <= 0
        first_base = (interp == "CUBICSPLINE" && in_count >= 2 && cnt >= stride * 6) ? stride : 0
        last_base = (interp == "CUBICSPLINE" && in_count >= 2 && cnt >= stride * 6) ? (cnt - stride * 2) : (cnt - stride)
        sum_sq = 0.0
        stride.times do |k|
          d = out_view.read_scalar(first_base + k) - out_view.read_scalar(last_base + k)
          sum_sq += d * d
        end
        return ::Math.sqrt(sum_sq) < 1e-3
      end

      first_idx = (interp == "CUBICSPLINE" && cnt >= 6) ? 1 : 0
      last_idx = (interp == "CUBICSPLINE" && cnt >= 6) ? (cnt - 2) : (cnt - 1)

      case out_acc.type
      when "SCALAR"
        (out_view.read_scalar(first_idx) - out_view.read_scalar(last_idx)).abs < 1e-3
      when "VEC2"
        a = out_view.read_vec2(first_idx)
        b = out_view.read_vec2(last_idx)
        (a - b).x ** 2 + (a - b).y ** 2 < 1e-6
      when "VEC3"
        a = out_view.read_vec3(first_idx)
        b = out_view.read_vec3(last_idx)
        (a - b).length < 1e-3
      when "VEC4"
        a = out_view.read_vec4(first_idx)
        b = out_view.read_vec4(last_idx)
        d_pos = ::Math.sqrt((a.x - b.x) ** 2 + (a.y - b.y) ** 2 + (a.z - b.z) ** 2 + (a.w - b.w) ** 2)
        if path == "rotation"
          d_neg = ::Math.sqrt((a.x + b.x) ** 2 + (a.y + b.y) ** 2 + (a.z + b.z) ** 2 + (a.w + b.w) ** 2)
          ::Math.min(d_pos, d_neg) < 1e-3
        else
          d_pos < 1e-3
        end
      else
        true
      end
    rescue ParseError
      false
    end

    private def self.detect_animation_overlaps(root : Schema::Root) : Array(AnimationOverlap)
      anims = root.animations
      return [] of AnimationOverlap unless anims && anims.size >= 2

      nodes = root.nodes || [] of Schema::Node
      clip_entries = anims.map_with_index do |anim, idx|
        cname = anim.name || "anim_#{idx}"
        targets = Set({Int32, String}).new
        anim.channels.each do |channel|
          if nid = channel.target.node
            targets << {nid, channel.target.path}
          end
        end
        {cname, targets}
      end

      overlaps = [] of AnimationOverlap
      clip_entries.size.times do |i|
        c1, t1 = clip_entries[i]
        next if t1.empty?
        ((i + 1)...clip_entries.size).each do |j|
          c2, t2 = clip_entries[j]
          next if t2.empty?
          inter = t1 & t2
          next if inter.empty?

          node_names = Set(String).new
          inter.each do |nid, _path|
            if nid >= 0 && nid < nodes.size
              node_names << (nodes[nid].name || "node_#{nid}")
            else
              node_names << "node_#{nid}"
            end
          end

          overlaps << AnimationOverlap.new(
            clips: [c1, c2].sort!,
            nodes: node_names.to_a.sort!,
            channel_count: inter.size
          )
        end
      end

      overlaps
    end

    private def self.summarize_animations_fast(
      root : Schema::Root,
      file : File,
      bin_offset : Int64?,
      bin_len : Int64,
    ) : Array(AnimationSummary)?
      anims = root.animations
      return [] of AnimationSummary if anims.nil? || anims.empty?
      return nil unless bin_offset

      nodes = root.nodes || [] of Schema::Node
      accessors = root.accessors || [] of Schema::Accessor
      views = root.buffer_views || [] of Schema::BufferView
      summaries = [] of AnimationSummary

      anims.each_with_index do |anim, a_idx|
        max_t = 0.0
        anim.samplers.each do |smp|
          return nil if smp.input < 0 || smp.input >= accessors.size
          acc = accessors[smp.input]
          if (mx = acc.max) && !mx.empty?
            max_t = ::Math.max(max_t, mx[0])
          else
            # Read last float timestamp directly if needed, else fall back
            return nil unless acc.sparse.nil? && acc.component_type == AccessorView::FLOAT && acc.type == "SCALAR"
            if acc.count > 0
              bv_idx = acc.buffer_view
              return nil unless bv_idx && bv_idx >= 0 && bv_idx < views.size
              bv = views[bv_idx]
              return nil unless bv.buffer == 0 && bv.extensions.try(&.has_key?("EXT_meshopt_compression")) != true
              stride = bv.byte_stride || 4
              pos = bin_offset + (bv.byte_offset || 0).to_i64 + (acc.byte_offset || 0).to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64
              return nil if pos < bin_offset || pos + 4 > bin_offset + bin_len
              file.seek(pos)
              raw = Bytes.new(4)
              return nil unless file.read_fully?(raw)
              t = IO::ByteFormat::LittleEndian.decode(Float32, raw).to_f64
              max_t = t if t.finite? && t > max_t
            end
          end
        end

        target_nodes = Set(String).new
        is_cyclic = !anim.channels.empty?

        anim.channels.each do |channel|
          if nid = channel.target.node
            if nid >= 0 && nid < nodes.size
              target_nodes << (nodes[nid].name || "node_#{nid}")
            end
          end

          next unless is_cyclic
          if channel.sampler < 0 || channel.sampler >= anim.samplers.size
            is_cyclic = false
            next
          end

          smp = anim.samplers[channel.sampler]
          cyclic_res = channel_cyclic_fast(file, bin_offset, bin_len, views, accessors, smp, channel.target.path)
          return nil if cyclic_res.nil?
          is_cyclic = false unless cyclic_res
        end

        summaries << AnimationSummary.new(
          index: a_idx,
          name: anim.name,
          channels: anim.channels.size,
          samplers: anim.samplers.size,
          duration_s: max_t.round(4),
          cyclic: is_cyclic,
          target_nodes: target_nodes.to_a.sort!
        )
      end

      summaries
    end

    # Returns true/false if evaluated from raw seeked GLB BIN, or nil to trigger full Document fallback.
    private def self.channel_cyclic_fast(
      file : File,
      bin_offset : Int64,
      bin_len : Int64,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      smp : Schema::AnimationSampler,
      path : String,
    ) : Bool?
      return false if smp.output < 0 || smp.output >= accessors.size
      return nil if path == "weights"

      acc = accessors[smp.output]
      return nil unless acc.sparse.nil? && acc.component_type == AccessorView::FLOAT
      cnt = acc.count
      return false if cnt == 0
      return true if cnt == 1

      bv_idx = acc.buffer_view
      return false unless bv_idx && bv_idx >= 0 && bv_idx < views.size
      bv = views[bv_idx]
      return nil unless bv.buffer == 0 && bv.extensions.try(&.has_key?("EXT_meshopt_compression")) != true

      comp_count = case acc.type
                   when "SCALAR" then 1
                   when "VEC2"   then 2
                   when "VEC3"   then 3
                   when "VEC4"   then 4
                   else               return true
                   end
      elem_size = comp_count * 4
      stride = bv.byte_stride || elem_size
      base_off = bin_offset + (bv.byte_offset || 0).to_i64 + (acc.byte_offset || 0).to_i64

      interp = smp.interpolation || "LINEAR"
      first_idx = (interp == "CUBICSPLINE" && cnt >= 6) ? 1 : 0
      last_idx = (interp == "CUBICSPLINE" && cnt >= 6) ? (cnt - 2) : (cnt - 1)

      first_pos = base_off + first_idx.to_i64 * stride.to_i64
      last_pos = base_off + last_idx.to_i64 * stride.to_i64
      return false if first_pos < bin_offset || last_pos < bin_offset
      return false if first_pos + elem_size > bin_offset + bin_len || last_pos + elem_size > bin_offset + bin_len

      a_buf = Bytes.new(elem_size)
      b_buf = Bytes.new(elem_size)
      file.seek(first_pos)
      return nil unless file.read_fully?(a_buf)
      file.seek(last_pos)
      return nil unless file.read_fully?(b_buf)

      d_pos_sq = 0.0
      d_neg_sq = 0.0
      comp_count.times do |c|
        va = IO::ByteFormat::LittleEndian.decode(Float32, a_buf[c * 4, 4]).to_f64
        vb = IO::ByteFormat::LittleEndian.decode(Float32, b_buf[c * 4, 4]).to_f64
        return false unless va.finite? && vb.finite?
        d_pos_sq += (va - vb) ** 2
        d_neg_sq += (va + vb) ** 2
      end

      if comp_count == 4 && path == "rotation"
        ::Math.min(::Math.sqrt(d_pos_sq), ::Math.sqrt(d_neg_sq)) < 1e-3
      else
        ::Math.sqrt(d_pos_sq) < 1e-3
      end
    end
  end
end
