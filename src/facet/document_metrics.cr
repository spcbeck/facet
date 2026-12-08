module Facet
  module DocumentMetrics
    struct Summary
      getter meshes : Int32
      getter primitives : Int32
      getter draw_calls : Int32
      getter triangles : Int64
      getter vertices : Int64
      getter world_aabb : Math::AABB

      def initialize(
        @meshes : Int32,
        @primitives : Int32,
        @draw_calls : Int32,
        @triangles : Int64,
        @vertices : Int64,
        @world_aabb : Math::AABB,
      )
      end

      def bounds_min : Array(Float64)?
        @world_aabb.empty? ? nil : @world_aabb.min.to_a
      end

      def bounds_max : Array(Float64)?
        @world_aabb.empty? ? nil : @world_aabb.max.to_a
      end
    end

    def self.summarize(doc : Document, compute_bounds : Bool = false) : Summary
      root = doc.root
      meshes = root.meshes || [] of Schema::Mesh

      mesh_aabbs = compute_bounds ? Array(Math::AABB).new(meshes.size) : [] of Math::AABB
      total_primitives = 0
      total_triangles = 0_i64
      total_vertices = 0_i64

      meshes.each do |mesh|
        total_primitives += mesh.primitives.size
        m_aabb = Math::AABB.empty
        mesh.primitives.each do |prim|
          total_triangles += primitive_triangles(doc, prim)
          total_vertices += primitive_vertices(doc, prim)
          m_aabb = m_aabb.expand(primitive_aabb(doc, prim)) if compute_bounds
        end
        mesh_aabbs << m_aabb if compute_bounds
      end

      instanced_draw_calls, world_aabb = compute_scene_metrics(root, mesh_aabbs)
      draw_calls = instanced_draw_calls > 0 ? instanced_draw_calls : total_primitives

      if compute_bounds && world_aabb.empty?
        mesh_aabbs.each { |box| world_aabb = world_aabb.expand(box) }
      end

      Summary.new(
        meshes: meshes.size,
        primitives: total_primitives,
        draw_calls: draw_calls,
        triangles: total_triangles,
        vertices: total_vertices,
        world_aabb: world_aabb
      )
    end

    def self.geometry_bytes(doc : Document) : Int64
      buffer_bytes = 0_i64
      doc.buffers.each do |buf|
        buffer_bytes += buf.size.to_i64 if buf
      end

      embedded_image_bytes = 0_i64
      (doc.root.images || [] of Schema::Image).each do |img|
        if bv_idx = img.buffer_view
          embedded_image_bytes += doc.buffer_view_bytes(bv_idx).try(&.size.to_i64) || 0_i64
        end
      end

      ::Math.max(0_i64, buffer_bytes - embedded_image_bytes)
    end

    def self.primitive_triangles(doc : Document, prim : Schema::Primitive) : Int64
      primitive_triangles_root(doc.root, prim)
    end

    def self.primitive_triangles_root(root : Schema::Root, prim : Schema::Primitive) : Int64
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

    def self.primitive_vertices(doc : Document, prim : Schema::Primitive) : Int64
      primitive_vertices_root(doc.root, prim)
    end

    def self.primitive_vertices_root(root : Schema::Root, prim : Schema::Primitive) : Int64
      if pos_acc = prim.attributes["POSITION"]?
        accessor_count_root(root, pos_acc)
      elsif first_acc = prim.attributes.values.first?
        accessor_count_root(root, first_acc)
      else
        0_i64
      end
    end

    def self.primitive_aabb_minmax_only(root : Schema::Root, prim : Schema::Primitive) : Math::AABB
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

    def self.primitive_aabb(doc : Document, prim : Schema::Primitive) : Math::AABB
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

    def self.compute_scene_metrics(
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

    private def self.accessor_count_root(root : Schema::Root, index : Int32) : Int64
      accessors = root.accessors
      return 0_i64 unless accessors
      return 0_i64 if index < 0 || index >= accessors.size
      accessors[index].count.to_i64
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
      world_mat = parent_mat * node.local_matrix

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
  end
end
