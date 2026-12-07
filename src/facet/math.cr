module Facet
  module Math
    struct Vec2
      getter x : Float64
      getter y : Float64

      def initialize(@x : Float64 = 0.0, @y : Float64 = 0.0)
      end

      def +(other : Vec2) : Vec2
        Vec2.new(@x + other.x, @y + other.y)
      end

      def -(other : Vec2) : Vec2
        Vec2.new(@x - other.x, @y - other.y)
      end

      def *(other : Float64) : Vec2
        Vec2.new(@x * other, @y * other)
      end
    end

    struct Vec3
      getter x : Float64
      getter y : Float64
      getter z : Float64

      def initialize(@x : Float64 = 0.0, @y : Float64 = 0.0, @z : Float64 = 0.0)
      end

      def +(other : Vec3) : Vec3
        Vec3.new(@x + other.x, @y + other.y, @z + other.z)
      end

      def -(other : Vec3) : Vec3
        Vec3.new(@x - other.x, @y - other.y, @z - other.z)
      end

      def *(other : Float64) : Vec3
        Vec3.new(@x * other, @y * other, @z * other)
      end

      def min(other : Vec3) : Vec3
        Vec3.new(
          ::Math.min(@x, other.x),
          ::Math.min(@y, other.y),
          ::Math.min(@z, other.z)
        )
      end

      def max(other : Vec3) : Vec3
        Vec3.new(
          ::Math.max(@x, other.x),
          ::Math.max(@y, other.y),
          ::Math.max(@z, other.z)
        )
      end

      def dot(other : Vec3) : Float64
        @x * other.x + @y * other.y + @z * other.z
      end

      def length : Float64
        ::Math.sqrt(@x * @x + @y * @y + @z * @z)
      end

      def cross(other : Vec3) : Vec3
        Vec3.new(
          @y * other.z - @z * other.y,
          @z * other.x - @x * other.z,
          @x * other.y - @y * other.x
        )
      end

      def normalized : Vec3
        len = length
        return Vec3.new(0.0, 0.0, 0.0) if len < 1e-12
        inv = 1.0 / len
        Vec3.new(@x * inv, @y * inv, @z * inv)
      end

      def to_a : Array(Float64)
        [@x, @y, @z]
      end
    end

    struct Vec4
      getter x : Float64
      getter y : Float64
      getter z : Float64
      getter w : Float64

      def initialize(@x : Float64 = 0.0, @y : Float64 = 0.0, @z : Float64 = 0.0, @w : Float64 = 0.0)
      end

      def +(other : Vec4) : Vec4
        Vec4.new(@x + other.x, @y + other.y, @z + other.z, @w + other.w)
      end

      def -(other : Vec4) : Vec4
        Vec4.new(@x - other.x, @y - other.y, @z - other.z, @w - other.w)
      end

      def *(other : Float64) : Vec4
        Vec4.new(@x * other, @y * other, @z * other, @w * other)
      end
    end

    struct Quat
      getter x : Float64
      getter y : Float64
      getter z : Float64
      getter w : Float64

      def initialize(@x : Float64 = 0.0, @y : Float64 = 0.0, @z : Float64 = 0.0, @w : Float64 = 1.0)
      end

      def self.identity : Quat
        new(0.0, 0.0, 0.0, 1.0)
      end

      def to_mat4 : Mat4
        xx = @x * @x
        yy = @y * @y
        zz = @z * @z
        xy = @x * @y
        xz = @x * @z
        yz = @y * @z
        wx = @w * @x
        wy = @w * @y
        wz = @w * @z

        m = StaticArray(Float64, 16).new(0.0)
        # Column 0
        m[0] = 1.0 - 2.0 * (yy + zz)
        m[1] = 2.0 * (xy + wz)
        m[2] = 2.0 * (xz - wy)
        m[3] = 0.0
        # Column 1
        m[4] = 2.0 * (xy - wz)
        m[5] = 1.0 - 2.0 * (xx + zz)
        m[6] = 2.0 * (yz + wx)
        m[7] = 0.0
        # Column 2
        m[8] = 2.0 * (xz + wy)
        m[9] = 2.0 * (yz - wx)
        m[10] = 1.0 - 2.0 * (xx + yy)
        m[11] = 0.0
        # Column 3
        m[12] = 0.0
        m[13] = 0.0
        m[14] = 0.0
        m[15] = 1.0
        Mat4.new(m)
      end
    end

    # 4x4 transformation matrix stored in column-major order matching glTF 2.0.
    struct Mat4
      getter m : StaticArray(Float64, 16)

      def initialize(@m : StaticArray(Float64, 16))
      end

      def self.identity : Mat4
        arr = StaticArray(Float64, 16).new(0.0)
        arr[0] = 1.0
        arr[5] = 1.0
        arr[10] = 1.0
        arr[15] = 1.0
        new(arr)
      end

      def self.from_array(values : Array(Float64)) : Mat4
        raise ArgumentError.new("Mat4 requires 16 elements, got #{values.size}") unless values.size == 16
        arr = StaticArray(Float64, 16).new(0.0)
        16.times { |i| arr[i] = values[i] }
        new(arr)
      end

      # Builds T * R * S in column-major order per glTF 2.0 section 3.7.2.
      def self.from_trs(translation : Vec3, rotation : Quat, scale : Vec3) : Mat4
        r = rotation.to_mat4.m
        arr = StaticArray(Float64, 16).new(0.0)
        # Scale columns of R by sx, sy, sz
        arr[0] = r[0] * scale.x
        arr[1] = r[1] * scale.x
        arr[2] = r[2] * scale.x
        arr[3] = 0.0

        arr[4] = r[4] * scale.y
        arr[5] = r[5] * scale.y
        arr[6] = r[6] * scale.y
        arr[7] = 0.0

        arr[8] = r[8] * scale.z
        arr[9] = r[9] * scale.z
        arr[10] = r[10] * scale.z
        arr[11] = 0.0

        arr[12] = translation.x
        arr[13] = translation.y
        arr[14] = translation.z
        arr[15] = 1.0
        new(arr)
      end

      def *(other : Mat4) : Mat4
        a = @m
        b = other.m
        res = StaticArray(Float64, 16).new(0.0)
        4.times do |col|
          col_offset = col * 4
          4.times do |row|
            res[col_offset + row] =
              a[row] * b[col_offset] +
                a[4 + row] * b[col_offset + 1] +
                a[8 + row] * b[col_offset + 2] +
                a[12 + row] * b[col_offset + 3]
          end
        end
        Mat4.new(res)
      end

      def transform_point(v : Vec3) : Vec3
        w = @m[3] * v.x + @m[7] * v.y + @m[11] * v.z + @m[15]
        inv_w = (w != 0.0 && w != 1.0) ? (1.0 / w) : 1.0
        Vec3.new(
          (@m[0] * v.x + @m[4] * v.y + @m[8] * v.z + @m[12]) * inv_w,
          (@m[1] * v.x + @m[5] * v.y + @m[9] * v.z + @m[13]) * inv_w,
          (@m[2] * v.x + @m[6] * v.y + @m[10] * v.z + @m[14]) * inv_w
        )
      end

      def det3x3 : Float64
        c0 = Vec3.new(@m[0], @m[1], @m[2])
        c1 = Vec3.new(@m[4], @m[5], @m[6])
        c2 = Vec3.new(@m[8], @m[9], @m[10])
        c0.dot(c1.cross(c2))
      end

      def transform_direction(v : Vec3) : Vec3
        Vec3.new(
          @m[0] * v.x + @m[4] * v.y + @m[8] * v.z,
          @m[1] * v.x + @m[5] * v.y + @m[9] * v.z,
          @m[2] * v.x + @m[6] * v.y + @m[10] * v.z
        )
      end

      def transform_normal(v : Vec3) : Vec3
        c0 = Vec3.new(@m[0], @m[1], @m[2])
        c1 = Vec3.new(@m[4], @m[5], @m[6])
        c2 = Vec3.new(@m[8], @m[9], @m[10])
        cof0 = c1.cross(c2)
        det = c0.dot(cof0)
        return transform_direction(v).normalized if det.abs < 1e-12

        cof1 = c2.cross(c0)
        cof2 = c0.cross(c1)
        inv_det = 1.0 / det
        res = Vec3.new(
          (cof0.x * v.x + cof1.x * v.y + cof2.x * v.z) * inv_det,
          (cof0.y * v.x + cof1.y * v.y + cof2.y * v.z) * inv_det,
          (cof0.z * v.x + cof1.z * v.y + cof2.z * v.z) * inv_det
        )
        res.normalized
      end

      def [](index : Int32) : Float64
        @m[index]
      end
    end

    struct AABB
      getter min : Vec3
      getter max : Vec3

      def initialize(@min : Vec3, @max : Vec3)
      end

      def self.empty : AABB
        inf = Float64::INFINITY
        new(Vec3.new(inf, inf, inf), Vec3.new(-inf, -inf, -inf))
      end

      def empty? : Bool
        @min.x > @max.x || @min.y > @max.y || @min.z > @max.z
      end

      def expand(point : Vec3) : AABB
        if empty?
          AABB.new(point, point)
        else
          AABB.new(@min.min(point), @max.max(point))
        end
      end

      def expand(other : AABB) : AABB
        return self if other.empty?
        return other if empty?
        AABB.new(@min.min(other.min), @max.max(other.max))
      end

      def transform(mat : Mat4) : AABB
        return self if empty?
        xs = {@min.x, @max.x}
        ys = {@min.y, @max.y}
        zs = {@min.z, @max.z}
        result = AABB.empty
        xs.each do |x|
          ys.each do |y|
            zs.each do |z|
              result = result.expand(mat.transform_point(Vec3.new(x, y, z)))
            end
          end
        end
        result
      end

      def size : Vec3
        return Vec3.new if empty?
        @max - @min
      end

      def center : Vec3
        return Vec3.new if empty?
        (@min + @max) * 0.5
      end
    end
  end
end
