require "json"
require "./join/*"

module Facet
  module Transforms
    struct JoinOptions
      getter? keep_nodes : Bool
      getter? keep_largest_name : Bool
      getter preserve_prefixes : Array(String)
      getter preserve_nodes : Array(String)
      getter preserve_globs : Array(String)
      getter preserve_markers : Array(String)
      getter preserve_materials : Array(String)
      getter? merge_identical_anims : Bool

      def initialize(
        @keep_nodes : Bool = false,
        @keep_largest_name : Bool = false,
        @preserve_prefixes : Array(String) = [] of String,
        @preserve_nodes : Array(String) = [] of String,
        @preserve_globs : Array(String) = [] of String,
        @preserve_markers : Array(String) = [] of String,
        @preserve_materials : Array(String) = [] of String,
        @merge_identical_anims : Bool = false,
      )
      end
    end

    struct JoinReport
      include JSON::Serializable

      getter draw_calls_before : Int32
      getter draw_calls_after : Int32
      getter meshes_before : Int32
      getter meshes_after : Int32
      getter merged_groups : Int32
      getter animated_groups_merged : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter draco_primitives_skipped : Int32

      def initialize(
        @draw_calls_before : Int32,
        @draw_calls_after : Int32,
        @meshes_before : Int32,
        @meshes_after : Int32,
        @merged_groups : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @animated_groups_merged : Int32 = 0,
        @draco_primitives_skipped : Int32 = 0,
      )
      end
    end

    module Join
      record JoinInstance,
        scene_idx : Int32,
        node_idx : Int32,
        mesh_idx : Int32,
        prim_idx : Int32,
        prim : Schema::Primitive,
        world_mat : Math::Mat4,
        attr_sig : String

      def self.apply(doc : Document, options : JoinOptions = JoinOptions.new) : JoinReport
        root = doc.root
        before_insp = DocumentMetrics.summarize(doc)
        bytes_before = GraphRefs.document_payload_bytes(doc)
        draco_skipped = Schema::Extensions.count_draco_primitives(root)

        nodes = root.nodes
        meshes = root.meshes
        accessors = root.accessors
        views = root.buffer_views
        if nodes.nil? || meshes.nil? || accessors.nil? || views.nil? || meshes.empty?
          return JoinReport.new(
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            meshes_before: before_insp.meshes,
            meshes_after: before_insp.meshes,
            merged_groups: 0,
            bytes_before: bytes_before,
            bytes_after: bytes_before,
            draco_primitives_skipped: draco_skipped
          )
        end

        protected_nodes, marker_only_nodes, manual_protected = build_protected_nodes(root, nodes, options)
        scenes = root.scenes
        if scenes.nil? || scenes.empty?
          return JoinReport.new(
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            meshes_before: before_insp.meshes,
            meshes_after: before_insp.meshes,
            merged_groups: 0,
            bytes_before: bytes_before,
            bytes_after: bytes_before,
            draco_primitives_skipped: draco_skipped
          )
        end

        materials = root.materials || [] of Schema::Material
        preserve_mats = options.preserve_materials.reject(&.empty?)

        # Count how many times each node appears across scenes (skip nodes instanced in multiple scenes)
        node_visit_count = Array(Int32).new(nodes.size, 0)
        instances_by_group = Hash(String, Array(JoinInstance)).new
        static_prot = protected_nodes | marker_only_nodes

        scenes.each_with_index do |scene, s_idx|
          active = Set(Int32).new
          (scene.nodes || [] of Int32).each do |n_idx|
            collect_join_instances(
              doc, root, nodes, meshes, materials, accessors, views,
              static_prot, preserve_mats, s_idx, n_idx, Math::Mat4.identity,
              active, node_visit_count, instances_by_group
            )
          end
        end

        # Only keep groups with >= 2 instances and where no node was visited across multiple scenes
        groups_to_merge = [] of Array(JoinInstance)
        instances_by_group.each_value do |list|
          clean = list.select { |inst| node_visit_count[inst.node_idx] == 1 }
          groups_to_merge << clean if clean.size >= 2
        end

        node_prim_counts = Hash(Int32, Int32).new(0)
        groups_to_merge.each do |grp|
          grp.each { |inst| node_prim_counts[inst.node_idx] += 1 }
        end

        final_groups = [] of Array(JoinInstance)
        groups_to_merge.each do |grp|
          eligible = grp.select do |inst|
            node_prim_counts[inst.node_idx] == meshes[inst.mesh_idx].primitives.size
          end
          final_groups << eligible if eligible.size >= 2
        end

        joined_nodes = Set(Int32).new
        prims_by_scene = Hash(Int32, Array(Schema::Primitive)).new
        node_tris_by_scene = Hash(Int32, Hash(Int32, Int64)).new

        final_groups.each do |grp|
          merged_prim = merge_group(doc, accessors, views, grp)
          next unless merged_prim

          s_idx = grp[0].scene_idx
          prims_by_scene[s_idx] ||= [] of Schema::Primitive
          prims_by_scene[s_idx] << merged_prim
          tris_map = (node_tris_by_scene[s_idx] ||= Hash(Int32, Int64).new(0_i64))
          grp.each do |inst|
            joined_nodes << inst.node_idx
            tris_map[inst.node_idx] += primitive_tri_count(inst.prim, accessors)
          end
        end

        # Capture best node name per scene before clearing/removing source nodes
        merged_name_by_scene = Hash(Int32, String).new
        if options.keep_largest_name? && !options.keep_nodes?
          node_tris_by_scene.each do |s_idx, tris_map|
            best_name : String? = nil
            best_tris = -1_i64
            tris_map.each do |n_idx, tris|
              if (nm = nodes[n_idx].name) && !nm.empty? && tris > best_tris
                best_tris = tris
                best_name = nm
              end
            end
            if bn = best_name
              merged_name_by_scene[s_idx] = bn
            end
          end
        end

        # Clear mesh reference on static joined nodes, and attach one merged node per scene
        joined_nodes.each do |n_idx|
          nodes[n_idx].mesh = nil
        end

        static_groups_merged = prims_by_scene.values.sum(&.size)
        prims_by_scene.each do |s_idx, prims|
          node_name = merged_name_by_scene[s_idx]? || "FacetJoinedNode_#{s_idx}"
          mesh_name = merged_name_by_scene[s_idx]?.try { |n| "#{n}_Mesh" } || "FacetJoinedMesh"
          new_mesh = Schema::Mesh.new(name: mesh_name, primitives: prims)
          meshes << new_mesh
          mesh_idx = meshes.size - 1

          new_node = Schema::Node.new(name: node_name, mesh: mesh_idx)
          nodes << new_node
          node_idx = nodes.size - 1

          sc = scenes[s_idx]
          sc_nodes = sc.nodes ||= [] of Int32
          sc_nodes << node_idx
        end

        anim_groups_merged = 0
        if options.merge_identical_anims?
          anim_groups_merged = merge_identical_animated_groups(
            doc, root, scenes, nodes, meshes, materials, accessors, views,
            manual_protected, marker_only_nodes, preserve_mats, joined_nodes
          )
        end

        if static_groups_merged == 0 && anim_groups_merged == 0
          return JoinReport.new(
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            meshes_before: before_insp.meshes,
            meshes_after: before_insp.meshes,
            merged_groups: 0,
            bytes_before: bytes_before,
            bytes_after: bytes_before,
            animated_groups_merged: 0,
            draco_primitives_skipped: draco_skipped
          )
        end

        unless options.keep_nodes?
          remove_empty_joined_leaves(nodes, scenes, joined_nodes, manual_protected | marker_only_nodes)
        end

        Prune.apply(
          doc,
          preserve_materials: options.preserve_materials,
          preserve_nodes: options.preserve_nodes + options.preserve_globs
        )

        after_insp = DocumentMetrics.summarize(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        JoinReport.new(
          draw_calls_before: before_insp.draw_calls,
          draw_calls_after: after_insp.draw_calls,
          meshes_before: before_insp.meshes,
          meshes_after: after_insp.meshes,
          merged_groups: static_groups_merged + anim_groups_merged,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          animated_groups_merged: anim_groups_merged,
          draco_primitives_skipped: draco_skipped
        )
      end
    end
  end
end
