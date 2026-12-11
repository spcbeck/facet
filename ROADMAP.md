# Roadmap & Deferred Ideas

## Future Ideas / Deferred Items

### `KHR_draco_mesh_compression` (Deferred / Low Priority)
* **Current behavior:** `facet` supports full encode and decode for `EXT_meshopt_compression` and `KHR_mesh_quantization`. Draco-compressed primitives (`KHR_draco_mesh_compression`) have their `bufferView` references preserved/remapped during non-destructive graph passes (e.g., `prune`), and are skipped with a warning during geometry transforms (`simplify`, `lod`, `join`, `weld`, `bake`, `tangents`, `quantize`, `compress`).
* **Why deferred:**
  * Google's `draco` is a large C++ CMake dependency with no official C API, requiring a custom `extern "C"` bridge, slower `ext/` builds, and roughly ~1.5–3 MiB of binary growth.
  * Runtime decoding is significantly slower than Meshopt, Draco reorders vertices (undoing vertex-cache/overdraw optimizations), and it does not compress morph targets or animation tracks.
  * When delivered over HTTP gzip/Brotli or compressed game archives, Meshopt already achieves comparable payload sizes.
* **Recommended approach if revisited:**
  * Start with **decode-only** support behind an optional build flag (matching `libwebp`'s optional linking pattern) so third-party Draco GLBs can be ingested and transcoded to Meshopt without bloating default builds.
  * Only consider adding Draco encoding if delivery to Draco-only web clients/viewers becomes a requirement.

### Higher-ROI Meshoptimizer Enhancements (Candidate)
* Expand the already-vendored `meshoptimizer` integration (for example, `QUATERNION` / `EXPONENTIAL` filters and animation track quantization/compression) to improve compression ratios with zero new dependencies.
