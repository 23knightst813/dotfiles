#!/usr/bin/env python3
"""
Void Linux & Caelestia safe update helper for the Nexus Updates page.

Supports:
  - check                     : Read-only parallel check across Void (xbps),
                                Caelestia Shell, Caelestia Dots, Caelestia CLI,
                                and ~/dotfiles symlink protection status.
  - update <target>           : NDJSON streaming updater for:
                                all | void | dots | cli | shell | apps
  - interactive-cli [target]  : Interactive terminal UI for `foot`, supporting
                                fingerprint or password sudo + IPC UI refresh.
  - restore-backup <path>     : Restore a timestamped backup archive.
  - self-test                 : Isolated /tmp unit test of 3-way merge & rollback.
"""

from __future__ import annotations

import concurrent.futures
import datetime as dt
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

HOME = Path.home()
DOTFILES_DIR = HOME / "dotfiles"
SHELL_LOCAL_DIR = (
    DOTFILES_DIR / "quickshell-caelestia" / ".config" / "quickshell" / "caelestia"
)
DOTS_LOCAL_DIR = HOME / ".local" / "share" / "caelestia"
CLI_PYTHON = Path("/opt/caelestia-cli/bin/python3")
SHELL_VERSION_BIN = Path("/usr/lib/caelestia/version")
COMPONENTS_DIR = Path("/usr/share/caelestia/components")

CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME", str(HOME / ".cache"))) / "caelestia"
SHELL_MIRROR_DIR = CACHE_ROOT / "upstream-shell.git"
CLI_MIRROR_DIR = CACHE_ROOT / "upstream-cli.git"
LIB_MIRROR_DIR = CACHE_ROOT / "upstream-lib.git"
BACKUP_DIR = CACHE_ROOT / "backups"
APP_UPDATES_HISTORY_FILE = CACHE_ROOT / "app-updates-history.json"
MAX_APP_HISTORY = 30

SHELL_REPO_URL = "https://github.com/caelestia-dots/shell.git"
CLI_REPO_URL = "https://github.com/caelestia-dots/cli.git"
LIB_REPO_URL = "https://github.com/caelestia-dots/lib.git"
DOTS_REPO_URL = "https://github.com/caelestia-dots/caelestia.git"

HYPR_ABI_PACKAGES = (
    "hyprland",
    "aquamarine",
    "hyprutils",
    "hyprgraphics",
    "hyprlang",
    "hyprcursor",
)

SHELL_RUNTIME_PREFIXES = (
    "components/",
    "daemons/",
    "modules/",
    "services/",
    "utils/",
    "assets/",
)
SHELL_RUNTIME_FILES = ("shell.qml",)

MAX_BACKUPS = 15


# ---------------------------------------------------------------------------
# Subprocess & NDJSON helpers
# ---------------------------------------------------------------------------


def run_cmd(
    cmd: List[str],
    cwd: Optional[Path] = None,
    timeout: int = 120,
    env: Optional[Dict[str, str]] = None,
) -> subprocess.CompletedProcess[str]:
    merged_env = os.environ.copy()
    merged_env.setdefault("LC_ALL", "C")
    if env:
        merged_env.update(env)
    return subprocess.run(
        cmd,
        cwd=str(cwd) if cwd else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
        env=merged_env,
    )


def run_cmd_bytes(
    cmd: List[str],
    cwd: Optional[Path] = None,
    timeout: int = 60,
) -> Tuple[int, bytes, str]:
    proc = subprocess.run(
        cmd,
        cwd=str(cwd) if cwd else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=timeout,
    )
    return proc.returncode, proc.stdout, proc.stderr.decode("utf-8", errors="replace")


def stream_process(
    cmd: List[str],
    on_line: Callable[[str], None],
    cwd: Optional[Path] = None,
    env: Optional[Dict[str, str]] = None,
) -> int:
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    proc = subprocess.Popen(
        cmd,
        cwd=str(cwd) if cwd else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
        env=merged_env,
    )
    assert proc.stdout is not None
    for raw_line in proc.stdout:
        line = raw_line.rstrip("\r\n")
        if line:
            on_line(line)
    return proc.wait()


def emit_ndjson(payload: Dict[str, Any]) -> None:
    print(json.dumps(payload, ensure_ascii=False), flush=True)


def human_bytes(num_bytes: int) -> str:
    val = float(max(0, num_bytes))
    for unit in ("B", "KiB", "MiB", "GiB"):
        if val < 1024.0 or unit == "GiB":
            return f"{val:.1f} {unit}" if unit != "B" else f"{int(val)} B"
        val /= 1024.0
    return f"{val:.1f} GiB"


def ensure_git_mirror(mirror_dir: Path, url: str) -> Optional[str]:
    """Ensure a blobless bare git mirror exists and is fetched up to date."""
    CACHE_ROOT.mkdir(parents=True, exist_ok=True)
    if not (mirror_dir / "HEAD").exists():
        if mirror_dir.exists():
            shutil.rmtree(mirror_dir, ignore_errors=True)
        res = run_cmd(
            ["git", "clone", "--bare", "--filter=blob:none", url, str(mirror_dir)],
            timeout=120,
        )
        if res.returncode != 0:
            return (res.stderr or res.stdout or f"Failed to clone {url}").strip()
        return None

    res = run_cmd(
        [
            "git",
            "-C",
            str(mirror_dir),
            "fetch",
            "--prune",
            "origin",
            "+refs/heads/*:refs/heads/*",
            "+refs/tags/*:refs/tags/*",
        ],
        timeout=90,
    )
    if res.returncode != 0:
        return (res.stderr or res.stdout or f"Failed to fetch {url}").strip()
    return None


def resolve_git_rev(repo_dir: Path, rev_spec: str) -> Optional[str]:
    res = run_cmd(["git", "-C", str(repo_dir), "rev-parse", "--verify", f"{rev_spec}^{{commit}}"])
    if res.returncode == 0:
        return res.stdout.strip()
    return None


def git_rev_list_count(repo_dir: Path, range_spec: str) -> int:
    res = run_cmd(["git", "-C", str(repo_dir), "rev-list", "--count", range_spec])
    if res.returncode == 0 and res.stdout.strip().isdigit():
        return int(res.stdout.strip())
    return 0


def read_component_manifest(name: str) -> Tuple[str, str]:
    """Read (version, git_revision) from /usr/share/caelestia/components/<name>.ini."""
    manifest = COMPONENTS_DIR / f"{name}.ini"
    if not manifest.is_file():
        return "", ""
    version = ""
    git_rev = ""
    try:
        for raw in manifest.read_text(encoding="utf-8", errors="replace").splitlines():
            line = raw.strip()
            if line.startswith("Version="):
                version = line.split("=", 1)[1].strip()
            elif line.startswith("GitRevision="):
                git_rev = line.split("=", 1)[1].strip()
    except OSError:
        return "", ""
    return version, git_rev


def check_hyprpm_status() -> Dict[str, Any]:
    """Detect whether hyprpm plugins have outdated headers for the installed Hyprland ABI."""
    hyprpm_bin = shutil.which("hyprpm")
    if not hyprpm_bin:
        return {"available": False, "outdated": False, "pluginCount": 0, "reason": ""}

    user = os.environ.get("USER") or HOME.name
    cache_dir = Path("/var/cache/hyprpm") / user
    state_file = cache_dir / "state.toml"
    if not cache_dir.is_dir():
        return {"available": True, "outdated": False, "pluginCount": 0, "reason": ""}

    enabled_plugins = 0
    for plugin_state in cache_dir.glob("*/state.toml"):
        if plugin_state == state_file:
            continue
        try:
            content = plugin_state.read_text(encoding="utf-8", errors="replace")
            if re.search(r"^\s*enabled\s*=\s*true\b", content, re.MULTILINE):
                enabled_plugins += 1
        except OSError:
            continue

    if enabled_plugins == 0:
        return {"available": True, "outdated": False, "pluginCount": 0, "reason": ""}

    built_hash = ""
    state_mtime = 0.0
    if state_file.is_file():
        try:
            state_mtime = state_file.stat().st_mtime
            content = state_file.read_text(encoding="utf-8", errors="replace")
            m = re.search(r"^\s*hash\s*=\s*['\"]([^'\"]+)['\"]", content, re.MULTILINE)
            if m:
                built_hash = m.group(1).strip()
        except OSError:
            pass

    current_abi = ""
    hv = run_cmd(["hyprctl", "version"])
    if hv.returncode == 0:
        m_abi = re.search(r"Version ABI string:\s*(\S+)", hv.stdout)
        if m_abi:
            current_abi = m_abi.group(1).strip()

    if built_hash and current_abi and built_hash != current_abi:
        return {
            "available": True,
            "outdated": True,
            "pluginCount": enabled_plugins,
            "reason": "Hyprland ABI changed since hyprpm last built plugins",
        }

    if not built_hash:
        return {
            "available": True,
            "outdated": True,
            "pluginCount": enabled_plugins,
            "reason": "hyprpm headers state missing",
        }

    # Check if hyprland package was updated after hyprpm state.toml was written
    q_res = run_cmd(["xbps-query", "-p", "install-date", "hyprland"])
    if q_res.returncode == 0 and state_mtime > 0:
        m_dt = re.match(r"^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})", q_res.stdout.strip())
        if m_dt:
            try:
                inst_ts = (
                    dt.datetime.strptime(m_dt.group(1), "%Y-%m-%d %H:%M")
                    .replace(tzinfo=dt.timezone.utc)
                    .timestamp()
                )
                # 120s grace window for package install-date rounding
                if inst_ts > state_mtime + 120:
                    return {
                        "available": True,
                        "outdated": True,
                        "pluginCount": enabled_plugins,
                        "reason": "Hyprland package updated after last hyprpm build",
                    }
            except ValueError:
                pass

    return {"available": True, "outdated": False, "pluginCount": enabled_plugins, "reason": ""}


def parse_commit_tag(subject: str) -> str:
    m = re.match(r"^([a-zA-Z]+)(?:\([^)]*\))?!?:", subject.strip())
    if m:
        tag = m.group(1).lower()
        if tag in ("feat", "fix", "perf", "refactor", "chore", "ci", "docs", "sync", "style"):
            return tag
    return "commit"


def get_commit_list(repo_dir: Path, range_spec: str, limit: int = 30) -> List[Dict[str, Any]]:
    res = run_cmd(
        [
            "git",
            "-C",
            str(repo_dir),
            "log",
            f"-n{limit}",
            "--format=%H%x1f%h%x1f%s%x1f%cr%x1f%ct",
            range_spec,
        ]
    )
    if res.returncode != 0:
        return []
    commits: List[Dict[str, Any]] = []
    for line in res.stdout.splitlines():
        parts = line.split("\x1f")
        if len(parts) >= 5:
            try:
                ts = int(parts[4])
            except ValueError:
                ts = 0
            commits.append(
                {
                    "hash": parts[0],
                    "shortHash": parts[1],
                    "subject": parts[2],
                    "relTime": parts[3],
                    "timestamp": ts,
                    "tag": parse_commit_tag(parts[2]),
                }
            )
    return commits


# ---------------------------------------------------------------------------
# Symlink & Custom-Config Protection Audit
# ---------------------------------------------------------------------------


def check_protection_status() -> Dict[str, Any]:
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    expected_links: List[Tuple[str, Path, Path]] = [
        (
            "Quickshell Caelestia UI",
            HOME / ".config" / "quickshell" / "caelestia",
            SHELL_LOCAL_DIR,
        ),
        (
            "Caelestia shell.json",
            HOME / ".config" / "caelestia" / "shell.json",
            DOTFILES_DIR / "caelestia" / ".config" / "caelestia" / "shell.json",
        ),
        (
            "Caelestia cli.json",
            HOME / ".config" / "caelestia" / "cli.json",
            DOTFILES_DIR / "caelestia" / ".config" / "caelestia" / "cli.json",
        ),
        (
            "Caelestia config.json",
            HOME / ".config" / "caelestia" / "config.json",
            DOTFILES_DIR / "caelestia" / ".config" / "caelestia" / "config.json",
        ),
        (
            "Hyprland shared binds (hypr-user.lua)",
            HOME / ".config" / "caelestia" / "hypr-user.lua",
            DOTFILES_DIR / "caelestia" / ".config" / "caelestia" / "hypr-user.lua",
        ),
        (
            "Hyprland variables (hypr-vars.lua)",
            HOME / ".config" / "caelestia" / "hypr-vars.lua",
            DOTFILES_DIR / "caelestia" / ".config" / "caelestia" / "hypr-vars.lua",
        ),
        (
            "Hyprland host config (hypr-host.lua)",
            HOME / ".config" / "caelestia" / "hypr-host.lua",
            DOTFILES_DIR / "hosts",
        ),
        (
            "Hyprland base config dir",
            HOME / ".config" / "hypr",
            DOTS_LOCAL_DIR / "hypr",
        ),
    ]

    checks: List[Dict[str, Any]] = []
    all_healthy = True
    for label, link_path, expected_prefix in expected_links:
        is_link = link_path.is_symlink()
        resolved = link_path.resolve() if link_path.exists() else Path("")
        exp_resolved = expected_prefix.resolve() if expected_prefix.exists() else expected_prefix
        ok = is_link and (
            resolved == exp_resolved or str(resolved).startswith(str(exp_resolved) + "/")
        )
        if not ok:
            all_healthy = False
        checks.append(
            {
                "label": label,
                "path": str(link_path),
                "target": str(resolved) if resolved != Path("") else "missing",
                "ok": ok,
            }
        )

    backups: List[Dict[str, Any]] = []
    for p in sorted(BACKUP_DIR.glob("*.tar.gz"), key=lambda f: f.stat().st_mtime, reverse=True)[:8]:
        st = p.stat()
        backups.append(
            {
                "name": p.name,
                "path": str(p),
                "size": human_bytes(st.st_size),
                "time": dt.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M"),
            }
        )

    return {
        "symlinksHealthy": all_healthy,
        "healthyCount": sum(1 for c in checks if c["ok"]),
        "totalChecks": len(checks),
        "checks": checks,
        "backupDir": str(BACKUP_DIR),
        "recentBackups": backups,
    }


# ---------------------------------------------------------------------------
# True 3-Way Merge & Atomic Backup/Rollback Engine
# ---------------------------------------------------------------------------


def is_shell_runtime_path(rel_path: str) -> bool:
    if rel_path in SHELL_RUNTIME_FILES:
        return True
    return any(rel_path.startswith(p) for p in SHELL_RUNTIME_PREFIXES)


def git_blob_bytes(repo_dir: Path, rev: str, rel_path: str) -> Optional[bytes]:
    rc, out, _ = run_cmd_bytes(["git", "-C", str(repo_dir), "show", f"{rev}:{rel_path}"])
    if rc == 0:
        return out
    return None


def git_merge_three_bytes(ours: bytes, base: bytes, theirs: bytes) -> Tuple[bool, bytes]:
    """
    Perform an in-memory 3-way merge using `git merge-file -p`.
    Returns (clean_merge, merged_bytes). Never touches target configs.
    """
    if b"\x00" in ours or b"\x00" in base or b"\x00" in theirs:
        if ours == theirs:
            return True, ours
        if ours == base:
            return True, theirs
        if theirs == base:
            return True, ours
        return False, ours

    with tempfile.TemporaryDirectory(prefix="caelestia-merge-") as tmp:
        tmp_p = Path(tmp)
        f_ours = tmp_p / "ours"
        f_base = tmp_p / "base"
        f_theirs = tmp_p / "theirs"
        f_ours.write_bytes(ours)
        f_base.write_bytes(base)
        f_theirs.write_bytes(theirs)

        rc, merged, _ = run_cmd_bytes(
            [
                "git",
                "merge-file",
                "-p",
                "-L",
                "custom",
                "-L",
                "base",
                "-L",
                "upstream",
                str(f_ours),
                str(f_base),
                str(f_theirs),
            ]
        )
        return (rc == 0), merged


class MergePlan:
    def __init__(self) -> None:
        self.clean: bool = True
        self.writes: Dict[str, bytes] = {}
        self.deletes: List[str] = []
        self.auto_merged: List[str] = []
        self.preserved_custom: List[str] = []
        self.conflicts: List[str] = []


def compute_three_way_plan(
    upstream_repo: Path,
    base_rev: str,
    target_rev: str,
    local_root: Path,
    path_filter: Optional[Callable[[str], bool]] = None,
) -> MergePlan:
    plan = MergePlan()
    if base_rev == target_rev:
        return plan

    diff_res = run_cmd(
        [
            "git",
            "-C",
            str(upstream_repo),
            "diff",
            "--name-status",
            "--no-renames",
            base_rev,
            target_rev,
        ]
    )
    if diff_res.returncode != 0:
        plan.clean = False
        plan.conflicts.append(f"git diff failed: {diff_res.stderr.strip()}")
        return plan

    for raw in diff_res.stdout.splitlines():
        if not raw.strip():
            continue
        parts = raw.split("\t", 1)
        if len(parts) != 2:
            continue
        status = parts[0].strip()
        rel_path = parts[1].strip()
        if path_filter and not path_filter(rel_path):
            continue

        local_file = local_root / rel_path
        local_exists = local_file.exists()

        if status.startswith("M"):
            base_b = git_blob_bytes(upstream_repo, base_rev, rel_path)
            theirs_b = git_blob_bytes(upstream_repo, target_rev, rel_path)
            if base_b is None or theirs_b is None:
                plan.clean = False
                plan.conflicts.append(rel_path)
                continue
            if not local_exists:
                # User intentionally removed file locally; keep it removed
                plan.preserved_custom.append(rel_path)
                continue
            ours_b = local_file.read_bytes()
            if ours_b == theirs_b:
                continue
            if ours_b == base_b:
                plan.writes[rel_path] = theirs_b
            else:
                ok, merged_b = git_merge_three_bytes(ours_b, base_b, theirs_b)
                if ok:
                    plan.writes[rel_path] = merged_b
                    plan.auto_merged.append(rel_path)
                else:
                    plan.clean = False
                    plan.conflicts.append(rel_path)

        elif status.startswith("A"):
            theirs_b = git_blob_bytes(upstream_repo, target_rev, rel_path)
            if theirs_b is None:
                plan.clean = False
                plan.conflicts.append(rel_path)
                continue
            if not local_exists:
                plan.writes[rel_path] = theirs_b
            else:
                ours_b = local_file.read_bytes()
                if ours_b != theirs_b:
                    # User already has a custom file at this exact path
                    plan.clean = False
                    plan.conflicts.append(rel_path)

        elif status.startswith("D"):
            if not local_exists:
                continue
            base_b = git_blob_bytes(upstream_repo, base_rev, rel_path)
            ours_b = local_file.read_bytes()
            if base_b is not None and ours_b == base_b:
                plan.deletes.append(rel_path)
            else:
                # User customized this file; do NOT delete their custom work
                plan.preserved_custom.append(rel_path)

    return plan


def create_backup_archive(
    component: str,
    local_root: Path,
    affected_paths: List[str],
    from_rev: str,
    to_rev: str,
) -> Path:
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    ts = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    archive_path = BACKUP_DIR / f"{component}-{ts}.tar.gz"

    existed_before: List[str] = []
    created_new: List[str] = []
    for rel in affected_paths:
        p = local_root / rel
        if p.exists():
            existed_before.append(rel)
        else:
            created_new.append(rel)

    manifest = {
        "component": component,
        "localRoot": str(local_root),
        "timestamp": ts,
        "fromRev": from_rev,
        "toRev": to_rev,
        "existedBefore": existed_before,
        "createdNew": created_new,
    }

    with tarfile.open(archive_path, "w:gz") as tf:
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", delete=False) as mf:
            json.dump(manifest, mf, indent=2)
            mf_path = Path(mf.name)
        try:
            tf.add(str(mf_path), arcname="manifest.json")
        finally:
            mf_path.unlink(missing_ok=True)

        for rel in existed_before:
            tf.add(str(local_root / rel), arcname=f"files/{rel}")

    # Prune oldest backups beyond MAX_BACKUPS
    all_archives = sorted(BACKUP_DIR.glob("*.tar.gz"), key=lambda f: f.stat().st_mtime, reverse=True)
    for old_archive in all_archives[MAX_BACKUPS:]:
        old_archive.unlink(missing_ok=True)

    return archive_path


def restore_backup_archive(archive_path: Path) -> Dict[str, Any]:
    if not archive_path.exists():
        return {"ok": False, "error": f"Backup not found: {archive_path}"}

    with tempfile.TemporaryDirectory(prefix="caelestia-restore-") as tmp:
        tmp_p = Path(tmp)
        with tarfile.open(archive_path, "r:gz") as tf:
            tf.extractall(tmp_p, filter="data")

        manifest = json.loads((tmp_p / "manifest.json").read_text(encoding="utf-8"))
        local_root = Path(manifest["localRoot"])

        for rel in manifest.get("createdNew", []):
            target = local_root / rel
            if target.exists():
                target.unlink()

        for rel in manifest.get("existedBefore", []):
            src = tmp_p / "files" / rel
            dst = local_root / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)

    return {"ok": True, "manifest": manifest}


def apply_merge_plan_atomically(
    component: str,
    local_root: Path,
    plan: MergePlan,
    from_rev: str,
    to_rev: str,
) -> Path:
    if not plan.clean:
        raise RuntimeError(f"Refusing to apply unclean merge plan: {plan.conflicts}")

    affected = sorted(set(plan.writes.keys()) | set(plan.deletes))
    backup_path = create_backup_archive(component, local_root, affected, from_rev, to_rev)

    try:
        for rel, content in plan.writes.items():
            dst = local_root / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            # Preserve executable mode if file existed or is under scripts/assets
            old_mode = dst.stat().st_mode if dst.exists() else None
            tmp_dst = dst.with_name(f".{dst.name}.tmp.{os.getpid()}")
            tmp_dst.write_bytes(content)
            if old_mode is not None:
                os.chmod(tmp_dst, old_mode)
            elif rel.endswith((".py", ".sh")):
                os.chmod(tmp_dst, 0o755)
            os.replace(tmp_dst, dst)

        for rel in plan.deletes:
            dst = local_root / rel
            if dst.exists():
                dst.unlink()
    except Exception:
        restore_backup_archive(backup_path)
        raise

    return backup_path


# ---------------------------------------------------------------------------
# Component Checkers
# ---------------------------------------------------------------------------


def detect_hyprland_version() -> Tuple[Tuple[int, int], str]:
    res = run_cmd(["xbps-query", "-p", "pkgver", "hyprland"])
    if res.returncode == 0 and res.stdout.strip():
        raw = res.stdout.strip()  # e.g. hyprland-0.56.2_5
        m = re.search(r"hyprland-(\d+)\.(\d+)(?:\.(\d+))?", raw)
        if m:
            major, minor = int(m.group(1)), int(m.group(2))
            ver_str = raw.replace("hyprland-", "")
            return (major, minor), ver_str

    res = run_cmd(["hyprctl", "version"])
    if res.returncode == 0:
        m = re.search(r"Hyprland\s+(\d+)\.(\d+)(?:\.(\d+))?", res.stdout)
        if m:
            major, minor = int(m.group(1)), int(m.group(2))
            patch = m.group(3) or "0"
            return (major, minor), f"{major}.{minor}.{patch}"

    return (0, 56), "0.56"


def check_void_updates() -> Dict[str, Any]:
    t0 = time.monotonic()
    res = run_cmd(["xbps-install", "-Mun"], timeout=90)
    stderr_lines = [
        ln.strip()
        for ln in res.stderr.splitlines()
        if ln.strip() and not ln.strip().startswith("SSL_connect")
    ]
    repo_warning = ""
    for ln in stderr_lines:
        if "failed to open repository" in ln or "ERROR:" in ln:
            repo_warning = ln.replace("ERROR: ", "")
            break

    if res.returncode != 0 and not res.stdout.strip() and res.returncode != 17:
        # Note: xbps-install returns 0 when up-to-date, or non-zero on fatal db error
        if "failed" in res.stderr.lower() and not repo_warning:
            return {
                "ok": False,
                "error": (res.stderr or res.stdout or "xbps-install -Mun failed").strip(),
                "pendingCount": 0,
                "totalDownloadBytes": 0,
                "totalDownloadHuman": "0 B",
                "packages": [],
                "repoWarning": repo_warning,
                "xbpsSelfUpdate": False,
                "hasKernelUpdate": False,
                "hasHyprlandUpdate": False,
            }

    raw_rows: List[Tuple[str, str, int]] = []
    for line in res.stdout.splitlines():
        parts = line.split()
        # Format: <pkgver> <action> <arch> <repo> <inst_size> <dl_size>
        if len(parts) >= 6:
            pkgver = parts[0]
            action = parts[1]
            try:
                dl_bytes = int(parts[5])
            except ValueError:
                dl_bytes = 0
            raw_rows.append((pkgver, action, dl_bytes))

    packages: List[Dict[str, Any]] = []
    total_dl = 0
    xbps_self = False
    has_kernel = False
    has_hyprland = False

    for pkgver, action, dl_bytes in raw_rows:
        total_dl += dl_bytes
        # Split pkgver into name + new_ver via regex matching xbps pkgver convention (<name>-<ver>_<rev>)
        m = re.match(r"^(.+)-([^-]+_\d+)$", pkgver)
        if m:
            name, new_ver = m.group(1), m.group(2)
        else:
            n_res = run_cmd(["xbps-uhelper", "getpkgname", pkgver])
            v_res = run_cmd(["xbps-uhelper", "getpkgversion", pkgver])
            name = n_res.stdout.strip() or pkgver
            new_ver = v_res.stdout.strip() or ""

        old_ver = ""
        q_res = run_cmd(["xbps-query", "-p", "pkgver", name])
        if q_res.returncode == 0 and q_res.stdout.strip():
            installed_pkgver = q_res.stdout.strip()
            if installed_pkgver.startswith(name + "-"):
                old_ver = installed_pkgver[len(name) + 1 :]

        if name == "xbps":
            xbps_self = True
        if name.startswith("linux") and not name.startswith("linux-headers"):
            has_kernel = True
        if name == "hyprland":
            has_hyprland = True

        packages.append(
            {
                "name": name,
                "pkgver": pkgver,
                "oldVersion": old_ver,
                "newVersion": new_ver,
                "action": action,
                "downloadBytes": dl_bytes,
                "downloadHuman": human_bytes(dl_bytes),
            }
        )

    hyprpm_status = check_hyprpm_status()
    return {
        "ok": True,
        "error": "",
        "pendingCount": len(packages),
        "totalDownloadBytes": total_dl,
        "totalDownloadHuman": human_bytes(total_dl),
        "packages": packages,
        "repoWarning": repo_warning,
        "xbpsSelfUpdate": xbps_self,
        "hasKernelUpdate": has_kernel,
        "hasHyprlandUpdate": has_hyprland,
        "hyprpmOutdated": bool(hyprpm_status.get("outdated")),
        "hyprpmPluginCount": int(hyprpm_status.get("pluginCount", 0)),
        "hyprpmReason": hyprpm_status.get("reason", ""),
        "checkMs": int((time.monotonic() - t0) * 1000),
    }


def count_custom_shell_files(mirror_dir: Path, base_rev: str) -> Tuple[int, int]:
    """Return (modified_upstream_count, added_custom_only_count) in SHELL_LOCAL_DIR."""
    if not SHELL_LOCAL_DIR.exists():
        return (0, 0)
    res = run_cmd(["git", "-C", str(mirror_dir), "ls-tree", "-r", base_rev])
    if res.returncode != 0:
        return (0, 0)

    upstream_blobs: Dict[str, str] = {}
    for line in res.stdout.splitlines():
        # <mode> blob <sha>\t<path>
        tab = line.split("\t", 1)
        if len(tab) != 2:
            continue
        rel_path = tab[1]
        if not is_shell_runtime_path(rel_path):
            continue
        meta = tab[0].split()
        if len(meta) >= 3:
            upstream_blobs[rel_path] = meta[2]

    modified = 0
    added = 0
    for root_dir, dirs, files in os.walk(SHELL_LOCAL_DIR):
        dirs[:] = [d for d in dirs if d not in (".git", "__pycache__")]
        for fname in files:
            if fname.endswith(".pyc"):
                continue
            full_p = Path(root_dir) / fname
            rel = full_p.relative_to(SHELL_LOCAL_DIR).as_posix()
            if not is_shell_runtime_path(rel):
                continue
            if rel not in upstream_blobs:
                added += 1
            else:
                ho = run_cmd(["git", "hash-object", str(full_p)])
                if ho.returncode == 0 and ho.stdout.strip() != upstream_blobs[rel]:
                    modified += 1
    return (modified, added)


def _detect_required_hyprland(repo_dir: Path, sha: str, subj: str) -> Optional[Tuple[int, int]]:
    """Parse commit subject (and body when Hyprland is mentioned) for minimum Hyprland X.Y."""
    patterns = (
        r"update\s+for\s+hyprland\s+v?(\d+)\.(\d+)",
        r"require[sd]?\s+hyprland\s+v?(\d+)\.(\d+)",
        r"migrate\s+(?:to|for)\s+hyprland\s+v?(\d+)\.(\d+)",
        r"bump[^.\n]{0,30}hyprland\s+v?(\d+)\.(\d+)",
        r"hyprland\s+v?(\d+)\.(\d+)\+",
    )
    texts = [subj]
    if "hyprland" in subj.lower() or re.search(r"^[a-z]+(?:\([^)]*\))?!:", subj):
        body_res = run_cmd(["git", "-C", str(repo_dir), "log", "-1", "--format=%B", sha])
        if body_res.returncode == 0 and body_res.stdout.strip():
            texts.append(body_res.stdout)
    for text in texts:
        for pat in patterns:
            m = re.search(pat, text, re.IGNORECASE)
            if m:
                return (int(m.group(1)), int(m.group(2)))
    return None


def check_lib_updates() -> Dict[str, Any]:
    current_ver, current_rev = read_component_manifest("caelestia-lib")
    if not current_rev:
        return {
            "ok": True,
            "installed": False,
            "error": "",
            "currentVersion": "",
            "currentRev": "",
            "shortCurrentRev": "",
            "latestRev": "",
            "shortLatestRev": "",
            "commitsBehind": 0,
            "commits": [],
        }

    err = ensure_git_mirror(LIB_MIRROR_DIR, LIB_REPO_URL)
    if err:
        return {
            "ok": False,
            "installed": True,
            "error": err,
            "currentVersion": current_ver,
            "currentRev": current_rev,
            "shortCurrentRev": current_rev[:7],
            "latestRev": "",
            "shortLatestRev": "",
            "commitsBehind": 0,
            "commits": [],
        }

    latest_rev = resolve_git_rev(LIB_MIRROR_DIR, "refs/heads/main") or current_rev
    behind = git_rev_list_count(LIB_MIRROR_DIR, f"{current_rev}..{latest_rev}") if current_rev != latest_rev else 0
    commits = get_commit_list(LIB_MIRROR_DIR, f"{current_rev}..{latest_rev}") if behind > 0 else []
    return {
        "ok": True,
        "installed": True,
        "error": "",
        "currentVersion": current_ver,
        "currentRev": current_rev,
        "shortCurrentRev": current_rev[:7],
        "latestRev": latest_rev,
        "shortLatestRev": latest_rev[:7],
        "commitsBehind": behind,
        "commits": commits,
    }


def check_shell_updates() -> Dict[str, Any]:
    hypr_tuple, hypr_str = detect_hyprland_version()

    current_ver, current_rev = read_component_manifest("caelestia-shell")
    if not current_ver:
        current_ver = "unknown"
    if not current_rev and SHELL_VERSION_BIN.exists():
        vres = run_cmd([str(SHELL_VERSION_BIN)])
        if vres.returncode == 0:
            for ln in vres.stdout.splitlines():
                if ln.startswith("Version:"):
                    current_ver = ln.split(":", 1)[1].strip()
                elif ln.startswith("Git revision:"):
                    current_rev = ln.split(":", 1)[1].strip()

    if not current_rev:
        return {
            "ok": False,
            "error": "Could not determine installed caelestia-shell git revision",
            "currentVersion": current_ver,
            "currentRev": "",
            "shortCurrentRev": "",
            "targetRev": "",
            "shortTargetRev": "",
            "latestUpstreamRev": "",
            "commitsBehind": 0,
            "gatedCommitsCount": 0,
            "gatedReason": "",
            "gatedRequiredHyprland": "",
            "hyprlandVersion": hypr_str,
            "modifiedCustomCount": 0,
            "addedCustomCount": 0,
            "customFileCount": 0,
            "mergeClean": True,
            "autoMergedFiles": [],
            "conflictFiles": [],
            "commits": [],
            "gatedCommits": [],
        }

    err = ensure_git_mirror(SHELL_MIRROR_DIR, SHELL_REPO_URL)
    if err:
        return {
            "ok": False,
            "error": err,
            "currentVersion": current_ver,
            "currentRev": current_rev,
            "shortCurrentRev": current_rev[:7],
            "targetRev": current_rev,
            "shortTargetRev": current_rev[:7],
            "latestUpstreamRev": "",
            "commitsBehind": 0,
            "gatedCommitsCount": 0,
            "gatedReason": "",
            "hyprlandVersion": hypr_str,
            "modifiedCustomCount": 0,
            "addedCustomCount": 0,
            "customFileCount": 0,
            "mergeClean": True,
            "autoMergedFiles": [],
            "conflictFiles": [],
            "commits": [],
            "gatedCommits": [],
        }

    latest_rev = resolve_git_rev(SHELL_MIRROR_DIR, "refs/heads/main") or current_rev

    # Scan commits oldest -> newest to enforce Hyprland version compatibility gate
    rev_list_res = run_cmd(
        [
            "git",
            "-C",
            str(SHELL_MIRROR_DIR),
            "log",
            "--reverse",
            "--format=%H%x1f%s",
            f"{current_rev}..{latest_rev}",
        ]
    )

    compatible_rev = current_rev
    gated_from_rev: Optional[str] = None
    gated_reason = ""
    gated_req_hypr = ""
    all_new_revs: List[Tuple[str, str]] = []

    if rev_list_res.returncode == 0:
        for line in rev_list_res.stdout.splitlines():
            if "\x1f" not in line:
                continue
            sha, subj = line.split("\x1f", 1)
            all_new_revs.append((sha, subj))

    for sha, subj in all_new_revs:
        req_ver = _detect_required_hyprland(SHELL_MIRROR_DIR, sha, subj)
        if not req_ver and hypr_tuple < (0, 57):
            # Secondary safety check: inspect services/Hypr.qml if touched by this commit
            hypr_blob = git_blob_bytes(SHELL_MIRROR_DIR, sha, "services/Hypr.qml")
            if hypr_blob and b"focusedWorkspace?.address" in hypr_blob:
                req_ver = (0, 57)

        if req_ver and req_ver > hypr_tuple:
            gated_from_rev = sha
            gated_req_hypr = f"{req_ver[0]}.{req_ver[1]}+"
            gated_reason = (
                f"Requires Hyprland {gated_req_hypr} (installed: {hypr_str})"
            )
            break
        compatible_rev = sha

    compatible_count = (
        git_rev_list_count(SHELL_MIRROR_DIR, f"{current_rev}..{compatible_rev}")
        if compatible_rev != current_rev
        else 0
    )
    gated_count = (
        git_rev_list_count(SHELL_MIRROR_DIR, f"{compatible_rev}..{latest_rev}")
        if gated_from_rev
        else 0
    )
    compatible_commits = (
        get_commit_list(SHELL_MIRROR_DIR, f"{current_rev}..{compatible_rev}")
        if compatible_count > 0
        else []
    )
    gated_commits = (
        get_commit_list(SHELL_MIRROR_DIR, f"{compatible_rev}..{latest_rev}")
        if gated_count > 0
        else []
    )

    mod_cnt, add_cnt = count_custom_shell_files(SHELL_MIRROR_DIR, current_rev)
    plan = compute_three_way_plan(
        SHELL_MIRROR_DIR,
        current_rev,
        compatible_rev,
        SHELL_LOCAL_DIR,
        path_filter=is_shell_runtime_path,
    )

    return {
        "ok": True,
        "error": "",
        "currentVersion": current_ver,
        "currentRev": current_rev,
        "shortCurrentRev": current_rev[:7],
        "targetRev": compatible_rev,
        "shortTargetRev": compatible_rev[:7],
        "latestUpstreamRev": latest_rev,
        "shortLatestUpstreamRev": latest_rev[:7],
        "commitsBehind": compatible_count,
        "gatedCommitsCount": gated_count,
        "gatedReason": gated_reason,
        "gatedRequiredHyprland": gated_req_hypr,
        "hyprlandVersion": hypr_str,
        "modifiedCustomCount": mod_cnt,
        "addedCustomCount": add_cnt,
        "customFileCount": mod_cnt + add_cnt,
        "mergeClean": plan.clean,
        "autoMergedFiles": plan.auto_merged,
        "conflictFiles": plan.conflicts,
        "commits": compatible_commits,
        "gatedCommits": gated_commits,
    }


def check_dots_updates() -> Dict[str, Any]:
    if not (DOTS_LOCAL_DIR / ".git").exists():
        return {
            "ok": False,
            "error": f"Dots repository not found at {DOTS_LOCAL_DIR}",
            "currentRev": "",
            "shortCurrentRev": "",
            "latestRev": "",
            "shortLatestRev": "",
            "branch": "",
            "commitsBehind": 0,
            "modifiedFiles": [],
            "mergeClean": True,
            "conflictFiles": [],
            "commits": [],
        }

    branch_res = run_cmd(["git", "-C", str(DOTS_LOCAL_DIR), "symbolic-ref", "--short", "-q", "HEAD"])
    branch = branch_res.stdout.strip() or "main"
    if branch == "detached":
        branch = "main"

    fetch_res = run_cmd(["git", "-C", str(DOTS_LOCAL_DIR), "fetch", "origin", branch], timeout=60)
    fetch_err = ""
    if fetch_res.returncode != 0:
        fetch_err = (fetch_res.stderr or fetch_res.stdout).strip()

    head_rev = resolve_git_rev(DOTS_LOCAL_DIR, "HEAD") or ""
    latest_rev = resolve_git_rev(DOTS_LOCAL_DIR, f"origin/{branch}") or head_rev

    st_res = run_cmd(["git", "-C", str(DOTS_LOCAL_DIR), "status", "--porcelain"])
    modified_files: List[str] = []
    for ln in st_res.stdout.splitlines():
        if len(ln) >= 4:
            modified_files.append(ln[3:].strip())

    behind_count = (
        git_rev_list_count(DOTS_LOCAL_DIR, f"{head_rev}..{latest_rev}")
        if head_rev and latest_rev and head_rev != latest_rev
        else 0
    )
    commits = (
        get_commit_list(DOTS_LOCAL_DIR, f"{head_rev}..{latest_rev}")
        if behind_count > 0
        else []
    )

    plan = (
        compute_three_way_plan(DOTS_LOCAL_DIR, head_rev, latest_rev, DOTS_LOCAL_DIR)
        if behind_count > 0
        else MergePlan()
    )

    return {
        "ok": fetch_err == "",
        "error": fetch_err,
        "currentRev": head_rev,
        "shortCurrentRev": head_rev[:7],
        "latestRev": latest_rev,
        "shortLatestRev": latest_rev[:7],
        "branch": branch,
        "commitsBehind": behind_count,
        "modifiedFiles": modified_files,
        "mergeClean": plan.clean,
        "autoMergedFiles": plan.auto_merged,
        "conflictFiles": plan.conflicts,
        "commits": commits,
    }


def check_cli_updates() -> Dict[str, Any]:
    cpp_ver, cpp_rev = read_component_manifest("caelestia-cli")
    if cpp_rev:
        err = ensure_git_mirror(CLI_MIRROR_DIR, CLI_REPO_URL)
        if err:
            return {
                "ok": False,
                "backend": "cpp",
                "error": err,
                "currentVersion": cpp_ver,
                "currentRev": cpp_rev,
                "shortCurrentRev": cpp_rev[:7],
                "targetRev": cpp_rev,
                "shortTargetRev": cpp_rev[:7],
                "latestRev": "",
                "shortLatestRev": "",
                "commitsBehind": 0,
                "gatedCommitsCount": 0,
                "gatedReason": "",
                "commits": [],
                "gatedCommits": [],
            }
        latest_rev = resolve_git_rev(CLI_MIRROR_DIR, "refs/heads/main") or cpp_rev
        behind = git_rev_list_count(CLI_MIRROR_DIR, f"{cpp_rev}..{latest_rev}") if cpp_rev != latest_rev else 0
        commits = get_commit_list(CLI_MIRROR_DIR, f"{cpp_rev}..{latest_rev}") if behind > 0 else []
        return {
            "ok": True,
            "backend": "cpp",
            "error": "",
            "currentVersion": cpp_ver,
            "currentRev": cpp_rev,
            "shortCurrentRev": cpp_rev[:7],
            "targetRev": latest_rev,
            "shortTargetRev": latest_rev[:7],
            "latestRev": latest_rev,
            "shortLatestRev": latest_rev[:7],
            "commitsBehind": behind,
            "gatedCommitsCount": 0,
            "gatedReason": "",
            "commits": commits,
            "gatedCommits": [],
        }

    if not CLI_PYTHON.exists():
        return {
            "ok": False,
            "error": f"CLI Python venv not found at {CLI_PYTHON}",
            "currentVersion": "",
            "currentRev": "",
            "shortCurrentRev": "",
            "targetRev": "",
            "shortTargetRev": "",
            "latestRev": "",
            "shortLatestRev": "",
            "commitsBehind": 0,
            "gatedCommitsCount": 0,
            "gatedReason": "",
            "commits": [],
            "gatedCommits": [],
        }

    vres = run_cmd(
        [str(CLI_PYTHON), "-c", "import importlib.metadata as m; print(m.version('caelestia'))"]
    )
    ver_str = vres.stdout.strip() if vres.returncode == 0 else "unknown"
    short_sha = ""
    m = re.search(r"\+g([0-9a-f]{7,40})", ver_str)
    if m:
        short_sha = m.group(1)

    err = ensure_git_mirror(CLI_MIRROR_DIR, CLI_REPO_URL)
    if err:
        return {
            "ok": False,
            "error": err,
            "currentVersion": ver_str,
            "currentRev": short_sha,
            "shortCurrentRev": short_sha[:7],
            "targetRev": short_sha,
            "shortTargetRev": short_sha[:7],
            "latestRev": "",
            "shortLatestRev": "",
            "commitsBehind": 0,
            "gatedCommitsCount": 0,
            "gatedReason": "",
            "commits": [],
            "gatedCommits": [],
        }

    latest_rev = resolve_git_rev(CLI_MIRROR_DIR, "refs/heads/main") or ""
    full_current = resolve_git_rev(CLI_MIRROR_DIR, short_sha) if short_sha else None
    if not full_current and ver_str and "+g" not in ver_str:
        # Tagged release e.g. 1.1.3 -> v1.1.3
        full_current = resolve_git_rev(CLI_MIRROR_DIR, f"v{ver_str}")

    compatible_rev = full_current or ""
    gated_from_rev: Optional[str] = None
    gated_reason = ""

    if full_current and latest_rev and full_current != latest_rev:
        rev_list_res = run_cmd(
            [
                "git",
                "-C",
                str(CLI_MIRROR_DIR),
                "log",
                "--reverse",
                "--format=%H%x1f%s",
                f"{full_current}..{latest_rev}",
            ]
        )
        if rev_list_res.returncode == 0:
            for line in rev_list_res.stdout.splitlines():
                if "\x1f" not in line:
                    continue
                sha, _subj = line.split("\x1f", 1)
                # Tree-only check (no blob fetches on blobless mirror)
                tree_res = run_cmd(
                    ["git", "-C", str(CLI_MIRROR_DIR), "ls-tree", "--name-only", sha, "pyproject.toml"]
                )
                if tree_res.returncode == 0 and "pyproject.toml" not in tree_res.stdout.splitlines():
                    gated_from_rev = sha
                    gated_reason = "Rewritten in C++ (requires caelestia-lib & ftxui 7)"
                    break
                compatible_rev = sha

    if gated_from_rev and full_current and compatible_rev != full_current:
        diff_res = run_cmd(
            ["git", "-C", str(CLI_MIRROR_DIR), "diff", "--name-only", f"{full_current}..{compatible_rev}"]
        )
        if diff_res.returncode == 0:
            changed = [p.strip() for p in diff_res.stdout.splitlines() if p.strip()]
            has_pkg_change = any(
                p in ("pyproject.toml", "setup.py", "setup.cfg") or p.startswith("src/")
                for p in changed
            )
            if not has_pkg_change:
                compatible_rev = full_current

    compatible_commits = (
        get_commit_list(CLI_MIRROR_DIR, f"{full_current}..{compatible_rev}")
        if full_current and compatible_rev and compatible_rev != full_current
        else []
    )
    gated_commits = (
        get_commit_list(CLI_MIRROR_DIR, f"{gated_from_rev}~1..{latest_rev}")
        if gated_from_rev
        else []
    )

    return {
        "ok": True,
        "error": "",
        "currentVersion": ver_str,
        "currentRev": full_current or short_sha,
        "shortCurrentRev": (full_current or short_sha)[:7],
        "targetRev": compatible_rev,
        "shortTargetRev": compatible_rev[:7],
        "latestRev": latest_rev,
        "shortLatestRev": latest_rev[:7],
        "commitsBehind": len(compatible_commits),
        "gatedCommitsCount": len(gated_commits),
        "gatedReason": gated_reason,
        "commits": compatible_commits,
        "gatedCommits": gated_commits,
    }


def check_dotfiles_repo() -> Dict[str, Any]:
    if not (DOTFILES_DIR / ".git").exists():
        return {
            "ok": False,
            "error": f"Dotfiles repository not found at {DOTFILES_DIR}",
            "branch": "",
            "currentRev": "",
            "shortCurrentRev": "",
            "remoteUrl": "",
            "remoteDisplay": "",
            "aheadCount": 0,
            "behindCount": 0,
            "dirtyCount": 0,
            "modifiedCount": 0,
            "untrackedCount": 0,
            "deletedCount": 0,
            "changedFiles": [],
            "recentCommits": [],
            "suggestedCommitMsg": "",
            "inSync": True,
        }

    fetch_res = run_cmd(["git", "-C", str(DOTFILES_DIR), "fetch", "origin"], timeout=45)
    fetch_warn = ""
    if fetch_res.returncode != 0:
        fetch_warn = (fetch_res.stderr or fetch_res.stdout).strip()

    branch_res = run_cmd(["git", "-C", str(DOTFILES_DIR), "symbolic-ref", "--short", "-q", "HEAD"])
    branch = branch_res.stdout.strip() or "main"
    head_rev = resolve_git_rev(DOTFILES_DIR, "HEAD") or ""

    rem_res = run_cmd(["git", "-C", str(DOTFILES_DIR), "remote", "get-url", "origin"])
    remote_url = rem_res.stdout.strip() if rem_res.returncode == 0 else ""
    remote_display = (
        remote_url.replace("https://", "")
        .replace("git@github.com:", "github.com/")
        .removesuffix(".git")
    )

    ahead = 0
    behind = 0
    ab_res = run_cmd(
        ["git", "-C", str(DOTFILES_DIR), "rev-list", "--left-right", "--count", f"HEAD...origin/{branch}"]
    )
    if ab_res.returncode == 0 and ab_res.stdout.strip():
        ab_parts = ab_res.stdout.strip().split()
        if len(ab_parts) == 2:
            try:
                ahead = int(ab_parts[0])
                behind = int(ab_parts[1])
            except ValueError:
                pass

    st_res = run_cmd(["git", "-C", str(DOTFILES_DIR), "status", "--porcelain", "-uall"])
    changed_files: List[Dict[str, str]] = []
    mod_cnt = 0
    untracked_cnt = 0
    del_cnt = 0
    top_areas: List[str] = []

    for ln in st_res.stdout.splitlines():
        if len(ln) < 4:
            continue
        raw_st = ln[:2].strip() or "M"
        rel_p = ln[3:].strip()
        if raw_st == "??":
            untracked_cnt += 1
            badge = "A"
        elif "D" in raw_st:
            del_cnt += 1
            badge = "D"
        else:
            mod_cnt += 1
            badge = "M"
        changed_files.append({"status": badge, "rawStatus": raw_st, "path": rel_p})
        top_seg = rel_p.split("/", 1)[0].lstrip(".")
        if top_seg and top_seg not in top_areas:
            top_areas.append(top_seg)

    hostname = socket.gethostname() or "host"
    areas_summary = ", ".join(top_areas[:3]) if top_areas else "configs"
    if len(top_areas) > 3:
        areas_summary += f" +{len(top_areas) - 3}"
    suggested_msg = f"sync({hostname}): update {areas_summary}"

    recent_commits = get_commit_list(DOTFILES_DIR, "HEAD", limit=8) if head_rev else []
    remote_commits = (
        get_commit_list(DOTFILES_DIR, f"HEAD..origin/{branch}", limit=8)
        if head_rev and behind > 0
        else []
    )
    dirty_cnt = len(changed_files)
    in_sync = dirty_cnt == 0 and ahead == 0 and behind == 0

    return {
        "ok": True,
        "error": fetch_warn,
        "branch": branch,
        "currentRev": head_rev,
        "shortCurrentRev": head_rev[:7],
        "remoteUrl": remote_url,
        "remoteDisplay": remote_display or "GitHub",
        "aheadCount": ahead,
        "behindCount": behind,
        "dirtyCount": dirty_cnt,
        "modifiedCount": mod_cnt,
        "untrackedCount": untracked_cnt,
        "deletedCount": del_cnt,
        "changedFiles": changed_files,
        "recentCommits": recent_commits,
        "remoteCommits": remote_commits,
        "suggestedCommitMsg": suggested_msg,
        "inSync": in_sync,
    }


def collect_recent_void_packages(max_batches: int = 8) -> List[Dict[str, Any]]:
    res = run_cmd(["xbps-query", "-p", "install-date", "-s", ""])
    if res.returncode != 0:
        return []
    parsed: List[Tuple[int, str, str, str]] = []
    for ln in res.stdout.splitlines():
        if ": " not in ln:
            continue
        pkgver, date_raw = ln.split(": ", 1)
        date_clean = date_raw.strip()
        m = re.match(r"^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})", date_clean)
        if not m:
            continue
        dt_str = m.group(1)
        try:
            dt_obj = dt.datetime.strptime(dt_str, "%Y-%m-%d %H:%M").replace(
                tzinfo=dt.timezone.utc
            )
            ts = int(dt_obj.timestamp())
        except ValueError:
            continue
        m_pkg = re.match(r"^(.+)-([^-]+_\d+)$", pkgver.strip())
        name = m_pkg.group(1) if m_pkg else pkgver.strip()
        ver = m_pkg.group(2) if m_pkg else ""
        parsed.append((ts, name, ver, dt_str))

    parsed.sort(key=lambda x: x[0], reverse=True)

    # Group packages installed within 5 minutes of each other into a single xbps transaction row
    batches: List[Dict[str, Any]] = []
    for ts, name, ver, dt_str in parsed:
        if batches and abs(batches[-1]["anchorTs"] - ts) <= 300:
            batches[-1]["names"].append(name)
            batches[-1]["pkgvers"].append(f"{name}-{ver}" if ver else name)
        else:
            if len(batches) >= max_batches:
                break
            batches.append(
                {
                    "anchorTs": ts,
                    "dtStr": dt_str,
                    "names": [name],
                    "pkgvers": [f"{name}-{ver}" if ver else name],
                    "firstVer": ver,
                }
            )

    items: List[Dict[str, Any]] = []
    for b in batches:
        names = b["names"]
        cnt = len(names)
        if cnt == 1:
            ver = b["firstVer"]
            subj = f"{names[0]} ({ver})" if ver else names[0]
            badge = ver or "1 pkg"
        else:
            # Prefer non-devel/non-libs highlights first
            highlights = [
                n for n in names if not n.endswith(("-devel", "-libs", "-32bit", "-doc"))
            ] or names
            sample = ", ".join(highlights[:5])
            rest = cnt - min(len(highlights), 5)
            subj = f"Updated {cnt} packages: {sample}" + (f" +{rest} more" if rest > 0 else "")
            badge = f"{cnt} pkgs"
        items.append(
            {
                "component": "void",
                "componentLabel": "Void xbps",
                "status": "installed",
                "tag": "xbps",
                "shortHash": badge,
                "subject": subj,
                "relTime": b["dtStr"],
                "sortTs": b["anchorTs"],
            }
        )
    return items


def is_noise_ci_commit(subject: str) -> bool:
    s = subject.strip().lower()
    return s.startswith("chore(nix): update flake inputs")


def build_unified_changelog(
    void_info: Dict[str, Any],
    shell_info: Dict[str, Any],
    dots_info: Dict[str, Any],
    cli_info: Dict[str, Any],
    dotfiles_info: Dict[str, Any],
) -> List[Dict[str, Any]]:
    now_ts = int(time.time())
    entries: List[Dict[str, Any]] = []

    # 1. Pending updates (always float to top)
    for idx, pkg in enumerate(void_info.get("packages", [])):
        ver_arrow = (
            f"{pkg['oldVersion']} → {pkg['newVersion']}"
            if pkg.get("oldVersion")
            else pkg.get("newVersion", "")
        )
        entries.append(
            {
                "component": "void",
                "componentLabel": "Void xbps",
                "status": "pending",
                "tag": "pending",
                "shortHash": pkg.get("downloadHuman", ""),
                "subject": f"{pkg['name']} ({ver_arrow})",
                "relTime": "Ready to install",
                "sortTs": now_ts + 10000 - idx,
            }
        )

    for comp_key, comp_lbl, info in (
        ("shell", "Shell", shell_info),
        ("dots", "Dots", dots_info),
        ("cli", "CLI", cli_info),
    ):
        for c in info.get("commits", []):
            entries.append(
                {
                    "component": comp_key,
                    "componentLabel": comp_lbl,
                    "status": "pending",
                    "tag": c.get("tag", "commit"),
                    "shortHash": c.get("shortHash", ""),
                    "subject": c.get("subject", ""),
                    "relTime": f"Incoming · {c.get('relTime', '')}",
                    "sortTs": now_ts + 5000 + int(c.get("timestamp", 0) % 1000),
                }
            )

    # 2. Gated Shell commits (visible under Pending/Gated & Shell)
    gated_hypr_label = shell_info.get("gatedRequiredHyprland") or "newer Hyprland"
    for c in shell_info.get("gatedCommits", []):
        entries.append(
            {
                "component": "shell",
                "componentLabel": "Shell",
                "status": "gated",
                "tag": "gated",
                "shortHash": c.get("shortHash", ""),
                "subject": c.get("subject", ""),
                "relTime": f"Hyprland {gated_hypr_label} · {c.get('relTime', '')}",
                "sortTs": int(c.get("timestamp", 0)),
            }
        )

    for c in cli_info.get("gatedCommits", []):
        entries.append(
            {
                "component": "cli",
                "componentLabel": "CLI",
                "status": "gated",
                "tag": "gated",
                "shortHash": c.get("shortHash", ""),
                "subject": c.get("subject", ""),
                "relTime": f"C++ rewrite · {c.get('relTime', '')}",
                "sortTs": int(c.get("timestamp", 0)),
            }
        )

    # 3. Recently installed commits across Shell, Dots, CLI, and user's ~/dotfiles
    if shell_info.get("currentRev") and (SHELL_MIRROR_DIR / "HEAD").exists():
        for c in get_commit_list(SHELL_MIRROR_DIR, shell_info["currentRev"], limit=14):
            entries.append(
                {
                    "component": "shell",
                    "componentLabel": "Shell",
                    "status": "installed",
                    "tag": c.get("tag", "commit"),
                    "shortHash": c.get("shortHash", ""),
                    "subject": c.get("subject", ""),
                    "relTime": c.get("relTime", ""),
                    "sortTs": int(c.get("timestamp", 0)),
                }
            )

    if dots_info.get("currentRev") and (DOTS_LOCAL_DIR / ".git").exists():
        for c in get_commit_list(DOTS_LOCAL_DIR, dots_info["currentRev"], limit=10):
            entries.append(
                {
                    "component": "dots",
                    "componentLabel": "Dots",
                    "status": "installed",
                    "tag": c.get("tag", "commit"),
                    "shortHash": c.get("shortHash", ""),
                    "subject": c.get("subject", ""),
                    "relTime": c.get("relTime", ""),
                    "sortTs": int(c.get("timestamp", 0)),
                }
            )

    if cli_info.get("currentRev") and (CLI_MIRROR_DIR / "HEAD").exists():
        for c in get_commit_list(CLI_MIRROR_DIR, cli_info["currentRev"], limit=10):
            entries.append(
                {
                    "component": "cli",
                    "componentLabel": "CLI",
                    "status": "installed",
                    "tag": c.get("tag", "commit"),
                    "shortHash": c.get("shortHash", ""),
                    "subject": c.get("subject", ""),
                    "relTime": c.get("relTime", ""),
                    "sortTs": int(c.get("timestamp", 0)),
                }
            )

    for c in dotfiles_info.get("recentCommits", [])[:6]:
        entries.append(
            {
                "component": "dotfiles",
                "componentLabel": "My Dotfiles",
                "status": "installed",
                "tag": c.get("tag", "sync"),
                "shortHash": c.get("shortHash", ""),
                "subject": c.get("subject", ""),
                "relTime": c.get("relTime", ""),
                "sortTs": int(c.get("timestamp", 0)),
            }
        )

    # 4. Recent Void Linux xbps package update batches
    entries.extend(collect_recent_void_packages(max_batches=8))

    entries = [e for e in entries if not is_noise_ci_commit(e.get("subject", ""))]
    entries.sort(key=lambda e: e.get("sortTs", 0), reverse=True)
    return entries[:60]


def check_apps_updates() -> Dict[str, Any]:
    appman_bin = shutil.which("appman")
    if not appman_bin:
        candidate = HOME / ".local" / "bin" / "appman"
        if candidate.exists():
            appman_bin = str(candidate)
    flatpak_bin = shutil.which("flatpak")

    errors: List[str] = []
    installed_appman: List[Dict[str, Any]] = []
    installed_flatpak: List[Dict[str, Any]] = []
    pending_apps: List[Dict[str, Any]] = []

    # 1. AppMan installed apps (read-only via `appman -f` + ~/Applications fallback)
    seen_appman: set[str] = set()
    if appman_bin:
        try:
            res = run_cmd([appman_bin, "-f"], timeout=15, env={"LC_ALL": "C.UTF-8"})
            if res.returncode == 0:
                ansi_re = re.compile(r"\x1b\[[0-9;]*[mK]")
                for raw in res.stdout.splitlines():
                    line = ansi_re.sub("", raw).strip()
                    if line.startswith("◆ "):
                        parts = [p.strip() for p in line[2:].split("|")]
                        if len(parts) >= 4:
                            app_name = parts[0]
                            ver = parts[1].replace("✓", "").strip()
                            app_type, size = parts[2], parts[3]
                            seen_appman.add(app_name)
                            app_dir = HOME / "Applications" / app_name
                            installed_appman.append(
                                {
                                    "id": app_name,
                                    "name": app_name,
                                    "version": ver,
                                    "type": app_type,
                                    "size": size,
                                    "source": "appman",
                                    "hasUpdater": (app_dir / "AM-updater").exists(),
                                    "locked": (app_dir / "AM-LOCK").exists(),
                                }
                            )
            else:
                errors.append(f"appman -f exited {res.returncode}")
        except Exception as exc:
            errors.append(f"appman check failed: {exc}")

    apps_dir = HOME / "Applications"
    if apps_dir.is_dir():
        for entry in sorted(apps_dir.iterdir()):
            if not entry.is_dir() or entry.name in seen_appman or entry.name == "appman":
                continue
            if (entry / "remove").exists() or (entry / "AM-updater").exists():
                ver_file = entry / "version"
                ver = ver_file.read_text(encoding="utf-8", errors="ignore").strip() if ver_file.is_file() else "unknown"
                installed_appman.append(
                    {
                        "id": entry.name,
                        "name": entry.name,
                        "version": ver or "unknown",
                        "type": "appman",
                        "size": "",
                        "source": "appman",
                        "hasUpdater": (entry / "AM-updater").exists(),
                        "locked": (entry / "AM-LOCK").exists(),
                    }
                )

    # 2. Flatpak installed apps + pending updates
    flatpak_installed_versions: Dict[str, str] = {}
    if flatpak_bin:
        try:
            res_list = run_cmd(
                [flatpak_bin, "list", "--app", "--columns=application,name,version"],
                timeout=20,
            )
            if res_list.returncode == 0:
                for line in res_list.stdout.splitlines():
                    cols = line.split("\t")
                    if len(cols) >= 2:
                        app_id = cols[0].strip()
                        name = cols[1].strip() or app_id
                        ver = cols[2].strip() if len(cols) >= 3 else ""
                        if not app_id:
                            continue
                        flatpak_installed_versions[app_id] = ver
                        installed_flatpak.append(
                            {
                                "id": app_id,
                                "name": name,
                                "version": ver,
                                "type": "flatpak",
                                "size": "",
                                "source": "flatpak",
                                "hasUpdater": True,
                                "locked": False,
                            }
                        )
            else:
                errors.append((res_list.stderr or "flatpak list failed").strip())
        except Exception as exc:
            errors.append(f"flatpak list failed: {exc}")

        try:
            res_upd = run_cmd(
                [flatpak_bin, "remote-ls", "--updates", "--columns=application,name,version,branch"],
                timeout=25,
            )
            if res_upd.returncode == 0:
                for line in res_upd.stdout.splitlines():
                    cols = line.split("\t")
                    if len(cols) >= 2:
                        app_id = cols[0].strip()
                        name = cols[1].strip() or app_id
                        new_ver = cols[2].strip() if len(cols) >= 3 else ""
                        branch = cols[3].strip() if len(cols) >= 4 else ""
                        if not app_id:
                            continue
                        old_ver = flatpak_installed_versions.get(app_id, "")
                        pending_apps.append(
                            {
                                "id": app_id,
                                "name": name,
                                "oldVersion": old_ver,
                                "newVersion": new_ver or branch or "update",
                                "branch": branch,
                                "source": "flatpak",
                                "kind": "app" if app_id in flatpak_installed_versions else "runtime",
                            }
                        )
            else:
                err_msg = (res_upd.stderr or "").strip()
                if err_msg:
                    errors.append(err_msg)
        except Exception as exc:
            errors.append(f"flatpak updates check failed: {exc}")

    installed_all = sorted(
        installed_appman + installed_flatpak,
        key=lambda item: (item["source"], item["name"].lower()),
    )
    recent_updated = load_app_updates_history()

    return {
        "ok": len(errors) == 0,
        "error": "; ".join(errors),
        "appmanAvailable": bool(appman_bin),
        "flatpakAvailable": bool(flatpak_bin),
        "pendingCount": len(pending_apps),
        "pendingApps": pending_apps,
        "installedApps": installed_all,
        "appmanCount": len(installed_appman),
        "flatpakCount": len(installed_flatpak),
        "recentUpdatedApps": recent_updated,
    }


def load_app_updates_history() -> List[Dict[str, Any]]:
    if not APP_UPDATES_HISTORY_FILE.is_file():
        return []
    try:
        data = json.loads(APP_UPDATES_HISTORY_FILE.read_text(encoding="utf-8"))
        if isinstance(data, list):
            return data[:MAX_APP_HISTORY]
    except Exception:
        pass
    return []


def record_app_updates_history(new_entries: List[Dict[str, Any]]) -> None:
    if not new_entries:
        return
    CACHE_ROOT.mkdir(parents=True, exist_ok=True)
    existing = load_app_updates_history()
    combined = new_entries + existing
    trimmed = combined[:MAX_APP_HISTORY]
    tmp = APP_UPDATES_HISTORY_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(trimmed, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(APP_UPDATES_HISTORY_FILE)


def check_all() -> Dict[str, Any]:
    with concurrent.futures.ThreadPoolExecutor(max_workers=7) as pool:
        f_void = pool.submit(check_void_updates)
        f_lib = pool.submit(check_lib_updates)
        f_shell = pool.submit(check_shell_updates)
        f_dots = pool.submit(check_dots_updates)
        f_cli = pool.submit(check_cli_updates)
        f_dotfiles = pool.submit(check_dotfiles_repo)
        f_apps = pool.submit(check_apps_updates)

        void_info = f_void.result()
        lib_info = f_lib.result()
        shell_info = f_shell.result()
        dots_info = f_dots.result()
        cli_info = f_cli.result()
        dotfiles_info = f_dotfiles.result()
        apps_info = f_apps.result()

    protection_info = check_protection_status()
    changelog = build_unified_changelog(void_info, shell_info, dots_info, cli_info, dotfiles_info)
    now_str = dt.datetime.now().strftime("%H:%M:%S")

    return {
        "ok": True,
        "checkedAt": now_str,
        "void": void_info,
        "lib": lib_info,
        "shell": shell_info,
        "dots": dots_info,
        "cli": cli_info,
        "dotfiles": dotfiles_info,
        "apps": apps_info,
        "protection": protection_info,
        "changelog": changelog,
    }


# ---------------------------------------------------------------------------
# Component Updaters (Streaming NDJSON or Interactive Terminal)
# ---------------------------------------------------------------------------


class UpdateReporter:
    def __init__(self, ndjson: bool = True) -> None:
        self.ndjson = ndjson

    def stage(
        self,
        component: str,
        stage: str,
        message: str,
        awaiting_auth: bool = False,
    ) -> None:
        if self.ndjson:
            emit_ndjson(
                {
                    "type": "stage",
                    "component": component,
                    "stage": stage,
                    "message": message,
                    "awaitingAuth": awaiting_auth,
                }
            )
        else:
            prefix = "\033[1;33m[AUTH]\033[0m" if awaiting_auth else "\033[1;36m[::]\033[0m"
            print(f"{prefix} [{component.upper()}] {message}", flush=True)

    def log(self, line: str) -> None:
        if self.ndjson:
            emit_ndjson({"type": "log", "line": line})
        else:
            print(f"  {line}", flush=True)

    def conflict(self, component: str, files: List[str], message: str) -> None:
        if self.ndjson:
            emit_ndjson(
                {
                    "type": "conflict",
                    "component": component,
                    "files": files,
                    "message": message,
                }
            )
        else:
            print(f"\033[1;31m[CONFLICT]\033[0m [{component.upper()}] {message}", flush=True)
            for f in files:
                print(f"    - {f}", flush=True)


def authorize_sudo(reporter: UpdateReporter, component: str) -> bool:
    # Fast check if sudo timestamp is already cached
    fast = subprocess.run(["sudo", "-n", "true"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if fast.returncode == 0:
        return True

    reporter.stage(
        component,
        "auth",
        "Touch fingerprint reader to authorize sudo…",
        awaiting_auth=True,
    )
    reporter.log("Waiting for sudo authorization (fingerprint / PAM)…")
    if reporter.ndjson:
        res = subprocess.run(["sudo", "-v"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if res.stdout.strip():
            for ln in res.stdout.splitlines():
                reporter.log(ln)
        ok = res.returncode == 0
    else:
        res_cli = subprocess.run(["sudo", "-v"])
        ok = res_cli.returncode == 0

    if not ok:
        reporter.log("ERROR: sudo authorization failed or timed out.")
    else:
        reporter.stage(component, "authorized", "Authorization granted.", awaiting_auth=False)
    return ok


def _refresh_hyprpm_if_needed(reporter: UpdateReporter, force: bool = False) -> bool:
    """Run hyprpm update && hyprpm reload when Hyprland ABI changed or headers are outdated."""
    hyprpm_bin = shutil.which("hyprpm")
    if not hyprpm_bin:
        return True
    hp = check_hyprpm_status()
    if not force and not hp.get("outdated"):
        return True
    if hp.get("pluginCount", 0) == 0 and not force:
        return True

    reporter.stage(
        "void",
        "hyprpm",
        "Updating hyprpm plugin headers for the new Hyprland version…",
    )
    rc_upd = stream_process([hyprpm_bin, "update"], reporter.log)
    if rc_upd != 0:
        reporter.log(f"WARNING: hyprpm update exited with code {rc_upd}")
        return False

    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        rc_rel = stream_process([hyprpm_bin, "reload"], reporter.log)
        if rc_rel != 0:
            reporter.log(f"WARNING: hyprpm reload exited with code {rc_rel}")
            return False
    reporter.log("hyprpm plugin headers refreshed and reloaded cleanly.")
    return True


def run_update_void(reporter: UpdateReporter) -> Tuple[bool, bool, str]:
    """Returns (ok, reboot_recommended, error_msg)."""
    reporter.stage("void", "checking", "Checking Void Linux package repositories…")
    info = check_void_updates()
    hyprpm_outdated = bool(info.get("hyprpmOutdated"))
    if info["pendingCount"] == 0:
        if hyprpm_outdated:
            ok_hp = _refresh_hyprpm_if_needed(reporter, force=True)
            if not ok_hp:
                return False, False, "hyprpm update failed"
            return True, False, ""
        reporter.log("Void Linux packages are already up to date.")
        return True, False, ""

    if not authorize_sudo(reporter, "void"):
        return False, False, "Sudo authorization failed"

    updated_hypr_abi = any(
        pkg.get("name") in HYPR_ABI_PACKAGES for pkg in info.get("packages", [])
    )

    if info.get("xbpsSelfUpdate"):
        reporter.stage("void", "xbps-self", "Updating xbps package manager first…")
        rc = stream_process(["sudo", "xbps-install", "-Suy", "xbps"], reporter.log)
        if rc != 0:
            return False, False, f"xbps self-update failed (exit {rc})"

    reporter.stage(
        "void",
        "installing",
        f"Updating {info['pendingCount']} Void packages ({info['totalDownloadHuman']})…",
    )
    rc = stream_process(["sudo", "xbps-install", "-Suy"], reporter.log)
    if rc != 0:
        return False, False, f"xbps-install -Suy exited with code {rc}"

    if updated_hypr_abi or check_hyprpm_status().get("outdated"):
        _refresh_hyprpm_if_needed(reporter, force=updated_hypr_abi)

    reporter.log("Void Linux system update completed successfully.")
    return True, bool(info.get("hasKernelUpdate")), ""


def run_update_dots(reporter: UpdateReporter) -> Tuple[bool, str]:
    reporter.stage("dots", "checking", "Fetching Caelestia dotfiles (caelestia-dots/caelestia)…")
    info = check_dots_updates()
    if not info["ok"]:
        return False, info["error"] or "Failed to fetch Caelestia dots"

    head_rev = info["currentRev"]
    latest_rev = info["latestRev"]
    if head_rev == latest_rev:
        reporter.log(f"Caelestia dots already at latest main ({info['shortCurrentRev']}).")
        return True, ""

    reporter.stage("dots", "merging", "Pre-checking 3-way merge against local edits…")
    plan = compute_three_way_plan(DOTS_LOCAL_DIR, head_rev, latest_rev, DOTS_LOCAL_DIR)
    if not plan.clean:
        msg = "3-way merge conflict detected in Caelestia dots; update aborted with zero changes."
        reporter.conflict("dots", plan.conflicts, msg)
        return False, msg

    # Capture locally modified files (even ones upstream didn't touch) so checkout doesn't clobber them
    st_res = run_cmd(["git", "-C", str(DOTS_LOCAL_DIR), "diff", "--name-only", "HEAD"])
    local_mod_files = [ln.strip() for ln in st_res.stdout.splitlines() if ln.strip()]
    saved_local_blobs: Dict[str, bytes] = {}
    for rel in local_mod_files:
        p = DOTS_LOCAL_DIR / rel
        if p.exists():
            # If upstream ALSO touched it, plan.writes[rel] holds the 3-way merged version!
            saved_local_blobs[rel] = plan.writes.get(rel, p.read_bytes())

    backup_path = create_backup_archive(
        "dots",
        DOTS_LOCAL_DIR,
        sorted(set(local_mod_files) | set(plan.writes.keys())),
        head_rev,
        latest_rev,
    )
    reporter.log(f"Saved pre-update snapshot to {backup_path}")

    branch = info.get("branch") or "main"
    try:
        rc_co = run_cmd(
            ["git", "-C", str(DOTS_LOCAL_DIR), "checkout", "-f", "-B", branch, f"origin/{branch}"]
        )
        if rc_co.returncode != 0:
            raise RuntimeError((rc_co.stderr or rc_co.stdout).strip())

        for rel, content in saved_local_blobs.items():
            dst = DOTS_LOCAL_DIR / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(content)
            reporter.log(f"Preserved local customization: {rel}")
    except Exception as exc:
        reporter.log(f"Error updating dots ({exc}); rolling back from {backup_path}…")
        run_cmd(["git", "-C", str(DOTS_LOCAL_DIR), "checkout", "-f", head_rev])
        restore_backup_archive(backup_path)
        return False, f"Dots update failed and was rolled back: {exc}"

    # Verify stowed symlinks remain untouched
    prot = check_protection_status()
    if not prot["symlinksHealthy"]:
        reporter.log("WARNING: One or more ~/.config symlinks reported non-default targets.")

    # Reload Hyprland config gently if running
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        run_cmd(["hyprctl", "reload"])
        reporter.log("Reloaded Hyprland configuration.")

    reporter.log(f"Updated Caelestia dots: {head_rev[:7]} -> {latest_rev[:7]}")
    return True, ""


def _patch_lib_gcc14(src_dir: Path, reporter: UpdateReporter) -> None:
    """Fix GCC 14 std::optional<QJsonObject>::value_or({}) incompatibility if still upstream."""
    cfg_cpp = src_dir / "src" / "config" / "config.cpp"
    if not cfg_cpp.is_file():
        return
    txt = cfg_cpp.read_text(encoding="utf-8", errors="replace")
    if "value_or({})" in txt:
        cfg_cpp.write_text(txt.replace("value_or({})", "value_or(QJsonObject{})"), encoding="utf-8")
        reporter.log("Applied GCC 14 value_or(QJsonObject{}) compatibility patch to caelestia-lib.")


def run_update_lib(reporter: UpdateReporter) -> Tuple[bool, str]:
    reporter.stage("lib", "checking", "Checking caelestia-lib updates…")
    info = check_lib_updates()
    if not info.get("ok"):
        return False, info.get("error") or "Failed to check caelestia-lib"
    if not info.get("installed"):
        return True, ""
    if info.get("commitsBehind", 0) == 0:
        reporter.log(f"caelestia-lib already up to date ({info['shortCurrentRev']}).")
        return True, ""

    if not authorize_sudo(reporter, "lib"):
        return False, "Sudo authorization failed"

    target_rev = info["latestRev"]
    build_root = Path(tempfile.mkdtemp(prefix="caelestia-lib-build-"))
    src_dir = build_root / "src"
    bld_dir = build_root / "build"
    try:
        reporter.stage("lib", "checkout", f"Cloning caelestia-lib ({target_rev[:7]})…")
        rc_clone = stream_process(
            ["git", "clone", "--single-branch", "--branch", "main", LIB_REPO_URL, str(src_dir)],
            reporter.log,
        )
        if rc_clone != 0:
            return False, "Failed to clone caelestia-lib"
        rc_co = run_cmd(["git", "-C", str(src_dir), "checkout", "-q", target_rev])
        if rc_co.returncode != 0:
            return False, f"Failed to checkout caelestia-lib {target_rev[:7]}"
        _patch_lib_gcc14(src_dir, reporter)

        reporter.stage("lib", "configuring", "Configuring caelestia-lib CMake build…")
        rc_cfg = stream_process(
            [
                "cmake",
                "-B",
                str(bld_dir),
                "-S",
                str(src_dir),
                "-G",
                "Ninja",
                "-DCMAKE_BUILD_TYPE=Release",
                "-DCMAKE_INSTALL_PREFIX=/usr",
                "-DINSTALL_QMLDIR=lib/qt6/qml",
                "-DDISTRIBUTOR=Void-local",
            ],
            reporter.log,
        )
        if rc_cfg != 0:
            return False, "caelestia-lib CMake configuration failed"

        reporter.stage("lib", "building", "Compiling caelestia-lib…")
        rc_bld = stream_process(["cmake", "--build", str(bld_dir)], reporter.log)
        if rc_bld != 0:
            return False, "caelestia-lib build failed"

        if not authorize_sudo(reporter, "lib"):
            return False, "Sudo authorization expired before caelestia-lib install"

        reporter.stage("lib", "installing", "Installing caelestia-lib to /usr…")
        rc_inst = stream_process(["sudo", "cmake", "--install", str(bld_dir)], reporter.log)
        if rc_inst != 0:
            return False, f"caelestia-lib install failed (exit {rc_inst})"
        reporter.log(f"caelestia-lib updated ({info['shortCurrentRev']} -> {target_rev[:7]}).")
        return True, ""
    finally:
        shutil.rmtree(build_root, ignore_errors=True)


def run_update_cli(reporter: UpdateReporter) -> Tuple[bool, str]:
    reporter.stage("cli", "checking", "Checking Caelestia CLI updates…")
    info = check_cli_updates()
    if not info["ok"]:
        return False, info["error"] or "Failed to check Caelestia CLI"

    current_rev = info.get("currentRev") or ""
    target_rev = info.get("targetRev") or info.get("latestRev") or ""

    if info["commitsBehind"] == 0 or (current_rev and target_rev and current_rev == target_rev):
        if info.get("gatedCommitsCount", 0) > 0:
            reporter.log(
                f"Caelestia CLI is at latest Python-compatible commit ({info['currentVersion']}). "
                f"{info['gatedCommitsCount']} newer commit(s) gated: {info['gatedReason']}."
            )
        else:
            reporter.log(f"Caelestia CLI already up to date ({info['currentVersion']}).")
        return True, ""

    if info.get("backend") == "cpp":
        if not authorize_sudo(reporter, "cli"):
            return False, "Sudo authorization failed"
        build_root = Path(tempfile.mkdtemp(prefix="caelestia-cli-build-"))
        src_dir = build_root / "src"
        bld_dir = build_root / "build"
        try:
            reporter.stage("cli", "checkout", f"Cloning C++ caelestia-cli ({target_rev[:7]})…")
            rc_clone = stream_process(
                ["git", "clone", "--single-branch", "--branch", "main", CLI_REPO_URL, str(src_dir)],
                reporter.log,
            )
            if rc_clone != 0:
                return False, "Failed to clone caelestia-cli"
            rc_co = run_cmd(["git", "-C", str(src_dir), "checkout", "-q", target_rev])
            if rc_co.returncode != 0:
                return False, f"Failed to checkout caelestia-cli {target_rev[:7]}"

            reporter.stage("cli", "configuring", "Configuring caelestia-cli CMake build…")
            rc_cfg = stream_process(
                [
                    "cmake",
                    "-B",
                    str(bld_dir),
                    "-S",
                    str(src_dir),
                    "-G",
                    "Ninja",
                    "-DCMAKE_BUILD_TYPE=Release",
                    "-DCMAKE_INSTALL_PREFIX=/usr",
                    "-DDISTRIBUTOR=Void-local",
                ],
                reporter.log,
            )
            if rc_cfg != 0:
                return False, "caelestia-cli CMake configuration failed"

            reporter.stage("cli", "building", "Compiling C++ caelestia-cli…")
            rc_bld = stream_process(["cmake", "--build", str(bld_dir)], reporter.log)
            if rc_bld != 0:
                return False, "caelestia-cli build failed"

            if not authorize_sudo(reporter, "cli"):
                return False, "Sudo authorization expired before caelestia-cli install"

            reporter.stage("cli", "installing", "Installing caelestia-cli to /usr/bin/caelestia…")
            rc_inst = stream_process(["sudo", "cmake", "--install", str(bld_dir)], reporter.log)
            if rc_inst != 0:
                return False, f"caelestia-cli install failed (exit {rc_inst})"
            reporter.log(f"Caelestia CLI updated ({current_rev[:7]} -> {target_rev[:7]}).")
            return True, ""
        finally:
            shutil.rmtree(build_root, ignore_errors=True)

    if not authorize_sudo(reporter, "cli"):
        return False, "Sudo authorization failed"

    pkg_spec = f"git+{CLI_REPO_URL}@{target_rev}" if target_rev else f"git+{CLI_REPO_URL}"
    reporter.stage("cli", "installing", "Building & upgrading /opt/caelestia-cli wheel…")
    rc = stream_process(
        [
            "sudo",
            str(CLI_PYTHON),
            "-m",
            "pip",
            "install",
            "--upgrade",
            "--no-cache-dir",
            pkg_spec,
        ],
        reporter.log,
    )
    if rc != 0:
        return False, f"pip upgrade exited with code {rc}"

    reporter.log("Caelestia CLI upgraded successfully.")
    return True, ""


def run_update_shell(reporter: UpdateReporter) -> Tuple[bool, bool, str]:
    """Returns (ok, shell_restart_required, error_msg)."""
    reporter.stage("shell", "checking", "Checking Caelestia Shell & Hyprland compatibility…")
    info = check_shell_updates()
    if not info["ok"]:
        return False, False, info["error"] or "Failed to check Caelestia Shell"

    current_rev = info["currentRev"]
    target_rev = info["targetRev"]

    if current_rev == target_rev:
        if info["gatedCommitsCount"] > 0:
            reporter.log(
                f"Caelestia Shell is at latest compatible commit ({info['shortCurrentRev']}). "
                f"{info['gatedCommitsCount']} newer commit(s) gated: {info['gatedReason']}."
            )
        else:
            reporter.log(f"Caelestia Shell is already up to date ({info['shortCurrentRev']}).")
        return True, False, ""

    reporter.stage("shell", "merging", "Validating 3-way merge against custom QML files in ~/dotfiles…")
    plan = compute_three_way_plan(
        SHELL_MIRROR_DIR,
        current_rev,
        target_rev,
        SHELL_LOCAL_DIR,
        path_filter=is_shell_runtime_path,
    )
    if not plan.clean:
        msg = (
            "3-way merge conflict detected against custom QML files; "
            "aborted before modifying any files."
        )
        reporter.conflict("shell", plan.conflicts, msg)
        return False, False, msg

    if not authorize_sudo(reporter, "shell"):
        return False, False, "Sudo authorization failed"

    build_root = Path(tempfile.mkdtemp(prefix="caelestia-shell-build-"))
    src_dir = build_root / "src"
    bld_dir = build_root / "build"

    try:
        reporter.stage("shell", "checkout", f"Cloning caelestia-shell source at {target_rev[:7]}…")
        rc_clone = stream_process(
            ["git", "clone", "--single-branch", "--branch", "main", SHELL_REPO_URL, str(src_dir)],
            reporter.log,
        )
        if rc_clone != 0:
            return False, False, "Failed to clone caelestia-shell repository"

        rc_co = run_cmd(["git", "-C", str(src_dir), "checkout", "-q", target_rev])
        if rc_co.returncode != 0:
            return False, False, f"Failed to checkout {target_rev[:7]}: {rc_co.stderr.strip()}"

        reporter.stage("shell", "configuring", "Configuring CMake build (Ninja, Release, plugin-only)…")
        rc_cfg = stream_process(
            [
                "cmake",
                "-B",
                str(bld_dir),
                "-S",
                str(src_dir),
                "-G",
                "Ninja",
                "-DCMAKE_BUILD_TYPE=Release",
                "-DCMAKE_INSTALL_PREFIX=/usr",
                "-DINSTALL_QMLDIR=lib/qt6/qml",
                "-DENABLE_MODULES=plugin",
                "-DDISTRIBUTOR=Void-local",
            ],
            reporter.log,
        )
        if rc_cfg != 0:
            return False, False, "CMake configuration failed"

        reporter.stage("shell", "building", "Compiling Caelestia C++ QML plugin…")

        def on_ninja_line(ln: str) -> None:
            reporter.log(ln)
            m_prog = re.match(r"^\[(\d+/\d+)\]\s+(.+)$", ln)
            if m_prog:
                reporter.stage(
                    "shell",
                    "building",
                    f"Compiling C++ plugin [{m_prog.group(1)}]…",
                )

        rc_bld = stream_process(["cmake", "--build", str(bld_dir)], on_ninja_line)
        if rc_bld != 0:
            return False, False, "C++ QML plugin build failed (system untouched)"

        # Keep sudo alive in case compilation took >1-2 minutes
        if not authorize_sudo(reporter, "shell"):
            return False, False, "Sudo authorization expired before plugin install"

        reporter.stage("shell", "installing", "Installing C++ QML plugin to /usr/lib/qt6/qml/Caelestia…")
        rc_inst = stream_process(["sudo", "cmake", "--install", str(bld_dir)], reporter.log)
        if rc_inst != 0:
            return False, False, f"cmake --install failed (exit {rc_inst})"

        reporter.stage("shell", "applying-qml", "Applying verified 3-way merged QML changes to ~/dotfiles…")
        backup_path = apply_merge_plan_atomically(
            "shell",
            SHELL_LOCAL_DIR,
            plan,
            current_rev,
            target_rev,
        )
        reporter.log(f"Saved pre-merge QML backup to {backup_path}")
        if plan.auto_merged:
            reporter.log(f"Cleanly 3-way merged custom files: {', '.join(plan.auto_merged)}")
        if plan.preserved_custom:
            reporter.log(f"Preserved custom files: {', '.join(plan.preserved_custom)}")

        reporter.log(
            f"Caelestia Shell updated ({current_rev[:7]} -> {target_rev[:7]}). "
            "Click 'Restart Shell' to load the new plugin & QML."
        )
        return True, True, ""
    finally:
        shutil.rmtree(build_root, ignore_errors=True)


def run_sync_dotfiles(
    reporter: UpdateReporter,
    commit_msg: str = "",
) -> Tuple[bool, str]:
    reporter.stage("dotfiles", "checking", "Checking ~/dotfiles status & GitHub remote…")
    info = check_dotfiles_repo()
    if not info.get("ok"):
        return False, info.get("error") or "Dotfiles repo unavailable"

    branch = info["branch"] or "main"
    changed_paths = [c["path"] for c in info.get("changedFiles", []) if c["status"] != "D"]

    # Step 1: Backup & commit uncommitted changes if working tree is dirty
    if info["dirtyCount"] > 0:
        if changed_paths:
            bkp = create_backup_archive(
                "dotfiles-sync",
                DOTFILES_DIR,
                changed_paths,
                info["currentRev"] or "HEAD",
                "working-tree",
            )
            reporter.log(f"Saved pre-sync working tree snapshot to {bkp}")

        msg = commit_msg.strip() or info.get("suggestedCommitMsg") or "sync: update dotfiles"
        reporter.stage("dotfiles", "committing", f"Staging & committing {info['dirtyCount']} file(s)…")
        rc_add = stream_process(["git", "-C", str(DOTFILES_DIR), "add", "-A"], reporter.log)
        if rc_add != 0:
            return False, "git add -A failed in ~/dotfiles"

        rc_commit = stream_process(
            ["git", "-C", str(DOTFILES_DIR), "commit", "-m", msg],
            reporter.log,
        )
        if rc_commit != 0:
            return False, "git commit failed in ~/dotfiles"

    # Re-check ahead/behind against origin/<branch>
    ab_res = run_cmd(
        ["git", "-C", str(DOTFILES_DIR), "rev-list", "--left-right", "--count", f"HEAD...origin/{branch}"]
    )
    ahead, behind = 0, 0
    if ab_res.returncode == 0 and ab_res.stdout.strip():
        parts = ab_res.stdout.strip().split()
        if len(parts) == 2:
            ahead, behind = int(parts[0]), int(parts[1])

    # Step 2: Pull --rebase if GitHub has newer commits (e.g. from another machine)
    if behind > 0:
        reporter.stage(
            "dotfiles",
            "pulling",
            f"Rebasing onto {behind} remote commit(s) from origin/{branch}…",
        )
        rc_pull = stream_process(
            ["git", "-C", str(DOTFILES_DIR), "pull", "--rebase", "origin", branch],
            reporter.log,
        )
        if rc_pull != 0:
            # Abort rebase immediately so live stowed configs never contain conflict markers
            conf_res = run_cmd(
                ["git", "-C", str(DOTFILES_DIR), "diff", "--name-only", "--diff-filter=U"]
            )
            conf_files = [ln.strip() for ln in conf_res.stdout.splitlines() if ln.strip()]
            run_cmd(["git", "-C", str(DOTFILES_DIR), "rebase", "--abort"])
            msg = (
                f"Rebase conflict with origin/{branch}; aborted rebase cleanly so ~/dotfiles "
                "remains intact."
            )
            reporter.conflict("dotfiles", conf_files or ["origin/" + branch], msg)
            return False, msg

        # Recompute ahead count after rebase
        ab_res2 = run_cmd(
            ["git", "-C", str(DOTFILES_DIR), "rev-list", "--left-right", "--count", f"HEAD...origin/{branch}"]
        )
        if ab_res2.returncode == 0 and len(ab_res2.stdout.split()) == 2:
            ahead = int(ab_res2.stdout.split()[0])

    # Step 3: Push to GitHub if local branch is ahead
    if ahead > 0:
        reporter.stage(
            "dotfiles",
            "pushing",
            f"Pushing {ahead} commit(s) to {info['remoteDisplay']} ({branch})…",
        )
        rc_push = stream_process(
            ["git", "-C", str(DOTFILES_DIR), "push", "origin", branch],
            reporter.log,
        )
        if rc_push != 0:
            return False, f"git push to origin/{branch} failed (exit {rc_push})"
        reporter.log(f"Successfully pushed ~/dotfiles to {info['remoteDisplay']} ({branch}).")
    elif info["dirtyCount"] == 0 and behind == 0:
        reporter.log(f"~/dotfiles is already completely synced with {info['remoteDisplay']} ({branch}).")

    return True, ""


def run_sync_dotfiles_pipeline(commit_msg: str = "", ndjson: bool = True) -> int:
    reporter = UpdateReporter(ndjson=ndjson)
    ok, err = run_sync_dotfiles(reporter, commit_msg=commit_msg)
    reporter.stage("dotfiles", "refreshing", "Refreshing repository status…")
    final_state = check_all()

    if ndjson:
        emit_ndjson(
            {
                "type": "done",
                "action": "sync-dotfiles",
                "ok": ok,
                "error": err,
                "needsShellRestart": False,
                "needsReboot": False,
                "state": final_state,
            }
        )
    else:
        print()
        if ok:
            print("\033[1;32m✔ ~/dotfiles synced with GitHub!\033[0m")
        else:
            print(f"\033[1;31m✘ Dotfiles sync stopped:\033[0m {err}")
    return 0 if ok else 1


def _snapshot_flatpak_versions(flatpak_bin: str) -> Dict[str, Tuple[str, str]]:
    res = run_cmd([flatpak_bin, "list", "--columns=application,name,version"], timeout=20)
    out: Dict[str, Tuple[str, str]] = {}
    if res.returncode == 0:
        for line in res.stdout.splitlines():
            cols = line.split("\t")
            if len(cols) >= 2:
                app_id = cols[0].strip()
                name = cols[1].strip() or app_id
                ver = cols[2].strip() if len(cols) >= 3 else ""
                if app_id:
                    out[app_id] = (name, ver)
    return out


def _snapshot_appman_versions(appman_bin: str) -> Dict[str, str]:
    res = run_cmd([appman_bin, "-f"], timeout=15, env={"LC_ALL": "C.UTF-8"})
    out: Dict[str, str] = {}
    if res.returncode == 0:
        ansi_re = re.compile(r"\x1b\[[0-9;]*[mK]")
        for raw in res.stdout.splitlines():
            line = ansi_re.sub("", raw).strip()
            if line.startswith("◆ "):
                parts = [p.strip() for p in line[2:].split("|")]
                if len(parts) >= 2:
                    out[parts[0]] = parts[1].replace("✓", "").strip()
    return out


def run_update_apps(reporter: UpdateReporter) -> Tuple[bool, str]:
    flatpak_bin = shutil.which("flatpak")
    appman_bin = shutil.which("appman")
    if not appman_bin:
        candidate = HOME / ".local" / "bin" / "appman"
        if candidate.exists():
            appman_bin = str(candidate)

    if not flatpak_bin and not appman_bin:
        reporter.stage("apps", "skipped", "Neither Flatpak nor AppMan is installed")
        return True, ""

    now_ts = int(time.time())
    now_str = dt.datetime.fromtimestamp(now_ts).strftime("%Y-%m-%d %H:%M")
    recorded_entries: List[Dict[str, Any]] = []
    errors: List[str] = []

    if flatpak_bin:
        reporter.stage("apps", "flatpak", "Updating Flatpak apps & runtimes…")
        before_fp = _snapshot_flatpak_versions(flatpak_bin)
        pending_fp: Dict[str, Tuple[str, str]] = {}
        res_pend = run_cmd(
            [flatpak_bin, "remote-ls", "--updates", "--columns=application,name,version"],
            timeout=25,
        )
        if res_pend.returncode == 0:
            for line in res_pend.stdout.splitlines():
                cols = line.split("\t")
                if len(cols) >= 2:
                    app_id = cols[0].strip()
                    name = cols[1].strip() or app_id
                    ver = cols[2].strip() if len(cols) >= 3 else ""
                    if app_id:
                        pending_fp[app_id] = (name, ver)

        fp_lines: List[str] = []

        def on_fp_line(line: str) -> None:
            fp_lines.append(line)
            reporter.log(f"[flatpak] {line}")

        rc_fp = stream_process([flatpak_bin, "update", "-y", "--noninteractive"], on_fp_line)
        after_fp = _snapshot_flatpak_versions(flatpak_bin)

        if rc_fp != 0:
            errors.append(f"flatpak update exited with code {rc_fp}")

        # Record any Flatpak apps/runtimes that were pending and are no longer or changed version
        updated_fp_ids: set[str] = set()
        for app_id, (name, new_ver_after) in after_fp.items():
            old_ver = before_fp.get(app_id, ("", ""))[1]
            if app_id in pending_fp or (old_ver and new_ver_after and old_ver != new_ver_after):
                updated_fp_ids.add(app_id)
                recorded_entries.append(
                    {
                        "id": app_id,
                        "name": name,
                        "source": "flatpak",
                        "oldVersion": old_ver,
                        "newVersion": new_ver_after or pending_fp.get(app_id, ("", ""))[1] or "updated",
                        "status": "updated",
                        "timestamp": now_ts,
                        "timeStr": now_str,
                    }
                )
        # Fallback: parse "Updating <id>..." lines if not caught by snapshot diff
        for line in fp_lines:
            m = re.search(r"\b(?:Updating|Updated)\s+([A-Za-z0-9_.-]+\.[A-Za-z0-9_.-]+)", line)
            if m:
                app_id = m.group(1)
                if app_id not in updated_fp_ids:
                    updated_fp_ids.add(app_id)
                    name = after_fp.get(app_id, (app_id, ""))[0]
                    recorded_entries.append(
                        {
                            "id": app_id,
                            "name": name,
                            "source": "flatpak",
                            "oldVersion": before_fp.get(app_id, ("", ""))[1],
                            "newVersion": after_fp.get(app_id, ("", "updated"))[1] or "updated",
                            "status": "updated",
                            "timestamp": now_ts,
                            "timeStr": now_str,
                        }
                    )

    if appman_bin:
        reporter.stage("apps", "appman", "Checking & updating AppMan apps…")
        before_am = _snapshot_appman_versions(appman_bin)
        am_lines: List[str] = []
        ansi_re = re.compile(r"\x1b\[[0-9;]*[mK]")

        def on_am_line(line: str) -> None:
            clean = ansi_re.sub("", line).strip()
            if clean:
                am_lines.append(clean)
                reporter.log(f"[appman] {clean}")

        rc_am = stream_process([appman_bin, "-u"], on_am_line)
        after_am = _snapshot_appman_versions(appman_bin)

        if rc_am != 0:
            errors.append(f"appman -u exited with code {rc_am}")

        updated_am_names: set[str] = set()
        for app_name, new_ver in after_am.items():
            old_ver = before_am.get(app_name, "")
            if old_ver and new_ver and old_ver != new_ver:
                updated_am_names.add(app_name)
                recorded_entries.append(
                    {
                        "id": app_name,
                        "name": app_name,
                        "source": "appman",
                        "oldVersion": old_ver,
                        "newVersion": new_ver,
                        "status": "updated",
                        "timestamp": now_ts,
                        "timeStr": now_str,
                    }
                )

        for line in am_lines:
            # AppMan prints lines like: `◆ <app> : ... updated` or `<app> has been updated`
            m = re.match(r"^(?:[◆✔•]\s*)?([a-zA-Z0-9._-]+)\b.*?\bupdated\b", line, re.IGNORECASE)
            if m:
                app_name = m.group(1)
                if app_name in after_am and app_name not in updated_am_names:
                    updated_am_names.add(app_name)
                    recorded_entries.append(
                        {
                            "id": app_name,
                            "name": app_name,
                            "source": "appman",
                            "oldVersion": before_am.get(app_name, ""),
                            "newVersion": after_am.get(app_name, "updated"),
                            "status": "updated",
                            "timestamp": now_ts,
                            "timeStr": now_str,
                        }
                    )

    if recorded_entries:
        record_app_updates_history(recorded_entries)
        reporter.log(f"Recorded {len(recorded_entries)} updated app(s) to history.")

    return len(errors) == 0, "; ".join(errors)


def run_update_pipeline(target: str, ndjson: bool = True) -> int:
    reporter = UpdateReporter(ndjson=ndjson)
    valid_targets = ("all", "void", "dots", "lib", "cli", "shell", "apps")
    if target not in valid_targets:
        err = f"Invalid update target '{target}'. Expected one of {valid_targets}."
        if ndjson:
            emit_ndjson({"type": "done", "ok": False, "error": err})
        else:
            print(f"Error: {err}", file=sys.stderr)
        return 1

    # Order guarantees Void updates Hyprland before Shell checks its Hyprland version gate,
    # and caelestia-lib updates before CLI and Shell rebuild against it.
    if target == "all":
        steps = ["void", "dots", "lib", "cli", "shell", "apps"]
    elif target in ("cli", "shell"):
        steps = ["lib", target]
    else:
        steps = [target]

    overall_ok = True
    errors: List[str] = []
    needs_shell_restart = False
    needs_reboot = False

    for step in steps:
        if step == "void":
            ok, reb, err = run_update_void(reporter)
            needs_reboot = needs_reboot or reb
        elif step == "dots":
            ok, err = run_update_dots(reporter)
        elif step == "lib":
            ok, err = run_update_lib(reporter)
        elif step == "cli":
            ok, err = run_update_cli(reporter)
        elif step == "shell":
            ok, rst, err = run_update_shell(reporter)
            needs_shell_restart = needs_shell_restart or rst
        elif step == "apps":
            ok, err = run_update_apps(reporter)
        else:
            ok, err = False, f"Unknown step {step}"

        if not ok:
            overall_ok = False
            if err:
                errors.append(f"{step}: {err}")

    reporter.stage("all", "refreshing", "Refreshing system & repository state…")
    final_state = check_all()
    summary_error = "; ".join(errors)

    if ndjson:
        emit_ndjson(
            {
                "type": "done",
                "ok": overall_ok,
                "error": summary_error,
                "needsShellRestart": needs_shell_restart,
                "needsReboot": needs_reboot,
                "state": final_state,
            }
        )
    else:
        print()
        if overall_ok:
            print("\033[1;32m✔ Update completed successfully!\033[0m")
        else:
            print(f"\033[1;31m✘ Update finished with errors:\033[0m {summary_error}")
        if needs_shell_restart:
            print("\033[1;33m! Caelestia Shell was updated — restart shell to apply.\033[0m")
        if needs_reboot:
            print("\033[1;33m! Kernel update installed — reboot recommended.\033[0m")

    return 0 if overall_ok else 1


def run_interactive_cli(target: str, extra_arg: str = "") -> int:
    print("\033[1;35m╭──────────────────────────────────────────────────────────╮\033[0m")
    print("\033[1;35m│       Void Linux & Caelestia Safe Config Updater        │\033[0m")
    print("\033[1;35m╰──────────────────────────────────────────────────────────╯\033[0m")
    print(f"Target: \033[1m{target}\033[0m (custom ~/dotfiles configs protected)\n")

    if target == "sync-dotfiles":
        rc = run_sync_dotfiles_pipeline(commit_msg=extra_arg, ndjson=False)
    else:
        rc = run_update_pipeline(target, ndjson=False)

    # Notify running Quickshell Nexus UI via IPC to reload status
    subprocess.run(
        ["qs", "-c", "caelestia", "ipc", "call", "updates", "reload"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )

    print("\nPress \033[1mEnter\033[0m to close this window…", end="", flush=True)
    try:
        input()
    except EOFError:
        pass
    return rc


# ---------------------------------------------------------------------------
# Isolated Unit Self-Test (verifies 3-way merge, conflict abort, and rollback)
# ---------------------------------------------------------------------------


def run_self_test() -> Dict[str, Any]:
    with tempfile.TemporaryDirectory(prefix="caelestia-updater-selftest-") as tmp:
        tmp_p = Path(tmp)
        upstream = tmp_p / "upstream"
        local_dir = tmp_p / "local"
        upstream.mkdir()
        (local_dir / "modules").mkdir(parents=True)

        run_cmd(["git", "init", "-q", "-b", "main"], cwd=upstream)
        run_cmd(["git", "config", "user.email", "test@example.com"], cwd=upstream)
        run_cmd(["git", "config", "user.name", "Test"], cwd=upstream)

        base_qml = "\n".join([f"line {i}" for i in range(1, 21)]) + "\n"
        (upstream / "modules").mkdir()
        (upstream / "modules" / "Test.qml").write_text(base_qml, encoding="utf-8")
        run_cmd(["git", "add", "."], cwd=upstream)
        run_cmd(["git", "commit", "-q", "-m", "base"], cwd=upstream)
        base_rev = resolve_git_rev(upstream, "HEAD") or ""

        # Local user edits line 2 AND has a custom-only file CustomPage.qml
        local_lines = base_qml.splitlines()
        local_lines[1] = "line 2 (USER CUSTOMIZED)"
        local_qml = "\n".join(local_lines) + "\n"
        (local_dir / "modules" / "Test.qml").write_text(local_qml, encoding="utf-8")
        (local_dir / "modules" / "CustomPage.qml").write_text("Custom {}", encoding="utf-8")

        # Case 1: Upstream edits line 19 (non-overlapping -> clean 3-way merge!)
        up_clean_lines = base_qml.splitlines()
        up_clean_lines[18] = "line 19 (UPSTREAM FEATURE)"
        (upstream / "modules" / "Test.qml").write_text(
            "\n".join(up_clean_lines) + "\n", encoding="utf-8"
        )
        run_cmd(["git", "commit", "-am", "upstream non-overlapping"], cwd=upstream)
        clean_rev = resolve_git_rev(upstream, "HEAD") or ""

        plan_clean = compute_three_way_plan(
            upstream, base_rev, clean_rev, local_dir, path_filter=is_shell_runtime_path
        )
        assert plan_clean.clean, "Expected clean 3-way merge"
        assert "modules/Test.qml" in plan_clean.auto_merged

        bkp = apply_merge_plan_atomically("selftest", local_dir, plan_clean, base_rev, clean_rev)
        merged_text = (local_dir / "modules" / "Test.qml").read_text(encoding="utf-8")
        assert "line 2 (USER CUSTOMIZED)" in merged_text
        assert "line 19 (UPSTREAM FEATURE)" in merged_text
        assert (local_dir / "modules" / "CustomPage.qml").read_text(encoding="utf-8") == "Custom {}"

        # Verify backup rollback restores original local state cleanly
        restore_res = restore_backup_archive(bkp)
        assert restore_res["ok"]
        assert (local_dir / "modules" / "Test.qml").read_text(encoding="utf-8") == local_qml
        bkp.unlink(missing_ok=True)

        # Case 2: Upstream ALSO edits line 2 differently -> conflict detected, zero files modified!
        up_conf_lines = up_clean_lines[:]
        up_conf_lines[1] = "line 2 (UPSTREAM BREAKING CHANGE)"
        (upstream / "modules" / "Test.qml").write_text(
            "\n".join(up_conf_lines) + "\n", encoding="utf-8"
        )
        run_cmd(["git", "commit", "-am", "upstream conflicting"], cwd=upstream)
        conf_rev = resolve_git_rev(upstream, "HEAD") or ""

        plan_conf = compute_three_way_plan(
            upstream, base_rev, conf_rev, local_dir, path_filter=is_shell_runtime_path
        )
        assert not plan_conf.clean, "Expected conflict detection"
        assert "modules/Test.qml" in plan_conf.conflicts
        assert (local_dir / "modules" / "Test.qml").read_text(encoding="utf-8") == local_qml
        assert "<<<<<<<" not in (local_dir / "modules" / "Test.qml").read_text(encoding="utf-8")

        # Case 3: Dotfiles GitHub sync (dirty local + behind remote -> commit, pull --rebase, push)
        global DOTFILES_DIR
        orig_dotfiles = DOTFILES_DIR
        try:
            remote_bare = tmp_p / "remote.git"
            peer_clone = tmp_p / "peer"
            my_dots = tmp_p / "my_dots"
            run_cmd(["git", "init", "--bare", "-q", "-b", "main", str(remote_bare)])
            run_cmd(["git", "clone", "-q", str(remote_bare), str(peer_clone)])
            for repo in (peer_clone,):
                run_cmd(["git", "config", "user.email", "test@example.com"], cwd=repo)
                run_cmd(["git", "config", "user.name", "Test"], cwd=repo)
            (peer_clone / "README.md").write_text("init\n", encoding="utf-8")
            (peer_clone / "shell.json").write_text("{\"a\": 1}\n", encoding="utf-8")
            run_cmd(["git", "add", "."], cwd=peer_clone)
            run_cmd(["git", "commit", "-q", "-m", "init"], cwd=peer_clone)
            run_cmd(["git", "push", "-q", "-u", "origin", "main"], cwd=peer_clone)

            run_cmd(["git", "clone", "-q", str(remote_bare), str(my_dots)])
            run_cmd(["git", "config", "user.email", "test@example.com"], cwd=my_dots)
            run_cmd(["git", "config", "user.name", "Test"], cwd=my_dots)

            # Peer pushes an update to README.md on origin/main
            (peer_clone / "README.md").write_text("init\nremote line\n", encoding="utf-8")
            run_cmd(["git", "commit", "-am", "remote readme update"], cwd=peer_clone)
            run_cmd(["git", "push", "-q", "origin", "main"], cwd=peer_clone)

            # Local user has uncommitted edit in shell.json
            (my_dots / "shell.json").write_text("{\"a\": 2}\n", encoding="utf-8")
            DOTFILES_DIR = my_dots

            silent_rep = UpdateReporter(ndjson=False)
            ok_sync, err_sync = run_sync_dotfiles(silent_rep, commit_msg="test sync")
            assert ok_sync, f"Expected clean dotfiles sync, got: {err_sync}"
            # Remove test backup created during sync
            for b in sorted(BACKUP_DIR.glob("dotfiles-sync-*.tar.gz"), key=lambda f: f.stat().st_mtime, reverse=True)[:1]:
                b.unlink(missing_ok=True)
            st_after = check_dotfiles_repo()
            assert st_after["inSync"], "Expected dotfiles inSync == True after sync"
            assert "remote line" in (my_dots / "README.md").read_text(encoding="utf-8")
        finally:
            DOTFILES_DIR = orig_dotfiles

    return {
        "ok": True,
        "testsPassed": [
            "clean_3way_merge_same_file",
            "custom_only_file_preserved",
            "backup_archive_and_rollback",
            "overlapping_conflict_blocks_with_zero_disk_changes",
            "dotfiles_github_sync_commit_rebase_and_push",
        ],
    }


def main() -> None:
    args = sys.argv[1:]
    cmd = args[0] if args else "check"

    try:
        if cmd == "check":
            print(json.dumps(check_all(), ensure_ascii=False))
        elif cmd == "update":
            target = args[1] if len(args) > 1 else "all"
            sys.exit(run_update_pipeline(target, ndjson=True))
        elif cmd == "sync-dotfiles":
            commit_msg = args[1] if len(args) > 1 else ""
            sys.exit(run_sync_dotfiles_pipeline(commit_msg=commit_msg, ndjson=True))
        elif cmd == "interactive-cli":
            target = args[1] if len(args) > 1 else "all"
            extra = args[2] if len(args) > 2 else ""
            sys.exit(run_interactive_cli(target, extra_arg=extra))
        elif cmd == "restore-backup":
            if len(args) < 2:
                print(json.dumps({"ok": False, "error": "Missing backup archive path"}))
                sys.exit(1)
            print(json.dumps(restore_backup_archive(Path(args[1])), ensure_ascii=False))
        elif cmd == "self-test":
            print(json.dumps(run_self_test(), indent=2))
        else:
            print(json.dumps({"ok": False, "error": f"Unknown command: {cmd}"}))
            sys.exit(1)
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}))
        sys.exit(1)


if __name__ == "__main__":
    main()
