require "json"

module Facet
  module Transforms
    struct SimplifyOptions
      getter ratio : Float64
      getter error : Float64
      getter? lock_border : Bool
      getter? vcache : Bool
      getter? weld : Bool
      getter? preserve_attributes : Bool
      getter skip_materials : Array(String)
      getter protect_prefixes : Array(String)

      def initialize(
        @ratio : Float64 = 0.5,
        @error : Float64 = 0.01,
        @lock_border : Bool = false,
        @vcache : Bool = true,
        @weld : Bool = true,
        @preserve_attributes : Bool = true,
        @skip_materials : Array(String) = [] of String,
        @protect_prefixes : Array(String) = [] of String,
      )
      end
    end

    struct SimplifyReport
      include JSON::Serializable

      getter primitives_processed : Int32
      getter primitives_simplified : Int32
      getter triangles_before : Int64
      getter triangles_after : Int64
      getter vertices_before : Int64
      getter vertices_after : Int64
      getter max_error : Float64
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter draco_primitives_skipped : Int32
      getter primitives_protected : Int32 = 0

      def initialize(
        @primitives_processed : Int32,
        @primitives_simplified : Int32,
        @triangles_before : Int64,
        @triangles_after : Int64,
        @vertices_before : Int64,
        @vertices_after : Int64,
        @max_error : Float64,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @draco_primitives_skipped : Int32 = 0,
        @primitives_protected : Int32 = 0,
      )
      end
    end

    module Simplify
      def self.apply(doc : Document, options : SimplifyOptions = SimplifyOptions.new) : SimplifyReport
        if options.ratio <= 0.0 || options.ratio > 1.0 || !options.ratio.finite?
          raise ValidationError.new("Simplify ratio must be in (0.0, 1.0] (got #{options.ratio})")
        end
        if options.error < 0.0 || !options.error.finite?
          raise ValidationError.new("Simplify error must be >= 0.0 (got #{options.error})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)
        before_insp = DocumentMetrics.summarize(doc)

        if options.weld?
          Weld.apply(doc)
        end

        meshes = root.meshes
        accessors = root.accessors
        views = root.buffer_views
        if meshes.nil? || accessors.nil? || views.nil? || meshes.empty?
          return SimplifyReport.new(
            0, 0,
            before_insp.triangles, before_insp.triangles,
            before_insp.vertices, before_insp.vertices,
            0.0, bytes_before, bytes_before
          )
        end

        primitives_processed = 0
        primitives_simplified = 0
        primitives_protected = 0
        draco_skipped = 0
        max_error = 0.0
        mutated = false

        skip_mat_indices = resolve_skip_material_indices(root, options.skip_materials)
        protected_meshes = resolve_protected_meshes(root, meshes, options.protect_prefixes)

        meshes.each_with_index do |mesh, m_idx|
          mesh_protected = protected_meshes.includes?(m_idx)
          mesh.primitives.each do |prim|
            if mesh_protected
              primitives_protected += 1
              next
            end
            if (mat_idx = prim.material) && skip_mat_indices.includes?(mat_idx)
              primitives_protected += 1
              next
            end
            if Schema::Extensions.draco_primitive?(prim)
              draco_skipped += 1
              next
            end
            next if Schema::Extensions.gaussian_splat_primitive?(prim)
            next unless prim.mode.nil? || prim.mode == 4
            next if (targets = prim.targets) && !targets.empty?

            pos_idx = prim.attributes["POSITION"]?
            next unless pos_idx && pos_idx >= 0 && pos_idx < accessors.size
            pos_acc = accessors[pos_idx]
            next unless pos_acc.type == "VEC3" && pos_acc.component_type == AccessorView::FLOAT && pos_acc.count > 0
            next if pos_acc.sparse

            vcount = pos_acc.count
            pos_view = doc.accessor_view(pos_idx)
            next unless pos_view

            # Read indices (or generate 0...vcount for unindexed primitives)
            raw_indices = if idx_id = prim.indices
                            idx_view = doc.accessor_view(idx_id)
                            next unless idx_view
                            Slice(UInt32).new(idx_view.count) { |i| idx_view.read_index(i) }
                          else
                            Slice(UInt32).new(vcount, &.to_u32)
                          end

            icount = raw_indices.size
            next if icount < 3
            next if raw_indices.any? { |idx| idx >= vcount.to_u32 }

            attr_names = prim.attributes.keys.sort!
            attrs_ok = attr_names.all? do |name|
              a_id = prim.attributes[name]
              next false if a_id < 0 || a_id >= accessors.size
              acc = accessors[a_id]
              next false if acc.sparse || acc.count != vcount
              bv = acc.buffer_view
              !bv.nil? && bv >= 0 && bv < views.size && !doc.buffer_view_bytes(bv).nil?
            end
            next unless attrs_ok

            primitives_processed += 1

            pos_floats = Slice(Float32).new(vcount * 3)
            vcount.times do |v|
              p = pos_view.read_vec3(v)
              pos_floats[v * 3] = p.x.to_f32
              pos_floats[v * 3 + 1] = p.y.to_f32
              pos_floats[v * 3 + 2] = p.z.to_f32
            end

            active_idx = raw_indices
            if options.ratio < 1.0
              target_icount = ::Math.max(3, ((icount * options.ratio).to_i // 3) * 3)
              if target_icount < icount
                dst_idx = Slice(UInt32).new(icount)
                res_err = 0.0_f32
                flags = options.lock_border? ? LibMeshopt::SIMPLIFY_LOCK_BORDER : 0_u32
                attr_packed = options.preserve_attributes? ? pack_simplify_attributes(doc, accessors, prim, vcount) : nil
                new_icount = if attr_packed
                               attr_floats, attr_weights, attr_count = attr_packed
                               LibMeshopt.meshopt_simplifyWithAttributes(
                                 dst_idx.to_unsafe,
                                 raw_indices.to_unsafe,
                                 icount.to_u64,
                                 pos_floats.to_unsafe,
                                 vcount.to_u64,
                                 12_u64,
                                 attr_floats.to_unsafe,
                                 (attr_count * 4).to_u64,
                                 attr_weights.to_unsafe,
                                 attr_count.to_u64,
                                 Pointer(UInt8).null,
                                 target_icount.to_u64,
                                 options.error.to_f32,
                                 flags,
                                 pointerof(res_err)
                               ).to_i32
                             else
                               LibMeshopt.meshopt_simplify(
                                 dst_idx.to_unsafe,
                                 raw_indices.to_unsafe,
                                 icount.to_u64,
                                 pos_floats.to_unsafe,
                                 vcount.to_u64,
                                 12_u64,
                                 target_icount.to_u64,
                                 options.error.to_f32,
                                 flags,
                                 pointerof(res_err)
                               ).to_i32
                             end

                if new_icount >= 3 && new_icount < icount
                  active_idx = dst_idx[0, new_icount]
                  primitives_simplified += 1
                  err_f64 = res_err.to_f64
                  max_error = err_f64 if err_f64.finite? && err_f64 > max_error
                end
              end
            end

            active_icount = active_idx.size
            if options.vcache?
              vcache_idx = Slice(UInt32).new(active_icount)
              LibMeshopt.meshopt_optimizeVertexCache(
                vcache_idx.to_unsafe,
                active_idx.to_unsafe,
                active_icount.to_u64,
                vcount.to_u64
              )

              overdraw_idx = Slice(UInt32).new(active_icount)
              LibMeshopt.meshopt_optimizeOverdraw(
                overdraw_idx.to_unsafe,
                vcache_idx.to_unsafe,
                active_icount.to_u64,
                pos_floats.to_unsafe,
                vcount.to_u64,
                12_u64,
                1.05_f32
              )
              active_idx = overdraw_idx
            end

            remap = Slice(UInt32).new(vcount)
            unique_verts = LibMeshopt.meshopt_optimizeVertexFetchRemap(
              remap.to_unsafe,
              active_idx.to_unsafe,
              active_icount.to_u64,
              vcount.to_u64
            ).to_i32
            next if unique_verts <= 0 || unique_verts > vcount

            # Remap all attributes into new tightly-packed buffers
            attr_names.each do |attr_name|
              acc_id = prim.attributes[attr_name]
              acc = accessors[acc_id]
              bv_idx = acc.buffer_view || raise ParseError.new("Missing bufferView for accessor #{acc_id}")
              bv = views[bv_idx]
              src_bytes = doc.buffer_view_bytes(bv_idx) || raise ParseError.new("Missing bufferView bytes for bufferView #{bv_idx}")

              comp_size = AccessorView.component_byte_size(acc.component_type)
              comp_count = AccessorView.type_component_count(acc.type)
              elem_size = comp_size * comp_count
              stride = bv.byte_stride || elem_size
              src_off = acc.byte_offset || 0

              src_packed = if stride == elem_size
                             src_bytes[src_off, vcount * elem_size]
                           else
                             tmp = Bytes.new(vcount * elem_size)
                             vcount.times do |i|
                               src_bytes[src_off + i * stride, elem_size].copy_to(tmp[i * elem_size, elem_size])
                             end
                             tmp
                           end

              dst_packed = Bytes.new(unique_verts * elem_size)
              LibMeshopt.meshopt_remapVertexBuffer(
                dst_packed.to_unsafe.as(Void*),
                src_packed.to_unsafe.as(Void*),
                vcount.to_u64,
                elem_size.to_u64,
                remap.to_unsafe
              )

              new_min : Array(Float64)? = nil
              new_max : Array(Float64)? = nil
              if attr_name == "POSITION" || (!acc.min.nil? && !acc.max.nil?)
                # glTF 2.0 spec §3.7.2.1: accessor min/max store raw unnormalized component values even when normalized=true
                new_min, new_max = AccessorView.compute_min_max(dst_packed, unique_verts, acc.component_type, comp_count, false)
              end

              buf_idx = doc.buffers.size
              doc.buffers << dst_packed.as(Bytes?)
              views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: dst_packed.size, target: AccessorView::ARRAY_BUFFER)
              accessors << Schema::Accessor.new(
                buffer_view: views.size - 1,
                byte_offset: 0,
                component_type: acc.component_type,
                normalized: acc.normalized,
                count: unique_verts,
                type: acc.type,
                min: new_min,
                max: new_max,
                name: acc.name,
                extensions: acc.extensions,
                extras: acc.extras
              )
              prim.attributes[attr_name] = accessors.size - 1
            end

            remapped_idx = Slice(UInt32).new(active_icount)
            LibMeshopt.meshopt_remapIndexBuffer(
              remapped_idx.to_unsafe,
              active_idx.to_unsafe,
              active_icount.to_u64,
              remap.to_unsafe
            )

            idx_comp_type = unique_verts <= 65534 ? AccessorView::UNSIGNED_SHORT : AccessorView::UNSIGNED_INT
            idx_elem_size = idx_comp_type == AccessorView::UNSIGNED_SHORT ? 2 : 4
            idx_bytes = Bytes.new(active_icount * idx_elem_size)

            if idx_comp_type == AccessorView::UNSIGNED_SHORT
              active_icount.times do |i|
                IO::ByteFormat::LittleEndian.encode(remapped_idx[i].to_u16, idx_bytes[i * 2, 2])
              end
            else
              active_icount.times do |i|
                IO::ByteFormat::LittleEndian.encode(remapped_idx[i], idx_bytes[i * 4, 4])
              end
            end

            idx_buf = doc.buffers.size
            doc.buffers << idx_bytes.as(Bytes?)
            views << Schema::BufferView.new(buffer: idx_buf, byte_offset: 0, byte_length: idx_bytes.size, target: AccessorView::ELEMENT_ARRAY_BUFFER)
            accessors << Schema::Accessor.new(
              buffer_view: views.size - 1,
              byte_offset: 0,
              component_type: idx_comp_type,
              count: active_icount,
              type: "SCALAR"
            )
            prim.indices = accessors.size - 1
            mutated = true
          end
        end

        if mutated
          Prune.apply(doc)
        end
        after_insp = DocumentMetrics.summarize(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        SimplifyReport.new(
          primitives_processed: primitives_processed,
          primitives_simplified: primitives_simplified,
          triangles_before: before_insp.triangles,
          triangles_after: after_insp.triangles,
          vertices_before: before_insp.vertices,
          vertices_after: after_insp.vertices,
          max_error: max_error.round(6),
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          draco_primitives_skipped: draco_skipped,
          primitives_protected: primitives_protected
        )
      end

      private def self.pack_simplify_attributes(
        doc : Document,
        accessors : Array(Schema::Accessor),
        prim : Schema::Primitive,
        vcount : Int32,
      ) : {Slice(Float32), Slice(Float32), Int32}?
        # meshoptimizer kMaxAttributes = 32 floats per vertex
        max_attr_floats = 32
        sources = [] of {AccessorView, Int32, Float32}
        total_comps = 0

        if n_idx = prim.attributes["NORMAL"]?
          if n_idx >= 0 && n_idx < accessors.size && accessors[n_idx].type == "VEC3"
            if nv = doc.accessor_view(n_idx)
              sources << {nv, 3, 0.5_f32}
              total_comps += 3
            end
          end
        end

        texcoord_keys = prim.attributes.keys
          .select(&.starts_with?("TEXCOORD_"))
          .sort_by! { |k| k[9..].to_i? || Int32::MAX }
        texcoord_keys.each do |uv_key|
          break if total_comps + 2 > max_attr_floats
          uv_idx = prim.attributes[uv_key]
          if uv_idx >= 0 && uv_idx < accessors.size && accessors[uv_idx].type == "VEC2"
            if uvv = doc.accessor_view(uv_idx)
              sources << {uvv, 2, 0.5_f32}
              total_comps += 2
            end
          end
        end

        if col_idx = prim.attributes["COLOR_0"]?
          if col_idx >= 0 && col_idx < accessors.size
            ctype = accessors[col_idx].type
            if ctype == "VEC3" || ctype == "VEC4"
              col_comps = ctype == "VEC4" ? 4 : 3
              if total_comps + col_comps <= max_attr_floats
                if cv = doc.accessor_view(col_idx)
                  sources << {cv, col_comps, 0.25_f32}
                  total_comps += col_comps
                end
              end
            end
          end
        end

        return if sources.empty?

        attr_count = sources.sum(&.[1])
        weights = Slice(Float32).new(attr_count)
        w_off = 0
        sources.each do |_, comps, w|
          comps.times do
            weights[w_off] = w
            w_off += 1
          end
        end

        floats = Slice(Float32).new(vcount * attr_count)
        vcount.times do |v|
          base = v * attr_count
          sources.each do |view, comps, _|
            case comps
            when 2
              vec = view.read_vec2(v)
              floats[base] = vec.x.to_f32
              floats[base + 1] = vec.y.to_f32
            when 3
              vec = view.read_vec3(v)
              floats[base] = vec.x.to_f32
              floats[base + 1] = vec.y.to_f32
              floats[base + 2] = vec.z.to_f32
            when 4
              vec = view.read_vec4(v)
              floats[base] = vec.x.to_f32
              floats[base + 1] = vec.y.to_f32
              floats[base + 2] = vec.z.to_f32
              floats[base + 3] = vec.w.to_f32
            end
            base += comps
          end
        end

        {floats, weights, attr_count}
      end

      private def self.resolve_skip_material_indices(root : Schema::Root, globs : Array(String)) : Set(Int32)
        result = Set(Int32).new
        patterns = globs.reject(&.empty?)
        return result if patterns.empty?

        (root.materials || [] of Schema::Material).each_with_index do |mat, idx|
          name = mat.name || ""
          if patterns.any? { |pat| pat == "*" || Glob.match?(pat, name) }
            result << idx
          end
        end
        result
      end

      private def self.resolve_protected_meshes(
        root : Schema::Root,
        meshes : Array(Schema::Mesh),
        prefixes : Array(String),
      ) : Set(Int32)
        result = Set(Int32).new
        clean_prefixes = prefixes.reject(&.empty?)
        return result if clean_prefixes.empty?

        meshes.each_with_index do |mesh, m_idx|
          if (m_name = mesh.name) && clean_prefixes.any? { |pref| m_name.starts_with?(pref) }
            result << m_idx
          end
        end

        nodes = root.nodes
        return result if nodes.nil? || nodes.empty?

        protected_nodes = Set(Int32).new
        nodes.each_with_index do |node, n_idx|
          if (n_name = node.name) && clean_prefixes.any? { |pref| n_name.starts_with?(pref) }
            mark_node_subtree(nodes, n_idx, protected_nodes)
          end
        end

        return result if protected_nodes.empty?

        unprotected_mesh_refs = Set(Int32).new
        nodes.each_with_index do |node, n_idx|
          next if protected_nodes.includes?(n_idx)
          if m_idx = node.mesh
            unprotected_mesh_refs << m_idx
          end
        end

        cloned_map = Hash(Int32, Int32).new
        protected_nodes.each do |n_idx|
          node = nodes[n_idx]
          m_idx = node.mesh
          next unless m_idx && m_idx >= 0 && m_idx < meshes.size

          if unprotected_mesh_refs.includes?(m_idx) && !result.includes?(m_idx)
            new_m_idx = cloned_map[m_idx]?
            unless new_m_idx
              cloned_mesh = Schema::Mesh.from_json(meshes[m_idx].to_json)
              new_m_idx = meshes.size
              meshes << cloned_mesh
              cloned_map[m_idx] = new_m_idx
            end
            node.mesh = new_m_idx
            result << new_m_idx
          else
            result << m_idx
          end
        end

        result
      end

      private def self.mark_node_subtree(nodes : Array(Schema::Node), nid : Int32, out_set : Set(Int32)) : Nil
        return if nid < 0 || nid >= nodes.size || out_set.includes?(nid)
        out_set << nid
        if children = nodes[nid].children
          children.each { |child| mark_node_subtree(nodes, child, out_set) }
        end
      end
    end
  end
end
