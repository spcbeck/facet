#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS_BIN="$ROOT/bench/.tools/bin"
TOOLS_NODE="$ROOT/bench/.tools/node"
TOOLS_VENV="$ROOT/bench/.tools/venv"
TOOLS_RUST_SRC="$ROOT/bench/tools_src/rust_gltf_bench"
TOOLS_RUST_TARGET="$ROOT/bench/.tools/rust_target"
ASSETS_DIR="$ROOT/bench/assets"
WORK_DIR="$ROOT/bench/.work"

mkdir -p "$TOOLS_BIN" "$TOOLS_NODE" "$ASSETS_DIR" "$WORK_DIR"

OS="$(uname -s)"

echo "==> Building facet (release, multi-core)..."
(cd "$ROOT" && shards build --release -Dexecution_context)

echo "==> Installing @gltf-transform/cli..."
if [ ! -x "$TOOLS_NODE/node_modules/.bin/gltf-transform" ]; then
  npm install --prefix "$TOOLS_NODE" --no-audit --no-fund @gltf-transform/cli
else
  echo "    Already installed: $TOOLS_NODE/node_modules/.bin/gltf-transform"
fi

echo "==> Installing Khronos gltf_validator (2.0.0-dev.3.10)..."
if [ ! -x "$TOOLS_BIN/gltf_validator" ]; then
  case "$OS" in
    Darwin)
      VAL_URL="https://github.com/KhronosGroup/glTF-Validator/releases/download/2.0.0-dev.3.10/gltf_validator-2.0.0-dev.3.10-macos64.tar.xz"
      ;;
    Linux)
      VAL_URL="https://github.com/KhronosGroup/glTF-Validator/releases/download/2.0.0-dev.3.10/gltf_validator-2.0.0-dev.3.10-linux64.tar.xz"
      ;;
    *)
      echo "Unsupported OS for gltf_validator: $OS" >&2
      exit 1
      ;;
  esac
  TMP_VAL="$(mktemp -d)"
  trap 'rm -rf "$TMP_VAL"' EXIT
  curl -sSfL "$VAL_URL" -o "$TMP_VAL/val.tar.xz"
  tar -xJf "$TMP_VAL/val.tar.xz" -C "$TMP_VAL"
  VAL_BIN="$(find "$TMP_VAL" -type f -name 'gltf_validator' | head -n 1)"
  if [ -z "$VAL_BIN" ]; then
    echo "Failed to find gltf_validator binary in archive" >&2
    exit 1
  fi
  cp "$VAL_BIN" "$TOOLS_BIN/gltf_validator"
  chmod +x "$TOOLS_BIN/gltf_validator"
  if [ "$OS" = "Darwin" ]; then
    xattr -d com.apple.quarantine "$TOOLS_BIN/gltf_validator" 2>/dev/null || true
  fi
  rm -rf "$TMP_VAL"
  trap - EXIT
else
  echo "    Already installed: $TOOLS_BIN/gltf_validator"
fi

echo "==> Installing gltfpack (v1.3)..."
if [ ! -x "$TOOLS_BIN/gltfpack" ]; then
  case "$OS" in
    Darwin)
      PACK_URL="https://github.com/zeux/meshoptimizer/releases/download/v1.3/gltfpack-macos.zip"
      ;;
    Linux)
      PACK_URL="https://github.com/zeux/meshoptimizer/releases/download/v1.3/gltfpack-ubuntu.zip"
      ;;
    *)
      echo "Unsupported OS for gltfpack: $OS" >&2
      exit 1
      ;;
  esac
  TMP_PACK="$(mktemp -d)"
  trap 'rm -rf "$TMP_PACK"' EXIT
  curl -sSfL "$PACK_URL" -o "$TMP_PACK/gltfpack.zip"
  unzip -q "$TMP_PACK/gltfpack.zip" -d "$TMP_PACK"
  PACK_BIN="$(find "$TMP_PACK" -type f -name 'gltfpack' | head -n 1)"
  if [ -z "$PACK_BIN" ]; then
    echo "Failed to find gltfpack binary in archive" >&2
    exit 1
  fi
  cp "$PACK_BIN" "$TOOLS_BIN/gltfpack"
  chmod +x "$TOOLS_BIN/gltfpack"
  if [ "$OS" = "Darwin" ]; then
    xattr -d com.apple.quarantine "$TOOLS_BIN/gltfpack" 2>/dev/null || true
  fi
  rm -rf "$TMP_PACK"
  trap - EXIT
else
  echo "    Already installed: $TOOLS_BIN/gltfpack"
fi

echo "==> Building rust_gltf_bench (gltf + meshopt)..."
if command -v cargo >/dev/null 2>&1 && [ -f "$TOOLS_RUST_SRC/Cargo.toml" ]; then
  if [ ! -x "$TOOLS_BIN/rust_gltf_bench" ] || [ "$TOOLS_RUST_SRC/src/main.rs" -nt "$TOOLS_BIN/rust_gltf_bench" ] || [ "$TOOLS_RUST_SRC/Cargo.toml" -nt "$TOOLS_BIN/rust_gltf_bench" ]; then
    CARGO_TARGET_DIR="$TOOLS_RUST_TARGET" cargo build --release --manifest-path "$TOOLS_RUST_SRC/Cargo.toml"
    cp "$TOOLS_RUST_TARGET/release/rust_gltf_bench" "$TOOLS_BIN/rust_gltf_bench"
    chmod +x "$TOOLS_BIN/rust_gltf_bench"
  else
    echo "    Already built: $TOOLS_BIN/rust_gltf_bench"
  fi
else
  echo "    Skipping rust_gltf_bench (cargo not found)"
fi

echo "==> Installing Python glTF tools (trimesh + pygltflib)..."
if [ ! -x "$TOOLS_VENV/bin/python" ]; then
  if command -v uv >/dev/null 2>&1; then
    uv venv --python 3.13 "$TOOLS_VENV" || uv venv "$TOOLS_VENV"
    uv pip install --python "$TOOLS_VENV/bin/python" trimesh pygltflib numpy pillow
  elif command -v python3 >/dev/null 2>&1; then
    python3 -m venv "$TOOLS_VENV"
    "$TOOLS_VENV/bin/pip" install --quiet trimesh pygltflib numpy pillow
  else
    echo "    Skipping Python venv (uv/python3 not found)"
  fi
else
  if ! "$TOOLS_VENV/bin/python" -c "import trimesh, pygltflib, numpy, PIL" >/dev/null 2>&1; then
    if command -v uv >/dev/null 2>&1; then
      uv pip install --python "$TOOLS_VENV/bin/python" trimesh pygltflib numpy pillow
    else
      "$TOOLS_VENV/bin/pip" install --quiet trimesh pygltflib numpy pillow
    fi
  else
    echo "    Already installed: $TOOLS_VENV"
  fi
fi

download_asset() {
  local name="$1"
  local url="$2"
  local dest="$ASSETS_DIR/$name"
  if [ ! -f "$dest" ]; then
    echo "    Downloading $name..."
    curl -sSfL "$url" -o "$dest"
  else
    echo "    Already present: $dest"
  fi
}

echo "==> Downloading Khronos glTF-Sample-Assets..."
download_asset "BoxTextured.glb" "https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/BoxTextured/glTF-Binary/BoxTextured.glb"
download_asset "DamagedHelmet.glb" "https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/DamagedHelmet/glTF-Binary/DamagedHelmet.glb"
download_asset "DragonAttenuation.glb" "https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/DragonAttenuation/glTF-Binary/DragonAttenuation.glb"

echo ""
echo "==> Installed Tools & Disk Footprint"
printf "  facet:          %s (%s)\n" "$ROOT/bin/facet" "$(du -sh "$ROOT/bin/facet" | awk '{print $1}')"
printf "  gltf-transform: %s (%s)\n" "$TOOLS_NODE/node_modules/.bin/gltf-transform" "$(du -sh "$TOOLS_NODE" | awk '{print $1}')"
printf "  gltf_validator: %s (%s)\n" "$TOOLS_BIN/gltf_validator" "$(du -sh "$TOOLS_BIN/gltf_validator" | awk '{print $1}')"
printf "  gltfpack:       %s (%s)\n" "$TOOLS_BIN/gltfpack" "$(du -sh "$TOOLS_BIN/gltfpack" | awk '{print $1}')"
if [ -x "$TOOLS_BIN/rust_gltf_bench" ]; then
  printf "  rust_gltf_bench:%s (%s)\n" "$TOOLS_BIN/rust_gltf_bench" "$(du -sh "$TOOLS_BIN/rust_gltf_bench" | awk '{print $1}')"
fi
if [ -d "$TOOLS_VENV" ]; then
  printf "  python_venv:    %s (%s)\n" "$TOOLS_VENV" "$(du -sh "$TOOLS_VENV" | awk '{print $1}')"
fi
if command -v blender >/dev/null 2>&1; then
  printf "  blender:        %s (%s)\n" "$(command -v blender)" "$(blender --version | head -n 1)"
fi
echo "  Assets:"
du -sh "$ASSETS_DIR"/* | sed 's/^/    /'
