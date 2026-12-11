#!/usr/bin/env python3
"""Sync the active Caelestia colour scheme to ZapFast and Spotifast custom themes."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SCHEME_STATE = Path.home() / ".local/state/caelestia/scheme.json"

ZAPFAST_CONFIG_DIR = Path.home() / ".var/app/rocks.zapfast.ZapFast/config/zapfast"
ZAPFAST_THEME_FILE = ZAPFAST_CONFIG_DIR / "themes/Caelestia.json"

SPOTIFAST_CONFIG_DIR = Path.home() / ".var/app/rocks.spotifast.Spotifast/config/spotifast"
SPOTIFAST_THEME_FILE = SPOTIFAST_CONFIG_DIR / "themes/Caelestia.json"


def _hex(value: str) -> str:
    value = value.strip().lstrip("#")
    return f"#{value.lower()}"


def _parse_rgb(value: str) -> tuple[int, int, int]:
    h = value.strip().lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def _mix(a: str, b: str, ratio: float) -> str:
    r1, g1, b1 = _parse_rgb(a)
    r2, g2, b2 = _parse_rgb(b)
    r = round(r1 + (r2 - r1) * ratio)
    g = round(g1 + (g2 - g1) * ratio)
    bl = round(b1 + (b2 - b1) * ratio)
    return f"#{r:02x}{g:02x}{bl:02x}"


def _load_scheme() -> tuple[str, dict[str, str]] | None:
    env_mode = os.environ.get("SCHEME_MODE")
    env_colours = os.environ.get("SCHEME_COLOURS")
    if env_mode and env_colours:
        try:
            colours = json.loads(env_colours)
            if isinstance(colours, dict) and colours:
                return env_mode, colours
        except Exception:
            pass

    if not SCHEME_STATE.is_file():
        return None

    try:
        data = json.loads(SCHEME_STATE.read_text(encoding="utf-8"))
        mode = str(data.get("mode", "dark"))
        colours = data.get("colours", {})
        if isinstance(colours, dict) and colours:
            return mode, colours
    except Exception:
        return None
    return None


def _build_base_colors(mode: str, c: dict[str, str]) -> dict[str, str]:
    is_light = mode == "light"

    window = _hex(c.get("surface") or c.get("background") or ("eff1f5" if is_light else "0e0e0e"))
    panel = _hex(c.get("surfaceContainerLow") or _mix(window, c.get("onSurface", "ffffff"), 0.04))
    surface = _hex(c.get("surfaceContainer") or _mix(window, c.get("onSurface", "ffffff"), 0.08))
    surface_hover = _hex(c.get("surfaceContainerHigh") or _mix(window, c.get("onSurface", "ffffff"), 0.13))
    surface_active = _hex(c.get("surfaceContainerHighest") or _mix(window, c.get("onSurface", "ffffff"), 0.18))
    outline = _hex(c.get("outlineVariant") or c.get("outline") or ("ced1d9" if is_light else "414356"))

    text = _hex(c.get("onSurface") or c.get("onBackground") or ("1c1c1e" if is_light else "e6e6e6"))
    secondary = _hex(c.get("onSurfaceVariant") or _mix(window, text, 0.70))
    dim = _hex(c.get("outline") or _mix(window, text, 0.48))

    accent = _hex(c.get("primary") or ("1e66f5" if is_light else "89b4fa"))
    accent_hover = _mix(accent, text, 0.12)
    on_accent = _hex(c.get("onPrimary") or window)

    danger = _hex(c.get("error") or ("d20f39" if is_light else "f38ba8"))
    warning = _hex(c.get("yellow") or c.get("tertiary") or ("df8e1d" if is_light else "f9e2af"))

    return {
        "window": window,
        "panel": panel,
        "surface": surface,
        "surface_hover": surface_hover,
        "surface_active": surface_active,
        "outline": outline,
        "text": text,
        "secondary": secondary,
        "dim": dim,
        "accent": accent,
        "accent_hover": accent_hover,
        "on_accent": on_accent,
        "danger": danger,
        "warning": warning,
    }


def _build_spotifast_palette(mode: str, c: dict[str, str]) -> dict[str, object]:
    return {
        "base": "light" if mode == "light" else "dark",
        "colors": _build_base_colors(mode, c),
    }


def _build_zapfast_palette(mode: str, c: dict[str, str]) -> dict[str, object]:
    is_light = mode == "light"
    colors = _build_base_colors(mode, c)
    # Keep outgoing chat bubbles clearly tinted while preserving high contrast with `text`
    bubble_out = _mix(colors["window"], colors["accent"], 0.16 if is_light else 0.28)
    read_tick = _hex(c.get("blue") or c.get("primary") or colors["accent"])

    colors.update(
        {
            "chat": colors["window"],
            "bubble_in": colors["surface"],
            "bubble_out": bubble_out,
            "link": colors["accent"],
            "read": read_tick,
        }
    )
    return {
        "base": "light" if is_light else "dark",
        "colors": colors,
    }


def _atomic_write(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=str(path.parent), suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(content)
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def _reload_flatpak_themes(app_id: str, command: str) -> None:
    if not shutil.which("flatpak"):
        return
    try:
        subprocess.run(
            ["flatpak", "run", f"--command={command}", app_id, "reload-themes"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
            check=False,
        )
    except Exception:
        pass


def main() -> int:
    scheme = _load_scheme()
    if scheme is None:
        return 0

    mode, colours = scheme

    if ZAPFAST_CONFIG_DIR.is_dir():
        payload = json.dumps(_build_zapfast_palette(mode, colours), indent=2) + "\n"
        _atomic_write(ZAPFAST_THEME_FILE, payload)
        _reload_flatpak_themes("rocks.zapfast.ZapFast", "zapfast")

    if SPOTIFAST_CONFIG_DIR.is_dir():
        payload = json.dumps(_build_spotifast_palette(mode, colours), indent=2) + "\n"
        _atomic_write(SPOTIFAST_THEME_FILE, payload)
        _reload_flatpak_themes("rocks.spotifast.Spotifast", "spotifast")

    return 0


if __name__ == "__main__":
    sys.exit(main())
