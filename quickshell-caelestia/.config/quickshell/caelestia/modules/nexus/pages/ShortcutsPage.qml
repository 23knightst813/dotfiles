pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Scheme
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus.common

PageBase {
    id: root

    property string searchQuery: ""
    property string activeFilter: "all" // "all", "hypr", "universal", "custom", "keyd", "modified", "conflicts"
    property var collapsedMap: ({
        "workspaces": true,
        "windows": true,
        "special_ws": true,
        "apps": true,
        "shell": true,
        "utilities": true,
        "media": true,
        "universal": true,
        "custom": true,
        "keyd": true
    })
    property string editingItemId: ""
    property bool addingCustom: false
    property bool addingKeyd: false

    readonly property bool allExpanded: Object.keys(collapsedMap).length === 0

    readonly property list<var> filterChips: [
        { id: "all", label: Tr.tr("All"), icon: "apps" },
        { id: "hypr", label: Tr.tr("Hyprland"), icon: "grid_view" },
        { id: "universal", label: Tr.tr("Universal & Apps"), icon: "extension" },
        { id: "custom", label: Tr.tr("Custom & Host"), icon: "tune" },
        { id: "keyd", label: Tr.tr("Keyd"), icon: "keyboard_command_key" },
        { id: "modified", label: Tr.tr("Modified"), icon: "edit_note" },
        { id: "conflicts", label: Tr.tr("Conflicts"), icon: "warning" }
    ]

    function isSectionExpanded(secId: string): bool {
        return !collapsedMap[secId];
    }

    function setSectionExpanded(secId: string, exp: bool): void {
        const next = Object.assign({}, collapsedMap);
        if (exp)
            delete next[secId];
        else
            next[secId] = true;
        collapsedMap = next;
    }

    function expandAll(): void {
        collapsedMap = ({});
    }

    function collapseAll(): void {
        const next = {};
        for (const s of Keybinds.sections)
            next[s.id] = true;
        collapsedMap = next;
    }

    function matchesItem(item: var, secId: string): bool {
        if (activeFilter === "hypr" && (secId === "keyd" || secId === "custom" || secId === "universal"))
            return false;
        if (activeFilter === "universal" && secId !== "universal")
            return false;
        if (activeFilter === "custom" && secId !== "custom" && item.source !== "hypr-user" && item.source !== "hypr-host")
            return false;
        if (activeFilter === "keyd" && secId !== "keyd")
            return false;
        if (activeFilter === "modified" && !item.isModified)
            return false;
        if (activeFilter === "conflicts" && (!item.conflicts || item.conflicts.length === 0))
            return false;

        const q = searchQuery.trim().toLowerCase();
        if (!q)
            return true;

        const haystack = [
            item.title || "",
            item.description || "",
            item.varName || "",
            item.pluginName || "",
            item.optionKey || "",
            item.globalId || "",
            item.appName || "",
            item.source || "",
            item.sourceFile || "",
            item.physicalHint || "",
            item.actionTarget || "",
            item.actionExpr || "",
            item.lhs || "",
            item.rhs || "",
            ...(item.binds || [])
        ].join(" ").toLowerCase();

        const terms = q.split(/\s+/).filter(Boolean);
        return terms.every(t => haystack.includes(t));
    }

    function filteredItemsForSection(section: var): list<var> {
        if (!section || !section.items)
            return [];
        return section.items.filter(it => matchesItem(it, section.id));
    }

    function keyEventToHyprKey(event: var): string {
        const k = event.key;
        const modKeys = [
            Qt.Key_Shift, Qt.Key_Control, Qt.Key_Meta, Qt.Key_Alt,
            Qt.Key_AltGr, Qt.Key_Super_L, Qt.Key_Super_R, Qt.Key_CapsLock
        ];
        if (modKeys.includes(k))
            return "";

        const specialMap = {};
        specialMap[Qt.Key_Return] = "Return";
        specialMap[Qt.Key_Enter] = "Return";
        specialMap[Qt.Key_Space] = "Space";
        specialMap[Qt.Key_Tab] = "Tab";
        specialMap[Qt.Key_Backtab] = "Tab";
        specialMap[Qt.Key_Backspace] = "BackSpace";
        specialMap[Qt.Key_Delete] = "Delete";
        specialMap[Qt.Key_Insert] = "Insert";
        specialMap[Qt.Key_Escape] = "Escape";
        specialMap[Qt.Key_Print] = "Print";
        specialMap[Qt.Key_Home] = "Home";
        specialMap[Qt.Key_End] = "End";
        specialMap[Qt.Key_PageUp] = "Page_Up";
        specialMap[Qt.Key_PageDown] = "Page_Down";
        specialMap[Qt.Key_Left] = "Left";
        specialMap[Qt.Key_Right] = "Right";
        specialMap[Qt.Key_Up] = "Up";
        specialMap[Qt.Key_Down] = "Down";
        specialMap[Qt.Key_QuoteLeft] = "grave";
        specialMap[Qt.Key_Minus] = "Minus";
        specialMap[Qt.Key_Equal] = "Equal";
        specialMap[Qt.Key_Backslash] = "Backslash";
        specialMap[Qt.Key_Comma] = "Comma";
        specialMap[Qt.Key_Period] = "Period";
        specialMap[Qt.Key_Slash] = "Slash";
        specialMap[Qt.Key_Semicolon] = "Semicolon";
        specialMap[Qt.Key_BracketLeft] = "bracketleft";
        specialMap[Qt.Key_BracketRight] = "bracketright";
        specialMap[Qt.Key_Apostrophe] = "apostrophe";

        if (specialMap[k])
            return specialMap[k];

        if (k >= Qt.Key_F1 && k <= Qt.Key_F24)
            return "F" + (k - Qt.Key_F1 + 1);

        if (k >= Qt.Key_A && k <= Qt.Key_Z)
            return String.fromCharCode(k);

        if (k >= Qt.Key_0 && k <= Qt.Key_9)
            return String.fromCharCode(k);

        if (event.text && event.text.trim().length === 1)
            return event.text.trim().toUpperCase();

        return "";
    }

    title: Tr.tr("Keyboard shortcuts")

    Component.onCompleted: Keybinds.refresh()

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.small

        Connections {
            function onUiActionRequested(sectionId: string, editId: string, filterId: string, query: string): void {
                if (filterId)
                    root.activeFilter = filterId;
                if (query !== undefined) {
                    searchInput.text = query;
                    root.searchQuery = query;
                }
                if (sectionId === "ALL") {
                    root.expandAll();
                } else if (sectionId === "NONE") {
                    root.collapseAll();
                } else if (sectionId) {
                    root.setSectionExpanded(sectionId, true);
                }
                root.editingItemId = editId || "";
            }

            target: Keybinds
        }

        // ── Top Search & Controls Card ──────────────────────────────────────────
        ConnectedRect {
            Layout.fillWidth: true
            first: true
            last: Keybinds.keydInSync
            implicitHeight: topControlsLayout.implicitHeight + Tokens.padding.large * 2

            ColumnLayout {
                id: topControlsLayout

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.padding.large
                spacing: Tokens.spacing.small

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    SearchBar {
                        id: searchInput

                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 0
                        placeholderText: Tr.tr("Search actions, keys (e.g. SUPER + Q, F23), variables…")
                        font: Tokens.font.body.medium
                        bg.color: Colours.tPalette.surfaceContainerLowest
                        onTextChanged: root.searchQuery = text
                    }

                    IconTextButton {
                        type: TextButton.Tonal
                        isRound: true
                        icon: root.allExpanded ? "unfold_less" : "unfold_more"
                        text: root.allExpanded ? Tr.tr("Collapse all") : Tr.tr("Expand all")
                        onClicked: {
                            if (root.allExpanded)
                                root.collapseAll();
                            else
                                root.expandAll();
                        }
                    }

                    IconButton {
                        type: IconButton.Tonal
                        isRound: true
                        icon: "refresh"
                        disabled: Keybinds.busy
                        onClicked: Keybinds.refresh()
                    }
                }

                // Filter chips row
                Flow {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.extraSmall

                    Repeater {
                        model: root.filterChips

                        delegate: IconTextButton {
                            required property var modelData

                            readonly property bool isActive: root.activeFilter === modelData.id

                            type: isActive ? TextButton.Filled : TextButton.Tonal
                            isRound: true
                            horizontalPadding: Tokens.padding.small + 2
                            verticalPadding: Tokens.padding.extraSmall
                            icon: modelData.icon
                            text: modelData.id === "conflicts" && Keybinds.totalConflicts > 0
                                ? `${modelData.label} (${Keybinds.totalConflicts})`
                                : modelData.label
                            onClicked: root.activeFilter = modelData.id
                        }
                    }
                }

                // Physical modifier legend bar + total count
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: legendRow.implicitHeight + Tokens.padding.small * 2
                    radius: Tokens.rounding.medium
                    color: Colours.tPalette.surfaceContainerHighest

                    RowLayout {
                        id: legendRow

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Tokens.padding.medium
                        anchors.rightMargin: Tokens.padding.medium
                        spacing: Tokens.spacing.small

                        MaterialIcon {
                            text: "info"
                            color: Colours.palette.primary
                            fontStyle: Tokens.font.icon.small
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.preferredWidth: 0
                            wrapMode: Text.WordWrap
                            text: Tr.tr("keyd layout:  Left Ctrl = SUPER (Cmd)  •  Left Win = CTRL (tap: Launcher)  •  Left Alt = ALT (Opt)")
                            color: Colours.palette.onSurfaceVariant
                            font: Tokens.font.label.small
                        }

                        StyledText {
                            text: Tr.tr("%1 shortcuts").arg(Keybinds.totalShortcuts)
                            color: Colours.palette.primary
                            font: Tokens.font.label.small
                        }
                    }
                }
            }
        }

        // ── Keyd Out-of-Sync Banner ─────────────────────────────────────────────
        ConnectedRect {
            Layout.fillWidth: true
            Layout.topMargin: -Tokens.spacing.small + Tokens.spacing.extraSmall / 2
            visible: !Keybinds.keydInSync
            first: false
            last: true
            color: Colours.palette.tertiaryContainer
            implicitHeight: syncBannerRow.implicitHeight + Tokens.padding.medium * 2

            RowLayout {
                id: syncBannerRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "sync_problem"
                    color: Colours.palette.onTertiaryContainer
                    fontStyle: Tokens.font.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Keyd system configuration has pending changes")
                        color: Colours.palette.onTertiaryContainer
                        font: Tokens.font.body.small
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("~/dotfiles/system/keyd/default.conf differs from /etc/keyd/default.conf")
                        color: Colours.palette.onTertiaryContainer
                        font: Tokens.font.label.small
                        elide: Text.ElideRight
                    }
                }

                IconTextButton {
                    type: TextButton.Filled
                    isRound: true
                    icon: "published_with_changes"
                    text: Tr.tr("Apply to /etc/keyd & Restart")
                    disabled: Keybinds.busy
                    onClicked: Keybinds.syncKeydToSystem()
                }
            }
        }

        // ── Collapsible Category Sections ───────────────────────────────────────
        Repeater {
            model: Keybinds.sections

            delegate: CollapsibleSection {
                id: secDelegate

                required property var modelData
                required property int index

                readonly property list<var> visibleItems: root.filteredItemsForSection(modelData)
                readonly property bool hasExtraCard: modelData.id === "custom" || modelData.id === "keyd"

                visible: visibleItems.length > 0 || (root.searchQuery.trim().length === 0 && hasExtraCard && (root.activeFilter === "all" || root.activeFilter === modelData.id))
                title: modelData.title
                description: modelData.description
                icon: modelData.icon
                itemCount: visibleItems.length
                modifiedCount: modelData.modifiedCount ?? 0
                conflictCount: modelData.conflictCount ?? 0
                expanded: root.isSectionExpanded(modelData.id)
                forceExpanded: root.searchQuery.trim().length > 0 || root.activeFilter !== "all"

                onToggled: newExpanded => root.setSectionExpanded(modelData.id, newExpanded)

                Repeater {
                    model: secDelegate.visibleItems

                    delegate: ShortcutItemCard {
                        required property var modelData
                        required property int index

                        itemData: modelData
                        isLastInSection: index === secDelegate.visibleItems.length - 1 && !secDelegate.hasExtraCard
                    }
                }

                // "+ Add custom Hyprland shortcut" card inside Custom & Host section
                Loader {
                    Layout.fillWidth: true
                    active: secDelegate.modelData.id === "custom"
                    visible: active
                    sourceComponent: AddCustomBindCard {}
                }

                // "+ Add keyd mapping" card inside Keyd section
                Loader {
                    Layout.fillWidth: true
                    active: secDelegate.modelData.id === "keyd"
                    visible: active
                    sourceComponent: AddKeydBindCard {}
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    // Component: Individual Shortcut Row + Inline Live Editor
    // ════════════════════════════════════════════════════════════════════════════
    component ShortcutItemCard: ConnectedRect {
        id: card

        required property var itemData
        property bool isLastInSection: false

        readonly property bool isEditing: root.editingItemId === itemData.id
        readonly property bool hasConflicts: (itemData.conflicts?.length ?? 0) > 0

        onIsEditingChanged: {
            if (isEditing && editBinds.length === 0 && !editLhs)
                startEditing();
        }

        property list<string> editBinds: []
        property int activeBindSlot: 0
        property bool recordingKey: false
        property string editActionType: "exec"
        property string editActionTarget: ""
        property string editComment: ""
        property string editLhs: ""
        property string editRhs: ""

        function startEditing(): void {
            if (itemData.kind === "keyd") {
                editLhs = itemData.lhs || "";
                editRhs = itemData.rhs || "";
            } else {
                const current = itemData.binds && itemData.binds.length > 0 ? [...itemData.binds] : [""];
                editBinds = current;
                activeBindSlot = 0;
                editActionType = itemData.actionType || "exec";
                editActionTarget = itemData.actionTarget || itemData.actionExpr || "";
                editComment = itemData.comment || itemData.title || "";
            }
            recordingKey = false;
            root.editingItemId = itemData.id;
        }

        function cancelEditing(): void {
            recordingKey = false;
            if (root.editingItemId === itemData.id)
                root.editingItemId = "";
        }

        function currentSlotBind(): string {
            if (activeBindSlot >= 0 && activeBindSlot < editBinds.length)
                return editBinds[activeBindSlot];
            return "";
        }

        function setSlotBind(idx: int, val: string): void {
            const copy = [...editBinds];
            if (idx >= 0 && idx < copy.length) {
                copy[idx] = val;
                editBinds = copy;
            }
        }

        function slotHasMod(modName: string): bool {
            const cur = currentSlotBind();
            const parts = cur.split("+").map(s => s.trim().toUpperCase()).filter(Boolean);
            return parts.includes(modName.toUpperCase());
        }

        function toggleSlotMod(modName: string): void {
            const cur = currentSlotBind();
            const tokens = cur.split("+").map(s => s.trim()).filter(Boolean);
            const modSet = new Set(["SUPER", "CTRL", "ALT", "SHIFT"]);
            const activeMods = [];
            const keys = [];

            for (const t of tokens) {
                const up = t.toUpperCase();
                if (modSet.has(up))
                    activeMods.push(up);
                else
                    keys.push(t);
            }

            const targetUp = modName.toUpperCase();
            const idx = activeMods.indexOf(targetUp);
            if (idx !== -1)
                activeMods.splice(idx, 1);
            else
                activeMods.push(targetUp);

            const order = ["CTRL", "SUPER", "ALT", "SHIFT"];
            activeMods.sort((a, b) => order.indexOf(a) - order.indexOf(b));

            const combined = [...activeMods, ...keys].join(" + ");
            setSlotBind(activeBindSlot, combined);
        }

        function setSlotBaseKey(keyName: string): void {
            if (!keyName)
                return;
            const cur = currentSlotBind();
            const tokens = cur.split("+").map(s => s.trim()).filter(Boolean);
            const modSet = new Set(["SUPER", "CTRL", "ALT", "SHIFT"]);
            const activeMods = tokens.filter(t => modSet.has(t.toUpperCase())).map(t => t.toUpperCase());
            const order = ["CTRL", "SUPER", "ALT", "SHIFT"];
            activeMods.sort((a, b) => order.indexOf(a) - order.indexOf(b));
            const combined = [...activeMods, keyName].join(" + ");
            setSlotBind(activeBindSlot, combined);
        }

        function saveChanges(): void {
            recordingKey = false;
            if (itemData.kind === "var") {
                const cleaned = editBinds.map(s => s.trim()).filter(Boolean);
                Keybinds.setVariableBinds(itemData.varName, cleaned);
            } else if (itemData.kind === "builtin") {
                const cleaned = editBinds.map(s => s.trim()).filter(Boolean);
                Keybinds.setBuiltinBind(itemData.builtinId, cleaned);
            } else if (itemData.kind === "plugin_opt") {
                const cleaned = editBinds.map(s => s.trim()).filter(Boolean);
                if (cleaned.length === 0)
                    return;
                Keybinds.setPluginOption(itemData.pluginName, itemData.optionKey, cleaned);
            } else if (itemData.kind === "app_global") {
                const keyCombo = (editBinds[0] || "").trim();
                if (!keyCombo)
                    return;
                Keybinds.addCustomBind("hypr-user", keyCombo, "global", itemData.globalId, itemData.title, "");
            } else if (itemData.kind === "custom") {
                const keyCombo = (editBinds[0] || "").trim();
                if (!keyCombo)
                    return;
                Keybinds.updateCustomBind(
                    itemData.source,
                    itemData.lineNumber,
                    keyCombo,
                    editActionType,
                    editActionTarget,
                    editComment,
                    itemData.flagsExpr || ""
                );
            } else if (itemData.kind === "keyd") {
                if (!editLhs.trim() || !editRhs.trim())
                    return;
                Keybinds.setKeydBind(itemData.keydSection, editLhs.trim(), editRhs.trim(), itemData.lhs);
            }
            root.editingItemId = "";
        }

        Layout.fillWidth: true
        first: false
        last: isLastInSection
        color: isEditing ? Colours.layer(Colours.palette.surfaceContainerHigh, 1) : Colours.tPalette.surfaceContainer
        implicitHeight: cardColumn.implicitHeight + Tokens.padding.medium * 2

        ColumnLayout {
            id: cardColumn

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Tokens.padding.medium
            anchors.leftMargin: Tokens.padding.largeIncreased
            anchors.rightMargin: Tokens.padding.largeIncreased
            spacing: Tokens.spacing.medium

            // ── Main Display Row ────────────────────────────────────────────────
            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.medium

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 0
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.small

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: card.itemData.title
                            font: Tokens.font.body.small
                            elide: Text.ElideRight
                        }

                        // Source badge pill
                        StyledRect {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: srcLabel.implicitWidth + Tokens.padding.small * 2
                            implicitHeight: srcLabel.implicitHeight + 4
                            radius: Tokens.rounding.small
                            color: {
                                const s = card.itemData.source;
                                if (s === "portal")
                                    return Colours.palette.primaryContainer;
                                if (s === "hypr-host")
                                    return Colours.palette.tertiaryContainer;
                                if (s === "hypr-user" || card.itemData.isModified)
                                    return Colours.palette.secondaryContainer;
                                return Colours.palette.surfaceContainerHighest;
                            }

                            StyledText {
                                id: srcLabel

                                anchors.centerIn: parent
                                text: card.itemData.sourceFile || card.itemData.source
                                font: Tokens.font.label.small
                                color: {
                                    const s = card.itemData.source;
                                    if (s === "portal")
                                        return Colours.palette.onPrimaryContainer;
                                    if (s === "hypr-host")
                                        return Colours.palette.onTertiaryContainer;
                                    if (s === "hypr-user" || card.itemData.isModified)
                                        return Colours.palette.onSecondaryContainer;
                                    return Colours.palette.onSurfaceVariant;
                                }
                            }
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: card.itemData.varName ? `${card.itemData.varName}  •  ${card.itemData.description}` : card.itemData.description
                        color: Colours.palette.outline
                        font: Tokens.font.label.small
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: !!card.itemData.physicalHint && card.itemData.kind !== "keyd"
                        text: Tr.tr("Physical keys: %1").arg(card.itemData.physicalHint || "")
                        color: Colours.palette.primary
                        font: Tokens.font.label.small
                        elide: Text.ElideRight
                    }

                    // Conflict warning messages
                    Repeater {
                        model: card.itemData.conflicts || []

                        delegate: RowLayout {
                            required property string modelData

                            Layout.fillWidth: true
                            spacing: Tokens.spacing.extraSmall

                            MaterialIcon {
                                text: "warning"
                                fill: 1
                                color: Colours.palette.error
                                fontStyle: Tokens.font.icon.small
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 0
                                text: modelData
                                color: Colours.palette.error
                                font: Tokens.font.label.small
                                elide: Text.ElideRight
                            }
                        }
                    }
                }

                // ── Assigned Keycap Chips ───────────────────────────────────────
                ColumnLayout {
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    spacing: 4

                    Repeater {
                        model: card.itemData.binds && card.itemData.binds.length > 0 ? card.itemData.binds : [Tr.tr("Unbound")]

                        delegate: StyledRect {
                            required property string modelData

                            Layout.alignment: Qt.AlignRight
                            implicitWidth: keyChipRow.implicitWidth + Tokens.padding.medium * 2
                            implicitHeight: keyChipRow.implicitHeight + Tokens.padding.extraSmall * 2
                            radius: Tokens.rounding.small
                            color: card.hasConflicts ? Colours.palette.errorContainer : Colours.palette.secondaryContainer

                            StateLayer {
                                radius: parent.radius
                                onClicked: {
                                    if (card.isEditing)
                                        card.cancelEditing();
                                    else
                                        card.startEditing();
                                }
                            }

                            RowLayout {
                                id: keyChipRow

                                anchors.centerIn: parent
                                spacing: 4

                                StyledText {
                                    text: card.itemData.isModOnly ? `${modelData} + 1…0` : modelData
                                    color: card.hasConflicts ? Colours.palette.onErrorContainer : Colours.palette.onSecondaryContainer
                                    font: Tokens.font.label.medium
                                }

                                StyledText {
                                    visible: card.itemData.kind === "keyd" && !!card.itemData.targetBadge
                                    text: `→ ${card.itemData.targetBadge || ""}`
                                    color: Colours.palette.primary
                                    font: Tokens.font.label.medium
                                }
                            }
                        }
                    }
                }

                // ── Action Icon Buttons (Edit / Reset / Delete) ─────────────────
                RowLayout {
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    spacing: 4

                    IconButton {
                        type: card.isEditing ? IconButton.Filled : IconButton.Tonal
                        isRound: true
                        icon: card.isEditing ? "close" : "edit"
                        onClicked: {
                            if (card.isEditing)
                                card.cancelEditing();
                            else
                                card.startEditing();
                        }
                    }

                    IconButton {
                        visible: (card.itemData.kind === "var" || card.itemData.kind === "builtin") && card.itemData.isModified
                        type: IconButton.Text
                        isRound: true
                        icon: "restart_alt"
                        inactiveOnColour: Colours.palette.tertiary
                        disabled: Keybinds.busy
                        onClicked: {
                            if (card.itemData.kind === "var")
                                Keybinds.resetVariable(card.itemData.varName);
                            else if (card.itemData.kind === "builtin")
                                Keybinds.setBuiltinBind(card.itemData.builtinId, card.itemData.defaultBinds);
                        }
                    }

                    IconButton {
                        visible: card.itemData.kind === "custom" || card.itemData.kind === "keyd"
                        type: IconButton.Text
                        isRound: true
                        icon: "delete"
                        inactiveOnColour: Colours.palette.error
                        disabled: Keybinds.busy
                        onClicked: {
                            if (card.itemData.kind === "custom")
                                Keybinds.deleteCustomBind(card.itemData.source, card.itemData.lineNumber);
                            else if (card.itemData.kind === "keyd")
                                Keybinds.deleteKeydBind(card.itemData.keydSection, card.itemData.lhs);
                        }
                    }
                }
            }

            // ── Inline Live Editor Drawer ───────────────────────────────────────
            Loader {
                Layout.fillWidth: true
                active: card.isEditing
                visible: active

                sourceComponent: StyledRect {
                    implicitHeight: editorCol.implicitHeight + Tokens.padding.large * 2
                    radius: Tokens.rounding.medium
                    color: Colours.tPalette.surfaceContainerLowest

                    // Key capture item when "Record key" is active
                    Item {
                        id: keyCaptureArea

                        focus: card.recordingKey
                        Keys.onPressed: event => {
                            if (!card.recordingKey)
                                return;
                            event.accepted = true;
                            if (event.key === Qt.Key_Escape && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier | Qt.ShiftModifier))) {
                                card.recordingKey = false;
                                return;
                            }
                            const keyName = root.keyEventToHyprKey(event);
                            if (!keyName)
                                return;

                            const mods = [];
                            if (event.modifiers & Qt.ControlModifier)
                                mods.push("CTRL");
                            if (event.modifiers & Qt.MetaModifier)
                                mods.push("SUPER");
                            if (event.modifiers & Qt.AltModifier)
                                mods.push("ALT");
                            if (event.modifiers & Qt.ShiftModifier)
                                mods.push("SHIFT");

                            if (mods.length > 0) {
                                const combo = [...mods, keyName].join(" + ");
                                card.setSlotBind(card.activeBindSlot, combo);
                            } else {
                                card.setSlotBaseKey(keyName);
                            }
                            card.recordingKey = false;
                        }
                    }

                    ColumnLayout {
                        id: editorCol

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Tokens.padding.large
                        spacing: Tokens.spacing.medium

                        // ── HYPRLAND SHORTCUT EDITOR (var / builtin / custom) ───
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: card.itemData.kind !== "keyd"
                            spacing: Tokens.spacing.small

                            // Multi-bind slot selector pills
                            Flow {
                                Layout.fillWidth: true
                                spacing: Tokens.spacing.extraSmall

                                Repeater {
                                    model: card.editBinds

                                    delegate: IconTextButton {
                                        required property string modelData
                                        required property int index

                                        type: card.activeBindSlot === index ? TextButton.Filled : TextButton.Tonal
                                        isRound: true
                                        horizontalPadding: Tokens.padding.medium
                                        verticalPadding: 4
                                        icon: "keyboard"
                                        text: modelData || Tr.tr("(Empty)")
                                        onClicked: card.activeBindSlot = index
                                    }
                                }

                                IconTextButton {
                                    visible: (card.itemData.kind === "var" || card.itemData.kind === "plugin_opt") && !card.itemData.isModOnly
                                    type: TextButton.Tonal
                                    isRound: true
                                    horizontalPadding: Tokens.padding.medium
                                    verticalPadding: 4
                                    icon: "add"
                                    text: Tr.tr("Add alternate")
                                    onClicked: {
                                        const next = [...card.editBinds, "SUPER + "];
                                        card.editBinds = next;
                                        card.activeBindSlot = next.length - 1;
                                    }
                                }

                                IconButton {
                                    visible: card.editBinds.length > 1
                                    type: IconButton.Text
                                    isRound: true
                                    icon: "remove_circle"
                                    inactiveOnColour: Colours.palette.error
                                    onClicked: {
                                        const next = [...card.editBinds];
                                        next.splice(card.activeBindSlot, 1);
                                        card.editBinds = next;
                                        card.activeBindSlot = Math.max(0, card.activeBindSlot - 1);
                                    }
                                }
                            }

                            // Modifier toggle pills + Record key button
                            Flow {
                                Layout.fillWidth: true
                                spacing: Tokens.spacing.extraSmall

                                Repeater {
                                    model: [
                                        { mod: "SUPER", label: "SUPER (Left Ctrl)" },
                                        { mod: "CTRL", label: "CTRL (Left Win)" },
                                        { mod: "ALT", label: "ALT (Left Opt)" },
                                        { mod: "SHIFT", label: "SHIFT" }
                                    ]

                                    delegate: TextButton {
                                        required property var modelData

                                        readonly property bool hasMod: card.slotHasMod(modelData.mod)

                                        type: hasMod ? TextButton.Filled : TextButton.Tonal
                                        isRound: true
                                        horizontalPadding: Tokens.padding.medium
                                        verticalPadding: 4
                                        text: modelData.label
                                        onClicked: card.toggleSlotMod(modelData.mod)
                                    }
                                }

                                IconTextButton {
                                    visible: !card.itemData.isModOnly
                                    type: card.recordingKey ? TextButton.Filled : TextButton.Tonal
                                    isRound: true
                                    horizontalPadding: Tokens.padding.medium
                                    verticalPadding: 4
                                    icon: card.recordingKey ? "radio_button_checked" : "fiber_manual_record"
                                    text: card.recordingKey ? Tr.tr("Press any key… (Esc)") : Tr.tr("Record key")
                                    onClicked: {
                                        card.recordingKey = !card.recordingKey;
                                        if (card.recordingKey)
                                            keyCaptureArea.forceActiveFocus();
                                    }
                                }
                            }

                            // Direct key combo text field
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Tokens.spacing.medium

                                StyledText {
                                    text: card.itemData.isModOnly ? Tr.tr("Modifier prefix:") : Tr.tr("Key combination:")
                                    color: Colours.palette.onSurfaceVariant
                                    font: Tokens.font.label.medium
                                }

                                StyledTextField {
                                    id: bindTextField

                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    Layout.preferredWidth: 0
                                    verticalPadding: Tokens.padding.small
                                    placeholderText: card.itemData.isModOnly ? "e.g. SUPER + ALT" : "e.g. SUPER + Q, CTRL + SUPER + Right, F23"
                                    text: card.currentSlotBind()
                                    onTextEdited: card.setSlotBind(card.activeBindSlot, text)
                                }
                            }

                            // Live keyd [meta] warning inside editor
                            StyledRect {
                                Layout.fillWidth: true
                                visible: Keybinds.isShadowedByKeydMeta(card.currentSlotBind())
                                implicitHeight: metaWarnRow.implicitHeight + Tokens.padding.small * 2
                                radius: Tokens.rounding.small
                                color: Colours.palette.errorContainer

                                RowLayout {
                                    id: metaWarnRow

                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.margins: Tokens.padding.small
                                    spacing: Tokens.spacing.small

                                    MaterialIcon {
                                        text: "warning"
                                        fill: 1
                                        color: Colours.palette.onErrorContainer
                                        fontStyle: Tokens.font.icon.small
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.preferredWidth: 0
                                        wrapMode: Text.WordWrap
                                        text: Tr.tr("Heads up: '%1' is intercepted by your keyd [meta] layer (Left Ctrl + letter sends Ctrl+letter to apps). Add ALT/SHIFT/CTRL, or remove this letter from Keyd [meta] below.").arg(card.currentSlotBind())
                                        color: Colours.palette.onErrorContainer
                                        font: Tokens.font.label.small
                                    }
                                }
                            }

                            // Helper note for live Wayland app global shortcuts
                            StyledText {
                                Layout.fillWidth: true
                                visible: card.itemData.kind === "app_global"
                                wrapMode: Text.WordWrap
                                text: Tr.tr("Saving creates a universal Hyprland hl.bind(..., hl.dsp.global(\"%1\")) rule in hypr-user.lua.").arg(card.itemData.globalId || "")
                                color: Colours.palette.onSurfaceVariant
                                font: Tokens.font.label.small
                            }

                            // Extra fields for Custom & Host binds (comment + action type + target)
                            ColumnLayout {
                                Layout.fillWidth: true
                                visible: card.itemData.kind === "custom"
                                spacing: Tokens.spacing.small

                                Flow {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spacing.extraSmall

                                    Repeater {
                                        model: [
                                            { id: "exec", label: Tr.tr("Shell command") },
                                            { id: "global", label: Tr.tr("Caelestia global") },
                                            { id: "toggle_special", label: Tr.tr("Toggle special WS") },
                                            { id: "move_ws", label: Tr.tr("Move window to WS") },
                                            { id: "lua", label: Tr.tr("Raw Lua") }
                                        ]

                                        delegate: TextButton {
                                            required property var modelData

                                            type: card.editActionType === modelData.id ? TextButton.Filled : TextButton.Tonal
                                            isRound: true
                                            horizontalPadding: Tokens.padding.medium
                                            verticalPadding: 4
                                            text: modelData.label
                                            onClicked: card.editActionType = modelData.id
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spacing.medium

                                    StyledText {
                                        text: card.editActionType === "exec" ? Tr.tr("Command:") : Tr.tr("Target:")
                                        color: Colours.palette.onSurfaceVariant
                                        font: Tokens.font.label.medium
                                    }

                                    StyledTextField {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.preferredWidth: 0
                                        verticalPadding: Tokens.padding.small
                                        placeholderText: card.editActionType === "exec" ? "e.g. foot -e btop" : "e.g. caelestia:launcher"
                                        text: card.editActionTarget
                                        onTextEdited: card.editActionTarget = text
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spacing.medium

                                    StyledText {
                                        text: Tr.tr("Description:")
                                        color: Colours.palette.onSurfaceVariant
                                        font: Tokens.font.label.medium
                                    }

                                    StyledTextField {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.preferredWidth: 0
                                        verticalPadding: Tokens.padding.small
                                        placeholderText: Tr.tr("Comment saved above hl.bind(...)")
                                        text: card.editComment
                                        onTextEdited: card.editComment = text
                                    }
                                }
                            }
                        }

                        // ── KEYD MAPPING EDITOR ─────────────────────────────────
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: card.itemData.kind === "keyd"
                            spacing: Tokens.spacing.small

                            StyledText {
                                Layout.fillWidth: true
                                text: Tr.tr("Section [%1] — %2").arg(card.itemData.keydSection || "").arg(card.itemData.keydSectionTitle || "")
                                color: Colours.palette.primary
                                font: Tokens.font.label.medium
                                elide: Text.ElideRight
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Tokens.spacing.small

                                StyledText {
                                    text: Tr.tr("Key (LHS):")
                                    color: Colours.palette.onSurfaceVariant
                                    font: Tokens.font.label.medium
                                }

                                StyledTextField {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    Layout.preferredWidth: 0
                                    verticalPadding: Tokens.padding.small
                                    placeholderText: "e.g. c, leftcontrol"
                                    text: card.editLhs
                                    onTextEdited: card.editLhs = text
                                }

                                StyledText {
                                    text: "→"
                                    font: Tokens.font.title.medium
                                }

                                StyledText {
                                    text: Tr.tr("Output (RHS):")
                                    color: Colours.palette.onSurfaceVariant
                                    font: Tokens.font.label.medium
                                }

                                StyledTextField {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    Layout.preferredWidth: 0
                                    verticalPadding: Tokens.padding.small
                                    placeholderText: "e.g. C-c, M-v, layer(meta)"
                                    text: card.editRhs
                                    onTextEdited: card.editRhs = text
                                }
                            }
                        }

                        // ── Editor Footer Buttons ───────────────────────────────
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.small

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 0
                                visible: card.itemData.defaultBinds && card.itemData.defaultBinds.length > 0 && card.itemData.kind !== "keyd"
                                text: Tr.tr("Default: %1").arg((card.itemData.defaultBinds || []).join(", "))
                                color: Colours.palette.outline
                                font: Tokens.font.label.small
                                elide: Text.ElideRight
                            }

                            Item {
                                Layout.fillWidth: true
                            }

                            TextButton {
                                type: TextButton.Text
                                isRound: true
                                text: Tr.tr("Cancel")
                                onClicked: card.cancelEditing()
                            }

                            IconTextButton {
                                type: TextButton.Filled
                                isRound: true
                                icon: "check"
                                text: card.itemData.kind === "keyd" ? Tr.tr("Save to Dotfiles") : Tr.tr("Save & Apply Live")
                                disabled: Keybinds.busy
                                onClicked: card.saveChanges()
                            }
                        }
                    }
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    // Component: "+ Add Custom Hyprland Shortcut" Card
    // ════════════════════════════════════════════════════════════════════════════
    component AddCustomBindCard: ConnectedRect {
        id: addCard

        property string newSource: "hypr-user"
        property string newKeyCombo: "SUPER + "
        property string newActionType: "exec"
        property string newActionTarget: ""
        property string newComment: ""
        property bool recordingNewKey: false

        Layout.fillWidth: true
        first: false
        last: true
        color: root.addingCustom ? Colours.layer(Colours.palette.surfaceContainerHigh, 1) : Colours.tPalette.surfaceContainer
        implicitHeight: addCustomCol.implicitHeight + Tokens.padding.medium * 2

        ColumnLayout {
            id: addCustomCol

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Tokens.padding.medium
            anchors.leftMargin: Tokens.padding.largeIncreased
            anchors.rightMargin: Tokens.padding.largeIncreased
            spacing: Tokens.spacing.medium

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: root.addingCustom ? "remove_circle" : "add_circle"
                    color: Colours.palette.primary
                    fontStyle: Tokens.font.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Add custom Hyprland shortcut")
                        font: Tokens.font.body.small
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Create a new hl.bind(...) rule in hypr-user.lua (shared) or hypr-host.lua (this machine)")
                        color: Colours.palette.outline
                        font: Tokens.font.label.small
                        elide: Text.ElideRight
                    }
                }

                IconTextButton {
                    type: root.addingCustom ? TextButton.Tonal : TextButton.Filled
                    isRound: true
                    icon: root.addingCustom ? "close" : "add"
                    text: root.addingCustom ? Tr.tr("Close") : Tr.tr("New shortcut")
                    onClicked: root.addingCustom = !root.addingCustom
                }
            }

            Loader {
                Layout.fillWidth: true
                active: root.addingCustom
                visible: active

                sourceComponent: StyledRect {
                    implicitHeight: newFormCol.implicitHeight + Tokens.padding.large * 2
                    radius: Tokens.rounding.medium
                    color: Colours.tPalette.surfaceContainerLowest

                    Item {
                        id: newKeyCapture

                        focus: addCard.recordingNewKey
                        Keys.onPressed: event => {
                            if (!addCard.recordingNewKey)
                                return;
                            event.accepted = true;
                            const keyName = root.keyEventToHyprKey(event);
                            if (!keyName)
                                return;
                            const mods = [];
                            if (event.modifiers & Qt.ControlModifier)
                                mods.push("CTRL");
                            if (event.modifiers & Qt.MetaModifier)
                                mods.push("SUPER");
                            if (event.modifiers & Qt.AltModifier)
                                mods.push("ALT");
                            if (event.modifiers & Qt.ShiftModifier)
                                mods.push("SHIFT");
                            addCard.newKeyCombo = [...mods, keyName].join(" + ");
                            addCard.recordingNewKey = false;
                        }
                    }

                    ColumnLayout {
                        id: newFormCol

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Tokens.padding.large
                        spacing: Tokens.spacing.small

                        Flow {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.small

                            TextButton {
                                type: addCard.newSource === "hypr-user" ? TextButton.Filled : TextButton.Tonal
                                isRound: true
                                text: Tr.tr("hypr-user.lua (Shared)")
                                onClicked: addCard.newSource = "hypr-user"
                            }

                            TextButton {
                                type: addCard.newSource === "hypr-host" ? TextButton.Filled : TextButton.Tonal
                                isRound: true
                                text: Tr.tr("hypr-host.lua (This machine)")
                                onClicked: addCard.newSource = "hypr-host"
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.small

                            StyledText {
                                text: Tr.tr("Key combination:")
                                color: Colours.palette.onSurfaceVariant
                                font: Tokens.font.label.medium
                            }

                            StyledTextField {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 0
                                verticalPadding: Tokens.padding.small
                                placeholderText: "e.g. SUPER + SHIFT + B, F23"
                                text: addCard.newKeyCombo
                                onTextEdited: addCard.newKeyCombo = text
                            }

                            IconTextButton {
                                type: addCard.recordingNewKey ? TextButton.Filled : TextButton.Tonal
                                isRound: true
                                icon: "fiber_manual_record"
                                text: addCard.recordingNewKey ? Tr.tr("Press key…") : Tr.tr("Record key")
                                onClicked: {
                                    addCard.recordingNewKey = !addCard.recordingNewKey;
                                    if (addCard.recordingNewKey)
                                        newKeyCapture.forceActiveFocus();
                                }
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.extraSmall

                            Repeater {
                                model: [
                                    { id: "exec", label: Tr.tr("Shell command") },
                                    { id: "global", label: Tr.tr("Caelestia global") },
                                    { id: "toggle_special", label: Tr.tr("Toggle special WS") },
                                    { id: "move_ws", label: Tr.tr("Move window to WS") },
                                    { id: "lua", label: Tr.tr("Raw Lua") }
                                ]

                                delegate: TextButton {
                                    required property var modelData

                                    type: addCard.newActionType === modelData.id ? TextButton.Filled : TextButton.Tonal
                                    isRound: true
                                    horizontalPadding: Tokens.padding.medium
                                    verticalPadding: 4
                                    text: modelData.label
                                    onClicked: addCard.newActionType = modelData.id
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.medium

                            StyledText {
                                text: addCard.newActionType === "exec" ? Tr.tr("Command:") : Tr.tr("Target:")
                                color: Colours.palette.onSurfaceVariant
                                font: Tokens.font.label.medium
                            }

                            StyledTextField {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 0
                                verticalPadding: Tokens.padding.small
                                placeholderText: addCard.newActionType === "exec" ? "e.g. foot -e btop" : "e.g. caelestia:launcher"
                                text: addCard.newActionTarget
                                onTextEdited: addCard.newActionTarget = text
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.medium

                            StyledText {
                                text: Tr.tr("Description:")
                                color: Colours.palette.onSurfaceVariant
                                font: Tokens.font.label.medium
                            }

                            StyledTextField {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 0
                                verticalPadding: Tokens.padding.small
                                placeholderText: Tr.tr("Optional description comment")
                                text: addCard.newComment
                                onTextEdited: addCard.newComment = text
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true

                            Item {
                                Layout.fillWidth: true
                            }

                            IconTextButton {
                                type: TextButton.Filled
                                isRound: true
                                icon: "add"
                                text: Tr.tr("Add & Reload Live")
                                disabled: Keybinds.busy || !addCard.newKeyCombo.trim() || !addCard.newActionTarget.trim()
                                onClicked: {
                                    Keybinds.addCustomBind(
                                        addCard.newSource,
                                        addCard.newKeyCombo.trim(),
                                        addCard.newActionType,
                                        addCard.newActionTarget.trim(),
                                        addCard.newComment.trim(),
                                        ""
                                    );
                                    addCard.newActionTarget = "";
                                    addCard.newComment = "";
                                    root.addingCustom = false;
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    // Component: "+ Add Keyd Mapping" Card
    // ════════════════════════════════════════════════════════════════════════════
    component AddKeydBindCard: ConnectedRect {
        id: addKeydCard

        property string newSection: "meta"
        property string newLhs: ""
        property string newRhs: ""

        Layout.fillWidth: true
        first: false
        last: true
        color: root.addingKeyd ? Colours.layer(Colours.palette.surfaceContainerHigh, 1) : Colours.tPalette.surfaceContainer
        implicitHeight: addKeydCol.implicitHeight + Tokens.padding.medium * 2

        ColumnLayout {
            id: addKeydCol

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Tokens.padding.medium
            anchors.leftMargin: Tokens.padding.largeIncreased
            anchors.rightMargin: Tokens.padding.largeIncreased
            spacing: Tokens.spacing.medium

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "add_circle"
                    color: Colours.palette.primary
                    fontStyle: Tokens.font.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 0
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Add keyd layer mapping")
                        font: Tokens.font.body.small
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: Tr.tr("Add a key translation to ~/dotfiles/system/keyd/default.conf")
                        color: Colours.palette.outline
                        font: Tokens.font.label.small
                        elide: Text.ElideRight
                    }
                }

                IconTextButton {
                    type: root.addingKeyd ? TextButton.Tonal : TextButton.Filled
                    isRound: true
                    icon: root.addingKeyd ? "close" : "add"
                    text: root.addingKeyd ? Tr.tr("Close") : Tr.tr("New mapping")
                    onClicked: root.addingKeyd = !root.addingKeyd
                }
            }

            Loader {
                Layout.fillWidth: true
                active: root.addingKeyd
                visible: active

                sourceComponent: StyledRect {
                    implicitHeight: newKeydForm.implicitHeight + Tokens.padding.large * 2
                    radius: Tokens.rounding.medium
                    color: Colours.tPalette.surfaceContainerLowest

                    ColumnLayout {
                        id: newKeydForm

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Tokens.padding.large
                        spacing: Tokens.spacing.small

                        Flow {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.extraSmall

                            Repeater {
                                model: ["meta", "main", "opt_layer:A", "opt_layer+shift", "win_ctrl:C"]

                                delegate: TextButton {
                                    required property string modelData

                                    type: addKeydCard.newSection === modelData ? TextButton.Filled : TextButton.Tonal
                                    isRound: true
                                    horizontalPadding: Tokens.padding.medium
                                    verticalPadding: 4
                                    text: `[${modelData}]`
                                    onClicked: addKeydCard.newSection = modelData
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.small

                            StyledText {
                                text: Tr.tr("Key (LHS):")
                                color: Colours.palette.onSurfaceVariant
                                font: Tokens.font.label.medium
                            }

                            StyledTextField {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 0
                                verticalPadding: Tokens.padding.small
                                placeholderText: "e.g. b"
                                text: addKeydCard.newLhs
                                onTextEdited: addKeydCard.newLhs = text
                            }

                            StyledText {
                                text: "→"
                                font: Tokens.font.title.medium
                            }

                            StyledText {
                                text: Tr.tr("Output (RHS):")
                                color: Colours.palette.onSurfaceVariant
                                font: Tokens.font.label.medium
                            }

                            StyledTextField {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 0
                                verticalPadding: Tokens.padding.small
                                placeholderText: "e.g. C-b"
                                text: addKeydCard.newRhs
                                onTextEdited: addKeydCard.newRhs = text
                            }

                            IconTextButton {
                                type: TextButton.Filled
                                isRound: true
                                icon: "add"
                                text: Tr.tr("Add")
                                disabled: Keybinds.busy || !addKeydCard.newLhs.trim() || !addKeydCard.newRhs.trim()
                                onClicked: {
                                    Keybinds.setKeydBind(
                                        addKeydCard.newSection,
                                        addKeydCard.newLhs.trim(),
                                        addKeydCard.newRhs.trim(),
                                        addKeydCard.newLhs.trim()
                                    );
                                    addKeydCard.newLhs = "";
                                    addKeydCard.newRhs = "";
                                    root.addingKeyd = false;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
