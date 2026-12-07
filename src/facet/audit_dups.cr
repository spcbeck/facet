require "digest/sha256"
require "json"

module Facet
  module AuditDups
    struct ImageOccurrence
      include JSON::Serializable

      getter file : String
      getter image_index : Int32
      getter name : String?
      getter mime_type : String
      getter width : Int32?
      getter height : Int32?

      def initialize(
        @file : String,
        @image_index : Int32,
        @name : String?,
        @mime_type : String,
        @width : Int32?,
        @height : Int32?,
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

      def initialize(
        @sha256 : String,
        @byte_size : Int64,
        @wasted_bytes : Int64,
        @cross_file : Bool,
        @occurrences : Array(ImageOccurrence),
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
      )
      end
    end

    private record ScannedImage, sha256 : String, byte_size : Int64, occ : ImageOccurrence
    private record ScannedMesh, sha256 : String, byte_size : Int64, occ : MeshOccurrence
    private record FileScan, images : Array(ScannedImage), meshes : Array(ScannedMesh), total_imgs : Int32, total_prims : Int32

    def self.run(
      paths : Array(String),
      *,
      min_bytes : Int64 = 1024_i64,
      images_only : Bool = false,
      external_dirs : Array(String) = [] of String,
      jobs : Int32 = Parallel.default_jobs,
    ) : AuditDupsReport
      files = paths.empty? ? [] of String : Batch.discover_assets(paths)
      ext_files = discover_external_images(external_dirs)
      t0 = Time.instant

      scans = Parallel.map(files, jobs: jobs) do |file|
        scan_file(file, min_bytes: min_bytes, images_only: images_only)
      end

      ext_scans = if ext_files.empty?
                    [] of ScannedImage
                  else
                    Parallel.map(ext_files, jobs: jobs) do |img_path|
                      scan_external_image(img_path, min_bytes: min_bytes)
                    end.compact
                  end

      img_buckets = Hash(String, {Int64, Array(ImageOccurrence)}).new
      mesh_buckets = Hash(String, {Int64, Array(MeshOccurrence)}).new
      total_images = ext_scans.size
      total_primitives = 0

      ext_scans.each do |item|
        if bucket = img_buckets[item.sha256]?
          bucket[1] << item.occ
        else
          img_buckets[item.sha256] = {item.byte_size, [item.occ]}
        end
      end

      scans.each do |sc|
        total_images += sc.total_imgs
        total_primitives += sc.total_prims
        sc.images.each do |item|
          if bucket = img_buckets[item.sha256]?
            bucket[1] << item.occ
          else
            img_buckets[item.sha256] = {item.byte_size, [item.occ]}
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

      img_buckets.each do |sha, (sz, occs)|
        next if occs.size < 2
        wasted = sz * (occs.size.to_i64 - 1_i64)
        cross = occs.map(&.file).uniq.size > 1
        dup_img_waste += wasted
        cross_img_waste += wasted if cross
        image_groups << ImageDupGroup.new(
          sha256: sha,
          byte_size: sz,
          wasted_bytes: wasted,
          cross_file: cross,
          occurrences: occs
        )
      end
      image_groups.sort! { |a, b| b.wasted_bytes <=> a.wasted_bytes }

      mesh_groups = [] of MeshDupGroup
      dup_mesh_waste = 0_i64
      cross_mesh_waste = 0_i64

      mesh_buckets.each do |sha, (sz, occs)|
        next if occs.size < 2
        wasted = sz * (occs.size.to_i64 - 1_i64)
        cross = occs.map(&.file).uniq.size > 1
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
        mesh_groups: mesh_groups
      )
    end

    private def self.scan_file(file : String, min_bytes : Int64, images_only : Bool) : FileScan
      doc = Document.load(file, strict: false)
      root = doc.root

      scanned_imgs = [] of ScannedImage
      images = root.images || [] of Schema::Image
      images.each_with_index do |img, idx|
        bytes = doc.image_bytes(idx)
        next unless bytes && bytes.size.to_i64 >= min_bytes
        fallback_mime = img.mime_type || img.uri.try { |u| ImageInfo.mime_for_extension(File.extname(u)) }
        info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
        sha = Digest::SHA256.hexdigest(bytes)
        occ = ImageOccurrence.new(
          file: file,
          image_index: idx,
          name: img.name,
          mime_type: info.mime_type,
          width: info.width,
          height: info.height
        )
        scanned_imgs << ScannedImage.new(sha, bytes.size.to_i64, occ)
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
    rescue ex : Facet::Error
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

      prim.attributes.keys.sort.each do |attr_name|
        acc_idx = prim.attributes[attr_name]
        return nil if acc_idx < 0 || acc_idx >= accessors.size
        acc_bytes = feed_accessor(digest, doc, accessors[acc_idx], views, "A:#{attr_name}")
        return nil unless acc_bytes
        total_bytes += acc_bytes
      end

      tris = 0_i64
      if idx_acc_id = prim.indices
        return nil if idx_acc_id < 0 || idx_acc_id >= accessors.size
        idx_acc = accessors[idx_acc_id]
        acc_bytes = feed_accessor(digest, doc, idx_acc, views, "I")
        return nil unless acc_bytes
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
      return nil unless acc.sparse.nil?
      bv_idx = acc.buffer_view
      return nil unless bv_idx && bv_idx >= 0 && bv_idx < views.size
      bytes = doc.buffer_view_bytes(bv_idx)
      return nil unless bytes

      comp_count = AccessorView.type_component_count(acc.type)
      elem_size = AccessorView.component_byte_size(acc.component_type) * comp_count
      bv = views[bv_idx]
      stride = bv.byte_stride || elem_size
      off = acc.byte_offset || 0
      needed = off.to_i64 + (acc.count.to_i64 - 1_i64) * stride.to_i64 + elem_size.to_i64
      return nil if acc.count <= 0 || off < 0 || needed > bytes.size.to_i64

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
    private SKIP_DIRS                 = {".git", ".godot", "node_modules", ".shards"}

    private def self.discover_external_images(dirs : Array(String)) : Array(String)
      files = [] of String
      dirs.each do |raw_dir|
        dir = File.expand_path(raw_dir)
        if File.file?(dir)
          files << dir if EXTERNAL_IMAGE_EXTENSIONS.includes?(File.extname(dir).downcase)
          next
        end
        next unless Dir.exists?(dir)
        walk_external_dir(dir, files)
      end
      files.uniq.sort!
    end

    private def self.walk_external_dir(dir : String, files : Array(String)) : Nil
      Dir.each_child(dir) do |entry|
        next if SKIP_DIRS.includes?(entry)
        full = File.join(dir, entry)
        if Dir.exists?(full)
          walk_external_dir(full, files)
        elsif File.file?(full) && EXTERNAL_IMAGE_EXTENSIONS.includes?(File.extname(entry).downcase)
          files << full
        end
      end
    end

    private def self.scan_external_image(img_path : String, min_bytes : Int64) : ScannedImage?
      bytes = File.read(img_path).to_slice
      return nil if bytes.size.to_i64 < min_bytes

      fallback_mime = ImageInfo.mime_for_extension(File.extname(img_path))
      info = ImageInfo.inspect(bytes, fallback_mime: fallback_mime)
      sha = Digest::SHA256.hexdigest(bytes)
      occ = ImageOccurrence.new(
        file: img_path,
        image_index: -1,
        name: File.basename(img_path),
        mime_type: info.mime_type,
        width: info.width,
        height: info.height,
      )
      ScannedImage.new(sha, bytes.size.to_i64, occ)
    rescue ex
      nil
    end
  end
end
