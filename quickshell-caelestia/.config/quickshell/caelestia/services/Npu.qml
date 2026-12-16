pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia.Config

Singleton {
    id: root

    property string devicePath: ""
    readonly property bool available: devicePath.length > 0

    property string name: "Intel NPU"
    property real percentage: 0
    property int currentFreq: 0
    property int maxFreq: 0
    readonly property real freqRatio: maxFreq > 0 ? Math.max(0, Math.min(1, currentFreq / maxFreq)) : 0
    property double memoryBytes: 0
    property string runtimeStatus: "suspended"
    readonly property bool active: runtimeStatus === "active"

    readonly property string freqText: `${currentFreq} MHz`
    readonly property string maxFreqText: maxFreq > 0 ? `/ ${maxFreq} MHz` : ""

    property int _refCount: 0
    property real _lastBusyUs: -1
    property double _lastSampleMs: 0

    function ref(): void {
        _refCount++;
        if (_refCount === 1 && available)
            poll();
    }

    function unref(): void {
        _refCount = Math.max(0, _refCount - 1);
        if (_refCount === 0) {
            _lastBusyUs = -1;
            _lastSampleMs = 0;
        }
    }

    function poll(): void {
        if (!available)
            return;
        busyFile.reload();
        freqFile.reload();
        memFile.reload();
        statusFile.reload();
        if (maxFreq <= 0)
            maxFreqFile.reload();
    }

    Component.onCompleted: detectProc.running = true

    Process {
        id: detectProc

        command: [
            "sh",
            "-c",
            "for d in /sys/class/accel/accel*/device; do " +
            "if [ -r \"$d/npu_busy_time_us\" ]; then " +
            "echo \"$d\"; " +
            "slot=$(sed -n 's/^PCI_SLOT_NAME=//p' \"$d/uevent\" 2>/dev/null); " +
            "if [ -n \"$slot\" ] && command -v lspci >/dev/null 2>&1; then " +
            "lspci -s \"$slot\" 2>/dev/null | head -n 1; " +
            "fi; " +
            "exit 0; " +
            "fi; " +
            "done"
        ]

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                const dev = (lines[0] ?? "").trim();
                if (!dev)
                    return;

                const rawPci = (lines[1] ?? "").trim();
                if (rawPci) {
                    const idx = rawPci.indexOf(": ");
                    let parsed = idx >= 0 ? rawPci.slice(idx + 2) : rawPci;
                    parsed = parsed
                        .replace(/\bCorporation\s+/g, "")
                        .replace(/\bSeries Processors\s+/g, "")
                        .replace(/\s*\(rev\s+[0-9a-fA-F]+\)\s*$/g, "")
                        .replace(/\s+NPU$/i, "")
                        .trim();
                    if (parsed)
                        root.name = parsed;
                }

                root.devicePath = dev;
                if (root._refCount > 0)
                    root.poll();
            }
        }
    }

    FileView {
        id: busyFile

        path: root.available ? `${root.devicePath}/npu_busy_time_us` : ""
        onLoaded: {
            const nowMs = Date.now();
            const busyUs = parseFloat(text().trim());
            if (isNaN(busyUs))
                return;

            if (root._lastBusyUs >= 0 && (nowMs - root._lastSampleMs) >= 100) {
                const deltaBusyUs = busyUs >= root._lastBusyUs ? (busyUs - root._lastBusyUs) : 0;
                const deltaWallUs = (nowMs - root._lastSampleMs) * 1000.0;
                root.percentage = Math.max(0, Math.min(1, deltaBusyUs / deltaWallUs));
                root._lastBusyUs = busyUs;
                root._lastSampleMs = nowMs;
            } else if (root._lastBusyUs < 0) {
                root.percentage = 0;
                root._lastBusyUs = busyUs;
                root._lastSampleMs = nowMs;
            }
        }
    }

    FileView {
        id: freqFile

        path: root.available ? `${root.devicePath}/npu_current_frequency_mhz` : ""
        onLoaded: {
            const v = parseInt(text().trim(), 10);
            if (!isNaN(v))
                root.currentFreq = v;
        }
    }

    FileView {
        id: maxFreqFile

        path: root.available ? `${root.devicePath}/npu_max_frequency_mhz` : ""
        onLoaded: {
            const v = parseInt(text().trim(), 10);
            if (!isNaN(v))
                root.maxFreq = v;
        }
    }

    FileView {
        id: memFile

        path: root.available ? `${root.devicePath}/npu_memory_utilization` : ""
        onLoaded: {
            const v = parseFloat(text().trim());
            if (!isNaN(v))
                root.memoryBytes = v;
        }
    }

    FileView {
        id: statusFile

        path: root.available ? `${root.devicePath}/power/runtime_status` : ""
        onLoaded: {
            const s = text().trim();
            if (s) {
                root.runtimeStatus = s;
                if (s === "suspended")
                    root.currentFreq = 0;
            }
        }
    }

    Timer {
        interval: Math.max(250, GlobalConfig.dashboard.resourceUpdateInterval)
        running: root.available && root._refCount > 0
        repeat: true
        onTriggered: root.poll()
    }
}
