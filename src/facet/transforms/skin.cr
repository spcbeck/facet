require "json"

module Facet
  module Transforms
    struct SkinOptions
      getter max_influences : Int32
      getter weight_threshold : Float64
      getter? prune_unused_joints : Bool
      getter? validate_ibm : Bool

      def initialize(
        @max_influences : Int32 = 4,
        @weight_threshold : Float64 = 1e-4,
        @prune_unused_joints : Bool = true,
        @validate_ibm : Bool = true,
      )
      end
    end

    struct SkinReport
      include JSON::Serializable

      getter skins_processed : Int32
      getter joints_before : Int32
      getter joints_after : Int32
      getter joints_pruned : Int32
      getter weights_clamped : Int64
      getter vertices_renormalized : Int64
      getter ibms_repaired : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @skins_processed : Int32,
        @joints_before : Int32,
        @joints_after : Int32,
        @joints_pruned : Int32,
        @weights_clamped : Int64,
        @vertices_renormalized : Int64,
        @ibms_repaired : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Skin
      private class PrimSkinData
        property prim : Schema::Primitive
        property skin_idx : Int32
        property joints : Array(StaticArray(Int32, 4))
        property weights : Array(StaticArray(Float64, 4))
        property mutated_weights : Bool

        def initialize(
          @prim : Schema::Primitive,
          @skin_idx : Int32,
          @joints : Array(StaticArray(Int32, 4)),
          @weights : Array(StaticArray(Float64, 4)),
          @mutated_weights : Bool,
        )
        end
      end

      def self.apply(doc : Document, options : SkinOptions = SkinOptions.new) : SkinReport
        if options.max_influences < 1 || options.max_influences > 4
          raise ValidationError.new("--max-influences must be in 1..4 (got #{options.max_influences})")
        end
        if options.weight_threshold < 0.0 || !options.weight_threshold.finite?
          raise ValidationError.new("--weight-threshold must be >= 0.0 (got #{options.weight_threshold})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)
        skins = root.skins || [] of Schema::Skin
        meshes = root.meshes || [] of Schema::Mesh
        nodes = root.nodes || [] of Schema::Node

        joints_before = skins.sum(&.joints.size)
        if skins.empty? || meshes.empty?
          return SkinReport.new(skins.size, joints_before, joints_before, 0, 0_i64, 0_i64, 0, bytes_before, bytes_before)
        end

        mesh_to_skins = Hash(Int32, Set(Int32)).new { |h, k| h[k] = Set(Int32).new }
        nodes.each do |node|
          if (mi = node.mesh) && (si = node.skin)
            mesh_to_skins[mi] << si if mi >= 0 && mi < meshes.size && si >= 0 && si < skins.size
          end
        end

        used_slots = Array(Set(Int32)).new(skins.size) { Set(Int32).new }
        prim_records = [] of PrimSkinData
        weights_clamped = 0_i64
        vertices_renormalized = 0_i64

        meshes.each_with_index do |mesh, m_idx|
          skin_ids = mesh_to_skins[m_idx]?
          next unless skin_ids && skin_ids.size == 1
          s_idx = skin_ids.first
          max_joint_id = ::Math.max(0, skins[s_idx].joints.size - 1)

          mesh.primitives.each do |prim|
            j_acc = prim.attributes["JOINTS_0"]?
            w_acc = prim.attributes["WEIGHTS_0"]?
            next unless j_acc && w_acc
            jv = doc.accessor_view(j_acc)
            wv = doc.accessor_view(w_acc)
            next unless jv && wv && jv.count > 0 && jv.count == wv.count

            cnt = jv.count
            j_list = Array(StaticArray(Int32, 4)).new(cnt)
            w_list = Array(StaticArray(Float64, 4)).new(cnt)
            prim_mutated = false

            cnt.times do |vi|
              jv4 = jv.read_vec4(vi)
              wv4 = wv.read_vec4(vi)

              raw_j = StaticArray[
                jv4.x.round.to_i32.clamp(0, max_joint_id),
                jv4.y.round.to_i32.clamp(0, max_joint_id),
                jv4.z.round.to_i32.clamp(0, max_joint_id),
                jv4.w.round.to_i32.clamp(0, max_joint_id),
              ]
              raw_w = StaticArray[
                wv4.x.finite? ? ::Math.max(0.0, wv4.x) : 0.0,
                wv4.y.finite? ? ::Math.max(0.0, wv4.y) : 0.0,
                wv4.z.finite? ? ::Math.max(0.0, wv4.z) : 0.0,
                wv4.w.finite? ? ::Math.max(0.0, wv4.w) : 0.0,
              ]

              # Zero weights below threshold and sort indices by weight desc
              pairs = StaticArray({Int32, Float64}, 4).new { |k|
                wk = raw_w[k] >= options.weight_threshold ? raw_w[k] : 0.0
                if wk == 0.0 && raw_w[k] > 0.0
                  weights_clamped += 1_i64
                  prim_mutated = true
                end
                {raw_j[k], wk}
              }

              # Insertion sort 4 items descending by weight
              order = StaticArray[0, 1, 2, 3]
              1.upto(3) do |a|
                key_idx = order[a]
                key_w = pairs[key_idx][1]
                b = a - 1
                while b >= 0 && pairs[order[b]][1] < key_w
                  order[b + 1] = order[b]
                  b -= 1
                end
                order[b + 1] = key_idx
              end

              out_j = StaticArray(Int32, 4).new(0)
              out_w = StaticArray(Float64, 4).new(0.0)
              sum_w = 0.0

              4.times do |rank|
                orig_slot = order[rank]
                j_id, w_val = pairs[orig_slot]
                if rank < options.max_influences && w_val > 0.0
                  out_j[rank] = j_id
                  out_w[rank] = w_val
                  sum_w += w_val
                elsif w_val > 0.0
                  weights_clamped += 1_i64
                  prim_mutated = true
                end
              end

              if sum_w <= 1e-9
                out_j[0] = 0
                out_w[0] = 1.0
                vertices_renormalized += 1_i64
                prim_mutated = true
              elsif (sum_w - 1.0).abs > 1e-4
                inv = 1.0 / sum_w
                4.times { |k| out_w[k] *= inv }
                vertices_renormalized += 1_i64
                prim_mutated = true
              end

              4.times do |k|
                if out_w[k] > 0.0
                  used_slots[s_idx] << out_j[k]
                else
                  out_j[k] = 0
                end
              end

              j_list << out_j
              w_list << out_w
            end

            prim_records << PrimSkinData.new(prim, s_idx, j_list, w_list, prim_mutated)
          end
        end

        buffers = doc.buffers.dup
        root_buffers = root.buffers ||= [] of Schema::Buffer
        views = root.buffer_views ||= [] of Schema::BufferView
        accessors = root.accessors ||= [] of Schema::Accessor

        joint_remaps = Array(Hash(Int32, Int32)).new(skins.size) { Hash(Int32, Int32).new }
        joints_pruned = 0
        ibms_repaired = 0
        mutated_any = false

        skins.each_with_index do |skin, s_idx|
          old_joints = skin.joints
          kept_slots = if options.prune_unused_joints? && !used_slots[s_idx].empty?
                         (0...old_joints.size).select { |slot| used_slots[s_idx].includes?(slot) }
                       else
                         (0...old_joints.size).to_a
                       end
          kept_slots = [0] if kept_slots.empty? && !old_joints.empty?

          remap = joint_remaps[s_idx]
          kept_slots.each_with_index { |old_slot, new_slot| remap[old_slot] = new_slot }

          if kept_slots.size != old_joints.size
            joints_pruned += (old_joints.size - kept_slots.size)
            skin.joints = kept_slots.map { |slot| old_joints[slot] }
            mutated_any = true
          end

          # Read/compact or validate/repair inverseBindMatrices
          ibm_view = skin.inverse_bind_matrices.try { |acc| doc.accessor_view(acc) }
          needs_ibm_write = (kept_slots.size != old_joints.size)
          repaired_this = false

          if options.validate_ibm?
            if ibm_view.nil? || ibm_view.count < old_joints.size
              repaired_this = true
              needs_ibm_write = true
            end
          end

          if needs_ibm_write && !skin.joints.empty?
            ibm_bytes = Bytes.new(skin.joints.size * 64)
            skin.joints.size.times do |new_k|
              old_k = kept_slots[new_k]
              mat = if (iv = ibm_view) && old_k < iv.count
                      m = iv.read_mat4(old_k)
                      all_fin = (0...16).all? { |c| m[c].finite? }
                      unless all_fin
                        repaired_this = true
                        Math::Mat4.identity
                      else
                        m
                      end
                    else
                      repaired_this = true
                      Math::Mat4.identity
                    end
              16.times do |c|
                IO::ByteFormat::LittleEndian.encode(mat[c].to_f32, ibm_bytes[new_k * 64 + c * 4, 4])
              end
            end
            ibms_repaired += 1 if repaired_this
            skin.inverse_bind_matrices = append_acc!(buffers, root_buffers, views, accessors, ibm_bytes, 5126, skin.joints.size, "MAT4", nil)
            mutated_any = true
          elsif options.validate_ibm? && (iv = ibm_view)
            # Check for non-finite values inside untouched IBM matrices
            has_bad = false
            skin.joints.size.times do |k|
              m = iv.read_mat4(k)
              unless (0...16).all? { |c| m[c].finite? }
                has_bad = true
                break
              end
            end
            if has_bad && !skin.joints.empty?
              ibm_bytes = Bytes.new(skin.joints.size * 64)
              skin.joints.size.times do |k|
                m = k < iv.count ? iv.read_mat4(k) : Math::Mat4.identity
                unless (0...16).all? { |c| m[c].finite? }
                  m = Math::Mat4.identity
                end
                16.times do |c|
                  IO::ByteFormat::LittleEndian.encode(m[c].to_f32, ibm_bytes[k * 64 + c * 4, 4])
                end
              end
              skin.inverse_bind_matrices = append_acc!(buffers, root_buffers, views, accessors, ibm_bytes, 5126, skin.joints.size, "MAT4", nil)
              ibms_repaired += 1
              mutated_any = true
            end
          end
        end

        prim_records.each do |rec|
          remap = joint_remaps[rec.skin_idx]
          remap_changed = remap.any? { |k, v| k != v }
          next unless rec.mutated_weights || remap_changed

          cnt = rec.joints.size
          j_bytes = Bytes.new(cnt * 8)
          w_bytes = Bytes.new(cnt * 16)

          cnt.times do |vi|
            4.times do |c|
              new_j = (remap[rec.joints[vi][c]]? || 0).to_u16
              IO::ByteFormat::LittleEndian.encode(new_j, j_bytes[vi * 8 + c * 2, 2])
              IO::ByteFormat::LittleEndian.encode(rec.weights[vi][c].to_f32, w_bytes[vi * 16 + c * 4, 4])
            end
          end

          rec.prim.attributes["JOINTS_0"] = append_acc!(buffers, root_buffers, views, accessors, j_bytes, 5123, cnt, "VEC4", 34962)
          rec.prim.attributes["WEIGHTS_0"] = append_acc!(buffers, root_buffers, views, accessors, w_bytes, 5126, cnt, "VEC4", 34962)
          mutated_any = true
        end

        if mutated_any
          doc.buffers = buffers
          Prune.apply(doc)
        end

        joints_after = (root.skins || [] of Schema::Skin).sum(&.joints.size)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        SkinReport.new(
          skins_processed: skins.size,
          joints_before: joints_before,
          joints_after: joints_after,
          joints_pruned: joints_pruned,
          weights_clamped: weights_clamped,
          vertices_renormalized: vertices_renormalized,
          ibms_repaired: ibms_repaired,
          bytes_before: bytes_before,
          bytes_after: bytes_after
        )
      end

      private def self.append_acc!(
        buffers : Array(Bytes?),
        root_buffers : Array(Schema::Buffer),
        views : Array(Schema::BufferView),
        accessors : Array(Schema::Accessor),
        bytes : Bytes,
        comp_type : Int32,
        count : Int32,
        type : String,
        target : Int32?,
      ) : Int32
        buf_i = buffers.size
        buffers << bytes.as(Bytes?)
        root_buffers << Schema::Buffer.new(byte_length: bytes.size)
        bv_i = views.size
        views << Schema::BufferView.new(buffer: buf_i, byte_offset: 0, byte_length: bytes.size, target: target)
        acc_i = accessors.size
        accessors << Schema::Accessor.new(
          buffer_view: bv_i,
          component_type: comp_type,
          count: count,
          type: type
        )
        acc_i
      end
    end
  end
end
