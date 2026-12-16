pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia.Config

Singleton {
    id: root

    property bool available: false
    property string name: "Intel Arc GPU"
    property string driver: ""
    property real percentage: 0
    property real renderPercentage: 0
    property real computePercentage: 0
    property real copyPercentage: 0
    property real videoPercentage: 0
    property real videoEnhancePercentage: 0
    property int currentFreq: 0
    property int maxFreq: 0
    readonly property real freqRatio: maxFreq > 0 ? Math.max(0, Math.min(1, currentFreq / maxFreq)) : 0
    property bool hasTemperature: false
    property real temperature: NaN

    readonly property string freqText: `${currentFreq} MHz`
    readonly property string maxFreqText: maxFreq > 0 ? `/ ${maxFreq} MHz` : ""

    property string _binPath: ""
    property int _refCount: 0
    property int _retryCount: 0
    property bool _restartingForInterval: false
    readonly property int _intervalMs: Math.max(250, GlobalConfig.dashboard.resourceUpdateInterval)

    function _resetLiveState(): void {
        percentage = 0;
        renderPercentage = 0;
        computePercentage = 0;
        copyPercentage = 0;
        videoPercentage = 0;
        videoEnhancePercentage = 0;
        currentFreq = 0;
        temperature = NaN;
    }

    function ref(): void {
        _refCount++;
        if (_refCount === 1)
            _retryCount = 0;
    }

    function unref(): void {
        _refCount = Math.max(0, _refCount - 1);
        if (_refCount === 0) {
            restartTimer.stop();
            intervalRestartTimer.stop();
            _restartingForInterval = false;
            _resetLiveState();
        }
    }

    Component.onCompleted: probeProc.running = true

    Connections {
        target: GlobalConfig.dashboard

        function onResourceUpdateIntervalChanged(): void {
            if (monitorProc.running) {
                root._restartingForInterval = true;
                intervalRestartTimer.restart();
            }
        }
    }

    Timer {
        id: intervalRestartTimer

        interval: 100
        repeat: false
    }

    Timer {
        id: restartTimer

        interval: 2000
        repeat: false
    }

    Process {
        id: probeProc

        command: [
            "sh",
            "-c",
            "found=0; " +
            "for v in /sys/class/drm/card*/device/vendor; do " +
            "  [ -r \"$v\" ] || continue; " +
            "  case \"$(cat \"$v\" 2>/dev/null)\" in 0x8086|0X8086) found=1; break ;; esac; " +
            "done; " +
            "[ \"$found\" = 1 ] || exit 0; " +
            "src=\"$HOME/.config/quickshell/caelestia/scripts/intel-gpu-mon.c\"; " +
            "bin=\"$HOME/.cache/caelestia/intel-gpu-mon\"; " +
            "if [ ! -x \"$bin\" ] || { [ -r \"$src\" ] && [ \"$src\" -nt \"$bin\" ]; }; then " +
            "  [ -r \"$src\" ] || exit 1; " +
            "  command -v cc >/dev/null 2>&1 || exit 1; " +
            "  mkdir -p \"$HOME/.cache/caelestia\" || exit 1; " +
            "  tmp=\"$bin.tmp.$$\"; " +
            "  if cc -O2 -std=c11 -Wall -Wextra -o \"$tmp\" \"$src\" 2>/dev/null; then " +
            "    mv -f \"$tmp\" \"$bin\" || { rm -f \"$tmp\"; exit 1; }; " +
            "  else " +
            "    rm -f \"$tmp\"; exit 1; " +
            "  fi; " +
            "fi; " +
            "printf '%s\\n' \"$bin\"; " +
            "exec \"$bin\" --probe"
        ]

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                if (lines.length < 2)
                    return;

                const bin = lines[0].trim();
                const jsonLine = lines[1].trim();
                if (!bin || !jsonLine)
                    return;

                try {
                    const info = JSON.parse(jsonLine);
                    if (!info.available)
                        return;

                    if (typeof info.name === "string" && info.name.length > 0)
                        root.name = info.name;
                    if (typeof info.driver === "string")
                        root.driver = info.driver;
                    if (typeof info.maxFreq === "number" && info.maxFreq > 0)
                        root.maxFreq = Math.round(info.maxFreq);
                    root.hasTemperature = Boolean(info.hasTemp);
                    root._binPath = bin;
                    root.available = true;
                } catch (e) {}
            }
        }
    }

    Process {
        id: monitorProc

        command: [root._binPath, "--interval", String(root._intervalMs)]
        running: root.available && root._refCount > 0 && root._binPath.length > 0 && !restartTimer.running && !intervalRestartTimer.running

        stdout: SplitParser {
            onRead: line => {
                const trimmed = line.trim();
                if (!trimmed)
                    return;

                try {
                    const d = JSON.parse(trimmed);
                    if (typeof d.pct === "number" && isFinite(d.pct))
                        root.percentage = Math.max(0, Math.min(1, d.pct));
                    if (typeof d.rcs === "number" && isFinite(d.rcs))
                        root.renderPercentage = Math.max(0, Math.min(1, d.rcs));
                    if (typeof d.ccs === "number" && isFinite(d.ccs))
                        root.computePercentage = Math.max(0, Math.min(1, d.ccs));
                    if (typeof d.bcs === "number" && isFinite(d.bcs))
                        root.copyPercentage = Math.max(0, Math.min(1, d.bcs));
                    if (typeof d.vcs === "number" && isFinite(d.vcs))
                        root.videoPercentage = Math.max(0, Math.min(1, d.vcs));
                    if (typeof d.vecs === "number" && isFinite(d.vecs))
                        root.videoEnhancePercentage = Math.max(0, Math.min(1, d.vecs));
                    if (typeof d.freq === "number" && isFinite(d.freq))
                        root.currentFreq = Math.max(0, Math.round(d.freq));
                    if (typeof d.maxFreq === "number" && isFinite(d.maxFreq) && d.maxFreq > 0)
                        root.maxFreq = Math.round(d.maxFreq);

                    if (typeof d.temp === "number" && isFinite(d.temp)) {
                        root.hasTemperature = true;
                        root.temperature = d.temp;
                    } else if (d.temp === null) {
                        root.temperature = NaN;
                    }

                    root._retryCount = 0;
                } catch (e) {}
            }
        }

        onExited: {
            if (root._restartingForInterval) {
                root._restartingForInterval = false;
                return;
            }
            if (root._refCount > 0 && !intervalRestartTimer.running && root._retryCount < 3) {
                root._retryCount++;
                restartTimer.restart();
            }
        }
    }
}
