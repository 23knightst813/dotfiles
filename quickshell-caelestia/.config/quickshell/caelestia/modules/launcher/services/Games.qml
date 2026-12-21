pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia.Config
import qs.utils
import qs.modules.launcher

Searcher {
    id: root

    property bool loading: true
    property string _binPath: ""

    function transformSearch(search: string): string {
        return search.slice(`${GlobalConfig.launcher.actionPrefix}game `.length);
    }

    function selector(item: var): string {
        return `${item.name} ${item.source} ${item.keywords}`;
    }

    function reload(): void {
        if (root._binPath.length > 0) {
            if (!getGames.running) {
                root.loading = true;
                getGames.running = true;
            }
        } else if (!buildProc.running) {
            root.loading = true;
            buildProc.running = true;
        }
    }

    list: games.instances
    useFuzzy: GlobalConfig.launcher.useFuzzy.apps
    keys: ["name", "keywords", "source"]
    weights: [0.8, 0.15, 0.05]

    Variants {
        id: games

        Game {}
    }

    Process {
        id: buildProc

        running: true
        command: [
            "sh",
            "-c",
            "src=\"$1\"; " +
            "bin=\"$HOME/.cache/caelestia/list-games\"; " +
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
            "printf '%s\\n' \"$bin\"",
            "--",
            `${Quickshell.shellDir}/scripts/list-games.c`
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const bin = text.trim();
                if (bin.length > 0) {
                    root._binPath = bin;
                    getGames.running = true;
                } else {
                    root.loading = false;
                }
            }
        }
        onExited: exitCode => {
            if (exitCode !== 0) {
                console.warn("Failed to build list-games binary (exit", exitCode, ")");
                root.loading = false;
            }
        }
    }

    Process {
        id: getGames

        running: false
        command: [root._binPath]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text);
                    games.model = Array.isArray(parsed) ? parsed : [];
                } catch (e) {
                    console.warn("Failed to parse games list:", e);
                    games.model = [];
                } finally {
                    root.loading = false;
                }
            }
        }
        onExited: exitCode => {
            if (exitCode !== 0)
                root.loading = false;
        }
    }

    component Game: QtObject {
        required property var modelData
        readonly property string gameId: modelData.id ?? ""
        readonly property string name: modelData.name ?? ""
        readonly property string source: modelData.source ?? ""
        readonly property string keywords: modelData.keywords ?? ""
        readonly property string image: modelData.image ?? ""
        readonly property string iconName: modelData.iconName ?? ""
        readonly property var command: modelData.command ?? []

        function onClicked(list: AppList): void {
            list.screenState.launcher = false;
            if (command.length > 0)
                Quickshell.execDetached(command);
        }
    }
}
