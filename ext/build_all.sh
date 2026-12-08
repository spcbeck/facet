#!/usr/bin/env sh
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
sh "$SCRIPT_DIR/build_meshopt.sh" "$@"
sh "$SCRIPT_DIR/build_imgproc.sh" "$@"
sh "$SCRIPT_DIR/build_basisu.sh" "$@"
