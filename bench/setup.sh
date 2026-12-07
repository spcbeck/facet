#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS_BIN="$ROOT/bench/.tools/bin"
TOOLS_NODE="$ROOT/bench/.tools/node"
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
echo "  Assets:"
du -sh "$ASSETS_DIR"/* | sed 's/^/    /'
