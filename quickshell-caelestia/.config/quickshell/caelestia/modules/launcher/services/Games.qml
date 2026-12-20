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

    function transformSearch(search: string): string {
        return search.slice(`${GlobalConfig.launcher.actionPrefix}game `.length);
    }

    function selector(item: var): string {
        return `${item.name} ${item.source} ${item.keywords}`;
    }

    function reload(): void {
        if (!getGames.running) {
            root.loading = true;
            getGames.running = true;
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
        id: getGames

        running: true
        command: ["python3", `${Quickshell.shellDir}/scripts/list-games.py`]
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
