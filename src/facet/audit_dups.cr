require "digest/sha256"
require "json"

module Facet
  module AuditDups
    struct FormatBreakdown
      include JSON::Serializable

      getter count : Int32
      getter total_bytes : Int64

      def initialize(@count : Int32, @total_bytes : Int64)
      end
    end

    struct ImageOccurrence
      include JSON::Serializable

      getter file : String
      getter image_index : Int32
      getter name : String?
      getter mime_type : String
      getter width : Int32?
      getter height : Int32?
      getter byte_size : Int64 = 0_i64

      def initialize(
        @file : String,
        @image_index : Int32,
        @name : String?,
        @mime_type : String,
        @width : Int32?,
        @height : Int32?,
        @byte_size : Int64 = 0_i64,
      )
      end
    end

    struct ImageDupGroup
      include JSON::Serializable

      getter sha256 : String
      getter byte_size : Int64
      getter wasted_bytes : Int64
      getter? cross_file : Bool
      getter occurrences : Array(ImageOccurrence)
      getter hash_mode : String = "byte"
      getter total_bytes : Int64 = 0_i64
      getter format_breakdown : Hash(String, FormatBreakdown) = Hash(String, FormatBreakdown).new

      def initialize(
        @sha256 : String,
        @byte_size : Int64,
        @wasted_bytes : Int64,
        @cross_file : Bool,
        @occurrences : Array(ImageOccurrence),
        @hash_mode : String = "byte",
        @total_bytes : Int64 = 0_i64,
        @format_breakdown : Hash(String, FormatBreakdown) = Hash(String, FormatBreakdown).new,
      )
      end
    end

    struct MeshOccurrence
      include JSON::Serializable

      getter file : String
      getter mesh_index : Int32
      getter primitive_index : Int32
      getter name : String?
      getter triangles : Int64

      def initialize(
        @file : String,
        @mesh_index : Int32,
        @primitive_index : Int32,
        @name : String?,
        @triangles : Int64,
      )
      end
    end

    struct MeshDupGroup
      include JSON::Serializable

      getter sha256 : String
      getter byte_size : Int64
      getter wasted_bytes : Int64
      getter? cross_file : Bool
      getter occurrences : Array(MeshOccurrence)

      def initialize(
        @sha256 : String,
        @byte_size : Int64,
        @wasted_bytes : Int64,
        @cross_file : Bool,
        @occurrences : Array(MeshOccurrence),
      )
      end
    end

    struct AuditDupsReport
      include JSON::Serializable

      getter total_files : Int32
      getter total_images : Int32
      getter duplicate_image_groups : Int32
      getter duplicate_image_wasted_bytes : Int64
      getter cross_file_image_wasted_bytes : Int64
      getter total_primitives : Int32
      getter duplicate_mesh_groups : Int32
      getter duplicate_mesh_wasted_bytes : Int64
      getter cross_file_mesh_wasted_bytes : Int64
      getter duration_ms : Float64
      getter image_groups : Array(ImageDupGroup)
      getter mesh_groups : Array(MeshDupGroup)
      getter hash_mode : String = "byte"
      getter image_format_breakdown : Hash(String, FormatBreakdown) = Hash(String, FormatBreakdown).new
      getter duplicate_format_breakdown : Hash(String, FormatBreakdown) = Hash(String, FormatBreakdown).new

      def initialize(
        @total_files : Int32,
        @total_images : Int32,
        @duplicate_image_groups : Int32,
        @duplicate_image_wasted_bytes : Int64,
        @cross_file_image_wasted_bytes : Int64,
        @total_primitives : Int32,
        @duplicate_mesh_groups : Int32,
        @duplicate_mesh_wasted_bytes : Int64,
        @cross_file_mesh_wasted_bytes : Int64,
        @duration_ms : Float64,
        @image_groups : Array(ImageDupGroup),
        @mesh_groups : Array(MeshDupGroup),
        @hash_mode : String = "byte",
        @image_format_breakdown : Hash(String, FormatBreakdown) = Hash(String, FormatBreakdown).new,
        @duplicate_format_breakdown : Hash(String, FormatBreakdown) = Hash(String, FormatBreakdown).new,
      )
      end
    end

    private record ScannedImage, bucket_key : String, sha256 : String, hash_mode : String, byte_size : Int64, occ : ImageOccurrence
    private record ScannedMesh, sha256 : String, byte_size : Int64, occ : MeshOccurrence
    private record FileScan, images : Array(ScannedImage), meshes : Array(ScannedMesh), total_imgs : Int32, total_prims : Int32

    def self.run(
      paths : Array(String),
      *,
      min_bytes : Int64 = 1024_i64,
      images_only : Bool = false,
      external_dirs : Array(String) = [] of String,
      jobs : Int32 = Parallel.default_jobs,
      pixel_hash : Bool = false,
    ) : AuditDupsReport
      files = paths.empty? ? [] of String : Batch.discover_assets(paths)
      ext_files = discover_external_images(external_dirs)
      t0 = Time.instant

      px_cache = pixel_hash ? Hash(String, {String, String, String, Int32?, Int32?}).new : nil
      px_mutex = pixel_hash ? Sync::Mutex.new : nil

      scans = Parallel.map(files, jobs: jobs) do |file|
        scan_file(file, min_bytes: min_bytes, images_only: images_only, pixel_hash: pixel_hash, px_cache: px_cache, px_mutex: px_mutex)
      end

      ext_scans = if ext_files.empty?
                    [] of ScannedImage
                  else
                    ext_raw = Parallel.map(ext_files, jobs: jobs) do |img_path|
                      scan_external_image(img_path, min_bytes: min_bytes, pixel_hash: pixel_hash, px_cache: px_cache, px_mutex: px_mutex)
                    end
                    ext_raw.compact
                  end

      img_buckets = Hash(String, {String, String, Array(ImageOccurrence)}).new
      mesh_buckets = Hash(String, {Int64, Array(MeshOccurrence)}).new
      image_fmt_counts = Hash(String, {Int32, Int64}).new
      total_images = ext_scans.size
      total_primitives = 0

      ext_scans.each do |item|
        record_format_stat(image_fmt_counts, item.occ.mime_type, item.byte_size)
        if bucket = img_buckets[item.bucket_key]?
          bucket[2] << item.occ
        else
          img_buckets[item.bucket_key] = {item.sha256, item.hash_mode, [item.occ]}
        end
      end

      scans.each do |sc|
        total_images += sc.total_imgs
        total_primitives += sc.total_prims
        sc.images.each do |item|
          record_format_stat(image_fmt_counts, item.occ.mime_type, item.byte_size)
          if bucket = img_buckets[item.bucket_key]?
            bucket[2] << item.occ
          else
            img_buckets[item.bucket_key] = {item.sha256, item.hash_mode, [item.occ]}
          end
        end
        sc.meshes.each do |item|
          if bucket = mesh_buckets[item.sha256]?
            bucket[1] << item.occ
          else
            mesh_buckets[item.sha256] = {item.byte_size, [item.occ]}
          end
        end
      end

      image_groups = [] of ImageDupGroup
      dup_img_waste = 0_i64
      cross_img_waste = 0_i64
      dup_fmt_counts = Hash(String, {Int32, Int64}).new

      img_buckets.each_value do |(sha, mode, occs)|
        next if occs.size < 2
        total_bytes = occs.sum(&.byte_size)
        min_sz = occs.min_of(&.byte_size)
        wasted = ::Math.max(0_i64, total_bytes - min_sz)
        cross = occs.map(&.file).uniq!.size > 1
        dup_img_waste += wasted
        cross_img_waste += wasted if cross

        grp_fmt_counts = Hash(String, {Int32, Int64}).new
        occs.each do |occ|
          record_format_stat(grp_fmt_counts, occ.mime_type, occ.byte_size)
          record_format_stat(dup_fmt_counts, occ.mime_type, occ.byte_size)
        end

        image_groups << ImageDupGroup.new(
          sha256: sha,
          byte_size: min_sz,
          wasted_bytes: wasted,
          cross_file: cross,
          occurrences: occs,
          hash_mode: mode,
          total_bytes: total_bytes,
          format_breakdown: finalize_format_breakdown(grp_fmt_counts)
        )
      end
      image_groups.sort! { |a, b| b.wasted_bytes <=> a.wasted_bytes }

      mesh_groups = [] of MeshDupGroup
      dup_mesh_waste = 0_i64
      cross_mesh_waste = 0_i64

      mesh_buckets.each do |sha, (sz, occs)|
        next if occs.size < 2
        wasted = sz * (occs.size.to_i64 - 1_i64)
        cross = occs.map(&.file).uniq!.size > 1
        dup_mesh_waste += wasted
        cross_mesh_waste += wasted if cross
        mesh_groups << MeshDupGroup.new(
          sha256: sha,
          byte_size: sz,
          wasted_bytes: wasted,
          cross_file: cross,
          occurrences: occs
        )
      end
      mesh_groups.sort! { |a, b| b.wasted_bytes <=> a.wasted_bytes }

      duration_ms = (Time.instant - t0).total_milliseconds.round(2)
      AuditDupsReport.new(
        total_files: files.size + ext_files.size,
        total_images: total_images,
        duplicate_image_groups: image_groups.size,
        duplicate_image_wasted_bytes: dup_img_waste,
        cross_file_image_wasted_bytes: cross_img_waste,
        total_primitives: total_primitives,
        duplicate_mesh_groups: mesh_groups.size,
        duplicate_mesh_wasted_bytes: dup_mesh_waste,
        cross_file_mesh_wasted_bytes: cross_mesh_waste,
        duration_ms: duration_ms,
        image_groups: image_groups,
        mesh_groups: mesh_groups,
        hash_mode: pixel_hash ? "pixel" : "byte",
        image_format_breakdown: finalize_format_breakdown(image_fmt_counts),
        duplicate_format_breakdown: finalize_format_breakdown(dup_fmt_counts)
      )
    end

    private def self.record_format_stat(
      counts : Hash(String, {Int32, Int64}),
      mime : String,
      byte_size : Int64,
    ) : Nil
      if cur = counts[mime]?
        counts[mime] = {cur[0] + 1, cur[1] + byte_size}
      else
        counts[mime] = {1, byte_size}
      end
    end

    private def self.finalize_format_breakdown(
      counts : Hash(String, {Int32, Int64}),
    ) : Hash(String, FormatBreakdown)
      out = Hash(String, FormatBreakdown).new
      counts.each do |mime, (cnt, bytes)|
        out[mime] = FormatBreakdown.new(cnt, bytes)
      end
      out
    end

    private def self.compute_image_hash(
      bytes : Bytes,
      pixel_hash : Bool,
      px_cache : Hash(String, {String, String, String, Int32?, Int32?})? = nil,
      px_mutex : Sync::Mutex? = nil,
    ) : {String, String, String, Int32?, Int32?}
      raw_hex = Digest::SHA256.hexdigest(bytes)
      if pixel_hash
        if cache = px_cache
          if hit = px_mutex ? px_mutex.synchronize { cache[raw_hex]? } : cache[raw_hex]?
            return hit
          end
        end
        res = if px = NativeImage.pixel_hash(bytes)
                hex, w, h = px
                {"px:#{hex}", hex, "pixel", w, h}
              else
                {"raw:#{raw_hex}", raw_hex, "byte_fallback", nil, nil}
              end
        if cache = px_cache
          if m = px_mutex
            m.synchronize { cache[raw_hex] ||= res }
          else
            cache[raw_hex] ||= res
          end
        end
        return res
      end
      {"raw:#{raw_hex}", raw_hex, "byte", nil, nil}
    end

    private def self.scan_file(
      file : String,
      min_bytes : Int64,
      images_only : Bool,
      pixel_hash : Bool,
      px_cache : Hash(String, {String, String, String, Int32?, Int32?})? = nil,
      px_mutex : Sync::Mutex? = nil,
    ) : FileScan
      doc = Document.load(file, strict: false)
      root = doc.root

      scanned_imgs = [] of ScannedImage
      images = root.images || [] of Schema::Image
      images.each_with_index do |img, idx|
        bytes = doc.image_bytes(idx)
        next unless bytes && bytes.size.to_i64 >= min_bytes
        fallback_mime = img.mime_type || img.uri.try { |u| ImageInfo.mime_for_extension(File.extname(u)) }
        info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
        bucket_key, sha, mode, dec_w, dec_h = compute_image_hash(bytes, pixel_hash, px_cache, px_mutex)
        occ = ImageOccurrence.new(
          file: file,
          image_index: idx,
          name: img.name,
          mime_type: info.mime_type,
          width: info.width || dec_w,
          height: info.height || dec_h,
          byte_size: bytes.size.to_i64
        )
        scanned_imgs << ScannedImage.new(bucket_key, sha, mode, bytes.size.to_i64, occ)
      end

      scanned_meshes = [] of ScannedMesh
      total_prims = 0
      unless images_only
        accessors = root.accessors || [] of Schema::Accessor
        views = root.buffer_views || [] of Schema::BufferView
        (root.meshes || [] of Schema::Mesh).each_with_index do |mesh, m_idx|
          mesh.primitives.each_with_index do |prim, p_idx|
            total_prims += 1
            res = hash_primitive(doc, root, accessors, views, prim)
            next unless res
            sha, geom_bytes, tris = res
            next if geom_bytes < min_bytes
            occ = MeshOccurrence.new(
              file: file,
              mesh_index: m_idx,
              primitive_index: p_idx,
              name: mesh.name,
              triangles: tris
            )
            scanned_meshes << ScannedMesh.new(sha, geom_bytes, occ)
          end
        end
      end

      FileScan.new(scanned_imgs, scanned_meshes, images.size, total_prims)
    rescue Facet::Error
      FileScan.new([] of ScannedImage, [] of ScannedMesh, 0, 0)
    end

    private def self.hash_primitive(
      doc : Document,
      root : Schema::Root,
      accessors : Array(Schema::Accessor),
      views : Array(Schema::BufferView),
      prim : Schema::Primitive,
    ) : {String, Int64, Int64}?
      digest = Digest::SHA256.new
      total_bytes = 0_i64

      mode_tag = prim.mode || 4
      digest.update("M:#{mode_tag}:")

      prim.attributes.keys.sort!.each do |attr_name|
        acc_idx = prim.attributes[attr_name]
        return if acc_idx < 0 || acc_idx >= accessors.size
        acc_bytes = feed_accessor(digest, doc, accessors[acc_idx], views, "A:#{attr_name}")
        return unless acc_bytes
        total_bytes += acc_bytes
      end

      tris = 0_i64
      if idx_acc_id = prim.indices
        return if idx_acc_id < 0 || idx_acc_id >= accessors.size
        idx_acc = accessors[idx_acc_id]
        acc_bytes = feed_accessor(digest, doc, idx_acc, views, "I")
        return unless acc_bytes
        total_bytes += acc_bytes
        tris = idx_acc.count.to_i64 // 3 if mode_tag == 4
      elsif pos_id = prim.attributes["POSITION"]?
        if pos_id >= 0 && pos_id < accessors.size && mode_tag == 4
          tris = accessors[pos_id].count.to_i64 // 3
        end
      end

      {digest.final.hexstring, total_bytes, tris}
    end

    private def self.feed_accessor(
      digest : Digest::SHA256,
      doc : Document,
      acc : Schema::Accessor,
      views : Array(Schema::BufferView),
      tag : String,
    ) : Int64?
      return unless acc.sparse.nil?
      bv_idx = acc.buffer_view
      return unless bv_idx && bv_idx >= 0 && bv_idx < views.size
      bytes = doc.buffer_view_bytes(bv_idx)
      return unless bytes

      comp_count = AccessorView.type_component_count(acc.type)
      elem_size = AccessorView.component_byte_size(acc.component_type) * comp_count
      bv = views[bv_idx]
      stride = bv.byte_stride || elem_size
      off = acc.byte_offset || 0
      needed = off.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + elem_size.to_i64
      return if acc.count <= 0 || off < 0 || needed > bytes.size.to_i64

      digest.update("#{tag}:#{acc.component_type}:#{acc.type}:#{acc.count}:")
      if stride == elem_size
        digest.update(bytes[off, acc.count * elem_size])
      else
        pos = off
        acc.count.times do
          digest.update(bytes[pos, elem_size])
          pos += stride
        end
      end

      acc.count.to_i64 * elem_size.to_i64
    rescue ParseError
      nil
    end

    private EXTERNAL_IMAGE_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp", ".ktx2"}
    private SKIP_DIRS                 = FS::DEFAULT_SKIP_DIRS

    private def self.discover_external_images(dirs : Array(String)) : Array(String)
      files = [] of String
      dirs.each do |raw_dir|
        dir = File.expand_path(raw_dir)
        if File.file?(dir)
          files << dir if EXTERNAL_IMAGE_EXTENSIONS.includes?(File.extname(dir).downcase)
          next
        end
        next unless Dir.exists?(dir)
        FS.walk_dir(dir, skip_dirs: SKIP_DIRS) do |full, entry|
          if File.file?(full) && EXTERNAL_IMAGE_EXTENSIONS.includes?(File.extname(entry).downcase)
            files << full
          end
        end
      end
      files.uniq.sort!
    end

    private def self.scan_external_image(
      img_path : String,
      min_bytes : Int64,
      pixel_hash : Bool,
      px_cache : Hash(String, {String, String, String, Int32?, Int32?})? = nil,
      px_mutex : Sync::Mutex? = nil,
    ) : ScannedImage?
      bytes = File.read(img_path).to_slice
      return if bytes.size.to_i64 < min_bytes

      fallback_mime = ImageInfo.mime_for_extension(File.extname(img_path))
      info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
      bucket_key, sha, mode, dec_w, dec_h = compute_image_hash(bytes, pixel_hash, px_cache, px_mutex)
      occ = ImageOccurrence.new(
        file: img_path,
        image_index: -1,
        name: File.basename(img_path),
        mime_type: info.mime_type,
        width: info.width || dec_w,
        height: info.height || dec_h,
        byte_size: bytes.size.to_i64
      )
      ScannedImage.new(bucket_key, sha, mode, bytes.size.to_i64, occ)
    rescue IO::Error | Facet::Error
      nil
    end
  end
end
