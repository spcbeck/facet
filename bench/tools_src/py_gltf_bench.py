#!/usr/bin/env python3
"""Benchmark harness for Python glTF libraries (pygltflib and trimesh)."""

from __future__ import annotations

import os
import sys
from pathlib import Path


def usage() -> int:
    print(
        "Usage:\n"
        "  py_gltf_bench.py pygltflib-inspect <path>\n"
        "  py_gltf_bench.py pygltflib-pack <in.gltf> <out.glb>\n"
        "  py_gltf_bench.py trimesh-inspect <path>\n"
        "  py_gltf_bench.py trimesh-pack <in.gltf> <out.glb>",
        file=sys.stderr,
    )
    return 2


def cmd_pygltflib_inspect(path: str) -> None:
    from pygltflib import GLTF2

    gltf = GLTF2().load(path)
    total_prims = 0
    total_tris = 0
    total_verts = 0

    for mesh in gltf.meshes or []:
        for prim in mesh.primitives or []:
            total_prims += 1
            pos_idx = prim.attributes.POSITION
            vcount = gltf.accessors[pos_idx].count if pos_idx is not None else 0
            total_verts += vcount
            mode = 4 if prim.mode is None else prim.mode
            if mode == 4:
                if prim.indices is not None:
                    total_tris += gltf.accessors[prim.indices].count // 3
                else:
                    total_tris += vcount // 3

    print(
        f"scenes={len(gltf.scenes or [])} nodes={len(gltf.nodes or [])} "
        f"meshes={len(gltf.meshes or [])} prims={total_prims} "
        f"tris={total_tris} verts={total_verts} "
        f"materials={len(gltf.materials or [])} textures={len(gltf.textures or [])} "
        f"images={len(gltf.images or [])} anims={len(gltf.animations or [])} "
        f"skins={len(gltf.skins or [])}"
    )


def cmd_pygltflib_pack(in_path: str, out_path: str) -> None:
    from pygltflib import BufferFormat, GLTF2, ImageFormat

    src = Path(in_path).resolve()
    dst = Path(out_path).resolve()
    dst.parent.mkdir(parents=True, exist_ok=True)
    prev_cwd = Path.cwd()
    try:
        os.chdir(src.parent)
        gltf = GLTF2().load(src.name)
        gltf.convert_buffers(BufferFormat.BINARYBLOB)
        gltf.convert_images(ImageFormat.BUFFERVIEW)
        gltf.save_binary(str(dst))
    finally:
        os.chdir(prev_cwd)


def cmd_trimesh_inspect(path: str) -> None:
    import trimesh

    scene = trimesh.load(path, force="scene")
    geoms = list(scene.geometry.values())
    total_tris = sum(len(g.faces) for g in geoms if hasattr(g, "faces"))
    total_verts = sum(len(g.vertices) for g in geoms if hasattr(g, "vertices"))
    bounds = scene.bounds
    print(
        f"geometries={len(geoms)} nodes={len(scene.graph.nodes)} "
        f"tris={total_tris} verts={total_verts}"
    )
    if bounds is not None:
        print(f"bounds={bounds[0].tolist()}..{bounds[1].tolist()}")


def cmd_trimesh_pack(in_path: str, out_path: str) -> None:
    import trimesh

    scene = trimesh.load(in_path, force="scene")
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    scene.export(out_path, file_type="glb")


def main() -> int:
    if len(sys.argv) < 3:
        return usage()
    cmd = sys.argv[1]
    if cmd == "pygltflib-inspect":
        cmd_pygltflib_inspect(sys.argv[2])
        return 0
    if cmd == "pygltflib-pack":
        if len(sys.argv) < 4:
            return usage()
        cmd_pygltflib_pack(sys.argv[2], sys.argv[3])
        return 0
    if cmd == "trimesh-inspect":
        cmd_trimesh_inspect(sys.argv[2])
        return 0
    if cmd == "trimesh-pack":
        if len(sys.argv) < 4:
            return usage()
        cmd_trimesh_pack(sys.argv[2], sys.argv[3])
        return 0
    return usage()


if __name__ == "__main__":
    raise SystemExit(main())
