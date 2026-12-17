require "json"

module Facet
  module Transforms
    struct TangentsOptions
      getter? all : Bool
      getter? overwrite : Bool

      def initialize(@all : Bool = false, @overwrite : Bool = false)
      end
    end

    struct TangentsReport
      include JSON::Serializable

      getter primitives_processed : Int32
      getter primitives_updated : Int32
      getter vertices_updated : Int64
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter draco_primitives_skipped : Int32

      def initialize(
        @primitives_processed : Int32,
        @primitives_updated : Int32,
        @vertices_updated : Int64,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @draco_primitives_skipped : Int32 = 0,
      )
      end
    end

    module Tangents
      def self.apply(doc : Document, options : TangentsOptions = TangentsOptions.new) : TangentsReport
        root = doc.root
        bytes_before = GraphRefs.document_payload_bytes(doc)

        meshes = root.meshes
        accessors = root.accessors
        views = root.buffer_views
        materials = root.materials || [] of Schema::Material
        if meshes.nil? || accessors.nil? || views.nil? || meshes.empty?
          return TangentsReport.new(0, 0, 0_i64, bytes_before, bytes_before)
        end

        primitives_processed = 0
        primitives_updated = 0
        draco_skipped = 0
        vertices_updated = 0_i64

        meshes.each do |mesh|
          mesh.primitives.each do |prim|
            if Schema::Extensions.draco_primitive?(prim)
              draco_skipped += 1
              next
            end
            next if Schema::Extensions.gaussian_splat_primitive?(prim)
            next unless prim.mode.nil? || prim.mode == 4
            next if (targets = prim.targets) && !targets.empty?

            if !options.all?
              mat_idx = prim.material
              next unless mat_idx && mat_idx >= 0 && mat_idx < materials.size
              next if materials[mat_idx].normal_texture.nil?
            end

            next if prim.attributes.has_key?("TANGENT") && !options.overwrite?

            normal_tex_coord = 0
            if (mat_idx = prim.material) && mat_idx >= 0 && mat_idx < materials.size
              if nt = materials[mat_idx].normal_texture
                if tt_tc = nt.extensions.try(&.[Schema::Extensions::KHR_TEXTURE_TRANSFORM]?.try(&.as_h?.try(&.["texCoord"]?.try(&.as_i?))))
                  normal_tex_coord = tt_tc if tt_tc >= 0
                elsif tc = nt.tex_coord
                  normal_tex_coord = tc if tc >= 0
                end
              end
            end

            pos_idx = prim.attributes["POSITION"]?
            norm_idx = prim.attributes["NORMAL"]?
            uv_idx = prim.attributes["TEXCOORD_#{normal_tex_coord}"]?
            next unless pos_idx && norm_idx && uv_idx

            pos_view = doc.accessor_view(pos_idx)
            norm_view = doc.accessor_view(norm_idx)
            uv_view = doc.accessor_view(uv_idx)
            next unless pos_view && norm_view && uv_view

            vcount = pos_view.count
            next unless vcount > 0 && norm_view.count == vcount && uv_view.count == vcount

            primitives_processed += 1

            positions = Array(Math::Vec3).new(vcount) { |i| pos_view.read_vec3(i) }
            normals = Array(Math::Vec3).new(vcount) { |i| norm_view.read_vec3(i) }
            uvs = Array(Math::Vec2).new(vcount) { |i| uv_view.read_vec2(i) }

            indices = if idx_id = prim.indices
                        idx_view = doc.accessor_view(idx_id)
                        next unless idx_view
                        Array(Int32).new(idx_view.count) { |i| idx_view.read_index(i).to_i32 }
                      else
                        Array(Int32).new(vcount) { |i| i }
                      end

            tan1 = Array(Math::Vec3).new(vcount, Math::Vec3.new)
            tan2 = Array(Math::Vec3).new(vcount, Math::Vec3.new)

            tri_i = 0
            while tri_i + 2 < indices.size
              i0 = indices[tri_i]
              i1 = indices[tri_i + 1]
              i2 = indices[tri_i + 2]
              tri_i += 3
              next if i0 < 0 || i0 >= vcount || i1 < 0 || i1 >= vcount || i2 < 0 || i2 >= vcount

              p0 = positions[i0]
              p1 = positions[i1]
              p2 = positions[i2]
              w0 = uvs[i0]
              w1 = uvs[i1]
              w2 = uvs[i2]

              dp1 = p1 - p0
              dp2 = p2 - p0
              du1 = w1.x - w0.x
              dv1 = w1.y - w0.y
              du2 = w2.x - w0.x
              dv2 = w2.y - w0.y

              denom = du1 * dv2 - du2 * dv1
              next if denom.abs < 1e-12

              r = 1.0 / denom
              sdir = Math::Vec3.new(
                (dv2 * dp1.x - dv1 * dp2.x) * r,
                (dv2 * dp1.y - dv1 * dp2.y) * r,
                (dv2 * dp1.z - dv1 * dp2.z) * r
              )
              tdir = Math::Vec3.new(
                (du1 * dp2.x - du2 * dp1.x) * r,
                (du1 * dp2.y - du2 * dp1.y) * r,
                (du1 * dp2.z - du2 * dp1.z) * r
              )

              tan1[i0] = tan1[i0] + sdir
              tan1[i1] = tan1[i1] + sdir
              tan1[i2] = tan1[i2] + sdir

              tan2[i0] = tan2[i0] + tdir
              tan2[i1] = tan2[i1] + tdir
              tan2[i2] = tan2[i2] + tdir
            end

            out_bytes = Bytes.new(vcount * 16)
            vcount.times do |v|
              n = normals[v].normalized
              n = Math::Vec3.new(0.0, 0.0, 1.0) if n.length < 1e-8

              t = tan1[v]
              ortho = t - n * n.dot(t)
              len = ortho.length
              unit_t = if len < 1e-8
                         ref = n.x.abs < 0.9 ? Math::Vec3.new(1.0, 0.0, 0.0) : Math::Vec3.new(0.0, 1.0, 0.0)
                         n.cross(ref).normalized
                       else
                         ortho * (1.0 / len)
                       end

              w_sign = (n.cross(t).dot(tan2[v]) < 0.0) ? -1.0_f32 : 1.0_f32
              base = v * 16
              IO::ByteFormat::LittleEndian.encode(unit_t.x.to_f32, out_bytes[base, 4])
              IO::ByteFormat::LittleEndian.encode(unit_t.y.to_f32, out_bytes[base + 4, 4])
              IO::ByteFormat::LittleEndian.encode(unit_t.z.to_f32, out_bytes[base + 8, 4])
              IO::ByteFormat::LittleEndian.encode(w_sign, out_bytes[base + 12, 4])
            end

            prim.attributes["TANGENT"] = doc.append_accessor(
              out_bytes,
              AccessorView::FLOAT,
              vcount,
              "VEC4",
              target: AccessorView::ARRAY_BUFFER
            )
            primitives_updated += 1
            vertices_updated += vcount.to_i64
          end
        end

        if primitives_updated > 0
          Prune.apply(doc)
        end
        bytes_after = GraphRefs.document_payload_bytes(doc)

        TangentsReport.new(
          primitives_processed: primitives_processed,
          primitives_updated: primitives_updated,
          vertices_updated: vertices_updated,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          draco_primitives_skipped: draco_skipped
        )
      end
    end
  end
end
