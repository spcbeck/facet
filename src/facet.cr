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
require "./facet/mesh_analyzer"
require "./facet/inspector"
require "./facet/packer"
require "./facet/lib_imgproc"
require "./facet/lib_basisu"
require "./facet/lib_meshopt"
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
require "./facet/transforms/reorder"
require "./facet/transforms/quantize"
require "./facet/transforms/meshopt_compress"
require "./facet/transforms/replace_image"
require "./facet/transforms/collider"
require "./facet/transforms/instance"
require "./facet/transforms/scene"
require "./facet/transforms/skin"
require "./facet/raster/tex_ops"
require "./facet/raster/tex"
require "./facet/raster/img_diff"
require "./facet/raster/montage"
require "./facet/raster/orm_pack"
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

module Facet
  VERSION = "0.3.1"

  def self.load(path : String, strict : Bool = true) : Document
    Document.load(path, strict: strict)
  end

  def self.external_dependencies(path : String) : Array(String)
    Document.external_dependencies(path)
  end

  def self.inspect(path : String, mesh_metrics : Bool = false) : Inspector::Report
    doc = Document.load(path, strict: true)
    Inspector.inspect(doc, mesh_metrics: mesh_metrics)
  end

  def self.uv_plot(
    input_path : String,
    output_path : String,
    options : MeshAnalyzer::UvPlotOptions = MeshAnalyzer::UvPlotOptions.new,
  ) : MeshAnalyzer::UvPlotReport
    doc = Document.load(input_path, strict: true)
    MeshAnalyzer.plot_uv(doc, output_path, options)
  end

  def self.check(path : String, config : Checker::CheckConfig = Checker::CheckConfig.new) : Checker::CheckResult
    Checker.check(path, config)
  end

  def self.pack(input_path : String, output_path : String) : Packer::PackResult
    Packer.pack(input_path, output_path)
  end

  def self.unpack(input_path : String, output_path : String) : Packer::UnpackResult
    Packer.unpack(input_path, output_path)
  end

  def self.extract(input_path : String, output_dir : String) : Packer::ExtractResult
    Packer.extract(input_path, output_dir)
  end

  def self.prune(input_path : String, output_path : String, strip_default_extensions : Bool = false) : Transforms::PruneReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Prune.apply(doc, strip_default_extensions: strip_default_extensions)
    Packer.save_document(doc, output_path)
    report
  end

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

  def self.dedup(input_path : String, output_path : String) : Transforms::DedupReport
    doc = Document.load(input_path, strict: true)
    report = Transforms::Dedup.apply(doc)
    Packer.save_document(doc, output_path)
    report
  end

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

  def self.orm_pack(
    output_path : String,
    options : Transforms::OrmPackOptions = Transforms::OrmPackOptions.new,
  ) : Transforms::OrmPackReport
    Transforms::OrmPack.pack(output_path, options)
  end

  def self.orm_unpack(
    input_path : String,
    output_dir : String,
    prefix : String? = nil,
    format : String = "png",
    quality : Int32 = 90,
  ) : Transforms::OrmUnpackReport
    Transforms::OrmPack.unpack(input_path, output_dir, prefix: prefix, format: format, quality: quality)
  end

  def self.tex(
    input_path : String,
    output_path : String,
    options : Transforms::TexOptions = Transforms::TexOptions.new,
    cache_dir : String? = nil,
  ) : Transforms::TexReport
    Transforms::Tex.run_file(input_path, output_path, options, cache_dir: cache_dir)
  end

  def self.montage(
    inputs : Array(String),
    output_path : String,
    options : Transforms::MontageOptions = Transforms::MontageOptions.new,
  ) : Transforms::MontageReport
    Transforms::Montage.build(inputs, output_path, options)
  end

  def self.img_diff(
    before_path : String,
    after_path : String,
    options : ImgDiff::Options = ImgDiff::Options.new,
  ) : ImgDiff::Report
    ImgDiff.compare(before_path, after_path, options)
  end

  def self.godot_imports(
    paths : Array(String),
    options : GodotImports::GodotImportOptions = GodotImports::GodotImportOptions.new,
  ) : GodotImports::GodotImportsReport
    GodotImports.run(paths, options)
  end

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

  def self.optimize(
    input_path : String,
    output_path : String,
    options : Transforms::OptimizeOptions = Transforms::OptimizeOptions.new,
    cache_dir : String? = nil,
  ) : Transforms::OptimizeReport
    Transforms::Optimize.run(input_path, output_path, options, cache_dir: cache_dir)
  end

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

  def self.diff(before_path : String, after_path : String) : Diff::DiffReport
    Diff.compare(before_path, after_path)
  end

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

  def self.lod(
    input_path : String,
    options : Transforms::LodOptions = Transforms::LodOptions.new,
  ) : Transforms::LodReport
    Transforms::Lod.generate(input_path, options)
  end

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

  def self.audit_dups(
    paths : Array(String),
    min_bytes : Int64 = 1024_i64,
    images_only : Bool = false,
    external_dirs : Array(String) = [] of String,
    jobs : Int32 = Parallel.default_jobs,
  ) : AuditDups::AuditDupsReport
    AuditDups.run(paths, min_bytes: min_bytes, images_only: images_only, external_dirs: external_dirs, jobs: jobs)
  end

  def self.report(
    paths : Array(String),
    options : Report::ReportOptions = Report::ReportOptions.new,
  ) : Report::AssetReport
    Report.generate(paths, options)
  end

  def self.watch(
    paths : Array(String),
    options : Watch::WatchOptions = Watch::WatchOptions.new,
    stdout : IO = STDOUT,
    stderr : IO = STDERR,
  ) : Watch::WatchCycleReport
    Watch.run(paths, options, stdout, stderr)
  end
end
