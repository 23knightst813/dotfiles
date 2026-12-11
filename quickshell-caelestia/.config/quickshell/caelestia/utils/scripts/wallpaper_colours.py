#!/opt/caelestia-cli/bin/python
"""Incremental perceptual colour indexer for local Caelestia wallpapers.

Scans a wallpapers directory, extracts perceptual colour bucket weights,
brightness/mood tags, and dominant palette RGBs for each image, and writes a
compact JSON cache keyed by absolute file path.
"""

from __future__ import annotations

import argparse
import colorsys
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

from PIL import Image, ImageFile

ImageFile.LOAD_TRUNCATED_IMAGES = True
# Guard against extreme decompression bombs while still allowing large 8K+ wallpapers
Image.MAX_IMAGE_PIXELS = 120_000_000

CACHE_VERSION = 1
IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp", ".tif", ".tiff", ".avif"}
VIDEO_EXTS = {".mp4", ".mkv", ".webm", ".mov"}
SAMPLE_SIZE = 48


def _extract_video_frame(path: Path) -> Image.Image | None:
    try:
        proc = subprocess.run(
            [
                "ffmpeg",
                "-v",
                "error",
                "-ss",
                "00:00:01",
                "-i",
                str(path),
                "-frames:v",
                "1",
                "-f",
                "image2pipe",
                "-vcodec",
                "ppm",
                "-",
            ],
            capture_output=True,
            timeout=5,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout:
            return None
        from io import BytesIO

        return Image.open(BytesIO(proc.stdout))
    except Exception:
        return None


def _analyse_image(img: Image.Image) -> dict[str, Any]:
    try:
        img.draft("RGB", (SAMPLE_SIZE * 2, SAMPLE_SIZE * 2))
    except Exception:
        pass

    rgb = img.convert("RGB")
    rgb.thumbnail((SAMPLE_SIZE, SAMPLE_SIZE), Image.Resampling.BILINEAR)

    pixels = list(rgb.get_flattened_data() if hasattr(rgb, "get_flattened_data") else rgb.getdata())
    n = len(pixels)
    if n == 0:
        return {"c": {}, "p": []}

    hue_weights: dict[str, float] = {
        "red": 0.0,
        "orange": 0.0,
        "yellow": 0.0,
        "green": 0.0,
        "cyan": 0.0,
        "blue": 0.0,
        "purple": 0.0,
        "pink": 0.0,
        "brown": 0.0,
        "black": 0.0,
        "white": 0.0,
        "grey": 0.0,
    }

    total_luma = 0.0
    total_sat = 0.0
    dark_px = 0
    light_px = 0
    mono_px = 0
    vivid_px = 0
    pastel_px = 0
    total_weight = 0.0

    for r8, g8, b8 in pixels:
        r = r8 / 255.0
        g = g8 / 255.0
        b = b8 / 255.0
        luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        total_luma += luma

        if luma < 0.28:
            dark_px += 1
        elif luma > 0.72:
            light_px += 1

        h, s, v = colorsys.rgb_to_hsv(r, g, b)
        total_sat += s

        if s < 0.14 or v < 0.10:
            mono_px += 1
        if s > 0.52 and v > 0.30:
            vivid_px += 1
        if 0.14 <= s <= 0.52 and v >= 0.65:
            pastel_px += 1

        if v < 0.12:
            w = 0.75
            hue_weights["black"] += w
            total_weight += w
            continue

        if s < 0.13:
            w = 0.75
            if v > 0.85:
                hue_weights["white"] += w
            elif v < 0.22:
                hue_weights["black"] += w
            else:
                hue_weights["grey"] += w
            total_weight += w
            continue

        deg = h * 360.0
        # Slight saturation weighting so chromatic subjects stand out even on dark/grey backgrounds
        w = 0.55 + 0.75 * s
        total_weight += w

        if (deg >= 342.0 or deg < 13.0) and v > 0.72 and s < 0.62:
            hue_weights["pink"] += w
        elif deg >= 342.0 or deg < 14.0:
            if v < 0.32 and s < 0.65:
                hue_weights["brown"] += w
            else:
                hue_weights["red"] += w
        elif deg < 42.0:
            if v < 0.50 or (v < 0.68 and s < 0.52):
                hue_weights["brown"] += w
            else:
                hue_weights["orange"] += w
        elif deg < 68.0:
            if v < 0.45 and s < 0.55:
                hue_weights["brown"] += w
            else:
                hue_weights["yellow"] += w
        elif deg < 162.0:
            hue_weights["green"] += w
        elif deg < 198.0:
            hue_weights["cyan"] += w
        elif deg < 258.0:
            hue_weights["blue"] += w
        elif deg < 306.0:
            hue_weights["purple"] += w
        else:
            hue_weights["pink"] += w

    colours: dict[str, float] = {}
    if total_weight > 0.0:
        for k, val in hue_weights.items():
            score = val / total_weight
            if score >= 0.04:
                colours[k] = round(score, 2)

    avg_luma = total_luma / n
    dark_ratio = dark_px / n
    light_ratio = light_px / n
    mono_ratio = mono_px / n
    vivid_ratio = vivid_px / n
    pastel_ratio = pastel_px / n

    # Derived mood / brightness / temperature scores
    dark_score = max(0.0, min(1.0, (1.0 - avg_luma * 1.45) * 0.6 + dark_ratio * 0.4))
    light_score = max(0.0, min(1.0, (avg_luma * 1.35 - 0.35) * 0.6 + light_ratio * 0.4))
    warm_score = min(
        1.0,
        colours.get("red", 0.0)
        + colours.get("orange", 0.0)
        + colours.get("yellow", 0.0)
        + colours.get("pink", 0.0) * 0.5
        + colours.get("brown", 0.0) * 0.5,
    )
    cool_score = min(
        1.0,
        colours.get("blue", 0.0)
        + colours.get("cyan", 0.0)
        + colours.get("purple", 0.0) * 0.7
        + colours.get("green", 0.0) * 0.4,
    )

    if dark_score >= 0.35:
        colours["dark"] = round(dark_score, 2)
    if light_score >= 0.35:
        colours["light"] = round(light_score, 2)
    if warm_score >= 0.18:
        colours["warm"] = round(warm_score, 2)
    if cool_score >= 0.18:
        colours["cool"] = round(cool_score, 2)
    if mono_ratio >= 0.65:
        colours["monochrome"] = round(mono_ratio, 2)
    if vivid_ratio >= 0.18:
        colours["vibrant"] = round(min(1.0, vivid_ratio * 1.3), 2)
    if pastel_ratio >= 0.22:
        colours["pastel"] = round(min(1.0, pastel_ratio * 1.2), 2)

    # Extract up to 4 dominant quantized RGB colours for #hex proximity search
    palette_rgbs: list[list[int]] = []
    try:
        q = rgb.quantize(colors=5, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
        pal = q.getpalette() or []
        counts = q.getcolors() or []
        counts.sort(reverse=True)
        for _cnt, idx in counts[:4]:
            base = idx * 3
            if base + 2 < len(pal):
                palette_rgbs.append([int(pal[base]), int(pal[base + 1]), int(pal[base + 2])])
    except Exception:
        pass

    return {"c": colours, "p": palette_rgbs}


def _process_file(item: tuple[str, int, int]) -> tuple[str, dict[str, Any] | None]:
    path_str, mtime_ns, size = item
    path = Path(path_str)
    ext = path.suffix.lower()
    try:
        if ext in IMAGE_EXTS:
            with Image.open(path) as img:
                data = _analyse_image(img)
        elif ext in VIDEO_EXTS:
            frame = _extract_video_frame(path)
            if frame is None:
                return path_str, None
            with frame:
                data = _analyse_image(frame)
        else:
            return path_str, None
        data["m"] = mtime_ns
        data["s"] = size
        return path_str, data
    except Exception:
        return path_str, None


def index_directory(walls_dir: Path, cache_path: Path) -> tuple[int, int, int]:
    existing: dict[str, dict[str, Any]] = {}
    if cache_path.is_file():
        try:
            raw = json.loads(cache_path.read_text(encoding="utf-8"))
            if isinstance(raw, dict) and raw.get("version") == CACHE_VERSION:
                entries = raw.get("entries", {})
                if isinstance(entries, dict):
                    existing = entries
        except Exception:
            existing = {}

    current_files: dict[str, tuple[int, int]] = {}
    if walls_dir.is_dir():
        for root_dir, _dirs, files in os.walk(walls_dir, followlinks=True):
            for name in files:
                ext = os.path.splitext(name)[1].lower()
                if ext not in IMAGE_EXTS and ext not in VIDEO_EXTS:
                    continue
                full = os.path.join(root_dir, name)
                try:
                    st = os.stat(full)
                except OSError:
                    continue
                current_files[full] = (st.st_mtime_ns, st.st_size)

    updated: dict[str, dict[str, Any]] = {}
    to_process: list[tuple[str, int, int]] = []

    for full, (mtime_ns, size) in current_files.items():
        cached = existing.get(full)
        if cached and cached.get("m") == mtime_ns and cached.get("s") == size:
            updated[full] = cached
        else:
            to_process.append((full, mtime_ns, size))

    removed = len(set(existing.keys()) - set(current_files.keys()))
    indexed = 0

    if to_process:
        workers = min(8, max(2, os.cpu_count() or 4))
        with ThreadPoolExecutor(max_workers=workers) as pool:
            for full, data in pool.map(_process_file, to_process):
                if data is not None:
                    updated[full] = data
                    indexed += 1

    changed = indexed > 0 or removed > 0 or not cache_path.is_file()
    if changed:
        cache_path.parent.mkdir(parents=True, exist_ok=True)
        payload = json.dumps(
            {"version": CACHE_VERSION, "entries": updated},
            separators=(",", ":"),
        )
        fd, tmp_name = tempfile.mkstemp(dir=str(cache_path.parent), suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(payload)
            os.replace(tmp_name, cache_path)
        except Exception:
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
            raise

    return len(updated), indexed, removed


def main() -> int:
    parser = argparse.ArgumentParser(description="Index perceptual colours of local wallpapers")
    parser.add_argument("--dir", required=True, help="Wallpapers directory")
    parser.add_argument("--cache", required=True, help="Path to output JSON cache")
    args = parser.parse_args()

    total, indexed, removed = index_directory(Path(args.dir), Path(args.cache))
    print(json.dumps({"total": total, "indexed": indexed, "removed": removed}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
