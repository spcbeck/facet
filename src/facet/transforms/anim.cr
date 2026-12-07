require "json"

module Facet
  module Transforms
    struct AnimOptions
      getter drop_clips : Array(String)
      getter rename_clips : Hash(String, String)
      getter strip_channels : Array(String)
      getter? resample : Bool
      getter tolerance : Float64

      def initialize(
        @drop_clips : Array(String) = [] of String,
        @rename_clips : Hash(String, String) = Hash(String, String).new,
        @strip_channels : Array(String) = [] of String,
        @resample : Bool = false,
        @tolerance : Float64 = 1e-4,
      )
      end
    end

    struct AnimReport
      include JSON::Serializable

      getter clips_before : Int32
      getter clips_after : Int32
      getter clips_dropped : Int32
      getter clips_renamed : Int32
      getter channels_stripped : Int32
      getter keyframes_before : Int64
      getter keyframes_after : Int64
      getter keyframes_removed : Int64
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @clips_before : Int32,
        @clips_after : Int32,
        @clips_dropped : Int32,
        @clips_renamed : Int32,
        @channels_stripped : Int32,
        @keyframes_before : Int64,
        @keyframes_after : Int64,
        @keyframes_removed : Int64,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Anim
      private record StripRule, clip : String, node : String, path : String?

      def self.apply(doc : Document, options : AnimOptions = AnimOptions.new) : AnimReport
        if options.tolerance < 0.0 || !options.tolerance.finite?
          raise ValidationError.new("Resample tolerance must be >= 0.0 (got #{options.tolerance})")
        end

        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)
        anims = root.animations
        if anims.nil? || anims.empty?
          return AnimReport.new(0, 0, 0, 0, 0, 0_i64, 0_i64, 0_i64, bytes_before, bytes_before)
        end

        nodes = root.nodes || [] of Schema::Node
        clips_before = anims.size
        kf_before = count_keyframes(root)

        drop_set = options.drop_clips.to_set
        strip_rules = parse_strip_rules(options.strip_channels)

        clips_dropped = 0
        clips_renamed = 0
        channels_stripped = 0

        kept_anims = [] of Schema::Animation
        anims.each_with_index do |anim, a_idx|
          anim_name = anim.name
          clip_name = anim_name || "anim_#{a_idx}"
          if drop_set.includes?(clip_name) || (anim_name && drop_set.includes?(anim_name))
            clips_dropped += 1
            next
          end

          unless strip_rules.empty?
            orig_ch = anim.channels.size
            anim.channels = anim.channels.reject do |channel|
              n_name = if nid = channel.target.node
                         (nid >= 0 && nid < nodes.size) ? (nodes[nid].name || "node_#{nid}") : "node_#{nid}"
                       else
                         ""
                       end
              strip_rules.any? do |rule|
                clip_match = rule.clip == "*" || rule.clip == clip_name
                node_match = rule.node == "*" || rule.node == n_name
                path_match = rule.path.nil? || rule.path == channel.target.path
                clip_match && node_match && path_match
              end
            end
            removed_ch = orig_ch - anim.channels.size
            channels_stripped += removed_ch
            if anim.channels.empty?
              clips_dropped += 1
              next
            end
          end

          if new_name = options.rename_clips[clip_name]?
            anim.name = new_name
            clips_renamed += 1
          elsif anim_name && (new_name = options.rename_clips[anim_name]?)
            anim.name = new_name
            clips_renamed += 1
          end

          kept_anims << anim
        end

        root.animations = kept_anims.empty? ? nil : kept_anims

        if options.resample? && !kept_anims.empty?
          resample_animations(doc, kept_anims, options.tolerance)
        end

        Prune.apply(doc)
        kf_after = count_keyframes(doc.root)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        AnimReport.new(
          clips_before: clips_before,
          clips_after: kept_anims.size,
          clips_dropped: clips_dropped,
          clips_renamed: clips_renamed,
          channels_stripped: channels_stripped,
          keyframes_before: kf_before,
          keyframes_after: kf_after,
          keyframes_removed: ::Math.max(0_i64, kf_before - kf_after),
          bytes_before: bytes_before,
          bytes_after: bytes_after
        )
      end

      private def self.parse_strip_rules(specs : Array(String)) : Array(StripRule)
        specs.map do |spec|
          parts = spec.split(':')
          unless parts.size == 2 || parts.size == 3
            raise ValidationError.new("Invalid --strip-channel '#{spec}' (expected 'CLIP:NODE' or 'CLIP:NODE:PATH')")
          end
          StripRule.new(parts[0], parts[1], parts[2]?)
        end
      end

      private def self.count_keyframes(root : Schema::Root) : Int64
        anims = root.animations
        accessors = root.accessors
        return 0_i64 unless anims && accessors

        total = 0_i64
        anims.each do |anim|
          anim.samplers.each do |smp|
            if smp.input >= 0 && smp.input < accessors.size
              total += accessors[smp.input].count.to_i64
            end
          end
        end
        total
      end

      private def self.resample_animations(doc : Document, anims : Array(Schema::Animation), tol : Float64) : Nil
        accessors = doc.root.accessors
        views = doc.root.buffer_views
        return unless accessors && views

        anims.each do |anim|
          paths_by_sampler = Hash(Int32, Set(String)).new
          anim.channels.each do |channel|
            paths_by_sampler[channel.sampler] ||= Set(String).new
            paths_by_sampler[channel.sampler] << channel.target.path
          end

          anim.samplers.each_with_index do |smp, s_idx|
            paths = paths_by_sampler[s_idx]?
            next unless paths && paths.size == 1
            path = paths.first
            next if path == "weights"

            interp = smp.interpolation || "LINEAR"
            next unless interp == "LINEAR" || interp == "STEP"

            next if smp.input < 0 || smp.input >= accessors.size || smp.output < 0 || smp.output >= accessors.size
            in_acc = accessors[smp.input]
            out_acc = accessors[smp.output]
            next if in_acc.count < 3 || in_acc.count != out_acc.count
            next unless out_acc.type == "SCALAR" || out_acc.type == "VEC3" || out_acc.type == "VEC4"

            in_view = doc.accessor_view(smp.input)
            out_view = doc.accessor_view(smp.output)
            next unless in_view && out_view

            n = in_view.count
            times = Array(Float64).new(n) { |i| in_view.read_scalar(i) }
            comp_count = AccessorView.type_component_count(out_acc.type)
            vals = read_all_components(out_view, out_acc.type, n)
            next unless vals

            kept = [0]
            (1...(n - 1)).each do |i|
              prev = kept.last
              drop = if interp == "STEP"
                       vec_dist(vals, prev, i, comp_count, path == "rotation") <= tol
                     else
                       t0 = times[prev]
                       t1 = times[i + 1]
                       dt = t1 - t0
                       alpha = dt > 1e-12 ? ((times[i] - t0) / dt) : 0.0
                       interp_dist(vals, prev, i + 1, i, alpha, comp_count, path == "rotation") <= tol
                     end
              kept << i unless drop
            end
            kept << (n - 1)

            next if kept.size >= n

            # Write compacted input (Float32 SCALAR) and output (Float32 same type)
            in_bytes = Bytes.new(kept.size * 4)
            out_bytes = Bytes.new(kept.size * comp_count * 4)
            in_min = Float64::INFINITY
            in_max = -Float64::INFINITY

            kept.each_with_index do |orig_i, k|
              t = times[orig_i].to_f32
              tf = t.to_f64
              in_min = tf if tf < in_min
              in_max = tf if tf > in_max
              IO::ByteFormat::LittleEndian.encode(t, in_bytes[k * 4, 4])

              comp_count.times do |comp|
                v = vals[orig_i * comp_count + comp].to_f32
                IO::ByteFormat::LittleEndian.encode(v, out_bytes[(k * comp_count + comp) * 4, 4])
              end
            end

            in_buf = doc.buffers.size
            doc.buffers << in_bytes.as(Bytes?)
            views << Schema::BufferView.new(buffer: in_buf, byte_offset: 0, byte_length: in_bytes.size)
            accessors << Schema::Accessor.new(
              buffer_view: views.size - 1,
              byte_offset: 0,
              component_type: AccessorView::FLOAT,
              count: kept.size,
              type: "SCALAR",
              min: [in_min],
              max: [in_max]
            )
            smp.input = accessors.size - 1

            out_buf = doc.buffers.size
            doc.buffers << out_bytes.as(Bytes?)
            views << Schema::BufferView.new(buffer: out_buf, byte_offset: 0, byte_length: out_bytes.size)
            accessors << Schema::Accessor.new(
              buffer_view: views.size - 1,
              byte_offset: 0,
              component_type: AccessorView::FLOAT,
              count: kept.size,
              type: out_acc.type
            )
            smp.output = accessors.size - 1
          end
        end
      end

      private def self.read_all_components(view : AccessorView, acc_type : String, count : Int32) : Array(Float64)?
        case acc_type
        when "SCALAR"
          arr = Array(Float64).new(count)
          count.times { |i| arr << view.read_scalar(i) }
          arr
        when "VEC3"
          arr = Array(Float64).new(count * 3)
          count.times do |i|
            v = view.read_vec3(i)
            arr << v.x << v.y << v.z
          end
          arr
        when "VEC4"
          arr = Array(Float64).new(count * 4)
          count.times do |i|
            v = view.read_vec4(i)
            arr << v.x << v.y << v.z << v.w
          end
          arr
        end
      rescue ParseError
        nil
      end

      private def self.vec_dist(vals : Array(Float64), a_idx : Int32, b_idx : Int32, comps : Int32, is_rot : Bool) : Float64
        a_off = a_idx * comps
        b_off = b_idx * comps
        if is_rot && comps == 4
          dot = vals[a_off] * vals[b_off] + vals[a_off + 1] * vals[b_off + 1] + vals[a_off + 2] * vals[b_off + 2] + vals[a_off + 3] * vals[b_off + 3]
          sign = dot < 0.0 ? -1.0 : 1.0
          sum = 0.0
          4.times do |comp|
            d = vals[a_off + comp] - sign * vals[b_off + comp]
            sum += d * d
          end
          return ::Math.sqrt(sum)
        end

        sum = 0.0
        comps.times do |comp|
          d = vals[a_off + comp] - vals[b_off + comp]
          sum += d * d
        end
        ::Math.sqrt(sum)
      end

      private def self.interp_dist(
        vals : Array(Float64),
        a_idx : Int32,
        b_idx : Int32,
        actual_idx : Int32,
        alpha : Float64,
        comps : Int32,
        is_rot : Bool,
      ) : Float64
        a_off = a_idx * comps
        b_off = b_idx * comps
        act_off = actual_idx * comps

        if is_rot && comps == 4
          dot = vals[a_off] * vals[b_off] + vals[a_off + 1] * vals[b_off + 1] + vals[a_off + 2] * vals[b_off + 2] + vals[a_off + 3] * vals[b_off + 3]
          sign = dot < 0.0 ? -1.0 : 1.0
          e0 = vals[a_off] + (sign * vals[b_off] - vals[a_off]) * alpha
          e1 = vals[a_off + 1] + (sign * vals[b_off + 1] - vals[a_off + 1]) * alpha
          e2 = vals[a_off + 2] + (sign * vals[b_off + 2] - vals[a_off + 2]) * alpha
          e3 = vals[a_off + 3] + (sign * vals[b_off + 3] - vals[a_off + 3]) * alpha
          len = ::Math.sqrt(e0 * e0 + e1 * e1 + e2 * e2 + e3 * e3)
          if len > 1e-12
            e0 /= len
            e1 /= len
            e2 /= len
            e3 /= len
          end

          act_dot = e0 * vals[act_off] + e1 * vals[act_off + 1] + e2 * vals[act_off + 2] + e3 * vals[act_off + 3]
          act_sign = act_dot < 0.0 ? -1.0 : 1.0
          return ::Math.sqrt(
            (e0 - act_sign * vals[act_off]) ** 2 +
            (e1 - act_sign * vals[act_off + 1]) ** 2 +
            (e2 - act_sign * vals[act_off + 2]) ** 2 +
            (e3 - act_sign * vals[act_off + 3]) ** 2
          )
        end

        sum = 0.0
        comps.times do |comp|
          exp_c = vals[a_off + comp] + (vals[b_off + comp] - vals[a_off + comp]) * alpha
          d = exp_c - vals[act_off + comp]
          sum += d * d
        end
        ::Math.sqrt(sum)
      end
    end
  end
end
