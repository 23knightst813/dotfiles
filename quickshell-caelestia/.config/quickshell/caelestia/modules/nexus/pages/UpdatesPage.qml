pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Scheme
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus.common

PageBase {
    id: root

    property bool protectionExpanded: false
    property bool dotfilesExpanded: false
    property bool voidExpanded: false
    property bool shellExpanded: false
    property bool dotsExpanded: false
    property bool cliExpanded: false
    property bool appsPendingExpanded: false
    property bool appsRecentExpanded: false
    property bool appsManagedExpanded: false
    property bool changelogExpanded: true
    property bool changelogShowAll: false
    property string changelogFilter: "all"
    property string customCommitMsg: ""
    property bool logsExpanded: false

    readonly property list<var> changelogChips: [
        { id: "all", label: Tr.tr("All"), icon: "apps" },
        { id: "shell", label: Tr.tr("Shell"), icon: "widgets" },
        { id: "dots", label: Tr.tr("Dots"), icon: "tune" },
        { id: "cli", label: Tr.tr("CLI"), icon: "terminal" },
        { id: "void", label: Tr.tr("Void xbps"), icon: "deployed_code" },
        { id: "pending", label: Tr.tr("Pending & gated"), icon: "upcoming" },
        { id: "dotfiles", label: Tr.tr("My dotfiles"), icon: "cloud_done" }
    ]

    readonly property list<var> filteredChangelog: {
        const all = Updates.changelog ?? [];
        const f = root.changelogFilter;
        if (f === "all")
            return all;
        if (f === "pending")
            return all.filter(it => it.status === "pending" || it.status === "gated");
        return all.filter(it => it.component === f);
    }

    readonly property list<var> visibleChangelog:
        changelogShowAll ? filteredChangelog : filteredChangelog.slice(0, 12)

    readonly property bool hasActiveBanner:
        Updates.awaitingAuth ||
        Updates.shellRestartRequired ||
        Updates.rebootRecommended ||
        Updates.lastConflicts.length > 0 ||
        Updates.lastError.length > 0

    title: Tr.tr("Updates")

    Component.onCompleted: Updates.ensureInitialCheck()

    // ── Reusable Pill Badge ──────────────────────────────────────────────────
    component StatusPill: StyledRect {
        id: pill

        property string icon: ""
        required property string text
        property color pillColour: Colours.palette.surfaceContainerHighest
        property color textColour: Colours.palette.onSurfaceVariant

        implicitWidth: pillRow.implicitWidth + Tokens.padding.medium * 2
        implicitHeight: pillRow.implicitHeight + Tokens.padding.extraSmall * 2
        radius: Tokens.rounding.full
        color: pillColour

        RowLayout {
            id: pillRow

            anchors.centerIn: parent
            spacing: Tokens.spacing.extraSmall

            MaterialIcon {
                visible: pill.icon.length > 0
                text: pill.icon
                fill: 1
                color: pill.textColour
                fontStyle: Tokens.font.icon.small
            }

            StyledText {
                text: pill.text
                color: pill.textColour
                font: Tokens.font.label.small
            }
        }
    }

    // ── Reusable Commit Row ──────────────────────────────────────────────────
    component CommitRow: ConnectedRect {
        id: commitCard

        required property string shortHash
        required property string subject
        property string relTime: ""
        property bool gated: false

        Layout.fillWidth: true
        implicitHeight: commitLayout.implicitHeight + Tokens.padding.medium * 2
        color: Colours.tPalette.surfaceContainerLow

        RowLayout {
            id: commitLayout

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Tokens.padding.largeIncreased
            anchors.rightMargin: Tokens.padding.largeIncreased
            spacing: Tokens.spacing.medium

            MaterialIcon {
                text: commitCard.gated ? "lock_clock" : "commit"
                color: commitCard.gated ? Colours.palette.outline : Colours.palette.primary
                fontStyle: Tokens.font.icon.small
            }

            StyledRect {
                implicitWidth: shaText.implicitWidth + Tokens.padding.small * 2
                implicitHeight: shaText.implicitHeight + 4
                radius: Tokens.rounding.extraSmall
                color: Colours.palette.surfaceContainerHighest

                StyledText {
                    id: shaText

                    anchors.centerIn: parent
                    text: commitCard.shortHash
                    font: Tokens.font.mono.small
                    color: Colours.palette.onSurfaceVariant
                }
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: commitCard.subject
                font: Tokens.font.body.small
                color: commitCard.gated ? Colours.palette.onSurfaceVariant : Colours.palette.onSurface
                elide: Text.ElideRight
            }

            StyledText {
                visible: commitCard.relTime.length > 0
                text: commitCard.relTime
                font: Tokens.font.label.small
                color: Colours.palette.outline
            }
        }
    }

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.extraSmall / 2

        Connections {
            function onUpdatingChanged(): void {
                if (Updates.updating)
                    root.logsExpanded = true;
            }

            target: Updates
        }

        // ── Hero Status & Primary Controls Card ──────────────────────────────
        ConnectedRect {
            Layout.fillWidth: true
            first: true
            last: !root.hasActiveBanner
            implicitHeight: heroLayout.implicitHeight + Tokens.padding.largeIncreased * 2

            ColumnLayout {
                id: heroLayout

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.medium

                    StyledRect {
                        implicitWidth: 52
                        implicitHeight: 52
                        radius: Tokens.rounding.full
                        color: {
                            if (Updates.awaitingAuth)
                                return Colours.palette.tertiaryContainer;
                            if (Updates.hasPrecheckConflicts || Updates.lastError.length > 0)
                                return Colours.palette.errorContainer;
                            if (Updates.busy || Updates.componentsWithUpdates > 0)
                                return Colours.palette.primaryContainer;
                            return Colours.palette.secondaryContainer;
                        }

                        CircularIndicator {
                            anchors.centerIn: parent
                            implicitSize: 28
                            running: Updates.busy && !Updates.awaitingAuth
                            visible: running
                            fgColour: Colours.palette.onPrimaryContainer
                            bgColour: "transparent"
                        }

                        MaterialIcon {
                            anchors.centerIn: parent
                            visible: !Updates.busy || Updates.awaitingAuth
                            fill: 1
                            fontStyle: Tokens.font.icon.large
                            text: {
                                if (Updates.awaitingAuth)
                                    return "fingerprint";
                                if (Updates.hasPrecheckConflicts || Updates.lastError.length > 0)
                                    return "gpp_maybe";
                                if (Updates.componentsWithUpdates > 0)
                                    return "system_update_alt";
                                return "check_circle";
                            }
                            color: {
                                if (Updates.awaitingAuth)
                                    return Colours.palette.onTertiaryContainer;
                                if (Updates.hasPrecheckConflicts || Updates.lastError.length > 0)
                                    return Colours.palette.onErrorContainer;
                                if (Updates.componentsWithUpdates > 0)
                                    return Colours.palette.onPrimaryContainer;
                                return Colours.palette.onSecondaryContainer;
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 2

                        StyledText {
                            Layout.fillWidth: true
                            font: Tokens.font.title.medium
                            elide: Text.ElideRight
                            text: {
                                if (Updates.awaitingAuth)
                                    return Tr.tr("Touch fingerprint sensor to authorize…");
                                if (Updates.updating)
                                    return Updates.stageMessage || Tr.tr("Installing updates…");
                                if (Updates.checking)
                                    return Tr.tr("Checking Void & Caelestia repositories…");
                                if (Updates.componentsWithUpdates > 0)
                                    return Tr.tr("%1 component(s) have updates ready").arg(Updates.componentsWithUpdates);
                                if (!Updates.lastChecked)
                                    return Tr.tr("Ready to check for updates");
                                return Tr.tr("Void Linux & Caelestia are up to date");
                            }
                        }

                        StyledText {
                            Layout.fillWidth: true
                            font: Tokens.font.body.small
                            color: Colours.palette.onSurfaceVariant
                            elide: Text.ElideRight
                            text: {
                                if (Updates.updating)
                                    return Tr.tr("Target: %1 · Custom ~/dotfiles configs protected").arg(Updates.activeTarget.toUpperCase());
                                if (Updates.lastChecked)
                                    return Tr.tr("Last checked at %1 · 3-way merge & symlink protection active").arg(Updates.lastChecked);
                                return Tr.tr("Checks Void xbps, Caelestia Shell, Dots, and CLI safely");
                            }
                        }
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    IconTextButton {
                        type: TextButton.Filled
                        isRound: true
                        icon: "system_update_alt"
                        text: Updates.componentsWithUpdates > 0
                            ? Tr.tr("Update all (%1)").arg(Updates.componentsWithUpdates)
                            : Tr.tr("Update all")
                        disabled: Updates.busy || Updates.componentsWithUpdates === 0 || Updates.hasPrecheckConflicts
                        onClicked: Updates.runUpdate("all")
                    }

                    IconTextButton {
                        type: Updates.dotfilesNeedsSync ? TextButton.Filled : TextButton.Tonal
                        isRound: true
                        icon: Updates.dotfilesNeedsSync ? "cloud_upload" : "cloud_done"
                        text: (Updates.dotfilesInfo?.dirtyCount ?? 0) > 0
                            ? Tr.tr("Sync dotfiles (%1)").arg(Updates.dotfilesInfo.dirtyCount)
                            : Tr.tr("Sync dotfiles")
                        disabled: Updates.busy || !Updates.dotfilesNeedsSync
                        onClicked: Updates.syncDotfiles(root.customCommitMsg)
                    }

                    IconTextButton {
                        type: TextButton.Tonal
                        isRound: true
                        icon: "refresh"
                        text: Tr.tr("Check for updates")
                        disabled: Updates.busy
                        onClicked: Updates.checkUpdates()
                    }

                    IconTextButton {
                        type: TextButton.Tonal
                        isRound: true
                        icon: "terminal"
                        text: Tr.tr("Open in foot")
                        onClicked: Updates.openInFoot("all")
                    }
                }
            }
        }

        // ── Fingerprint Authorization Banner ─────────────────────────────────
        ConnectedRect {
            visible: Updates.awaitingAuth
            Layout.fillWidth: true
            first: false
            last: !Updates.shellRestartRequired && !Updates.rebootRecommended && Updates.lastConflicts.length === 0 && Updates.lastError.length === 0
            color: Colours.palette.tertiaryContainer
            implicitHeight: authRow.implicitHeight + Tokens.padding.medium * 2

            RowLayout {
                id: authRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "fingerprint"
                    fill: 1
                    color: Colours.palette.onTertiaryContainer
                    fontStyle: Tokens.font.icon.medium
                }

                StyledText {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font: Tokens.font.body.small
                    color: Colours.palette.onTertiaryContainer
                    text: Tr.tr("Waiting for PAM fingerprint approval (sudo). Need to type a password instead? Click 'Open in foot'.")
                }
            }
        }

        // ── Shell Restart Required Banner ────────────────────────────────────
        ConnectedRect {
            visible: Updates.shellRestartRequired
            Layout.fillWidth: true
            first: false
            last: !Updates.rebootRecommended && Updates.lastConflicts.length === 0 && Updates.lastError.length === 0
            color: Colours.palette.primaryContainer
            implicitHeight: restartRow.implicitHeight + Tokens.padding.medium * 2

            RowLayout {
                id: restartRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "restart_alt"
                    fill: 1
                    color: Colours.palette.onPrimaryContainer
                    fontStyle: Tokens.font.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.body.medium
                        color: Colours.palette.onPrimaryContainer
                        text: Tr.tr("Caelestia Shell restart required")
                    }

                    StyledText {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font: Tokens.font.label.small
                        color: Colours.palette.onPrimaryContainer
                        text: Tr.tr("New C++ QML plugins and merged QML files are installed and ready to load.")
                    }
                }

                IconTextButton {
                    type: TextButton.Filled
                    isRound: true
                    icon: "refresh"
                    text: Tr.tr("Restart shell now")
                    onClicked: Updates.restartShell()
                }
            }
        }

        // ── Reboot Recommended Banner ────────────────────────────────────────
        ConnectedRect {
            visible: Updates.rebootRecommended
            Layout.fillWidth: true
            first: false
            last: Updates.lastConflicts.length === 0 && Updates.lastError.length === 0
            color: Colours.palette.secondaryContainer
            implicitHeight: rebootRow.implicitHeight + Tokens.padding.medium * 2

            RowLayout {
                id: rebootRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "power_settings_new"
                    color: Colours.palette.onSecondaryContainer
                    fontStyle: Tokens.font.icon.medium
                }

                StyledText {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font: Tokens.font.body.small
                    color: Colours.palette.onSecondaryContainer
                    text: Tr.tr("Kernel package updated — reboot when convenient to run the new kernel.")
                }
            }
        }

        // ── Conflict / Error Protection Banner ───────────────────────────────
        ConnectedRect {
            visible: Updates.lastConflicts.length > 0 || Updates.lastError.length > 0
            Layout.fillWidth: true
            first: false
            last: true
            color: Colours.palette.errorContainer
            implicitHeight: errCol.implicitHeight + Tokens.padding.medium * 2

            ColumnLayout {
                id: errCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.extraSmall

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.medium

                    MaterialIcon {
                        text: "shield_locked"
                        fill: 1
                        color: Colours.palette.onErrorContainer
                        fontStyle: Tokens.font.icon.medium
                    }

                    StyledText {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font: Tokens.font.body.medium
                        color: Colours.palette.onErrorContainer
                        text: Updates.lastConflicts.length > 0
                            ? Tr.tr("Update stopped safely to protect your custom files")
                            : Updates.lastError
                    }

                    IconButton {
                        type: IconButton.Text
                        isRound: true
                        icon: "close"
                        inactiveOnColour: Colours.palette.onErrorContainer
                        onClicked: {
                            Updates.lastError = "";
                            Updates.lastConflicts = [];
                        }
                    }
                }

                Repeater {
                    model: Updates.lastConflicts

                    delegate: StyledText {
                        required property var modelData

                        Layout.fillWidth: true
                        Layout.leftMargin: Tokens.padding.extraLarge
                        wrapMode: Text.WordWrap
                        font: Tokens.font.mono.small
                        color: Colours.palette.onErrorContainer
                        text: `[${modelData.component}] ${(modelData.files || []).join(", ")}`
                    }
                }
            }
        }

        // ── Custom-Config Protection Audit Section ───────────────────────────
        SectionHeader {
            text: Tr.tr("Config protection")
        }

        ConnectedRect {
            id: protHeader

            readonly property bool allSafe: (Updates.protectionInfo?.symlinksHealthy ?? true) && !Updates.hasPrecheckConflicts
            readonly property var checksList: Updates.protectionInfo?.checks ?? []
            readonly property var backupsList: Updates.protectionInfo?.recentBackups ?? []

            Layout.fillWidth: true
            first: true
            last: !root.protectionExpanded
            implicitHeight: protRow.implicitHeight + Tokens.padding.large * 2
            color: root.protectionExpanded
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                topLeftRadius: protHeader.topLeftRadius
                topRightRadius: protHeader.topRightRadius
                bottomLeftRadius: protHeader.bottomLeftRadius
                bottomRightRadius: protHeader.bottomRightRadius
                onClicked: root.protectionExpanded = !root.protectionExpanded
            }

            RowLayout {
                id: protRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Tokens.rounding.full
                    color: protHeader.allSafe
                        ? Colours.palette.secondaryContainer
                        : Colours.palette.errorContainer

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: protHeader.allSafe ? "verified_user" : "gpp_maybe"
                        fill: 1
                        color: protHeader.allSafe
                            ? Colours.palette.onSecondaryContainer
                            : Colours.palette.onErrorContainer
                        fontStyle: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                        text: Tr.tr("Stowed ~/dotfiles symlinks & custom QML/Lua overrides")
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        elide: Text.ElideRight
                        text: Tr.tr("%1/%2 symlinks intact · %3 custom Shell files · %4 snapshots")
                            .arg(Updates.protectionInfo?.healthyCount ?? 0)
                            .arg(Updates.protectionInfo?.totalChecks ?? 0)
                            .arg(Updates.shellInfo?.customFileCount ?? 0)
                            .arg(protHeader.backupsList.length)
                    }
                }

                StatusPill {
                    icon: protHeader.allSafe ? "shield" : "warning"
                    text: protHeader.allSafe ? Tr.tr("Protected") : Tr.tr("Check needed")
                    pillColour: protHeader.allSafe
                        ? Colours.palette.secondaryContainer
                        : Colours.palette.errorContainer
                    textColour: protHeader.allSafe
                        ? Colours.palette.onSecondaryContainer
                        : Colours.palette.onErrorContainer
                }

                MaterialIcon {
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.protectionExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.protectionExpanded
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            Repeater {
                model: Updates.protectionInfo?.checks ?? []

                delegate: ConnectedRect {
                    id: chkItem

                    required property var modelData
                    required property int index

                    readonly property int totalChk: (Updates.protectionInfo?.checks ?? []).length
                    readonly property int totalBkp: (Updates.protectionInfo?.recentBackups ?? []).length

                    Layout.fillWidth: true
                    first: false
                    last: totalBkp === 0 && index === totalChk - 1
                    implicitHeight: chkLayout.implicitHeight + Tokens.padding.small * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: chkLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        MaterialIcon {
                            text: chkItem.modelData.ok ? "check_circle" : "error"
                            fill: 1
                            color: chkItem.modelData.ok ? Colours.palette.primary : Colours.palette.error
                            fontStyle: Tokens.font.icon.small
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                text: chkItem.modelData.label
                                font: Tokens.font.body.small
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: `${chkItem.modelData.path} → ${chkItem.modelData.target}`
                                font: Tokens.font.mono.small
                                color: Colours.palette.outline
                                elide: Text.ElideMiddle
                            }
                        }
                    }
                }
            }

            Repeater {
                model: Updates.protectionInfo?.recentBackups ?? []

                delegate: ConnectedRect {
                    id: bkpItem

                    required property var modelData
                    required property int index

                    readonly property int totalBkp: (Updates.protectionInfo?.recentBackups ?? []).length

                    Layout.fillWidth: true
                    first: false
                    last: index === totalBkp - 1
                    implicitHeight: bkpLayout.implicitHeight + Tokens.padding.small * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: bkpLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        MaterialIcon {
                            text: "inventory_2"
                            color: Colours.palette.tertiary
                            fontStyle: Tokens.font.icon.small
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                text: bkpItem.modelData.name
                                font: Tokens.font.mono.small
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: Tr.tr("Snapshot %1 · %2").arg(bkpItem.modelData.time).arg(bkpItem.modelData.size)
                                font: Tokens.font.label.small
                                color: Colours.palette.outline
                            }
                        }

                        IconTextButton {
                            type: TextButton.Tonal
                            isRound: true
                            icon: "restore"
                            text: Tr.tr("Restore")
                            disabled: Updates.busy
                            onClicked: Updates.restoreBackup(bkpItem.modelData.path)
                        }
                    }
                }
            }
        }

        // ── My Dotfiles (GitHub Sync) Section ────────────────────────────────
        SectionHeader {
            text: Tr.tr("My dotfiles (GitHub)")
        }

        ConnectedRect {
            id: dotfilesCard

            readonly property int dirtyCnt: Updates.dotfilesInfo?.dirtyCount ?? 0
            readonly property int aheadCnt: Updates.dotfilesInfo?.aheadCount ?? 0
            readonly property int behindCnt: Updates.dotfilesInfo?.behindCount ?? 0
            readonly property bool inSync: Updates.dotfilesInfo?.inSync ?? true
            readonly property var changedList: Updates.dotfilesInfo?.changedFiles ?? []
            readonly property var remoteList: Updates.dotfilesInfo?.remoteCommits ?? []
            readonly property bool hasDetails: dirtyCnt > 0 || behindCnt > 0 || aheadCnt > 0

            Layout.fillWidth: true
            first: true
            last: !(root.dotfilesExpanded && hasDetails)
            implicitHeight: dotfilesHeader.implicitHeight + Tokens.padding.large * 2
            color: root.dotfilesExpanded && hasDetails
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                disabled: !dotfilesCard.hasDetails
                topLeftRadius: dotfilesCard.topLeftRadius
                topRightRadius: dotfilesCard.topRightRadius
                bottomLeftRadius: dotfilesCard.bottomLeftRadius
                bottomRightRadius: dotfilesCard.bottomRightRadius
                onClicked: root.dotfilesExpanded = !root.dotfilesExpanded
            }

            RowLayout {
                id: dotfilesHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Tokens.rounding.full
                    color: dotfilesCard.inSync
                        ? Colours.palette.secondaryContainer
                        : Colours.palette.primaryContainer

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: dotfilesCard.inSync ? "cloud_done" : "cloud_sync"
                        fill: 1
                        color: dotfilesCard.inSync
                            ? Colours.palette.onSecondaryContainer
                            : Colours.palette.onPrimaryContainer
                        fontStyle: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("~/dotfiles → %1").arg(Updates.dotfilesInfo?.remoteDisplay || "GitHub")
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        elide: Text.ElideRight
                        text: Tr.tr("%1 @ %2 · Commits local edits, rebases cleanly & pushes to GitHub")
                            .arg(Updates.dotfilesInfo?.branch || "main")
                            .arg(Updates.dotfilesInfo?.shortCurrentRev || "…")
                    }
                }

                StatusPill {
                    visible: dotfilesCard.dirtyCnt > 0
                    icon: "edit_note"
                    text: Tr.tr("%1 uncommitted").arg(dotfilesCard.dirtyCnt)
                    pillColour: Colours.palette.tertiaryContainer
                    textColour: Colours.palette.onTertiaryContainer
                }

                StatusPill {
                    visible: dotfilesCard.behindCnt > 0
                    icon: "cloud_download"
                    text: Tr.tr("↓ %1 on GitHub").arg(dotfilesCard.behindCnt)
                    pillColour: Colours.palette.secondaryContainer
                    textColour: Colours.palette.onSecondaryContainer
                }

                StatusPill {
                    visible: dotfilesCard.aheadCnt > 0
                    icon: "cloud_upload"
                    text: Tr.tr("↑ %1 unpushed").arg(dotfilesCard.aheadCnt)
                    pillColour: Colours.palette.primaryContainer
                    textColour: Colours.palette.onPrimaryContainer
                }

                StatusPill {
                    visible: dotfilesCard.inSync
                    icon: "check"
                    text: Tr.tr("Synced")
                    pillColour: Colours.palette.secondaryContainer
                    textColour: Colours.palette.onSecondaryContainer
                }

                IconTextButton {
                    type: dotfilesCard.inSync ? TextButton.Tonal : TextButton.Filled
                    isRound: true
                    icon: "cloud_upload"
                    text: Tr.tr("Sync with GitHub")
                    disabled: Updates.busy || dotfilesCard.inSync
                    onClicked: Updates.syncDotfiles(root.customCommitMsg)
                }

                IconButton {
                    type: IconButton.Tonal
                    isRound: true
                    icon: "terminal"
                    onClicked: Updates.openSyncInFoot(root.customCommitMsg)
                }

                MaterialIcon {
                    visible: dotfilesCard.hasDetails
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.dotfilesExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.dotfilesExpanded && dotfilesCard.hasDetails
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            // Custom Commit Message Input Row
            ConnectedRect {
                visible: dotfilesCard.dirtyCnt > 0
                Layout.fillWidth: true
                first: false
                last: dotfilesCard.remoteList.length === 0 && dotfilesCard.changedList.length === 0
                implicitHeight: msgRow.implicitHeight + Tokens.padding.medium * 2
                color: Colours.tPalette.surfaceContainerHigh

                RowLayout {
                    id: msgRow

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.padding.largeIncreased
                    anchors.rightMargin: Tokens.padding.largeIncreased
                    spacing: Tokens.spacing.medium

                    MaterialIcon {
                        text: "edit"
                        color: Colours.palette.primary
                        fontStyle: Tokens.font.icon.small
                    }

                    StyledTextField {
                        id: commitField

                        Layout.fillWidth: true
                        verticalPadding: Tokens.padding.small
                        placeholderText: Updates.dotfilesInfo?.suggestedCommitMsg || "sync: update dotfiles"
                        text: root.customCommitMsg
                        onTextChanged: root.customCommitMsg = text
                    }

                    IconTextButton {
                        type: TextButton.Filled
                        isRound: true
                        icon: "send"
                        text: Tr.tr("Commit & push")
                        disabled: Updates.busy
                        onClicked: {
                            Updates.syncDotfiles(root.customCommitMsg);
                            root.customCommitMsg = "";
                        }
                    }
                }
            }

            // Remote commits waiting on GitHub
            Repeater {
                model: dotfilesCard.remoteList

                delegate: CommitRow {
                    required property var modelData
                    required property int index

                    last: dotfilesCard.changedList.length === 0 && index === dotfilesCard.remoteList.length - 1
                    shortHash: modelData.shortHash
                    subject: `↓ GitHub: ${modelData.subject}`
                    relTime: modelData.relTime || ""
                }
            }

            // Uncommitted local files preview (capped at 25 rows)
            Repeater {
                model: dotfilesCard.changedList.slice(0, 25)

                delegate: ConnectedRect {
                    id: dfFileRow

                    required property var modelData
                    required property int index

                    readonly property int shownLen: Math.min(25, dotfilesCard.changedList.length)
                    readonly property bool hasMore: dotfilesCard.changedList.length > 25

                    Layout.fillWidth: true
                    first: false
                    last: !hasMore && index === shownLen - 1
                    implicitHeight: dfFileLayout.implicitHeight + Tokens.padding.extraSmall * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: dfFileLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        StatusPill {
                            text: dfFileRow.modelData.status
                            pillColour: dfFileRow.modelData.status === "A"
                                ? Colours.palette.primaryContainer
                                : dfFileRow.modelData.status === "D"
                                    ? Colours.palette.errorContainer
                                    : Colours.palette.secondaryContainer
                            textColour: dfFileRow.modelData.status === "A"
                                ? Colours.palette.onPrimaryContainer
                                : dfFileRow.modelData.status === "D"
                                    ? Colours.palette.onErrorContainer
                                    : Colours.palette.onSecondaryContainer
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: dfFileRow.modelData.path
                            font: Tokens.font.mono.small
                            elide: Text.ElideMiddle
                        }
                    }
                }
            }

            ConnectedRect {
                visible: dotfilesCard.changedList.length > 25
                Layout.fillWidth: true
                first: false
                last: true
                implicitHeight: moreFilesText.implicitHeight + Tokens.padding.small * 2
                color: Colours.tPalette.surfaceContainerLow

                StyledText {
                    id: moreFilesText

                    anchors.centerIn: parent
                    font: Tokens.font.label.small
                    color: Colours.palette.outline
                    text: Tr.tr("+ %1 more changed file(s) in ~/dotfiles").arg(dotfilesCard.changedList.length - 25)
                }
            }
        }

        // ── Update Components ────────────────────────────────────────────────
        SectionHeader {
            text: Tr.tr("Components")
        }

        // 1. Void Linux System Packages (xbps)
        ConnectedRect {
            id: voidCard

            readonly property var pkgs: Updates.voidInfo?.packages ?? []
            readonly property string warnText: Updates.voidInfo?.repoWarning ?? ""
            readonly property bool hasDetails: pkgs.length > 0 || warnText.length > 0

            Layout.fillWidth: true
            first: true
            last: false
            implicitHeight: voidHeader.implicitHeight + Tokens.padding.large * 2
            color: root.voidExpanded && hasDetails
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                disabled: !voidCard.hasDetails
                topLeftRadius: voidCard.topLeftRadius
                topRightRadius: voidCard.topRightRadius
                bottomLeftRadius: voidCard.bottomLeftRadius
                bottomRightRadius: voidCard.bottomRightRadius
                onClicked: root.voidExpanded = !root.voidExpanded
            }

            RowLayout {
                id: voidHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Tokens.rounding.full
                    color: Updates.voidPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: "deployed_code"
                        fill: Updates.voidPendingCount > 0 ? 1 : 0
                        color: Updates.voidPendingCount > 0
                            ? Colours.palette.onPrimaryContainer
                            : Colours.palette.onSurfaceVariant
                        fontStyle: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Void Linux packages (xbps)")
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        elide: Text.ElideRight
                        text: Updates.voidPendingCount > 0
                            ? Tr.tr("%1 package(s) ready · %2 download · preserves /etc configs")
                                .arg(Updates.voidPendingCount)
                                .arg(Updates.voidInfo?.totalDownloadHuman ?? "0 B")
                            : Tr.tr("All xbps system packages are up to date")
                    }
                }

                StatusPill {
                    visible: Updates.hyprpmOutdated
                    icon: "warning"
                    text: Tr.tr("hyprpm headers outdated")
                    pillColour: Colours.palette.errorContainer
                    textColour: Colours.palette.onErrorContainer
                }

                StatusPill {
                    text: Updates.voidPendingCount > 0
                        ? Tr.tr("%1 pending").arg(Updates.voidPendingCount)
                        : Tr.tr("Up to date")
                    pillColour: Updates.voidPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest
                    textColour: Updates.voidPendingCount > 0
                        ? Colours.palette.onPrimaryContainer
                        : Colours.palette.onSurfaceVariant
                }

                IconTextButton {
                    visible: Updates.voidPendingCount > 0 || Updates.hyprpmOutdated
                    type: TextButton.Filled
                    isRound: true
                    icon: "download"
                    text: Tr.tr("Update")
                    disabled: Updates.busy
                    onClicked: Updates.runUpdate("void")
                }

                IconButton {
                    type: IconButton.Tonal
                    isRound: true
                    icon: "terminal"
                    onClicked: Updates.openInFoot("void")
                }

                MaterialIcon {
                    visible: voidCard.hasDetails
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.voidExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.voidExpanded && ((Updates.voidInfo?.packages ?? []).length > 0 || (Updates.voidInfo?.repoWarning ?? "").length > 0)
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            ConnectedRect {
                visible: (Updates.voidInfo?.repoWarning ?? "").length > 0
                Layout.fillWidth: true
                implicitHeight: repoWarnRow.implicitHeight + Tokens.padding.small * 2
                color: Colours.palette.tertiaryContainer

                RowLayout {
                    id: repoWarnRow

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.padding.largeIncreased
                    anchors.rightMargin: Tokens.padding.largeIncreased
                    spacing: Tokens.spacing.small

                    MaterialIcon {
                        text: "info"
                        color: Colours.palette.onTertiaryContainer
                        fontStyle: Tokens.font.icon.small
                    }

                    StyledText {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font: Tokens.font.label.small
                        color: Colours.palette.onTertiaryContainer
                        text: Updates.voidInfo?.repoWarning ?? ""
                    }
                }
            }

            Repeater {
                model: Updates.voidInfo?.packages ?? []

                delegate: ConnectedRect {
                    id: pkgRow

                    required property var modelData

                    Layout.fillWidth: true
                    implicitHeight: pkgRowLayout.implicitHeight + Tokens.padding.small * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: pkgRowLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        StyledText {
                            Layout.fillWidth: true
                            text: pkgRow.modelData.name
                            font: Tokens.font.body.small
                            elide: Text.ElideRight
                        }

                        StyledText {
                            font: Tokens.font.mono.small
                            color: Colours.palette.onSurfaceVariant
                            text: pkgRow.modelData.oldVersion
                                ? `${pkgRow.modelData.oldVersion} → ${pkgRow.modelData.newVersion}`
                                : pkgRow.modelData.newVersion
                        }

                        StatusPill {
                            text: pkgRow.modelData.downloadHuman
                        }
                    }
                }
            }
        }

        // 2. Caelestia Shell (Quickshell UI + C++ Plugin)
        ConnectedRect {
            id: shellCard

            readonly property var compatCommits: Updates.shellInfo?.commits ?? []
            readonly property var gatedCommits: Updates.shellInfo?.gatedCommits ?? []
            readonly property int gatedCnt: Updates.shellInfo?.gatedCommitsCount ?? 0
            readonly property bool mergeClean: Updates.shellInfo?.mergeClean ?? true
            readonly property bool hasDetails: compatCommits.length > 0 || gatedCommits.length > 0 || !mergeClean

            Layout.fillWidth: true
            first: false
            last: false
            implicitHeight: shellHeader.implicitHeight + Tokens.padding.large * 2
            color: root.shellExpanded && hasDetails
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                disabled: !shellCard.hasDetails
                topLeftRadius: shellCard.topLeftRadius
                topRightRadius: shellCard.topRightRadius
                bottomLeftRadius: shellCard.bottomLeftRadius
                bottomRightRadius: shellCard.bottomRightRadius
                onClicked: root.shellExpanded = !root.shellExpanded
            }

            RowLayout {
                id: shellHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Tokens.rounding.full
                    color: Updates.shellPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: "widgets"
                        fill: Updates.shellPendingCount > 0 ? 1 : 0
                        color: Updates.shellPendingCount > 0
                            ? Colours.palette.onPrimaryContainer
                            : Colours.palette.onSurfaceVariant
                        fontStyle: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Caelestia Shell (C++ plugin & ~/dotfiles QML)")
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        elide: Text.ElideRight
                        text: Tr.tr("v%1 @ %2 · Hyprland %3 · %4 custom files protected")
                            .arg(Updates.shellInfo?.currentVersion || "…")
                            .arg(Updates.shellInfo?.shortCurrentRev || "…")
                            .arg(Updates.shellInfo?.hyprlandVersion || "…")
                            .arg(Updates.shellInfo?.customFileCount ?? 0)
                    }
                }

                StatusPill {
                    visible: !shellCard.mergeClean
                    icon: "warning"
                    text: Tr.tr("Merge conflict")
                    pillColour: Colours.palette.errorContainer
                    textColour: Colours.palette.onErrorContainer
                }

                StatusPill {
                    visible: shellCard.gatedCnt > 0
                    icon: "lock_clock"
                    text: Tr.tr("%1 gated (Hyprland %2)")
                        .arg(shellCard.gatedCnt)
                        .arg(Updates.shellInfo?.gatedRequiredHyprland || "newer")
                    pillColour: Colours.palette.tertiaryContainer
                    textColour: Colours.palette.onTertiaryContainer
                }

                StatusPill {
                    text: Updates.shellPendingCount > 0
                        ? Tr.tr("%1 new").arg(Updates.shellPendingCount)
                        : Tr.tr("Up to date")
                    pillColour: Updates.shellPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest
                    textColour: Updates.shellPendingCount > 0
                        ? Colours.palette.onPrimaryContainer
                        : Colours.palette.onSurfaceVariant
                }

                IconTextButton {
                    visible: Updates.shellPendingCount > 0
                    type: TextButton.Filled
                    isRound: true
                    icon: "build"
                    text: Tr.tr("Update")
                    disabled: Updates.busy || !shellCard.mergeClean
                    onClicked: Updates.runUpdate("shell")
                }

                IconButton {
                    type: IconButton.Tonal
                    isRound: true
                    icon: "terminal"
                    onClicked: Updates.openInFoot("shell")
                }

                MaterialIcon {
                    visible: shellCard.hasDetails
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.shellExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.shellExpanded && shellCard.hasDetails
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            Repeater {
                model: Updates.shellInfo?.commits ?? []

                delegate: CommitRow {
                    required property var modelData

                    shortHash: modelData.shortHash
                    subject: modelData.subject
                    relTime: modelData.relTime || ""
                    gated: false
                }
            }

            ConnectedRect {
                visible: (Updates.shellInfo?.gatedCommitsCount ?? 0) > 0
                Layout.fillWidth: true
                implicitHeight: gateNotice.implicitHeight + Tokens.padding.medium * 2
                color: Colours.tPalette.surfaceContainerHigh

                RowLayout {
                    id: gateNotice

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.padding.largeIncreased
                    anchors.rightMargin: Tokens.padding.largeIncreased
                    spacing: Tokens.spacing.small

                    MaterialIcon {
                        text: "verified"
                        color: Colours.palette.tertiary
                        fontStyle: Tokens.font.icon.small
                    }

                    StyledText {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        text: Tr.tr("Compatibility gate: %1. These commits unlock automatically once Void updates Hyprland:")
                            .arg(Updates.shellInfo?.gatedReason ?? "")
                    }
                }
            }

            Repeater {
                model: Updates.shellInfo?.gatedCommits ?? []

                delegate: CommitRow {
                    required property var modelData

                    shortHash: modelData.shortHash
                    subject: modelData.subject
                    relTime: modelData.relTime || ""
                    gated: true
                }
            }
        }

        // 3. Caelestia Dots (~/.local/share/caelestia)
        ConnectedRect {
            id: dotsCard

            readonly property var commitsList: Updates.dotsInfo?.commits ?? []
            readonly property var modFiles: Updates.dotsInfo?.modifiedFiles ?? []
            readonly property bool mergeClean: Updates.dotsInfo?.mergeClean ?? true
            readonly property bool hasDetails: commitsList.length > 0 || modFiles.length > 0 || !mergeClean

            Layout.fillWidth: true
            first: false
            last: false
            implicitHeight: dotsHeader.implicitHeight + Tokens.padding.large * 2
            color: root.dotsExpanded && hasDetails
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                disabled: !dotsCard.hasDetails
                topLeftRadius: dotsCard.topLeftRadius
                topRightRadius: dotsCard.topRightRadius
                bottomLeftRadius: dotsCard.bottomLeftRadius
                bottomRightRadius: dotsCard.bottomRightRadius
                onClicked: root.dotsExpanded = !root.dotsExpanded
            }

            RowLayout {
                id: dotsHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Tokens.rounding.full
                    color: Updates.dotsPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: "tune"
                        fill: Updates.dotsPendingCount > 0 ? 1 : 0
                        color: Updates.dotsPendingCount > 0
                            ? Colours.palette.onPrimaryContainer
                            : Colours.palette.onSurfaceVariant
                        fontStyle: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Caelestia Dots (~/.local/share/caelestia)")
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        elide: Text.ElideRight
                        text: Tr.tr("%1 @ %2 · Bypasses caelestia install to protect ~/.config")
                            .arg(Updates.dotsInfo?.branch || "main")
                            .arg(Updates.dotsInfo?.shortCurrentRev || "…")
                    }
                }

                StatusPill {
                    visible: dotsCard.modFiles.length > 0
                    icon: "edit_note"
                    text: Tr.tr("%1 local edit(s) safe").arg(dotsCard.modFiles.length)
                    pillColour: Colours.palette.secondaryContainer
                    textColour: Colours.palette.onSecondaryContainer
                }

                StatusPill {
                    text: Updates.dotsPendingCount > 0
                        ? Tr.tr("%1 new").arg(Updates.dotsPendingCount)
                        : Tr.tr("Up to date")
                    pillColour: Updates.dotsPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest
                    textColour: Updates.dotsPendingCount > 0
                        ? Colours.palette.onPrimaryContainer
                        : Colours.palette.onSurfaceVariant
                }

                IconTextButton {
                    visible: Updates.dotsPendingCount > 0
                    type: TextButton.Filled
                    isRound: true
                    icon: "download"
                    text: Tr.tr("Update")
                    disabled: Updates.busy || !dotsCard.mergeClean
                    onClicked: Updates.runUpdate("dots")
                }

                IconButton {
                    type: IconButton.Tonal
                    isRound: true
                    icon: "terminal"
                    onClicked: Updates.openInFoot("dots")
                }

                MaterialIcon {
                    visible: dotsCard.hasDetails
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.dotsExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.dotsExpanded && dotsCard.hasDetails
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            Repeater {
                model: Updates.dotsInfo?.modifiedFiles ?? []

                delegate: ConnectedRect {
                    id: modRow

                    required property string modelData

                    Layout.fillWidth: true
                    implicitHeight: modRowLayout.implicitHeight + Tokens.padding.small * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: modRowLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        MaterialIcon {
                            text: "lock"
                            color: Colours.palette.secondary
                            fontStyle: Tokens.font.icon.small
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: modRow.modelData
                            font: Tokens.font.mono.small
                            elide: Text.ElideRight
                        }

                        StatusPill {
                            text: Tr.tr("Preserved via 3-way merge")
                        }
                    }
                }
            }

            Repeater {
                model: Updates.dotsInfo?.commits ?? []

                delegate: CommitRow {
                    required property var modelData

                    shortHash: modelData.shortHash
                    subject: modelData.subject
                    relTime: modelData.relTime || ""
                }
            }
        }

        // 4. Caelestia CLI (/opt/caelestia-cli)
        ConnectedRect {
            id: cliCard

            readonly property var commitsList: Updates.cliInfo?.commits ?? []
            readonly property var gatedCommits: Updates.cliInfo?.gatedCommits ?? []
            readonly property int gatedCnt: Updates.cliInfo?.gatedCommitsCount ?? 0
            readonly property bool hasDetails: commitsList.length > 0 || gatedCommits.length > 0

            Layout.fillWidth: true
            first: false
            last: !(root.cliExpanded && hasDetails)
            implicitHeight: cliHeader.implicitHeight + Tokens.padding.large * 2
            color: root.cliExpanded && hasDetails
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                disabled: !cliCard.hasDetails
                topLeftRadius: cliCard.topLeftRadius
                topRightRadius: cliCard.topRightRadius
                bottomLeftRadius: cliCard.bottomLeftRadius
                bottomRightRadius: cliCard.bottomRightRadius
                onClicked: root.cliExpanded = !root.cliExpanded
            }

            RowLayout {
                id: cliHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Tokens.rounding.full
                    color: Updates.cliPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: "terminal"
                        fill: Updates.cliPendingCount > 0 ? 1 : 0
                        color: Updates.cliPendingCount > 0
                            ? Colours.palette.onPrimaryContainer
                            : Colours.palette.onSurfaceVariant
                        fontStyle: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Caelestia CLI (/opt/caelestia-cli)")
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        elide: Text.ElideRight
                        text: Tr.tr("v%1 · Isolated Python virtualenv")
                            .arg(Updates.cliInfo?.currentVersion || "…")
                    }
                }

                StatusPill {
                    visible: cliCard.gatedCnt > 0
                    icon: "lock_clock"
                    text: Tr.tr("%1 gated (C++ rewrite)").arg(cliCard.gatedCnt)
                    pillColour: Colours.palette.tertiaryContainer
                    textColour: Colours.palette.onTertiaryContainer
                }

                StatusPill {
                    text: Updates.cliPendingCount > 0
                        ? Tr.tr("%1 new").arg(Updates.cliPendingCount)
                        : Tr.tr("Up to date")
                    pillColour: Updates.cliPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest
                    textColour: Updates.cliPendingCount > 0
                        ? Colours.palette.onPrimaryContainer
                        : Colours.palette.onSurfaceVariant
                }

                IconTextButton {
                    visible: Updates.cliPendingCount > 0
                    type: TextButton.Filled
                    isRound: true
                    icon: "download"
                    text: Tr.tr("Update")
                    disabled: Updates.busy
                    onClicked: Updates.runUpdate("cli")
                }

                IconButton {
                    type: IconButton.Tonal
                    isRound: true
                    icon: "terminal"
                    onClicked: Updates.openInFoot("cli")
                }

                MaterialIcon {
                    visible: cliCard.hasDetails
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.cliExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.cliExpanded && cliCard.hasDetails
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            Repeater {
                model: Updates.cliInfo?.commits ?? []

                delegate: CommitRow {
                    required property var modelData
                    required property int index

                    last: index === (Updates.cliInfo?.commits ?? []).length - 1 && cliCard.gatedCnt === 0
                    shortHash: modelData.shortHash
                    subject: modelData.subject
                    relTime: modelData.relTime || ""
                    gated: false
                }
            }

            ConnectedRect {
                visible: cliCard.gatedCnt > 0
                Layout.fillWidth: true
                implicitHeight: cliGateNotice.implicitHeight + Tokens.padding.medium * 2
                color: Colours.tPalette.surfaceContainerHigh

                RowLayout {
                    id: cliGateNotice

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.padding.largeIncreased
                    anchors.rightMargin: Tokens.padding.largeIncreased
                    spacing: Tokens.spacing.small

                    MaterialIcon {
                        text: "verified"
                        color: Colours.palette.tertiary
                        fontStyle: Tokens.font.icon.small
                    }

                    StyledText {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        text: Tr.tr("Compatibility gate: %1. Kept on the last Python CLI release until Shell & Hyprland migrate to caelestia-lib:")
                            .arg(Updates.cliInfo?.gatedReason ?? "")
                    }
                }
            }

            Repeater {
                model: Updates.cliInfo?.gatedCommits ?? []

                delegate: CommitRow {
                    required property var modelData
                    required property int index

                    last: index === (Updates.cliInfo?.gatedCommits ?? []).length - 1
                    shortHash: modelData.shortHash
                    subject: modelData.subject
                    relTime: modelData.relTime || ""
                    gated: true
                }
            }
        }

        // ── App Updaters Section ─────────────────────────────────────────────
        SectionHeader {
            text: Tr.tr("App updaters")
        }

        // Summary Row
        ConnectedRect {
            id: appsSummaryCard

            readonly property int appmanCnt: Updates.appsInfo?.appmanCount ?? 0
            readonly property int flatpakCnt: Updates.appsInfo?.flatpakCount ?? 0
            readonly property bool hasAnyManager: (Updates.appsInfo?.appmanAvailable ?? false) || (Updates.appsInfo?.flatpakAvailable ?? false)

            Layout.fillWidth: true
            first: true
            last: false
            implicitHeight: appsSummaryLayout.implicitHeight + Tokens.padding.large * 2
            color: Colours.tPalette.surfaceContainer

            RowLayout {
                id: appsSummaryLayout

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Tokens.rounding.full
                    color: Updates.appsPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: "install_desktop"
                        fill: Updates.appsPendingCount > 0 ? 1 : 0
                        color: Updates.appsPendingCount > 0
                            ? Colours.palette.onPrimaryContainer
                            : Colours.palette.onSurfaceVariant
                        fontStyle: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("AppMan & Flatpak apps")
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font: Tokens.font.label.small
                        color: Colours.palette.onSurfaceVariant
                        elide: Text.ElideRight
                        text: appsSummaryCard.hasAnyManager
                            ? Tr.tr("%1 AppMan · %2 Flatpak · %3 pending")
                                .arg(appsSummaryCard.appmanCnt)
                                .arg(appsSummaryCard.flatpakCnt)
                                .arg(Updates.appsPendingCount)
                            : Tr.tr("Neither AppMan nor Flatpak detected")
                    }
                }

                StatusPill {
                    text: Updates.appsPendingCount > 0
                        ? Tr.tr("%1 pending").arg(Updates.appsPendingCount)
                        : Tr.tr("Up to date")
                    pillColour: Updates.appsPendingCount > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest
                    textColour: Updates.appsPendingCount > 0
                        ? Colours.palette.onPrimaryContainer
                        : Colours.palette.onSurfaceVariant
                }

                IconTextButton {
                    type: Updates.appsPendingCount > 0 ? TextButton.Filled : TextButton.Tonal
                    isRound: true
                    icon: "download"
                    text: Tr.tr("Update apps")
                    disabled: Updates.busy || !appsSummaryCard.hasAnyManager
                    onClicked: Updates.runUpdate("apps")
                }

                IconButton {
                    type: IconButton.Tonal
                    isRound: true
                    icon: "terminal"
                    disabled: !appsSummaryCard.hasAnyManager
                    onClicked: Updates.openInFoot("apps")
                }
            }
        }

        // Pending App Updates (Expandable)
        ConnectedRect {
            id: appsPendingCard

            readonly property var items: Updates.appsInfo?.pendingApps ?? []
            readonly property bool hasDetails: items.length > 0

            Layout.fillWidth: true
            first: false
            last: false
            implicitHeight: appsPendingHeader.implicitHeight + Tokens.padding.medium * 2
            color: root.appsPendingExpanded && hasDetails
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                disabled: !appsPendingCard.hasDetails
                topLeftRadius: appsPendingCard.topLeftRadius
                topRightRadius: appsPendingCard.topRightRadius
                bottomLeftRadius: appsPendingCard.bottomLeftRadius
                bottomRightRadius: appsPendingCard.bottomRightRadius
                onClicked: root.appsPendingExpanded = !root.appsPendingExpanded
            }

            RowLayout {
                id: appsPendingHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "upcoming"
                    color: appsPendingCard.hasDetails ? Colours.palette.primary : Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                }

                StyledText {
                    Layout.fillWidth: true
                    text: Tr.tr("Pending app updates")
                    font: Tokens.font.body.medium
                    elide: Text.ElideRight
                }

                StatusPill {
                    text: appsPendingCard.items.length > 0
                        ? Tr.tr("%1 ready").arg(appsPendingCard.items.length)
                        : Tr.tr("None")
                    pillColour: appsPendingCard.items.length > 0
                        ? Colours.palette.primaryContainer
                        : Colours.palette.surfaceContainerHighest
                    textColour: appsPendingCard.items.length > 0
                        ? Colours.palette.onPrimaryContainer
                        : Colours.palette.onSurfaceVariant
                }

                MaterialIcon {
                    visible: appsPendingCard.hasDetails
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.appsPendingExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.appsPendingExpanded && appsPendingCard.hasDetails
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            Repeater {
                model: appsPendingCard.items

                delegate: ConnectedRect {
                    id: pendingAppRow

                    required property var modelData

                    Layout.fillWidth: true
                    implicitHeight: pendingAppLayout.implicitHeight + Tokens.padding.small * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: pendingAppLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                text: pendingAppRow.modelData.name || pendingAppRow.modelData.id
                                font: Tokens.font.body.small
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: (pendingAppRow.modelData.id || "").length > 0 && pendingAppRow.modelData.id !== pendingAppRow.modelData.name
                                text: pendingAppRow.modelData.branch
                                    ? `${pendingAppRow.modelData.id} (${pendingAppRow.modelData.branch})`
                                    : pendingAppRow.modelData.id
                                font: Tokens.font.label.small
                                color: Colours.palette.outline
                                elide: Text.ElideRight
                            }
                        }

                        StatusPill {
                            text: pendingAppRow.modelData.kind === "runtime"
                                ? `${pendingAppRow.modelData.source} · runtime`
                                : (pendingAppRow.modelData.source || "app")
                        }

                        StyledText {
                            font: Tokens.font.mono.small
                            color: Colours.palette.onSurfaceVariant
                            text: pendingAppRow.modelData.oldVersion && pendingAppRow.modelData.oldVersion !== pendingAppRow.modelData.newVersion
                                ? `${pendingAppRow.modelData.oldVersion} → ${pendingAppRow.modelData.newVersion}`
                                : (pendingAppRow.modelData.newVersion || "update")
                        }
                    }
                }
            }
        }

        // Recently Updated Apps (Expandable)
        ConnectedRect {
            id: appsRecentCard

            readonly property var items: Updates.appsInfo?.recentUpdatedApps ?? []

            Layout.fillWidth: true
            first: false
            last: false
            implicitHeight: appsRecentHeader.implicitHeight + Tokens.padding.medium * 2
            color: root.appsRecentExpanded
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                topLeftRadius: appsRecentCard.topLeftRadius
                topRightRadius: appsRecentCard.topRightRadius
                bottomLeftRadius: appsRecentCard.bottomLeftRadius
                bottomRightRadius: appsRecentCard.bottomRightRadius
                onClicked: root.appsRecentExpanded = !root.appsRecentExpanded
            }

            RowLayout {
                id: appsRecentHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "history"
                    color: appsRecentCard.items.length > 0 ? Colours.palette.primary : Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                }

                StyledText {
                    Layout.fillWidth: true
                    text: Tr.tr("Recently updated apps")
                    font: Tokens.font.body.medium
                    elide: Text.ElideRight
                }

                StatusPill {
                    text: appsRecentCard.items.length > 0
                        ? Tr.tr("%1 recorded").arg(appsRecentCard.items.length)
                        : Tr.tr("Empty")
                }

                MaterialIcon {
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.appsRecentExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.appsRecentExpanded
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            ConnectedRect {
                visible: appsRecentCard.items.length === 0
                Layout.fillWidth: true
                implicitHeight: emptyRecentTxt.implicitHeight + Tokens.padding.medium * 2
                color: Colours.tPalette.surfaceContainerLow

                StyledText {
                    id: emptyRecentTxt

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.padding.largeIncreased
                    anchors.rightMargin: Tokens.padding.largeIncreased
                    font: Tokens.font.body.small
                    color: Colours.palette.onSurfaceVariant
                    text: Tr.tr("No app updates recorded yet — click 'Update apps' to run AppMan & Flatpak updates.")
                    wrapMode: Text.WordWrap
                }
            }

            Repeater {
                model: appsRecentCard.items

                delegate: ConnectedRect {
                    id: recentAppRow

                    required property var modelData

                    Layout.fillWidth: true
                    implicitHeight: recentAppLayout.implicitHeight + Tokens.padding.small * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: recentAppLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: recentAppRow.modelData.name || recentAppRow.modelData.id
                            font: Tokens.font.body.small
                            elide: Text.ElideRight
                        }

                        StatusPill {
                            text: recentAppRow.modelData.source || "app"
                            pillColour: recentAppRow.modelData.source === "appman"
                                ? Colours.palette.secondaryContainer
                                : Colours.palette.primaryContainer
                            textColour: recentAppRow.modelData.source === "appman"
                                ? Colours.palette.onSecondaryContainer
                                : Colours.palette.onPrimaryContainer
                        }

                        StyledText {
                            font: Tokens.font.mono.small
                            color: Colours.palette.onSurfaceVariant
                            text: recentAppRow.modelData.oldVersion && recentAppRow.modelData.oldVersion !== recentAppRow.modelData.newVersion
                                ? `${recentAppRow.modelData.oldVersion} → ${recentAppRow.modelData.newVersion}`
                                : (recentAppRow.modelData.newVersion || recentAppRow.modelData.status || "updated")
                        }

                        StyledText {
                            visible: (recentAppRow.modelData.timeStr || "").length > 0
                            font: Tokens.font.label.small
                            color: Colours.palette.outline
                            text: recentAppRow.modelData.timeStr || ""
                        }
                    }
                }
            }
        }

        // Managed Apps (Expandable)
        ConnectedRect {
            id: appsManagedCard

            readonly property var items: Updates.appsInfo?.installedApps ?? []
            readonly property bool hasDetails: items.length > 0

            Layout.fillWidth: true
            first: false
            last: !(root.appsManagedExpanded && hasDetails)
            implicitHeight: appsManagedHeader.implicitHeight + Tokens.padding.medium * 2
            color: root.appsManagedExpanded && hasDetails
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                disabled: !appsManagedCard.hasDetails
                topLeftRadius: appsManagedCard.topLeftRadius
                topRightRadius: appsManagedCard.topRightRadius
                bottomLeftRadius: appsManagedCard.bottomLeftRadius
                bottomRightRadius: appsManagedCard.bottomRightRadius
                onClicked: root.appsManagedExpanded = !root.appsManagedExpanded
            }

            RowLayout {
                id: appsManagedHeader

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "apps"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                }

                StyledText {
                    Layout.fillWidth: true
                    text: Tr.tr("Managed apps")
                    font: Tokens.font.body.medium
                    elide: Text.ElideRight
                }

                StatusPill {
                    text: Tr.tr("%1 installed").arg(appsManagedCard.items.length)
                }

                MaterialIcon {
                    visible: appsManagedCard.hasDetails
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.appsManagedExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.appsManagedExpanded && appsManagedCard.hasDetails
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            Repeater {
                model: appsManagedCard.items

                delegate: ConnectedRect {
                    id: managedAppRow

                    required property var modelData
                    required property int index

                    Layout.fillWidth: true
                    last: index === appsManagedCard.items.length - 1
                    implicitHeight: managedAppLayout.implicitHeight + Tokens.padding.small * 2
                    color: Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: managedAppLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.medium

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: managedAppRow.modelData.name || managedAppRow.modelData.id
                            font: Tokens.font.body.small
                            elide: Text.ElideRight
                        }

                        StatusPill {
                            text: managedAppRow.modelData.source || "app"
                            pillColour: managedAppRow.modelData.source === "appman"
                                ? Colours.palette.secondaryContainer
                                : Colours.palette.primaryContainer
                            textColour: managedAppRow.modelData.source === "appman"
                                ? Colours.palette.onSecondaryContainer
                                : Colours.palette.onPrimaryContainer
                        }

                        StyledText {
                            font: Tokens.font.mono.small
                            color: Colours.palette.onSurfaceVariant
                            text: managedAppRow.modelData.version || "—"
                        }

                        StyledText {
                            visible: (managedAppRow.modelData.size || "").length > 0
                            font: Tokens.font.label.small
                            color: Colours.palette.outline
                            text: managedAppRow.modelData.size || ""
                        }
                    }
                }
            }
        }

        // ── Unified Update Changelog Section ─────────────────────────────────
        SectionHeader {
            text: Tr.tr("Update changelog")
        }

        ConnectedRect {
            id: clHeader

            Layout.fillWidth: true
            first: true
            last: !root.changelogExpanded
            implicitHeight: clHeaderCol.implicitHeight + Tokens.padding.large * 2
            color: root.changelogExpanded
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            ColumnLayout {
                id: clHeaderCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.small

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.medium

                    MaterialIcon {
                        text: "history"
                        color: Colours.palette.primary
                        fontStyle: Tokens.font.icon.medium
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        StyledText {
                            Layout.fillWidth: true
                            text: Tr.tr("Recent & upcoming changes")
                            font: Tokens.font.body.medium
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: Tr.tr("Features, fixes, Void xbps package batches, and gated commits")
                            font: Tokens.font.label.small
                            color: Colours.palette.onSurfaceVariant
                        }
                    }

                    StatusPill {
                        text: Tr.tr("%1 entries").arg(root.filteredChangelog.length)
                    }

                    IconButton {
                        type: IconButton.Tonal
                        isRound: true
                        icon: root.changelogExpanded ? "expand_less" : "expand_more"
                        onClicked: root.changelogExpanded = !root.changelogExpanded
                    }
                }

                Flow {
                    visible: root.changelogExpanded
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.extraSmall

                    Repeater {
                        model: root.changelogChips

                        delegate: IconTextButton {
                            required property var modelData

                            readonly property bool selected: root.changelogFilter === modelData.id

                            type: selected ? TextButton.Filled : TextButton.Tonal
                            isRound: true
                            icon: modelData.icon
                            text: modelData.label
                            onClicked: {
                                root.changelogFilter = modelData.id;
                                root.changelogShowAll = false;
                            }
                        }
                    }
                }
            }
        }

        ColumnLayout {
            visible: root.changelogExpanded
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            ConnectedRect {
                visible: root.visibleChangelog.length === 0
                Layout.fillWidth: true
                first: false
                last: true
                implicitHeight: emptyClText.implicitHeight + Tokens.padding.large * 2
                color: Colours.tPalette.surfaceContainerLow

                StyledText {
                    id: emptyClText

                    anchors.centerIn: parent
                    font: Tokens.font.body.small
                    color: Colours.palette.outline
                    text: Tr.tr("No changelog entries match this filter.")
                }
            }

            Repeater {
                model: root.visibleChangelog

                delegate: ConnectedRect {
                    id: clRow

                    required property var modelData
                    required property int index

                    readonly property bool hasShowMoreFooter: root.filteredChangelog.length > 12
                    readonly property string tagStr: modelData.tag || "commit"

                    Layout.fillWidth: true
                    first: false
                    last: !hasShowMoreFooter && index === root.visibleChangelog.length - 1
                    implicitHeight: clRowLayout.implicitHeight + Tokens.padding.small * 2
                    color: modelData.status === "pending"
                        ? Colours.tPalette.surfaceContainerHigh
                        : Colours.tPalette.surfaceContainerLow

                    RowLayout {
                        id: clRowLayout

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        spacing: Tokens.spacing.small

                        StatusPill {
                            icon: {
                                const c = clRow.modelData.component;
                                if (c === "shell")
                                    return "widgets";
                                if (c === "dots")
                                    return "tune";
                                if (c === "cli")
                                    return "terminal";
                                if (c === "void")
                                    return "deployed_code";
                                return "cloud_done";
                            }
                            text: clRow.modelData.componentLabel || clRow.modelData.component
                            pillColour: clRow.modelData.status === "pending"
                                ? Colours.palette.primaryContainer
                                : clRow.modelData.status === "gated"
                                    ? Colours.palette.tertiaryContainer
                                    : Colours.palette.surfaceContainerHighest
                            textColour: clRow.modelData.status === "pending"
                                ? Colours.palette.onPrimaryContainer
                                : clRow.modelData.status === "gated"
                                    ? Colours.palette.onTertiaryContainer
                                    : Colours.palette.onSurfaceVariant
                        }

                        StatusPill {
                            visible: clRow.tagStr !== "commit" && clRow.tagStr !== "xbps"
                            text: clRow.tagStr
                            pillColour: clRow.tagStr === "feat" || clRow.tagStr === "pending"
                                ? Colours.palette.primaryContainer
                                : clRow.tagStr === "fix" || clRow.tagStr === "perf"
                                    ? Colours.palette.secondaryContainer
                                    : clRow.tagStr === "gated"
                                        ? Colours.palette.tertiaryContainer
                                        : Colours.palette.surfaceContainerHighest
                            textColour: clRow.tagStr === "feat" || clRow.tagStr === "pending"
                                ? Colours.palette.onPrimaryContainer
                                : clRow.tagStr === "fix" || clRow.tagStr === "perf"
                                    ? Colours.palette.onSecondaryContainer
                                    : clRow.tagStr === "gated"
                                        ? Colours.palette.onTertiaryContainer
                                        : Colours.palette.onSurfaceVariant
                        }

                        StyledRect {
                            visible: (clRow.modelData.shortHash || "").length > 0
                            implicitWidth: clSha.implicitWidth + Tokens.padding.small * 2
                            implicitHeight: clSha.implicitHeight + 4
                            radius: Tokens.rounding.extraSmall
                            color: Colours.palette.surfaceContainerHighest

                            StyledText {
                                id: clSha

                                anchors.centerIn: parent
                                text: clRow.modelData.shortHash || ""
                                font: Tokens.font.mono.small
                                color: Colours.palette.onSurfaceVariant
                            }
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: clRow.modelData.subject || ""
                            font: Tokens.font.body.small
                            color: clRow.modelData.status === "gated"
                                ? Colours.palette.onSurfaceVariant
                                : Colours.palette.onSurface
                            elide: Text.ElideRight
                        }

                        StyledText {
                            visible: (clRow.modelData.relTime || "").length > 0
                            text: clRow.modelData.relTime || ""
                            font: Tokens.font.label.small
                            color: Colours.palette.outline
                        }
                    }
                }
            }

            ConnectedRect {
                visible: root.filteredChangelog.length > 12
                Layout.fillWidth: true
                first: false
                last: true
                implicitHeight: showMoreBtn.implicitHeight + Tokens.padding.small * 2
                color: Colours.tPalette.surfaceContainerLow

                StateLayer {
                    onClicked: root.changelogShowAll = !root.changelogShowAll
                }

                RowLayout {
                    id: showMoreBtn

                    anchors.centerIn: parent
                    spacing: Tokens.spacing.extraSmall

                    MaterialIcon {
                        text: root.changelogShowAll ? "unfold_less" : "unfold_more"
                        color: Colours.palette.primary
                        fontStyle: Tokens.font.icon.small
                    }

                    StyledText {
                        font: Tokens.font.label.medium
                        color: Colours.palette.primary
                        text: root.changelogShowAll
                            ? Tr.tr("Show fewer")
                            : Tr.tr("Show all %1 entries").arg(root.filteredChangelog.length)
                    }
                }
            }
        }

        // ── Collapsible Live Output Log Drawer ───────────────────────────────
        SectionHeader {
            text: Tr.tr("Update output")
        }

        ConnectedRect {
            id: logHeader

            Layout.fillWidth: true
            first: true
            last: !root.logsExpanded
            implicitHeight: logHeaderRow.implicitHeight + Tokens.padding.medium * 2
            color: root.logsExpanded
                ? Colours.layer(Colours.palette.surfaceContainerHigh, 2)
                : Colours.tPalette.surfaceContainer

            StateLayer {
                topLeftRadius: logHeader.topLeftRadius
                topRightRadius: logHeader.topRightRadius
                bottomLeftRadius: logHeader.bottomLeftRadius
                bottomRightRadius: logHeader.bottomRightRadius
                onClicked: root.logsExpanded = !root.logsExpanded
            }

            RowLayout {
                id: logHeaderRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "article"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                }

                StyledText {
                    Layout.fillWidth: true
                    text: Tr.tr("Live updater log")
                    font: Tokens.font.body.medium
                }

                StatusPill {
                    text: Tr.tr("%1 line(s)").arg(Updates.logLines.length)
                }

                IconButton {
                    visible: Updates.logLines.length > 0
                    type: IconButton.Tonal
                    isRound: true
                    icon: "content_copy"
                    onClicked: Updates.copyLogs()
                }

                IconButton {
                    visible: Updates.logLines.length > 0 && !Updates.updating
                    type: IconButton.Tonal
                    isRound: true
                    icon: "delete_sweep"
                    onClicked: Updates.clearLogs()
                }

                MaterialIcon {
                    text: "expand_more"
                    color: Colours.palette.onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                    rotation: root.logsExpanded ? 180 : 0

                    Behavior on rotation {
                        Anim {}
                    }
                }
            }
        }

        ConnectedRect {
            visible: root.logsExpanded
            Layout.fillWidth: true
            first: false
            last: true
            implicitHeight: 220
            color: Colours.tPalette.surfaceContainerLowest

            Flickable {
                id: logFlick

                anchors.fill: parent
                anchors.margins: Tokens.padding.large
                clip: true
                contentWidth: width
                contentHeight: logText.implicitHeight

                onContentHeightChanged: {
                    if (contentHeight > height)
                        contentY = contentHeight - height;
                }

                StyledText {
                    id: logText

                    width: logFlick.width
                    wrapMode: Text.WrapAnywhere
                    font: Tokens.font.mono.small
                    color: Updates.logLines.length > 0
                        ? Colours.palette.onSurface
                        : Colours.palette.outline
                    text: Updates.logLines.length > 0
                        ? Updates.logLines.join("\n")
                        : Tr.tr("No update commands run in this session yet.")
                }
            }
        }
    }
}
