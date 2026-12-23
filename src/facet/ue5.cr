module Facet
  # Shared Unreal Engine 5 naming, coordinate-conversion, and tangent helpers.
  module UE5
    COLLISION_PREFIXES = {"UCX_", "UBX_", "USP_", "UCP_"}
    SOCKET_PREFIX      = "SOCKET_"
    PRESERVED_PREFIXES = ["UCX_", "UBX_", "USP_", "UCP_", "SOCKET_"]
    CM_PER_METER       = 100.0

    # Right-handed rotation mapping glTF (+X right, +Y up, +Z forward)
    # to Z-up / +X-forward (+X' = +Z, +Y' = +X, +Z' = +Y), det = +1.
    Z_UP_X_FWD_QUAT = [0.5, 0.5, 0.5, 0.5]

    def self.collision_node_name?(name : String?) : Bool
      return false unless n = name
      COLLISION_PREFIXES.any? { |pref| n.starts_with?(pref) }
    end

    def self.socket_node_name?(name : String?) : Bool
      return false unless n = name
      n.starts_with?(SOCKET_PREFIX)
    end

    def self.preserved_node_name?(name : String?) : Bool
      collision_node_name?(name) || socket_node_name?(name)
    end

    def self.collision_prefix_for_mode(mode : String) : String
      case mode.downcase
      when "box"     then "UBX_"
      when "sphere"  then "USP_"
      when "capsule" then "UCP_"
      else                "UCX_"
      end
    end

    def self.strip_collision_prefix(name : String) : String
      COLLISION_PREFIXES.each do |pref|
        return name[pref.size..] if name.starts_with?(pref)
      end
      name
    end

    def self.sanitize_identifier(raw : String, fallback : String = "Mesh") : String
      cleaned = raw.gsub(/[^A-Za-z0-9_]/, "_")
      cleaned = fallback if cleaned.empty?
      cleaned = "_#{cleaned}" if cleaned[0].ascii_number?
      cleaned
    end

    def self.base_mesh_name(root : Schema::Root) : String
      (root.nodes || [] of Schema::Node).each do |node|
        next unless node.mesh
        if (nm = node.name) && !nm.empty? && !preserved_node_name?(nm)
          return sanitize_identifier(strip_collision_prefix(nm))
        end
      end
      (root.meshes || [] of Schema::Mesh).each do |mesh|
        if (nm = mesh.name) && !nm.empty? && !preserved_node_name?(nm)
          return sanitize_identifier(strip_collision_prefix(nm))
        end
      end
      "Mesh"
    end

    def self.unique_collision_name(root : Schema::Root, mode : String, base_name : String? = nil) : String
      pref = collision_prefix_for_mode(mode)
      base = sanitize_identifier(strip_collision_prefix(base_name || base_mesh_name(root)))
      existing = Set(String).new
      (root.nodes || [] of Schema::Node).each do |node|
        if nm = node.name
          existing << nm
        end
      end

      index = 1
      loop do
        suffix = index < 100 ? index.to_s.rjust(2, '0') : index.to_s
        candidate = "#{pref}#{base}_#{suffix}"
        return candidate unless existing.includes?(candidate)
        index += 1
      end
    end

    def self.collision_nodes(node_names : Array(String)) : Array(String)
      node_names.select { |n| collision_node_name?(n) }
    end

    def self.socket_nodes(node_names : Array(String)) : Array(String)
      node_names.select { |n| socket_node_name?(n) }
    end

    def self.to_ue5_point(v : Math::Vec3, scale : Float64 = CM_PER_METER) : Math::Vec3
      Math::Vec3.new(v.z * scale, v.x * scale, v.y * scale)
    end

    def self.to_ue5_dir(v : Math::Vec3) : Math::Vec3
      Math::Vec3.new(v.z, v.x, v.y)
    end

    def self.to_ue5_scale(s : Math::Vec3) : Math::Vec3
      Math::Vec3.new(s.z, s.x, s.y)
    end

    def self.to_ue5_quat(q : Math::Quat) : Math::Quat
      # Under proper basis change (x, y, z) -> (z, x, y), vector part permutes identically.
      Math::Quat.new(q.z, q.x, q.y, q.w)
    end

    # Converts a glTF column-major column-vector Mat4 into a USD row-major row-vector 4x4 array.
    def self.to_usd_matrix_rows(mat : Math::Mat4, convert_coords : Bool, scale : Float64 = CM_PER_METER) : StaticArray(Float64, 16)
      m = mat.m
      out = StaticArray(Float64, 16).new(0.0)
      if convert_coords
        perm = {2, 0, 1}
        3.times do |r|
          3.times do |c|
            # USD row-major row-vector entry [c, r] = M_ue[r, c] = M_gltf[perm[r], perm[c]]
            out[c * 4 + r] = m[perm[c] * 4 + perm[r]]
          end
          out[3 * 4 + r] = m[12 + perm[r]] * scale
        end
        out[15] = m[15]
      else
        4.times do |r|
          4.times do |c|
            out[c * 4 + r] = m[c * 4 + r]
          end
        end
      end
      out
    end

    # Inverts a general 4x4 column-major matrix via Gauss-Jordan elimination (identity fallback if singular).
    def self.invert_mat4(mat : Math::Mat4) : Math::Mat4
      # Build row-major augmented matrix [A | I]
      aug = Array(Array(Float64)).new(4) do |r|
        Array(Float64).new(8) do |c|
          if c < 4
            mat.m[c * 4 + r]
          else
            (c - 4) == r ? 1.0 : 0.0
          end
        end
      end

      4.times do |col|
        pivot_row = col
        pivot_abs = aug[col][col].abs
        ((col + 1)...4).each do |row|
          cand = aug[row][col].abs
          if cand > pivot_abs
            pivot_abs = cand
            pivot_row = row
          end
        end
        return Math::Mat4.identity if pivot_abs < 1e-12

        if pivot_row != col
          aug[col], aug[pivot_row] = aug[pivot_row], aug[col]
        end

        inv_piv = 1.0 / aug[col][col]
        8.times { |c| aug[col][c] *= inv_piv }

        4.times do |row|
          next if row == col
          factor = aug[row][col]
          next if factor == 0.0
          8.times { |c| aug[row][c] -= factor * aug[col][c] }
        end
      end

      res = StaticArray(Float64, 16).new(0.0)
      4.times do |r|
        4.times do |c|
          res[c * 4 + r] = aug[r][c + 4]
        end
      end
      Math::Mat4.new(res)
    end
  end
end
