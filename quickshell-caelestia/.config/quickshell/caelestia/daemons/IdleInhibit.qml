import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Caelestia.State
import qs.services // qmllint disable unused-imports

Scope {
    id: root

    Connections {
        function onInhibitIdleChanged(): void {
            if (RuntimeState.inhibitIdle)
                RuntimeState.inhibitingIdleSince = new Date().getTime();
        }

        target: RuntimeState
    }

    IdleInhibitor {
        enabled: RuntimeState.inhibitIdle
        window: PanelWindow {
            implicitWidth: 0
            implicitHeight: 0
            color: "transparent"
            mask: Region {}
        }
    }

    Process {
        id: lidInhibitProc

        running: RuntimeState.inhibitIdle
        command: [
            "sh",
            "-c",
            "cmd=$(command -v elogind-inhibit || command -v systemd-inhibit) || exit 0; " +
            "printf '%s\\n' \"$$\" > \"${XDG_RUNTIME_DIR:-/tmp}/caelestia-lid-inhibit.pid\"; " +
            "exec \"$cmd\" --what=handle-lid-switch --who=Caelestia --why='Keep awake mode active' --mode=block sleep infinity"
        ]
    }

    InternalIpc.Handler {
        function isEnabled(): bool {
            return RuntimeState.inhibitIdle;
        }

        function toggle(): void {
            RuntimeState.inhibitIdle = !RuntimeState.inhibitIdle;
        }

        function enable(): void {
            RuntimeState.inhibitIdle = true;
        }

        function disable(): void {
            RuntimeState.inhibitIdle = false;
        }

        function isWallpaperPlaying(): bool {
            return PersistentState.wallpaperPlaying;
        }

        function setWallpaperPlaying(playing: bool): void {
            PersistentState.wallpaperPlaying = playing;
        }

        target: "idleInhibitor"
    }
}
