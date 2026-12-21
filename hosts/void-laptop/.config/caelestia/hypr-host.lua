-- Void Linux / Dell XPS 13 9350 host-specific Hyprland overrides.

-- Built-in display: 1920x1200 @ 120Hz (native 2.20 gamma EOTF, no piecewise sRGB black lift)
hl.monitor({
    output   = "eDP-1",
    mode     = "1920x1200@120",
    position = "auto",
    scale    = 1,
    sdr_eotf = "gamma22",
})

-- Logitech M240 Bluetooth Mouse: lower sensitivity, no acceleration
hl.device({
    name          = "logi-m240-mouse",
    sensitivity   = -0.35,
    accel_profile = "flat",
})

-- Built-in Touchpad: higher sensitivity
hl.device({
    name        = "ven_04f3:00-04f3:31d1-touchpad",
    sensitivity = 0.1,
})

-- Void Linux does not package qtengine; fall back to Qt's built-in gtk3 platform theme
-- so Qt6/Quickshell resolves the GTK icon theme (Papirus-Dark) instead of hicolor.
hl.env("QT_QPA_PLATFORMTHEME", "gtk3")

hl.config({
    env = {
        "QML_IMPORT_PATH,/usr/lib/qt6/qml:/usr/local/lib/qt6/qml",
        "QML2_IMPORT_PATH,/usr/lib/qt6/qml:/usr/local/lib/qt6/qml",
    },
    render = {
        cm_sdr_eotf = "gamma22force",
    },
    cursor = {
        no_warps = true,
    },
})

hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment DISPLAY WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_SESSION_DESKTOP HYPRLAND_INSTANCE_SIGNATURE QT_QPA_PLATFORMTHEME NO_AT_BRIDGE GTK_A11Y")
    hl.exec_cmd("pgrep -u $(id -u) -x pipewire >/dev/null || exec pipewire")
    hl.exec_cmd("pgrep -u $(id -u) -f '^/home/theo/\\.local/bin/xps9350-v4l2-relay' >/dev/null || exec /home/theo/.local/bin/xps9350-v4l2-relay /dev/video42")
end)

-- Dell XPS 13 Copilot key (keyd maps leftmeta+leftshift+f23 -> evdev KEY_F23 = XKB code:201;
-- must use code:201 because XKB maps <FK23> to XF86TouchpadOff, not F23)
hl.bind("code:201", hl.dsp.exec_cmd("foot -T 'Antigravity' -e agy --dangerously-skip-permissions"))

-- Lid switch: when Caelestia Keep awake (caffeine) is active, turn eDP-1 off on close
-- instead of suspending (elogind lid-switch is inhibited by IdleInhibit.qml).
local function is_caffeine_active()
    local pid_path = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/caelestia-lid-inhibit.pid"
    local f = io.open(pid_path, "r")
    if not f then return false end
    local pid = tonumber(f:read("*l"))
    f:close()
    if not pid or pid <= 0 then return false end
    local cf = io.open("/proc/" .. math.floor(pid) .. "/cmdline", "rb")
    if not cf then return false end
    local cmd = cf:read("*a")
    cf:close()
    return cmd ~= nil and cmd:find("inhibit", 1, true) ~= nil
end

local function is_lid_closed()
    local f = io.open("/proc/acpi/button/lid/LID0/state", "r")
    if not f then return false end
    local state = f:read("*a")
    f:close()
    return state ~= nil and state:find("closed", 1, true) ~= nil
end

hl.bind("switch:on:Lid Switch", function()
    if not is_caffeine_active() then return end
    hl.dispatch(hl.dsp.dpms({ action = "disable", monitor = "eDP-1" }))
    if #hl.get_monitors() <= 1 then
        hl.exec_cmd(os.getenv("HOME") .. "/.local/bin/lid-caffeine-power enter")
    end
    -- Re-assert DPMS off after 1s in case lid closure triggers a stray touchpad/key wake event
    hl.timer(function()
        if is_lid_closed() and is_caffeine_active() then
            hl.dispatch(hl.dsp.dpms({ action = "disable", monitor = "eDP-1" }))
        end
    end, { timeout = 1000, type = "oneshot" })
end, { locked = true })

hl.bind("switch:off:Lid Switch", function()
    hl.dispatch(hl.dsp.dpms({ action = "enable", monitor = "eDP-1" }))
    hl.exec_cmd(os.getenv("HOME") .. "/.local/bin/lid-caffeine-power leave")
end, { locked = true })
