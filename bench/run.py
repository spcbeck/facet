#!/usr/bin/env python3
"""Repeatable benchmark harness comparing facet against @gltf-transform/cli, gltf_validator, gltfpack, and ImageMagick."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import time
from pathlib import Path
from typing import Callable


def find_tool(local_path: Path, fallback_name: str) -> Path:
    if local_path.exists() and os.access(local_path, os.X_OK):
        return local_path
    found = shutil.which(fallback_name)
    if found:
        return Path(found)
    print(f"Error: Missing required tool '{fallback_name}' (expected at {local_path}).", file=sys.stderr)
    print("Run ./bench/setup.sh first.", file=sys.stderr)
    sys.exit(1)


def dir_size_bytes(path: Path) -> int:
    if path.is_file():
        return path.stat().st_size
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            fp = Path(root) / f
            try:
                total += fp.lstat().st_size
            except OSError:
                pass
    return total


def format_bytes(num_bytes: int | None) -> str:
    if num_bytes is None:
        return "-"
    if num_bytes < 1024:
        return f"{num_bytes} B"
    if num_bytes < 1024 * 1024:
        return f"{num_bytes / 1024.0:.1f} KiB"
    return f"{num_bytes / (1024.0 * 1024.0):.2f} MiB"


def measure_peak_rss_mib(cmd: list[str], allowed_rcs: tuple[int, ...] = (0,)) -> float | None:
    system = platform.system()
    if system == "Darwin":
        wrapped = ["/usr/bin/time", "-l"] + cmd
        proc = subprocess.run(wrapped, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if proc.returncode not in allowed_rcs:
            return None
        m = re.search(r"(\d+)\s+maximum resident set size", proc.stderr)
        if m:
            return int(m.group(1)) / (1024.0 * 1024.0)
    elif system == "Linux":
        wrapped = ["/usr/bin/time", "-v"] + cmd
        proc = subprocess.run(wrapped, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if proc.returncode not in allowed_rcs:
            return None
        m = re.search(r"Maximum resident set size \(kbytes\):\s*(\d+)", proc.stderr)
        if m:
            return int(m.group(1)) / 1024.0
    return None


def bench_command(
    name: str,
    cmd: list[str],
    runs: int,
    warmup: int,
    output_path: Path | None = None,
    allowed_rcs: tuple[int, ...] = (0,),
    pre_run: Callable[[], None] | None = None,
) -> dict:
    for _ in range(warmup):
        if pre_run:
            pre_run()
        proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if proc.returncode not in allowed_rcs:
            raise RuntimeError(f"Warmup failed for {name} (exit {proc.returncode}):\n{proc.stderr}")

    times_ms: list[float] = []
    for _ in range(runs):
        if pre_run:
            pre_run()
        t0 = time.perf_counter()
        proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        dt = (time.perf_counter() - t0) * 1000.0
        if proc.returncode not in allowed_rcs:
            raise RuntimeError(f"Run failed for {name} (exit {proc.returncode}):\n{proc.stderr}")
        times_ms.append(dt)

    if pre_run:
        pre_run()
    rss_mib = measure_peak_rss_mib(cmd, allowed_rcs=allowed_rcs)
    output_bytes = output_path.stat().st_size if (output_path is not None and output_path.exists()) else None

    return {
        "tool": name,
        "cmd": " ".join(cmd),
        "runs": runs,
        "median_ms": statistics.median(times_ms),
        "mean_ms": statistics.mean(times_ms),
        "min_ms": min(times_ms),
        "max_ms": max(times_ms),
        "peak_rss_mib": rss_mib,
        "output_bytes": output_bytes,
    }


def bench_callable(
    name: str,
    fn: Callable[[], None],
    runs: int,
    warmup: int,
    peak_rss_mib: float | None = None,
    output_bytes: int | None = None,
) -> dict:
    for _ in range(warmup):
        fn()

    times_ms: list[float] = []
    for _ in range(runs):
        t0 = time.perf_counter()
        fn()
        dt = (time.perf_counter() - t0) * 1000.0
        times_ms.append(dt)

    return {
        "tool": name,
        "cmd": "<python-callable>",
        "runs": runs,
        "median_ms": statistics.median(times_ms),
        "mean_ms": statistics.mean(times_ms),
        "min_ms": min(times_ms),
        "max_ms": max(times_ms),
        "peak_rss_mib": peak_rss_mib,
        "output_bytes": output_bytes,
    }


def bench_batch(name: str, cmd: list[str], batch_count: int, warmup: int) -> dict:
    for _ in range(warmup):
        proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if proc.returncode != 0:
            raise RuntimeError(f"Batch warmup failed for {name} (exit {proc.returncode}):\n{proc.stderr}")

    t0 = time.perf_counter()
    for _ in range(batch_count):
        proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if proc.returncode != 0:
            raise RuntimeError(f"Batch run failed for {name} (exit {proc.returncode}):\n{proc.stderr}")
    total_ms = (time.perf_counter() - t0) * 1000.0
    rss_mib = measure_peak_rss_mib(cmd)

    return {
        "tool": name,
        "batch_count": batch_count,
        "median_ms": total_ms,
        "mean_ms": total_ms,
        "min_ms": total_ms,
        "max_ms": total_ms,
        "peak_rss_mib": rss_mib,
        "output_bytes": None,
    }


def print_table(title: str, results: list[dict], baseline_tool: str = "facet") -> None:
    show_size = any(r.get("output_bytes") is not None for r in results)
    print(f"\n### {title}\n")
    if show_size:
        print("| Tool | Median (ms) | Min - Max (ms) | vs baseline | Peak RSS (MiB) | Output Size |")
        print("| :--- | ----------: | :------------: | ----------: | -------------: | ----------: |")
    else:
        print("| Tool | Median (ms) | Min - Max (ms) | vs baseline | Peak RSS (MiB) |")
        print("| :--- | ----------: | :------------: | ----------: | -------------: |")

    base = next((r for r in results if r["tool"] == baseline_tool), results[0])
    base_med = base["median_ms"]

    for r in results:
        med = f"{r['median_ms']:.2f}"
        if r["min_ms"] == r["max_ms"]:
            rng = f"{r['min_ms']:.2f}"
        else:
            rng = f"{r['min_ms']:.2f} - {r['max_ms']:.2f}"
        if r["tool"] == base["tool"]:
            ratio = "1.00x"
        else:
            factor = r["median_ms"] / base_med if base_med > 0 else 0.0
            ratio = f"{factor:.2f}x slower" if factor >= 1.0 else f"{(1.0 / factor):.2f}x faster"
        rss = f"{r['peak_rss_mib']:.1f}" if r["peak_rss_mib"] is not None else "n/a"
        if show_size:
            sz = format_bytes(r.get("output_bytes"))
            print(f"| `{r['tool']}` | {med} | {rng} | {ratio} | {rss} | {sz} |")
        else:
            print(f"| `{r['tool']}` | {med} | {rng} | {ratio} | {rss} |")


def validate_oracle(validator: Path, path: Path) -> dict:
    proc = subprocess.run([str(validator), "-o", str(path)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if proc.returncode not in (0, 1):
        raise RuntimeError(f"gltf_validator failed on {path} (exit {proc.returncode}): {proc.stderr}")
    report = json.loads(proc.stdout)
    issues = report.get("issues", {})
    return {
        "file": str(path),
        "errors": issues.get("numErrors", 0),
        "warnings": issues.get("numWarnings", 0),
        "infos": issues.get("numInfos", 0),
        "hints": issues.get("numHints", 0),
    }


def clean_report_jsons(directory: Path) -> None:
    if not directory.exists():
        return
    for p in directory.glob("*.report.json"):
        p.unlink(missing_ok=True)


def stage_glb(src: Path, dst: Path) -> None:
    if dst.exists():
        dst.unlink()
    try:
        os.link(src, dst)
    except OSError:
        shutil.copy2(src, dst)


def run_gt_batch(gltf_transform: Path, files: list[Path], out_dir: Path, parallel_workers: int | None) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)

    def _one(src: Path) -> None:
        dst = out_dir / src.name
        proc = subprocess.run(
            [
                str(gltf_transform),
                "optimize",
                str(src),
                str(dst),
                "--compress",
                "false",
                "--texture-compress",
                "false",
                "--simplify",
                "false",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"gltf-transform optimize failed on {src}:\n{proc.stderr}")

    if parallel_workers and parallel_workers > 1:
        with ThreadPoolExecutor(max_workers=parallel_workers) as pool:
            list(pool.map(_one, files))
    else:
        for f in files:
            _one(f)


def main() -> int:
    parser = argparse.ArgumentParser(description="Benchmark facet vs gltf-transform, gltf_validator, gltfpack, and ImageMagick.")
    parser.add_argument("--runs", type=int, default=10, help="Timed runs per single-file benchmark (default: 10)")
    parser.add_argument("--warmup", type=int, default=2, help="Warmup runs per single-file benchmark (default: 2)")
    parser.add_argument("--batch", type=int, default=10, help="Sequential invocations for batch inspect (default: 10)")
    parser.add_argument("--corpus", type=str, default=None, help="Optional directory of real-world .glb files for repo-scale validation benchmark")
    parser.add_argument("--json", type=str, default=None, help="Optional path to write JSON results")
    args = parser.parse_args()

    root = Path(__file__).resolve().parent.parent
    facet = find_tool(root / "bin" / "facet", "facet")
    gltf_transform = find_tool(root / "bench" / ".tools" / "node" / "node_modules" / ".bin" / "gltf-transform", "gltf-transform")
    gltf_validator = find_tool(root / "bench" / ".tools" / "bin" / "gltf_validator", "gltf_validator")
    gltfpack = find_tool(root / "bench" / ".tools" / "bin" / "gltfpack", "gltfpack")
    magick_bin = shutil.which("magick")
    cwebp_bin = shutil.which("cwebp")
    rust_bench = root / "bench" / ".tools" / "bin" / "rust_gltf_bench"
    has_rust = rust_bench.exists() and os.access(rust_bench, os.X_OK)
    venv_python = root / "bench" / ".tools" / "venv" / "bin" / "python"
    py_bench = root / "bench" / "tools_src" / "py_gltf_bench.py"
    has_py = venv_python.exists() and os.access(venv_python, os.X_OK) and py_bench.exists()
    blender_bin = shutil.which("blender")
    blender_bench = root / "bench" / "tools_src" / "blender_gltf_bench.py"
    has_blender = bool(blender_bin) and blender_bench.exists()

    assets_dir = root / "bench" / "assets"
    box_glb = assets_dir / "BoxTextured.glb"
    helmet_glb = assets_dir / "DamagedHelmet.glb"
    dragon_glb = assets_dir / "DragonAttenuation.glb"
    for asset in (box_glb, helmet_glb, dragon_glb):
        if not asset.exists():
            print(f"Error: Missing asset {asset}. Run ./bench/setup.sh first.", file=sys.stderr)
            return 1

    work_dir = root / "bench" / ".work"
    work_dir.mkdir(parents=True, exist_ok=True)
    unpacked_dir = work_dir / "DamagedHelmet_unpacked"
    if unpacked_dir.exists():
        shutil.rmtree(unpacked_dir)
    unpacked_dir.mkdir(parents=True, exist_ok=True)
    unpacked_gltf = unpacked_dir / "DamagedHelmet.gltf"

    subprocess.run([str(facet), "unpack", str(helmet_glb), "-o", str(unpacked_gltf)], check=True, stdout=subprocess.DEVNULL)

    facet_packed_glb = work_dir / "facet_packed.glb"
    gt_packed_glb = work_dir / "gt_packed.glb"
    gp_packed_glb = work_dir / "gp_packed.glb"

    all_results: dict[str, list[dict]] = {}
    ncpu = os.cpu_count() or 4

    print(f"facet benchmark suite (runs={args.runs}, warmup={args.warmup}, batch={args.batch})")
    print(f"Host: {platform.system()} {platform.machine()} ({ncpu} cores) | Python {platform.python_version()}")

    # 1. Inspect Small
    g1 = [
        bench_command("facet", [str(facet), "inspect", str(box_glb)], args.runs, args.warmup),
        bench_command("gltf-transform", [str(gltf_transform), "inspect", str(box_glb)], args.runs, args.warmup),
    ]
    if has_rust:
        g1.append(bench_command("rust (gltf)", [str(rust_bench), "inspect", str(box_glb)], args.runs, args.warmup))
    if has_py:
        g1.append(bench_command("python (pygltflib)", [str(venv_python), str(py_bench), "pygltflib-inspect", str(box_glb)], args.runs, args.warmup))
        g1.append(bench_command("python (trimesh)", [str(venv_python), str(py_bench), "trimesh-inspect", str(box_glb)], args.runs, args.warmup))
    if has_blender and blender_bin:
        g1.append(bench_command("blender (bpy)", [blender_bin, "--background", "--factory-startup", "--python", str(blender_bench), "--", "inspect", str(box_glb)], args.runs, args.warmup))
    all_results["inspect_small"] = g1
    print_table(f"1. Inspect — Small (BoxTextured.glb, {box_glb.stat().st_size / 1024:.1f} KiB)", g1)

    # 2. Inspect Medium
    g2 = [
        bench_command("facet", [str(facet), "inspect", str(helmet_glb)], args.runs, args.warmup),
        bench_command("gltf-transform", [str(gltf_transform), "inspect", str(helmet_glb)], args.runs, args.warmup),
    ]
    if has_rust:
        g2.append(bench_command("rust (gltf)", [str(rust_bench), "inspect", str(helmet_glb)], args.runs, args.warmup))
    if has_py:
        g2.append(bench_command("python (pygltflib)", [str(venv_python), str(py_bench), "pygltflib-inspect", str(helmet_glb)], args.runs, args.warmup))
        g2.append(bench_command("python (trimesh)", [str(venv_python), str(py_bench), "trimesh-inspect", str(helmet_glb)], args.runs, args.warmup))
    if has_blender and blender_bin:
        g2.append(bench_command("blender (bpy)", [blender_bin, "--background", "--factory-startup", "--python", str(blender_bench), "--", "inspect", str(helmet_glb)], args.runs, args.warmup))
    all_results["inspect_medium"] = g2
    print_table(f"2. Inspect — Medium (DamagedHelmet.glb, {helmet_glb.stat().st_size / (1024*1024):.2f} MiB)", g2)

    # 3. Inspect Heavy
    g3 = [
        bench_command("facet", [str(facet), "inspect", str(dragon_glb)], args.runs, args.warmup),
        bench_command("gltf-transform", [str(gltf_transform), "inspect", str(dragon_glb)], args.runs, args.warmup),
    ]
    if has_rust:
        g3.append(bench_command("rust (gltf)", [str(rust_bench), "inspect", str(dragon_glb)], args.runs, args.warmup))
    if has_py:
        g3.append(bench_command("python (pygltflib)", [str(venv_python), str(py_bench), "pygltflib-inspect", str(dragon_glb)], args.runs, args.warmup))
        g3.append(bench_command("python (trimesh)", [str(venv_python), str(py_bench), "trimesh-inspect", str(dragon_glb)], args.runs, args.warmup))
    if has_blender and blender_bin:
        g3.append(bench_command("blender (bpy)", [blender_bin, "--background", "--factory-startup", "--python", str(blender_bench), "--", "inspect", str(dragon_glb)], args.runs, args.warmup))
    all_results["inspect_heavy"] = g3
    print_table(f"3. Inspect — Heavy (DragonAttenuation.glb, {dragon_glb.stat().st_size / (1024*1024):.2f} MiB)", g3)

    # 4. Validate / Check Deep (DamagedHelmet)
    g4 = [
        bench_command("facet (shallow)", [str(facet), "check", str(helmet_glb)], args.runs, args.warmup),
        bench_command("facet (--deep)", [str(facet), "check", "--deep", str(helmet_glb)], args.runs, args.warmup),
        bench_command("gltf_validator", [str(gltf_validator), "-o", str(helmet_glb)], args.runs, args.warmup),
    ]
    if has_rust:
        g4.append(bench_command("rust (gltf validate)", [str(rust_bench), "validate", str(helmet_glb)], args.runs, args.warmup))
    all_results["check_medium"] = g4
    print_table("4. Validate / Check — Medium (DamagedHelmet.glb)", g4, baseline_tool="facet (--deep)")

    # 5. Validate / Check Deep (DragonAttenuation)
    g5 = [
        bench_command("facet (shallow)", [str(facet), "check", str(dragon_glb)], args.runs, args.warmup),
        bench_command("facet (--deep)", [str(facet), "check", "--deep", str(dragon_glb)], args.runs, args.warmup),
        bench_command("gltf_validator", [str(gltf_validator), "-o", str(dragon_glb)], args.runs, args.warmup),
    ]
    if has_rust:
        g5.append(bench_command("rust (gltf validate)", [str(rust_bench), "validate", str(dragon_glb)], args.runs, args.warmup))
    all_results["check_heavy"] = g5
    print_table("5. Validate / Check — Heavy (DragonAttenuation.glb)", g5, baseline_tool="facet (--deep)")

    # 6. Pack (.gltf -> .glb)
    g6 = [
        bench_command("facet", [str(facet), "pack", str(unpacked_gltf), "-o", str(facet_packed_glb)], args.runs, args.warmup, output_path=facet_packed_glb),
        bench_command("gltf-transform", [str(gltf_transform), "copy", str(unpacked_gltf), str(gt_packed_glb)], args.runs, args.warmup, output_path=gt_packed_glb),
        bench_command("gltfpack", [str(gltfpack), "-i", str(unpacked_gltf), "-o", str(gp_packed_glb), "-noq"], args.runs, args.warmup, output_path=gp_packed_glb),
    ]
    if has_py:
        py_packed_glb = work_dir / "pygltflib_packed.glb"
        tm_packed_glb = work_dir / "trimesh_packed.glb"
        g6.append(bench_command("python (pygltflib)", [str(venv_python), str(py_bench), "pygltflib-pack", str(unpacked_gltf), str(py_packed_glb)], args.runs, args.warmup, output_path=py_packed_glb))
        g6.append(bench_command("python (trimesh)", [str(venv_python), str(py_bench), "trimesh-pack", str(unpacked_gltf), str(tm_packed_glb)], args.runs, args.warmup, output_path=tm_packed_glb))
    if has_blender and blender_bin:
        bl_packed_glb = work_dir / "blender_packed.glb"
        g6.append(bench_command("blender (bpy)", [blender_bin, "--background", "--factory-startup", "--python", str(blender_bench), "--", "pack", str(unpacked_gltf), str(bl_packed_glb)], args.runs, args.warmup, output_path=bl_packed_glb))
    all_results["pack"] = g6
    print_table("6. Pack .gltf -> .glb (DamagedHelmet)", g6)

    # 7-8. Prune
    facet_prune_h = work_dir / "facet_prune_helmet.glb"
    gt_prune_h = work_dir / "gt_prune_helmet.glb"
    g7 = [
        bench_command("facet", [str(facet), "prune", str(helmet_glb), "-o", str(facet_prune_h)], args.runs, args.warmup, output_path=facet_prune_h),
        bench_command("gltf-transform", [str(gltf_transform), "prune", str(helmet_glb), str(gt_prune_h)], args.runs, args.warmup, output_path=gt_prune_h),
    ]
    all_results["prune_medium"] = g7
    print_table("7. Prune — Medium (DamagedHelmet.glb)", g7)

    facet_prune_d = work_dir / "facet_prune_dragon.glb"
    gt_prune_d = work_dir / "gt_prune_dragon.glb"
    g8 = [
        bench_command("facet", [str(facet), "prune", str(dragon_glb), "-o", str(facet_prune_d)], args.runs, args.warmup, output_path=facet_prune_d),
        bench_command("gltf-transform", [str(gltf_transform), "prune", str(dragon_glb), str(gt_prune_d)], args.runs, args.warmup, output_path=gt_prune_d),
    ]
    all_results["prune_heavy"] = g8
    print_table("8. Prune — Heavy (DragonAttenuation.glb)", g8)

    # 9-10. Dedup
    facet_dedup_h = work_dir / "facet_dedup_helmet.glb"
    gt_dedup_h = work_dir / "gt_dedup_helmet.glb"
    g9 = [
        bench_command("facet", [str(facet), "dedup", str(helmet_glb), "-o", str(facet_dedup_h)], args.runs, args.warmup, output_path=facet_dedup_h),
        bench_command("gltf-transform", [str(gltf_transform), "dedup", str(helmet_glb), str(gt_dedup_h)], args.runs, args.warmup, output_path=gt_dedup_h),
    ]
    all_results["dedup_medium"] = g9
    print_table("9. Dedup — Medium (DamagedHelmet.glb)", g9)

    facet_dedup_d = work_dir / "facet_dedup_dragon.glb"
    gt_dedup_d = work_dir / "gt_dedup_dragon.glb"
    g10 = [
        bench_command("facet", [str(facet), "dedup", str(dragon_glb), "-o", str(facet_dedup_d)], args.runs, args.warmup, output_path=facet_dedup_d),
        bench_command("gltf-transform", [str(gltf_transform), "dedup", str(dragon_glb), str(gt_dedup_d)], args.runs, args.warmup, output_path=gt_dedup_d),
    ]
    all_results["dedup_heavy"] = g10
    print_table("10. Dedup — Heavy (DragonAttenuation.glb)", g10)

    # 11. Resize (DamagedHelmet: 5x 2048x2048 JPEGs -> 512x512)
    facet_resize_lanczos = work_dir / "facet_resize_lanczos.glb"
    facet_resize_bilinear = work_dir / "facet_resize_bilinear.glb"
    gt_resize = work_dir / "gt_resize.glb"
    g11 = [
        bench_command("facet (lanczos)", [str(facet), "resize", str(helmet_glb), "-o", str(facet_resize_lanczos), "--max-size", "512", "--filter", "lanczos"], args.runs, args.warmup, output_path=facet_resize_lanczos),
        bench_command("facet (bilinear)", [str(facet), "resize", str(helmet_glb), "-o", str(facet_resize_bilinear), "--max-size", "512", "--filter", "bilinear"], args.runs, args.warmup, output_path=facet_resize_bilinear),
        bench_command("gltf-transform", [str(gltf_transform), "resize", str(helmet_glb), str(gt_resize), "--width", "512", "--height", "512"], args.runs, args.warmup, output_path=gt_resize),
    ]
    all_results["resize_helmet"] = g11
    print_table("11. Resize — 5x 2048x2048 JPEGs -> 512x512 (DamagedHelmet.glb)", g11, baseline_tool="facet (lanczos)")

    # Produce normalize outputs for oracle verification
    facet_norm_h = work_dir / "facet_norm_helmet.glb"
    facet_norm_d = work_dir / "facet_norm_dragon.glb"
    subprocess.run([str(facet), "normalize", str(helmet_glb), "-o", str(facet_norm_h), "--ground", "--scale-to", "2.0"], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([str(facet), "normalize", str(dragon_glb), "-o", str(facet_norm_d), "--ground", "--scale-to", "2.0"], check=True, stdout=subprocess.DEVNULL)

    # 12-13. Weld
    facet_weld_h = work_dir / "facet_weld_helmet.glb"
    gt_weld_h = work_dir / "gt_weld_helmet.glb"
    g_weld_h = [
        bench_command("facet", [str(facet), "weld", str(helmet_glb), "-o", str(facet_weld_h)], args.runs, args.warmup, output_path=facet_weld_h),
        bench_command("gltf-transform", [str(gltf_transform), "weld", str(helmet_glb), str(gt_weld_h)], args.runs, args.warmup, output_path=gt_weld_h),
    ]
    all_results["weld_medium"] = g_weld_h
    print_table("12. Weld — Medium (DamagedHelmet.glb)", g_weld_h)

    facet_weld_d = work_dir / "facet_weld_dragon.glb"
    gt_weld_d = work_dir / "gt_weld_dragon.glb"
    g_weld_d = [
        bench_command("facet", [str(facet), "weld", str(dragon_glb), "-o", str(facet_weld_d)], args.runs, args.warmup, output_path=facet_weld_d),
        bench_command("gltf-transform", [str(gltf_transform), "weld", str(dragon_glb), str(gt_weld_d)], args.runs, args.warmup, output_path=gt_weld_d),
    ]
    all_results["weld_heavy"] = g_weld_d
    print_table("13. Weld — Heavy (DragonAttenuation.glb)", g_weld_d)

    # 14-15. Optimize Preset
    facet_opt_h = work_dir / "facet_opt_helmet.glb"
    gt_opt_h = work_dir / "gt_opt_helmet.glb"
    g_opt_h = [
        bench_command("facet", [str(facet), "optimize", str(helmet_glb), "-o", str(facet_opt_h)], args.runs, args.warmup, output_path=facet_opt_h),
        bench_command(
            "gltf-transform",
            [str(gltf_transform), "optimize", str(helmet_glb), str(gt_opt_h), "--compress", "false", "--texture-compress", "false", "--simplify", "false"],
            args.runs,
            args.warmup,
            output_path=gt_opt_h,
        ),
    ]
    all_results["optimize_medium"] = g_opt_h
    print_table("14. Optimize Preset — Medium (DamagedHelmet.glb)", g_opt_h)

    facet_opt_d = work_dir / "facet_opt_dragon.glb"
    gt_opt_d = work_dir / "gt_opt_dragon.glb"
    g_opt_d = [
        bench_command("facet", [str(facet), "optimize", str(dragon_glb), "-o", str(facet_opt_d)], args.runs, args.warmup, output_path=facet_opt_d),
        bench_command(
            "gltf-transform",
            [str(gltf_transform), "optimize", str(dragon_glb), str(gt_opt_d), "--compress", "false", "--texture-compress", "false", "--simplify", "false"],
            args.runs,
            args.warmup,
            output_path=gt_opt_d,
        ),
    ]
    all_results["optimize_heavy"] = g_opt_d
    print_table("15. Optimize Preset — Heavy (DragonAttenuation.glb)", g_opt_d)

    # 16-17. Simplify 50%
    facet_simp_h = work_dir / "facet_simp_helmet.glb"
    gt_simp_h = work_dir / "gt_simp_helmet.glb"
    gp_simp_h = work_dir / "gp_simp_helmet.glb"
    g_simp_h = [
        bench_command("facet", [str(facet), "simplify", str(helmet_glb), "-o", str(facet_simp_h), "--ratio", "0.5", "--error", "0.01"], args.runs, args.warmup, output_path=facet_simp_h),
        bench_command("gltf-transform", [str(gltf_transform), "simplify", str(helmet_glb), str(gt_simp_h), "--ratio", "0.5", "--error", "0.01"], args.runs, args.warmup, output_path=gt_simp_h),
        bench_command("gltfpack", [str(gltfpack), "-i", str(helmet_glb), "-o", str(gp_simp_h), "-si", "0.5", "-noq"], args.runs, args.warmup, output_path=gp_simp_h),
    ]
    rust_simp_h = work_dir / "rust_simp_helmet.glb"
    if has_rust:
        g_simp_h.append(bench_command("rust (gltf+meshopt)", [str(rust_bench), "simplify", str(helmet_glb), str(rust_simp_h), "0.5", "0.01"], args.runs, args.warmup, output_path=rust_simp_h))
    if has_blender and blender_bin:
        bl_simp_h = work_dir / "blender_simp_helmet.glb"
        g_simp_h.append(bench_command("blender (bpy decimate)", [blender_bin, "--background", "--factory-startup", "--python", str(blender_bench), "--", "simplify", str(helmet_glb), str(bl_simp_h), "0.5"], args.runs, args.warmup, output_path=bl_simp_h))
    all_results["simplify_medium"] = g_simp_h
    print_table("16. Simplify 50% — Medium (DamagedHelmet.glb)", g_simp_h)

    facet_simp_d = work_dir / "facet_simp_dragon.glb"
    gt_simp_d = work_dir / "gt_simp_dragon.glb"
    gp_simp_d = work_dir / "gp_simp_dragon.glb"
    g_simp_d = [
        bench_command("facet", [str(facet), "simplify", str(dragon_glb), "-o", str(facet_simp_d), "--ratio", "0.5", "--error", "0.01"], args.runs, args.warmup, output_path=facet_simp_d),
        bench_command("gltf-transform", [str(gltf_transform), "simplify", str(dragon_glb), str(gt_simp_d), "--ratio", "0.5", "--error", "0.01"], args.runs, args.warmup, output_path=gt_simp_d),
        bench_command("gltfpack", [str(gltfpack), "-i", str(dragon_glb), "-o", str(gp_simp_d), "-si", "0.5", "-noq"], args.runs, args.warmup, output_path=gp_simp_d),
    ]
    rust_simp_d = work_dir / "rust_simp_dragon.glb"
    if has_rust:
        g_simp_d.append(bench_command("rust (gltf+meshopt)", [str(rust_bench), "simplify", str(dragon_glb), str(rust_simp_d), "0.5", "0.01"], args.runs, args.warmup, output_path=rust_simp_d))
    if has_blender and blender_bin:
        bl_simp_d = work_dir / "blender_simp_dragon.glb"
        g_simp_d.append(bench_command("blender (bpy decimate)", [blender_bin, "--background", "--factory-startup", "--python", str(blender_bench), "--", "simplify", str(dragon_glb), str(bl_simp_d), "0.5"], args.runs, args.warmup, output_path=bl_simp_d))
    all_results["simplify_heavy"] = g_simp_d
    print_table("17. Simplify 50% — Heavy (DragonAttenuation.glb)", g_simp_d)

    # Produce join, tangents, collider, and scene outputs for oracle verification
    facet_join_d = work_dir / "facet_join_dragon.glb"
    facet_tan_h = work_dir / "facet_tan_helmet.glb"
    facet_collider_h = work_dir / "facet_collider_helmet.glb"
    facet_scene_h = work_dir / "facet_scene_helmet.glb"
    subprocess.run([str(facet), "join", str(dragon_glb), "-o", str(facet_join_d)], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([str(facet), "tangents", str(helmet_glb), "-o", str(facet_tan_h)], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([str(facet), "collider", str(helmet_glb), "-o", str(facet_collider_h), "--mode", "convex"], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([str(facet), "scene", str(helmet_glb), "-o", str(facet_scene_h), "--flatten-empty"], check=True, stdout=subprocess.DEVNULL)

    # 18. Batch Inspect
    g12 = [
        bench_batch("facet", [str(facet), "inspect", str(helmet_glb)], args.batch, args.warmup),
        bench_batch("gltf-transform", [str(gltf_transform), "inspect", str(helmet_glb)], args.batch, args.warmup),
    ]
    if has_rust:
        g12.append(bench_batch("rust (gltf)", [str(rust_bench), "inspect", str(helmet_glb)], args.batch, args.warmup))
    if has_py:
        g12.append(bench_batch("python (pygltflib)", [str(venv_python), str(py_bench), "pygltflib-inspect", str(helmet_glb)], args.batch, args.warmup))
        g12.append(bench_batch("python (trimesh)", [str(venv_python), str(py_bench), "trimesh-inspect", str(helmet_glb)], args.batch, args.warmup))
    all_results["batch_inspect"] = g12
    print_table(f"18. Batch Inspect ({args.batch}x sequential DamagedHelmet.glb)", g12)

    # 19. WebP Texture Encoding (DamagedHelmet.glb, Q=85)
    facet_webp_h = work_dir / "facet_webp_helmet.glb"
    gt_webp_h = work_dir / "gt_webp_helmet.glb"
    g_webp = [
        bench_command("facet", [str(facet), "resize", str(helmet_glb), "-o", str(facet_webp_h), "--format", "webp", "--quality", "85"], args.runs, args.warmup, output_path=facet_webp_h),
        bench_command("gltf-transform", [str(gltf_transform), "webp", str(helmet_glb), str(gt_webp_h), "--quality", "85"], args.runs, args.warmup, output_path=gt_webp_h),
    ]
    if cwebp_bin:
        gp_webp_h = work_dir / "gp_webp_helmet.glb"
        g_webp.append(bench_command("gltfpack", [str(gltfpack), "-i", str(helmet_glb), "-o", str(gp_webp_h), "-tw", "-noq"], args.runs, args.warmup, output_path=gp_webp_h))
    all_results["webp_medium"] = g_webp
    print_table("19. WebP Texture Compression — Q=85 (DamagedHelmet.glb, 5x 2048px textures)", g_webp)

    # 20. Meshopt Compression (EXT_meshopt_compression, DragonAttenuation.glb)
    facet_meshopt_d = work_dir / "facet_meshopt_dragon.glb"
    gt_meshopt_d = work_dir / "gt_meshopt_dragon.glb"
    gp_meshopt_d = work_dir / "gp_meshopt_dragon.glb"
    g_meshopt = [
        bench_command("facet", [str(facet), "compress", str(dragon_glb), "-o", str(facet_meshopt_d)], args.runs, args.warmup, output_path=facet_meshopt_d),
        bench_command("gltf-transform", [str(gltf_transform), "meshopt", str(dragon_glb), str(gt_meshopt_d)], args.runs, args.warmup, output_path=gt_meshopt_d),
        bench_command("gltfpack", [str(gltfpack), "-i", str(dragon_glb), "-o", str(gp_meshopt_d), "-c"], args.runs, args.warmup, output_path=gp_meshopt_d),
    ]
    all_results["meshopt_heavy"] = g_meshopt
    print_table("20. Meshopt Compression — Heavy (DragonAttenuation.glb)", g_meshopt)

    # 21. Multi-Core Directory Validation (20 mixed GLBs)
    batch_val_dir = work_dir / "batch_val_dir"
    if batch_val_dir.exists():
        shutil.rmtree(batch_val_dir)
    batch_val_dir.mkdir(parents=True, exist_ok=True)
    batch_files: list[Path] = []
    for i in range(10):
        h_dst = batch_val_dir / f"helmet_{i:02d}.glb"
        d_dst = batch_val_dir / f"dragon_{i:02d}.glb"
        stage_glb(helmet_glb, h_dst)
        stage_glb(dragon_glb, d_dst)
        batch_files.extend([h_dst, d_dst])
    batch_files.sort()

    batch_val_cache = work_dir / "batch_val_cache"
    if batch_val_cache.exists():
        shutil.rmtree(batch_val_cache)

    dir_runs = max(3, min(args.runs, 5))
    g_dir_val = [
        bench_command("facet (cold)", [str(facet), "check", "--deep", str(batch_val_dir)], dir_runs, 1),
        bench_command("facet (warm --cache)", [str(facet), "check", "--deep", "--cache", str(batch_val_cache), str(batch_val_dir)], dir_runs, 1),
        bench_command("gltf_validator (multi-core)", [str(gltf_validator), str(batch_val_dir)], dir_runs, 1, pre_run=lambda: clean_report_jsons(batch_val_dir)),
    ]
    clean_report_jsons(batch_val_dir)
    all_results["batch_validate_20"] = g_dir_val
    print_table("21. Multi-Core Directory Validation — 20 GLBs (~100 MiB)", g_dir_val, baseline_tool="facet (cold)")

    # 22. Multi-Core Directory Optimize (20 mixed GLBs)
    batch_opt_facet_dir = work_dir / "batch_opt_facet"
    batch_opt_gt_par_dir = work_dir / "batch_opt_gt_par"
    batch_opt_gt_seq_dir = work_dir / "batch_opt_gt_seq"
    for d in (batch_opt_facet_dir, batch_opt_gt_par_dir, batch_opt_gt_seq_dir):
        if d.exists():
            shutil.rmtree(d)

    gt_workers = min(ncpu, 10)
    g_dir_opt = [
        bench_command("facet (multi-core)", [str(facet), "optimize", str(batch_val_dir), "-o", str(batch_opt_facet_dir)], 3, 1),
        bench_callable(f"gltf-transform (parallel P={gt_workers})", lambda: run_gt_batch(gltf_transform, batch_files, batch_opt_gt_par_dir, gt_workers), 3, 1),
        bench_callable("gltf-transform (sequential)", lambda: run_gt_batch(gltf_transform, batch_files, batch_opt_gt_seq_dir, 1), 2, 1),
    ]
    all_results["batch_optimize_20"] = g_dir_opt
    print_table("22. Multi-Core Directory Optimize — 20 GLBs (~100 MiB)", g_dir_opt, baseline_tool="facet (multi-core)")

    # 23. Visual QA Diff (1024x1024 PNG SSIM + Diff Map)
    if magick_bin:
        qa_extract_dir = work_dir / "qa_extract"
        if qa_extract_dir.exists():
            shutil.rmtree(qa_extract_dir)
        qa_extract_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run([str(facet), "extract", str(helmet_glb), "-o", str(qa_extract_dir)], check=True, stdout=subprocess.DEVNULL)
        extracted_imgs = sorted(qa_extract_dir.iterdir(), key=lambda p: p.stat().st_size, reverse=True)
        if extracted_imgs:
            qa_before = work_dir / "qa_before.png"
            qa_after = work_dir / "qa_after.png"
            qa_facet_hm = work_dir / "qa_facet_hm.png"
            qa_magick_diff = work_dir / "qa_magick_diff.png"
            subprocess.run([str(facet), "tex", str(extracted_imgs[0]), "-o", str(qa_before), "--max-size", "1024", "--format", "png"], check=True, stdout=subprocess.DEVNULL)
            subprocess.run([magick_bin, str(qa_before), "-modulate", "100,104,100", str(qa_after)], check=True, stdout=subprocess.DEVNULL)
            g_qa = [
                bench_command("facet img-diff", [str(facet), "img-diff", str(qa_before), str(qa_after), "--heatmap", str(qa_facet_hm), "--json"], args.runs, args.warmup, output_path=qa_facet_hm),
                bench_command("magick compare (SSIM)", [magick_bin, "compare", "-metric", "SSIM", str(qa_before), str(qa_after), str(qa_magick_diff)], args.runs, args.warmup, output_path=qa_magick_diff, allowed_rcs=(0, 1)),
            ]
            all_results["visual_qa_diff"] = g_qa
            print_table("23. Visual QA Diff + Heatmap — 1024x1024 PNG", g_qa, baseline_tool="facet img-diff")

    # 24. Optional Real-World Repository Validation (--corpus DIR)
    if args.corpus:
        corpus_root = Path(args.corpus).resolve()
        if not corpus_root.is_dir():
            print(f"Error: --corpus directory does not exist: {corpus_root}", file=sys.stderr)
            return 1
        src_glbs = sorted(corpus_root.rglob("*.glb"))
        corpus_stage = work_dir / "corpus_stage"
        corpus_cache = work_dir / "corpus_cache"
        for d in (corpus_stage, corpus_cache):
            if d.exists():
                shutil.rmtree(d)
        corpus_stage.mkdir(parents=True, exist_ok=True)
        total_corpus_bytes = 0
        for idx, glb in enumerate(src_glbs):
            stage_glb(glb, corpus_stage / f"{idx:04d}_{glb.name}")
            total_corpus_bytes += glb.stat().st_size

        g_corpus = [
            bench_command("facet (cold)", [str(facet), "check", "--deep", str(corpus_stage)], 3, 1, allowed_rcs=(0, 1)),
            bench_command("facet (warm --cache)", [str(facet), "check", "--deep", "--cache", str(corpus_cache), str(corpus_stage)], 3, 1, allowed_rcs=(0, 1)),
            bench_command("gltf_validator (multi-core)", [str(gltf_validator), str(corpus_stage)], 3, 1, allowed_rcs=(0, 1), pre_run=lambda: clean_report_jsons(corpus_stage)),
        ]
        clean_report_jsons(corpus_stage)
        all_results["corpus_validate"] = g_corpus
        print_table(f"24. Real-World Repo Validation — {len(src_glbs)} GLBs ({format_bytes(total_corpus_bytes)})", g_corpus, baseline_tool="facet (cold)")

    # Install / Disk Footprint
    facet_size = dir_size_bytes(facet)
    gt_node_size = dir_size_bytes(root / "bench" / ".tools" / "node")
    val_size = dir_size_bytes(gltf_validator)
    gp_size = dir_size_bytes(gltfpack)
    rust_size = dir_size_bytes(rust_bench) if has_rust else None
    py_venv_size = dir_size_bytes(root / "bench" / ".tools" / "venv") if has_py else None
    combined_competitors = gt_node_size + val_size + gp_size

    footprint: dict[str, int] = {
        "facet_bytes": facet_size,
        "gltf_transform_node_modules_bytes": gt_node_size,
        "gltf_validator_bytes": val_size,
        "gltfpack_bytes": gp_size,
        "competitors_combined_bytes": combined_competitors,
    }
    if rust_size is not None:
        footprint["rust_gltf_bench_bytes"] = rust_size
    if py_venv_size is not None:
        footprint["python_venv_bytes"] = py_venv_size

    print("\n### Install & Disk Footprint\n")
    print("| Artifact | Size on Disk | Ratio vs `facet` |")
    print("| :--- | ---: | ---: |")
    print(f"| `facet` (single binary) | {format_bytes(facet_size)} | 1.00x |")
    if rust_size is not None:
        print(f"| `rust_gltf_bench` (`gltf`+`meshopt` binary) | {format_bytes(rust_size)} | {rust_size / facet_size:.2f}x |")
    print(f"| `gltfpack` (v1.3) | {format_bytes(gp_size)} | {gp_size / facet_size:.2f}x |")
    print(f"| `gltf_validator` (2.0.0-dev.3.10) | {format_bytes(val_size)} | {val_size / facet_size:.2f}x |")
    print(f"| `@gltf-transform/cli` (`node_modules`) | {format_bytes(gt_node_size)} | {gt_node_size / facet_size:.2f}x |")
    if py_venv_size is not None:
        print(f"| Python venv (`trimesh` + `pygltflib` + `numpy`) | {format_bytes(py_venv_size)} | {py_venv_size / facet_size:.2f}x |")
    print(f"| Combined (`gt` + `val` + `gp`) | {format_bytes(combined_competitors)} | {combined_competitors / facet_size:.2f}x |")

    # Correctness Oracle Check via Khronos gltf_validator
    print("\n### Correctness Oracle (Khronos gltf_validator)\n")
    oracle_targets = [
        ("facet pack (DamagedHelmet)", facet_packed_glb),
        ("facet unpack (DamagedHelmet)", unpacked_gltf),
        ("facet prune (DamagedHelmet)", facet_prune_h),
        ("facet prune (DragonAttenuation)", facet_prune_d),
        ("facet dedup (DamagedHelmet)", facet_dedup_h),
        ("facet dedup (DragonAttenuation)", facet_dedup_d),
        ("facet normalize (DamagedHelmet)", facet_norm_h),
        ("facet normalize (DragonAttenuation)", facet_norm_d),
        ("facet resize (DamagedHelmet)", facet_resize_lanczos),
        ("facet webp (DamagedHelmet)", facet_webp_h),
        ("facet weld (DamagedHelmet)", facet_weld_h),
        ("facet weld (DragonAttenuation)", facet_weld_d),
        ("facet optimize (DamagedHelmet)", facet_opt_h),
        ("facet optimize (DragonAttenuation)", facet_opt_d),
        ("facet simplify (DamagedHelmet)", facet_simp_h),
        ("facet simplify (DragonAttenuation)", facet_simp_d),
        ("facet compress (DragonAttenuation)", facet_meshopt_d),
        ("facet join (DragonAttenuation)", facet_join_d),
        ("facet tangents (DamagedHelmet)", facet_tan_h),
        ("facet collider (DamagedHelmet)", facet_collider_h),
        ("facet scene (DamagedHelmet)", facet_scene_h),
    ]
    oracle_reports = {}
    oracle_errors = 0
    for label, path in oracle_targets:
        rep = validate_oracle(gltf_validator, path)
        oracle_reports[label] = rep
        oracle_errors += rep["errors"]
        print(f"- `{label}` ({Path(rep['file']).name}): errors={rep['errors']}, warnings={rep['warnings']}, infos={rep['infos']}, hints={rep['hints']}")

    if has_rust:
        for label, path in [
            ("rust_gltf_bench simplify (DamagedHelmet)", rust_simp_h),
            ("rust_gltf_bench simplify (DragonAttenuation)", rust_simp_d),
        ]:
            if path.exists():
                rep = validate_oracle(gltf_validator, path)
                oracle_reports[label] = rep
                print(f"- `{label}` ({Path(rep['file']).name}): errors={rep['errors']}, warnings={rep['warnings']}, infos={rep['infos']}, hints={rep['hints']} [informational]")

    if args.json:
        payload = {
            "meta": {
                "runs": args.runs,
                "warmup": args.warmup,
                "batch": args.batch,
                "corpus": args.corpus,
                "cores": ncpu,
                "system": platform.system(),
                "machine": platform.machine(),
            },
            "footprint": footprint,
            "benchmarks": all_results,
            "oracle": oracle_reports,
        }
        Path(args.json).write_text(json.dumps(payload, indent=2) + "\n")
        print(f"\nWrote JSON results to {args.json}")

    if oracle_errors > 0:
        print("\nERROR: Khronos gltf_validator reported spec errors on facet output!", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
