pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.I18n

Singleton {
    id: root

    property bool checking: false
    property bool updating: false
    property bool awaitingAuth: false
    property string activeTarget: ""
    property string activeStage: ""
    property string stageMessage: ""
    property string lastChecked: ""
    property string lastError: ""

    property bool shellRestartRequired: false
    property bool rebootRecommended: false

    property var voidInfo: ({
        ok: true,
        error: "",
        pendingCount: 0,
        totalDownloadBytes: 0,
        totalDownloadHuman: "0 B",
        packages: [],
        repoWarning: "",
        xbpsSelfUpdate: false,
        hasKernelUpdate: false,
        hasHyprlandUpdate: false,
        hyprpmOutdated: false,
        hyprpmPluginCount: 0,
        hyprpmReason: ""
    })

    property var libInfo: ({
        ok: true,
        installed: false,
        error: "",
        currentVersion: "",
        currentRev: "",
        shortCurrentRev: "",
        latestRev: "",
        shortLatestRev: "",
        commitsBehind: 0,
        commits: []
    })

    property var shellInfo: ({
        ok: true,
        error: "",
        currentVersion: "",
        currentRev: "",
        shortCurrentRev: "",
        targetRev: "",
        shortTargetRev: "",
        latestUpstreamRev: "",
        shortLatestUpstreamRev: "",
        commitsBehind: 0,
        gatedCommitsCount: 0,
        gatedReason: "",
        gatedRequiredHyprland: "",
        hyprlandVersion: "",
        modifiedCustomCount: 0,
        addedCustomCount: 0,
        customFileCount: 0,
        mergeClean: true,
        autoMergedFiles: [],
        conflictFiles: [],
        commits: [],
        gatedCommits: []
    })

    property var dotsInfo: ({
        ok: true,
        error: "",
        currentRev: "",
        shortCurrentRev: "",
        latestRev: "",
        shortLatestRev: "",
        branch: "main",
        commitsBehind: 0,
        modifiedFiles: [],
        mergeClean: true,
        autoMergedFiles: [],
        conflictFiles: [],
        commits: []
    })

    property var cliInfo: ({
        ok: true,
        error: "",
        currentVersion: "",
        currentRev: "",
        shortCurrentRev: "",
        targetRev: "",
        shortTargetRev: "",
        latestRev: "",
        shortLatestRev: "",
        commitsBehind: 0,
        gatedCommitsCount: 0,
        gatedReason: "",
        commits: [],
        gatedCommits: []
    })

    property var appsInfo: ({
        ok: true,
        error: "",
        appmanAvailable: false,
        flatpakAvailable: false,
        pendingCount: 0,
        pendingApps: [],
        installedApps: [],
        appmanCount: 0,
        flatpakCount: 0,
        recentUpdatedApps: []
    })

    property var protectionInfo: ({
        symlinksHealthy: true,
        healthyCount: 0,
        totalChecks: 0,
        checks: [],
        backupDir: "",
        recentBackups: []
    })

    property var dotfilesInfo: ({
        ok: true,
        error: "",
        branch: "main",
        currentRev: "",
        shortCurrentRev: "",
        remoteUrl: "",
        remoteDisplay: "GitHub",
        aheadCount: 0,
        behindCount: 0,
        dirtyCount: 0,
        modifiedCount: 0,
        untrackedCount: 0,
        deletedCount: 0,
        changedFiles: [],
        recentCommits: [],
        remoteCommits: [],
        suggestedCommitMsg: "",
        inSync: true
    })

    property list<var> changelog: []
    property list<var> lastConflicts: []
    property list<string> logLines: []

    readonly property bool busy: checking || updating
    readonly property bool dotfilesNeedsSync: !(dotfilesInfo?.inSync ?? true)
    readonly property int voidPendingCount: voidInfo?.pendingCount ?? 0
    readonly property bool hyprpmOutdated: Boolean(voidInfo?.hyprpmOutdated ?? false)
    readonly property int libPendingCount: libInfo?.commitsBehind ?? 0
    readonly property int shellPendingCount: shellInfo?.commitsBehind ?? 0
    readonly property int dotsPendingCount: dotsInfo?.commitsBehind ?? 0
    readonly property int cliPendingCount: cliInfo?.commitsBehind ?? 0
    readonly property int appsPendingCount: appsInfo?.pendingCount ?? 0

    readonly property int componentsWithUpdates:
        (voidPendingCount > 0 || hyprpmOutdated ? 1 : 0) +
        (libPendingCount > 0 ? 1 : 0) +
        (shellPendingCount > 0 ? 1 : 0) +
        (dotsPendingCount > 0 ? 1 : 0) +
        (cliPendingCount > 0 ? 1 : 0) +
        (appsPendingCount > 0 ? 1 : 0)

    readonly property int totalUpdateCount:
        voidPendingCount + (hyprpmOutdated ? 1 : 0) + libPendingCount + shellPendingCount + dotsPendingCount + cliPendingCount + appsPendingCount

    readonly property bool hasPrecheckConflicts:
        !(shellInfo?.mergeClean ?? true) || !(dotsInfo?.mergeClean ?? true)

    readonly property string helperPath: Quickshell.shellPath("utils/scripts/updates_helper.py")

    function ensureInitialCheck(): void {
        if (!lastChecked && !busy)
            checkUpdates();
    }

    function checkUpdates(): void {
        if (checkProc.running || updateProc.running)
            return;
        root.checking = true;
        root.lastError = "";
        checkProc.command = ["python3", root.helperPath, "check"];
        checkProc.running = true;
    }

    function runUpdate(target: string): void {
        if (updateProc.running || checkProc.running)
            return;
        const cleanTarget = target || "all";
        root.updating = true;
        root.awaitingAuth = false;
        root.activeTarget = cleanTarget;
        root.activeStage = "starting";
        root.stageMessage = Tr.tr("Starting %1 update…").arg(cleanTarget);
        root.lastError = "";
        root.lastConflicts = [];
        _appendLog(`=== Starting update (${cleanTarget}) ===`);

        updateProc.command = ["python3", root.helperPath, "update", cleanTarget];
        updateProc.running = true;
    }

    function openInFoot(target: string): void {
        const cleanTarget = target || "all";
        Quickshell.execDetached([
            "foot",
            "--app-id",
            "caelestia-updater",
            "--title",
            "Void & Caelestia Safe Updater",
            "python3",
            root.helperPath,
            "interactive-cli",
            cleanTarget
        ]);
    }

    function syncDotfiles(commitMsg: string): void {
        if (updateProc.running || checkProc.running)
            return;
        root.updating = true;
        root.awaitingAuth = false;
        root.activeTarget = "dotfiles";
        root.activeStage = "syncing";
        root.stageMessage = Tr.tr("Syncing ~/dotfiles with GitHub…");
        root.lastError = "";
        root.lastConflicts = [];
        _appendLog("=== Syncing ~/dotfiles with GitHub ===");

        const cmd = ["python3", root.helperPath, "sync-dotfiles"];
        if (commitMsg && commitMsg.trim().length > 0)
            cmd.push(commitMsg.trim());
        updateProc.command = cmd;
        updateProc.running = true;
    }

    function openSyncInFoot(commitMsg: string): void {
        const cmd = [
            "foot",
            "--app-id",
            "caelestia-updater",
            "--title",
            "Sync ~/dotfiles with GitHub",
            "python3",
            root.helperPath,
            "interactive-cli",
            "sync-dotfiles"
        ];
        if (commitMsg && commitMsg.trim().length > 0)
            cmd.push(commitMsg.trim());
        Quickshell.execDetached(cmd);
    }

    function restartShell(): void {
        root.shellRestartRequired = false;
        Quickshell.execDetached([
            "setsid",
            "sh",
            "-c",
            "caelestia shell restart -d && sleep 1.5 && qs -c caelestia ipc call nexus openUpdates >/dev/null 2>&1"
        ]);
    }

    function restoreBackup(archivePath: string): void {
        if (checkProc.running || updateProc.running || !archivePath)
            return;
        root.updating = true;
        root.activeTarget = "restore";
        root.stageMessage = Tr.tr("Restoring backup snapshot…");
        _appendLog(`Restoring snapshot: ${archivePath}`);
        restoreProc.command = ["python3", root.helperPath, "restore-backup", archivePath];
        restoreProc.running = true;
    }

    function clearLogs(): void {
        root.logLines = [];
    }

    function copyLogs(): void {
        if (root.logLines.length === 0)
            return;
        Quickshell.clipboardText = root.logLines.join("\n");
        Toaster.toast(
            Tr.tr("Update logs copied"),
            Tr.tr("Copied %1 lines to clipboard").arg(root.logLines.length),
            "content_copy",
            Toast.Info
        );
    }

    function _appendLog(line: string): void {
        if (!line)
            return;
        const next = root.logLines.slice(-599);
        next.push(line);
        root.logLines = next;
    }

    function _applyStatePayload(data: var): void {
        if (!data)
            return;
        if (data.checkedAt)
            root.lastChecked = String(data.checkedAt);
        if (data.void)
            root.voidInfo = data.void;
        if (data.lib)
            root.libInfo = data.lib;
        if (data.shell)
            root.shellInfo = data.shell;
        if (data.dots)
            root.dotsInfo = data.dots;
        if (data.cli)
            root.cliInfo = data.cli;
        if (data.apps)
            root.appsInfo = data.apps;
        if (data.dotfiles)
            root.dotfilesInfo = data.dotfiles;
        if (data.protection)
            root.protectionInfo = data.protection;
        if (data.changelog)
            root.changelog = data.changelog;
    }

    function _handleCheckOutput(rawText: string): void {
        root.checking = false;
        const trimmed = rawText.trim();
        if (!trimmed)
            return;

        try {
            const data = JSON.parse(trimmed);
            if (!data.ok) {
                root.lastError = data.error || Tr.tr("Failed to check for updates");
                return;
            }
            root._applyStatePayload(data);
        } catch (e) {
            root.lastError = e.toString();
            console.warn("Updates service check JSON parse error:", e);
        }
    }

    function _handleStreamLine(rawLine: string): void {
        const trimmed = rawLine.trim();
        if (!trimmed)
            return;

        try {
            const evt = JSON.parse(trimmed);
            if (evt.type === "stage") {
                root.activeTarget = evt.component || root.activeTarget;
                root.activeStage = evt.stage || "";
                root.stageMessage = evt.message || "";
                root.awaitingAuth = Boolean(evt.awaitingAuth);
            } else if (evt.type === "log") {
                root._appendLog(String(evt.line || ""));
            } else if (evt.type === "conflict") {
                const nextConflicts = root.lastConflicts.slice();
                nextConflicts.push({
                    component: evt.component || "",
                    files: evt.files || [],
                    message: evt.message || ""
                });
                root.lastConflicts = nextConflicts;
                root._appendLog(`CONFLICT [${evt.component}]: ${(evt.files || []).join(", ")}`);
            } else if (evt.type === "done") {
                root.updating = false;
                root.awaitingAuth = false;
                root.activeStage = "";
                root.stageMessage = "";
                if (evt.needsShellRestart)
                    root.shellRestartRequired = true;
                if (evt.needsReboot)
                    root.rebootRecommended = true;
                if (evt.state)
                    root._applyStatePayload(evt.state);

                if (evt.ok) {
                    const isDotSync = evt.action === "sync-dotfiles";
                    root._appendLog(isDotSync ? "✔ ~/dotfiles synced with GitHub." : "✔ Update completed successfully.");
                    Toaster.toast(
                        isDotSync ? Tr.tr("Dotfiles synced") : Tr.tr("Updates complete"),
                        isDotSync
                            ? Tr.tr("~/dotfiles is now in sync with GitHub")
                            : evt.needsShellRestart
                                ? Tr.tr("Caelestia Shell updated — click Restart Shell to apply")
                                : Tr.tr("All selected components are up to date"),
                        isDotSync ? "cloud_done" : "check_circle",
                        Toast.Info
                    );
                } else {
                    root.lastError = evt.error || Tr.tr("Update finished with errors");
                    root._appendLog(`✘ ${root.lastError}`);
                    Toaster.toast(
                        Tr.tr("Update stopped safely"),
                        root.lastError,
                        "warning",
                        Toast.Warning
                    );
                }
            }
        } catch (e) {
            root._appendLog(trimmed);
        }
    }

    InternalIpc.Handler {
        function reload(): void {
            root.checkUpdates();
        }

        target: "updates"
    }

    Process {
        id: checkProc

        stdout: StdioCollector {
            onStreamFinished: root._handleCheckOutput(text)
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (text.trim())
                    console.warn("updates_helper.py check stderr:", text.trim());
            }
        }
        onExited: exitCode => {
            if (exitCode !== 0 && root.checking) {
                root.checking = false;
                if (!root.lastError)
                    root.lastError = Tr.tr("Update check exited with code %1").arg(exitCode);
            }
        }
    }

    Process {
        id: updateProc

        stdout: SplitParser {
            onRead: line => root._handleStreamLine(line)
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (text.trim())
                    root._appendLog(text.trim());
            }
        }
        onExited: exitCode => {
            if (root.updating) {
                root.updating = false;
                root.awaitingAuth = false;
                if (exitCode !== 0 && !root.lastError)
                    root.lastError = Tr.tr("Updater exited with code %1").arg(exitCode);
            }
        }
    }

    Process {
        id: restoreProc

        stdout: StdioCollector {
            onStreamFinished: {
                root.updating = false;
                root.stageMessage = "";
                try {
                    const res = JSON.parse(text.trim());
                    if (res.ok) {
                        root._appendLog("✔ Backup snapshot restored successfully.");
                        Toaster.toast(
                            Tr.tr("Backup restored"),
                            Tr.tr("Restored previous custom files cleanly"),
                            "restore",
                            Toast.Info
                        );
                        root.checkUpdates();
                    } else {
                        root.lastError = res.error || Tr.tr("Failed to restore backup");
                        Toaster.toast(Tr.tr("Restore failed"), root.lastError, "error", Toast.Error);
                    }
                } catch (e) {
                    root.lastError = e.toString();
                }
            }
        }
        onExited: exitCode => {
            if (exitCode !== 0 && root.updating)
                root.updating = false;
        }
    }
}
