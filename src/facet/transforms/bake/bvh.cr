module Facet
  module Transforms
    module Bake
      # Compact triangle payload stored in BVH leaf order for cache-friendly ray traversal.
      struct RayTri
        getter v0 : Math::Vec3
        getter e1 : Math::Vec3
        getter e2 : Math::Vec3
        getter tri_id : Int32

        def initialize(@v0 : Math::Vec3, @e1 : Math::Vec3, @e2 : Math::Vec3, @tri_id : Int32)
        end
      end

      # Nearest ray-triangle intersection record returned by `BVH#closest_hit`.
      struct RayHit
        getter t : Float64
        getter u : Float64
        getter v : Float64
        getter tri_id : Int32

        def initialize(@t : Float64, @u : Float64, @v : Float64, @tri_id : Int32)
        end
      end

      private struct BVHNode
        property min_x : Float64
        property min_y : Float64
        property min_z : Float64
        property max_x : Float64
        property max_y : Float64
        property max_z : Float64
        property left_first : Int32
        property right_child : Int32
        property tri_count : Int32

        def initialize(
          @min_x : Float64 = Float64::INFINITY,
          @min_y : Float64 = Float64::INFINITY,
          @min_z : Float64 = Float64::INFINITY,
          @max_x : Float64 = -Float64::INFINITY,
          @max_y : Float64 = -Float64::INFINITY,
          @max_z : Float64 = -Float64::INFINITY,
          @left_first : Int32 = 0,
          @right_child : Int32 = -1,
          @tri_count : Int32 = 0,
        )
        end
      end

      private struct BuildEntry
        property min_x : Float64
        property min_y : Float64
        property min_z : Float64
        property max_x : Float64
        property max_y : Float64
        property max_z : Float64
        property cx : Float64
        property cy : Float64
        property cz : Float64
        property tri : RayTri

        def initialize(@tri : RayTri)
          v0 = @tri.v0
          v1 = v0 + @tri.e1
          v2 = v0 + @tri.e2
          @min_x = ::Math.min(v0.x, ::Math.min(v1.x, v2.x))
          @min_y = ::Math.min(v0.y, ::Math.min(v1.y, v2.y))
          @min_z = ::Math.min(v0.z, ::Math.min(v1.z, v2.z))
          @max_x = ::Math.max(v0.x, ::Math.max(v1.x, v2.x))
          @max_y = ::Math.max(v0.y, ::Math.max(v1.y, v2.y))
          @max_z = ::Math.max(v0.z, ::Math.max(v1.z, v2.z))
          @cx = (v0.x + v1.x + v2.x) / 3.0
          @cy = (v0.y + v1.y + v2.y) / 3.0
          @cz = (v0.z + v1.z + v2.z) / 3.0
        end

        def centroid_axis(axis : Int32) : Float64
          case axis
          when 0 then @cx
          when 1 then @cy
          else        @cz
          end
        end
      end

      private struct SahBin
        property count : Int32 = 0
        property min_x : Float64 = Float64::INFINITY
        property min_y : Float64 = Float64::INFINITY
        property min_z : Float64 = Float64::INFINITY
        property max_x : Float64 = -Float64::INFINITY
        property max_y : Float64 = -Float64::INFINITY
        property max_z : Float64 = -Float64::INFINITY

        def expand(e : BuildEntry) : SahBin
          SahBin.new_expanded(
            @count + 1,
            ::Math.min(@min_x, e.min_x),
            ::Math.min(@min_y, e.min_y),
            ::Math.min(@min_z, e.min_z),
            ::Math.max(@max_x, e.max_x),
            ::Math.max(@max_y, e.max_y),
            ::Math.max(@max_z, e.max_z)
          )
        end

        def self.new_expanded(
          count : Int32,
          min_x : Float64,
          min_y : Float64,
          min_z : Float64,
          max_x : Float64,
          max_y : Float64,
          max_z : Float64,
        ) : SahBin
          b = SahBin.new
          b.count = count
          b.min_x = min_x
          b.min_y = min_y
          b.min_z = min_z
          b.max_x = max_x
          b.max_y = max_y
          b.max_z = max_z
          b
        end

        def merge(other : SahBin) : SahBin
          return self if other.count == 0
          return other if @count == 0
          SahBin.new_expanded(
            @count + other.count,
            ::Math.min(@min_x, other.min_x),
            ::Math.min(@min_y, other.min_y),
            ::Math.min(@min_z, other.min_z),
            ::Math.max(@max_x, other.max_x),
            ::Math.max(@max_y, other.max_y),
            ::Math.max(@max_z, other.max_z)
          )
        end

        def surface_area : Float64
          return 0.0 if @count == 0
          dx = ::Math.max(0.0, @max_x - @min_x)
          dy = ::Math.max(0.0, @max_y - @min_y)
          dz = ::Math.max(0.0, @max_z - @min_z)
          2.0 * (dx * dy + dy * dz + dz * dx)
        end
      end

      # Iterative binned-SAH CPU Bounding Volume Hierarchy for fast ray-triangle occlusion and distance queries.
      class BVH
        SAH_BINS  =  8
        MAX_DEPTH = 48
        LEAF_MAX  =  4

        @nodes : Array(BVHNode)
        @tris : Slice(RayTri)

        def initialize(triangles : Array(RayTri))
          @nodes = Array(BVHNode).new(triangles.size * 2 + 1)
          if triangles.empty?
            @tris = Slice(RayTri).empty
            return
          end

          entries = Array(BuildEntry).new(triangles.size) { |i| BuildEntry.new(triangles[i]) }
          build_node(entries, 0, entries.size, 0)
          @tris = Slice(RayTri).new(entries.size) { |i| entries[i].tri }
        end

        def empty? : Bool
          @tris.empty?
        end

        def any_hit?(
          origin : Math::Vec3,
          dir : Math::Vec3,
          min_t : Float64,
          max_t : Float64,
          ignore_tri_id : Int32 = -1,
        ) : Bool
          return false if @nodes.empty? || @tris.empty?

          inv_dx = safe_inv(dir.x)
          inv_dy = safe_inv(dir.y)
          inv_dz = safe_inv(dir.z)

          root_t = hit_node_aabb(@nodes[0], origin, inv_dx, inv_dy, inv_dz, min_t, max_t)
          return false unless root_t

          stack = StaticArray(Int32, 64).new(0)
          stack[0] = 0
          sp = 1

          while sp > 0
            sp -= 1
            node = @nodes.to_unsafe[stack[sp]]

            if node.tri_count > 0
              start_i = node.left_first
              end_i = start_i + node.tri_count
              i = start_i
              while i < end_i
                tri = @tris.to_unsafe[i]
                i += 1
                next if tri.tri_id == ignore_tri_id
                if intersect_triangle(origin, dir, tri, min_t, max_t)
                  return true
                end
              end
            else
              left_idx = node.left_first
              right_idx = node.right_child
              t_left = hit_node_aabb(@nodes.to_unsafe[left_idx], origin, inv_dx, inv_dy, inv_dz, min_t, max_t)
              t_right = hit_node_aabb(@nodes.to_unsafe[right_idx], origin, inv_dx, inv_dy, inv_dz, min_t, max_t)

              if t_left && t_right
                if t_left < t_right
                  stack[sp] = right_idx
                  stack[sp + 1] = left_idx
                else
                  stack[sp] = left_idx
                  stack[sp + 1] = right_idx
                end
                sp += 2
              elsif t_left
                stack[sp] = left_idx
                sp += 1
              elsif t_right
                stack[sp] = right_idx
                sp += 1
              end
            end
          end

          false
        end

        def closest_hit(
          origin : Math::Vec3,
          dir : Math::Vec3,
          min_t : Float64,
          max_t : Float64,
          ignore_tri_id : Int32 = -1,
        ) : RayHit?
          return if @nodes.empty? || @tris.empty?

          inv_dx = safe_inv(dir.x)
          inv_dy = safe_inv(dir.y)
          inv_dz = safe_inv(dir.z)

          best_t = max_t
          best_u = 0.0
          best_v = 0.0
          best_tri = -1

          root_t = hit_node_aabb(@nodes[0], origin, inv_dx, inv_dy, inv_dz, min_t, best_t)
          return unless root_t

          stack = StaticArray(Int32, 64).new(0)
          dist_stack = StaticArray(Float64, 64).new(0.0)
          stack[0] = 0
          dist_stack[0] = root_t
          sp = 1

          while sp > 0
            sp -= 1
            node_dist = dist_stack[sp]
            next if node_dist > best_t

            node = @nodes.to_unsafe[stack[sp]]
            if node.tri_count > 0
              start_i = node.left_first
              end_i = start_i + node.tri_count
              i = start_i
              while i < end_i
                tri = @tris.to_unsafe[i]
                i += 1
                next if tri.tri_id == ignore_tri_id
                if hit = intersect_triangle_uv(origin, dir, tri, min_t, best_t)
                  best_t = hit[0]
                  best_u = hit[1]
                  best_v = hit[2]
                  best_tri = tri.tri_id
                end
              end
            else
              left_idx = node.left_first
              right_idx = node.right_child
              t_left = hit_node_aabb(@nodes.to_unsafe[left_idx], origin, inv_dx, inv_dy, inv_dz, min_t, best_t)
              t_right = hit_node_aabb(@nodes.to_unsafe[right_idx], origin, inv_dx, inv_dy, inv_dz, min_t, best_t)

              if t_left && t_right
                if t_left < t_right
                  stack[sp] = right_idx
                  dist_stack[sp] = t_right
                  stack[sp + 1] = left_idx
                  dist_stack[sp + 1] = t_left
                else
                  stack[sp] = left_idx
                  dist_stack[sp] = t_left
                  stack[sp + 1] = right_idx
                  dist_stack[sp + 1] = t_right
                end
                sp += 2
              elsif t_left
                stack[sp] = left_idx
                dist_stack[sp] = t_left
                sp += 1
              elsif t_right
                stack[sp] = right_idx
                dist_stack[sp] = t_right
                sp += 1
              end
            end
          end

          return if best_tri < 0
          RayHit.new(best_t, best_u, best_v, best_tri)
        end

        private def build_node(entries : Array(BuildEntry), start_idx : Int32, end_idx : Int32, depth : Int32) : Int32
          node_idx = @nodes.size
          @nodes << BVHNode.new

          min_x = Float64::INFINITY
          min_y = Float64::INFINITY
          min_z = Float64::INFINITY
          max_x = -Float64::INFINITY
          max_y = -Float64::INFINITY
          max_z = -Float64::INFINITY

          c_min_x = Float64::INFINITY
          c_min_y = Float64::INFINITY
          c_min_z = Float64::INFINITY
          c_max_x = -Float64::INFINITY
          c_max_y = -Float64::INFINITY
          c_max_z = -Float64::INFINITY

          (start_idx...end_idx).each do |i|
            e = entries[i]
            min_x = e.min_x if e.min_x < min_x
            min_y = e.min_y if e.min_y < min_y
            min_z = e.min_z if e.min_z < min_z
            max_x = e.max_x if e.max_x > max_x
            max_y = e.max_y if e.max_y > max_y
            max_z = e.max_z if e.max_z > max_z

            c_min_x = e.cx if e.cx < c_min_x
            c_min_y = e.cy if e.cy < c_min_y
            c_min_z = e.cz if e.cz < c_min_z
            c_max_x = e.cx if e.cx > c_max_x
            c_max_y = e.cy if e.cy > c_max_y
            c_max_z = e.cz if e.cz > c_max_z
          end

          count = end_idx - start_idx

          if count <= LEAF_MAX || depth >= MAX_DEPTH
            @nodes[node_idx] = BVHNode.new(
              min_x: min_x, min_y: min_y, min_z: min_z,
              max_x: max_x, max_y: max_y, max_z: max_z,
              left_first: start_idx,
              right_child: -1,
              tri_count: count
            )
            return node_idx
          end

          best_axis = -1
          best_split_pos = 0.0
          best_cost = count.to_f64 * 1.0 # Leaf fallback cost (normalized by parent area)
          parent_area = begin
            dx = ::Math.max(0.0, max_x - min_x)
            dy = ::Math.max(0.0, max_y - min_y)
            dz = ::Math.max(0.0, max_z - min_z)
            2.0 * (dx * dy + dy * dz + dz * dx)
          end

          c_mins = {c_min_x, c_min_y, c_min_z}
          c_maxs = {c_max_x, c_max_y, c_max_z}

          if parent_area > 1e-18
            3.times do |axis|
              extent = c_maxs[axis] - c_mins[axis]
              next if extent < 1e-12

              bins = StaticArray(SahBin, 8).new { SahBin.new }
              scale = SAH_BINS.to_f64 / extent

              (start_idx...end_idx).each do |i|
                e = entries[i]
                bi = ((e.centroid_axis(axis) - c_mins[axis]) * scale).to_i32.clamp(0, SAH_BINS - 1)
                bins[bi] = bins[bi].expand(e)
              end

              left_boxes = StaticArray(SahBin, 7).new { SahBin.new }
              right_boxes = StaticArray(SahBin, 7).new { SahBin.new }

              acc_l = SahBin.new
              (0...(SAH_BINS - 1)).each do |bi|
                acc_l = acc_l.merge(bins[bi])
                left_boxes[bi] = acc_l
              end

              acc_r = SahBin.new
              (SAH_BINS - 1).downto(1) do |bi|
                acc_r = acc_r.merge(bins[bi])
                right_boxes[bi - 1] = acc_r
              end

              inv_parent = 1.0 / parent_area
              (0...(SAH_BINS - 1)).each do |bi|
                lb = left_boxes[bi]
                rb = right_boxes[bi]
                next if lb.count == 0 || rb.count == 0
                cost = 0.25 + (lb.count.to_f64 * lb.surface_area + rb.count.to_f64 * rb.surface_area) * inv_parent
                if cost < best_cost
                  best_cost = cost
                  best_axis = axis
                  best_split_pos = c_mins[axis] + (bi + 1).to_f64 * (extent / SAH_BINS.to_f64)
                end
              end
            end
          end

          mid = if best_axis >= 0
                  partition(entries, start_idx, end_idx, best_axis, best_split_pos)
                else
                  start_idx + count // 2
                end

          if mid <= start_idx || mid >= end_idx
            # Fallback median split along longest centroid axis
            spans = {c_max_x - c_min_x, c_max_y - c_min_y, c_max_z - c_min_z}
            max_span = ::Math.max(spans[0], ::Math.max(spans[1], spans[2]))
            if max_span < 1e-12
              @nodes[node_idx] = BVHNode.new(
                min_x: min_x, min_y: min_y, min_z: min_z,
                max_x: max_x, max_y: max_y, max_z: max_z,
                left_first: start_idx,
                right_child: -1,
                tri_count: count
              )
              return node_idx
            end
            axis = spans[0] >= spans[1] && spans[0] >= spans[2] ? 0 : (spans[1] >= spans[2] ? 1 : 2)
            sub = entries[start_idx...end_idx]
            sub.sort_by!(&.centroid_axis(axis))
            sub.each_with_index { |e, offset| entries[start_idx + offset] = e }
            mid = start_idx + count // 2
          end

          left_idx = build_node(entries, start_idx, mid, depth + 1)
          right_idx = build_node(entries, mid, end_idx, depth + 1)
          @nodes[node_idx] = BVHNode.new(
            min_x: min_x, min_y: min_y, min_z: min_z,
            max_x: max_x, max_y: max_y, max_z: max_z,
            left_first: left_idx,
            right_child: right_idx,
            tri_count: 0
          )
          node_idx
        end

        private def partition(entries : Array(BuildEntry), start_idx : Int32, end_idx : Int32, axis : Int32, split_pos : Float64) : Int32
          i = start_idx
          j = end_idx - 1
          while i <= j
            if entries[i].centroid_axis(axis) < split_pos
              i += 1
            else
              entries.swap(i, j)
              j -= 1
            end
          end
          i
        end

        @[AlwaysInline]
        private def safe_inv(d : Float64) : Float64
          d.abs > 1e-30 ? (1.0 / d) : (d < 0.0 ? -1e30 : 1e30)
        end

        @[AlwaysInline]
        private def hit_node_aabb(
          node : BVHNode,
          orig : Math::Vec3,
          inv_dx : Float64,
          inv_dy : Float64,
          inv_dz : Float64,
          min_t : Float64,
          max_t : Float64,
        ) : Float64?
          t0x = (node.min_x - orig.x) * inv_dx
          t1x = (node.max_x - orig.x) * inv_dx
          tx_min, tx_max = inv_dx < 0.0 ? {t1x, t0x} : {t0x, t1x}

          t0y = (node.min_y - orig.y) * inv_dy
          t1y = (node.max_y - orig.y) * inv_dy
          ty_min, ty_max = inv_dy < 0.0 ? {t1y, t0y} : {t0y, t1y}

          tmin = tx_min > ty_min ? tx_min : ty_min
          tmax = tx_max < ty_max ? tx_max : ty_max
          tmin = min_t if min_t > tmin
          tmax = max_t if max_t < tmax
          return if tmin > tmax

          t0z = (node.min_z - orig.z) * inv_dz
          t1z = (node.max_z - orig.z) * inv_dz
          tz_min, tz_max = inv_dz < 0.0 ? {t1z, t0z} : {t0z, t1z}

          tmin = tz_min if tz_min > tmin
          tmax = tz_max if tz_max < tmax
          return if tmin > tmax

          tmin
        end

        @[AlwaysInline]
        private def intersect_triangle(
          orig : Math::Vec3,
          dir : Math::Vec3,
          tri : RayTri,
          min_t : Float64,
          max_t : Float64,
        ) : Float64?
          h = dir.cross(tri.e2)
          a = tri.e1.dot(h)
          return if a.abs < 1e-14

          f = 1.0 / a
          s = orig - tri.v0
          u = f * s.dot(h)
          return if u < -1e-5 || u > 1.0 + 1e-5

          q = s.cross(tri.e1)
          v = f * dir.dot(q)
          return if v < -1e-5 || (u + v) > 1.0 + 1e-5

          t = f * tri.e2.dot(q)
          return if t < min_t || t > max_t
          t
        end

        @[AlwaysInline]
        private def intersect_triangle_uv(
          orig : Math::Vec3,
          dir : Math::Vec3,
          tri : RayTri,
          min_t : Float64,
          max_t : Float64,
        ) : {Float64, Float64, Float64}?
          h = dir.cross(tri.e2)
          a = tri.e1.dot(h)
          return if a.abs < 1e-14

          f = 1.0 / a
          s = orig - tri.v0
          u = f * s.dot(h)
          return if u < -1e-5 || u > 1.0 + 1e-5

          q = s.cross(tri.e1)
          v = f * dir.dot(q)
          return if v < -1e-5 || (u + v) > 1.0 + 1e-5

          t = f * tri.e2.dot(q)
          return if t < min_t || t > max_t
          {t, u, v}
        end
      end
    end
  end
end
