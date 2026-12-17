require "json"

module Facet
  module Transforms
    struct AtlasOptions
      getter max_size : Int32
      getter padding : Int32
      getter format : String
      getter quality : Int32
      getter? lossless : Bool
      getter? join : Bool
      getter? include_untextured : Bool
      getter preserve_materials : Array(String)
      getter preserve_nodes : Array(String)

      def initialize(
        @max_size : Int32 = 4096,
        @padding : Int32 = 4,
        @format : String = "png",
        @quality : Int32 = 90,
        @lossless : Bool = true,
        @join : Bool = true,
        @include_untextured : Bool = true,
        @preserve_materials : Array(String) = [] of String,
        @preserve_nodes : Array(String) = [] of String,
      )
      end
    end

    struct AtlasReport
      include JSON::Serializable

      getter materials_merged : Int32
      getter materials_skipped : Int32
      getter atlas_width : Int32
      getter atlas_height : Int32
      getter atlas_images : Int32
      getter draw_calls_before : Int32
      getter draw_calls_after : Int32
      getter bytes_before : Int64
      getter bytes_after : Int64

      def initialize(
        @materials_merged : Int32,
        @materials_skipped : Int32,
        @atlas_width : Int32,
        @atlas_height : Int32,
        @atlas_images : Int32,
        @draw_calls_before : Int32,
        @draw_calls_after : Int32,
        @bytes_before : Int64,
        @bytes_after : Int64,
      )
      end
    end

    module Atlas
      private struct Rect
        property x : Int32
        property y : Int32
        property w : Int32
        property h : Int32

        def initialize(@x : Int32, @y : Int32, @w : Int32, @h : Int32)
        end
      end

      private class MaterialTile
        property mat_idx : Int32
        property base_img : NativeImage::DecodedRGBA?
        property normal_img : NativeImage::DecodedRGBA?
        property mr_img : NativeImage::DecodedRGBA?
        property occ_img : NativeImage::DecodedRGBA?
        property emissive_img : NativeImage::DecodedRGBA?
        property base_factor : StaticArray(Float64, 4)
        property metallic_factor : Float64
        property roughness_factor : Float64
        property emissive_factor : StaticArray(Float64, 3)
        property tile_w : Int32
        property tile_h : Int32
        property pack_w : Int32 = 16
        property pack_h : Int32 = 16
        property placed_x : Int32 = 0
        property placed_y : Int32 = 0

        def initialize(
          @mat_idx : Int32,
          @base_img : NativeImage::DecodedRGBA?,
          @normal_img : NativeImage::DecodedRGBA?,
          @mr_img : NativeImage::DecodedRGBA?,
          @occ_img : NativeImage::DecodedRGBA?,
          @emissive_img : NativeImage::DecodedRGBA?,
          @base_factor : StaticArray(Float64, 4),
          @metallic_factor : Float64,
          @roughness_factor : Float64,
          @emissive_factor : StaticArray(Float64, 3),
          @tile_w : Int32,
          @tile_h : Int32,
        )
        end
      end

      private class MaxRectsPacker
        @free : Array(Rect)

        def initialize(width : Int32, height : Int32)
          @free = [Rect.new(0, 0, width, height)]
        end

        def insert(w : Int32, h : Int32) : Rect?
          best_idx = -1
          best_short = Int32::MAX
          best_long = Int32::MAX
          best_rect = Rect.new(0, 0, 0, 0)

          @free.each_with_index do |fr, idx|
            if fr.w >= w && fr.h >= h
              leftover_h = (fr.w - w).abs
              leftover_v = (fr.h - h).abs
              short_side = {leftover_h, leftover_v}.min
              long_side = {leftover_h, leftover_v}.max
              if short_side < best_short || (short_side == best_short && long_side < best_long)
                best_idx = idx
                best_short = short_side
                best_long = long_side
                best_rect = Rect.new(fr.x, fr.y, w, h)
              end
            end
          end

          return if best_idx < 0

          new_free = [] of Rect
          @free.each do |fr|
            if intersects?(fr, best_rect)
              split_free_rect(fr, best_rect, new_free)
            else
              new_free << fr
            end
          end

          @free = prune_contained(new_free)
          best_rect
        end

        private def intersects?(a : Rect, b : Rect) : Bool
          !(a.x >= b.x + b.w || a.x + a.w <= b.x || a.y >= b.y + b.h || a.y + a.h <= b.y)
        end

        private def split_free_rect(fr : Rect, used : Rect, dst_rects : Array(Rect)) : Nil
          if used.x < fr.x + fr.w && used.x + used.w > fr.x
            if used.y > fr.y && used.y < fr.y + fr.h
              dst_rects << Rect.new(fr.x, fr.y, fr.w, used.y - fr.y)
            end
            if used.y + used.h < fr.y + fr.h
              dst_rects << Rect.new(fr.x, used.y + used.h, fr.w, (fr.y + fr.h) - (used.y + used.h))
            end
          end
          if used.y < fr.y + fr.h && used.y + used.h > fr.y
            if used.x > fr.x && used.x < fr.x + fr.w
              dst_rects << Rect.new(fr.x, fr.y, used.x - fr.x, fr.h)
            end
            if used.x + used.w < fr.x + fr.w
              dst_rects << Rect.new(used.x + used.w, fr.y, (fr.x + fr.w) - (used.x + used.w), fr.h)
            end
          end
        end

        private def prune_contained(rects : Array(Rect)) : Array(Rect)
          kept = [] of Rect
          rects.each_with_index do |a, i|
            contained = false
            rects.each_with_index do |b, j|
              next if i == j
              if a.x >= b.x && a.y >= b.y && (a.x + a.w) <= (b.x + b.w) && (a.y + a.h) <= (b.y + b.h)
                contained = true
                break
              end
            end
            kept << a unless contained
          end
          kept
        end
      end

      def self.apply(doc : Document, options : AtlasOptions = AtlasOptions.new) : AtlasReport
        validate_options!(options)

        root = doc.root
        before_insp = DocumentMetrics.summarize(doc)
        bytes_before = GraphRefs.document_payload_bytes(doc)

        materials = root.materials || [] of Schema::Material
        meshes = root.meshes || [] of Schema::Mesh
        if materials.size < 2 || meshes.empty?
          return AtlasReport.new(
            materials_merged: 0,
            materials_skipped: materials.size,
            atlas_width: 0,
            atlas_height: 0,
            atlas_images: 0,
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            bytes_before: bytes_before,
            bytes_after: bytes_before
          )
        end

        preserved_mesh_indices = collect_preserved_mesh_indices(root, options.preserve_nodes)
        prims_by_mat = Hash(Int32, Array(Schema::Primitive)).new { |h, k| h[k] = [] of Schema::Primitive }
        preserved_mesh_mats = Set(Int32).new
        meshes.each_with_index do |mesh, mesh_idx|
          is_preserved_mesh = preserved_mesh_indices.includes?(mesh_idx)
          mesh.primitives.each do |prim|
            next unless prim.mode.nil? || prim.mode == 4
            if mi = prim.material
              if mi >= 0 && mi < materials.size
                if is_preserved_mesh
                  preserved_mesh_mats << mi
                else
                  prims_by_mat[mi] << prim
                end
              end
            end
          end
        end

        decoded_images = Hash(Int32, NativeImage::DecodedRGBA).new
        textures = root.textures || [] of Schema::Texture
        preserve_pats = options.preserve_materials.reject(&.empty?)

        tiles = [] of MaterialTile
        skipped = preserved_mesh_mats.count { |mi| !prims_by_mat.has_key?(mi) }

        prims_by_mat.keys.sort!.each do |mi|
          mat = materials[mi]
          prims = prims_by_mat[mi]
          if eligible_for_atlas?(doc, mat, mi, prims, preserve_pats, options.include_untextured?)
            tiles << build_material_tile(doc, mat, mi, textures, decoded_images)
          else
            skipped += 1
          end
        end

        if tiles.size < 2
          return AtlasReport.new(
            materials_merged: 0,
            materials_skipped: skipped + tiles.size,
            atlas_width: 0,
            atlas_height: 0,
            atlas_images: 0,
            draw_calls_before: before_insp.draw_calls,
            draw_calls_after: before_insp.draw_calls,
            bytes_before: bytes_before,
            bytes_after: bytes_before
          )
        end

        atlas_w, atlas_h = pack_tiles!(tiles, options.max_size, options.padding)

        has_normal = tiles.any? { |t| !t.normal_img.nil? }
        has_orm = tiles.any? { |t| !t.mr_img.nil? || !t.occ_img.nil? } ||
                  tiles.any? { |t| (t.metallic_factor - tiles[0].metallic_factor).abs > 1e-4 || (t.roughness_factor - tiles[0].roughness_factor).abs > 1e-4 }
        has_emissive = tiles.any? do |t|
          !t.emissive_img.nil? || t.emissive_factor[0] > 1e-4 || t.emissive_factor[1] > 1e-4 || t.emissive_factor[2] > 1e-4
        end

        pad = options.padding
        base_buf = Bytes.new(atlas_w.to_i64 * atlas_h.to_i64 * 4_i64)
        fill_solid_rgba(base_buf, atlas_w, atlas_h, 255_u8, 255_u8, 255_u8, 255_u8)

        nrm_buf = if has_normal
                    buf = Bytes.new(atlas_w.to_i64 * atlas_h.to_i64 * 4_i64)
                    fill_solid_rgba(buf, atlas_w, atlas_h, 128_u8, 128_u8, 255_u8, 255_u8)
                    buf
                  end

        orm_buf = if has_orm
                    buf = Bytes.new(atlas_w.to_i64 * atlas_h.to_i64 * 4_i64)
                    fill_solid_rgba(buf, atlas_w, atlas_h, 255_u8, 255_u8, 0_u8, 255_u8)
                    buf
                  end

        emi_buf = if has_emissive
                    buf = Bytes.new(atlas_w.to_i64 * atlas_h.to_i64 * 4_i64)
                    fill_solid_rgba(buf, atlas_w, atlas_h, 0_u8, 0_u8, 0_u8, 255_u8)
                    buf
                  end

        tiles.each do |tile|
          tw = tile.pack_w
          th = tile.pack_h
          ix = tile.placed_x + pad
          iy = tile.placed_y + pad

          base_rgba = composite_base_tile(tile, tw, th)
          blit_with_padding(base_buf, atlas_w, atlas_h, base_rgba, ix, iy, tw, th, pad)

          if nb = nrm_buf
            n_rgba = if src_n = tile.normal_img
                       resized_n = resize_if_needed(src_n, tw, th)
                       Resize.renormalize_rgba_normals!(resized_n.pixels)
                       resized_n
                     else
                       solid_rgba(tw, th, 128_u8, 128_u8, 255_u8, 255_u8)
                     end
            blit_with_padding(nb, atlas_w, atlas_h, n_rgba, ix, iy, tw, th, pad)
          end

          if ob = orm_buf
            o_rgba = composite_orm_tile(tile, tw, th)
            blit_with_padding(ob, atlas_w, atlas_h, o_rgba, ix, iy, tw, th, pad)
          end

          if eb = emi_buf
            e_rgba = composite_emissive_tile(tile, tw, th)
            blit_with_padding(eb, atlas_w, atlas_h, e_rgba, ix, iy, tw, th, pad)
          end
        end

        buffers = doc.buffers.dup
        views = root.buffer_views ||= [] of Schema::BufferView
        accessors = root.accessors ||= [] of Schema::Accessor
        images = root.images ||= [] of Schema::Image
        tex_list = root.textures ||= [] of Schema::Texture
        root_buffers = root.buffers ||= [] of Schema::Buffer

        target_mime = case options.format.downcase
                      when "webp"        then "image/webp"
                      when "jpeg", "jpg" then "image/jpeg"
                      else                    "image/png"
                      end

        atlas_images_created = 0
        append_atlas_tex = ->(rgba_buf : Bytes, name : String, is_data : Bool) : Int32 do
          img_obj = NativeImage::DecodedRGBA.new(rgba_buf, atlas_w, atlas_h)
          encoded = encode_atlas_rgba(img_obj, target_mime, options.quality, options.lossless? || is_data)
          buf_idx = buffers.size
          buffers << encoded.as(Bytes?)
          root_buffers << Schema::Buffer.new(byte_length: encoded.size)
          bv_idx = views.size
          views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: encoded.size)
          img_idx = images.size
          images << Schema::Image.new(name: name, mime_type: target_mime, buffer_view: bv_idx)
          tex_idx = tex_list.size
          if target_mime == "image/webp"
            Schema::Extensions.ensure_extension_used!(root, Schema::Extensions::EXT_TEXTURE_WEBP)
            tex = Schema::Texture.new(name: name)
            Schema::Extensions.set_texture_mime_extension!(tex, img_idx, target_mime)
            tex_list << tex
          else
            tex_list << Schema::Texture.new(name: name, source: img_idx)
          end
          atlas_images_created += 1
          tex_idx
        end

        base_tex_idx = append_atlas_tex.call(base_buf, "Atlas_BaseColor", false)
        nrm_tex_idx = nrm_buf ? append_atlas_tex.call(nrm_buf, "Atlas_Normal", true) : nil
        orm_tex_idx = orm_buf ? append_atlas_tex.call(orm_buf, "Atlas_ORM", true) : nil
        emi_tex_idx = emi_buf ? append_atlas_tex.call(emi_buf, "Atlas_Emissive", false) : nil

        atlas_mat = Schema::Material.new(
          name: "Atlas_Merged",
          pbr_metallic_roughness: Schema::PBRMetallicRoughness.new(
            base_color_factor: [1.0, 1.0, 1.0, 1.0],
            base_color_texture: Schema::TextureInfo.new(index: base_tex_idx),
            metallic_factor: has_orm ? 1.0 : tiles[0].metallic_factor,
            roughness_factor: has_orm ? 1.0 : tiles[0].roughness_factor,
            metallic_roughness_texture: orm_tex_idx.try { |ti| Schema::TextureInfo.new(index: ti) }
          ),
          normal_texture: nrm_tex_idx.try { |ti| Schema::NormalTextureInfo.new(index: ti) },
          occlusion_texture: orm_tex_idx.try { |ti| Schema::OcclusionTextureInfo.new(index: ti) },
          emissive_texture: emi_tex_idx.try { |ti| Schema::TextureInfo.new(index: ti) },
          emissive_factor: has_emissive ? [1.0, 1.0, 1.0] : nil,
          alpha_mode: "OPAQUE"
        )
        atlas_mat_idx = materials.size
        materials << atlas_mat

        tiles_by_mat = Hash(Int32, MaterialTile).new
        tiles.each { |t| tiles_by_mat[t.mat_idx] = t }

        atlas_wf = atlas_w.to_f64
        atlas_hf = atlas_h.to_f64

        meshes.each_with_index do |mesh, mesh_idx|
          next if preserved_mesh_indices.includes?(mesh_idx)
          mesh.primitives.each do |prim|
            next unless prim.mode.nil? || prim.mode == 4
            mi = prim.material
            next unless mi
            tile = tiles_by_mat[mi]?
            next unless tile

            uv_acc_idx = prim.attributes["TEXCOORD_0"]?
            next unless uv_acc_idx
            uv_view = doc.accessor_view(uv_acc_idx)
            next unless uv_view && uv_view.count > 0

            cnt = uv_view.count
            uv_bytes = Bytes.new(cnt * 8)
            ix_f = (tile.placed_x + pad).to_f64
            iy_f = (tile.placed_y + pad).to_f64
            tw_f = tile.pack_w.to_f64
            th_f = tile.pack_h.to_f64

            min_u = Float64::MAX
            min_v = Float64::MAX
            max_u = -Float64::MAX
            max_v = -Float64::MAX

            cnt.times do |vi|
              uv = uv_view.read_vec2(vi)
              nu = (ix_f + uv.x.clamp(0.0, 1.0) * tw_f) / atlas_wf
              nv = (iy_f + uv.y.clamp(0.0, 1.0) * th_f) / atlas_hf
              min_u = nu if nu < min_u
              min_v = nv if nv < min_v
              max_u = nu if nu > max_u
              max_v = nv if nv > max_v
              IO::ByteFormat::LittleEndian.encode(nu.to_f32, uv_bytes[vi * 8, 4])
              IO::ByteFormat::LittleEndian.encode(nv.to_f32, uv_bytes[vi * 8 + 4, 4])
            end

            buf_idx = buffers.size
            buffers << uv_bytes.as(Bytes?)
            root_buffers << Schema::Buffer.new(byte_length: uv_bytes.size)
            bv_idx = views.size
            views << Schema::BufferView.new(buffer: buf_idx, byte_offset: 0, byte_length: uv_bytes.size, target: AccessorView::ARRAY_BUFFER)
            new_acc_idx = accessors.size
            accessors << Schema::Accessor.new(
              buffer_view: bv_idx,
              component_type: AccessorView::FLOAT,
              count: cnt,
              type: "VEC2",
              min: [min_u, min_v],
              max: [max_u, max_v]
            )

            prim.attributes["TEXCOORD_0"] = new_acc_idx
            prim.material = atlas_mat_idx
          end
        end

        doc.buffers = buffers
        Prune.apply(
          doc,
          preserve_materials: options.preserve_materials,
          preserve_nodes: options.preserve_nodes
        )
        if options.join?
          Join.apply(
            doc,
            JoinOptions.new(
              preserve_nodes: options.preserve_nodes,
              preserve_materials: options.preserve_materials
            )
          )
        end

        after_insp = DocumentMetrics.summarize(doc)
        bytes_after = GraphRefs.document_payload_bytes(doc)

        AtlasReport.new(
          materials_merged: tiles.size,
          materials_skipped: skipped,
          atlas_width: atlas_w,
          atlas_height: atlas_h,
          atlas_images: atlas_images_created,
          draw_calls_before: before_insp.draw_calls,
          draw_calls_after: after_insp.draw_calls,
          bytes_before: bytes_before,
          bytes_after: bytes_after
        )
      end

      private def self.validate_options!(options : AtlasOptions) : Nil
        raise ValidationError.new("--max-size must be >= 64 (got #{options.max_size})") if options.max_size < 64
        raise ValidationError.new("--padding must be >= 0 (got #{options.padding})") if options.padding < 0
        ImageFormat.parse(options.format, allow_ktx2: false)
        if options.quality < 1 || options.quality > 100
          raise ValidationError.new("Image quality must be between 1 and 100 (got #{options.quality})")
        end
      end

      private def self.collect_preserved_mesh_indices(root : Schema::Root, preserve_nodes : Array(String)) : Set(Int32)
        result = Set(Int32).new
        pats = preserve_nodes.reject(&.empty?)
        return result if pats.empty?

        nodes = root.nodes || [] of Schema::Node
        protected_nodes = Set(Int32).new
        queue = [] of Int32

        nodes.each_with_index do |node, idx|
          if name = node.name
            if pats.any? { |pat| name == pat || Glob.match?(pat, name) }
              protected_nodes << idx
              queue << idx
            end
          end
        end

        while !queue.empty?
          n_idx = queue.pop
          if children = nodes[n_idx].children
            children.each do |c_idx|
              if c_idx >= 0 && c_idx < nodes.size && !protected_nodes.includes?(c_idx)
                protected_nodes << c_idx
                queue << c_idx
              end
            end
          end
        end

        protected_nodes.each do |pn_idx|
          if m_idx = nodes[pn_idx].mesh
            result << m_idx
          end
        end

        result
      end

      private def self.eligible_for_atlas?(
        doc : Document,
        mat : Schema::Material,
        mat_idx : Int32,
        prims : Array(Schema::Primitive),
        preserve_pats : Array(String),
        include_untextured : Bool,
      ) : Bool
        return false if prims.empty?
        mat_idx_str = mat_idx.to_s
        if preserve_pats.any? { |pat| pat == mat_idx_str }
          return false
        end
        if name = mat.name
          if preserve_pats.any? { |pat| name == pat || name.downcase == pat.downcase || Glob.match?(pat, name) }
            return false
          end
        end

        alpha = mat.alpha_mode || "OPAQUE"
        return false unless alpha == "OPAQUE"
        return false if mat.double_sided == true

        textures = doc.root.textures || [] of Schema::Texture
        images = doc.root.images || [] of Schema::Image
        has_tex = false
        check_slot = ->(slot : Schema::TextureInfo | Schema::NormalTextureInfo | Schema::OcclusionTextureInfo?) : Bool do
          return true unless s = slot
          has_tex = true
          return false if (tc = s.tex_coord) && tc != 0
          if exts = s.extensions
            return false if exts.has_key?("KHR_texture_transform")
          end
          return false if s.index < 0 || s.index >= textures.size
          tex = textures[s.index]
          if tex_exts = tex.extensions
            return false if tex_exts.has_key?("KHR_texture_basisu")
          end
          if img_idx = Schema::Extensions.texture_effective_source(tex)
            return false if img_idx < 0 || img_idx >= images.size
            img_obj = images[img_idx]
            return false if img_obj.mime_type == "image/ktx2"
            if uri = img_obj.uri
              return false if File.extname(uri).downcase == ".ktx2"
            end
            raw = doc.image_bytes(img_idx, strict: false)
            return false if raw.nil? || raw.empty? || NativeImage.decode_rgba(raw).nil?
          end
          true
        end

        if pbr = mat.pbr_metallic_roughness
          return false unless check_slot.call(pbr.base_color_texture)
          return false unless check_slot.call(pbr.metallic_roughness_texture)
        end
        return false unless check_slot.call(mat.normal_texture)
        return false unless check_slot.call(mat.occlusion_texture)
        return false unless check_slot.call(mat.emissive_texture)

        return false if !has_tex && !include_untextured

        prims.each do |prim|
          uv_acc = prim.attributes["TEXCOORD_0"]?
          return false unless uv_acc
          uv_view = doc.accessor_view(uv_acc)
          return false unless uv_view && uv_view.count > 0
          uv_view.count.times do |vi|
            uv = uv_view.read_vec2(vi)
            return false if !uv.x.finite? || !uv.y.finite? || uv.x < -0.02 || uv.x > 1.02 || uv.y < -0.02 || uv.y > 1.02
          end
        end

        true
      end

      private def self.decode_tex_slot(
        doc : Document,
        tex_idx : Int32?,
        textures : Array(Schema::Texture),
        cache : Hash(Int32, NativeImage::DecodedRGBA),
      ) : NativeImage::DecodedRGBA?
        return unless ti = tex_idx
        return if ti < 0 || ti >= textures.size
        tex = textures[ti]
        ii = Schema::Extensions.texture_effective_source(tex)
        return unless ii
        if cached = cache[ii]?
          return cached
        end
        bytes = doc.image_bytes(ii, strict: false)
        return if bytes.nil? || bytes.empty?
        decoded = NativeImage.decode_rgba(bytes)
        cache[ii] = decoded if decoded
        decoded
      end

      private def self.build_material_tile(
        doc : Document,
        mat : Schema::Material,
        mat_idx : Int32,
        textures : Array(Schema::Texture),
        cache : Hash(Int32, NativeImage::DecodedRGBA),
      ) : MaterialTile
        pbr = mat.pbr_metallic_roughness
        base_img = decode_tex_slot(doc, pbr.try(&.base_color_texture.try(&.index)), textures, cache)
        mr_img = decode_tex_slot(doc, pbr.try(&.metallic_roughness_texture.try(&.index)), textures, cache)
        nrm_img = decode_tex_slot(doc, mat.normal_texture.try(&.index), textures, cache)
        occ_img = decode_tex_slot(doc, mat.occlusion_texture.try(&.index), textures, cache)
        emi_img = decode_tex_slot(doc, mat.emissive_texture.try(&.index), textures, cache)

        bf = StaticArray(Float64, 4).new(1.0)
        if bcf = pbr.try(&.base_color_factor)
          4.times { |k| bf[k] = bcf[k] if k < bcf.size }
        end
        mf = pbr.try(&.metallic_factor) || 1.0
        rf = pbr.try(&.roughness_factor) || 1.0
        ef = StaticArray(Float64, 3).new(0.0)
        if ecf = mat.emissive_factor
          3.times { |k| ef[k] = ecf[k] if k < ecf.size }
        elsif !emi_img.nil?
          ef = StaticArray(Float64, 3).new(1.0)
        end

        present = [base_img, mr_img, nrm_img, occ_img, emi_img].compact
        tw = present.empty? ? 16 : present.max_of(&.width)
        th = present.empty? ? 16 : present.max_of(&.height)

        MaterialTile.new(
          mat_idx: mat_idx,
          base_img: base_img,
          normal_img: nrm_img,
          mr_img: mr_img,
          occ_img: occ_img,
          emissive_img: emi_img,
          base_factor: bf,
          metallic_factor: mf,
          roughness_factor: rf,
          emissive_factor: ef,
          tile_w: tw,
          tile_h: th
        )
      end

      private def self.pack_tiles!(tiles : Array(MaterialTile), max_size : Int32, pad : Int32) : {Int32, Int32}
        # Candidate POT atlas dimensions sorted by area
        sizes = [] of Int32
        s = 64
        while s <= max_size
          sizes << s
          s *= 2
        end
        sizes << max_size unless sizes.includes?(max_size)

        candidates = [] of {Int32, Int32}
        sizes.each do |h|
          sizes.each do |w|
            next if w < h && (h // w) > 2
            next if h < w && (w // h) > 2
            candidates << {w, h}
          end
        end
        candidates.sort_by! { |(w, h)| {w.to_i64 * h.to_i64, {w, h}.max} }

        scale = 1.0
        10.times do
          tiles.each do |t|
            t.pack_w = ::Math.max(8, (t.tile_w.to_f64 * scale).round.to_i32)
            t.pack_h = ::Math.max(8, (t.tile_h.to_f64 * scale).round.to_i32)
          end

          ordered = tiles.sort_by { |t| -::Math.max(t.pack_w, t.pack_h) }
          candidates.each do |(cw, ch)|
            packer = MaxRectsPacker.new(cw, ch)
            all_fit = true
            placements = [] of {MaterialTile, Int32, Int32}
            ordered.each do |t|
              if rect = packer.insert(t.pack_w + pad * 2, t.pack_h + pad * 2)
                placements << {t, rect.x, rect.y}
              else
                all_fit = false
                break
              end
            end
            if all_fit
              placements.each do |(t, rx, ry)|
                t.placed_x = rx
                t.placed_y = ry
              end
              return {cw, ch}
            end
          end

          scale *= 0.5
        end

        raise ValidationError.new("Unable to pack #{tiles.size} material tiles into #{max_size}x#{max_size} atlas")
      end

      private def self.resize_if_needed(img : NativeImage::DecodedRGBA, tw : Int32, th : Int32) : NativeImage::DecodedRGBA
        (img.width == tw && img.height == th) ? img : NativeImage.resize_rgba(img, tw, th, "lanczos")
      end

      private def self.solid_rgba(w : Int32, h : Int32, r : UInt8, g : UInt8, b : UInt8, a : UInt8) : NativeImage::DecodedRGBA
        buf = Bytes.new(w.to_i64 * h.to_i64 * 4_i64)
        fill_solid_rgba(buf, w, h, r, g, b, a)
        NativeImage::DecodedRGBA.new(buf, w, h)
      end

      private def self.fill_solid_rgba(buf : Bytes, w : Int32, h : Int32, r : UInt8, g : UInt8, b : UInt8, a : UInt8) : Nil
        n_pix = w.to_i64 * h.to_i64
        n_pix.times do |i|
          off = i * 4_i64
          buf[off] = r
          buf[off + 1] = g
          buf[off + 2] = b
          buf[off + 3] = a
        end
      end

      private def self.composite_base_tile(tile : MaterialTile, tw : Int32, th : Int32) : NativeImage::DecodedRGBA
        bf = tile.base_factor
        if src = tile.base_img
          r_img = resize_if_needed(src, tw, th)
          if (bf[0] - 1.0).abs < 1e-4 && (bf[1] - 1.0).abs < 1e-4 && (bf[2] - 1.0).abs < 1e-4 && (bf[3] - 1.0).abs < 1e-4
            return r_img
          end
          buf = Bytes.new(tw.to_i64 * th.to_i64 * 4_i64)
          (tw * th).times do |i|
            off = i * 4
            buf[off] = (r_img.pixels[off].to_f64 * bf[0]).round.clamp(0.0, 255.0).to_u8
            buf[off + 1] = (r_img.pixels[off + 1].to_f64 * bf[1]).round.clamp(0.0, 255.0).to_u8
            buf[off + 2] = (r_img.pixels[off + 2].to_f64 * bf[2]).round.clamp(0.0, 255.0).to_u8
            buf[off + 3] = (r_img.pixels[off + 3].to_f64 * bf[3]).round.clamp(0.0, 255.0).to_u8
          end
          return NativeImage::DecodedRGBA.new(buf, tw, th)
        end

        solid_rgba(
          tw,
          th,
          (bf[0] * 255.0).round.clamp(0.0, 255.0).to_u8,
          (bf[1] * 255.0).round.clamp(0.0, 255.0).to_u8,
          (bf[2] * 255.0).round.clamp(0.0, 255.0).to_u8,
          (bf[3] * 255.0).round.clamp(0.0, 255.0).to_u8
        )
      end

      private def self.composite_orm_tile(tile : MaterialTile, tw : Int32, th : Int32) : NativeImage::DecodedRGBA
        mr = tile.mr_img.try { |img| resize_if_needed(img, tw, th) }
        occ = tile.occ_img.try { |img| resize_if_needed(img, tw, th) }
        rf = tile.roughness_factor
        mf = tile.metallic_factor

        buf = Bytes.new(tw.to_i64 * th.to_i64 * 4_i64)
        (tw * th).times do |i|
          off = i * 4
          ao_u8 = occ ? occ.pixels[off] : 255_u8
          r_base = mr ? mr.pixels[off + 1].to_f64 : 255.0
          m_base = mr ? mr.pixels[off + 2].to_f64 : 255.0
          buf[off] = ao_u8
          buf[off + 1] = (r_base * rf).round.clamp(0.0, 255.0).to_u8
          buf[off + 2] = (m_base * mf).round.clamp(0.0, 255.0).to_u8
          buf[off + 3] = 255_u8
        end
        NativeImage::DecodedRGBA.new(buf, tw, th)
      end

      private def self.composite_emissive_tile(tile : MaterialTile, tw : Int32, th : Int32) : NativeImage::DecodedRGBA
        ef = tile.emissive_factor
        if src = tile.emissive_img
          r_img = resize_if_needed(src, tw, th)
          buf = Bytes.new(tw.to_i64 * th.to_i64 * 4_i64)
          (tw * th).times do |i|
            off = i * 4
            buf[off] = (r_img.pixels[off].to_f64 * ef[0]).round.clamp(0.0, 255.0).to_u8
            buf[off + 1] = (r_img.pixels[off + 1].to_f64 * ef[1]).round.clamp(0.0, 255.0).to_u8
            buf[off + 2] = (r_img.pixels[off + 2].to_f64 * ef[2]).round.clamp(0.0, 255.0).to_u8
            buf[off + 3] = 255_u8
          end
          return NativeImage::DecodedRGBA.new(buf, tw, th)
        end

        solid_rgba(
          tw,
          th,
          (ef[0] * 255.0).round.clamp(0.0, 255.0).to_u8,
          (ef[1] * 255.0).round.clamp(0.0, 255.0).to_u8,
          (ef[2] * 255.0).round.clamp(0.0, 255.0).to_u8,
          255_u8
        )
      end

      private def self.blit_with_padding(
        dst : Bytes,
        dst_w : Int32,
        dst_h : Int32,
        src : NativeImage::DecodedRGBA,
        ix : Int32,
        iy : Int32,
        tw : Int32,
        th : Int32,
        pad : Int32,
      ) : Nil
        s_px = src.pixels
        (iy - pad...iy + th + pad).each do |dy|
          next if dy < 0 || dy >= dst_h
          sy = (dy - iy).clamp(0, th - 1)
          row_dst = dy.to_i64 * dst_w.to_i64
          row_src = sy.to_i64 * tw.to_i64
          (ix - pad...ix + tw + pad).each do |dx|
            next if dx < 0 || dx >= dst_w
            sx = (dx - ix).clamp(0, tw - 1)
            d_off = (row_dst + dx.to_i64) * 4_i64
            s_off = (row_src + sx.to_i64) * 4_i64
            dst[d_off] = s_px[s_off]
            dst[d_off + 1] = s_px[s_off + 1]
            dst[d_off + 2] = s_px[s_off + 2]
            dst[d_off + 3] = s_px[s_off + 3]
          end
        end
      end

      private def self.encode_atlas_rgba(img : NativeImage::DecodedRGBA, mime : String, quality : Int32, lossless : Bool) : Bytes
        case mime
        when "image/jpeg"
          NativeImage.encode_jpeg(img, quality: quality)
        when "image/webp"
          NativeImage.encode_webp(img, quality: quality, lossless: lossless) ||
            raise ValidationError.new("WebP encoding requires libwebp support")
        else
          NativeImage.encode_png(img)
        end
      end
    end
  end
end
