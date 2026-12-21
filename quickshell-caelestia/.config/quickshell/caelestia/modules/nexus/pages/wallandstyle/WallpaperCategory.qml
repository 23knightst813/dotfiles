pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Models
import Caelestia.Scheme
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus.common

PageBase {
    id: root

    property string searchQuery: ""
    readonly property string selectedColour: colourFilter.selectedColour
    readonly property bool isSearching: searchQuery.length > 0 || selectedColour.length > 0

    title: {
        const c = nState.selectedWallpaperCategory;
        return c.slice(0, 1).toUpperCase() + c.slice(1);
    }
    isSubPage: true

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.medium

        SearchBar {
            id: searchField

            Layout.fillWidth: true

            placeholderText: Tr.tr("Search %1 by name or colour…").arg(root.title)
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
                onTriggered: root.searchQuery = searchField.text.trim()
            }
        }

        ColourFilterRow {
            id: colourFilter

            visible: Wallpapers.model.entries.length > 0
        }

        GridLayout {
            Layout.fillWidth: true
            visible: categoryWalls.count > 0

            columns: Config.nexus.wallpapersPerRow
            rowSpacing: Tokens.spacing.medium
            columnSpacing: Tokens.spacing.large

            Repeater {
                id: categoryWalls

                model: {
                    const category = root.nState.selectedWallpaperCategory;
                    let walls;
                    if (root.isSearching && Wallpapers.model.entries.length > 0) {
                        void WallpaperColours.colourIndex;
                        walls = WallpaperColours.searchWithColour(root.searchQuery, root.selectedColour, category);
                    } else {
                        walls = Wallpapers.model.entries.filter(w => Wallpapers.categoryFor(w) === category).sort((a, b) => a.name.localeCompare(b.name));
                    }
                    if (walls.length > 0) {
                        while (walls.length < Config.nexus.wallpapersPerRow)
                            walls.push(null);
                    }
                    return walls;
                }

                WallItem {
                    required property FileSystemEntry modelData

                    // Empty placeholders for sizing
                    opacity: modelData ? 1 : 0
                    enabled: modelData !== null

                    source: String(modelData?.path ?? "")
                    text: modelData?.name ?? ""
                    onClicked: {
                        Wallpapers.setWallpaper(modelData.path);
                        root.nState.closeSubPage();
                        root.nState.closeSubPage();
                    }
                }
            }
        }

        Loader {
            Layout.fillWidth: true

            asynchronous: true
            active: categoryWalls.count === 0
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
