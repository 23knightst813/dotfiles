#!/usr/bin/env python3
"""
Backend helper for the Caelestia Nexus Keyboard Shortcuts settings page.
Reads and surgically updates:
  - ~/.config/caelestia/hypr-vars.lua (realpath in ~/dotfiles)
  - ~/.config/caelestia/hypr-user.lua (realpath in ~/dotfiles)
  - ~/.config/caelestia/hypr-host.lua (realpath in ~/dotfiles)
  - ~/.config/hypr/variables.lua (upstream defaults)
  - ~/dotfiles/system/keyd/default.conf (and compares with /etc/keyd/default.conf)
"""

import json
import os
import re
import subprocess
import sys
from typing import Any, Dict, List, Optional, Tuple

HOME = os.path.expanduser("~")
HYPR_VARS_LINK = os.path.join(HOME, ".config/caelestia/hypr-vars.lua")
HYPR_USER_LINK = os.path.join(HOME, ".config/caelestia/hypr-user.lua")
HYPR_HOST_LINK = os.path.join(HOME, ".config/caelestia/hypr-host.lua")
HYPR_BASE_VARS = os.path.realpath(os.path.join(HOME, ".config/hypr/variables.lua"))
KEYD_DOTFILES = os.path.realpath(os.path.join(HOME, "dotfiles/system/keyd/default.conf"))
KEYD_ETC = "/etc/keyd/default.conf"

# Metadata for all 56 Caelestia kb* variables, grouped into sections
SECTIONS_META = [
    {
        "id": "workspaces",
        "title": "Workspaces",
        "icon": "grid_view",
        "description": "Switch workspaces and move windows across workspaces",
    },
    {
        "id": "windows",
        "title": "Windows & Groups",
        "icon": "web_asset",
        "description": "Focus, move, resize, cycle, float, fullscreen, and tab-group windows",
    },
    {
        "id": "special_ws",
        "title": "Special Workspaces",
        "icon": "layers",
        "description": "Scratchpad, system monitor, music, communication, and todo workspaces",
    },
    {
        "id": "apps",
        "title": "Applications",
        "icon": "apps",
        "description": "Launch default terminal, browser, editor, file manager, and audio settings",
    },
    {
        "id": "shell",
        "title": "Shell & Session",
        "icon": "dock_to_bottom",
        "description": "App launcher, sidebar, notifications, panels, lock screen, and power menu",
    },
    {
        "id": "utilities",
        "title": "Screenshots, Recording & Clipboard",
        "icon": "screenshot_region",
        "description": "Screen capture, screen recording, color picker, clipboard, and emoji picker",
    },
    {
        "id": "media",
        "title": "Media, Volume & Brightness",
        "icon": "volume_up",
        "description": "Playback controls, speaker/mic mute, volume, and display brightness",
    },
    {
        "id": "universal",
        "title": "Universal, Plugin & App Hotkeys",
        "icon": "extension",
        "description": "GloView Mission Control, GPU instant replay (gsr-replay), hardware app triggers, and Wayland app global shortcuts",
    },
    {
        "id": "custom",
        "title": "Custom & Host Overrides",
        "icon": "tune",
        "description": "Direct hl.bind(...) rules in hypr-user.lua (shared) and hypr-host.lua (this machine)",
    },
    {
        "id": "keyd",
        "title": "Keyd System Remapping (macOS Layer)",
        "icon": "keyboard_Command_key",
        "description": "Low-level modifier layers, Option word navigation, and Cmd-to-Ctrl app shortcuts",
    },
]

# (var_name, section_id, title, description, is_mod_only)
KB_VARIABLES_META: List[Tuple[str, str, str, str, bool]] = [
    # Workspaces
    ("kbGoToWs", "workspaces", "Go to workspace (1–10)", "Modifier prefix combined with number keys 1–0 to focus workspace 1–10", True),
    ("kbGoToWsGroup", "workspaces", "Go to workspace in group (1–10)", "Modifier prefix combined with keys 1–0 to switch within workspace group", True),
    ("kbMoveWinToWs", "workspaces", "Move window to workspace (1–10)", "Modifier prefix combined with keys 1–0 to move active window", True),
    ("kbMoveWinToWsSilent", "workspaces", "Move window to workspace silently (1–10)", "Modifier prefix combined with keys 1–0 to move window without switching focus", True),
    ("kbMoveWinToWsGroup", "workspaces", "Move window to workspace group (1–10)", "Modifier prefix combined with keys 1–0 to move active window to group", True),
    ("kbNextWs", "workspaces", "Next workspace", "Switch to next workspace (+1)", False),
    ("kbPrevWs", "workspaces", "Previous workspace", "Switch to previous workspace (-1)", False),
    ("kbNextWsGroup", "workspaces", "Next workspace group", "Switch to next workspace group (+10)", False),
    ("kbPrevWsGroup", "workspaces", "Previous workspace group", "Switch to previous workspace group (-10)", False),
    ("kbMoveWinToWsNext", "workspaces", "Move window to next workspace", "Move active window to workspace +1", False),
    ("kbMoveWinToWsPrev", "workspaces", "Move window to previous workspace", "Move active window to workspace -1", False),
    ("kbMoveWinToWsSpecial", "workspaces", "Move window to special workspace", "Send active window into special:special scratchpad", False),
    ("kbMoveWinFromWsSpecial", "workspaces", "Restore window from special workspace", "Move active window out of special workspace back to current workspace", False),

    # Windows & Groups
    ("kbCloseWindow", "windows", "Close active window", "Close the currently focused window", False),
    ("kbWindowFullscreen", "windows", "Toggle fullscreen", "Toggle true fullscreen mode on active window", False),
    ("kbWindowBorderedFullscreen", "windows", "Toggle maximise (bordered fullscreen)", "Maximise window while keeping shell bar and borders visible", False),
    ("kbToggleWindowFloating", "windows", "Toggle floating mode", "Switch active window between tiled and floating layout", False),
    ("kbWindowCycleNext", "windows", "Cycle next window", "Focus next window in active workspace", False),
    ("kbWindowCyclePrev", "windows", "Cycle previous window", "Focus previous window in active workspace", False),
    ("kbWindowGroupCycleNext", "windows", "Next tab in window group", "Activate next window in current tab group", False),
    ("kbWindowGroupCyclePrev", "windows", "Previous tab in window group", "Activate previous window in current tab group", False),
    ("kbToggleGroup", "windows", "Toggle window tab group", "Create or dissolve a window tab group", False),
    ("kbUngroup", "windows", "Remove window from group", "Move active window out of its tab group", False),
    ("kbGroupLockActive", "windows", "Lock active window group", "Lock or unlock the current window group", False),
    ("kbCenterWindow", "windows", "Center floating window", "Center the active floating window on screen", False),
    ("kbNormalizeWindow", "windows", "Normalize & center window", "Resize window to 55%×70% of screen and center it", False),
    ("kbWindowPip", "windows", "Picture-in-Picture mode", "Float, resize, and pin window in corner", False),
    ("kbPinWindow", "windows", "Pin floating window", "Pin floating window so it stays visible on all workspaces", False),
    ("kbMoveWindow", "windows", "Drag / move window", "Hold key to drag window with cursor (also SUPER + Left Click)", False),
    ("kbResizeWindow", "windows", "Drag-resize window", "Hold key to resize window with cursor (also SUPER + Right Click)", False),
    ("kbWindowDecreaseWidth", "windows", "Decrease window width", "Shrink active window width by 10px", False),
    ("kbWindowIncreaseWidth", "windows", "Increase window width", "Expand active window width by 10px", False),
    ("kbWindowDecreaseHeight", "windows", "Decrease window height", "Shrink active window height by 10px", False),
    ("kbWindowIncreaseHeight", "windows", "Increase window height", "Expand active window height by 10px", False),

    # Special Workspaces
    ("kbSpecialWs", "special_ws", "Toggle special workspace", "Show or hide the main special scratchpad workspace", False),
    ("kbSystemMonitorWs", "special_ws", "Toggle system monitor workspace", "Show or hide the btop/sysmon special workspace", False),
    ("kbMusicWs", "special_ws", "Toggle music workspace", "Show or hide the music player special workspace", False),
    ("kbCommunicationWs", "special_ws", "Toggle communication workspace", "Show or hide Discord/chat special workspace", False),
    ("kbTodoWs", "special_ws", "Toggle todo workspace", "Show or hide todo special workspace", False),

    # Applications
    ("kbTerminal", "apps", "Launch terminal", "Open configured default terminal emulator (foot)", False),
    ("kbBrowser", "apps", "Launch web browser", "Open configured web browser", False),
    ("kbEditor", "apps", "Launch code editor", "Open configured text/code editor", False),
    ("kbFileExplorer", "apps", "Launch file manager", "Open configured file manager (thunar)", False),
    ("kbAudioSettings", "apps", "Launch audio mixer", "Open audio volume control app (pwvucontrol)", False),

    # Shell & Session
    ("kbLauncher", "shell", "Toggle app launcher", "Open or close the Caelestia launcher drawer", False),
    ("kbSession", "shell", "Toggle session / power menu", "Open or close the logout/reboot/shutdown menu", False),
    ("kbShowSidebar", "shell", "Toggle notification sidebar", "Open or close the notification & quick-settings sidebar", False),
    ("kbClearNotifs", "shell", "Clear all notifications", "Dismiss all active notifications", False),
    ("kbShowPanels", "shell", "Toggle all shell drawers", "Show or hide launcher, dashboard, OSD, and utilities", False),
    ("kbLock", "shell", "Lock screen", "Engage the Caelestia lock screen immediately", False),
    ("kbRestoreLock", "shell", "Restart shell daemon & lock", "Relaunch caelestia shell daemon and lock screen", False),
    ("kbSleep", "shell", "Suspend system", "Execute configured sleep/suspend command", False),

    # Utilities
    ("kbScreenshot", "utilities", "Fullscreen screenshot", "Capture the entire screen via caelestia screenshot", False),
    ("kbScreenshotFreeze", "utilities", "Region screenshot (freeze screen)", "Freeze screen and open area picker for screenshot", False),
    ("kbScreenshotRegion", "utilities", "Region screenshot (live)", "Open area picker to capture a screen region", False),
    ("kbRecord", "utilities", "Record screen", "Start or stop full-screen video recording", False),
    ("kbRecordSound", "utilities", "Record screen with audio", "Start or stop screen recording with system audio", False),
    ("kbRecordRegion", "utilities", "Record screen region", "Select a region to record video", False),
    ("kbColorPicker", "utilities", "Color picker", "Pick any pixel color on screen to clipboard (hyprpicker)", False),
    ("kbClipboard", "utilities", "Clipboard history", "Search clipboard history via cliphist + fuzzel", False),
    ("kbClipboardDel", "utilities", "Delete clipboard item", "Remove an entry from clipboard history via fuzzel", False),
    ("kbClipboardPasteLatest", "utilities", "Auto-type latest clipboard entry", "Type most recent clipboard text using ydotool", False),
    ("kbEmoji", "utilities", "Emoji & symbol picker", "Open Caelestia emoji picker via fuzzel", False),

    # Media
    ("kbMediaToggle", "media", "Play / Pause media", "Toggle playback on active media player (also XF86AudioPlay)", False),
    ("kbMediaNext", "media", "Next track", "Skip to next track (also XF86AudioNext)", False),
    ("kbMediaPrev", "media", "Previous track", "Previous track (also XF86AudioPrev)", False),
    ("kbMediaStop", "media", "Stop playback", "Stop media playback (also XF86AudioStop)", False),
    ("kbVolumeMute", "media", "Mute speaker output", "Toggle mute on default audio sink (also XF86AudioMute)", False),
]

# Built-in fixed binds from ~/.config/hypr/hyprland/keybinds.lua
BUILTIN_FIXED_BINDS = [
    {
        "builtinId": "builtin:focus_left",
        "section": "windows",
        "title": "Focus window left",
        "description": "Built-in directional focus (keybinds.lua)",
        "defaultBinds": ["SUPER + left"],
        "actionExpr": 'hl.dsp.focus({ direction = "left" })',
    },
    {
        "builtinId": "builtin:focus_right",
        "section": "windows",
        "title": "Focus window right",
        "description": "Built-in directional focus (keybinds.lua)",
        "defaultBinds": ["SUPER + right"],
        "actionExpr": 'hl.dsp.focus({ direction = "right" })',
    },
    {
        "builtinId": "builtin:focus_up",
        "section": "windows",
        "title": "Focus window up",
        "description": "Built-in directional focus (keybinds.lua)",
        "defaultBinds": ["SUPER + up"],
        "actionExpr": 'hl.dsp.focus({ direction = "up" })',
    },
    {
        "builtinId": "builtin:focus_down",
        "section": "windows",
        "title": "Focus window down",
        "description": "Built-in directional focus (keybinds.lua)",
        "defaultBinds": ["SUPER + down"],
        "actionExpr": 'hl.dsp.focus({ direction = "down" })',
    },
    {
        "builtinId": "builtin:move_left",
        "section": "windows",
        "title": "Move window left",
        "description": "Built-in directional window move (keybinds.lua)",
        "defaultBinds": ["SUPER + SHIFT + left"],
        "actionExpr": 'hl.dsp.window.move({ direction = "left" })',
    },
    {
        "builtinId": "builtin:move_right",
        "section": "windows",
        "title": "Move window right",
        "description": "Built-in directional window move (keybinds.lua)",
        "defaultBinds": ["SUPER + SHIFT + right"],
        "actionExpr": 'hl.dsp.window.move({ direction = "right" })',
    },
    {
        "builtinId": "builtin:move_up",
        "section": "windows",
        "title": "Move window up",
        "description": "Built-in directional window move (keybinds.lua)",
        "defaultBinds": ["SUPER + SHIFT + up"],
        "actionExpr": 'hl.dsp.window.move({ direction = "up" })',
    },
    {
        "builtinId": "builtin:move_down",
        "section": "windows",
        "title": "Move window down",
        "description": "Built-in directional window move (keybinds.lua)",
        "defaultBinds": ["SUPER + SHIFT + down"],
        "actionExpr": 'hl.dsp.window.move({ direction = "down" })',
    },
    {
        "builtinId": "builtin:volume_up",
        "section": "media",
        "title": "Raise volume (Hardware key)",
        "description": "Increase default audio sink volume by volumeStep%",
        "defaultBinds": ["XF86AudioRaiseVolume"],
        "actionExpr": 'hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 10%+")',
    },
    {
        "builtinId": "builtin:volume_down",
        "section": "media",
        "title": "Lower volume (Hardware key)",
        "description": "Decrease default audio sink volume by volumeStep%",
        "defaultBinds": ["XF86AudioLowerVolume"],
        "actionExpr": 'hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume @DEFAULT_AUDIO_SINK@ 10%-")',
    },
    {
        "builtinId": "builtin:mic_mute",
        "section": "media",
        "title": "Mute microphone (Hardware key)",
        "description": "Toggle mute on default audio source",
        "defaultBinds": ["XF86AudioMicMute"],
        "actionExpr": 'hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle")',
    },
    {
        "builtinId": "builtin:brightness_up",
        "section": "media",
        "title": "Brightness up (Hardware key)",
        "description": "Increase display brightness via caelestia:brightnessUp",
        "defaultBinds": ["XF86MonBrightnessUp"],
        "actionExpr": 'hl.dsp.global("caelestia:brightnessUp")',
    },
    {
        "builtinId": "builtin:brightness_down",
        "section": "media",
        "title": "Brightness down (Hardware key)",
        "description": "Decrease display brightness via caelestia:brightnessDown",
        "defaultBinds": ["XF86MonBrightnessDown"],
        "actionExpr": 'hl.dsp.global("caelestia:brightnessDown")',
    },
]

KEYD_SECTION_TITLES = {
    "main": ("Main Physical Modifier Remapping", "Base hardware key layer mappings (below XKB/Wayland)"),
    "opt_layer:A": ("Mac Option Layer (Physical Left Alt)", "Word-by-word navigation and deletion"),
    "opt_layer+shift": ("Mac Option + Shift Layer", "Word-by-word text selection"),
    "win_ctrl:C": ("Physical Left Win (Control) Layer", "Acts as Control except overrides listed below"),
    "win_ctrl+opt_layer": ("Physical Left Win + Alt Layer", "Combined Control + Option overrides"),
    "meta": ("Mac Command Layer (Physical Left Ctrl)", "Translates Cmd+<letter> to Ctrl+<letter> for focused apps; unmapped keys pass SUPER to Hyprland"),
}


def read_text(path: str) -> str:
    if not os.path.exists(path):
        return ""
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def write_text(link_or_path: str, content: str) -> str:
    real = os.path.realpath(link_or_path)
    os.makedirs(os.path.dirname(real), exist_ok=True)
    with open(real, "w", encoding="utf-8") as f:
        f.write(content)
    return real


def reload_hyprland() -> bool:
    try:
        res = subprocess.run(
            ["hyprctl", "reload"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=5,
        )
        return res.returncode == 0
    except Exception:
        return False


def parse_lua_kb_vars(text: str) -> Dict[str, List[str]]:
    """Parse kb* assignments from a Lua table return file."""
    result: Dict[str, List[str]] = {}
    pattern = re.compile(
        r"^\s*(kb[A-Za-z0-9_]+)\s*=\s*(\{[^}]*\}|\"[^\"]*\"|'[^']*')",
        re.MULTILINE,
    )
    str_pattern = re.compile(r"\"([^\"]*)\"|'([^']*)'")
    for m in pattern.finditer(text):
        var_name = m.group(1)
        raw_val = m.group(2).strip()
        binds: List[str] = []
        for sm in str_pattern.finditer(raw_val):
            s = (sm.group(1) if sm.group(1) is not None else sm.group(2)).strip()
            if s:
                binds.append(s)
        result[var_name] = binds
    return result


def split_top_level_args(arg_str: str) -> List[str]:
    """Split arguments inside hl.bind(...) at top-level commas."""
    parts: List[str] = []
    cur: List[str] = []
    depth_paren = 0
    depth_brace = 0
    in_str: Optional[str] = None
    escape = False

    for ch in arg_str:
        if escape:
            cur.append(ch)
            escape = False
            continue
        if ch == "\\":
            cur.append(ch)
            escape = True
            continue
        if in_str:
            cur.append(ch)
            if ch == in_str:
                in_str = None
            continue
        if ch in ('"', "'"):
            in_str = ch
            cur.append(ch)
            continue
        if ch == "(":
            depth_paren += 1
            cur.append(ch)
        elif ch == ")":
            depth_paren = max(0, depth_paren - 1)
            cur.append(ch)
        elif ch == "{":
            depth_brace += 1
            cur.append(ch)
        elif ch == "}":
            depth_brace = max(0, depth_brace - 1)
            cur.append(ch)
        elif ch == "," and depth_paren == 0 and depth_brace == 0:
            parts.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
    if cur:
        parts.append("".join(cur).strip())
    return parts


def summarize_lua_action(action_expr: str) -> Tuple[str, str, str]:
    """
    Return (actionType, actionTarget, humanSummary) from a Lua hl.dsp.* expression.
    actionType in: 'exec', 'global', 'move_ws', 'toggle_special', 'focus', 'lua'
    """
    s = action_expr.strip()
    m_exec = re.match(r'^hl\.dsp\.exec_cmd\(\s*(["\'])(.*)\1\s*\)$', s)
    if m_exec:
        cmd = m_exec.group(2)
        return ("exec", cmd, f"Run: {cmd}")

    m_exec_long = re.match(r"^hl\.dsp\.exec_cmd\(\s*\[\[(.*)\]\]\s*\)$", s)
    if m_exec_long:
        cmd = m_exec_long.group(1)
        return ("exec", cmd, f"Run: {cmd}")

    m_exec_home = re.match(r'^hl\.dsp\.exec_cmd\(\s*home\s*\.\.\s*(["\'])(.*)\1\s*\)$', s)
    if m_exec_home:
        rel = m_exec_home.group(2)
        cmd = f"~{rel}"
        return ("exec", cmd, f"Run: {cmd}")

    m_glob = re.match(r'^hl\.dsp\.global\(\s*(["\'])(.*)\1\s*\)$', s)
    if m_glob:
        target = m_glob.group(2)
        return ("global", target, f"Shell action: {target}")

    m_plugin = re.match(r"^hl\.plugin\.([A-Za-z0-9_]+)\.([A-Za-z0-9_]+)$", s)
    if m_plugin:
        return ("lua", s, f"Plugin action: {m_plugin.group(1)}.{m_plugin.group(2)}")

    if s == "hl.dsp.window.drag()":
        return ("lua", s, "Drag window with mouse")
    if s == "hl.dsp.window.resize()":
        return ("lua", s, "Resize window with mouse")
    if s == "fullscreen_screenshot":
        return ("lua", s, "Game-aware fullscreen screenshot")

    m_spec = re.match(r'^hl\.dsp\.workspace\.toggle_special\(\s*(["\'])(.*)\1\s*\)$', s)
    if m_spec:
        ws = m_spec.group(2)
        return ("toggle_special", ws, f"Toggle special workspace: {ws}")

    m_move = re.match(
        r'^hl\.dsp\.window\.move\(\{\s*workspace\s*=\s*(["\'])(.*?)\1(?:\s*,\s*follow\s*=\s*(true|false))?\s*\}\)$',
        s,
    )
    if m_move:
        ws = m_move.group(2)
        follow = m_move.group(3)
        suffix = " (silent)" if follow == "false" else ""
        return ("move_ws", ws, f"Move window to {ws}{suffix}")

    return ("lua", s, s)


def build_lua_action_expr(action_type: str, action_target: str) -> str:
    t = action_target.strip()
    if action_type == "exec":
        if t.startswith("~/"):
            escaped = t[1:].replace("\\", "\\\\").replace('"', '\\"')
            return f'hl.dsp.exec_cmd(home .. "{escaped}")'
        if '"' in t and "'" in t:
            return f"hl.dsp.exec_cmd([[{t}]])"
        if '"' in t and "'" not in t:
            return f"hl.dsp.exec_cmd('{t}')"
        escaped = t.replace("\\", "\\\\").replace('"', '\\"')
        return f'hl.dsp.exec_cmd("{escaped}")'
    if action_type == "global":
        if not t.startswith("caelestia:") and ":" not in t:
            t = f"caelestia:{t}"
        return f'hl.dsp.global("{t}")'
    if action_type == "toggle_special":
        return f'hl.dsp.workspace.toggle_special("{t}")'
    if action_type == "move_ws":
        return f'hl.dsp.window.move({{ workspace = "{t}", follow = false }})'
    return t


def _balanced_parens(s: str) -> bool:
    depth = 0
    in_str: Optional[str] = None
    in_long_str = False
    escape = False
    i = 0
    n = len(s)
    while i < n:
        ch = s[i]
        if in_long_str:
            if ch == "]" and i + 1 < n and s[i + 1] == "]":
                in_long_str = False
                i += 2
                continue
            i += 1
            continue
        if in_str:
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == in_str:
                in_str = None
            i += 1
            continue
        if ch == "[" and i + 1 < n and s[i + 1] == "[":
            in_long_str = True
            i += 2
            continue
        if ch in ('"', "'"):
            in_str = ch
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth < 0:
                return False
        i += 1
    return depth == 0 and not in_str and not in_long_str


def _classify_custom_bind(key_combo: str, action_type: str, action_target: str, action_expr: str, comment: str) -> Tuple[str, str]:
    """Return (target_section, friendly_title) for a parsed hl.bind entry."""
    lower_target = (action_target or "").lower()
    lower_expr = (action_expr or "").lower()
    lower_key = (key_combo or "").lower()

    if "gsr-replay save" in lower_target or "gsr-replay save" in lower_expr:
        return ("universal", "GPU Replay: Save 30s instant replay clip")
    if "gsr-replay toggle" in lower_target or "gsr-replay toggle" in lower_expr:
        return ("universal", "GPU Replay: Toggle replay buffer on/off")
    if "hl.plugin.gloview.open" in lower_expr:
        return ("universal", "GloView: Open Mission Control")
    if lower_key == "code:201" or "agy" in lower_target or "antigravity" in lower_target:
        return ("universal", "Antigravity HUD (Copilot key)")
    if action_type == "global" and ":" in action_target and not action_target.startswith("caelestia:"):
        app_id = action_target.split(":", 1)[0]
        pretty_app = _pretty_app_name(app_id)
        return ("universal", f"{pretty_app}: {comment or action_target}")

    if "caelestia shell -k" in lower_target:
        return ("custom", "Kill Caelestia shell")
    if "caelestia shell -r -d" in lower_target:
        return ("custom", "Restart Caelestia shell")
    if "caelestia clipboard" in lower_target and "send_shortcut" in lower_target:
        return ("custom", "Clipboard history (auto-paste)")
    if action_expr.strip() == "hl.dsp.window.drag()":
        return ("custom", "Drag window (mouse)")
    if action_expr.strip() == "hl.dsp.window.resize()":
        return ("custom", "Resize window (mouse)")
    if action_expr.strip() == "fullscreen_screenshot":
        return ("custom", "Fullscreen screenshot (game-aware)")
    if "grim" in lower_target and "slurp" in lower_target:
        return ("custom", "Regional screenshot to clipboard")

    if comment:
        return ("custom", comment)
    return ("custom", summarize_lua_action(action_expr)[2])


def _pretty_app_name(app_id: str) -> str:
    known = {
        "com.discord.libdiscord": "Discord",
        "discord": "Discord",
        "com.obsproject.Studio": "OBS Studio",
        "obs": "OBS Studio",
        "gpu-screen-recorder": "GPU Screen Recorder",
    }
    if app_id in known:
        return known[app_id]
    tail = app_id.split(".")[-1]
    return tail.replace("-", " ").replace("_", " ").title()


def _format_hypr_key_display(raw: str) -> str:
    tokens = [t.strip() for t in raw.split("+") if t.strip()]
    out = []
    for tok in tokens:
        up = tok.upper()
        if up in ("SUPER", "MOD4"):
            out.append("SUPER")
        elif up in ("CTRL", "CONTROL"):
            out.append("CTRL")
        elif up in ("ALT", "MOD1"):
            out.append("ALT")
        elif up == "SHIFT":
            out.append("SHIFT")
        elif up == "ESCAPE":
            out.append("Escape")
        elif up == "PAGEUP":
            out.append("Page_Up")
        elif up == "PAGEDOWN":
            out.append("Page_Down")
        elif up == "TAB":
            out.append("Tab")
        elif up == "UP":
            out.append("Up")
        elif up == "DOWN":
            out.append("Down")
        elif up == "LEFT":
            out.append("Left")
        elif up == "RIGHT":
            out.append("Right")
        elif up == "RETURN":
            out.append("Return")
        elif up == "SPACE":
            out.append("Space")
        elif up == "GRAVE":
            out.append("grave")
        elif len(tok) == 1:
            out.append(tok.upper())
        else:
            out.append(tok)
    return " + ".join(out)


def _format_plugin_key_value(binds: List[str]) -> str:
    parts = []
    for b in binds:
        toks = [t.strip().lower().replace("page_up", "pageup").replace("page_down", "pagedown") for t in b.split("+") if t.strip()]
        if toks:
            parts.append("+".join(toks))
    return ", ".join(parts)


PLUGIN_KEY_META = {
    ("gloview", "key_close"): ("GloView: Close Mission Control", "In-overview keybind (plugin.gloview.key_close)"),
    ("gloview", "key_prev_workspace"): ("GloView: Previous workspace", "In-overview keybind (plugin.gloview.key_prev_workspace)"),
    ("gloview", "key_next_workspace"): ("GloView: Next workspace", "In-overview keybind (plugin.gloview.key_next_workspace)"),
}


def parse_plugin_key_options(path: str) -> List[Dict[str, Any]]:
    """Parse key_* options inside hl.config({ plugin = { <name> = { ... } } })."""
    text = read_text(path)
    if not text:
        return []

    items: List[Dict[str, Any]] = []
    lines = text.splitlines()
    in_plugin_block = False
    plugin_depth = 0
    current_plugin = ""
    current_plugin_depth = 0
    brace_depth = 0

    for idx, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("--"):
            continue

        # Remove trailing inline comments when counting braces
        code = re.sub(r"--.*$", "", line)

        if not in_plugin_block:
            if re.search(r"\bplugin\s*=\s*\{", code):
                in_plugin_block = True
                plugin_depth = brace_depth + 1
        elif not current_plugin:
            m_pl = re.match(r"^\s*([A-Za-z0-9_]+)\s*=\s*\{", code)
            if m_pl and brace_depth == plugin_depth:
                current_plugin = m_pl.group(1)
                current_plugin_depth = brace_depth + 1
        else:
            if brace_depth == current_plugin_depth:
                m_kv = re.match(r'^\s*(key_[A-Za-z0-9_]+)\s*=\s*(["\'])(.*?)\2', code)
                if m_kv:
                    opt_key = m_kv.group(1)
                    raw_val = m_kv.group(3)
                    binds = [_format_hypr_key_display(p.strip()) for p in raw_val.split(",") if p.strip()]
                    default_title = f"{current_plugin.title()}: {opt_key.replace('key_', '').replace('_', ' ').title()}"
                    default_desc = f"In-plugin keybind (plugin.{current_plugin}.{opt_key})"
                    title, desc = PLUGIN_KEY_META.get((current_plugin.lower(), opt_key), (default_title, default_desc))
                    items.append(
                        {
                            "id": f"plugin:{current_plugin}:{opt_key}",
                            "kind": "plugin_opt",
                            "pluginName": current_plugin,
                            "optionKey": opt_key,
                            "section": "universal",
                            "source": "hypr-user",
                            "sourceFile": os.path.basename(os.path.realpath(path)),
                            "lineNumber": idx + 1,
                            "title": title,
                            "description": desc,
                            "binds": binds,
                            "defaultBinds": list(binds),
                            "isModified": True,
                            "isModOnly": False,
                        }
                    )

        brace_depth += code.count("{") - code.count("}")
        if current_plugin and brace_depth < current_plugin_depth:
            current_plugin = ""
        if in_plugin_block and brace_depth < plugin_depth:
            in_plugin_block = False

    return items


def parse_live_app_global_shortcuts(existing_universal_items: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Query live Wayland global shortcuts registered by apps via hyprctl globalshortcuts."""
    try:
        res = subprocess.run(
            ["hyprctl", "globalshortcuts"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=2,
        )
        if res.returncode != 0:
            return []
    except Exception:
        return []

    bound_globals = {
        it.get("actionTarget", ""): it
        for it in existing_universal_items
        if it.get("actionType") == "global" and it.get("actionTarget")
    }

    items: List[Dict[str, Any]] = []
    for line in res.stdout.splitlines():
        line = line.strip()
        if not line or "->" not in line:
            continue
        full_id, desc = line.split("->", 1)
        full_id = full_id.strip()
        desc = desc.strip()
        if not full_id or full_id.startswith("caelestia:"):
            continue
        if ":" not in full_id:
            continue
        app_id, shortcut_id = full_id.split(":", 1)
        app_name = _pretty_app_name(app_id)

        if full_id in bound_globals:
            existing = bound_globals[full_id]
            existing["title"] = f"{app_name}: {desc}"
            existing["description"] = f"Bound Wayland global shortcut ({full_id})"
            continue

        suggested = _format_hypr_key_display(shortcut_id) if re.match(r"^[A-Za-z0-9_+:-]+$", shortcut_id) else shortcut_id
        items.append(
            {
                "id": f"appglobal:{full_id}",
                "kind": "app_global",
                "globalId": full_id,
                "appId": app_id,
                "appName": app_name,
                "actionType": "global",
                "actionTarget": full_id,
                "section": "universal",
                "source": "portal",
                "sourceFile": "Global Portal",
                "title": f"{app_name}: {desc}",
                "description": f"Wayland global shortcut ({full_id}) — click edit to bind universally in Hyprland",
                "binds": [suggested] if suggested else [],
                "defaultBinds": [suggested] if suggested else [],
                "boundInHyprland": False,
                "isModified": False,
                "isModOnly": False,
            }
        )

    return items


def parse_custom_lua_binds(
    path: str, source_tag: str
) -> Tuple[List[Dict[str, Any]], Dict[str, Dict[str, Any]], set]:
    """
    Parse all single-line hl.bind(...) lines and hl.unbind(...) calls from hypr-user.lua or hypr-host.lua.
    Skips non-keyboard switch: binds and multi-line function() closures.
    Also extracts any tagged builtin overrides: -- [builtin:<id>]
    """
    text = read_text(path)
    if not text:
        return [], {}, set()

    lines = text.splitlines()
    items: List[Dict[str, Any]] = []
    builtin_overrides: Dict[str, Dict[str, Any]] = {}
    unbound_keys = set()

    for idx, line in enumerate(lines):
        stripped = line.strip()
        m_unbind = re.match(r'^hl\.unbind\(\s*(["\'])(.+?)\1\s*\)$', stripped)
        if m_unbind:
            unbound_keys.add(normalise_hypr_bind(m_unbind.group(2)))
            continue

        if not stripped.startswith("hl.bind(") or not stripped.endswith(")"):
            continue
        if not _balanced_parens(stripped):
            continue
        inner = stripped[len("hl.bind(") : -1].strip()
        parts = split_top_level_args(inner)
        if len(parts) < 2:
            continue

        key_raw = parts[0].strip()
        if (key_raw.startswith('"') and key_raw.endswith('"')) or (
            key_raw.startswith("'") and key_raw.endswith("'")
        ):
            key_combo = key_raw[1:-1]
        else:
            key_combo = key_raw

        if key_combo.lower().startswith("switch:"):
            continue

        action_expr = parts[1].strip()
        flags_expr = parts[2].strip() if len(parts) >= 3 else ""

        # Check preceding comment lines
        comment = ""
        builtin_id = ""
        lookback = idx - 1
        comment_lines: List[str] = []
        while lookback >= 0:
            prev = lines[lookback].strip()
            if prev.startswith("--"):
                c_text = prev.lstrip("-").strip()
                if c_text and not c_text.endswith("---"):
                    m_bi = re.match(r"^\[builtin:([a-zA-Z0-9_:-]+)\]\s*(.*)$", c_text)
                    if m_bi:
                        builtin_id = f"builtin:{m_bi.group(1)}"
                        if m_bi.group(2):
                            comment_lines.insert(0, m_bi.group(2))
                    else:
                        comment_lines.insert(0, c_text)
                lookback -= 1
            else:
                break

        comment = " ".join(comment_lines).strip()
        action_type, action_target, action_summary = summarize_lua_action(action_expr)
        section_id, title = _classify_custom_bind(key_combo, action_type, action_target, action_expr, comment)

        entry = {
            "id": f"{source_tag}:{idx + 1}",
            "kind": "custom",
            "section": section_id,
            "source": source_tag,  # "hypr-user" or "hypr-host"
            "sourceFile": os.path.basename(os.path.realpath(path)),
            "lineNumber": idx + 1,
            "title": title,
            "description": f"{action_summary}" + (f" • flags: {flags_expr}" if flags_expr else ""),
            "comment": comment,
            "binds": [key_combo],
            "defaultBinds": [key_combo],
            "actionType": action_type,
            "actionTarget": action_target,
            "actionExpr": action_expr,
            "flagsExpr": flags_expr,
            "isModified": True,
            "isModOnly": False,
        }

        if builtin_id:
            builtin_overrides[builtin_id] = entry
        else:
            items.append(entry)

    return items, builtin_overrides, unbound_keys


def parse_keyd_conf(path: str) -> Tuple[List[Dict[str, Any]], List[str], List[str], List[str], Dict[str, str]]:
    """
    Parse keyd default.conf into items and return
    (items, meta_intercepted_letters, win_ctrl_meta_keys, win_ctrl_meta_alt_keys, tap_key_hints).
    """
    text = read_text(path)
    if not text:
        return [], [], [], [], {}

    lines = text.splitlines()
    current_section = ""
    items: List[Dict[str, Any]] = []
    meta_letters: List[str] = []
    win_ctrl_meta_keys: List[str] = []
    win_ctrl_meta_alt_keys: List[str] = []
    tap_key_hints: Dict[str, str] = {}
    phys_key_names = {
        "leftmeta": "Left Win (Super)",
        "leftcontrol": "Left Ctrl (Cmd)",
        "leftalt": "Left Alt (Opt)",
    }

    for idx, line in enumerate(lines):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        m_sec = re.match(r"^\[([^\]]+)\]$", stripped)
        if m_sec:
            current_section = m_sec.group(1).strip()
            continue

        if current_section in ("", "ids", "global"):
            continue

        m_kv = re.match(r"^([^=]+?)\s*=\s*(.+)$", stripped)
        if not m_kv:
            continue

        lhs = m_kv.group(1).strip()
        rhs = m_kv.group(2).strip()

        if current_section == "main":
            m_ov = re.match(r"^overload\(\s*[^,]+?\s*,\s*([^)]+?)\s*\)$", rhs)
            if m_ov:
                tap_key = m_ov.group(1).strip().lower()
                phys_name = phys_key_names.get(lhs.lower(), lhs)
                tap_key_hints[tap_key] = f"Tap {phys_name}"
        elif current_section == "meta" and len(lhs) == 1 and lhs.isalpha():
            meta_letters.append(lhs.lower())
        elif current_section == "win_ctrl:C" and len(lhs) == 1 and lhs.isalpha() and rhs.lower() == f"m-{lhs.lower()}":
            win_ctrl_meta_keys.append(lhs.lower())
        elif current_section == "win_ctrl+opt_layer" and len(lhs) == 1 and lhs.isalpha() and rhs.lower() == f"m-a-{lhs.lower()}":
            win_ctrl_meta_alt_keys.append(lhs.lower())

        # Look for preceding comment
        comment = ""
        if idx > 0 and lines[idx - 1].strip().startswith("#"):
            prev_c = lines[idx - 1].strip().lstrip("#").strip()
            if prev_c and not prev_c.startswith("---") and not prev_c.startswith("==="):
                comment = prev_c

        sec_title, _ = KEYD_SECTION_TITLES.get(current_section, (f"[{current_section}]", ""))
        human_title, human_desc = describe_keyd_entry(current_section, lhs, rhs, comment)

        items.append(
            {
                "id": f"keyd:{current_section}:{lhs}",
                "kind": "keyd",
                "source": "keyd",
                "sourceFile": "keyd/default.conf",
                "keydSection": current_section,
                "keydSectionTitle": sec_title,
                "lineNumber": idx + 1,
                "title": human_title,
                "description": human_desc,
                "lhs": lhs,
                "rhs": rhs,
                "binds": [format_keyd_lhs_badge(current_section, lhs)],
                "defaultBinds": [format_keyd_lhs_badge(current_section, lhs)],
                "targetBadge": rhs,
                "isModified": False,
                "isModOnly": False,
            }
        )

    return items, sorted(set(meta_letters)), sorted(set(win_ctrl_meta_keys)), sorted(set(win_ctrl_meta_alt_keys)), tap_key_hints


def format_keyd_lhs_badge(section: str, lhs: str) -> str:
    if section == "main":
        return lhs.upper().replace("+", " + ")
    if section == "opt_layer:A":
        return f"Left Alt + {lhs}"
    if section == "opt_layer+shift":
        return f"Left Alt + Shift + {lhs}"
    if section == "win_ctrl:C":
        return f"Left Win + {lhs.upper()}"
    if section == "win_ctrl+opt_layer":
        return f"Left Win + Left Alt + {lhs.upper()}"
    if section == "meta":
        return f"Left Ctrl (Cmd) + {lhs.upper()}"
    return f"[{section}] {lhs}"


def describe_keyd_entry(section: str, lhs: str, rhs: str, comment: str) -> Tuple[str, str]:
    if section == "main":
        if lhs == "leftcontrol" and rhs == "layer(meta)":
            return ("Physical Left Ctrl → macOS Command (meta) layer", "Acts as Super for WM binds, or translates Cmd+<letter> to Ctrl+<letter> for apps")
        if lhs == "leftmeta":
            m_ov = re.match(r"^overload\(\s*win_ctrl\s*,\s*([^)]+?)\s*\)$", rhs)
            if m_ov:
                tap = m_ov.group(1).strip().upper()
                return (
                    f"Physical Left Win → Control (hold) / {tap} (tap)",
                    f"Acts as Control while held (except Win+C/G/V/Left/Right); tapping emits {tap} to open the launcher",
                )
            if rhs == "layer(win_ctrl)":
                return ("Physical Left Win → Control (win_ctrl) layer", "Acts as standard Control key for apps & terminals (except Win+V for clipboard)")
        if lhs == "leftalt" and rhs == "layer(opt_layer)":
            return ("Physical Left Alt → macOS Option (opt_layer)", "Enables Option+Arrow/Backspace/Delete word navigation")
        if "f23" in lhs.lower():
            return (comment or "Dell XPS Copilot Key → F23", f"Hardware {lhs} emits {rhs}")
        return (comment or f"Physical {lhs} → {rhs}", f"Section [main]: {lhs} = {rhs}")

    if section.startswith("opt_layer"):
        return (
            f"Optionword action: {lhs} → {rhs}",
            f"In [{section}]: pressing {format_keyd_lhs_badge(section, lhs)} sends {rhs}",
        )

    if section.startswith("win_ctrl"):
        return (
            f"Win-Control override: {lhs.upper()} → {rhs}",
            f"In [{section}]: pressing {format_keyd_lhs_badge(section, lhs)} sends {rhs}",
        )

    if section == "meta":
        return (
            f"Cmd + {lhs.upper()} → {rhs} (App shortcut)",
            f"Physical Left Ctrl + {lhs.upper()} sends {rhs} to focused app instead of SUPER + {lhs.upper()} to Hyprland",
        )

    return (comment or f"{lhs} → {rhs}", f"[{section}] {lhs} = {rhs}")


def normalise_hypr_bind(bind_str: str) -> Tuple[Tuple[str, ...], str]:
    """
    Normalize a Hyprland bind string like 'CTRL + SUPER + Q' into
    (sorted_mods_tuple, lower_key).
    """
    tokens = [t.strip() for t in bind_str.split("+") if t.strip()]
    if not tokens:
        return ((), "")
    mod_names = {"SUPER", "CTRL", "CONTROL", "ALT", "SHIFT", "MOD4", "MOD1"}
    mods = []
    keys = []
    for tok in tokens:
        up = tok.upper()
        if up in mod_names:
            if up in ("CONTROL",):
                up = "CTRL"
            elif up == "MOD4":
                up = "SUPER"
            elif up == "MOD1":
                up = "ALT"
            mods.append(up)
        else:
            keys.append(tok.lower())
    if not keys and mods:
        # Modifier-only bind (e.g. "SUPER" for kbGoToWs)
        return (tuple(sorted(set(mods))), "")
    key_part = "+".join(keys)
    return (tuple(sorted(set(mods))), key_part)


def compute_physical_hint(
    binds: List[str],
    is_mod_only: bool = False,
    win_ctrl_meta_keys: Optional[set] = None,
    win_ctrl_meta_alt_keys: Optional[set] = None,
    tap_key_hints: Optional[Dict[str, str]] = None,
) -> str:
    """
    Given Hyprland bind strings, explain what physical keys to press under the active keyd layout.
    Physical Left Ctrl = SUPER, Physical Left Win = CTRL, Physical Left Alt = ALT.
    """
    if not binds:
        return "Unbound"
    wc_meta = win_ctrl_meta_keys or set()
    wc_meta_alt = win_ctrl_meta_alt_keys or set()
    tap_hints = tap_key_hints or {}
    hints = []
    for b in binds:
        mods, key = normalise_hypr_bind(b)
        if not is_mod_only and not mods and key in tap_hints:
            hints.append(tap_hints[key])
            continue
        if not is_mod_only and mods == ("SUPER",) and len(key) == 1 and key in wc_meta:
            hints.append(f"Left Win (Super) + {key.upper()}")
            continue
        if not is_mod_only and mods == ("ALT", "SUPER") and len(key) == 1 and key in wc_meta_alt:
            hints.append(f"Left Win (Super) + Left Alt (Opt) + {key.upper()}")
            continue
        if key == "code:201":
            hints.append("Copilot Key (F23)")
            continue
        tokens = [t.strip() for t in b.split("+") if t.strip()]
        phys = []
        for tok in tokens:
            up = tok.upper()
            if up == "SUPER":
                phys.append("Left Ctrl (Cmd)")
            elif up in ("CTRL", "CONTROL"):
                phys.append("Left Win (Ctrl)")
            elif up == "ALT":
                phys.append("Left Alt (Opt)")
            elif up == "SHIFT":
                phys.append("Shift")
            elif up == "SUPER_L":
                phys.append("Tap Left Ctrl")
            elif up == "GRAVE":
                phys.append("`")
            else:
                phys.append(tok)
        if is_mod_only:
            phys.append("1–0")
        if phys == ["Left Ctrl (Cmd)", "Tap Left Ctrl"]:
            hint = "Tap Left Ctrl (Cmd)"
        else:
            hint = " + ".join(phys)
        if not is_mod_only and mods == ("CTRL", "SUPER") and key == "page_up":
            hint += " (or Left Win + Left)"
        elif not is_mod_only and mods == ("CTRL", "SUPER") and key == "page_down":
            hint += " (or Left Win + Right)"
        hints.append(hint)
    return " / ".join(hints)


def load_all() -> Dict[str, Any]:
    base_vars = parse_lua_kb_vars(read_text(HYPR_BASE_VARS))
    user_vars = parse_lua_kb_vars(read_text(HYPR_VARS_LINK))
    custom_user_items, builtin_overrides, unbound_user = parse_custom_lua_binds(HYPR_USER_LINK, "hypr-user")
    custom_host_items, _, unbound_host = parse_custom_lua_binds(HYPR_HOST_LINK, "hypr-host")
    unbound_keys = unbound_user | unbound_host
    plugin_items = parse_plugin_key_options(HYPR_USER_LINK)
    keyd_items, meta_letters, win_ctrl_meta_keys, win_ctrl_meta_alt_keys, tap_key_hints = parse_keyd_conf(KEYD_DOTFILES)
    wc_meta_set = set(win_ctrl_meta_keys)
    wc_meta_alt_set = set(win_ctrl_meta_alt_keys)

    keyd_etc_text = read_text(KEYD_ETC)
    keyd_dot_text = read_text(KEYD_DOTFILES)
    keyd_in_sync = (keyd_etc_text.strip() == keyd_dot_text.strip()) if keyd_etc_text else False

    sections_map: Dict[str, Dict[str, Any]] = {}
    for s in SECTIONS_META:
        sections_map[s["id"]] = {
            "id": s["id"],
            "title": s["title"],
            "icon": s["icon"],
            "description": s["description"],
            "items": [],
            "modifiedCount": 0,
            "conflictCount": 0,
        }

    # 1. Populate kb* variables
    for var_name, sec_id, title, desc, is_mod_only in KB_VARIABLES_META:
        default_binds = base_vars.get(var_name, [])
        has_user_override = var_name in user_vars
        current_binds = user_vars[var_name] if has_user_override else default_binds
        is_modified = has_user_override and (current_binds != default_binds)

        item = {
            "id": f"var:{var_name}",
            "kind": "var",
            "varName": var_name,
            "source": "hypr-vars" if has_user_override else "default",
            "sourceFile": "hypr-vars.lua" if has_user_override else "variables.lua",
            "title": title,
            "description": desc,
            "binds": current_binds,
            "defaultBinds": default_binds,
            "physicalHint": compute_physical_hint(current_binds, is_mod_only, wc_meta_set, wc_meta_alt_set, tap_key_hints),
            "isModified": is_modified,
            "isModOnly": is_mod_only,
            "conflicts": [],
        }
        sections_map[sec_id]["items"].append(item)

    # 2. Populate built-in fixed binds (overrideable via hypr-user.lua)
    for b in BUILTIN_FIXED_BINDS:
        b_id = b["builtinId"]
        ov = builtin_overrides.get(b_id)
        current_binds = ov["binds"] if ov else b["defaultBinds"]
        is_modified = ov is not None and (current_binds != b["defaultBinds"])
        item = {
            "id": b_id,
            "kind": "builtin",
            "builtinId": b_id,
            "source": "hypr-user" if ov else "builtin",
            "sourceFile": "hypr-user.lua" if ov else "keybinds.lua",
            "title": b["title"],
            "description": b["description"],
            "binds": current_binds,
            "defaultBinds": b["defaultBinds"],
            "actionExpr": b["actionExpr"],
            "physicalHint": compute_physical_hint(current_binds, False, wc_meta_set, wc_meta_alt_set, tap_key_hints),
            "isModified": is_modified,
            "isModOnly": False,
            "conflicts": [],
        }
        sections_map[b["section"]]["items"].append(item)

    # 3. Populate universal / plugin / custom & host binds
    for c_item in custom_user_items + custom_host_items:
        c_item["physicalHint"] = compute_physical_hint(c_item["binds"], False, wc_meta_set, wc_meta_alt_set, tap_key_hints)
        c_item["conflicts"] = []
        target_sec = c_item.get("section", "custom")
        sections_map[target_sec]["items"].append(c_item)

    for p_item in plugin_items:
        p_item["physicalHint"] = compute_physical_hint(p_item["binds"], False, wc_meta_set, wc_meta_alt_set, tap_key_hints)
        p_item["conflicts"] = []
        sections_map["universal"]["items"].append(p_item)

    # Add live Wayland app global shortcuts (e.g. Discord Soundboard)
    app_global_items = parse_live_app_global_shortcuts(sections_map["universal"]["items"])
    for g_item in app_global_items:
        g_item["physicalHint"] = compute_physical_hint(g_item["binds"], False, wc_meta_set, wc_meta_alt_set, tap_key_hints)
        g_item["conflicts"] = []
        sections_map["universal"]["items"].append(g_item)

    # 4. Populate keyd items
    for k_item in keyd_items:
        k_item["physicalHint"] = f"keyd [{k_item['keydSection']}]: {k_item['lhs']} = {k_item['rhs']}"
        k_item["conflicts"] = []
        sections_map["keyd"]["items"].append(k_item)

    # 5. Detect conflicts across Hyprland items (skip unbound overrides, plugin-scoped keys, unbound portal items)
    bind_owners: Dict[Tuple[Tuple[str, ...], str], List[Tuple[str, Dict[str, Any]]]] = {}
    meta_set = set(meta_letters)

    for sec_id, sec in sections_map.items():
        if sec_id == "keyd":
            continue
        for item in sec["items"]:
            if item.get("kind") in ("plugin_opt", "app_global"):
                continue
            for b_str in item["binds"]:
                mods, key = normalise_hypr_bind(b_str)
                # If a default/var bind was explicitly hl.unbind()'d in hypr-user/host, skip conflict check
                if item.get("kind") == "var" and (mods, key) in unbound_keys:
                    continue
                if item.get("isModOnly"):
                    norm_key = (mods, "<0-9>")
                else:
                    norm_key = (mods, key)
                bind_owners.setdefault(norm_key, []).append((b_str, item))

                # Check if SUPER + <single_letter> is shadowed by keyd [meta] (and NOT intentionally passed via [win_ctrl])
                if mods == ("SUPER",) and len(key) == 1 and key in meta_set and key not in wc_meta_set:
                    msg = f"Intercepted by keyd [meta]: physical Left Ctrl + {key.upper()} sends Ctrl+{key.upper()} to apps"
                    if msg not in item["conflicts"]:
                        item["conflicts"].append(msg)

    for norm_key, owners in bind_owners.items():
        if len(owners) > 1:
            for b_str, item in owners:
                others = [o[1]["title"] for o in owners if o[1]["id"] != item["id"]]
                if others:
                    msg = f"Also bound to: {', '.join(others)}"
                    if msg not in item["conflicts"]:
                        item["conflicts"].append(msg)

    # Compute section counts
    total_shortcuts = 0
    total_conflicts = 0
    for sec in sections_map.values():
        sec["modifiedCount"] = sum(1 for it in sec["items"] if it.get("isModified"))
        sec["conflictCount"] = sum(1 for it in sec["items"] if it.get("conflicts"))
        total_shortcuts += len(sec["items"])
        total_conflicts += sec["conflictCount"]

    return {
        "ok": True,
        "sections": [sections_map[s["id"]] for s in SECTIONS_META],
        "metaInterceptedKeys": meta_letters,
        "winCtrlMetaKeys": win_ctrl_meta_keys,
        "keydInSync": keyd_in_sync,
        "totalShortcuts": total_shortcuts,
        "totalConflicts": total_conflicts,
        "paths": {
            "hyprVars": os.path.realpath(HYPR_VARS_LINK),
            "hyprUser": os.path.realpath(HYPR_USER_LINK),
            "hyprHost": os.path.realpath(HYPR_HOST_LINK),
            "keydDotfiles": KEYD_DOTFILES,
            "keydEtc": KEYD_ETC,
        },
    }


def format_lua_binds_value(binds: List[str]) -> str:
    cleaned = [b.strip() for b in binds if b.strip()]
    if not cleaned:
        return '""'
    if len(cleaned) == 1:
        escaped = cleaned[0].replace("\\", "\\\\").replace('"', '\\"')
        return f'"{escaped}"'
    inner = ", ".join('"' + b.replace("\\", "\\\\").replace('"', '\\"') + '"' for b in cleaned)
    return f"{{ {inner} }}"


def cmd_set_var(var_name: str, binds: List[str]) -> Dict[str, Any]:
    text = read_text(HYPR_VARS_LINK)
    if not text:
        text = "return {\n}\n"

    lua_val = format_lua_binds_value(binds)
    pattern = re.compile(
        rf"^(\s*{re.escape(var_name)}\s*=\s*)(\{{[^}}]*\}}|\"[^\"]*\"|'[^']*')(\s*,?.*)$",
        re.MULTILINE,
    )
    if pattern.search(text):
        new_text = pattern.sub(rf"\g<1>{lua_val}\g<3>", text, count=1)
    else:
        # Insert before the last closing brace '}'
        last_brace = text.rfind("}")
        line_to_insert = f"    {var_name:<26} = {lua_val},\n"
        if last_brace != -1:
            new_text = text[:last_brace] + line_to_insert + text[last_brace:]
        else:
            new_text = text.rstrip() + "\n" + line_to_insert + "}\n"

    write_text(HYPR_VARS_LINK, new_text)
    reload_hyprland()
    return load_all()


def cmd_reset_var(var_name: str) -> Dict[str, Any]:
    base_vars = parse_lua_kb_vars(read_text(HYPR_BASE_VARS))
    default_binds = base_vars.get(var_name, [])
    return cmd_set_var(var_name, default_binds)


def cmd_set_builtin(builtin_id: str, binds: List[str]) -> Dict[str, Any]:
    b_meta = next((b for b in BUILTIN_FIXED_BINDS if b["builtinId"] == builtin_id), None)
    if not b_meta:
        raise ValueError(f"Unknown builtinId: {builtin_id}")

    key_combo = binds[0].strip() if binds else ""
    text = read_text(HYPR_USER_LINK)
    lines = text.splitlines()

    tag_prefix = f"-- [{builtin_id}]"
    new_comment = f"-- [{builtin_id}] {b_meta['title']}"
    new_bind_line = f'hl.bind("{key_combo}", {b_meta["actionExpr"]})'

    # Check if already present in hypr-user.lua
    found_idx = -1
    for i, line in enumerate(lines):
        if line.strip().startswith(tag_prefix):
            found_idx = i
            break

    if key_combo == b_meta["defaultBinds"][0]:
        # Resetting to default: remove override if present
        if found_idx != -1:
            del lines[found_idx]
            if found_idx < len(lines) and lines[found_idx].strip().startswith("hl.bind("):
                del lines[found_idx]
            write_text(HYPR_USER_LINK, "\n".join(lines).rstrip() + "\n")
            reload_hyprland()
        return load_all()

    if found_idx != -1:
        lines[found_idx] = new_comment
        if found_idx + 1 < len(lines) and lines[found_idx + 1].strip().startswith("hl.bind("):
            lines[found_idx + 1] = new_bind_line
        else:
            lines.insert(found_idx + 1, new_bind_line)
    else:
        # Insert before pcall(require, "hypr-host") if present
        insert_at = len(lines)
        for i, line in enumerate(lines):
            if "hypr-host" in line:
                insert_at = max(0, i - 1) if (i > 0 and lines[i - 1].strip().startswith("--")) else i
                break
        block = ["", new_comment, new_bind_line]
        for offset, bl in enumerate(block):
            lines.insert(insert_at + offset, bl)

    write_text(HYPR_USER_LINK, "\n".join(lines).rstrip() + "\n")
    reload_hyprland()
    return load_all()


def get_custom_file_path(source: str) -> str:
    return HYPR_HOST_LINK if source == "hypr-host" else HYPR_USER_LINK


def cmd_update_custom(
    source: str,
    line_number: int,
    key_combo: str,
    action_type: str,
    action_target: str,
    comment: str,
    flags_expr: str = "",
) -> Dict[str, Any]:
    path = get_custom_file_path(source)
    text = read_text(path)
    lines = text.splitlines()
    idx = line_number - 1
    if idx < 0 or idx >= len(lines):
        raise ValueError(f"Line number {line_number} out of range")

    raw_line = lines[idx]
    indent = raw_line[: len(raw_line) - len(raw_line.lstrip())]
    action_expr = build_lua_action_expr(action_type, action_target)
    escaped_key = key_combo.strip().replace("\\", "\\\\").replace('"', '\\"')
    if flags_expr.strip():
        new_line = f'{indent}hl.bind("{escaped_key}", {action_expr}, {flags_expr.strip()})'
    else:
        new_line = f'{indent}hl.bind("{escaped_key}", {action_expr})'

    lines[idx] = new_line

    # Update or insert comment immediately above if provided
    clean_comment = comment.strip()
    if clean_comment:
        if idx > 0 and lines[idx - 1].strip().startswith("--") and not lines[idx - 1].strip().endswith("---"):
            lines[idx - 1] = f"{indent}-- {clean_comment}"
        elif idx == 0 or not lines[idx - 1].strip().startswith("hl.bind("):
            lines.insert(idx, f"{indent}-- {clean_comment}")

    write_text(path, "\n".join(lines).rstrip() + "\n")
    reload_hyprland()
    return load_all()


def cmd_set_plugin_opt(plugin_name: str, option_key: str, binds: List[str]) -> Dict[str, Any]:
    text = read_text(HYPR_USER_LINK)
    lines = text.splitlines()
    new_val = _format_plugin_key_value(binds)

    in_plugin_block = False
    plugin_depth = 0
    in_target_plugin = False
    target_depth = 0
    brace_depth = 0
    updated = False

    for idx, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("--"):
            continue
        code = re.sub(r"--.*$", "", line)

        if not in_plugin_block:
            if re.search(r"\bplugin\s*=\s*\{", code):
                in_plugin_block = True
                plugin_depth = brace_depth + 1
        elif not in_target_plugin:
            if brace_depth == plugin_depth and re.match(rf"^\s*{re.escape(plugin_name)}\s*=\s*\{{", code):
                in_target_plugin = True
                target_depth = brace_depth + 1
        elif brace_depth == target_depth:
            m_kv = re.match(rf'^(\s*{re.escape(option_key)}\s*=\s*)(["\'])(.*?)\2(.*)$', line)
            if m_kv:
                lines[idx] = f'{m_kv.group(1)}"{new_val}"{m_kv.group(4)}'
                updated = True
                break

        brace_depth += code.count("{") - code.count("}")
        if in_target_plugin and brace_depth < target_depth:
            in_target_plugin = False
        if in_plugin_block and brace_depth < plugin_depth:
            in_plugin_block = False

    if not updated:
        raise ValueError(f"Plugin option plugin.{plugin_name}.{option_key} not found in hypr-user.lua")

    write_text(HYPR_USER_LINK, "\n".join(lines).rstrip() + "\n")
    reload_hyprland()
    return load_all()


def cmd_add_custom(
    source: str,
    key_combo: str,
    action_type: str,
    action_target: str,
    comment: str,
    flags_expr: str = "",
) -> Dict[str, Any]:
    path = get_custom_file_path(source)
    text = read_text(path)
    lines = text.splitlines()

    action_expr = build_lua_action_expr(action_type, action_target)
    escaped_key = key_combo.strip().replace("\\", "\\\\").replace('"', '\\"')
    if flags_expr.strip():
        bind_line = f'hl.bind("{escaped_key}", {action_expr}, {flags_expr.strip()})'
    else:
        bind_line = f'hl.bind("{escaped_key}", {action_expr})'

    block: List[str] = [""]
    if comment.strip():
        block.append(f"-- {comment.strip()}")
    block.append(bind_line)

    insert_at = len(lines)
    if source == "hypr-user":
        for i, line in enumerate(lines):
            if "hypr-host" in line:
                insert_at = max(0, i - 1) if (i > 0 and lines[i - 1].strip().startswith("--")) else i
                break

    for offset, bl in enumerate(block):
        lines.insert(insert_at + offset, bl)

    write_text(path, "\n".join(lines).rstrip() + "\n")
    reload_hyprland()
    return load_all()


def cmd_delete_custom(source: str, line_number: int) -> Dict[str, Any]:
    path = get_custom_file_path(source)
    text = read_text(path)
    lines = text.splitlines()
    idx = line_number - 1
    if idx < 0 or idx >= len(lines):
        raise ValueError(f"Line number {line_number} out of range")

    del lines[idx]
    # Also remove an immediately preceding single-line comment if it belonged only to this bind
    if idx - 1 >= 0 and lines[idx - 1].strip().startswith("--") and not lines[idx - 1].strip().endswith("---"):
        if idx >= len(lines) or not lines[idx].strip().startswith("hl.bind("):
            del lines[idx - 1]

    write_text(path, "\n".join(lines).rstrip() + "\n")
    reload_hyprland()
    return load_all()


def cmd_set_keyd(section: str, lhs: str, rhs: str, old_lhs: Optional[str] = None) -> Dict[str, Any]:
    text = read_text(KEYD_DOTFILES)
    lines = text.splitlines()
    in_sec = False
    target_lhs = (old_lhs or lhs).strip()
    updated = False
    last_in_sec_idx = -1

    for i, line in enumerate(lines):
        stripped = line.strip()
        m_sec = re.match(r"^\[([^\]]+)\]$", stripped)
        if m_sec:
            in_sec = m_sec.group(1).strip() == section
            if in_sec:
                last_in_sec_idx = i
            continue

        if in_sec:
            if stripped and not stripped.startswith("#"):
                last_in_sec_idx = i
                m_kv = re.match(r"^([^=]+?)\s*=\s*(.+)$", stripped)
                if m_kv and m_kv.group(1).strip() == target_lhs:
                    lines[i] = f"{lhs.strip()} = {rhs.strip()}"
                    updated = True
                    break

    if not updated:
        if last_in_sec_idx != -1:
            lines.insert(last_in_sec_idx + 1, f"{lhs.strip()} = {rhs.strip()}")
        else:
            lines.extend(["", f"[{section}]", f"{lhs.strip()} = {rhs.strip()}"])

    write_text(KEYD_DOTFILES, "\n".join(lines).rstrip() + "\n")
    return load_all()


def cmd_delete_keyd(section: str, lhs: str) -> Dict[str, Any]:
    text = read_text(KEYD_DOTFILES)
    lines = text.splitlines()
    in_sec = False
    target_lhs = lhs.strip()

    for i, line in enumerate(lines):
        stripped = line.strip()
        m_sec = re.match(r"^\[([^\]]+)\]$", stripped)
        if m_sec:
            in_sec = m_sec.group(1).strip() == section
            continue
        if in_sec and stripped and not stripped.startswith("#"):
            m_kv = re.match(r"^([^=]+?)\s*=\s*(.+)$", stripped)
            if m_kv and m_kv.group(1).strip() == target_lhs:
                del lines[i]
                break

    write_text(KEYD_DOTFILES, "\n".join(lines).rstrip() + "\n")
    return load_all()


def cmd_sync_keyd() -> Dict[str, Any]:
    """Install ~/dotfiles/system/keyd/default.conf to /etc/keyd/default.conf and restart keyd."""
    restart_cmd = (
        "sudo sv restart keyd"
        if os.path.exists("/var/service/keyd") or os.path.exists("/etc/sv/keyd")
        else "sudo systemctl restart keyd"
    )
    full_cmd = f'sudo install -Dm644 "{KEYD_DOTFILES}" "{KEYD_ETC}" && {restart_cmd}'
    res = subprocess.run(["sh", "-c", full_cmd], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    state = load_all()
    if res.returncode != 0:
        state["ok"] = False
        state["error"] = (res.stderr or res.stdout or "Failed to sync /etc/keyd/default.conf").strip()
    return state


def main() -> None:
    try:
        args = sys.argv[1:]
        cmd = args[0] if args else "load"

        if cmd == "load":
            out = load_all()
        elif cmd == "set-var":
            var_name = args[1]
            binds = json.loads(args[2])
            out = cmd_set_var(var_name, binds)
        elif cmd == "reset-var":
            var_name = args[1]
            out = cmd_reset_var(var_name)
        elif cmd == "set-builtin":
            builtin_id = args[1]
            binds = json.loads(args[2])
            out = cmd_set_builtin(builtin_id, binds)
        elif cmd == "update-custom":
            payload = json.loads(args[1])
            out = cmd_update_custom(
                source=payload["source"],
                line_number=int(payload["lineNumber"]),
                key_combo=payload["keyCombo"],
                action_type=payload.get("actionType", "lua"),
                action_target=payload["actionTarget"],
                comment=payload.get("comment", ""),
                flags_expr=payload.get("flagsExpr", ""),
            )
        elif cmd == "add-custom":
            payload = json.loads(args[1])
            out = cmd_add_custom(
                source=payload.get("source", "hypr-user"),
                key_combo=payload["keyCombo"],
                action_type=payload.get("actionType", "exec"),
                action_target=payload["actionTarget"],
                comment=payload.get("comment", ""),
                flags_expr=payload.get("flagsExpr", ""),
            )
        elif cmd == "set-plugin-opt":
            payload = json.loads(args[1])
            out = cmd_set_plugin_opt(
                plugin_name=payload["plugin"],
                option_key=payload["optionKey"],
                binds=payload["binds"],
            )
        elif cmd == "delete-custom":
            payload = json.loads(args[1])
            out = cmd_delete_custom(
                source=payload["source"],
                line_number=int(payload["lineNumber"]),
            )
        elif cmd == "set-keyd":
            payload = json.loads(args[1])
            out = cmd_set_keyd(
                section=payload["section"],
                lhs=payload["lhs"],
                rhs=payload["rhs"],
                old_lhs=payload.get("oldLhs"),
            )
        elif cmd == "delete-keyd":
            payload = json.loads(args[1])
            out = cmd_delete_keyd(
                section=payload["section"],
                lhs=payload["lhs"],
            )
        elif cmd == "sync-keyd":
            out = cmd_sync_keyd()
        else:
            out = {"ok": False, "error": f"Unknown command: {cmd}"}
    except Exception as exc:
        out = {"ok": False, "error": str(exc)}

    print(json.dumps(out))


if __name__ == "__main__":
    main()
