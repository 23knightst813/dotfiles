-- Caelestia shared user config (Void laptop + CachyOS desktop).
-- Loaded after all Caelestia defaults, so anything here overrides them.

local home = os.getenv("HOME")

hl.env("PATH", home .. "/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
hl.env("TERMINAL", "foot")

hl.config({
    input = {
        kb_layout = "gb",
        natural_scroll = false,
        touchpad = {
            natural_scroll = false,
        },
    },
})

-- Regional screenshot to clipboard (Ctrl + Shift + 4 / physical Left Ctrl + Shift + 4)
hl.bind("CTRL + SHIFT + 4", hl.dsp.exec_cmd('grim -g "$(slurp)" - | wl-copy'))

-- macOS-style extras (physical Left Ctrl = Command via keyd) ---------------------------

-- Drag/resize windows with physical Left Super (CTRL via keyd) instead of physical Left Ctrl (SUPER)
hl.unbind("SUPER + mouse:272")
hl.unbind("SUPER + mouse:273")
hl.bind("CTRL + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind("CTRL + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Auto-paste selected clipboard entry into the active window (physical Super + V -> SUPER + V via keyd)
hl.unbind("SUPER + V")
hl.bind("SUPER + V", hl.dsp.exec_cmd([[pkill fuzzel || (caelestia clipboard && sleep 0.1 && hyprctl dispatch 'hl.dsp.send_shortcut({ mods = "CTRL", key = "v" })')]]))


-- Cmd+H / Cmd+M hide or minimise the active window into a special workspace.
hl.bind("SUPER + ALT + H", hl.dsp.workspace.toggle_special("minimized"))

-- Caelestia's shell restart binds use R, which keyd sends to the focused app
-- (Cmd+R), so keep equivalent bindings on a free key.
hl.bind("CTRL + SUPER + SHIFT + F12", hl.dsp.exec_cmd("caelestia shell -k"), { release = true })
hl.bind("CTRL + SUPER + ALT + F12", hl.dsp.exec_cmd("caelestia shell -r -d"), { release = true })

-- Move active window into named special workspaces (matches toggle keys + Shift)
hl.bind("SUPER + ALT + SHIFT + M", hl.dsp.window.move({ workspace = "special:music" }))
hl.bind("SUPER + ALT + SHIFT + D", hl.dsp.window.move({ workspace = "special:communication" }))
hl.bind("SUPER + ALT + SHIFT + R", hl.dsp.window.move({ workspace = "special:todo" }))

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

-- GloView (macOS Mission Control overview) ------------------------------------

hl.on("hyprland.start", function()
    hl.exec_cmd("hyprpm reload")
    hl.exec_cmd("pgrep -u $(id -u) -x bt-agent >/dev/null || exec " .. home .. "/.local/bin/bt-agent")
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
