# Changelog

All notable changes to `facet` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.10.0] - 2026-12-22

### Added
* **Material & vertical envelope check budgets (`Facet::BudgetConfig`, `Facet::Checker`):** Added `require_materials`, `forbid_material_prefixes`, `forbid_material_regexes`, `min_y_min`, `min_y_max`, `max_y_min`, and `max_y_max` validation rules and CLI flags.
* **Meshoptimizer exponential & animation filters (`Facet::Transforms::MeshoptCompress`, `Facet::LibMeshopt`):** Added `filter_exp`, `exp_bits`, `compress_animations`, and `quat_bits` options and CLI flags for floating-point exponential filtering and quaternion animation compression.

## [0.9.0] - 2026-12-17

### Added
* **UV channel inspection (`Facet::Inspector`, `inspect`):** Added `uv_channels` to `Inspector::Report` and `Inspector::MeshSummary` (both standard and fast inspect modes) and surfaced UV channel counts in `facet inspect` text (`UV channels: N`, `uvs=N`) and JSON output.
* **Missing referenced `TEXCOORD_<n>` check (`Facet::Checker`):** Added `MESH_PRIMITIVE_TOO_FEW_TEXCOORDS` validation when a primitive's material explicitly references `texCoord > 0` (such as `occlusionTexture.texCoord: 1`) without a matching `TEXCOORD_<n>` attribute on the primitive.

### Fixed
* **Multi-UV preservation during simplification (`Facet::Transforms::Simplify`):** Updated `pack_simplify_attributes` to pack all `TEXCOORD_n` VEC2 attributes (up to meshoptimizer's 32-float limit) instead of only `TEXCOORD_0`, so UV2 chart seams and baked AO coordinates are weighted during `meshopt_simplifyWithAttributes`.
* **Normal-map `texCoord` lookup during tangent generation (`Facet::Transforms::Tangents`):** Respected `normalTexture.texCoord` (and `KHR_texture_transform.texCoord` on `normalTexture`) rather than hardcoding `TEXCOORD_0`.
* **Preserving `texCoord`, `extensions`, and `extras` on slot rebinding (`Facet::Transforms::MaterialBind`):** Retained existing `texCoord`, `extensions`, and `extras` metadata when re-binding material texture slots (including `occlusionTexture`).

## [0.8.0] - 2026-12-16

### Added
* **PBR texture slot binding without Blender (`Facet::Transforms::MaterialBind`, `mat`, `replace-image`):** Added `--set-texture`, `--bind-slot`, `--bind-orm`, and `--orm-ao`/`--orm-roughness`/`--orm-metallic`/`--orm-format` flags to embed images/samplers/textures onto previously untextured material slots (`baseColorTexture`, `normalTexture`, `metallicRoughnessTexture`, `occlusionTexture`, `emissiveTexture`) with optional inline ORM channel packing.
* **Material & node preservation rules (`optimize`, `join`, `dedup`, `atlas`, `prune`, `lod`):** Added glob-aware `--preserve-material` and `--preserve-node` filtering across `dedup`, `join`, `atlas`, `optimize`, and `prune` so matching materials and node subtrees are never collapsed, re-atlased, merged, or pruned.
* **Pivot, grounding & material-convention checks (`Facet::Checker`, `Facet::BudgetConfig`, `check`):** Added `--min-y`, `--max-y`, `--y-tol`, `--center-x-tol`, `--center-z-tol`, `--require-material-prefix`, `--forbid-untextured-materials`, and `--allow-untextured-material`/`--allow-untextured-materials` CLI flags and budget manifest fields.
* **Montage layout & fitting upgrades (`Facet::Transforms::Montage`, `montage`):** Added `--cols auto` grid selection, `--fit contain|cover|stretch` aspect-preserving cell fitting for `--tile-size`, and automatic multi-line label/title scaling, wrapping, and truncation.

## [0.7.1] - 2026-12-15

### Added
* **Native Windows (`windows-x86_64`) static build & release packaging (`ext/build_all.ps1`):** Added an MSVC `/MT` extension build script linking `vcpkg` static `libwebp` and `zlib`, a `windows-latest` CI matrix job, and a standalone `facet-v*-windows-x86_64.zip` release artifact verified with `dumpbin /dependents`.
* **Visual QA & surface-baking demos (`assets/demo_qa_montage.png`, `assets/demo_bake_uv.png`):** Added montage and UV/bake visual previews and restructured `README.md` with quickstart terminal output, upfront benchmarks, platform notes, and Geode ecosystem context.

### Changed
* **Standalone static Linux & macOS release binaries (`scripts/build_static_macos.sh`, `ext/build_imgproc.sh`, `.github/workflows/release.yml`):** Switched `linux-x86_64` and `linux-arm64` release builds to static Alpine musl binaries (verified with `readelf -d`) and `darwin-arm64` release builds to statically link `libcrypto`, `libwebp`, `libsharpyuv`, `libpcre2-8`, and `libgc` (verified with `otool -L`).

### Fixed
* **Windows path normalization (`Document.resolve_uri_path`, `GodotImports`, `Optimize`, `Tex`, `Watch`, specs):** Fixed forward-slash vs. backslash prefix checks, case-insensitive Windows drive comparisons, `Signal` resets in `watch.cr`, and platform-safe spec assertions so all 188 specs pass on Windows.

## [0.7.0] - 2026-12-11

### Added
* **glTF 2.0 JSON schema, spec semantics & 21 KHR/EXT extension validators (`Facet::Checker`):** Added default structural/schema checks (`UNEXPECTED_PROPERTY` via `json_unmapped`, node matrix/TRS/invertibility/weights/skin checks, primitive mode/attribute types/counts/`POSITION` `min`/`max`/morph targets/`MESH_PRIMITIVE_GENERATED_TANGENT_SPACE`, material/sampler/camera/image checks, skin/animation checks in `src/facet/checker/schema_spec.cr`), `EXTENSION_UNDECLARED` / `EXTENSION_REQUIRED_MISSING` + 21 `KHR_*`/`EXT_*` extension validators (`src/facet/checker/extensions.cr`), and `--deep` binary checks for tangents, skin weights, animation timestamp monotonicity, and image MIME magic bytes (`src/facet/checker/deep.cr`).
* **Cross-ecosystem feature comparison & benchmark harnesses (`bench/COMPARISON.md`, `bench/tools_src/`, `bench/setup.sh`, `bench/run.py`):** Added a 9-ecosystem feature matrix and live benchmarks comparing `facet` against `@gltf-transform/cli`, `gltfpack`, `gltf_validator`, Rust (`gltf` + `meshopt`), Python (`pygltflib` + `trimesh`), headless Blender (`bpy`), and ImageMagick, plus a `Benchmarks & Ecosystem Comparison` summary in `README.md`.

### Changed
* **Default quality & compression upgrades (`Simplify`, `NativeImage`/`Resize`, `MeshoptCompress`):** Enabled attribute-aware mesh simplification (`meshopt_simplifyWithAttributes` preserving `NORMAL`, `TEXCOORD_0`, and `COLOR_0`), sRGB linear-light Lanczos4 downsampling (`STBIR_TYPE_UINT8_SRGB`) for color textures, sharper/smaller WebP (`use_sharp_yuv=1`, `method=5`, lossless `quality=85`), alpha-stripped RGB + `zlib` PNG encoding (`ext/build_imgproc.sh`), and pre-compression `Reorder` + `level=3` defaults in `MeshoptCompress` (shrinking `DragonAttenuation.glb` from `2.22 MiB` to `1.71 MiB`).

### Fixed
* **Parallel cache directory creation (`Facet::Cache.ensure_dir` in `src/facet/cache.cr`):** Rescued `File::AlreadyExistsError` during recursive directory creation so concurrent `facet check --deep --cache` runs under `-Dexecution_context` never race on shared cache/shard directories.

## [0.6.0] - 2026-12-10

### Added
* **Single-mesh UV surface baker (`Facet.bake` / `Facet::Transforms::Bake`, `facet bake`):** Implemented a CPU binned-SAH BVH raycaster, conservative UV triangle rasterizer, and wavefront UV margin bleed/dilation pipeline supporting self-AO (`ao`), curvature (`curvature`), inverted-normal thickness (`thickness`), and bent-normal (`bent_normal`) baking, optional ORM channel packing (`--pack-orm`), PNG/WebP (`EXT_texture_webp`) output, embedded/external export, shell completions, and specs.

### Fixed
* **Reporting, duplication audit & vertex welding (`Facet::Report`, `Facet::AuditDups`, `Facet::Checker`, `Facet::Transforms::Weld`, `Facet::Raster::OrmPack`, `Facet::GodotImports`):** Hardened unified inspection/check reporting, duplicate image detection, weld tolerances, ORM packing, and Godot import audit edge cases.

## [0.5.1] - 2026-12-09

### Fixed
* **Concurrency & thread bounding (`Parallel`, `Tex`, `Optimize`, `Lod`):** Synchronized shared `ExecutionContext::Parallel` reuse via `@@pool_mutex`, bounded inner `ktx2_threads`/`jobs` under outer batch workers, and switched output/import writes to `FS.atomic_write`.
* **glTF correctness & meshopt (`Document`, `Quantize`, `Atlas`, `Weld`, `Simplify`, `Reorder`):** Emitted unnormalized raw glTF accessor `min`/`max` bounds per glTF 2.0 §3.7.2.1, synchronized `EXT_meshopt_compression` lazy decoding and fallback buffer handling, excluded `EXT_mesh_gpu_instancing` nodes from position quantization, and skipped undecodable/KTX2 textures in atlas packing with safe AO defaults.
* **Raster diff & Godot `.import` regex (`ImgDiff`, `GodotImports`):** Included alpha channel deltas in `ImgDiff`, fixed corner background selection and transparent pixel checks, deduplicated colliding heatmap filenames atomically, and allowed spaces in `ORPHAN_REF_REGEX`.

## [0.5.0] - 2026-12-09

### Added
- **Decoded pixel-hash duplicate auditing (`Facet.audit_dups(..., pixel_hash: true)`):** Added `--pixel-hash` and per-format/duplicate breakdown statistics across embedded textures and external directories.
- **External image extraction (`Facet::Transforms::ExternalizeImages`):** Added `--external-dir`, `--pixel-hash`, `--link-only`, `--format`, `--quality`, `--lossless`, material/slot filtering via `MaterialSlots` (`src/facet/material_slots.cr`), and CLI command support.
- **Single-pass LOD & simplify protection:** Added `emit_lods`, `lod_output_dir`, `simplify_skip_materials`, `simplify_protect_prefixes`, `lod_skip_materials`, and `lod_protect_prefixes` in `OptimizeOptions`, `LodOptions`, `PipelineConfig`, and `Transforms::Simplify`.
- **Expanded checking & raster diffs:** Added `include_metrics`, `check_animation_overlaps`, array `PREFIX=MIN` parsing in `BudgetConfig`, plus multi-diff and GLB render montage enhancements (`Facet::Raster::ImgDiff`, `Facet::Raster::Montage`).

## [0.4.0] - 2026-12-09

### Added
- Linear peak-preserving emissive texture downsampling (`Facet::Transforms::Resize`).
- External URI path traversal protection in `Facet::Document.resolve_uri_path` and `Facet::Checker` (`UNSAFE_URI` diagnostics for escaping paths, URI schemes, percent-encoded traversal, absolute paths, null bytes, and external symlinks), plus `spec/uri_safety_spec.cr`.
- GitHub Actions workflows (`.github/workflows/ci.yml` for formatting, Ameba lint, Linux/macOS native builds, standard and `-Dexecution_context` specs; `.github/workflows/release.yml` for tagged `v*` binary releases).
- Documented all 37 CLI subcommands, `ext/basisu` build requirements, and shell completions in `README.md`.
- Explicit `draco_primitives_skipped` reporting and CLI `stderr` warnings across geometry transforms (`weld`, `join`, `simplify`, `reorder`, `tangents`, `quantize`, `compress`).
- Watch mode write-settling debouncing (`--debounce`), `Channel(Nil)` + `select`/`timeout` interruptible polling, and `SIGINT`/`SIGTERM` graceful shutdown (`facet watch`).
- Auto-enabled BasisU SSE4.1 on `x86_64`/`amd64` (`ext/build_basisu.sh`) and parallel compilation in `ext/build_meshopt.sh`.
- Expanded adversarial binary/FFI, sparse accessor, Draco, watch, `collider`, `instance`, and `orm-pack` specs (`spec/hardening_and_edge_cases_spec.cr`).
- Shell completion generator command (`facet completions bash|zsh|fish`) with subcommand parity specs (`spec/completions_spec.cr`).
- Shared CLI option-parsing helper (`Facet::CLI::CommandParser`) and Crystal API docstrings across public modules and `Facet` entrypoints (`crystal docs`).

### Fixed
- Hardened sparse accessor decoding and unnormalized `min`/`max` validation per glTF 2.0 §3.7.2.1 (`AccessorView#read_raw_component` and `Checker`).

## [0.3.2] - 2026-12-08

### Fixed
- Preserved live Godot 4 `.md5` sidecars during orphan import pruning (`facet godot-imports --prune-orphans`).

## [0.3.1] - 2026-12-08

### Fixed
- Cleaned unpacked extension references, preserved hierarchy when baking negative scales (`facet scene --bake-negative-scale`), overwrote LOD tangents during `facet lod`, and hardened Godot import normalization rules.

## [0.3.0] - 2026-12-08

### Changed
- **Breaking (Crystal API)**: Renamed five public non-nullable `Bool` getters to idiomatic `?` query methods (`Facet::Transforms::MatEntry#double_sided?`, `Facet::ImgDiff::Report#resized?`, `Facet::ImgDiff::Report#passed?`, `Facet::Transforms::MontageOptions#diff_mode?`, and `Facet::Transforms::MontageReport#passed?`). JSON field names and CLI behavior remain unchanged.
- Split `src/facet/checker.cr` and `src/facet/transforms/join.cr` into cohesive submodules (`checker/{structural,budgets,textures_and_uv,deep}.cr` and `transforms/join/{static,animated}.cr`).
- Reused `Fiber::ExecutionContext::Parallel` worker pool across `Parallel.map` calls under `-Dexecution_context`.
- Resolved all remaining Ameba performance, naming, and style issues (`0` failures across 106 files).

## [0.2.0] - 2026-12-07

### Changed
- **Breaking**: Removed the `crimage` runtime Crystal shard dependency (now zero external Crystal shard dependencies; backed directly by vendored C/C++ libraries in `ext/`).
- Reorganized internal and public module layout (`pipelines/`, `raster/`, `enums.cr`, `glob.cr`, `fs.cr`).

## [0.1.0] - 2026-12-07

### Added
- Initial `facet` 0.1.0 glTF 2.0 / GLB library and multi-core asset pipeline CLI.
