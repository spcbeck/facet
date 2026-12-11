#!/usr/bin/env python3
"""Headless Blender (bpy) glTF benchmark harness."""

from __future__ import annotations

import sys
from pathlib import Path

import bpy


def parse_args() -> list[str]:
    if "--" not in sys.argv:
        return []
    idx = sys.argv.index("--")
    return sys.argv[idx + 1 :]


def reset_empty_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def cmd_inspect(path: str) -> None:
    reset_empty_scene()
    bpy.ops.import_scene.gltf(filepath=path)
    total_polys = 0
    total_tris = 0
    total_verts = 0
    for mesh in bpy.data.meshes:
        total_polys += len(mesh.polygons)
        mesh.calc_loop_triangles()
        total_tris += len(mesh.loop_triangles)
        total_verts += len(mesh.vertices)

    print(
        f"objects={len(bpy.data.objects)} meshes={len(bpy.data.meshes)} "
        f"polys={total_polys} tris={total_tris} verts={total_verts} "
        f"materials={len(bpy.data.materials)} images={len(bpy.data.images)} "
        f"actions={len(bpy.data.actions)}"
    )


def cmd_pack(in_path: str, out_path: str) -> None:
    reset_empty_scene()
    bpy.ops.import_scene.gltf(filepath=in_path)
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=out_path, export_format="GLB")


def cmd_simplify(in_path: str, out_path: str, ratio: float) -> None:
    reset_empty_scene()
    bpy.ops.import_scene.gltf(filepath=in_path)
    for obj in list(bpy.data.objects):
        if obj.type == "MESH":
            bpy.context.view_layer.objects.active = obj
            mod = obj.modifiers.new(name="Decimate", type="DECIMATE")
            mod.ratio = ratio
            bpy.ops.object.modifier_apply(modifier=mod.name)
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=out_path, export_format="GLB")


def main() -> int:
    args = parse_args()
    if len(args) < 2:
        print("Usage: blender ... -- <inspect|pack|simplify> ...", file=sys.stderr)
        return 2
    cmd = args[0]
    if cmd == "inspect":
        cmd_inspect(args[1])
        return 0
    if cmd == "pack" and len(args) >= 3:
        cmd_pack(args[1], args[2])
        return 0
    if cmd == "simplify" and len(args) >= 4:
        cmd_simplify(args[1], args[2], float(args[3]))
        return 0
    print(f"Invalid arguments: {args}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
