# Cross-Ecosystem glTF 2.0 Tool Comparison & Benchmarks

This document compares **`facet` v0.6.0** (current release is **v0.7.0**, which added `KHR_gaussian_splatting`, `KHR_physics_rigid_bodies`, XUASTC/UASTC HDR KTX2, and `meshoptimizer` 1.3 remesh/clusterlod; Crystal + vendored `meshoptimizer`, `stb_image*`, `basis_universal`, and optional `libwebp`) against the most widely used glTF 2.0 CLI tool or library in each major programming ecosystem, combining a **feature matrix** with **measured benchmarks** run on the same machine.

---

## 1. Ecosystem Lineup

| Ecosystem | Tool / Library | Version Tested | Architecture & Distribution | Live Benchmarked? |
| :--- | :--- | :--- | :--- | :---: |
| **Crystal** | **[`facet`](../README.md)** | `0.6.0` | Single native binary (`8.59 MiB`) + Crystal shard library; multi-core via `-Dexecution_context` | Yes |
| **TypeScript / Node.js** | **[`@gltf-transform/cli`](https://gltf-transform.dev/)** | `4.5.1` | Node.js v26.8.1 CLI + modular JS/TS SDK (`node_modules` `43.11 MiB`, plus WASM/native codecs) | Yes |
| **C++** | **[`gltfpack`](https://meshoptimizer.org/gltf/)** | `1.3` | Single native C++ binary (`3.12 MiB`, reference CLI for `meshoptimizer`) | Yes |
| **Dart** | **[`gltf_validator`](https://github.com/KhronosGroup/glTF-Validator)** | `2.0.0-dev.3.10` | Khronos official spec validator compiled to native binary (`5.39 MiB`) | Yes |
| **Rust** | **[`gltf`](https://crates.io/crates/gltf)** + **[`meshopt`](https://crates.io/crates/meshopt)** | `1.4.1` + `0.7.0` | Composable library crates wrapped in a thin `--release` harness ([`rust_gltf_bench`](tools_src/rust_gltf_bench/src/main.rs), `1.70 MiB`) | Yes |
| **Python** | **[`pygltflib`](https://gitlab.com/dodgyville/pygltflib)** & **[`trimesh`](https://trimesh.org/)** | `1.16.5` & `5.2.4` | Pure-Python glTF schema wrapper / general 3D mesh & scene library (`venv` `40.22 MiB` w/ `numpy`+`pillow`) | Yes |
| **DCC (C++ / Python)** | **[`Blender`](https://www.blender.org/)** (`bpy` headless) | `5.3.0` | Full 3D DCC suite driven via `--background --python` ([`blender_gltf_bench.py`](tools_src/blender_gltf_bench.py)) | Yes |
| **C# / .NET** | **[`SharpGLTF`](https://github.com/vpenades/SharpGLTF)** | — | .NET glTF 2.0 Toolkit + Schema2 library (library-first, no official standalone CLI) | No (`dotnet` not installed) |
| **Go** | **[`qmuntal/gltf`](https://github.com/qmuntal/gltf)** | — | Pure-Go glTF 2.0 encoder/decoder + extensions library (library-first) | No (`go` not installed) |

> **Note on JS CI Auditing:** Khronos also maintains `gltf-asset-auditor` (Node.js) specifically for JSON-profile budget/QA checks (similar to `facet check --config`); `glTF-Transform` is the primary TS/JS pipeline CLI benchmarked here.

---

## 2. Feature Set Comparison

Legend: **Full** = built-in CLI/API support · **Partial** = limited scope or requires extra flags/external plugins · **DIY** = possible in user code using low-level primitives, not built-in · **—** = not supported.

### A. Container I/O & Embedded Resource Editing

| Capability | `facet` (Crystal) | `glTF-Transform` (TS) | `gltfpack` (C++) | `gltf_validator` (Dart) | `gltf`+`meshopt` (Rust) | `pygltflib` / `trimesh` (Py) | `Blender` (`bpy`) | `SharpGLTF` (C#) | `qmuntal/gltf` (Go) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| Load/save `.gltf` & `.glb` | **Full** | **Full** | **Full** | Read-only | **Full** | **Full** | **Full** | **Full** | **Full** |
| `pack` / `unpack` GLB ↔ glTF | **Full** | **Full** (`copy`) | Pack only | — | DIY | **Full** (`pygltflib`) | **Full** | **Full** | **Full** |
| Selective `extract` (by material/slot) | **Full** | Partial | — | — | DIY | DIY | DIY (`bpy`) | DIY | DIY |
| `replace-image` in-place (by slot/name) | **Full** | Partial (script) | — | — | DIY | DIY | DIY (`bpy`) | DIY | DIY |
| `externalize-images` + pixel-hash link | **Full** | Partial (`partition`) | `-tr` (ref only) | — | — | — | Partial | — | — |
| Multi-format import (OBJ/FBX/USD/etc.) | glTF/GLB only | glTF/GLB only | OBJ + glTF/GLB | glTF/GLB only | glTF/GLB only | **Full** (`trimesh`) | **Full** | Partial (OBJ/etc. via Toolkit) | glTF/GLB only |

### B. Inspection, Validation, Diffing & CI/CD Governance

| Capability | `facet` (Crystal) | `glTF-Transform` (TS) | `gltfpack` (C++) | `gltf_validator` (Dart) | `gltf`+`meshopt` (Rust) | `pygltflib` / `trimesh` (Py) | `Blender` (`bpy`) | `SharpGLTF` (C#) | `qmuntal/gltf` (Go) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `inspect` (tris, draw calls, VRAM, anims) | **Full** | **Full** | `-r` JSON report | Metadata in JSON | DIY | DIY | DIY (`bpy`) | DIY | DIY |
| Structural & binary `--deep` validation | **Full** | Partial | — | **Full** (Spec Oracle) | Partial | Partial | — | **Full** | Partial |
| Full Khronos JSON schema + all KHR ext rules | **Full** (21 KHR/EXT exts + `UNEXPECTED_PROPERTY`) | — | — | **Full** | Partial | — | — | **Full** | — |
| CI budget gates (`--max-triangles`, `--config`) | **Full** | — | — | Partial (severity YAML) | — | — | — | — | — |
| Pipeline assertions (pivots, normals, lengths) | **Full** | — | — | — | — | — | DIY (`bpy`) | — | — |
| `diff` two models (bounds, tris, VRAM, nodes) | **Full** | — | — | — | — | — | DIY | — | — |
| `audit-dups` across asset library (pixel hash) | **Full** | — | — | — | — | — | — | — | — |
| `report` (Markdown, HTML, **SARIF**, JSON) | **Full** | — | — | JSON only | — | — | — | — | — |
| `watch` mode & incremental `--cache` | **Full** | — | — | — | — | — | — | — | — |

### C. Geometry & Mesh Optimization

| Capability | `facet` (Crystal) | `glTF-Transform` (TS) | `gltfpack` (C++) | `gltf_validator` (Dart) | `gltf`+`meshopt` (Rust) | `pygltflib` / `trimesh` (Py) | `Blender` (`bpy`) | `SharpGLTF` (C#) | `qmuntal/gltf` (Go) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `weld` vertices | **Full** | **Full** | Automatic | — | DIY (`meshopt`) | **Full** (`trimesh`) | **Full** | **Full** | — |
| `join` static meshes (protect prefixes) | **Full** | **Full** (`join`) | `-mm` merge | — | — | Partial | **Full** | DIY | — |
| `instance` (`EXT_mesh_gpu_instancing`) | **Full** | **Full** | `-mi` | — | — | — | Partial | — | — |
| `simplify` (decimation + material/node skip) | **Full** | **Full** | **Full** (`-si`) | — | **Full** (`meshopt`) | Partial (`trimesh` quadric) | **Full** (`DECIMATE`) | — | — |
| `reorder` (vertex cache / overdraw / fetch) | **Full** | **Full** | **Full** | — | **Full** (`meshopt`) | — | Partial (meshopt export) | **Full** | — |
| `quantize` (`KHR_mesh_quantization`) | **Full** | **Full** | **Full** (default) | — | **Full** (`meshopt`) | — | **Full** | **Full** | — |
| `EXT_meshopt_compression` | **Full** | **Full** | **Full** (`-c`/`-cc`/`-cz`) | — | **Full** (`meshopt`) | — | Partial | — | **Full** (ext) |
| `KHR_draco_mesh_compression` | — | **Full** | — | — | — | — | **Full** | **Full** (read) | **Full** (`draco` ext) |
| `tangents` (MikkTSpace-style `VEC4 TANGENT`) | **Full** | **Full** | `-gt` | — | — | — | **Full** | **Full** | **Full** (`mikkt` ext) |
| One-command `lod` tier emitter | **Full** | — | — | — | — | — | DIY | — | — |
| `collider` generation (convex/trimesh/AABB) | **Full** | — | — | — | — | **Full** (`trimesh` hulls) | **Full** | — | — |

### D. Scene, Skinning, Animation & Material Transforms

| Capability | `facet` (Crystal) | `glTF-Transform` (TS) | `gltfpack` (C++) | `gltf_validator` (Dart) | `gltf`+`meshopt` (Rust) | `pygltflib` / `trimesh` (Py) | `Blender` (`bpy`) | `SharpGLTF` (C#) | `qmuntal/gltf` (Go) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `scene` cleanup (bake neg scale, flatten, pivot) | **Full** | **Full** (`flatten`) | Partial (`-kn`) | — | — | Partial (`trimesh`) | **Full** | **Full** | — |
| `normalize` bounds (`--ground`, `--scale-to`) | **Full** | **Full** (`center`) | — | — | — | Partial (`trimesh`) | **Full** | DIY | — |
| `skin` repair (clamp weights, prune joints, IBMs) | **Full** | Partial (`prune`) | Automatic | — | — | — | **Full** | **Full** | — |
| `anim` cleanup (drop/rename/strip/resample) | **Full** | **Full** (`resample`) | `-af` / `-at` / `-ar` | — | — | — | **Full** | **Full** | — |
| `mat` inspection & batch factor/ext patching | **Full** | Partial (script) | `-km` (keep only) | — | — | DIY | **Full** | **Full** | DIY |
| `prune` & `dedup` | **Full** | **Full** | Automatic | — | — | — | Partial | DIY | — |
| One-command `optimize` preset | **Full** | **Full** | **Full** (default) | — | — | — | — | — | — |

### E. Textures, Baking, Visual QA & Engine Pipeline

| Capability | `facet` (Crystal) | `glTF-Transform` (TS) | `gltfpack` (C++) | `gltf_validator` (Dart) | `gltf`+`meshopt` (Rust) | `pygltflib` / `trimesh` (Py) | `Blender` (`bpy`) | `SharpGLTF` (C#) | `qmuntal/gltf` (Go) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `resize` embedded textures | **Full** (Lanczos/Bilinear) | **Full** (`sharp`) | `-tl` / `-ts` / `-tp` | — | — | DIY (`pillow`) | DIY | DIY | — |
| WebP (`EXT_texture_webp`) | **Full** (built-in) | **Full** (`sharp`) | `-tw` (needs `cwebp`) | — | — | — | **Full** | — | — |
| KTX2 / BasisU (`KHR_texture_basisu`) | **Full** (built-in) | **Full** (needs `toktx`) | `-tc`/`-tu` (built-in) | — | — | — | **Full** (needs CLI) | — | — |
| Standalone `tex` + `orm-pack` | **Full** | — | — | — | — | DIY (`pillow`) | **Full** | — | — |
| Texture `atlas` bin-packing + UV remap | **Full** | — | — | — | — | — | DIY / addons | — | — |
| Surface `bake` (AO, curvature, thickness, bent normal) | **Full** | — | — | — | — | — | **Full** (Cycles) | — | — |
| `uv-plot`, `img-diff` (SSIM/FG-SSIM/heatmap), `montage` | **Full** | — | — | — | — | DIY (`skimage`) | — | — | — |
| `godot-imports` (`.import` rules + orphan `.ctex`) | **Full** | — | — | — | — | — | — | — | — |
| Multi-core directory batch CLI (`--jobs N`) | **Full** (native fibers) | Shell / script | Single-file CLI | **Full** (native threads) | DIY (`rayon`) | DIY (`multiprocessing`) | DIY | DIY | DIY (goroutines) |

### Key Tradeoffs & Ecosystem Strengths

* **Where `facet` stands out:** It ships **39 subcommands** in a **single 8.65 MiB binary** with zero runtime dependencies (Node/npm/Python/external `cwebp`/`toktx` not required), natively parallelizes directory scans/optimizations, and bundles game/CI pipeline stages (`check` budgets + SARIF `report`, `--cache`, `lod`, `collider`, `atlas`, `bake`, `uv-plot`, `img-diff`, `montage`, `godot-imports`) that otherwise require 4–6 separate tools.
* **Where `glTF-Transform` leads:** Mature TypeScript SDK, browser/WASM compatibility, **Draco** compression (`KHR_draco_mesh_compression`), and exhaustive programmatic builders for Khronos PBR extensions (`KHR_materials_transmission`, `clearcoat`, `iridescence`, `anisotropy`, etc.).
* **Where `gltfpack` leads:** Pure-C++ speed ceiling on single-file compiles, higher-ratio meshopt modes (`-cc` / `-cz`), and animation track quantization (`-at` / `-ar` / `-as`).
* **Where `gltf_validator` leads:** The authoritative Khronos spec compliance oracle covering complete JSON Schema and extension validation.
* **Where `Blender` / `trimesh` / `SharpGLTF` / `Rust` lead:** Blender is a full interactive DCC & Cycles renderer; `trimesh` excels at computational geometry (booleans, voxels, multi-format CAD/mesh I/O) inside Python data/ML stacks; `SharpGLTF` and `qmuntal/gltf` / Rust `gltf` excel when embedding glTF generation directly inside .NET, Go, or Rust applications/engines.

---

## 3. Benchmark Results

**Environment:** macOS (`Darwin arm64`, 10 cores) · `./bench/run.py --runs 5 --warmup 2 --batch 10 --json bench/results.json`
**Models:** `BoxTextured.glb` (`5.8 KiB`), `DamagedHelmet.glb` (`3.60 MiB`, 15,452 tris, 5× 2048px JPEGs), `DragonAttenuation.glb` (`6.11 MiB`, 102,438 tris).
Raw JSON output is saved in [`bench/results.json`](results.json).

### 3.1 Cross-Ecosystem Benchmarks (All 7 Live Tools)

#### Inspect — Small (`BoxTextured.glb`, 5.8 KiB)

| Tool | Median (ms) | Min - Max (ms) | vs `facet` | Peak RSS (MiB) |
| :--- | ----------: | :------------: | ----------: | -------------: |
| `facet` | **5.45** | 5.12 - 5.88 | 1.00x | 5.5 |
| `rust (gltf)` | **3.56** | 3.12 - 5.25 | 1.53x faster | 2.1 |
| `python (pygltflib)` | 61.34 | 57.91 - 67.85 | 11.26x slower | 26.8 |
| `python (trimesh)` | 104.58 | 99.77 - 106.35 | 19.20x slower | 47.1 |
| `gltf-transform` | 231.44 | 221.16 - 252.74 | 42.49x slower | 113.6 |
| `blender (bpy)` | 830.13 | 603.36 - 919.56 | 152.40x slower | 243.3 |

#### Inspect — Medium (`DamagedHelmet.glb`, 3.60 MiB)

| Tool | Median (ms) | Min - Max (ms) | vs `facet` | Peak RSS (MiB) |
| :--- | ----------: | :------------: | ----------: | -------------: |
| `facet` | **10.48** | 9.68 - 12.49 | 1.00x | 13.3 |
| `rust (gltf)` | **9.46** | 7.66 - 19.43 | 1.11x faster | 8.9 |
| `python (pygltflib)` | 139.73 | 134.71 - 184.98 | 13.33x slower | 33.9 |
| `python (trimesh)` | 192.02 | 152.87 - 268.37 | 18.32x slower | 53.9 |
| `gltf-transform` | 197.77 | 191.08 - 505.46 | 18.87x slower | 120.9 |
| `blender (bpy)` | 747.25 | 727.77 - 797.71 | 71.29x slower | 254.9 |

#### Inspect — Heavy (`DragonAttenuation.glb`, 6.11 MiB)

| Tool | Median (ms) | Min - Max (ms) | vs `facet` | Peak RSS (MiB) |
| :--- | ----------: | :------------: | ----------: | -------------: |
| `facet` | **7.76** | 6.98 - 25.38 | 1.00x | 18.4 |
| `rust (gltf)` | **4.84** | 4.20 - 5.76 | 1.60x faster | 13.9 |
| `python (pygltflib)` | 54.95 | 54.45 - 55.59 | 7.08x slower | 38.9 |
| `python (trimesh)` | 103.66 | 102.09 - 106.89 | 13.36x slower | 69.2 |
| `gltf-transform` | 228.21 | 207.95 - 310.68 | 29.42x slower | 125.6 |
| `blender (bpy)` | 825.85 | 770.98 - 900.72 | 106.46x slower | 300.0 |

#### Batch Inspect (10× sequential `DamagedHelmet.glb`)

| Tool | Total (ms) | vs `facet` | Peak RSS (MiB) |
| :--- | ----------: | ----------: | -------------: |
| `facet` | **84.12** | 1.00x | 13.3 |
| `rust (gltf)` | **54.48** | 1.54x faster | 8.9 |
| `python (pygltflib)` | 618.21 | 7.35x slower | 33.8 |
| `python (trimesh)` | 1011.71 | 12.03x slower | 54.0 |
| `gltf-transform` | 2222.39 | 26.42x slower | 119.6 |

#### Validate / Check — Medium (`DamagedHelmet.glb`) & Heavy (`DragonAttenuation.glb`)

| Scenario | Tool | Median (ms) | Min - Max (ms) | vs `facet (--deep)` | Peak RSS (MiB) |
| :--- | :--- | ----------: | :------------: | ----------: | -------------: |
| Medium | `facet (shallow)` | 9.28 | 8.40 - 10.23 | 1.17x faster | 13.5 |
| Medium | `facet (--deep)` | **10.85** | 10.30 - 11.93 | 1.00x | 13.5 |
| Medium | `rust (gltf validate)` | **5.51** | 4.97 - 6.30 | 1.97x faster | 8.9 |
| Medium | `gltf_validator` | 90.88 | 88.78 - 95.70 | 8.38x slower | 27.1 |
| Heavy | `facet (shallow)` | 9.97 | 9.22 - 10.49 | 1.39x faster | 18.5 |
| Heavy | `facet (--deep)` | **13.89** | 13.02 - 14.42 | 1.00x | 18.5 |
| Heavy | `rust (gltf validate)` | **6.70** | 6.28 - 7.40 | 2.07x faster | 13.9 |
| Heavy | `gltf_validator` | 163.02 | 155.38 - 224.61 | 11.74x slower | 32.3 |

#### Pack `.gltf` → `.glb` (`DamagedHelmet`)

| Tool | Median (ms) | Min - Max (ms) | vs `facet` | Peak RSS (MiB) | Output Size |
| :--- | ----------: | :------------: | ----------: | -------------: | ----------: |
| `facet` | **10.75** | 10.13 - 11.12 | 1.00x | 16.6 | 3.60 MiB |
| `gltfpack` (`-noq`) | **10.68** | 8.79 - 11.58 | 1.01x faster | 16.5 | 3.59 MiB |
| `python (pygltflib)`* | 72.60 | 66.65 - 74.55 | 6.75x slower | 28.2 | 547.7 KiB |
| `gltf-transform` | 220.03 | 206.07 - 245.75 | 20.46x slower | 130.4 | 3.60 MiB |
| `python (trimesh)`* | 316.48 | 306.37 - 324.62 | 29.43x slower | 265.4 | 2.48 MiB |
| `blender (bpy)`* | 1374.12 | 1230.48 - 1453.89 | 127.77x slower | 414.4 | 8.12 MiB |

*\*Caveats observed:* `pygltflib.convert_images(ImageFormat.BUFFERVIEW)` left external file-URI images unembedded (`547.7 KiB`); `trimesh` decoded & re-encoded textures via `pillow` (`2.48 MiB`); `blender` merged/re-encoded ORM textures as PNG (`8.12 MiB`). `facet`, `gltfpack`, and `gltf-transform` preserved all 5 JPEGs losslessly (`3.59–3.60 MiB`).

#### Simplify 50% — Medium (`DamagedHelmet.glb`) & Heavy (`DragonAttenuation.glb`)

| Scenario | Tool | Median (ms) | Min - Max (ms) | vs `facet` | Peak RSS (MiB) | Output Size |
| :--- | :--- | ----------: | :------------: | ----------: | -------------: | ----------: |
| Medium | `facet` | **23.30** | 21.37 - 24.52 | 1.00x | 29.3 | 3.37 MiB |
| Medium | `rust (gltf+meshopt)`* | **8.97** | 8.57 - 9.08 | 2.60x faster | 15.5 | 3.69 MiB |
| Medium | `gltfpack` (`-si 0.5 -noq`) | **12.42** | 11.63 - 13.07 | 1.88x faster | 19.9 | 3.37 MiB |
| Medium | `gltf-transform` | 211.92 | 208.18 - 222.69 | 9.09x slower | 143.5 | 3.38 MiB |
| Medium | `blender (bpy decimate)` | 1275.05 | 1183.71 - 1499.38 | 54.71x slower | 437.1 | 7.91 MiB |
| Heavy | `facet` | **114.73** | 108.17 - 119.37 | 1.00x | 63.3 | **2.76 MiB** |
| Heavy | `rust (gltf+meshopt)`* | **48.93** | 48.48 - 49.28 | 2.34x faster | 34.0 | 6.88 MiB |
| Heavy | `gltfpack` (`-si 0.5 -noq`) | **84.64** | 82.51 - 85.46 | 1.36x faster | 39.0 | 2.67 MiB |
| Heavy | `gltf-transform` | 299.65 | 279.36 - 305.63 | 2.61x slower | 166.0 | 3.93 MiB |
| Heavy | `blender (bpy decimate)` | 1749.83 | 1653.75 - 2271.41 | 15.25x slower | 403.7 | 4.05 MiB |

*\*Note:* `rust_gltf_bench simplify` appends simplified U32 index buffers without compacting/pruning unreferenced vertices or old index buffers, explaining its lower latency and larger output files (`3.69 MiB` / `6.88 MiB` vs `facet`'s `3.37 MiB` / `2.76 MiB`).

---

### 3.2 Full Pipeline, Texture, Multi-Core Batch & Visual QA Benchmarks

| Benchmark | `facet` | Competitor | Speedup (`facet` vs Competitor) | Output Size (`facet` vs Comp.) |
| :--- | :---: | :---: | :---: | :---: |
| **Prune** (Helmet) | **11.07 ms** (17.7 MiB) | `gltf-transform`: 324.44 ms (304.9 MiB) | **29.32x faster** | 3.60 MiB vs 3.60 MiB |
| **Prune** (Dragon) | **13.56 ms** (26.3 MiB) | `gltf-transform`: 256.53 ms (230.8 MiB) | **18.92x faster** | 6.11 MiB vs 6.10 MiB |
| **Dedup** (Helmet) | **13.24 ms** (26.8 MiB) | `gltf-transform`: 207.16 ms (129.5 MiB) | **15.65x faster** | 3.60 MiB vs 3.60 MiB |
| **Dedup** (Dragon) | **18.28 ms** (45.8 MiB) | `gltf-transform`: 222.55 ms (142.2 MiB) | **12.18x faster** | 6.11 MiB vs 6.10 MiB |
| **Resize 5× 2k→512** (Helmet) | **113.27 ms** (sRGB Lanczos) | `gltf-transform`: 255.11 ms | **2.25x faster** | **753.0 KiB** vs 759.7 KiB |
| **Weld** (Helmet) | **13.51 ms** (24.4 MiB) | `gltf-transform`: 210.81 ms (131.3 MiB) | **15.61x faster** | 3.59 MiB vs 3.59 MiB |
| **Weld** (Dragon) | **35.95 ms** (40.5 MiB) | `gltf-transform`: 298.78 ms (156.9 MiB) | **8.31x faster** | **4.98 MiB** vs 6.10 MiB |
| **Optimize Preset** (Helmet) | **19.59 ms** (28.3 MiB) | `gltf-transform`: 287.76 ms (311.9 MiB) | **14.69x faster** | 3.59 MiB vs 3.59 MiB |
| **Optimize Preset** (Dragon) | **69.37 ms** (69.8 MiB) | `gltf-transform`: 336.78 ms (203.3 MiB) | **4.85x faster** | **4.98 MiB** vs 6.10 MiB |
| **WebP Q=85** (Helmet, 5× 2k) | **607.64 ms** (sharp YUV, 143.9 MiB) | `gltf-transform`: 650.70 ms / `gltfpack`: 650.67 ms | **1.07x faster** vs both | **2.00 MiB** vs 2.05 / 2.50 MiB |
| **Meshopt Compress** (Dragon) | **106.42 ms** (58.1 MiB) | `gltf-transform`: 306.94 ms / `gltfpack`: 45.72 ms | **2.88x faster** vs `gt` / 2.33x slower vs `gp` | **1.71 MiB** vs 1.80 / 1.52 MiB |
| **20-GLB Dir Validate** (~100 MiB) | **27.81 ms** cold / **30.41 ms** `--cache` | `gltf_validator` (multi-core): 850.83 ms | **30.59x faster** | — |
| **20-GLB Dir Optimize** (~100 MiB) | **435.61 ms** (multi-core) | `gt` parallel (P=10): 3693.19 ms / seq: 10114.06 ms | **8.48x faster** (par) / **23.22x** (seq) | — |
| **Visual QA Diff** (1024px PNG SSIM) | **1275.58 ms** (48.1 MiB) | `magick compare -metric SSIM`: 1382.97 ms (72.7 MiB) | **1.08x faster** | **811.3 KiB** vs 919.6 KiB |

---

### 3.3 Install & Disk Footprint

| Artifact | Size on Disk | Ratio vs `facet` |
| :--- | ---: | ---: |
| `facet` (single binary) | **8.65 MiB** | 1.00x |
| `rust_gltf_bench` (`gltf`+`meshopt` minimal binary) | 1.70 MiB | 0.20x |
| `gltfpack` (v1.3) | 3.12 MiB | 0.36x |
| `gltf_validator` (2.0.0-dev.3.10) | 5.39 MiB | 0.63x |
| `@gltf-transform/cli` (`node_modules`) | 43.11 MiB | 5.02x |
| Python venv (`trimesh` + `pygltflib` + `numpy` + `pillow`) | 40.22 MiB | 4.68x |
| Combined (`@gltf-transform/cli` + `gltf_validator` + `gltfpack`) | 51.62 MiB | 6.01x |

---

### 3.4 Correctness Oracle (Khronos `gltf_validator`)

All **21** `facet` transformation outputs (`pack`, `unpack`, `prune`, `dedup`, `normalize`, `resize`, `webp`, `weld`, `optimize`, `simplify`, `compress`, `join`, `tangents`, `collider`, `scene`) and both `rust_gltf_bench simplify` outputs passed `gltf_validator` with **`errors=0`**.

---

### 3.5 Key Performance Takeaways

* **Constant ~2–3 ms Crystal startup offset vs barebones Rust:** On `inspect`, `facet` scales from **5.45 ms** (`BoxTextured.glb`, 5.8 KiB) to **7.76 ms** (`DragonAttenuation.glb`, 6.11 MiB), while minimal `rust_gltf_bench` scales from **3.56 ms** to **4.84 ms**. The incremental parse/inspection cost on the 6.11 MiB / 102k-triangle asset is just **2.31 ms**, even though `facet inspect` also computes world-space bounds, image headers, VRAM estimates, byte breakdowns, and animation overlaps.
* **Attribute-aware simplification & meshopt compression:** `facet simplify` runs vertex welding (`Weld.apply`) plus attribute-weighted simplification (`meshopt_simplifyWithAttributes` on `NORMAL`, `TEXCOORD_0`, `COLOR_0`) and compacts/prunes vertex buffers down to **2.76 MiB** (`2.67 MiB` on `gltfpack`, `3.93 MiB` on `gltf-transform`), whereas `rust_gltf_bench` appends raw U32 indices without welding or compacting (`6.88 MiB`). `facet compress` pairs `Reorder` + `level = 3` to hit **1.71 MiB** on `DragonAttenuation.glb` (smaller than `gltf-transform`'s `1.80 MiB` and **2.88× faster**).
