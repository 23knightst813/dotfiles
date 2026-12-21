pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia.Config
import Caelestia.Scheme
import qs.utils

Searcher {
    id: root

    readonly property string colourCachePath: `${Paths.cache}/wallpaper-colours.json`
    property var colourIndex: ({})
    property bool colourIndexing: false

    readonly property list<var> colourSwatches: [
        { id: "red", label: "Red", hex: "#e05252", darkIcon: false },
        { id: "orange", label: "Orange", hex: "#e88b47", darkIcon: false },
        { id: "yellow", label: "Yellow", hex: "#e6c34d", darkIcon: true },
        { id: "green", label: "Green", hex: "#57b870", darkIcon: false },
        { id: "cyan", label: "Cyan", hex: "#45b8c4", darkIcon: false },
        { id: "blue", label: "Blue", hex: "#4d88e8", darkIcon: false },
        { id: "purple", label: "Purple", hex: "#9b6be8", darkIcon: false },
        { id: "pink", label: "Pink", hex: "#e56ba6", darkIcon: false },
        { id: "brown", label: "Brown", hex: "#9e6e4b", darkIcon: false },
        { id: "monochrome", label: "Monochrome", hex: "#8e9299", darkIcon: false },
        { id: "dark", label: "Dark", hex: "#22252d", darkIcon: false },
        { id: "light", label: "Light", hex: "#e8eaed", darkIcon: true }
    ]

    readonly property var colourAliases: ({
            "red": "red",
            "crimson": "red",
            "scarlet": "red",
            "maroon": "red",
            "ruby": "red",
            "orange": "orange",
            "amber": "orange",
            "peach": "orange",
            "coral": "orange",
            "yellow": "yellow",
            "gold": "yellow",
            "golden": "yellow",
            "green": "green",
            "emerald": "green",
            "mint": "green",
            "olive": "green",
            "lime": "green",
            "sage": "green",
            "cyan": "cyan",
            "teal": "cyan",
            "aqua": "cyan",
            "turquoise": "cyan",
            "blue": "blue",
            "navy": "blue",
            "azure": "blue",
            "cobalt": "blue",
            "sky": "blue",
            "purple": "purple",
            "violet": "purple",
            "lavender": "purple",
            "indigo": "purple",
            "mauve": "purple",
            "plum": "purple",
            "lilac": "purple",
            "pink": "pink",
            "magenta": "pink",
            "fuchsia": "pink",
            "blush": "pink",
            "brown": "brown",
            "beige": "brown",
            "tan": "brown",
            "sepia": "brown",
            "earthy": "brown",
            "black": "black",
            "obsidian": "black",
            "white": "white",
            "snow": "white",
            "grey": "grey",
            "gray": "grey",
            "silver": "grey",
            "monochrome": "monochrome",
            "mono": "monochrome",
            "bw": "monochrome",
            "grayscale": "monochrome",
            "greyscale": "monochrome",
            "dark": "dark",
            "dim": "dark",
            "light": "light",
            "bright": "light",
            "warm": "warm",
            "sunset": "warm",
            "autumn": "warm",
            "cool": "cool",
            "cold": "cool",
            "icy": "cool",
            "arctic": "cool",
            "pastel": "pastel",
            "soft": "pastel",
            "muted": "pastel",
            "vibrant": "vibrant",
            "vivid": "vibrant",
            "neon": "vibrant",
            "colorful": "vibrant",
            "colourful": "vibrant",
            "saturated": "vibrant"
        })

    function parseHexColour(token: string): var {
        const m = /^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/.exec(token);
        if (!m)
            return null;
        let hex = m[1];
        if (hex.length === 3)
            hex = hex[0] + hex[0] + hex[1] + hex[1] + hex[2] + hex[2];
        return [parseInt(hex.slice(0, 2), 16), parseInt(hex.slice(2, 4), 16), parseInt(hex.slice(4, 6), 16)];
    }

    function hexMatchScore(entry: var, targetRgb: var): real {
        const palette = entry?.p;
        if (!palette || palette.length === 0)
            return 0;
        let best = 0;
        for (let i = 0; i < palette.length; i++) {
            const p = palette[i];
            const dr = p[0] - targetRgb[0];
            const dg = p[1] - targetRgb[1];
            const db = p[2] - targetRgb[2];
            const rmean = (p[0] + targetRgb[0]) * 0.5;
            const dist = Math.sqrt(((512 + rmean) * dr * dr) / 256 + 4 * dg * dg + ((767 - rmean) * db * db) / 256);
            // Redmean max distance is ~765; <= 165 is visually close
            if (dist < 165) {
                const rankWeight = 1 - i * 0.08;
                const score = (1 - dist / 165) * rankWeight;
                if (score > best)
                    best = score;
            }
        }
        return best;
    }

    function colourScoreFor(path: string, colourIds: var, hexTargets: var): real {
        const entry = root.colourIndex[path];
        if (!entry)
            return 0;
        const c = entry.c || ({});
        let combined = 1.0;

        for (let i = 0; i < colourIds.length; i++) {
            const cid = colourIds[i];
            let s = c[cid] || 0;
            if (cid === "monochrome")
                s = Math.max(s, (c.grey || 0) * 0.85);
            else if (cid === "grey")
                s = Math.max(s, (c.monochrome || 0) * 0.5);

            const minThreshold = (cid === "dark" || cid === "light" || cid === "monochrome")
                ? 0.40
                : (cid === "warm" || cid === "cool" || cid === "vibrant" || cid === "pastel")
                    ? 0.22
                    : 0.14;
            if (s < minThreshold)
                return 0;
            combined *= s;
        }

        for (let i = 0; i < hexTargets.length; i++) {
            const hs = hexMatchScore(entry, hexTargets[i]);
            if (hs <= 0)
                return 0;
            combined *= hs;
        }

        return combined;
    }

    function searchWithColour(searchText: string, colourFilter: string, category: string): var {
        const rawTokens = searchText.trim().split(/\s+/).filter(t => t.length > 0);
        const colourIds = [];
        const rawColourWords = [];
        const hexTargets = [];
        const textTokens = [];

        if (colourFilter)
            colourIds.push(colourFilter);

        for (let i = 0; i < rawTokens.length; i++) {
            const tok = rawTokens[i];
            const lower = tok.toLowerCase();
            const hexRgb = parseHexColour(tok);
            if (hexRgb) {
                hexTargets.push(hexRgb);
            } else if (lower in root.colourAliases) {
                const canonical = root.colourAliases[lower];
                if (!colourIds.includes(canonical))
                    colourIds.push(canonical);
                rawColourWords.push(lower);
            } else {
                textTokens.push(tok);
            }
        }

        let candidates = textTokens.length > 0 ? root.query(textTokens.join(" ")) : [...root.list];
        if (category)
            candidates = candidates.filter(w => Wallpapers.categoryFor(w) === category);

        if (colourIds.length === 0 && hexTargets.length === 0)
            return candidates;

        const includePathMatches = textTokens.length === 0 && !colourFilter && hexTargets.length === 0 && rawColourWords.length > 0;
        const scored = [];

        for (let i = 0; i < candidates.length; i++) {
            const w = candidates[i];
            let score = colourScoreFor(w.path, colourIds, hexTargets);
            if (includePathMatches) {
                const rel = w.relativePath.toLowerCase();
                const allInPath = rawColourWords.every(word => rel.includes(word));
                if (allInPath)
                    score = Math.max(score + 0.12, 0.35);
            }
            if (score > 0)
                scored.push({ item: w, score });
        }

        scored.sort((a, b) => (b.score - a.score) || a.item.name.localeCompare(b.item.name));
        return scored.map(e => e.item);
    }

    function refreshColourIndex(): void {
        if (!colourIndexer.running)
            colourIndexer.running = true;
    }

    list: Wallpapers.model.entries
    key: "relativePath"
    useFuzzy: GlobalConfig.launcher.useFuzzy.wallpapers
    extraOpts: useFuzzy ? ({}) : ({
            forward: false
        })

    Connections {
        function onEntriesChanged(): void {
            reindexDebounce.restart();
        }

        target: Wallpapers.model
    }

    FileView {
        id: colourCacheView

        path: root.colourCachePath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                if (parsed && parsed.entries)
                    root.colourIndex = parsed.entries;
            } catch (e) {
                console.warn("WallpaperColours: failed to parse colour cache:", e);
            }
        }
        onLoadFailed: root.refreshColourIndex()
    }

    Timer {
        id: reindexDebounce

        interval: 1500
        onTriggered: root.refreshColourIndex()
    }

    Process {
        id: colourIndexer

        command: ["/opt/caelestia-cli/bin/python", Quickshell.shellPath("utils/scripts/wallpaper_colours.py"), "--dir", LibConfig.wallpapersDir, "--cache", root.colourCachePath]
        onRunningChanged: root.colourIndexing = running
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text.trim());
                    if (res && (res.indexed > 0 || res.removed > 0))
                        colourCacheView.reload();
                } catch (e) {}
            }
        }
    }
}
