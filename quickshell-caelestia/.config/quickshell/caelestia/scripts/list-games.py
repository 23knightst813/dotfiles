#!/usr/bin/env python3
"""Discover installed games and output them as JSON for the Caelestia launcher."""

from __future__ import annotations

import json
import os
import re
import shlex
import shutil
from pathlib import Path
from typing import Any

STEAM_TOOL_APPIDS = {
    "228980",   # Steamworks Common Redistributables
    "1070560",  # Steam Linux Runtime 1.0 (scout)
    "1391110",  # Steam Linux Runtime 2.0 (soldier)
    "1628350",  # Steam Linux Runtime 3.0 (sniper)
    "4183110",  # Steam Linux Runtime 4.0
    "1493710",  # Proton Experimental
    "2180100",  # Proton Hotfix
    "1826330",  # Steam Linux Runtime (sniper old)
    "1161040",  # Proton BattlEye Runtime
    "250820",   # SteamVR
}

STEAM_TOOL_NAME_RE = re.compile(
    r"^(Proton(\s|$)|Steam Linux Runtime\b|Steamworks Common Redistributables$|SteamVR$)",
    re.IGNORECASE,
)

EXCLUDED_DESKTOP_IDS = {
    "com.valvesoftware.steam",
    "steam",
    "com.heroicgameslauncher.hgl",
    "org.prismlauncher.prismlauncher",
    "net.lutris.lutris",
    "lutris",
    "com.usebottles.bottles",
    "r2modman-am",
    "r2modman",
}

EXCLUDED_DESKTOP_NAMES = {
    "steam",
    "heroic games launcher",
    "prism launcher",
    "lutris",
    "bottles",
    "r2modman",
}

KV_RE = re.compile(r'^\s*"([^"]+)"\s+"([^"]*)"\s*$')
DESKTOP_FIELD_CODES = {"%u", "%U", "%f", "%F", "%i", "%c", "%k"}


def path_to_uri(path: str | os.PathLike[str] | None) -> str:
    if not path:
        return ""
    p = Path(path)
    if p.is_file():
        return p.resolve().as_uri()
    return ""


def unique_real_dirs(candidates: list[Path]) -> list[Path]:
    seen: set[str] = set()
    result: list[Path] = []
    for c in candidates:
        if not c.exists():
            continue
        real = os.path.realpath(c)
        if real not in seen and os.path.isdir(real):
            seen.add(real)
            result.append(Path(real))
    return result


def parse_vdf_kv(text: str) -> list[tuple[str, str]]:
    pairs: list[tuple[str, str]] = []
    for line in text.splitlines():
        m = KV_RE.match(line)
        if m:
            pairs.append((m.group(1), m.group(2)))
    return pairs


def find_steam_image(steam_roots: list[Path], appid: str) -> str:
    preferred_names = [
        "header.jpg",
        "library_header.jpg",
        "library_600x900.jpg",
        "logo.png",
    ]
    legacy_names = [
        f"{appid}_header.jpg",
        f"{appid}_library_600x900.jpg",
        f"{appid}_icon.jpg",
    ]

    for root in steam_roots:
        cache_dir = root / "appcache" / "librarycache"
        app_dir = cache_dir / appid
        if app_dir.is_dir():
            for name in preferred_names:
                candidate = app_dir / name
                if candidate.is_file():
                    return path_to_uri(candidate)
            extras = [
                p
                for p in app_dir.iterdir()
                if p.is_file()
                and p.suffix.lower() in {".jpg", ".jpeg", ".png"}
                and p.name not in {"library_hero.jpg", "library_hero_blur.jpg"}
            ]
            if extras:
                extras.sort(key=lambda p: (-p.stat().st_size, p.name))
                return path_to_uri(extras[0])
        for name in legacy_names:
            candidate = cache_dir / name
            if candidate.is_file():
                return path_to_uri(candidate)
    return ""


def steam_launch_command(appid: str) -> list[str]:
    uri = f"steam://rungameid/{appid}"
    if shutil.which("xdg-open"):
        return ["xdg-open", uri]
    if shutil.which("steam"):
        return ["steam", uri]
    return ["flatpak", "run", "com.valvesoftware.Steam", uri]


def discover_steam() -> list[dict[str, Any]]:
    home = Path.home()
    roots = unique_real_dirs([
        home / ".var/app/com.valvesoftware.Steam/.local/share/Steam",
        home / ".local/share/Steam",
        home / ".steam/steam",
    ])
    if not roots:
        return []

    steamapps_candidates: list[Path] = []
    for root in roots:
        sa = root / "steamapps"
        steamapps_candidates.append(sa)
        vdf = sa / "libraryfolders.vdf"
        if vdf.is_file():
            try:
                for key, val in parse_vdf_kv(vdf.read_text(encoding="utf-8", errors="ignore")):
                    if key == "path" and val:
                        steamapps_candidates.append(Path(val) / "steamapps")
            except OSError:
                pass

    steamapps_dirs = unique_real_dirs(steamapps_candidates)
    seen_appids: set[str] = set()
    games: list[dict[str, Any]] = []

    for sa in steamapps_dirs:
        for manifest in sorted(sa.glob("appmanifest_*.acf")):
            try:
                kv = dict(parse_vdf_kv(manifest.read_text(encoding="utf-8", errors="ignore")))
            except OSError:
                continue

            appid = kv.get("appid", "").strip()
            name = kv.get("name", "").strip()
            if not appid or not name or appid in seen_appids:
                continue
            if appid in STEAM_TOOL_APPIDS or STEAM_TOOL_NAME_RE.match(name):
                continue

            try:
                last_played = int(kv.get("LastPlayed", "0") or "0")
            except ValueError:
                last_played = 0

            seen_appids.add(appid)
            image_roots = [sa.parent, *roots]
            games.append({
                "id": f"steam:{appid}",
                "name": name,
                "source": "Steam",
                "keywords": f"{name.lower()} steam {appid}",
                "image": find_steam_image(image_roots, appid),
                "iconName": "com.valvesoftware.Steam",
                "lastPlayed": last_played,
                "command": steam_launch_command(appid),
            })
    return games


def parse_simple_ini_section(path: Path, section: str | None = None) -> dict[str, str]:
    values: dict[str, str] = {}
    current_section: str | None = None
    for raw_line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or line.startswith(";"):
            continue
        if line.startswith("[") and line.endswith("]"):
            current_section = line[1:-1].strip()
            continue
        if section is not None and current_section != section:
            continue
        if "=" in line:
            k, v = line.split("=", 1)
            k = k.strip()
            if k not in values:
                values[k] = v.strip()
    return values


def discover_prism() -> list[dict[str, Any]]:
    home = Path.home()
    roots = unique_real_dirs([
        home / ".local/share/PrismLauncher",
        home / ".var/app/org.prismlauncher.PrismLauncher/data/PrismLauncher",
    ])
    if not roots:
        return []

    has_native = bool(shutil.which("prismlauncher"))
    seen_ids: set[str] = set()
    games: list[dict[str, Any]] = []

    for root in roots:
        inst_root = root / "instances"
        if not inst_root.is_dir():
            continue
        for inst in sorted(inst_root.iterdir()):
            if not inst.is_dir():
                continue
            cfg = inst / "instance.cfg"
            if not cfg.is_file():
                continue
            inst_id = inst.name
            if inst_id in seen_ids:
                continue
            try:
                data = parse_simple_ini_section(cfg, "General")
                if not data:
                    data = parse_simple_ini_section(cfg, None)
            except OSError:
                continue

            raw_name = data.get("name", inst_id).strip() or inst_id
            display_name = raw_name if "minecraft" in raw_name.lower() else f"Minecraft ({raw_name})"

            try:
                last_played = int(float(data.get("lastLaunchTime", "0") or "0"))
            except ValueError:
                last_played = 0
            if last_played > 10**11:
                last_played //= 1000

            icon_key = data.get("iconKey", "").strip()
            image = ""
            if icon_key and icon_key != "default":
                icons_dir = root / "icons"
                for ext in (".png", ".svg", ".jpg", ".jpeg", ".webp"):
                    cand = icons_dir / f"{icon_key}{ext}"
                    if cand.is_file():
                        image = path_to_uri(cand)
                        break

            command = (
                ["prismlauncher", "-l", inst_id]
                if has_native
                else ["flatpak", "run", "org.prismlauncher.PrismLauncher", "-l", inst_id]
            )

            seen_ids.add(inst_id)
            games.append({
                "id": f"prism:{inst_id}",
                "name": display_name,
                "source": "Prism Launcher",
                "keywords": f"{display_name.lower()} {inst_id.lower()} minecraft mc prism",
                "image": image,
                "iconName": "org.prismlauncher.PrismLauncher",
                "lastPlayed": last_played,
                "command": command,
            })
    return games


def heroic_launch_command(runner: str, app_name: str) -> list[str]:
    uri = f"heroic://launch/{runner}/{app_name}"
    if shutil.which("xdg-open"):
        return ["xdg-open", uri]
    return ["flatpak", "run", "com.heroicgameslauncher.hgl", uri]


def load_json(path: Path) -> Any:
    if not path.is_file():
        return None
    return json.loads(path.read_text(encoding="utf-8", errors="ignore"))


def heroic_library_map(path: Path) -> dict[str, dict[str, Any]]:
    meta: dict[str, dict[str, Any]] = {}
    data = load_json(path)
    items: list[Any] = []
    if isinstance(data, dict):
        if isinstance(data.get("library"), list):
            items = data["library"]
        elif isinstance(data.get("games"), list):
            items = data["games"]
        else:
            items = list(data.values())
    elif isinstance(data, list):
        items = data
    for item in items:
        if isinstance(item, dict):
            key = item.get("app_name") or item.get("id")
            if key:
                meta[str(key)] = item
    return meta


def heroic_local_image(entry: dict[str, Any]) -> str:
    for field in ("art_cover", "art_square", "art_logo", "icon"):
        val = entry.get(field)
        if isinstance(val, str) and val.startswith("/"):
            uri = path_to_uri(val)
            if uri:
                return uri
    return ""


def discover_heroic() -> list[dict[str, Any]]:
    home = Path.home()
    roots = unique_real_dirs([
        home / ".var/app/com.heroicgameslauncher.hgl/config/heroic",
        home / ".config/heroic",
    ])
    if not roots:
        return []

    seen: set[str] = set()
    games: list[dict[str, Any]] = []

    store_specs = [
        ("legendary", "Heroic (Epic)", "legendaryConfig/legendary/installed.json", "store_cache/legendary_library.json"),
        ("gog", "Heroic (GOG)", "gog_store/installed.json", "store_cache/gog_library.json"),
        ("nile", "Heroic (Amazon)", "nile_config/nile/installed.json", "store_cache/nile_library.json"),
    ]

    for root in roots:
        for runner, source_label, installed_rel, lib_rel in store_specs:
            try:
                installed = load_json(root / installed_rel)
                if not installed:
                    continue
                meta_map = heroic_library_map(root / lib_rel)
                entries: list[tuple[str, dict[str, Any]]] = []
                if isinstance(installed, dict):
                    if isinstance(installed.get("installed"), list):
                        for item in installed["installed"]:
                            if isinstance(item, dict):
                                app_id = str(item.get("appName") or item.get("app_name") or item.get("id") or "")
                                if app_id:
                                    entries.append((app_id, item))
                    else:
                        for app_id, item in installed.items():
                            if isinstance(item, dict):
                                entries.append((str(app_id), item))
                elif isinstance(installed, list):
                    for item in installed:
                        if isinstance(item, dict):
                            app_id = str(item.get("appName") or item.get("app_name") or item.get("id") or "")
                            if app_id:
                                entries.append((app_id, item))

                for app_name, item in entries:
                    gid = f"heroic:{runner}:{app_name}"
                    if gid in seen:
                        continue
                    meta = meta_map.get(app_name, {})
                    title = str(item.get("title") or meta.get("title") or app_name).strip()
                    if not title:
                        continue
                    seen.add(gid)
                    games.append({
                        "id": gid,
                        "name": title,
                        "source": source_label,
                        "keywords": f"{title.lower()} heroic {runner} {app_name.lower()}",
                        "image": heroic_local_image(meta) or heroic_local_image(item),
                        "iconName": "com.heroicgameslauncher.hgl",
                        "lastPlayed": 0,
                        "command": heroic_launch_command(runner, app_name),
                    })
            except Exception:
                continue

        # Sideloaded apps
        try:
            sideload = load_json(root / "sideload_apps/library.json")
            raw_list = sideload.get("games", []) if isinstance(sideload, dict) else (sideload if isinstance(sideload, list) else [])
            for item in raw_list:
                if not isinstance(item, dict):
                    continue
                app_name = str(item.get("app_name") or "").strip()
                title = str(item.get("title") or app_name).strip()
                install = item.get("install") if isinstance(item.get("install"), dict) else {}
                executable = str(install.get("executable") or "")
                is_installed = bool(item.get("is_installed")) or (executable and os.path.exists(executable))
                if not app_name or not title or not is_installed:
                    continue
                gid = f"heroic:sideload:{app_name}"
                if gid in seen:
                    continue
                seen.add(gid)
                games.append({
                    "id": gid,
                    "name": title,
                    "source": "Heroic",
                    "keywords": f"{title.lower()} heroic sideload {app_name.lower()}",
                    "image": heroic_local_image(item),
                    "iconName": "com.heroicgameslauncher.hgl",
                    "lastPlayed": 0,
                    "command": heroic_launch_command("sideload", app_name),
                })
        except Exception:
            continue

    return games


def discover_desktop_games() -> list[dict[str, Any]]:
    home = Path.home()
    dirs = [
        home / ".local/share/applications",
        home / ".local/share/flatpak/exports/share/applications",
        Path("/usr/share/applications"),
    ]
    has_gtk_launch = bool(shutil.which("gtk-launch"))
    seen_ids: set[str] = set()
    games: list[dict[str, Any]] = []

    for directory in dirs:
        if not directory.is_dir():
            continue
        for desktop_file in sorted(directory.glob("*.desktop")):
            desktop_id = desktop_file.stem
            if desktop_id in seen_ids:
                continue
            seen_ids.add(desktop_id)

            if desktop_id.lower() in EXCLUDED_DESKTOP_IDS:
                continue
            try:
                entry = parse_simple_ini_section(desktop_file, "Desktop Entry")
            except OSError:
                continue
            if not entry:
                continue
            if entry.get("Type", "Application") != "Application":
                continue
            if entry.get("NoDisplay", "").lower() == "true" or entry.get("Hidden", "").lower() == "true":
                continue

            categories = {c.strip() for c in entry.get("Categories", "").split(";") if c.strip()}
            if "Game" not in categories:
                continue

            name = entry.get("Name", "").strip()
            exec_line = entry.get("Exec", "").strip()
            if not name or not exec_line:
                continue
            if name.lower() in EXCLUDED_DESKTOP_NAMES:
                continue
            if "steam://rungameid/" in exec_line:
                continue

            if has_gtk_launch:
                command = ["gtk-launch", desktop_id]
            else:
                try:
                    parts = shlex.split(exec_line)
                except ValueError:
                    continue
                command = [p.replace("%%", "%") for p in parts if p not in DESKTOP_FIELD_CODES]
                if not command:
                    continue

            icon = entry.get("Icon", "").strip()
            image = ""
            icon_name = icon
            if icon.startswith("/") and os.path.isfile(icon):
                image = path_to_uri(icon)
                icon_name = ""

            kw_extra = entry.get("Keywords", "").replace(";", " ").lower()
            games.append({
                "id": f"desktop:{desktop_id}",
                "name": name,
                "source": "Game",
                "keywords": f"{name.lower()} {desktop_id.lower()} {kw_extra}".strip(),
                "image": image,
                "iconName": icon_name,
                "lastPlayed": 0,
                "command": command,
            })

    return games


def main() -> None:
    all_games: list[dict[str, Any]] = []
    all_games.extend(discover_steam())
    all_games.extend(discover_prism())
    all_games.extend(discover_heroic())
    all_games.extend(discover_desktop_games())
    all_games.sort(key=lambda g: (-int(g.get("lastPlayed", 0)), str(g.get("name", "")).lower()))
    print(json.dumps(all_games, ensure_ascii=False))


if __name__ == "__main__":
    main()
