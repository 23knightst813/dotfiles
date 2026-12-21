-- Caelestia shared user config (Void laptop + CachyOS desktop).
-- Loaded after all Caelestia defaults, so anything here overrides them.

local home = os.getenv("HOME")

hl.env("PATH", home .. "/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
hl.env("TERMINAL", "foot")
hl.env("NO_AT_BRIDGE", "1")
hl.env("GTK_A11Y", "none")

hl.config({
    input = {
        kb_layout = "gb",
        natural_scroll = false,
        touchpad = {
            natural_scroll = false,
        },
    },
})

-- macOS-style extras (physical Left Ctrl = Command via keyd) ---------------------------

-- Drag/resize windows with physical Left Super (CTRL via keyd) instead of physical Left Ctrl (SUPER)
hl.unbind("SUPER + mouse:272")
hl.unbind("SUPER + mouse:273")
hl.bind("CTRL + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind("CTRL + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Auto-paste selected clipboard entry into the active window (physical Super + V -> SUPER + V via keyd)
hl.unbind("SUPER + V")
hl.bind("SUPER + V", hl.dsp.exec_cmd([[pkill fuzzel || (caelestia clipboard pick && sleep 0.1 && hyprctl dispatch 'hl.dsp.send_shortcut({ mods = "CTRL", key = "v" })')]]))

-- Instant replay clip (physical Super+G -> SUPER+G via keyd; Super+Alt+G toggles manually)
hl.bind("SUPER + G", hl.dsp.exec_cmd(home .. "/.local/bin/gsr-replay save"))
hl.bind("SUPER + ALT + G", hl.dsp.exec_cmd(home .. "/.local/bin/gsr-replay toggle"))


-- Toggle the minimized special workspace (move windows with SUPER + ALT + SHIFT + H).
hl.bind("SUPER + ALT + H", hl.dsp.workspace.toggle_special("minimized"))

-- Caelestia's shell restart binds use R, which keyd sends to the focused app
-- (Cmd+R), so unbind them (and the test notification bind) and keep F12 equivalents.
hl.unbind("CTRL + SUPER + SHIFT + R")
hl.unbind("CTRL + SUPER + ALT + R")
hl.unbind("SUPER + ALT + F12")
hl.bind("CTRL + SUPER + SHIFT + F12", hl.dsp.exec_cmd("caelestia shell stop"), { release = true })
hl.bind("CTRL + SUPER + ALT + F12", hl.dsp.exec_cmd("caelestia shell restart -d"), { release = true })

-- Move active window into named special workspaces (matches toggle keys + Shift)
hl.bind("SUPER + ALT + SHIFT + M", hl.dsp.window.move({ workspace = "special:music" }))
hl.bind("SUPER + ALT + SHIFT + D", hl.dsp.window.move({ workspace = "special:communication" }))
hl.bind("SUPER + ALT + SHIFT + R", hl.dsp.window.move({ workspace = "special:todo" }))
hl.bind("SUPER + ALT + SHIFT + H", hl.dsp.window.move({ workspace = "special:minimized", follow = false }))

-- Auto-move Spotifast, ZapFast, and Discord Phoenix into their special workspaces
hl.window_rule({ match = { class = "spotifast" }, workspace = "special:music" })
hl.window_rule({ match = { class = "zapfast" }, workspace = "special:communication" })
hl.window_rule({ match = { class = "com.discord.libdiscord" }, workspace = "special:communication" })

-- On-demand OneDrive sync for Terraria saves on game open/close (replaces 24/7 onedrive --monitor)
local function is_terraria_window(win)
    local class = (win.class or ""):lower()
    local title = (win.title or ""):lower()
    return class:find("terraria", 1, true) ~= nil
        or title:find("terraria", 1, true) ~= nil
        or class:find("tmodloader", 1, true) ~= nil
        or title:find("tmodloader", 1, true) ~= nil
end

hl.on("window.open", function(win)
    if is_terraria_window(win) then
        hl.exec_cmd(home .. "/.local/bin/terraria-sync")
    end
end)

hl.on("window.close", function(win)
    if is_terraria_window(win) then
        hl.exec_cmd(home .. "/.local/bin/terraria-sync")
    end
end)

-- Extra game window tags (in addition to Caelestia's Steam/Gamescope defaults)
hl.window_rule({
    match = {
        class = "^([Mm]inecraft.*|.*[Tt]erraria.*|.*t[Mm]od[Ll]oader.*|retroarch|dolphin-emu|pcsx2.*|rpcs3|ryujinx|yuzu|citron|eden|cemu|ppsspp.*|mgba.*|melonds|duckstation.*|flycast|xemu|scummvm)$",
    },
    tag = "+game",
})

-- Auto-start 30s gpu-screen-recorder RAM replay buffer while a game is open
local excluded_game_classes = {
    foot = true,
    footclient = true,
    steam = true,
    steamwebhelper = true,
    heroic = true,
    ["com.heroicgameslauncher.hgl"] = true,
    ["org.prismlauncher.prismlauncher"] = true,
    prismlauncher = true,
    r2modman = true,
    lutris = true,
    ["net.lutris.lutris"] = true,
    bottles = true,
    ["com.usebottles.bottles"] = true,
    ["steam.exe"] = true,
    ["steamwebhelper.exe"] = true,
    ["explorer.exe"] = true,
    ["winecfg.exe"] = true,
    ["winedbg.exe"] = true,
    ["conhost.exe"] = true,
    ["services.exe"] = true,
    ["tabtip.exe"] = true,
    ["winedevice.exe"] = true,
}

local function is_game_class(cls)
    if cls == "" then return false end
    return cls:match("^steam_app_%d+$") ~= nil
        or cls == "steam_app_default"
        or cls == "gamescope"
        or cls:match("%.exe$") ~= nil
        or cls:find("terraria", 1, true) ~= nil
        or cls:find("tmodloader", 1, true) ~= nil
        or cls:match("^minecraft") ~= nil
        or cls == "retroarch"
        or cls == "dolphin-emu"
        or cls:match("^pcsx2") ~= nil
        or cls == "rpcs3"
        or cls == "ryujinx"
        or cls == "yuzu"
        or cls == "citron"
        or cls == "eden"
        or cls == "cemu"
        or cls:match("^ppsspp") ~= nil
        or cls:match("^mgba") ~= nil
        or cls == "melonds"
        or cls:match("^duckstation") ~= nil
        or cls == "flycast"
        or cls == "xemu"
        or cls == "scummvm"
end

local function file_read_all(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function is_game_pid(pid)
    if type(pid) ~= "number" or pid <= 0 then return false end
    local env = file_read_all("/proc/" .. math.floor(pid) .. "/environ")
    if env then
        local hay = "\0" .. env
        if hay:find("\0SteamAppId=[1-9]")
            or hay:find("\0SteamGameId=[1-9]")
            or hay:find("\0STEAM_COMPAT_APP_ID=[1-9]")
            or hay:find("\0HEROIC_APP_NAME=[^\0]")
            or hay:find("\0UMU_ID=[^\0]")
            or hay:find("\0LUTRIS_GAME_UUID=[^\0]")
            or hay:find("\0GAMEMODERUNEXEC=[^\0]")
            or hay:find("\0WINEPREFIX=[^\0]*/[Hh]eroic")
            or hay:find("\0WINEPREFIX=[^\0]*/Games")
            or hay:find("\0WINEPREFIX=[^\0]*/Bottles")
            or hay:find("\0WINEPREFIX=[^\0]*/lutris")
            or hay:find("\0WINEPREFIX=[^\0]*/compatdata") then
            return true
        end
    end
    local cmd = file_read_all("/proc/" .. math.floor(pid) .. "/cmdline")
    if cmd then
        if cmd:find("PrismLauncher/instances/", 1, true)
            or cmd:find("net.minecraft", 1, true)
            or cmd:find("/steamapps/common/", 1, true)
            or cmd:find("/Games/", 1, true) then
            return true
        end
    end
    return false
end

local function is_game_window(win)
    if not win then return false end
    local cls = (win.class or ""):lower()
    local init_cls = (win.initial_class or win.initialClass or ""):lower()
    if excluded_game_classes[cls] or excluded_game_classes[init_cls] then
        return false
    end
    if type(win.tags) == "table" then
        for _, tag in ipairs(win.tags) do
            if type(tag) == "string" and tag:gsub("%*$", "") == "game" then
                return true
            end
        end
    end
    if win.content_type == "game" or win.contentType == "game" then
        return true
    end
    if is_game_class(cls) or is_game_class(init_cls) then
        return true
    end
    return is_game_pid(win.pid)
end

local function has_auto_replay_running()
    local state_dir = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/gsr-replay"
    local pid_file = io.open(state_dir .. "/pid", "r")
    if not pid_file then return false end
    pid_file:close()
    local manual_file = io.open(state_dir .. "/manual", "r")
    if manual_file then
        manual_file:close()
        return false
    end
    return true
end

-- Fullscreen screenshot: skip notification preview & Swappy while in a game
local function fullscreen_screenshot()
    if is_game_window(hl.get_active_window()) then
        local mon = hl.get_active_monitor()
        local mon_arg = ""
        if mon and type(mon.name) == "string" and mon.name ~= "" then
            mon_arg = "-o '" .. mon.name:gsub("'", "'\\''") .. "' "
        end
        hl.exec_cmd(
            'dir="${CAELESTIA_SCREENSHOTS_DIR:-${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots}"; '
            .. 'mkdir -p "$dir"; '
            .. 'dest="$dir/$(date +%Y%m%d%H%M%S).png"; '
            .. 'grim ' .. mon_arg .. '"$dest" && wl-copy --type image/png < "$dest"'
        )
    else
        hl.exec_cmd("caelestia screenshot screen -c")
    end
end

local function region_screenshot(edit)
    return function()
        if is_game_window(hl.get_active_window()) then
            hl.exec_cmd(
                'geom="$(slurp)" || exit 0; '
                .. '[ -n "$geom" ] || exit 0; '
                .. 'dir="${CAELESTIA_SCREENSHOTS_DIR:-${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots}"; '
                .. 'mkdir -p "$dir"; '
                .. 'dest="$dir/$(date +%Y%m%d%H%M%S).png"; '
                .. 'grim -g "$geom" "$dest" && wl-copy --type image/png < "$dest"'
            )
        else
            hl.exec_cmd(edit and "caelestia screenshot region -e -c" or "caelestia screenshot region -c")
        end
    end
end

hl.unbind("Print")
hl.unbind("SUPER + SHIFT + 3")
hl.unbind("SUPER + SHIFT + 4")
hl.bind("Print", fullscreen_screenshot, { locked = true })
hl.bind("SUPER + SHIFT + 3", fullscreen_screenshot, { locked = true })
hl.bind("SUPER + SHIFT + 4", region_screenshot(false))
hl.bind("SUPER + SHIFT + 5", region_screenshot(true))

local function shell_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local last_game_toast = {}

local function is_same_window(a, b)
    if a == b then return true end
    if a.stable_id ~= nil and b.stable_id ~= nil and a.stable_id == b.stable_id then
        return true
    end
    if a.address ~= nil and b.address ~= nil and a.address == b.address then
        return true
    end
    return false
end

local function route_game_window(win)
    local win_ws_id = win.workspace and win.workspace.id
    local occupied = {}
    local other_on_same_ws = false
    local same_pid_ws = nil

    for _, w in ipairs(hl.get_windows() or {}) do
        if not is_same_window(w, win) then
            local ws_id = w.workspace and w.workspace.id
            if type(ws_id) == "number" and ws_id > 0 then
                occupied[ws_id] = true
                if ws_id == win_ws_id then
                    other_on_same_ws = true
                end
                if win.pid and win.pid > 0 and w.pid == win.pid then
                    same_pid_ws = ws_id
                end
            end
        end
    end

    if type(win_ws_id) == "number" and win_ws_id > 0 and not other_on_same_ws then
        return
    end

    local target_ws
    if same_pid_ws and same_pid_ws ~= win_ws_id then
        target_ws = same_pid_ws
    else
        target_ws = 1
        while occupied[target_ws] do
            target_ws = target_ws + 1
        end
    end

    hl.dispatch(hl.dsp.window.move({ window = win, workspace = target_ws, follow = false }))

    local toast_key = (win.pid and win.pid > 0) and ("pid:" .. tostring(win.pid))
        or ("class:" .. tostring((win.class and win.class ~= "") and win.class or "game"))
    local now = os.time()
    if last_game_toast[toast_key] and (now - last_game_toast[toast_key]) < 10 then
        return
    end
    last_game_toast[toast_key] = now

    local label = (type(win.title) == "string" and win.title ~= "") and win.title
        or ((type(win.class) == "string" and win.class ~= "") and win.class or "Game")
    if #label > 60 then
        label = label:sub(1, 57) .. "..."
    end

    hl.exec_cmd(
        "qs -c caelestia ipc call toaster info "
        .. shell_quote("Game launched") .. " "
        .. shell_quote(label .. " opened on workspace " .. tostring(target_ws)) .. " "
        .. shell_quote("gamepad")
    )
end

hl.on("window.open", function(win)
    if is_game_window(win) then
        route_game_window(win)
        hl.exec_cmd(home .. "/.local/bin/gsr-replay sync")
    end
end)

hl.on("window.close", function(win)
    if is_game_window(win) or has_auto_replay_running() then
        hl.exec_cmd(home .. "/.local/bin/gsr-replay sync")
    end
end)

-- GloView (macOS Mission Control overview) ------------------------------------

hl.on("hyprland.start", function()
    hl.exec_cmd("hyprpm reload")
    hl.exec_cmd("pgrep -u $(id -u) -x bt-agent >/dev/null || exec " .. home .. "/.local/bin/bt-agent")
    hl.exec_cmd(home .. "/.local/bin/gsr-replay sync")
end)

local function is_plugin_loaded(name)
    local target = name:lower()
    for _, plugin in ipairs(hl.get_loaded_plugins()) do
        if plugin.name and plugin.name:lower() == target then
            return true
        end
    end
    return false
end

if is_plugin_loaded("gloview") then
    local ok, scheme = pcall(require, "scheme.current")
    local function argb(alpha, hex, fallback)
        return (ok and scheme and hex) and tonumber(alpha .. hex, 16) or fallback
    end

    hl.config({
        plugin = {
            gloview = {
                layout             = "rows",
                preview_round      = 14,
                strip_card_round   = 12,
                blur               = 1.0,
                dynamic_workspaces = 1,
                hide_top_layers     = 1,
                passthrough_keys    = 1,
                key_close           = "escape, ctrl+down",
                key_prev_workspace  = "shift+tab, ctrl+super+pageup",
                key_next_workspace  = "tab, ctrl+super+pagedown",
                select_border       = argb("f0", scheme and scheme.primary, 0xf0c8c1ed),
                hover_border        = argb("e0", scheme and scheme.onSurface, 0xe0ffffff),
                strip_active_border = argb("f0", scheme and scheme.primary, 0xf0ffffff),
                preview_bg          = argb("ff", scheme and scheme.surfaceContainer, 0xff14181f),
            },
        },
    })

    -- Physical Super + Up Arrow opens Mission Control (Super + Down closes via key_close)
    hl.bind("CTRL + Up", hl.plugin.gloview.open)
end

-- Load machine-specific overrides (~/.config/caelestia/hypr-host.lua) if present.
pcall(require, "hypr-host")
