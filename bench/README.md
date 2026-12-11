# `facet` Benchmark Suite

Repeatable benchmarks comparing **`facet`** (release multi-core Crystal binary) against the most popular glTF 2.0 tools across ecosystems (see [COMPARISON.md](COMPARISON.md) for the full feature matrix and measured results):

1. **`@gltf-transform/cli`** (TypeScript / Node.js) — primary industry-standard glTF CLI (`inspect`, `copy`/`pack`, `prune`, `dedup`, `resize`, `webp`, `weld`, `optimize`, `simplify`, `meshopt`)
2. **`gltf_validator`** (Khronos Group, Dart) — official glTF 2.0 validator (`check` / spec compliance oracle, single-file & multi-core directory mode)
3. **`gltfpack`** (C++ / `meshoptimizer`) — native C++ speed ceiling (`-noq`, `-si`, `-c`, `-tw`)
4. **`rust_gltf_bench`** (Rust `gltf` + `meshopt` crates, [`bench/tools_src/rust_gltf_bench`](tools_src/rust_gltf_bench/)) — native Rust baseline (`inspect`, `validate`, `simplify`)
5. **`pygltflib` & `trimesh`** (Python, [`bench/tools_src/py_gltf_bench.py`](tools_src/py_gltf_bench.py)) — Python glTF schema & geometry ecosystem baselines (`inspect`, `pack`)
6. **`Blender` (`bpy` headless)** (C++ / Python DCC, [`bench/tools_src/blender_gltf_bench.py`](tools_src/blender_gltf_bench.py)) — headless DCC baseline (`inspect`, `pack`, `simplify` via Decimate)
7. **ImageMagick (`magick compare`)** — optional baseline for Visual QA SSIM diffing + diff map generation (`facet img-diff --heatmap`)

## Setup

Installs `@gltf-transform/cli`, `gltf_validator`, `gltfpack`, `rust_gltf_bench` (when `cargo` is available), and an isolated Python venv with `trimesh` + `pygltflib` + `numpy` + `pillow` locally under `bench/.tools/` (gitignored), downloads 3 real Khronos `glTF-Sample-Assets` models (`BoxTextured.glb`, `DamagedHelmet.glb`, `DragonAttenuation.glb`) into `bench/assets/`, and builds `bin/facet` with `shards build --release -Dexecution_context`:

```sh
./bench/setup.sh
```

## Running Benchmarks

```sh
./bench/run.py --runs 5 --warmup 2 --batch 10 --json bench/results.json
```

Include a real-world GLB directory (staged via hardlinks into `bench/.work/corpus_stage/` so source folders remain clean):

```sh
./bench/run.py --runs 5 --warmup 2 --batch 10 --corpus /path/to/models --json bench/results.json
```

Options:
* `--runs N` — number of timed invocations per single-file benchmark (default `10`)
* `--warmup N` — unmeasured warmup runs before timing (default `2`)
* `--batch N` — sequential invocations for the batch inspect benchmark (default `10`)
* `--corpus DIR` — optional directory of `.glb` assets for repo-scale cold/warm validation
* `--json PATH` — write raw benchmark numbers, footprint metrics, and oracle results to JSON

## Scenarios Measured

1. **Inspect (Small, Medium, Heavy & Sequential Batch)** — `facet inspect` vs `gltf-transform inspect`, `rust_gltf_bench`, `pygltflib`, `trimesh`, and `Blender` (`bpy`)
2. **Validate / Check** — `facet check` (shallow & `--deep`) vs `gltf_validator` (single-file and multi-core directory modes, cold vs `--cache`) and `rust_gltf_bench validate`
3. **Pack (`.gltf` → `.glb`)** — `facet pack` vs `gltf-transform copy`, `gltfpack -noq`, `pygltflib`, `trimesh`, and `Blender` (`bpy`) (with output byte sizes)
4. **Graph & Geometry Transforms** — `prune`, `dedup`, `weld`, `optimize`, `simplify` (50% vs `gltf-transform`, `gltfpack`, `rust_gltf_bench`, and `Blender`), and `compress` (`EXT_meshopt_compression`)
5. **Textures & Visual QA** — `resize` (5× 2048→512), `resize --format webp --quality 85` (`EXT_texture_webp`), and `img-diff --heatmap` vs `magick compare -metric SSIM`
6. **Multi-Core Directory Optimize** — `facet optimize <dir>` vs parallel & sequential `@gltf-transform/cli`
7. **Real-World Repo Validation (`--corpus`)** — optional cold & `--cache` batch validation vs `gltf_validator`
8. **Disk / Install Footprint & Correctness Oracle** — verifies every `facet` transform output against `gltf_validator` (`0` spec errors)
