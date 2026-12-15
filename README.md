# facet

A fast, standalone **glTF 2.0 / GLB** CLI and Crystal library for inspecting, validating, optimizing, baking, and visually diffing 3D game and web assets. Built in Crystal with vendored C/C++ libraries (`meshoptimizer`, `stb_image*`, `basis_universal`, and `libwebp`), every transformation output is verified against Khronos `gltf_validator` with **0 spec errors**.

![facet Visual QA Montage](assets/demo_qa_montage.png)

*Generated with `facet optimize` (50% simplification, tangents, 1K WebP, Meshopt compression) and `facet montage --diff --label-from-glb`.*

## Why facet?

- **Single standalone binary:** ~9–14 MiB native executable for Windows (`x86_64`), macOS (Apple Silicon), and Linux (`x86_64`, `arm64`) with zero runtime dependencies.
- **One pipeline from lint to QA:** Combines `inspect`, Khronos-verified `--deep` validation, CI budget gates (`--max-triangles`, `--config`, SARIF reports), Meshopt optimization/LODs, WebP/KTX2 texture cooking, CPU surface baking, and SSIM visual diffing.
- **Fast on large batches:** Validates a 20-GLB (~100 MiB) directory in **27.81 ms** (**30.6× faster** than `gltf_validator`) and optimizes it in **435.61 ms** (**8.5× faster** than parallel `gltf-transform`).
- **0 validator errors:** All container, geometry, material, skinning, and texture transforms pass Khronos `gltf_validator` cleanly.

## Quickstart

Download the archive for your platform (`facet-v*-windows-x86_64.zip`, `facet-v*-darwin-arm64.tar.gz`, `facet-v*-linux-x86_64.tar.gz`, or `facet-v*-linux-arm64.tar.gz`) from [GitHub Releases](https://github.com/spcbeck/facet/releases), verify against `SHA256SUMS.txt`, and place `bin/facet` (`bin/facet.exe` on Windows) on your `PATH`.

> **macOS note:** If you download the archive through a browser instead of `curl`/`gh`, clear Gatekeeper quarantine once with `xattr -d com.apple.quarantine ./facet`.

```sh
# 1. Inspect geometry, draw calls, bounds, images, and estimated VRAM
facet inspect DamagedHelmet.glb

# 2. Validate glTF 2.0 structure, binary buffers, and asset budgets
facet check DamagedHelmet.glb --deep --max-triangles 20k --max-draw-calls 5 --max-texture-size 2048 --require-pow2

# 3. Simplify 50%, precompute tangents, cap textures to 1K WebP, apply Meshopt, and diff
facet optimize DamagedHelmet.glb -o DamagedHelmet_opt.glb --simplify-ratio 0.5 --tangents --max-size 1024 --format webp --lossless-data --compress
facet diff DamagedHelmet.glb DamagedHelmet_opt.glb
```

<details>
<summary>Example output on DamagedHelmet.glb</summary>

```text
$ facet check DamagedHelmet.glb --deep --max-triangles 20k --max-draw-calls 5 --max-texture-size 2048 --require-pow2
[PASS] DamagedHelmet.glb (0 error(s), 1 warning(s))
  WARNING [MESH_PRIMITIVE_GENERATED_TANGENT_SPACE] meshes[0].primitives[0].material: Material requires a tangent space but primitive has no TANGENT attribute

$ facet optimize DamagedHelmet.glb -o DamagedHelmet_opt.glb --simplify-ratio 0.5 --tangents --max-size 1024 --format webp --lossless-data --compress
Optimized DamagedHelmet.glb -> DamagedHelmet_opt.glb
  Size: 3.6 MiB -> 2.2 MiB (saved 1.4 MiB, 38.84%)

$ facet diff DamagedHelmet.glb DamagedHelmet_opt.glb
Diff: DamagedHelmet.glb -> DamagedHelmet_opt.glb

  File size          3.6 MiB -> 2.2 MiB      -1.4 MiB (-38.84%)
  Est. VRAM         80.0 MiB -> 20.0 MiB     -60.0 MiB (-75.0%)
  Triangles            15452 -> 7726         -7726 (-50.0%)
  Vertices             14556 -> 8532         -6024 (-41.38%)
  Draw calls               1 -> 1            0 (0.0%)
  Meshes                   1 -> 1            0 (0.0%)
  Materials                1 -> 1            0 (0.0%)
  Images                   5 -> 5            0 (0.0%)
  Animations               0 -> 0            0
  Dimensions     [1.89, 1.802, 2.0] -> [1.889, 1.8019, 1.9999]
```

</details>

## Benchmarks & Ecosystem Comparison

Measured on macOS (`Darwin arm64`, 10 cores, `runs=5`, `warmup=2`, `batch=10`) against `@gltf-transform/cli` v4.5.1 (TypeScript/Node.js), `gltfpack` v1.3 (C++), `gltf_validator` 2.0.0-dev.3.10 (Dart), `gltf`+`meshopt` (Rust), `pygltflib` & `trimesh` (Python), headless `Blender` 5.3.0 (`bpy`), and ImageMagick:

| Benchmark | `facet` | Competitor Baseline(s) |
| :--- | :---: | :--- |
| **Inspect Heavy** (`DragonAttenuation.glb`, 6.11 MiB) | **7.76 ms** | `rust (gltf)` 4.84 ms · `pygltflib` 54.95 ms · `trimesh` 103.66 ms · `gltf-transform` 228.21 ms · `Blender` 825.85 ms |
| **Validate Heavy** (`DragonAttenuation.glb`) | **13.89 ms** (`--deep`) | `gltf_validator` 163.02 ms (**11.7× faster**) |
| **Pack** `.gltf → .glb` (`DamagedHelmet`) | **10.75 ms** | `gltfpack` 10.68 ms · `gltf-transform` 220.03 ms · `trimesh` 316.48 ms · `Blender` 1374.12 ms |
| **Simplify 50% Heavy** (`DragonAttenuation.glb`) | **114.73 ms** (`2.76 MiB`) | `gltfpack` 84.64 ms (`2.67 MiB`) · `gltf-transform` 299.65 ms (`3.93 MiB`) · `Blender` 1749.83 ms (`4.05 MiB`) |
| **Meshopt Compress** (`DragonAttenuation.glb`) | **106.42 ms** (`1.71 MiB`) | `gltf-transform` 306.94 ms (`1.80 MiB`, **2.9× faster**) · `gltfpack` 45.72 ms (`1.52 MiB`) |
| **20-GLB Dir Validate** (~100 MiB) | **27.81 ms** | `gltf_validator` (multi-core) 850.83 ms (**30.6× faster**) |
| **20-GLB Dir Optimize** (~100 MiB) | **435.61 ms** | `gltf-transform` parallel (P=10) 3693.19 ms (**8.5× faster**) / seq 10114.06 ms (**23.2× faster**) |
| **Visual QA SSIM Diff** (1024px PNG) | **1275.58 ms** (`811.3 KiB`) | `magick compare` 1382.97 ms (`919.6 KiB`, **1.08× faster**) |
| **Install Footprint** | **8.59 MiB** (single binary) | `@gltf-transform/cli` 43.11 MiB · Python venv 40.22 MiB · `gt`+`val`+`gp` combined 51.62 MiB |

* See [`bench/COMPARISON.md`](bench/COMPARISON.md) for the full 9-tool feature matrix and all 23 benchmark tables (measured on `v0.6.0`), and [`bench/README.md`](bench/README.md) to reproduce locally (`./bench/setup.sh` && `./bench/run.py`).

## Surface Baking & UV QA

`facet` includes a CPU BVH raycaster for single-mesh surface baking (`ao`, `curvature`, `thickness`, `bent_normal`) and UV overlap/texel-density plotting with no GPU or DCC dependency:

![facet UV Plot and Surface Baking](assets/demo_bake_uv.png)

```sh
facet uv-plot DragonAttenuation.glb -o dragon_uv.png --size 512 --material Dragon
facet bake DragonAttenuation.glb -o baked/ --material Dragon --maps ao,curvature,bent_normal --size 512 --samples 32 --bleed 8
facet montage dragon_uv.png baked/*_ao.png baked/*_curvature.png baked/*_bent_normal.png -o demo_bake_uv.png --cols 4 --tile-size 320x320 --labels "UV Plot,Baked Self-AO,Curvature,Bent Normal"
```

## Command Reference

Run `facet help <command>` or `facet <command> --help` for full flags on any of the 39 subcommands (`-v`/`--version`, `-h`/`--help`).

```sh
# Generate shell completions
facet completions zsh > ~/.zfunc/_facet
```

### Inspect, Validate & CI Reporting

```sh
# Inspect a file or an entire asset directory (supports --jobs N and fast --animations-only)
facet inspect model.glb
facet inspect assets/ --jobs 8 --json
facet inspect assets/ --animations-only --json

# Validate glTF 2.0 structure, binary data (--deep), CI budgets, per-category manifest (--config), and pipeline assertions
facet check model.glb --deep --max-triangles 50k --max-draw-calls 20 --max-texture-size 2048 --max-file-size 5MB --require-pow2
facet check ship.glb --require-node CockpitPivot --require-normals --require-uvs textured --target-length 12.0 --length-axis z
facet check assets/ --deep --no-anim-overlaps --config budgets.json --include-metrics --jobs 8 --quiet --json

# Compare two exports (triangles, draw calls, VRAM, bounds, added/removed nodes)
facet diff ship_v1.glb ship_v2.glb

# Find duplicate embedded images & identical meshes across your asset library (including decoded pixel hashing)
facet audit-dups assets/ --external-dir textures/ --pixel-hash --top 15

# Generate Markdown, HTML, SARIF, or JSON CI/CD asset reports
facet report assets/ --format sarif -o report.sarif --config budgets.json --deep --fail-on-error

# Poll paths and auto-run check, optimize, or tex on modified assets
facet watch assets/ --action check --config budgets.json --interval 500
```

### Container I/O & Embedded Resource Editing

```sh
# Pack .gltf (+ external .bin / textures) into a self-contained .glb (or keep shared external textures unembedded)
facet pack scene.gltf -o scene.glb
facet pack scene.gltf -o scene_shared.glb --external-dir textures/ --pixel-hash

# Unpack .glb into .gltf + external .bin and extracted image files
facet unpack scene.glb -o unpacked/scene.gltf

# Extract all or material/slot-filtered textures (optionally transcoding WebP <-> PNG)
facet extract scene.glb -o textures/
facet extract ship.glb -o paint_maps/ --material "*Hull*" --slot basecolor --slot normal --format png

# Swap embedded image(s) in place without unpacking or re-baking (by name/index or material:slot)
facet replace-image ship.glb -o ship_livery.glb --target albedo --with new_livery.png
facet replace-image ship.glb --in-place --material-slot "*Hull_PBR:basecolor=albedo.png" --preserve-format --lossless

# Link embedded images to matching files in --external-dir (or extract unmatched ones)
facet externalize-images ship.glb -o ship_shared.glb --external-dir textures/ --pixel-hash --link-only
```

### Geometry, Scene, Skinning & Material Transforms

```sh
# Merge static meshes sharing materials to cut draw calls (protecting swappable variant subtrees)
facet join ship.glb -o ship_joined.glb --preserve-prefix Variant_

# Collapse identical static meshes into EXT_mesh_gpu_instancing
facet instance forest.glb -o forest_instanced.glb --min-instances 3

# Simplify mesh triangles and optimize vertex cache (protecting beacons/canopies/glass)
facet simplify fighter.glb -o fighter_lod1.glb --ratio 0.5 --error 0.01 --skip-materials "*Glass*,*Beacon*" --protect-prefixes "Beacon_"

# Optimize vertex cache, overdraw, and vertex fetch locality without decimating
facet reorder fighter.glb -o fighter_reordered.glb --overdraw-threshold 1.05

# Generate convex hull, simplified trimesh, or AABB colliders
facet collider prop.glb -o prop_col.glb --mode convex --max-verts 64

# One-command LOD generation (_lod1, _lod2, ...) with optional texture caps, protection & compression
facet lod fighter.glb -o dist_lods/ --tiers 0.5@1024,0.2@512 --join --preserve-prefix Variant_ --skip-materials "*Glass*" --format webp --lossless-data

# Quantize geometry attributes (KHR_mesh_quantization)
facet quantize ship.glb -o ship_quant.glb

# Quantize + compress vertex/index buffers (EXT_meshopt_compression)
facet compress ship.glb -o ship_comp.glb

# Merge duplicate vertices into indexed geometry
facet weld model.glb -o welded.glb

# Precompute VEC4 TANGENT attributes on normal-mapped meshes
facet tangents ship.glb -o ship_tan.glb

# Clean up animation clips (drop, rename, strip channel, resample redundant keyframes)
facet anim ship.glb -o ship_clean.glb --strip-channel crew_idle:Canopy_Pivot --resample

# Scene transforms: bake negative scales, flatten empty wrappers, unit scaling, axis/pivot adjustments, rename nodes
facet scene raw.gltf -o fixed.glb --bake-negative-scale --flatten-empty --cm-to-m --pivot bottom-center

# Normalize scene bounds (center, ground y=0, uniform scale)
facet normalize model.glb -o normalized.glb --ground --scale-to 2.0

# Clamp/renormalize bone weights, prune unused joints, and repair inverse bind matrices
facet skin character.glb -o character_skinned.glb --max-influences 4 --weight-threshold 1e-4

# List or batch-patch material factors and extensions
facet mat ship.glb --list
facet mat ship.glb -o ship_matte.glb --match "*Hull*" --roughness 0.8 --strip-default-extensions

# Prune unreferenced resources and compact buffer gaps
facet prune model.glb -o pruned.glb

# Deduplicate identical images, textures, materials, and accessors
facet dedup model.glb -o deduped.glb

# One-command optimize preset (single file, parallel batch, or single-pass optimize + LOD emission)
facet optimize model.glb -o optimized.glb --max-size 1024 --format webp --lossless-data --compress
facet optimize model.glb -o dist/model.glb --max-size 1024 --format webp --compress --emit-lods --lod-tiers 0.5@512,0.25@256
facet optimize raw_assets/ -o dist_assets/ --max-size 1024 --jobs 8
```

### Textures, Atlasing, Raster QA & Godot Pipeline

```sh
# Fast SIMD resize and/or re-encode glTF/GLB textures (WebP --lossless-data or native BasisU KTX2)
facet resize model.glb -o resized.glb --max-size 2048 --orm-max-size 1024 --format webp --quality 85 --lossless-data
facet resize model.glb -o model_ktx2.glb --format ktx2 --ktx2-mode auto

# Bin-pack opaque materials into texture atlases and remap UVs
facet atlas prop.glb -o prop_atlased.glb --max-size 2048 --padding 4 --format webp

# Resize, renormalize normals, flip normal-Y, derive height-to-normal, or convert standalone textures
facet tex textures/ -o dist_textures/ --max-size 1024 --format webp --lossless-data --jobs 8

# Pack separate AO / Roughness / Metallic maps into one glTF ORM texture
facet orm-pack --ao ao.png --roughness rough.png --metallic metal.png -o orm.png --size 1024

# Bake single-mesh surface maps (self-AO, curvature, thickness, bent normal) to disk or embedded ORM inside a GLB
facet bake model.glb -o baked_maps/ --maps ao,curvature,thickness,bent_normal --size 1024 --samples 32 --bleed 8
facet bake model.glb -o model_ao.glb --maps ao --pack-orm --format webp --lossless

# Render TEXCOORD_0 wireframe/overlap PNG and UV/texel-density metrics
facet uv-plot model.glb -o model_uv.png --size 1024 --all

# Compare renders (single pair or multi-view --pair NAME=BEFORE:AFTER with combined JSON + heatmaps)
facet img-diff before.png after.png --heatmap diff.png --min-fg-ssim 0.98
facet img-diff --pair front=f0.png:f1.png --pair rear=r0.png:r1.png --heatmap-dir diffs/ --min-fg-ssim 0.98 --json

# Stitch raster images into a labeled grid montage (with paired --diff heatmap & --label-from-glb stats)
facet montage before.png after.png -o sheet.png --cols 2 --diff --min-ssim 0.95
facet montage before.png after.png -o sheet_qa.png --diff --label-from-glb before.glb --label-from-glb after.glb --title "QA {name} ({tris} tris)"

# Normalize Godot .import texture params against rules and prune orphaned .ctex/.md5 artifacts
facet godot-imports project/assets --config godot_rules.json --prune-orphans --jobs 8
```

## Platform Support & Known Limitations

- **Prebuilt standalone binaries:** Published for Windows (`windows-x86_64` `.zip`), macOS (`darwin-arm64`), and Linux (`linux-x86_64`, `linux-arm64`) on [GitHub Releases](https://github.com/spcbeck/facet/releases).
- **Draco compression (`KHR_draco_mesh_compression`):** `facet` supports full encode and decode for `EXT_meshopt_compression` and `KHR_mesh_quantization`. Draco-compressed primitives have their buffer references preserved during non-destructive passes like `prune`, and are skipped with a warning during geometry transforms (`simplify`, `lod`, `join`, `weld`, `bake`, `tangents`, `quantize`, `compress`). See [`ROADMAP.md`](ROADMAP.md) for background and planned decode support.

## Build from Source & Library Usage

### Build from source

Build the vendored C/C++ static libraries (`ext/meshoptimizer`, `ext/imgproc`, and `ext/basisu`, with optional `libwebp` via `pkg-config`/Homebrew) once, then compile with Crystal `>= 1.22.0` (`--jobs N` multi-core parallel execution is enabled by default):

```sh
sh ext/build_all.sh
shards build --release
```

The standalone binary is placed at `bin/facet`. For a self-contained macOS release binary with Homebrew libraries statically linked, run `sh scripts/build_static_macos.sh`.

On Windows (from a Visual Studio x64 Developer PowerShell with Crystal `>= 1.22.0` and `vcpkg`):

```pwsh
vcpkg install libwebp:x64-windows-static zlib:x64-windows-static
pwsh -File ext/build_all.ps1
shards build --release --static
```

### Use as a Crystal shard

Add `facet` to your `shard.yml`:

```yaml
dependencies:
  facet:
    github: spcbeck/facet
```

```crystal
require "facet"

doc = Facet.load("model.glb")
report = Facet::Inspector.inspect(doc)
puts "Triangles: #{report.triangles}, Draw calls: #{report.draw_calls}"

check = Facet.check("model.glb", Facet::Checker::CheckConfig.new(max_triangles: 50_000_i64))
abort "Budget failed" unless check.passed?
```

## Part of the Geode Ecosystem

`facet` works standalone, and also serves as the 3D/glTF engine inside [`geode`](https://github.com/spcbeck/geode), a unified asset pipeline orchestrator for Godot 4 and web projects that coordinates 3D meshes, PBR textures, 2D atlases, audio, shaders, and CI regression diffs from one `geode.yml` manifest.
