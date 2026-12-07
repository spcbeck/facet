# facet

A fast, native **glTF 2.0 / GLB** library and 3D asset pipeline CLI written in Crystal, backed by vendored C/C++ libraries (`meshoptimizer`, `stb_image*`, `basis_universal`, and optional `libwebp`).

## Installation

### Build from source

Build native static libraries (`ext/meshoptimizer` and `ext/imgproc`) once, then build with `-Dexecution_context` for multi-core parallel batch execution (`--jobs N`):

```sh
sh ext/build_all.sh
shards build --release -Dexecution_context
```

The standalone binary is placed at `bin/facet`.

### Use as a Crystal shard

Add `facet` to your `shard.yml`:

```yaml
dependencies:
  facet:
    github: spcbeck/facet
```

## CLI Usage

```sh
# Inspect a file or an entire asset directory (supports --jobs N and fast --animations-only)
facet inspect model.glb
facet inspect assets/ --jobs 8 --json
facet inspect assets/ --animations-only --json

# Pack .gltf (+ external .bin / textures) into a self-contained .glb
facet pack scene.gltf -o scene.glb

# Unpack .glb into .gltf + external .bin and extracted image files
facet unpack scene.glb -o unpacked/scene.gltf

# Extract all embedded or data-URI textures to a directory
facet extract scene.glb -o textures/

# Swap embedded image(s) in place without unpacking or re-baking
facet replace-image ship.glb -o ship_livery.glb --target albedo --with new_livery.png

# Validate glTF 2.0 structure, binary data (--deep), CI budgets, per-category manifest (--config), and pipeline assertions
facet check model.glb --deep --max-triangles 50k --max-draw-calls 20 --max-texture-size 2048 --max-file-size 5MB --require-pow2
facet check ship.glb --require-node CockpitPivot --require-normals --require-uvs textured --target-length 12.0 --length-axis z
facet check assets/ --deep --no-anim-overlaps --config budgets.json --jobs 8 --quiet

# Compare two exports (triangles, draw calls, VRAM, bounds, added/removed nodes)
facet diff ship_v1.glb ship_v2.glb

# Find duplicate embedded images & identical meshes across your asset library
facet audit-dups assets/ --top 15

# Merge static meshes sharing materials to cut draw calls (protecting swappable variant subtrees)
facet join ship.glb -o ship_joined.glb --preserve-prefix Variant_

# Simplify mesh triangles and optimize vertex cache (meshoptimizer)
facet simplify fighter.glb -o fighter_lod1.glb --ratio 0.5 --error 0.01

# One-command LOD generation (_lod1, _lod2, ...) with optional texture caps & compression
facet lod fighter.glb -o dist_lods/ --tiers 0.5@1024,0.2@512 --join --preserve-prefix Variant_ --format webp --lossless-data

# Quantize geometry attributes (KHR_mesh_quantization)
facet quantize ship.glb -o ship_quant.glb

# Quantize + compress vertex/index buffers (EXT_meshopt_compression)
facet compress ship.glb -o ship_comp.glb

# Precompute VEC4 TANGENT attributes on normal-mapped meshes
facet tangents ship.glb -o ship_tan.glb

# Clean up animation clips (drop, rename, strip channel, resample redundant keyframes)
facet anim ship.glb -o ship_clean.glb --strip-channel crew_idle:Canopy_Pivot --resample

# Prune unreferenced resources and compact buffer gaps
facet prune model.glb -o pruned.glb

# Deduplicate identical images, textures, materials, and accessors
facet dedup model.glb -o deduped.glb

# Normalize scene bounds (center, ground y=0, uniform scale)
facet normalize model.glb -o normalized.glb --ground --scale-to 2.0

# Fast SIMD resize and/or re-encode textures (WebP --lossless-data or native BasisU KTX2)
facet resize model.glb -o resized.glb --max-size 2048 --orm-max-size 1024 --format webp --quality 85 --lossless-data
facet resize model.glb -o model_ktx2.glb --format ktx2 --ktx2-mode auto

# Pack separate AO / Roughness / Metallic maps into one glTF ORM texture
facet orm-pack --ao ao.png --roughness rough.png --metallic metal.png -o orm.png --size 1024

# Merge duplicate vertices into indexed geometry
facet weld model.glb -o welded.glb

# One-command optimize preset (single file or parallel directory batch)
facet optimize model.glb -o optimized.glb --max-size 1024 --format webp --lossless-data --compress
facet optimize raw_assets/ -o dist_assets/ --max-size 1024 --jobs 8
```

## Library Usage

```crystal
require "facet"

doc = Facet.load("model.glb")
report = Facet::Inspector.inspect(doc)
puts "Triangles: #{report.triangles}, Draw calls: #{report.draw_calls}"

check = Facet.check("model.glb", Facet::Checker::CheckConfig.new(max_triangles: 50_000_i64))
abort "Budget failed" unless check.passed?
```
