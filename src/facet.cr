require "./facet/errors"
require "./facet/enums"
require "./facet/glob"
require "./facet/format"
require "./facet/fs"
require "./facet/math"
require "./facet/glb"
require "./facet/schema/types"
require "./facet/schema/extensions"
require "./facet/raster/image_info"
require "./facet/document"
require "./facet/accessor_view"
require "./facet/document_metrics"
require "./facet/graph_refs"
require "./facet/material_slots"
require "./facet/mesh_analyzer"
require "./facet/inspector"
require "./facet/ue5"
require "./facet/usda"
require "./facet/packer"
require "./facet/lib_imgproc"
require "./facet/lib_basisu"
require "./facet/lib_meshopt"
require "./facet/raster/orm_pack"
require "./facet/transforms/material_bind"
require "./facet/transforms/prune"
require "./facet/transforms/mat"
require "./facet/transforms/dedup"
require "./facet/transforms/normalize"
require "./facet/transforms/resize"
require "./facet/transforms/weld"
require "./facet/transforms/join"
require "./facet/transforms/atlas"
require "./facet/transforms/anim"
require "./facet/transforms/tangents"
require "./facet/transforms/simplify"
require "./facet/transforms/remesh"
require "./facet/transforms/cluster_lod"
require "./facet/transforms/reorder"
require "./facet/transforms/quantize"
require "./facet/transforms/meshopt_compress"
require "./facet/transforms/replace_image"
require "./facet/transforms/externalize_images"
require "./facet/transforms/collider"
require "./facet/transforms/instance"
require "./facet/transforms/scene"
require "./facet/transforms/skin"
require "./facet/transforms/bake"
require "./facet/raster/tex_ops"
require "./facet/raster/tex"
require "./facet/raster/img_diff"
require "./facet/raster/montage"
require "./facet/checker"
require "./facet/budget_config"
require "./facet/pipeline_config"
require "./facet/diff"
require "./facet/parallel"
require "./facet/cache"
require "./facet/batch"
require "./facet/pipelines/optimize"
require "./facet/pipelines/lod"
require "./facet/audit_dups"
require "./facet/godot_imports"
require "./facet/report"
require "./facet/watch"

# Fast, native glTF 2.0 / GLB library and 3D asset pipeline toolkit.
#
# ```
# require "facet"
#
# doc = Facet.load("model.glb")
# report = Facet::Inspector.inspect(doc)
# puts "Triangles: #{report.triangles}, Draw calls: #{report.draw_calls}"
# ```
module Facet
  VERSION = "0.12.0"

  # Loads a `.gltf` or `.glb` asset from *path* into a `Document`.
  def self.load(path : String, strict : Bool = true) : Document
    Document.load(path, strict: strict)
  end

  # Returns sorted absolute paths of external buffer and image URIs referenced by *path*.
  def self.external_dependencies(path : String) : Array(String)
    Document.external_dependencies(path)
  end

  # Inspects geometry, materials, textures, animations, and estimated VRAM for *path*.
  def self.inspect(path : String, mesh_metrics : Bool = false) : Inspector::Report
    doc = Document.load(path, strict: true)
    Inspector.inspect(doc, mesh_metrics: mesh_metrics)
  end

  # Renders a UV wireframe/overlap visualization PNG/WebP/JPEG and computes UV metrics.
  def self.uv_plot(
    input_path : String,
    output_path : String,
    options : MeshAnalyzer::UvPlotOptions = MeshAnalyzer::UvPlotOptions.new,
  ) : MeshAnalyzer::UvPlotReport
    doc = Document.load(input_path, strict: true)
    MeshAnalyzer.plot_uv(doc, output_path, options)
  end

  # Validates a `.gltf` or `.glb` file against schema, binary, budget, and pipeline rules.
  def self.check(path : String, config : Checker::CheckConfig = Checker::CheckConfig.new) : Checker::CheckResult
    Checker.check(path, config)
  end

  # Packs a `.gltf` file and its external resources into a self-contained `.glb` (or keeps matching external textures unembedded).
  def self.pack(
    input_path : String,
    output_path : String,
    external_dir : String? = nil,
    pixel_hash : Bool = false,
    link_only : Bool = false,
  ) : Packer::PackResult
    Packer.pack(input_path, output_path, external_dir: external_dir, pixel_hash: pixel_hash, link_only: link_only)
  end

  # Unpacks a `.glb` file into `.gltf`, external `.bin`, and extracted image files.
  def self.unpack(input_path : String, output_path : String) : Packer::UnpackResult
    Packer.unpack(input_path, output_path)
  end

  # Extracts embedded or data-URI images from an asset into *output_dir*.
  def self.extract(
    input_path : String,
    output_dir : String,
    options : Packer::ExtractOptions = Packer::ExtractOptions.new,
  ) : Packer::ExtractResult
    Packer.extract(input_path, output_dir, options)
  end

  # Removes unreferenced resources and compacts buffer gaps, saving the result to *output_path*.
  def self.prune(input_path : String, output_path : String, strip_default_extensions : Bool = false) : Transforms::PruneReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Prune.apply(doc, strip_default_extensions: strip_default_extensions)
    Packer.save_document(doc, output_path)
    report
  end

  # Lists or batch-updates PBR material properties and extensions on *input_path*.
  def self.mat(
    input_path : String,
    output_path : String? = nil,
    options : Transforms::MatOptions = Transforms::MatOptions.new,
  ) : Transforms::MatReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Mat.apply(doc, options)
    if !options.list_only? && (dest = output_path)
      Packer.save_document(doc, dest)
    end
    report
  end

  # Deduplicates identical images, samplers, textures, materials, and accessors.
  def self.dedup(
    input_path : String,
    output_path : String,
    options : Transforms::DedupOptions = Transforms::DedupOptions.new,
  ) : Transforms::DedupReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Dedup.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Centers, grounds, and/or scales scene world bounds and writes to *output_path*.
  def self.normalize(
    input_path : String,
    output_path : String,
    options : Transforms::NormalizeOptions = Transforms::NormalizeOptions.new,
  ) : Transforms::NormalizeReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Normalize.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Resizes and/or re-encodes raster textures inside an asset.
  def self.resize(
    input_path : String,
    output_path : String,
    options : Transforms::ResizeOptions = Transforms::ResizeOptions.new,
  ) : Transforms::ResizeReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Resize.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Packs AO, roughness, and metallic images into a single RGB ORM texture.
  def self.orm_pack(
    output_path : String,
    options : Transforms::OrmPackOptions = Transforms::OrmPackOptions.new,
  ) : Transforms::OrmPackReport
    Transforms::OrmPack.pack(output_path, options)
  end

  # Splits a packed ORM texture into separate AO, roughness, and metallic image files.
  def self.orm_unpack(
    input_path : String,
    output_dir : String,
    prefix : String? = nil,
    format : String = "png",
    quality : Int32 = 90,
  ) : Transforms::OrmUnpackReport
    Transforms::OrmPack.unpack(input_path, output_dir, prefix: prefix, format: format, quality: quality)
  end

  # Processes a standalone raster texture file (resize, format conversion, normal ops, swizzle).
  def self.tex(
    input_path : String,
    output_path : String,
    options : Transforms::TexOptions = Transforms::TexOptions.new,
    cache_dir : String? = nil,
  ) : Transforms::TexReport
    Transforms::Tex.run_file(input_path, output_path, options, cache_dir: cache_dir)
  end

  # Composes raster images into a labeled grid montage with optional `--diff` heatmaps.
  def self.montage(
    inputs : Array(String),
    output_path : String,
    options : Transforms::MontageOptions = Transforms::MontageOptions.new,
  ) : Transforms::MontageReport
    Transforms::Montage.build(inputs, output_path, options)
  end

  # Compares two raster images using SSIM, foreground SSIM, PSNR, and pixel delta metrics.
  def self.img_diff(
    before_path : String,
    after_path : String,
    options : ImgDiff::Options = ImgDiff::Options.new,
  ) : ImgDiff::Report
    ImgDiff.compare(before_path, after_path, options)
  end

  # Compares multiple named before/after image pairs and returns an aggregated report.
  def self.img_diff_pairs(
    pairs : Array(ImgDiff::PairInput),
    options : ImgDiff::Options = ImgDiff::Options.new,
    heatmap_dir : String? = nil,
    jobs : Int32 = Parallel.default_jobs,
  ) : ImgDiff::MultiReport
    ImgDiff.compare_pairs(pairs, options, heatmap_dir: heatmap_dir, jobs: jobs)
  end

  # Normalizes Godot `.import` texture configurations and prunes orphaned `.godot/imported` artifacts.
  def self.godot_imports(
    paths : Array(String),
    options : GodotImports::GodotImportOptions = GodotImports::GodotImportOptions.new,
  ) : GodotImports::GodotImportsReport
    GodotImports.run(paths, options)
  end

  # Welds duplicate vertices across primitives into indexed meshes.
  def self.weld(
    input_path : String,
    output_path : String,
    options : Transforms::WeldOptions = Transforms::WeldOptions.new,
  ) : Transforms::WeldReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Weld.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Runs the full optimization preset (dedup, join, weld, simplify, resize, prune, quantize/compress).
  def self.optimize(
    input_path : String,
    output_path : String,
    options : Transforms::OptimizeOptions = Transforms::OptimizeOptions.new,
    cache_dir : String? = nil,
  ) : Transforms::OptimizeReport
    Transforms::Optimize.run(input_path, output_path, options, cache_dir: cache_dir)
  end

  # Merges static (and optionally identically animated) meshes sharing materials to reduce draw calls.
  def self.join(
    input_path : String,
    output_path : String,
    options : Transforms::JoinOptions = Transforms::JoinOptions.new,
  ) : Transforms::JoinReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Join.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Bin-packs opaque materials into texture atlases and remaps mesh UVs.
  def self.atlas(
    input_path : String,
    output_path : String,
    options : Transforms::AtlasOptions = Transforms::AtlasOptions.new,
  ) : Transforms::AtlasReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Atlas.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Compares geometry, draw calls, VRAM, bounds, and node/animation changes between two exports.
  def self.diff(before_path : String, after_path : String) : Diff::DiffReport
    Diff.compare(before_path, after_path)
  end

  # Edits animation clips (drop, rename, strip channels, or resample redundant keyframes).
  def self.anim(
    input_path : String,
    output_path : String,
    options : Transforms::AnimOptions = Transforms::AnimOptions.new,
  ) : Transforms::AnimReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Anim.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Generates MikkTSpace-style `VEC4` `TANGENT` attributes on mesh primitives.
  def self.tangents(
    input_path : String,
    output_path : String,
    options : Transforms::TangentsOptions = Transforms::TangentsOptions.new,
  ) : Transforms::TangentsReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Tangents.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Simplifies mesh triangle counts via meshoptimizer while respecting topological error limits.
  def self.simplify(
    input_path : String,
    output_path : String,
    options : Transforms::SimplifyOptions = Transforms::SimplifyOptions.new,
  ) : Transforms::SimplifyReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Simplify.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Optimizes vertex cache, overdraw, and vertex fetch locality without changing geometry.
  def self.reorder(
    input_path : String,
    output_path : String,
    options : Transforms::ReorderOptions = Transforms::ReorderOptions.new,
  ) : Transforms::ReorderReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Reorder.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Replaces embedded images in place without unpacking or re-encoding unrelated buffers.
  def self.replace_image(
    input_path : String,
    output_path : String,
    options : Transforms::ReplaceImageOptions,
  ) : Transforms::ReplaceImageReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::ReplaceImage.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Externalizes embedded images to disk or links them to existing files in `--external-dir`.
  def self.externalize_images(
    input_path : String,
    output_path : String,
    options : Transforms::ExternalizeImagesOptions = Transforms::ExternalizeImagesOptions.new,
  ) : Transforms::ExternalizeImagesReport
    Transforms::ExternalizeImages.run(input_path, output_path, options)
  end

  # Generates LOD tier files (`_lod1`, `_lod2`, ...) with optional texture caps and compression.
  def self.lod(
    input_path : String,
    options : Transforms::LodOptions = Transforms::LodOptions.new,
  ) : Transforms::LodReport
    Transforms::Lod.generate(input_path, options)
  end

  # Quantizes vertex attributes using `KHR_mesh_quantization`.
  def self.quantize(
    input_path : String,
    output_path : String,
    options : Transforms::QuantizeOptions = Transforms::QuantizeOptions.new,
  ) : Transforms::QuantizeReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Quantize.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Quantizes and encodes vertex/index buffers using `EXT_meshopt_compression`.
  def self.compress(
    input_path : String,
    output_path : String,
    options : Transforms::CompressOptions = Transforms::CompressOptions.new,
  ) : Transforms::CompressReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::MeshoptCompress.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Generates a convex hull, simplified trimesh, bounding-box, or voxel-remeshed collider for an asset.
  def self.collider(
    input_path : String,
    output_path : String,
    options : Transforms::ColliderOptions = Transforms::ColliderOptions.new,
  ) : Transforms::ColliderReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Collider.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Voxel-remeshes static triangle meshes via meshoptimizer.
  def self.remesh(
    input_path : String,
    output_path : String,
    options : Transforms::RemeshOptions = Transforms::RemeshOptions.new,
  ) : Transforms::RemeshReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Remesh.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Builds a continuous cluster LOD DAG hierarchy via meshoptimizer's clusterlod.h.
  def self.cluster_lod(
    input_path : String,
    options : Transforms::ClusterLodOptions = Transforms::ClusterLodOptions.new,
  ) : Transforms::ClusterLodReport
    doc = Document.load(input_path, strict: true)
    Transforms::ClusterLod.apply(doc, options)
  end

  # Collapses identical static mesh nodes into `EXT_mesh_gpu_instancing`.
  def self.instance(
    input_path : String,
    output_path : String,
    options : Transforms::InstanceOptions = Transforms::InstanceOptions.new,
  ) : Transforms::InstanceReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Instance.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Sanitizes scene hierarchy (bake negative scales, flatten empty nodes, scale, pivot, rename).
  def self.scene(
    input_path : String,
    output_path : String,
    options : Transforms::SceneOptions = Transforms::SceneOptions.new,
  ) : Transforms::SceneReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Scene.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Normalizes skeletal skinning (clamp weights, prune unused joints, validate/repair IBMs).
  def self.skin(
    input_path : String,
    output_path : String,
    options : Transforms::SkinOptions = Transforms::SkinOptions.new,
  ) : Transforms::SkinReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Skin.apply(doc, options)
    Packer.save_document(doc, output_path)
    report
  end

  # Bakes single-mesh surface maps (AO, curvature, thickness, bent normal) and optional packed ORM textures.
  def self.bake(
    input_path : String,
    output_path : String,
    options : Transforms::BakeOptions = Transforms::BakeOptions.new,
  ) : Transforms::BakeReport
    Transforms::Bake.run(input_path, output_path, options)
  end

  # Scans directories/assets for duplicate embedded/external images and identical meshes.
  def self.audit_dups(
    paths : Array(String),
    min_bytes : Int64 = 1024_i64,
    images_only : Bool = false,
    external_dirs : Array(String) = [] of String,
    jobs : Int32 = Parallel.default_jobs,
    pixel_hash : Bool = false,
  ) : AuditDups::AuditDupsReport
    AuditDups.run(paths, min_bytes: min_bytes, images_only: images_only, external_dirs: external_dirs, jobs: jobs, pixel_hash: pixel_hash)
  end

  # Generates a structured CI/CD report across assets (`md`, `html`, `sarif`, or `json`).
  def self.report(
    paths : Array(String),
    options : Report::ReportOptions = Report::ReportOptions.new,
  ) : Report::AssetReport
    Report.generate(paths, options)
  end

  # Polls paths for modified assets and runs `check`, `optimize`, or `tex` automatically.
  def self.watch(
    paths : Array(String),
    options : Watch::WatchOptions = Watch::WatchOptions.new,
    stdout : IO = STDOUT,
    stderr : IO = STDERR,
  ) : Watch::WatchCycleReport
    Watch.run(paths, options, stdout, stderr)
  end
end
