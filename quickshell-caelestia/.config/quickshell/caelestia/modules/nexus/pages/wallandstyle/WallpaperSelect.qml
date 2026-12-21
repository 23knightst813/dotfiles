pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia.Components
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Models
import Caelestia.Scheme
import qs.components
import qs.components.controls
import qs.components.filedialog
import qs.services
import qs.modules.nexus.common

PageBase {
    id: root

    property string searchQuery: ""
    readonly property string selectedColour: colourFilter.selectedColour
    readonly property bool isSearching: searchQuery.length > 0 || selectedColour.length > 0
    property int maxSearchResults: 60

    onSelectedColourChanged: maxSearchResults = 60

    readonly property var searchMatches: {
        if (!isSearching || Wallpapers.model.entries.length === 0)
            return [];
        void WallpaperColours.colourIndex;
        return WallpaperColours.searchWithColour(searchQuery, selectedColour, "");
    }

    title: Tr.tr("Wallpapers")
    isSubPage: true

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.small

        ButtonRow {
            Layout.bottomMargin: Tokens.spacing.medium
            Layout.alignment: Qt.AlignHCenter
            spacing: Tokens.spacing.small

            IconTextButton {
                icon: "photo_library"
                text: Tr.tr("Browse")
                font: Tokens.font.body.large
                isRound: true
                shapeMorph: true
                horizontalPadding: Tokens.padding.extraLarge
                verticalPadding: Tokens.padding.medium
                onClicked: browseDialog.open()

                FileDialog {
                    id: browseDialog

                    title: Tr.tr("Select a wallpaper")
                    filters: FileSystemModel.Images | FileSystemModel.Videos
                    onAccepted: path => {
                        Wallpapers.setWallpaper(path);
                        root.nState.closeSubPage();
                    }
                }
            }

            IconTextButton {
                icon: "shuffle"
                text: Tr.tr("Random")
                font: Tokens.font.body.large
                isRound: true
                shapeMorph: true
                horizontalPadding: Tokens.padding.extraLarge
                verticalPadding: Tokens.padding.medium
                type: IconTextButton.Tonal
                onClicked: {
                    Wallpapers.setRandom();
                    root.nState.closeSubPage();
                }
            }
        }

        WallItem {
            imgHeight: Math.round(width * 0.3)
            radius: Tokens.rounding.extraLarge
            source: Wallpapers.defaultWallpaper()
            text: Tr.tr("Featured wallpaper")
            fillLabel: false
            onClicked: {
                Wallpapers.setWallpaper(Wallpapers.defaultWallpaper());
                root.nState.closeSubPage();
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Tokens.spacing.large
            spacing: Tokens.spacing.small

            StyledText {
                Layout.fillWidth: true
                text: Tr.tr("Local wallpapers")
                font: Tokens.font.title.small
            }

            StyledText {
                visible: root.isSearching
                text: root.searchMatches.length === 1 ? Tr.tr("1 result") : Tr.tr("%1 results").arg(root.searchMatches.length)
                color: Colours.palette.onSurfaceVariant
                font: Tokens.font.body.small
            }
        }

        SearchBar {
            id: searchField

            Layout.fillWidth: true
            visible: Wallpapers.model.entries.length > 0

            placeholderText: Tr.tr("Search by name, category, or colour (e.g. blue, dark, #88c0d0)…")
            font: Tokens.font.body.large

            searchIcon.fontStyle: Tokens.font.icon.medium
            searchIcon.anchors.leftMargin: Tokens.padding.largeIncreased
            clearIcon.font: Tokens.font.icon.medium
            clearIcon.padding: Tokens.padding.extraSmall

            onTextChanged: {
                const trimmed = text.trim();
                if (!trimmed) {
                    searchDebounce.stop();
                    root.searchQuery = "";
                    root.maxSearchResults = 60;
                } else {
                    searchDebounce.restart();
                }
            }

            Keys.onEscapePressed: {
                if (text)
                    clear();
                else if (colourFilter.selectedColour)
                    colourFilter.selectedColour = "";
                else
                    focus = false;
            }

            Timer {
                id: searchDebounce

                interval: 120
                onTriggered: {
                    root.maxSearchResults = 60;
                    root.searchQuery = searchField.text.trim();
                }
            }
        }

        ColourFilterRow {
            id: colourFilter

            Layout.topMargin: Tokens.spacing.extraSmall
            Layout.bottomMargin: Tokens.spacing.small
            visible: Wallpapers.model.entries.length > 0
        }

        GridLayout {
            Layout.fillWidth: true
            visible: localWalls.count > 0

            columns: Config.nexus.wallpapersPerRow
            rowSpacing: Tokens.spacing.medium
            columnSpacing: Tokens.spacing.large

            Repeater {
                id: localWalls

                model: {
                    const list = [];
                    if (root.isSearching) {
                        const matches = root.searchMatches;
                        const limit = Math.min(matches.length, root.maxSearchResults);
                        for (let i = 0; i < limit; i++)
                            list.push(matches[i]);
                    } else {
                        const walls = Wallpapers.model.entries;
                        const baseDir = LibConfig.wallpapersDir;
                        const categories = {};
                        for (const w of walls) {
                            if (w.parentDir !== baseDir) {
                                const category = Wallpapers.categoryFor(w);
                                if (category && (!(category in categories) || categories[category].name.localeCompare(w.name) > 0))
                                    categories[category] = w;
                            } else {
                                list.push(w);
                            }
                        }
                        list.push(...Object.values(categories));
                        list.sort((a, b) => ((a.parentDir === baseDir) - (b.parentDir === baseDir)) || a.name.localeCompare(b.name));
                    }

                    if (list.length > 0) {
                        while (list.length < Config.nexus.wallpapersPerRow)
                            list.push(null);
                    }
                    return list;
                }

                WallItem {
                    required property FileSystemEntry modelData

                    // Empty placeholders for sizing
                    opacity: modelData ? 1 : 0
                    enabled: modelData !== null

                    source: String(modelData?.path ?? "")
                    text: {
                        if (!modelData)
                            return "";

                        if (root.isSearching)
                            return modelData.relativePath;

                        if (modelData.parentDir !== LibConfig.wallpapersDir) {
                            const category = Wallpapers.categoryFor(modelData);
                            return category.slice(0, 1).toUpperCase() + category.slice(1);
                        }
                        return modelData.name;
                    }
                    onClicked: {
                        if (!root.isSearching && modelData.parentDir !== LibConfig.wallpapersDir) {
                            root.nState.selectedWallpaperCategory = Wallpapers.categoryFor(modelData);
                            root.nState.openSubPage(2); // Category page
                        } else {
                            Wallpapers.setWallpaper(modelData.path);
                            root.nState.closeSubPage();
                        }
                    }
                }
            }
        }

        IconTextButton {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: Tokens.spacing.small
            visible: root.isSearching && root.searchMatches.length > root.maxSearchResults

            icon: "expand_more"
            text: Tr.tr("Show more (%1 remaining)").arg(root.searchMatches.length - root.maxSearchResults)
            font: Tokens.font.body.medium
            isRound: true
            shapeMorph: true
            type: IconTextButton.Tonal
            horizontalPadding: Tokens.padding.extraLarge
            verticalPadding: Tokens.padding.medium
            onClicked: root.maxSearchResults += 60
        }

        Loader {
            Layout.fillWidth: true

            asynchronous: true
            active: localWalls.count === 0
            visible: active

            sourceComponent: StyledRect {
                color: Colours.tPalette.surfaceContainer
                radius: Tokens.rounding.extraLarge
                implicitHeight: noWallsLayout.implicitHeight + Tokens.padding.extraExtraLarge * 2

                ColumnLayout {
                    id: noWallsLayout

                    anchors.centerIn: parent
                    spacing: Tokens.spacing.extraSmall

                    MaterialIcon {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.isSearching ? "search_off" : "hide_image"
                        color: Colours.palette.outline
                        fontStyle: Tokens.font.icon.extraLarge
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.isSearching ? Tr.tr("No matching wallpapers found") : Tr.tr("No local wallpapers found")
                        color: Colours.palette.outline
                        font: Tokens.font.title.small
                    }
                }
            }
        }
    }
}
