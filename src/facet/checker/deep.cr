module Facet
  module Checker
    private def self.validate_deep_data(doc : Document, issues : Array(Issue)) : Nil
      root = doc.root
      views = root.buffer_views || [] of Schema::BufferView
      accessors = root.accessors || [] of Schema::Accessor

      validate_deep_accessors(doc, views, accessors, issues)
      validate_deep_primitive_indices(doc, root, views, accessors, issues)
      validate_deep_normals_and_rotations(doc, root, views, accessors, issues)
      validate_deep_tangents(doc, root, views, accessors, issues)
      validate_deep_skin_weights(doc, root, views, accessors, issues)
      validate_deep_animation_inputs(doc, root, views, accessors, issues)
      validate_deep_images(doc, root, issues)
      validate_deep_unused(root, issues)
    end

    private def self.validate_deep_accessors(
      doc : Document,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      accessors.each_with_index do |acc, idx|
        next unless AccessorView.valid_component_type?(acc.component_type)
        comp_count = begin
          AccessorView.type_component_count(acc.type)
        rescue ParseError
          next
        end
        comp_size = AccessorView.component_byte_size(acc.component_type)
        elem_size = comp_size * comp_count
        acc_offset = acc.byte_offset || 0

        if bv_idx = acc.buffer_view
          if bv_idx >= 0 && bv_idx < views.size
            bv = views[bv_idx]
            bv_offset = bv.byte_offset || 0
            if (bv_offset % comp_size) != 0 || (acc_offset % comp_size) != 0
              issues << Issue.new(
                "error",
                "ACCESSOR_ALIGNMENT",
                "accessors[#{idx}]",
                "Accessor byte offset (#{bv_offset} + #{acc_offset}) is not aligned to component size #{comp_size}"
              )
            end
          end
        end

        next if acc.count <= 0
        need_minmax = ((min = acc.min) && !min.empty?) || ((max = acc.max) && !max.empty?)
        need_finite = acc.component_type == AccessorView::FLOAT
        next unless need_minmax || need_finite

        actual_min = StaticArray(Float64, 16).new(Float64::INFINITY)
        actual_max = StaticArray(Float64, 16).new(-Float64::INFINITY)
        non_finite_count = 0
        scanned = false

        if acc.sparse.nil?
          if bv_idx = acc.buffer_view
            if bytes = doc.buffer_view_bytes(bv_idx)
              bv = views[bv_idx]
              stride = bv.byte_stride || elem_size
              required_end = acc_offset.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + elem_size.to_i64
              if acc_offset >= 0 && required_end <= bytes.size.to_i64
                scanned = true
                if acc.component_type == AccessorView::FLOAT
                  pos = acc_offset
                  acc.count.times do
                    comp_count.times do |comp|
                      v = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + comp * 4, 4]).to_f64
                      if !v.finite?
                        non_finite_count += 1
                      elsif need_minmax
                        actual_min[comp] = v if v < actual_min[comp]
                        actual_max[comp] = v if v > actual_max[comp]
                      end
                    end
                    pos += stride
                  end
                elsif need_minmax
                  # glTF 2.0 spec §3.7.2.1: accessor min/max store unnormalized component values even when normalized=true
                  pos = acc_offset
                  acc.count.times do
                    comp_count.times do |comp|
                      v = decode_raw_numeric(bytes, pos + comp * comp_size, acc.component_type, false)
                      actual_min[comp] = v if v < actual_min[comp]
                      actual_max[comp] = v if v > actual_max[comp]
                    end
                    pos += stride
                  end
                end
              end
            end
          end
        else
          view = begin
            doc.accessor_view(idx)
          rescue ParseError
            nil
          end
          if view
            scanned = true
            acc.count.times do |i|
              comp_count.times do |comp|
                v = view.read_raw_component(i, comp)
                if need_finite && !v.finite?
                  non_finite_count += 1
                elsif need_minmax && v.finite?
                  actual_min[comp] = v if v < actual_min[comp]
                  actual_max[comp] = v if v > actual_max[comp]
                end
              end
            end
          end
        end

        next unless scanned

        if non_finite_count > 0
          issues << Issue.new(
            "error",
            "ACCESSOR_NON_FINITE",
            "accessors[#{idx}]",
            "Accessor contains #{non_finite_count} non-finite (NaN/Inf) float value(s)"
          )
        end

        if non_finite_count == 0
          tol = 1e-4
          if decl_min = acc.min
            if decl_min.size == comp_count
              comp_count.times do |comp|
                if (actual_min[comp] - decl_min[comp]).abs > tol
                  issues << Issue.new(
                    "error",
                    "ACCESSOR_MIN_MAX_MISMATCH",
                    "accessors[#{idx}].min[#{comp}]",
                    "Declared min[#{comp}]=#{decl_min[comp]} differs from actual minimum #{actual_min[comp]}"
                  )
                  break
                end
              end
            end
          end
          if decl_max = acc.max
            if decl_max.size == comp_count
              comp_count.times do |comp|
                if (actual_max[comp] - decl_max[comp]).abs > tol
                  issues << Issue.new(
                    "error",
                    "ACCESSOR_MIN_MAX_MISMATCH",
                    "accessors[#{idx}].max[#{comp}]",
                    "Declared max[#{comp}]=#{decl_max[comp]} differs from actual maximum #{actual_max[comp]}"
                  )
                  break
                end
              end
            end
          end
        end
      end
    end

    private def self.validate_deep_primitive_indices(
      doc : Document,
      root : Schema::Root,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
        mesh.primitives.each_with_index do |prim, p_idx|
          idx_acc_id = prim.indices
          pos_acc_id = prim.attributes["POSITION"]?
          next unless idx_acc_id && pos_acc_id
          next if idx_acc_id < 0 || idx_acc_id >= accessors.size
          next if pos_acc_id < 0 || pos_acc_id >= accessors.size

          idx_acc = accessors[idx_acc_id]
          pos_acc = accessors[pos_acc_id]
          next unless idx_acc.type == "SCALAR" && idx_acc.count > 0 && pos_acc.count > 0

          comp_type = idx_acc.component_type
          restart_val = case comp_type
                        when AccessorView::UNSIGNED_BYTE
                          255_u32
                        when AccessorView::UNSIGNED_SHORT
                          65535_u32
                        when AccessorView::UNSIGNED_INT
                          UInt32::MAX
                        else
                          next
                        end

          vertex_count = pos_acc.count.to_u32
          oob_count = 0
          restart_count = 0
          first_oob = 0_u32

          if idx_acc.sparse.nil?
            bv_idx = idx_acc.buffer_view
            next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
            bytes = doc.buffer_view_bytes(bv_idx)
            next unless bytes
            bv = views[bv_idx]
            comp_size = AccessorView.component_byte_size(comp_type)
            stride = bv.byte_stride || comp_size
            pos = idx_acc.byte_offset || 0
            required_end = pos.to_i64 + (idx_acc.count.to_i64 - 1_i64) * stride.to_i64 + comp_size.to_i64
            next if pos < 0 || required_end > bytes.size.to_i64

            case comp_type
            when AccessorView::UNSIGNED_BYTE
              idx_acc.count.times do
                v = bytes[pos].to_u32
                if v == restart_val
                  restart_count += 1
                elsif v >= vertex_count
                  first_oob = v if oob_count == 0
                  oob_count += 1
                end
                pos += stride
              end
            when AccessorView::UNSIGNED_SHORT
              idx_acc.count.times do
                v = IO::ByteFormat::LittleEndian.decode(UInt16, bytes[pos, 2]).to_u32
                if v == restart_val
                  restart_count += 1
                elsif v >= vertex_count
                  first_oob = v if oob_count == 0
                  oob_count += 1
                end
                pos += stride
              end
            when AccessorView::UNSIGNED_INT
              idx_acc.count.times do
                v = IO::ByteFormat::LittleEndian.decode(UInt32, bytes[pos, 4])
                if v == restart_val
                  restart_count += 1
                elsif v >= vertex_count
                  first_oob = v if oob_count == 0
                  oob_count += 1
                end
                pos += stride
              end
            end
          else
            view = doc.accessor_view(idx_acc_id)
            next unless view
            idx_acc.count.times do |i|
              v = view.read_index(i)
              if v == restart_val
                restart_count += 1
              elsif v >= vertex_count
                first_oob = v if oob_count == 0
                oob_count += 1
              end
            end
          end

          base_path = "meshes[#{m_idx}].primitives[#{p_idx}].indices"
          if oob_count > 0
            issues << Issue.new(
              "error",
              "PRIMITIVE_INDEX_OOB",
              base_path,
              "#{oob_count} index value(s) out of vertex bounds (first=#{first_oob}, vertexCount=#{vertex_count})"
            )
          end
          if restart_count > 0
            issues << Issue.new(
              "error",
              "PRIMITIVE_INDEX_RESTART",
              base_path,
              "#{restart_count} primitive restart sentinel index value(s) (#{restart_val}) are disallowed in glTF 2.0"
            )
          end
        end
      end
    end

    private def self.validate_deep_normals_and_rotations(
      doc : Document,
      root : Schema::Root,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      normal_accessors = Set(Int32).new
      (root.meshes || [] of Schema::Mesh).each do |mesh|
        mesh.primitives.each do |prim|
          if n_idx = prim.attributes["NORMAL"]?
            normal_accessors << n_idx
          end
        end
      end

      normal_accessors.each do |acc_idx|
        next if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        next unless acc.type == "VEC3" && acc.component_type == AccessorView::FLOAT && acc.count > 0

        zero_count = 0
        non_unit_count = 0

        if acc.sparse.nil?
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          bytes = doc.buffer_view_bytes(bv_idx)
          next unless bytes
          bv = views[bv_idx]
          stride = bv.byte_stride || 12
          pos = acc.byte_offset || 0
          required_end = pos.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + 12_i64
          next if pos < 0 || required_end > bytes.size.to_i64

          acc.count.times do
            nx = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos, 4]).to_f64
            ny = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 4, 4]).to_f64
            nz = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 8, 4]).to_f64
            if nx.finite? && ny.finite? && nz.finite?
              len = ::Math.sqrt(nx * nx + ny * ny + nz * nz)
              if len < 1e-6
                zero_count += 1
              elsif (len - 1.0).abs > 0.01
                non_unit_count += 1
              end
            end
            pos += stride
          end
        else
          view = doc.accessor_view(acc_idx)
          next unless view
          acc.count.times do |i|
            n = view.read_vec3(i)
            next unless n.x.finite? && n.y.finite? && n.z.finite?
            len = n.length
            if len < 1e-6
              zero_count += 1
            elsif (len - 1.0).abs > 0.01
              non_unit_count += 1
            end
          end
        end

        if zero_count > 0
          issues << Issue.new("error", "NON_UNIT_NORMAL", "accessors[#{acc_idx}]", "#{zero_count} zero-length normal vector(s)")
        elsif non_unit_count > 0
          issues << Issue.new("warning", "NON_UNIT_NORMAL", "accessors[#{acc_idx}]", "#{non_unit_count} non-unit normal vector(s)")
        end
      end

      (root.nodes || [] of Schema::Node).each_with_index do |node, n_idx|
        if rot = node.rotation
          if rot.size == 4
            len = ::Math.sqrt(rot[0] * rot[0] + rot[1] * rot[1] + rot[2] * rot[2] + rot[3] * rot[3])
            if (len - 1.0).abs > 0.005
              issues << Issue.new("error", "NON_UNIT_ROTATION", "nodes[#{n_idx}].rotation", "Quaternion rotation is not unit length (length=#{len.round(6)})")
            end
          end
        end
      end
    end

    private def self.validate_deep_tangents(
      doc : Document,
      root : Schema::Root,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      tangent_accessors = Set(Int32).new
      (root.meshes || [] of Schema::Mesh).each do |mesh|
        mesh.primitives.each do |prim|
          if t_idx = prim.attributes["TANGENT"]?
            tangent_accessors << t_idx
          end
        end
      end

      tangent_accessors.each do |acc_idx|
        next if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        next unless acc.type == "VEC4" && acc.component_type == AccessorView::FLOAT && acc.count > 0

        zero_count = 0
        non_unit_count = 0
        bad_w_count = 0

        if acc.sparse.nil?
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          bytes = doc.buffer_view_bytes(bv_idx)
          next unless bytes
          bv = views[bv_idx]
          stride = bv.byte_stride || 16
          pos = acc.byte_offset || 0
          required_end = pos.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + 16_i64
          next if pos < 0 || required_end > bytes.size.to_i64

          acc.count.times do
            tx = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos, 4]).to_f64
            ty = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 4, 4]).to_f64
            tz = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 8, 4]).to_f64
            tw = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 12, 4]).to_f64
            if tx.finite? && ty.finite? && tz.finite?
              len = ::Math.sqrt(tx * tx + ty * ty + tz * tz)
              if len < 1e-6
                zero_count += 1
              elsif (len - 1.0).abs > 0.01
                non_unit_count += 1
              end
            end
            if tw.finite? && (tw.abs - 1.0).abs > 0.01
              bad_w_count += 1
            end
            pos += stride
          end
        else
          view = doc.accessor_view(acc_idx)
          next unless view
          acc.count.times do |i|
            t = view.read_vec4(i)
            if t.x.finite? && t.y.finite? && t.z.finite?
              len = ::Math.sqrt(t.x * t.x + t.y * t.y + t.z * t.z)
              if len < 1e-6
                zero_count += 1
              elsif (len - 1.0).abs > 0.01
                non_unit_count += 1
              end
            end
            if t.w.finite? && (t.w.abs - 1.0).abs > 0.01
              bad_w_count += 1
            end
          end
        end

        if zero_count > 0
          issues << Issue.new("error", "NON_UNIT_TANGENT", "accessors[#{acc_idx}]", "#{zero_count} zero-length tangent vector(s)")
        elsif non_unit_count > 0
          issues << Issue.new("warning", "NON_UNIT_TANGENT", "accessors[#{acc_idx}]", "#{non_unit_count} non-unit tangent vector(s)")
        end
        if bad_w_count > 0
          issues << Issue.new("error", "INVALID_TANGENT_W", "accessors[#{acc_idx}]", "#{bad_w_count} tangent(s) have w component not equal to +1 or -1")
        end
      end
    end

    private def self.validate_deep_skin_weights(
      doc : Document,
      root : Schema::Root,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      weight_accessors = Set(Int32).new
      (root.meshes || [] of Schema::Mesh).each do |mesh|
        mesh.primitives.each do |prim|
          next if prim.attributes.has_key?("WEIGHTS_1")
          if w_idx = prim.attributes["WEIGHTS_0"]?
            weight_accessors << w_idx
          end
        end
      end

      weight_accessors.each do |acc_idx|
        next if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        next unless acc.type == "VEC4" && acc.count > 0
        ct = acc.component_type
        next unless ct == AccessorView::FLOAT || (acc.normalized == true && [AccessorView::UNSIGNED_BYTE, AccessorView::UNSIGNED_SHORT].includes?(ct))

        tol = (ct == AccessorView::UNSIGNED_BYTE) ? 0.02 : 1e-3
        neg_count = 0
        non_norm_count = 0

        if acc.sparse.nil? && ct == AccessorView::FLOAT
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          bytes = doc.buffer_view_bytes(bv_idx)
          next unless bytes
          bv = views[bv_idx]
          stride = bv.byte_stride || 16
          pos = acc.byte_offset || 0
          required_end = pos.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + 16_i64
          next if pos < 0 || required_end > bytes.size.to_i64

          acc.count.times do
            w0 = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos, 4]).to_f64
            w1 = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 4, 4]).to_f64
            w2 = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 8, 4]).to_f64
            w3 = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos + 12, 4]).to_f64
            if w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4 || w3 < -1e-4
              neg_count += 1
            elsif w0.finite? && w1.finite? && w2.finite? && w3.finite?
              sum = w0 + w1 + w2 + w3
              non_norm_count += 1 if (sum - 1.0).abs > tol
            end
            pos += stride
          end
        else
          view = doc.accessor_view(acc_idx)
          next unless view
          acc.count.times do |i|
            w = view.read_vec4(i)
            if w.x < -1e-4 || w.y < -1e-4 || w.z < -1e-4 || w.w < -1e-4
              neg_count += 1
            elsif w.x.finite? && w.y.finite? && w.z.finite? && w.w.finite?
              sum = w.x + w.y + w.z + w.w
              non_norm_count += 1 if (sum - 1.0).abs > tol
            end
          end
        end

        if neg_count > 0
          issues << Issue.new("error", "ACCESSOR_WEIGHTS_NEGATIVE", "accessors[#{acc_idx}]", "#{neg_count} skin weight tuple(s) contain negative weight")
        end
        if non_norm_count > 0
          issues << Issue.new("warning", "ACCESSOR_WEIGHTS_NON_NORMALIZED", "accessors[#{acc_idx}]", "#{non_norm_count} skin weight tuple(s) do not sum to 1.0")
        end
      end
    end

    private def self.validate_deep_animation_inputs(
      doc : Document,
      root : Schema::Root,
      views : Array(Schema::BufferView),
      accessors : Array(Schema::Accessor),
      issues : Array(Issue),
    ) : Nil
      input_accessors = Set(Int32).new
      (root.animations || [] of Schema::Animation).each do |anim|
        anim.samplers.each do |smp|
          input_accessors << smp.input
        end
      end

      input_accessors.each do |acc_idx|
        next if acc_idx < 0 || acc_idx >= accessors.size
        acc = accessors[acc_idx]
        next unless acc.type == "SCALAR" && acc.component_type == AccessorView::FLOAT && acc.count > 0

        bad_order = false
        negative = false
        prev = -Float64::INFINITY

        if acc.sparse.nil?
          bv_idx = acc.buffer_view
          next unless bv_idx && bv_idx >= 0 && bv_idx < views.size
          bytes = doc.buffer_view_bytes(bv_idx)
          next unless bytes
          bv = views[bv_idx]
          stride = bv.byte_stride || 4
          pos = acc.byte_offset || 0
          required_end = pos.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + 4_i64
          next if pos < 0 || required_end > bytes.size.to_i64

          acc.count.times do |i|
            t = IO::ByteFormat::LittleEndian.decode(Float32, bytes[pos, 4]).to_f64
            if t.finite?
              negative = true if t < -1e-6
              bad_order = true if i > 0 && t <= prev
              prev = t
            end
            pos += stride
          end
        else
          view = doc.accessor_view(acc_idx)
          next unless view
          acc.count.times do |i|
            t = view.read_scalar(i)
            if t.finite?
              negative = true if t < -1e-6
              bad_order = true if i > 0 && t <= prev
              prev = t
            end
          end
        end

        if negative || bad_order
          issues << Issue.new("error", "ANIMATION_INPUT_ORDER", "accessors[#{acc_idx}]", "Animation sampler input timestamps must be non-negative and strictly increasing")
        end
      end
    end

    private def self.validate_deep_images(doc : Document, root : Schema::Root, issues : Array(Issue)) : Nil
      (root.images || [] of Schema::Image).each_with_index do |img, idx|
        declared = img.mime_type
        next unless declared
        bytes = doc.image_bytes(idx)
        next if bytes.nil? || bytes.empty?
        info = ImageInfo.inspect(bytes)
        next if info.mime_type == "application/octet-stream"
        norm_declared = declared == "image/jpg" ? "image/jpeg" : declared
        if info.mime_type != norm_declared
          issues << Issue.new(
            "error",
            "IMAGE_MIME_MISMATCH",
            "images[#{idx}].mimeType",
            "Image data signature (#{info.mime_type}) does not match declared mimeType '#{declared}'"
          )
        end
      end
    end

    private def self.validate_deep_unused(root : Schema::Root, issues : Array(Issue)) : Nil
      r = Transforms::GraphRefs.analyze_reachability(root)

      check_unused_array(root.meshes, r.meshes, "meshes", issues)
      check_unused_array(root.materials, r.materials, "materials", issues)
      check_unused_array(root.textures, r.textures, "textures", issues)
      check_unused_array(root.images, r.images, "images", issues)
      check_unused_array(root.samplers, r.samplers, "samplers", issues)
      check_unused_array(root.accessors, r.accessors, "accessors", issues)
      check_unused_array(root.buffer_views, r.buffer_views, "bufferViews", issues)
    end

    private def self.check_unused_array(items : Array?, reachable : Set(Int32), label : String, issues : Array(Issue)) : Nil
      return unless items
      items.size.times do |idx|
        unless reachable.includes?(idx)
          issues << Issue.new("warning", "UNUSED_OBJECT", "#{label}[#{idx}]", "Unused #{label} entry #{idx}")
        end
      end
    end

    private def self.decode_raw_numeric(bytes : Bytes, offset : Int32, comp_type : Int32, normalized : Bool) : Float64
      case comp_type
      when AccessorView::UNSIGNED_BYTE
        v = bytes[offset].to_f64
        normalized ? (v / 255.0) : v
      when AccessorView::BYTE
        v = bytes[offset].to_i8!.to_f64
        normalized ? ::Math.max(v / 127.0, -1.0) : v
      when AccessorView::UNSIGNED_SHORT
        v = IO::ByteFormat::LittleEndian.decode(UInt16, bytes[offset, 2]).to_f64
        normalized ? (v / 65535.0) : v
      when AccessorView::SHORT
        v = IO::ByteFormat::LittleEndian.decode(Int16, bytes[offset, 2]).to_f64
        normalized ? ::Math.max(v / 32767.0, -1.0) : v
      when AccessorView::UNSIGNED_INT
        IO::ByteFormat::LittleEndian.decode(UInt32, bytes[offset, 4]).to_f64
      else
        0.0
      end
    end

    private def self.read_view_component(view : AccessorView, acc_type : String, index : Int32, comp : Int32) : Float64
      case acc_type
      when "SCALAR"
        view.read_scalar(index)
      when "VEC2"
        v = view.read_vec2(index)
        comp == 0 ? v.x : v.y
      when "VEC3"
        v = view.read_vec3(index)
        comp == 0 ? v.x : (comp == 1 ? v.y : v.z)
      when "VEC4"
        v = view.read_vec4(index)
        case comp
        when 0 then v.x
        when 1 then v.y
        when 2 then v.z
        else        v.w
        end
      else
        0.0
      end
    end
  end
end
