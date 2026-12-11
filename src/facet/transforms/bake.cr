require "file_utils"
require "json"
require "path"
require "./bake/bvh"
require "./bake/rasterizer"

module Facet
  module Transforms
    struct BakeOptions
      getter maps : Array(String)
      getter size : Int32
      getter samples : Int32
      getter bias : Float64?
      getter distance : Float64?
      getter bleed : Int32
      getter uv_set : Int32
      getter material : String?
      getter? merge_materials : Bool
      getter? per_material : Bool
      getter format : String
      getter quality : Int32
      getter? lossless : Bool
      getter embed : Bool?
      getter maps_dir : String?
      getter? pack_orm : Bool
      getter roughness_path : String?
      getter metallic_path : String?
      getter default_roughness : UInt8?
      getter default_metallic : UInt8?
      getter normal_space : String
      getter curvature_strength : Float64
      getter ao_strength : Float64
      getter jobs : Int32?

      def initialize(
        @maps : Array(String) = ["ao"],
        @size : Int32 = 1024,
        @samples : Int32 = 32,
        @bias : Float64? = nil,
        @distance : Float64? = nil,
        @bleed : Int32 = 8,
        @uv_set : Int32 = 0,
        @material : String? = nil,
        @merge_materials : Bool = false,
        @per_material : Bool = false,
        @format : String = "png",
        @quality : Int32 = 90,
        @lossless : Bool = true,
        @embed : Bool? = nil,
        @maps_dir : String? = nil,
        @pack_orm : Bool = false,
        @roughness_path : String? = nil,
        @metallic_path : String? = nil,
        @default_roughness : UInt8? = nil,
        @default_metallic : UInt8? = nil,
        @normal_space : String = "tangent",
        @curvature_strength : Float64 = 1.0,
        @ao_strength : Float64 = 1.0,
        @jobs : Int32? = nil,
      )
      end
    end

    struct BakeMapOutput
      include JSON::Serializable

      getter map : String
      getter material : String
      getter material_index : Int32?
      getter path : String?
      getter? embedded : Bool
      getter image_index : Int32?
      getter width : Int32
      getter height : Int32
      getter mime_type : String
      getter byte_size : Int64

      def initialize(
        @map : String,
        @material : String,
        @material_index : Int32?,
        @path : String?,
        @embedded : Bool,
        @image_index : Int32?,
        @width : Int32,
        @height : Int32,
        @mime_type : String,
        @byte_size : Int64,
      )
      end
    end

    struct BakeReport
      include JSON::Serializable

      getter input : String
      getter output : String
      getter size : Int32
      getter samples : Int32
      getter bleed : Int32
      getter bias : Float64
      getter distance : Float64
      getter triangles_total : Int64
      getter triangles_baked : Int64
      getter texels_covered : Int64
      getter texels_bleed : Int64
      getter draco_primitives_skipped : Int32
      getter duration_ms : Float64
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter outputs : Array(BakeMapOutput)

      def initialize(
        @input : String,
        @output : String,
        @size : Int32,
        @samples : Int32,
        @bleed : Int32,
        @bias : Float64,
        @distance : Float64,
        @triangles_total : Int64,
        @triangles_baked : Int64,
        @texels_covered : Int64,
        @texels_bleed : Int64,
        @draco_primitives_skipped : Int32,
        @duration_ms : Float64,
        @bytes_before : Int64,
        @bytes_after : Int64,
        @outputs : Array(BakeMapOutput),
      )
      end
    end

    module Bake
      VALID_MAPS = {"ao", "curvature", "thickness", "bent_normal"}

      # World-space triangle with interpolated attributes and tangent frame for UV baking.
      struct BakeTriangle
        getter tri_id : Int32
        getter p0 : Math::Vec3
        getter p1 : Math::Vec3
        getter p2 : Math::Vec3
        getter geo_normal : Math::Vec3
        getter n0 : Math::Vec3
        getter n1 : Math::Vec3
        getter n2 : Math::Vec3
        getter tangent : Math::Vec3
        getter bitangent_up : Math::Vec3
        getter u0 : Math::Vec2
        getter u1 : Math::Vec2
        getter u2 : Math::Vec2
        getter c0 : Float64
        getter c1 : Float64
        getter c2 : Float64
        getter material_index : Int32?
        getter material_group : Int32

        def initialize(
          @tri_id : Int32,
          @p0 : Math::Vec3,
          @p1 : Math::Vec3,
          @p2 : Math::Vec3,
          @geo_normal : Math::Vec3,
          @n0 : Math::Vec3,
          @n1 : Math::Vec3,
          @n2 : Math::Vec3,
          @tangent : Math::Vec3,
          @bitangent_up : Math::Vec3,
          @u0 : Math::Vec2,
          @u1 : Math::Vec2,
          @u2 : Math::Vec2,
          @c0 : Float64,
          @c1 : Float64,
          @c2 : Float64,
          @material_index : Int32?,
          @material_group : Int32,
        )
        end

        def with_curvature(c0 : Float64, c1 : Float64, c2 : Float64) : BakeTriangle
          BakeTriangle.new(
            @tri_id, @p0, @p1, @p2, @geo_normal, @n0, @n1, @n2,
            @tangent, @bitangent_up, @u0, @u1, @u2, c0, c1, c2,
            @material_index, @material_group
          )
        end

        def with_material_group(group_id : Int32) : BakeTriangle
          BakeTriangle.new(
            @tri_id, @p0, @p1, @p2, @geo_normal, @n0, @n1, @n2,
            @tangent, @bitangent_up, @u0, @u1, @u2, @c0, @c1, @c2,
            @material_index, group_id
          )
        end
      end

      private struct RawBakeTriangle
        getter tri_id : Int32
        getter p0 : Math::Vec3
        getter p1 : Math::Vec3
        getter p2 : Math::Vec3
        getter geo_normal : Math::Vec3
        getter n0 : Math::Vec3
        getter n1 : Math::Vec3
        getter n2 : Math::Vec3
        getter tangent : Math::Vec3
        getter bitangent_up : Math::Vec3
        getter u0 : Math::Vec2
        getter u1 : Math::Vec2
        getter u2 : Math::Vec2
        getter material_index : Int32?

        def initialize(
          @tri_id : Int32,
          @p0 : Math::Vec3,
          @p1 : Math::Vec3,
          @p2 : Math::Vec3,
          @geo_normal : Math::Vec3,
          @n0 : Math::Vec3,
          @n1 : Math::Vec3,
          @n2 : Math::Vec3,
          @tangent : Math::Vec3,
          @bitangent_up : Math::Vec3,
          @u0 : Math::Vec2,
          @u1 : Math::Vec2,
          @u2 : Math::Vec2,
          @material_index : Int32?,
        )
        end
      end

      private struct TargetGroup
        getter group_id : Int32
        getter label : String
        getter slug : String
        getter material_indices : Array(Int32?)

        def initialize(@group_id : Int32, @label : String, @slug : String, @material_indices : Array(Int32?))
        end
      end

      private record WeldKey, x : Int64, y : Int64, z : Int64

      def self.normalize_maps(raw_maps : Array(String)) : Array(String)
        raise ValidationError.new("At least one bake map is required (ao, curvature, thickness, bent_normal)") if raw_maps.empty?

        out = [] of String
        raw_maps.each do |entry|
          entry.split(',').each do |token|
            norm = token.strip.downcase.gsub('-', '_')
            next if norm.empty?
            case norm
            when "all"
              {"ao", "curvature", "thickness", "bent_normal"}.each { |m| out << m unless out.includes?(m) }
            when "ao", "occlusion", "ambient_occlusion"
              out << "ao" unless out.includes?("ao")
            when "curvature", "curv"
              out << "curvature" unless out.includes?("curvature")
            when "thickness", "thick"
              out << "thickness" unless out.includes?("thickness")
            when "bent_normal", "bentnormal"
              out << "bent_normal" unless out.includes?("bent_normal")
            else
              raise ValidationError.new("Unsupported bake map '#{token.strip}' (expected ao, curvature, thickness, bent_normal, or all)")
            end
          end
        end

        raise ValidationError.new("At least one bake map is required (ao, curvature, thickness, bent_normal)") if out.empty?
        out
      end

      def self.run(
        input_path : String,
        output_path : String,
        options : BakeOptions = BakeOptions.new,
      ) : BakeReport
        doc = Document.load(input_path, strict: true)
        file_bytes = File.size(input_path).to_i64
        report = apply(doc, options, output_path: output_path, input_label: input_path, input_bytes: file_bytes)

        ext = File.extname(output_path).downcase
        if ext == ".glb" || ext == ".gltf"
          keep_ext = options.embed == false
          out_bytes = Packer.save_document(doc, output_path, keep_external_images: keep_ext)
          return BakeReport.new(
            input: report.input,
            output: report.output,
            size: report.size,
            samples: report.samples,
            bleed: report.bleed,
            bias: report.bias,
            distance: report.distance,
            triangles_total: report.triangles_total,
            triangles_baked: report.triangles_baked,
            texels_covered: report.texels_covered,
            texels_bleed: report.texels_bleed,
            draco_primitives_skipped: report.draco_primitives_skipped,
            duration_ms: report.duration_ms,
            bytes_before: file_bytes,
            bytes_after: out_bytes,
            outputs: report.outputs
          )
        end

        report
      end

      def self.apply(
        doc : Document,
        options : BakeOptions = BakeOptions.new,
        output_path : String? = nil,
        input_label : String? = nil,
        input_bytes : Int64? = nil,
      ) : BakeReport
        started = Time.instant
        maps = normalize_maps(options.maps)
        validate_options!(options)

        root = doc.root
        in_name = input_label || doc.source_path || "<memory>"
        bytes_before = input_bytes || GraphRefs.document_payload_bytes(doc)

        out_str = output_path || in_name
        out_ext = output_path ? File.extname(output_path).downcase : ""
        out_is_gltf = out_ext == ".glb" || out_ext == ".gltf"
        embed_mode = if (e = options.embed).nil?
                       output_path.nil? || out_is_gltf
                     else
                       e
                     end
        attach_to_doc = out_is_gltf || options.embed == true

        img_fmt = ImageFormat.parse(options.format, allow_ktx2: false)
        if img_fmt.jpeg?
          raise ValidationError.new("Unsupported bake image format '#{options.format}' (expected png or webp)")
        end
        if img_fmt.webp? && !NativeImage.has_libwebp?
          raise ValidationError.new("WebP encoding requires libwebp support")
        end

        need_ao = maps.includes?("ao") || options.pack_orm?
        need_curv = maps.includes?("curvature")
        need_thick = maps.includes?("thickness")
        need_bent = maps.includes?("bent_normal")
        need_rays = need_ao || need_thick || need_bent

        ray_tris, raw_bake_tris, scene_aabb, draco_skipped = extract_scene_geometry(doc, root, options.uv_set)
        if ray_tris.empty?
          raise ValidationError.new("Document contains no triangle geometry for baking")
        end
        if raw_bake_tris.empty?
          raise ValidationError.new("Document contains no triangle primitives with TEXCOORD_#{options.uv_set} UVs for baking")
        end

        diag = scene_aabb.empty? ? 1.0 : ::Math.max(1e-4, scene_aabb.size.length)
        eff_bias = options.bias || ::Math.max(1e-6, diag * 1e-4)
        eff_dist = options.distance || ::Math.max(1e-3, diag * 0.5)
        eff_thick_dist = options.distance || ::Math.max(1e-3, diag)

        bvh = need_rays ? BVH.new(ray_tris) : BVH.new([] of RayTri)

        raw_with_curv = if need_curv
                          compute_curvature_triangles(raw_bake_tris, diag, options.curvature_strength)
                        else
                          raw_bake_tris.map do |rt|
                            BakeTriangle.new(
                              rt.tri_id, rt.p0, rt.p1, rt.p2, rt.geo_normal,
                              rt.n0, rt.n1, rt.n2, rt.tangent, rt.bitangent_up,
                              rt.u0, rt.u1, rt.u2, 0.5, 0.5, 0.5,
                              rt.material_index, 0
                            )
                          end
                        end

        # Filter by --material if specified and group targets into non-overlapping bake passes
        bake_tris_base = filter_bake_triangles_by_material(raw_with_curv, root, options.material)
        if bake_tris_base.empty?
          raise ValidationError.new("No UV triangle primitives matched material '#{options.material}'")
        end

        groups, grouped_tris = group_bake_targets(bake_tris_base, root, options)

        # Build fast lookup from tri_id -> BakeTriangle
        max_tri_id = grouped_tris.max_of(&.tri_id)
        tri_lookup = Array(BakeTriangle?).new(max_tri_id + 1, nil)
        grouped_tris.each { |bt| tri_lookup[bt.tri_id] = bt }

        stem = derive_stem(in_name, output_path, out_is_gltf)
        disk_dir = resolve_disk_dir(output_path, out_is_gltf, options.maps_dir)
        rough_ext_img = options.roughness_path.try { |p| load_raster_for_orm(p) }
        metal_ext_img = options.metallic_path.try { |p| load_raster_for_orm(p) }

        size = options.size
        jobs = options.jobs || Parallel.default_jobs
        tangent_space = options.normal_space.downcase != "world"

        total_covered = 0_i64
        total_bleed = 0_i64
        baked_outputs = [] of BakeMapOutput
        attached_occlusion_tex_idx = Hash(Int32?, Int32).new
        attached_orm_tex_idx = Hash(Int32?, Int32).new
        new_buffers = doc.buffers.dup
        views = root.buffer_views ||= [] of Schema::BufferView
        images = root.images ||= [] of Schema::Image
        textures = root.textures ||= [] of Schema::Texture
        multi_group = groups.size > 1

        groups.each do |grp|
          gbuf, covered = UvRasterizer.rasterize(grouped_tris, size, size, target_group: grp.group_id)
          next if covered == 0_i64
          total_covered += covered

          ao_buf = need_ao ? make_solid_rgba(size, 255_u8, 255_u8, 255_u8) : nil
          curv_buf = need_curv ? make_solid_rgba(size, 128_u8, 128_u8, 128_u8) : nil
          thick_buf = need_thick ? make_solid_rgba(size, 255_u8, 255_u8, 255_u8) : nil
          bent_buf = need_bent ? make_solid_rgba(size, 128_u8, 128_u8, 255_u8) : nil

          bake_gbuffer_parallel(
            gbuf: gbuf,
            tri_lookup: tri_lookup,
            bvh: bvh,
            width: size,
            height: size,
            samples: options.samples,
            bias: eff_bias,
            ao_dist: eff_dist,
            thick_dist: eff_thick_dist,
            tangent_space: tangent_space,
            ao_buf: ao_buf,
            curv_buf: curv_buf,
            thick_buf: thick_buf,
            bent_buf: bent_buf,
            jobs: jobs
          )

          bleed_px = options.bleed
          group_bleed_recorded = false
          if bleed_px > 0
            [
              {ao_buf, false},
              {curv_buf, false},
              {thick_buf, false},
              {bent_buf, true},
            ].each do |(buf, norm_flag)|
              next unless b = buf
              dilated = UvRasterizer.dilate_with_mask(b, gbuf, size, size, bleed_px, normalize_normals: norm_flag)
              unless group_bleed_recorded
                total_bleed += dilated
                group_bleed_recorded = true
              end
            end
          end

          prefix = multi_group ? "#{stem}_#{grp.slug}" : stem
          primary_mat_idx = grp.material_indices.first? || nil

          # Pack ORM if requested (combining baked AO -> R with existing or fallback roughness/metallic -> G, B)
          orm_buf : Bytes? = nil
          merged_existing_mr = false
          if options.pack_orm? && (ab = ao_buf)
            orm_buf, merged_existing_mr = build_orm_buffer(
              ao_buf: ab,
              size: size,
              doc: doc,
              root: root,
              material_indices: grp.material_indices,
              rough_ext: rough_ext_img,
              metal_ext: metal_ext_img,
              default_roughness: options.default_roughness,
              default_metallic: options.default_metallic
            )
          end

          # Emit requested individual maps
          maps.each do |map_name|
            buf = case map_name
                  when "ao"          then ao_buf
                  when "curvature"   then curv_buf
                  when "thickness"   then thick_buf
                  when "bent_normal" then bent_buf
                  end
            next unless buf

            # If pack_orm is enabled and attaching to glTF, ORM carries AO into the material;
            # skip writing an unreferenced standalone _ao file/image.
            if map_name == "ao" && options.pack_orm? && attach_to_doc
              next
            end

            img_name = "#{prefix}_#{map_name}"
            encoded = encode_baked_rgba(buf, size, img_fmt, options.quality, options.lossless?)

            if map_name == "ao" && !options.pack_orm? && attach_to_doc
              if embed_mode
                tex_idx, img_idx = append_embedded_texture!(
                  root, new_buffers, views, images, textures, encoded, img_name, img_fmt.mime_type
                )
                grp.material_indices.each { |mi| attached_occlusion_tex_idx[mi] = tex_idx }
                baked_outputs << BakeMapOutput.new(
                  map: "ao",
                  material: grp.label,
                  material_index: primary_mat_idx,
                  path: nil,
                  embedded: true,
                  image_index: img_idx,
                  width: size,
                  height: size,
                  mime_type: img_fmt.mime_type,
                  byte_size: encoded.size.to_i64
                )
              else
                dest_dir = disk_dir || "."
                file_path = write_baked_file(dest_dir, "#{img_name}#{img_fmt.extension}", encoded)
                rel_uri = relative_uri_from_doc(output_path, file_path)
                tex_idx, img_idx = append_external_texture!(
                  root, images, textures, rel_uri, img_name, img_fmt.mime_type
                )
                grp.material_indices.each { |mi| attached_occlusion_tex_idx[mi] = tex_idx }
                baked_outputs << BakeMapOutput.new(
                  map: "ao",
                  material: grp.label,
                  material_index: primary_mat_idx,
                  path: file_path,
                  embedded: false,
                  image_index: img_idx,
                  width: size,
                  height: size,
                  mime_type: img_fmt.mime_type,
                  byte_size: encoded.size.to_i64
                )
              end
            elsif dir = disk_dir
              file_path = write_baked_file(dir, "#{img_name}#{img_fmt.extension}", encoded)
              baked_outputs << BakeMapOutput.new(
                map: map_name,
                material: grp.label,
                material_index: primary_mat_idx,
                path: file_path,
                embedded: false,
                image_index: nil,
                width: size,
                height: size,
                mime_type: img_fmt.mime_type,
                byte_size: encoded.size.to_i64
              )
            end
          end

          if ob = orm_buf
            img_name = "#{prefix}_orm"
            encoded = encode_baked_rgba(ob, size, img_fmt, options.quality, options.lossless?)
            if attach_to_doc
              if embed_mode
                tex_idx, img_idx = append_embedded_texture!(
                  root, new_buffers, views, images, textures, encoded, img_name, img_fmt.mime_type
                )
                grp.material_indices.each do |mi|
                  attached_occlusion_tex_idx[mi] = tex_idx
                  attached_orm_tex_idx[mi] = tex_idx
                end
                baked_outputs << BakeMapOutput.new(
                  map: "orm",
                  material: grp.label,
                  material_index: primary_mat_idx,
                  path: nil,
                  embedded: true,
                  image_index: img_idx,
                  width: size,
                  height: size,
                  mime_type: img_fmt.mime_type,
                  byte_size: encoded.size.to_i64
                )
              else
                dest_dir = disk_dir || "."
                file_path = write_baked_file(dest_dir, "#{img_name}#{img_fmt.extension}", encoded)
                rel_uri = relative_uri_from_doc(output_path, file_path)
                tex_idx, img_idx = append_external_texture!(
                  root, images, textures, rel_uri, img_name, img_fmt.mime_type
                )
                grp.material_indices.each do |mi|
                  attached_occlusion_tex_idx[mi] = tex_idx
                  attached_orm_tex_idx[mi] = tex_idx
                end
                baked_outputs << BakeMapOutput.new(
                  map: "orm",
                  material: grp.label,
                  material_index: primary_mat_idx,
                  path: file_path,
                  embedded: false,
                  image_index: img_idx,
                  width: size,
                  height: size,
                  mime_type: img_fmt.mime_type,
                  byte_size: encoded.size.to_i64
                )
              end
            elsif dir = disk_dir
              file_path = write_baked_file(dir, "#{img_name}#{img_fmt.extension}", encoded)
              baked_outputs << BakeMapOutput.new(
                map: "orm",
                material: grp.label,
                material_index: primary_mat_idx,
                path: file_path,
                embedded: false,
                image_index: nil,
                width: size,
                height: size,
                mime_type: img_fmt.mime_type,
                byte_size: encoded.size.to_i64
              )
            end

            # If no pre-existing MR texture existed and we baked scalar factors into G/B,
            # normalize factors to 1.0 when attaching ORM to glTF materials.
            if attach_to_doc && !merged_existing_mr
              normalize_material_mr_factors!(root, grp.material_indices)
            end
          end
        end

        if attach_to_doc && (!attached_occlusion_tex_idx.empty? || !attached_orm_tex_idx.empty?)
          doc.buffers = new_buffers
          assign_textures_to_materials!(
            root,
            attached_occlusion_tex_idx,
            attached_orm_tex_idx,
            options.uv_set,
            options.ao_strength
          )
          Schema::Extensions.sync_root_texture_extensions!(root)
          Prune.apply(doc)
        end

        bytes_after = GraphRefs.document_payload_bytes(doc)
        elapsed_ms = (Time.instant - started).total_milliseconds.round(2)

        BakeReport.new(
          input: in_name,
          output: out_str,
          size: size,
          samples: options.samples,
          bleed: options.bleed,
          bias: eff_bias,
          distance: eff_dist,
          triangles_total: ray_tris.size.to_i64,
          triangles_baked: grouped_tris.size.to_i64,
          texels_covered: total_covered,
          texels_bleed: total_bleed,
          draco_primitives_skipped: draco_skipped,
          duration_ms: elapsed_ms,
          bytes_before: bytes_before,
          bytes_after: bytes_after,
          outputs: baked_outputs
        )
      end

      private def self.validate_options!(options : BakeOptions) : Nil
        if options.size < 8 || options.size > 8192
          raise ValidationError.new("Bake --size must be between 8 and 8192 (got #{options.size})")
        end
        if options.samples < 1
          raise ValidationError.new("Bake --samples must be >= 1 (got #{options.samples})")
        end
        if options.bleed < 0
          raise ValidationError.new("Bake --bleed must be >= 0 (got #{options.bleed})")
        end
        if options.uv_set < 0
          raise ValidationError.new("Bake --uv-set must be >= 0 (got #{options.uv_set})")
        end
        if b = options.bias
          raise ValidationError.new("Bake --bias must be >= 0.0 (got #{b})") if b < 0.0 || !b.finite?
        end
        if d = options.distance
          raise ValidationError.new("Bake --distance must be > 0.0 (got #{d})") if d <= 0.0 || !d.finite?
        end
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end
        if options.curvature_strength <= 0.0 || !options.curvature_strength.finite?
          raise ValidationError.new("Bake --curvature-strength must be > 0.0 (got #{options.curvature_strength})")
        end
        if options.ao_strength < 0.0 || options.ao_strength > 1.0 || !options.ao_strength.finite?
          raise ValidationError.new("Bake --ao-strength must be between 0.0 and 1.0 (got #{options.ao_strength})")
        end
        ns = options.normal_space.downcase
        unless ns == "tangent" || ns == "world"
          raise ValidationError.new("Unsupported --normal-space '#{options.normal_space}' (expected tangent or world)")
        end
      end

      private def self.extract_scene_geometry(
        doc : Document,
        root : Schema::Root,
        uv_set : Int32,
      ) : {Array(RayTri), Array(RawBakeTriangle), Math::AABB, Int32}
        meshes = root.meshes || [] of Schema::Mesh
        nodes = root.nodes || [] of Schema::Node
        mesh_mats = MeshAnalyzer.mesh_world_matrices(root, meshes.size)

        ray_tris = [] of RayTri
        raw_bake = [] of RawBakeTriangle
        aabb = Math::AABB.empty
        draco_skipped = 0
        uv_attr = "TEXCOORD_#{uv_set}"

        meshes.each_with_index do |mesh, m_idx|
          mats = nodes.empty? ? [Math::Mat4.identity] : (mesh_mats[m_idx]? || [] of Math::Mat4)
          mats.each do |wmat|
            neg_det = wmat.det3x3 < 0.0

            mesh.primitives.each do |prim|
              if Schema::Extensions.draco_primitive?(prim)
                draco_skipped += 1
                next
              end
              next if Schema::Extensions.gaussian_splat_primitive?(prim)
              next unless prim.mode.nil? || prim.mode == 4

              pos_acc = prim.attributes["POSITION"]?
              next unless pos_acc
              pos_view = doc.accessor_view(pos_acc)
              next unless pos_view && pos_view.count > 0

              vcount = pos_view.count
              world_pos = Array(Math::Vec3).new(vcount) do |vi|
                wp = wmat.transform_point(pos_view.read_vec3(vi))
                aabb = aabb.expand(wp)
                wp
              end

              norm_view = prim.attributes["NORMAL"]?.try { |id| doc.accessor_view(id) }
              world_norm = if nv = norm_view
                             if nv.count == vcount
                               Array(Math::Vec3).new(vcount) { |vi| wmat.transform_normal(nv.read_vec3(vi)) }
                             end
                           end

              tan_view = prim.attributes["TANGENT"]?.try { |id| doc.accessor_view(id) }
              world_tan = if tv = tan_view
                            if tv.count == vcount
                              Array({Math::Vec3, Float64}).new(vcount) do |vi|
                                t4 = tv.read_vec4(vi)
                                wt = wmat.transform_direction(Math::Vec3.new(t4.x, t4.y, t4.z)).normalized
                                {wt, t4.w}
                              end
                            end
                          end

              uv_view = prim.attributes[uv_attr]?.try { |id| doc.accessor_view(id) }
              uvs = if uvv = uv_view
                      if uvv.count == vcount
                        Array(Math::Vec2).new(vcount) { |vi| uvv.read_vec2(vi) }
                      end
                    end

              idx_view = prim.indices.try { |id| doc.accessor_view(id) }
              tri_count = idx_view ? (idx_view.count // 3) : (vcount // 3)

              tri_count.times do |ti|
                i0, i1, i2 = if iv = idx_view
                               {
                                 iv.read_index(ti * 3).to_i32,
                                 iv.read_index(ti * 3 + 1).to_i32,
                                 iv.read_index(ti * 3 + 2).to_i32,
                               }
                             else
                               base = ti * 3
                               {base, base + 1, base + 2}
                             end
                next if i0 < 0 || i0 >= vcount || i1 < 0 || i1 >= vcount || i2 < 0 || i2 >= vcount

                p0 = world_pos[i0]
                p1 = world_pos[i1]
                p2 = world_pos[i2]
                next unless finite_vec3?(p0) && finite_vec3?(p1) && finite_vec3?(p2)

                e1 = p1 - p0
                e2 = p2 - p0
                raw_cross = neg_det ? e2.cross(e1) : e1.cross(e2)
                face_len = raw_cross.length
                next if face_len < 1e-14

                geo_n = raw_cross * (1.0 / face_len)
                tri_id = ray_tris.size
                ray_tris << RayTri.new(p0, e1, e2, tri_id)

                next unless u_arr = uvs
                u0 = u_arr[i0]
                u1 = u_arr[i1]
                u2 = u_arr[i2]
                next unless u0.x.finite? && u0.y.finite? && u1.x.finite? && u1.y.finite? && u2.x.finite? && u2.y.finite?

                n0, n1, n2 = if wn = world_norm
                               {
                                 safe_normal(wn[i0], geo_n),
                                 safe_normal(wn[i1], geo_n),
                                 safe_normal(wn[i2], geo_n),
                               }
                             else
                               {geo_n, geo_n, geo_n}
                             end

                tri_t, tri_b_up = compute_triangle_tangent_frame(
                  p0, p1, p2, u0, u1, u2, geo_n,
                  world_tan ? world_tan[i0] : nil
                )

                raw_bake << RawBakeTriangle.new(
                  tri_id: tri_id,
                  p0: p0,
                  p1: p1,
                  p2: p2,
                  geo_normal: geo_n,
                  n0: n0,
                  n1: n1,
                  n2: n2,
                  tangent: tri_t,
                  bitangent_up: tri_b_up,
                  u0: u0,
                  u1: u1,
                  u2: u2,
                  material_index: prim.material
                )
              end
            end
          end
        end

        {ray_tris, raw_bake, aabb, draco_skipped}
      end

      @[AlwaysInline]
      private def self.finite_vec3?(v : Math::Vec3) : Bool
        v.x.finite? && v.y.finite? && v.z.finite?
      end

      @[AlwaysInline]
      private def self.safe_normal(n : Math::Vec3, fallback : Math::Vec3) : Math::Vec3
        len = n.length
        len > 1e-8 ? (n * (1.0 / len)) : fallback
      end

      private def self.compute_triangle_tangent_frame(
        p0 : Math::Vec3,
        p1 : Math::Vec3,
        p2 : Math::Vec3,
        u0 : Math::Vec2,
        u1 : Math::Vec2,
        u2 : Math::Vec2,
        n : Math::Vec3,
        vert_tan : {Math::Vec3, Float64}?,
      ) : {Math::Vec3, Math::Vec3}
        dp1 = p1 - p0
        dp2 = p2 - p0
        du1 = u1.x - u0.x
        dv1 = u1.y - u0.y
        du2 = u2.x - u0.x
        dv2 = u2.y - u0.y

        denom = du1 * dv2 - du2 * dv1
        if denom.abs >= 1e-12
          r = 1.0 / denom
          raw_t = (dp1 * dv2 - dp2 * dv1) * r
          # Image Y points up (-v), matching OpenGL/Godot normal map convention.
          raw_b_up = (dp1 * du2 - dp2 * du1) * r

          ortho_t = raw_t - n * n.dot(raw_t)
          if ortho_t.length > 1e-8
            t = ortho_t.normalized
            ortho_b = raw_b_up - n * n.dot(raw_b_up) - t * t.dot(raw_b_up)
            b_up = ortho_b.length > 1e-8 ? ortho_b.normalized : n.cross(t).normalized
            return {t, b_up}
          end
        end

        if vt = vert_tan
          ortho_t = vt[0] - n * n.dot(vt[0])
          if ortho_t.length > 1e-8
            t = ortho_t.normalized
            b_up = (n.cross(t) * (-vt[1])).normalized
            return {t, b_up}
          end
        end

        ref = n.x.abs < 0.9 ? Math::Vec3.new(1.0, 0.0, 0.0) : Math::Vec3.new(0.0, 1.0, 0.0)
        t = n.cross(ref).normalized
        b_up = n.cross(t).normalized
        {t, b_up}
      end

      private def self.filter_bake_triangles_by_material(
        tris : Array(BakeTriangle),
        root : Schema::Root,
        material_filter : String?,
      ) : Array(BakeTriangle)
        return tris unless filt = material_filter
        materials = root.materials || [] of Schema::Material

        if idx_val = filt.to_i32?
          return tris.select { |t| t.material_index == idx_val }
        end

        needle = filt.downcase
        tris.select do |t|
          if mi = t.material_index
            if mi >= 0 && mi < materials.size
              mname = (materials[mi].name || "material_#{mi}").downcase
              mname == needle || mname.includes?(needle) || Glob.match?(needle, mname)
            else
              false
            end
          else
            false
          end
        end
      end

      # Computes welded 1-ring dihedral curvature combined with smooth vertex normal divergence.
      private def self.compute_curvature_triangles(
        tris : Array(RawBakeTriangle),
        diag : Float64,
        strength : Float64,
      ) : Array(BakeTriangle)
        tol = ::Math.max(1e-6, diag * 1e-5)
        inv_tol = 1.0 / tol

        weld_map = Hash(WeldKey, Int32).new
        w_pos = [] of Math::Vec3
        w_norm_accum = [] of Math::Vec3
        w_neighbors = [] of Array({Int32, Math::Vec3, Math::Vec3}) # {nbr_vid, n_self, n_nbr}

        get_vid = ->(p : Math::Vec3) : Int32 do
          key = WeldKey.new(
            (p.x * inv_tol).round.to_i64,
            (p.y * inv_tol).round.to_i64,
            (p.z * inv_tol).round.to_i64
          )
          if existing = weld_map[key]?
            existing
          else
            vid = w_pos.size
            w_pos << p
            w_norm_accum << Math::Vec3.new
            w_neighbors << [] of {Int32, Math::Vec3, Math::Vec3}
            weld_map[key] = vid
            vid
          end
        end

        tri_vids = Array({Int32, Int32, Int32}).new(tris.size)
        tris.each do |rt|
          v0 = get_vid.call(rt.p0)
          v1 = get_vid.call(rt.p1)
          v2 = get_vid.call(rt.p2)
          tri_vids << {v0, v1, v2}

          area_vec = (rt.p1 - rt.p0).cross(rt.p2 - rt.p0)
          face_n = safe_normal(rt.n0 + rt.n1 + rt.n2, rt.geo_normal)
          area_n = face_n * area_vec.length
          w_norm_accum[v0] = w_norm_accum[v0] + area_n
          w_norm_accum[v1] = w_norm_accum[v1] + area_n
          w_norm_accum[v2] = w_norm_accum[v2] + area_n

          if v0 != v1
            w_neighbors[v0] << {v1, rt.n0, rt.n1}
            w_neighbors[v1] << {v0, rt.n1, rt.n0}
          end
          if v1 != v2
            w_neighbors[v1] << {v2, rt.n1, rt.n2}
            w_neighbors[v2] << {v1, rt.n2, rt.n1}
          end
          if v2 != v0
            w_neighbors[v2] << {v0, rt.n2, rt.n0}
            w_neighbors[v0] << {v2, rt.n0, rt.n2}
          end
        end

        w_normals = Array(Math::Vec3).new(w_pos.size) do |vid|
          acc = w_norm_accum[vid]
          acc.length > 1e-12 ? acc.normalized : Math::Vec3.new(0.0, 0.0, 1.0)
        end

        vert_curv = Array(Float64).new(w_pos.size, 0.5)
        w_pos.size.times do |vid|
          nbrs = w_neighbors[vid]
          next if nbrs.empty?

          p_self = w_pos[vid]
          n_welded = w_normals[vid]
          sum_k = 0.0
          cnt = 0

          nbrs.each do |(nbr_id, n_self, n_nbr)|
            d = w_pos[nbr_id] - p_self
            d_len = d.length
            next if d_len < 1e-12
            d_hat = d * (1.0 / d_len)

            # Geometric 1-ring curvature: -(d_hat . N) > 0 for convex, < 0 for concave
            k_geom = -d_hat.dot(n_welded)
            # Shading normal divergence across the edge (captures smooth-normal low-poly bevels)
            k_norm = 0.5 * (n_nbr - n_self).dot(d_hat)
            sum_k += (k_geom.abs > 1e-5 ? k_geom : k_norm)
            cnt += 1
          end

          if cnt > 0
            k_avg = sum_k / cnt.to_f64
            vert_curv[vid] = (0.5 + 0.5 * ::Math.tanh(k_avg * 1.5 * strength)).clamp(0.0, 1.0)
          end
        end

        Array(BakeTriangle).new(tris.size) do |i|
          rt = tris[i]
          v0, v1, v2 = tri_vids[i]
          BakeTriangle.new(
            rt.tri_id, rt.p0, rt.p1, rt.p2, rt.geo_normal,
            rt.n0, rt.n1, rt.n2, rt.tangent, rt.bitangent_up,
            rt.u0, rt.u1, rt.u2, vert_curv[v0], vert_curv[v1], vert_curv[v2],
            rt.material_index, 0
          )
        end
      end

      private def self.group_bake_targets(
        tris : Array(BakeTriangle),
        root : Schema::Root,
        options : BakeOptions,
      ) : {Array(TargetGroup), Array(BakeTriangle)}
        materials = root.materials || [] of Schema::Material
        distinct_mats = tris.map(&.material_index).uniq!

        if options.merge_materials? || distinct_mats.size <= 1
          mi = distinct_mats.first? || nil
          lbl = material_label(mi, materials)
          grp = TargetGroup.new(0, lbl, sanitize_slug(lbl), distinct_mats)
          return {[grp], tris.map(&.with_material_group(0))}
        end

        split_per_mat = options.per_material? || cross_material_uv_overlap?(tris)
        if !split_per_mat
          grp = TargetGroup.new(0, "(merged)", "merged", distinct_mats)
          return {[grp], tris.map(&.with_material_group(0))}
        end

        used_slugs = Set(String).new
        mat_to_gid = Hash(Int32?, Int32).new
        groups = [] of TargetGroup

        sorted_mats = distinct_mats.sort_by { |mi| mi || -1 }
        sorted_mats.each do |mi|
          gid = groups.size
          mat_to_gid[mi] = gid
          lbl = material_label(mi, materials)
          base_slug = sanitize_slug(lbl)
          slug = base_slug
          suffix = 2
          while used_slugs.includes?(slug)
            slug = "#{base_slug}_#{suffix}"
            suffix += 1
          end
          used_slugs << slug
          groups << TargetGroup.new(gid, lbl, slug, [mi])
        end

        grouped = tris.map { |t| t.with_material_group(mat_to_gid[t.material_index]) }
        {groups, grouped}
      end

      private def self.cross_material_uv_overlap?(tris : Array(BakeTriangle)) : Bool
        grid_n = 128
        owner = Slice(Int32).new(grid_n * grid_n, -1)
        scale = grid_n.to_f64

        tris.each do |tri|
          mat_key = (tri.material_index || -1) + 10
          ax = tri.u0.x * scale
          ay = tri.u0.y * scale
          bx = tri.u1.x * scale
          by = tri.u1.y * scale
          cx = tri.u2.x * scale
          cy = tri.u2.y * scale

          area2 = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
          next if area2.abs < 1e-6

          if area2 < 0.0
            bx, cx = cx, bx
            by, cy = cy, by
          end

          min_x = ::Math.max(0, ::Math.min(ax, ::Math.min(bx, cx)).floor.to_i32)
          max_x = ::Math.min(grid_n - 1, ::Math.max(ax, ::Math.max(bx, cx)).floor.to_i32)
          min_y = ::Math.max(0, ::Math.min(ay, ::Math.min(by, cy)).floor.to_i32)
          max_y = ::Math.min(grid_n - 1, ::Math.max(ay, ::Math.max(by, cy)).floor.to_i32)
          next if min_x > max_x || min_y > max_y

          dx01, dy01 = bx - ax, by - ay
          dx12, dy12 = cx - bx, cy - by
          dx20, dy20 = ax - cx, ay - cy

          (min_y..max_y).each do |py|
            fy = py.to_f64 + 0.5
            row_off = py * grid_n
            (min_x..max_x).each do |px|
              fx = px.to_f64 + 0.5
              next unless dx01 * (fy - ay) - dy01 * (fx - ax) >= 0.0
              next unless dx12 * (fy - by) - dy12 * (fx - bx) >= 0.0
              next unless dx20 * (fy - cy) - dy20 * (fx - cx) >= 0.0

              cell = row_off + px
              prev = owner[cell]
              if prev == -1
                owner[cell] = mat_key
              elsif prev != mat_key
                return true
              end
            end
          end
        end

        false
      end

      private def self.bake_gbuffer_parallel(
        gbuf : Slice(GEntry),
        tri_lookup : Array(BakeTriangle?),
        bvh : BVH,
        width : Int32,
        height : Int32,
        samples : Int32,
        bias : Float64,
        ao_dist : Float64,
        thick_dist : Float64,
        tangent_space : Bool,
        ao_buf : Bytes?,
        curv_buf : Bytes?,
        thick_buf : Bytes?,
        bent_buf : Bytes?,
        jobs : Int32,
      ) : Nil
        band_rows = ::Math.max(1, height // ::Math.max(1, jobs * 4))
        bands = [] of {Int32, Int32}
        y = 0
        while y < height
          y_end = ::Math.min(height, y + band_rows)
          bands << {y, y_end}
          y = y_end
        end

        Parallel.map(bands, jobs: jobs) do |(row_start, row_end)|
          (row_start...row_end).each do |py|
            row_off = py * width
            width.times do |px|
              cell = row_off + px
              ge = gbuf[cell]
              next if ge.cov == UvRasterizer::COV_EMPTY

              tri = tri_lookup[ge.tri_id]
              next unless tri

              b0 = ge.b0.to_f64
              b1 = ge.b1.to_f64
              b2 = ge.b2.to_f64

              if cb = curv_buf
                c_val = (tri.c0 * b0 + tri.c1 * b1 + tri.c2 * b2).clamp(0.0, 1.0)
                c_u8 = (c_val * 255.0).round.to_u8
                off = cell * 4
                cb[off] = c_u8
                cb[off + 1] = c_u8
                cb[off + 2] = c_u8
                cb[off + 3] = 255_u8
              end

              next if ao_buf.nil? && thick_buf.nil? && bent_buf.nil?

              pos = tri.p0 * b0 + tri.p1 * b1 + tri.p2 * b2
              interp_n = tri.n0 * b0 + tri.n1 * b1 + tri.n2 * b2
              shading_n = interp_n.length > 1e-8 ? interp_n.normalized : tri.geo_normal
              geo_n = tri.geo_normal

              # Deterministic Cranley-Patterson pixel jitter hash
              h_u, h_phi = pixel_hash2(px, py)

              if ao_buf || bent_buf
                u_ax, v_ax = build_onb(shading_n)
                origin = pos + geo_n * bias
                unoccluded = 0
                bent_sum = Math::Vec3.new

                samples.times do |si|
                  dir = sample_cosine_hemisphere(si, samples, h_u, h_phi, u_ax, v_ax, shading_n)
                  # Ensure ray does not dip below the physical geometric triangle plane
                  if dir.dot(geo_n) <= 0.0
                    unoccluded += 1
                    bent_sum = bent_sum + dir if bent_buf
                    next
                  end
                  if bvh.any_hit?(origin, dir, 1e-6, ao_dist, ignore_tri_id: tri.tri_id)
                    next
                  end
                  unoccluded += 1
                  bent_sum = bent_sum + dir if bent_buf
                end

                if ab = ao_buf
                  ao_val = unoccluded.to_f64 / samples.to_f64
                  ao_u8 = (ao_val.clamp(0.0, 1.0) * 255.0).round.to_u8
                  off = cell * 4
                  ab[off] = ao_u8
                  ab[off + 1] = ao_u8
                  ab[off + 2] = ao_u8
                  ab[off + 3] = 255_u8
                end

                if bb = bent_buf
                  bent_w = bent_sum.length > 1e-8 ? bent_sum.normalized : shading_n
                  encoded_n = if tangent_space
                                tri_t = tri.tangent
                                tri_b = tri.bitangent_up
                                # Project onto pixel orthonormal frame (T, B_up, shading_n)
                                ortho_t = tri_t - shading_n * shading_n.dot(tri_t)
                                ot = ortho_t.length > 1e-8 ? ortho_t.normalized : u_ax
                                ortho_b = tri_b - shading_n * shading_n.dot(tri_b) - ot * ot.dot(tri_b)
                                ob = ortho_b.length > 1e-8 ? ortho_b.normalized : shading_n.cross(ot).normalized
                                Math::Vec3.new(
                                  bent_w.dot(ot),
                                  bent_w.dot(ob),
                                  bent_w.dot(shading_n)
                                ).normalized
                              else
                                bent_w
                              end
                  off = cell * 4
                  bb[off] = ((encoded_n.x * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
                  bb[off + 1] = ((encoded_n.y * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
                  bb[off + 2] = ((encoded_n.z * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round.to_u8
                  bb[off + 3] = 255_u8
                end
              end

              if tb = thick_buf
                inv_n = shading_n * -1.0
                inv_geo = geo_n * -1.0
                tu_ax, tv_ax = build_onb(inv_n)
                inward_bias = ::Math.min(bias, thick_dist * 0.01)
                in_origin = pos + inv_geo * inward_bias
                thick_sum = 0.0
                inv_dist = 1.0 / thick_dist

                samples.times do |si|
                  # Keep cone slightly away from grazing 90-degree surface coplanar hits
                  dir = sample_cosine_cone(si, samples, h_u, h_phi, 0.85, tu_ax, tv_ax, inv_n)
                  if hit = bvh.closest_hit(in_origin, dir, inward_bias * 0.5, thick_dist, ignore_tri_id: tri.tri_id)
                    thick_sum += (hit.t * inv_dist).clamp(0.0, 1.0)
                  else
                    thick_sum += 1.0
                  end
                end

                t_val = (thick_sum / samples.to_f64).clamp(0.0, 1.0)
                t_u8 = (t_val * 255.0).round.to_u8
                off = cell * 4
                tb[off] = t_u8
                tb[off + 1] = t_u8
                tb[off + 2] = t_u8
                tb[off + 3] = 255_u8
              end
            end
          end
          nil
        end
      end

      @[AlwaysInline]
      private def self.pixel_hash2(px : Int32, py : Int32) : {Float64, Float64}
        h = (px.to_u32 &* 0x27d4eb2d_u32) ^ (py.to_u32 &* 0x165667b1_u32)
        h ^= h >> 15
        h &*= 0x85ebca6b_u32
        h ^= h >> 13
        u = (h & 0xFFFF_u32).to_f64 / 65536.0
        v = ((h >> 16) & 0xFFFF_u32).to_f64 / 65536.0
        {u, v}
      end

      @[AlwaysInline]
      private def self.build_onb(n : Math::Vec3) : {Math::Vec3, Math::Vec3}
        ref = n.x.abs < 0.9 ? Math::Vec3.new(1.0, 0.0, 0.0) : Math::Vec3.new(0.0, 1.0, 0.0)
        u = n.cross(ref).normalized
        v = n.cross(u).normalized
        {u, v}
      end

      @[AlwaysInline]
      private def self.sample_cosine_hemisphere(
        idx : Int32,
        total : Int32,
        jit_r : Float64,
        jit_phi : Float64,
        u_ax : Math::Vec3,
        v_ax : Math::Vec3,
        n : Math::Vec3,
      ) : Math::Vec3
        u1 = ((idx.to_f64 + jit_r) / total.to_f64).clamp(1e-6, 0.999999)
        u2 = (idx.to_f64 * 0.6180339887498949 + jit_phi) % 1.0
        r = ::Math.sqrt(u1)
        phi = 2.0 * ::Math::PI * u2
        lx = r * ::Math.cos(phi)
        ly = r * ::Math.sin(phi)
        lz = ::Math.sqrt(::Math.max(0.0, 1.0 - u1))
        (u_ax * lx + v_ax * ly + n * lz).normalized
      end

      @[AlwaysInline]
      private def self.sample_cosine_cone(
        idx : Int32,
        total : Int32,
        jit_r : Float64,
        jit_phi : Float64,
        max_sin2 : Float64,
        u_ax : Math::Vec3,
        v_ax : Math::Vec3,
        n : Math::Vec3,
      ) : Math::Vec3
        u1 = (((idx.to_f64 + jit_r) / total.to_f64) * max_sin2).clamp(1e-6, 0.999999)
        u2 = (idx.to_f64 * 0.6180339887498949 + jit_phi) % 1.0
        r = ::Math.sqrt(u1)
        phi = 2.0 * ::Math::PI * u2
        lx = r * ::Math.cos(phi)
        ly = r * ::Math.sin(phi)
        lz = ::Math.sqrt(::Math.max(0.0, 1.0 - u1))
        (u_ax * lx + v_ax * ly + n * lz).normalized
      end

      private def self.build_orm_buffer(
        ao_buf : Bytes,
        size : Int32,
        doc : Document,
        root : Schema::Root,
        material_indices : Array(Int32?),
        rough_ext : NativeImage::DecodedRGBA?,
        metal_ext : NativeImage::DecodedRGBA?,
        default_roughness : UInt8?,
        default_metallic : UInt8?,
      ) : {Bytes, Bool}
        n_pix = size * size
        out_buf = Bytes.new(n_pix * 4)

        materials = root.materials || [] of Schema::Material
        textures = root.textures || [] of Schema::Texture

        existing_mr_img : NativeImage::DecodedRGBA? = nil
        first_mat : Schema::Material? = nil
        material_indices.each do |mi|
          next unless mi && mi >= 0 && mi < materials.size
          mat = materials[mi]
          first_mat ||= mat
          if mr_ref = mat.pbr_metallic_roughness.try(&.metallic_roughness_texture)
            if mr_ref.index >= 0 && mr_ref.index < textures.size
              if img_idx = Schema::Extensions.texture_effective_source(textures[mr_ref.index])
                if raw = doc.image_bytes(img_idx, strict: false)
                  if dec = NativeImage.decode_rgba(raw)
                    existing_mr_img = ensure_raster_size(dec, size)
                    break
                  end
                end
              end
            end
          end
        end

        rough_src = rough_ext.try { |img| ensure_raster_size(img, size) }
        metal_src = metal_ext.try { |img| ensure_raster_size(img, size) }
        merged_mr = !existing_mr_img.nil? && rough_src.nil? && metal_src.nil?

        mat_rough = first_mat.try(&.pbr_metallic_roughness.try(&.roughness_factor)).try { |f| (f * 255.0).round.clamp(0.0, 255.0).to_u8 }
        mat_metal = first_mat.try(&.pbr_metallic_roughness.try(&.metallic_factor)).try { |f| (f * 255.0).round.clamp(0.0, 255.0).to_u8 }
        fallback_r = default_roughness || mat_rough || 255_u8
        fallback_m = default_metallic || mat_metal || 0_u8

        n_pix.times do |i|
          off = i * 4
          out_buf[off] = ao_buf[off]

          g_val = if rs = rough_src
                    luma_at(rs.pixels, off)
                  elsif mr = existing_mr_img
                    mr.pixels[off + 1]
                  else
                    fallback_r
                  end

          b_val = if ms = metal_src
                    luma_at(ms.pixels, off)
                  elsif mr = existing_mr_img
                    mr.pixels[off + 2]
                  else
                    fallback_m
                  end

          out_buf[off + 1] = g_val
          out_buf[off + 2] = b_val
          out_buf[off + 3] = 255_u8
        end

        {out_buf, merged_mr}
      end

      @[AlwaysInline]
      private def self.luma_at(pix : Bytes, off : Int32) : UInt8
        ((pix[off].to_i32 * 77 + pix[off + 1].to_i32 * 150 + pix[off + 2].to_i32 * 29) >> 8).to_u8
      end

      private def self.load_raster_for_orm(path : String) : NativeImage::DecodedRGBA
        raise IOError.new("Input image file not found: #{path}") unless File.file?(path)
        bytes = File.open(path, "rb", &.getb_to_end)
        NativeImage.decode_rgba(bytes) || raise ParseError.new("Failed to decode image #{path}")
      end

      private def self.ensure_raster_size(img : NativeImage::DecodedRGBA, size : Int32) : NativeImage::DecodedRGBA
        return img if img.width == size && img.height == size
        NativeImage.resize_rgba(img, size, size, ResizeFilter::Bilinear)
      end

      private def self.make_solid_rgba(size : Int32, r : UInt8, g : UInt8, b : UInt8) : Bytes
        n_pix = size * size
        buf = Bytes.new(n_pix * 4)
        n_pix.times do |i|
          off = i * 4
          buf[off] = r
          buf[off + 1] = g
          buf[off + 2] = b
          buf[off + 3] = 255_u8
        end
        buf
      end

      private def self.encode_baked_rgba(
        rgba : Bytes,
        size : Int32,
        fmt : ImageFormat,
        quality : Int32,
        lossless : Bool,
      ) : Bytes
        img = NativeImage::DecodedRGBA.new(rgba, size, size)
        case fmt
        when ImageFormat::Webp
          NativeImage.encode_webp(img, quality: quality, lossless: lossless) ||
            raise ValidationError.new("WebP encoding requires libwebp support")
        else
          NativeImage.encode_png(img)
        end
      end

      private def self.append_embedded_texture!(
        root : Schema::Root,
        new_buffers : Array(Bytes?),
        views : Array(Schema::BufferView),
        images : Array(Schema::Image),
        textures : Array(Schema::Texture),
        encoded : Bytes,
        name : String,
        mime_type : String,
      ) : {Int32, Int32}
        root_buffers = root.buffers ||= [] of Schema::Buffer
        buf_idx = new_buffers.size
        new_buffers << encoded.as(Bytes?)
        root_buffers << Schema::Buffer.new(byte_length: encoded.size)

        bv_idx = views.size
        views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: encoded.size)

        img_idx = images.size
        images << Schema::Image.new(name: name, mime_type: mime_type, buffer_view: bv_idx)

        tex_idx = textures.size
        tex = Schema::Texture.new(name: name)
        Schema::Extensions.set_texture_mime_extension!(tex, img_idx, mime_type)
        textures << tex

        {tex_idx, img_idx}
      end

      private def self.append_external_texture!(
        root : Schema::Root,
        images : Array(Schema::Image),
        textures : Array(Schema::Texture),
        rel_uri : String,
        name : String,
        mime_type : String,
      ) : {Int32, Int32}
        img_idx = images.size
        images << Schema::Image.new(name: name, uri: rel_uri, mime_type: mime_type)

        tex_idx = textures.size
        tex = Schema::Texture.new(name: name)
        Schema::Extensions.set_texture_mime_extension!(tex, img_idx, mime_type)
        textures << tex

        {tex_idx, img_idx}
      end

      private def self.assign_textures_to_materials!(
        root : Schema::Root,
        occ_map : Hash(Int32?, Int32),
        orm_map : Hash(Int32?, Int32),
        uv_set : Int32,
        ao_strength : Float64,
      ) : Nil
        materials = root.materials ||= [] of Schema::Material
        meshes = root.meshes || [] of Schema::Mesh
        tc = uv_set == 0 ? nil : uv_set
        str = (ao_strength - 1.0).abs > 1e-6 ? ao_strength : nil

        # Materialize default material for primitives with nil material if baked
        if occ_map.has_key?(nil) || orm_map.has_key?(nil)
          default_idx = materials.size
          has_orm_nil = orm_map.has_key?(nil)
          materials << Schema::Material.new(
            name: "BakedMaterial",
            pbr_metallic_roughness: Schema::PBRMetallicRoughness.new(
              metallic_factor: has_orm_nil ? 1.0 : 0.0,
              roughness_factor: 1.0
            )
          )
          meshes.each do |mesh|
            mesh.primitives.each do |prim|
              prim.material = default_idx if prim.material.nil?
            end
          end
          if occ_ti = occ_map.delete(nil)
            occ_map[default_idx] = occ_ti
          end
          if orm_ti = orm_map.delete(nil)
            orm_map[default_idx] = orm_ti
          end
        end

        occ_map.each do |mi, tex_idx|
          next unless mi && mi >= 0 && mi < materials.size
          materials[mi].occlusion_texture = Schema::OcclusionTextureInfo.new(
            index: tex_idx,
            tex_coord: tc,
            strength: str
          )
        end

        orm_map.each do |mi, tex_idx|
          next unless mi && mi >= 0 && mi < materials.size
          pbr = materials[mi].pbr_metallic_roughness ||= Schema::PBRMetallicRoughness.new
          pbr.metallic_roughness_texture = Schema::TextureInfo.new(index: tex_idx, tex_coord: tc)
        end
      end

      private def self.normalize_material_mr_factors!(root : Schema::Root, mat_indices : Array(Int32?)) : Nil
        materials = root.materials || [] of Schema::Material
        mat_indices.each do |mi|
          next unless mi && mi >= 0 && mi < materials.size
          if pbr = materials[mi].pbr_metallic_roughness
            pbr.roughness_factor = 1.0
            pbr.metallic_factor = 1.0
          end
        end
      end

      private def self.write_baked_file(dir : String, filename : String, bytes : Bytes) : String
        Dir.mkdir_p(dir) unless dir == "." || Dir.exists?(dir)
        full = File.expand_path(File.join(dir, filename))
        File.write(full, bytes)
        full
      end

      private def self.derive_stem(in_name : String, output_path : String?, out_is_gltf : Bool) : String
        src = if out_is_gltf && output_path
                output_path
              else
                in_name
              end
        base = File.basename(src, File.extname(src))
        (base.empty? || base == "<memory>") ? "baked" : base
      end

      private def self.resolve_disk_dir(output_path : String?, out_is_gltf : Bool, maps_dir : String?) : String?
        if md = maps_dir
          return File.expand_path(md)
        end
        return unless out_path = output_path
        if out_is_gltf
          File.expand_path(File.dirname(out_path))
        else
          File.expand_path(out_path)
        end
      end

      private def self.relative_uri_from_doc(doc_out_path : String?, target_file : String) : String
        base_dir = doc_out_path ? File.expand_path(File.dirname(doc_out_path)) : Dir.current
        Path[File.expand_path(target_file)].relative_to(Path[base_dir]).to_s.gsub('\\', '/')
      end

      private def self.material_label(mi : Int32?, materials : Array(Schema::Material)) : String
        return "(default)" unless mi
        (mi >= 0 && mi < materials.size) ? (materials[mi].name || "material_#{mi}") : "material_#{mi}"
      end

      private def self.sanitize_slug(raw : String) : String
        slug = raw.downcase.gsub(/[^a-z0-9]+/, "_").strip('_')
        slug.empty? ? "material" : slug
      end
    end
  end
end
