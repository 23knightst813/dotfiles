pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.I18n

Singleton {
    id: root

    property list<var> sections: []
    property list<string> metaInterceptedKeys: []
    property list<string> winCtrlMetaKeys: []
    property bool keydInSync: true
    property int totalShortcuts: 0
    property int totalConflicts: 0
    property var paths: ({})
    property bool busy: false
    property string lastError: ""
    property string pendingToastTitle: ""
    property string pendingToastMsg: ""

    signal uiActionRequested(sectionId: string, editId: string, filterId: string, query: string)

    readonly property string helperPath: Quickshell.shellPath("utils/scripts/keybinds_helper.py")

    function refresh(): void {
        _run(["load"], "", "");
    }

    function setVariableBinds(varName: string, binds: var): void {
        _run(
            ["set-var", varName, JSON.stringify(binds)],
            Tr.tr("Shortcut updated"),
            Tr.tr("%1 saved to hypr-vars.lua and reloaded").arg(varName)
        );
    }

    function resetVariable(varName: string): void {
        _run(
            ["reset-var", varName],
            Tr.tr("Shortcut reset"),
            Tr.tr("%1 restored to default").arg(varName)
        );
    }

    function setBuiltinBind(builtinId: string, binds: var): void {
        _run(
            ["set-builtin", builtinId, JSON.stringify(binds)],
            Tr.tr("Shortcut updated"),
            Tr.tr("Override saved to hypr-user.lua and reloaded")
        );
    }

    function updateCustomBind(source: string, lineNumber: int, keyCombo: string, actionType: string, actionTarget: string, comment: string, flagsExpr: string): void {
        const payload = {
            source: source,
            lineNumber: lineNumber,
            keyCombo: keyCombo,
            actionType: actionType,
            actionTarget: actionTarget,
            comment: comment,
            flagsExpr: flagsExpr
        };
        _run(
            ["update-custom", JSON.stringify(payload)],
            Tr.tr("Custom shortcut updated"),
            Tr.tr("Saved to %1.lua and reloaded").arg(source)
        );
    }

    function addCustomBind(source: string, keyCombo: string, actionType: string, actionTarget: string, comment: string, flagsExpr: string): void {
        const payload = {
            source: source,
            keyCombo: keyCombo,
            actionType: actionType,
            actionTarget: actionTarget,
            comment: comment,
            flagsExpr: flagsExpr
        };
        _run(
            ["add-custom", JSON.stringify(payload)],
            Tr.tr("Custom shortcut added"),
            Tr.tr("Added %1 to %2.lua and reloaded").arg(keyCombo).arg(source)
        );
    }

    function setPluginOption(pluginName: string, optionKey: string, binds: var): void {
        const payload = {
            plugin: pluginName,
            optionKey: optionKey,
            binds: binds
        };
        _run(
            ["set-plugin-opt", JSON.stringify(payload)],
            Tr.tr("Plugin shortcut updated"),
            Tr.tr("%1.%2 saved to hypr-user.lua and reloaded").arg(pluginName).arg(optionKey)
        );
    }

    function deleteCustomBind(source: string, lineNumber: int): void {
        const payload = {
            source: source,
            lineNumber: lineNumber
        };
        _run(
            ["delete-custom", JSON.stringify(payload)],
            Tr.tr("Custom shortcut removed"),
            Tr.tr("Removed from %1.lua and reloaded").arg(source)
        );
    }

    function setKeydBind(section: string, lhs: string, rhs: string, oldLhs: string): void {
        const payload = {
            section: section,
            lhs: lhs,
            rhs: rhs,
            oldLhs: oldLhs || lhs
        };
        _run(
            ["set-keyd", JSON.stringify(payload)],
            Tr.tr("Keyd config updated"),
            Tr.tr("Updated [%1] %2 = %3 in dotfiles").arg(section).arg(lhs).arg(rhs)
        );
    }

    function deleteKeydBind(section: string, lhs: string): void {
        const payload = {
            section: section,
            lhs: lhs
        };
        _run(
            ["delete-keyd", JSON.stringify(payload)],
            Tr.tr("Keyd mapping removed"),
            Tr.tr("Removed [%1] %2 from dotfiles").arg(section).arg(lhs)
        );
    }

    function syncKeydToSystem(): void {
        _run(
            ["sync-keyd"],
            Tr.tr("Keyd system service reloaded"),
            Tr.tr("Synced /etc/keyd/default.conf and restarted keyd")
        );
    }

    function isShadowedByKeydMeta(bindStr: string): bool {
        const parts = bindStr.split("+").map(s => s.trim()).filter(Boolean);
        if (parts.length !== 2)
            return false;
        const mod = parts[0].toUpperCase();
        const key = parts[1].toLowerCase();
        if (mod !== "SUPER" && mod !== "MOD4")
            return false;
        if (root.winCtrlMetaKeys.includes(key))
            return false;
        return root.metaInterceptedKeys.includes(key);
    }

    function _run(args: list<string>, toastTitle: string, toastMsg: string): void {
        if (workerProc.running)
            return;
        root.busy = true;
        root.lastError = "";
        root.pendingToastTitle = toastTitle;
        root.pendingToastMsg = toastMsg;
        workerProc.command = ["python3", root.helperPath, ...args];
        workerProc.running = true;
    }

    function _handleResult(rawText: string): void {
        root.busy = false;
        const trimmed = rawText.trim();
        if (!trimmed)
            return;

        try {
            const data = JSON.parse(trimmed);
            if (data.sections)
                root.sections = data.sections;
            if (data.metaInterceptedKeys)
                root.metaInterceptedKeys = data.metaInterceptedKeys;
            if (data.winCtrlMetaKeys)
                root.winCtrlMetaKeys = data.winCtrlMetaKeys;
            if (typeof data.keydInSync === "boolean")
                root.keydInSync = data.keydInSync;
            if (typeof data.totalShortcuts === "number")
                root.totalShortcuts = data.totalShortcuts;
            if (typeof data.totalConflicts === "number")
                root.totalConflicts = data.totalConflicts;
            if (data.paths)
                root.paths = data.paths;

            if (!data.ok) {
                root.lastError = data.error || Tr.tr("Operation failed");
                Toaster.toast(Tr.tr("Shortcut error"), root.lastError, "error", Toast.Error);
            } else if (root.pendingToastTitle) {
                Toaster.toast(root.pendingToastTitle, root.pendingToastMsg, "keyboard", Toast.Success);
            }
        } catch (e) {
            root.lastError = e.toString();
            console.warn("Keybinds service JSON parse error:", e, trimmed);
        }
        root.pendingToastTitle = "";
        root.pendingToastMsg = "";
    }

    Component.onCompleted: refresh()

    InternalIpc.Handler {
        function inspect(sectionId: string, editId: string, filterId: string, query: string): void {
            root.uiActionRequested(sectionId, editId, filterId, query);
        }

        function reload(): void {
            root.refresh();
        }

        target: "keybinds"
    }

    Process {
        id: workerProc

        stdout: StdioCollector {
            onStreamFinished: root._handleResult(text)
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (text.trim())
                    console.warn("keybinds_helper.py stderr:", text.trim());
            }
        }
        onExited: exitCode => {
            if (exitCode !== 0 && root.busy) {
                root.busy = false;
            }
        }
    }
}
