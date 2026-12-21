pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Scheme
import qs.components
import qs.services

RowLayout {
    id: root

    property string selectedColour: ""
    property string hoveredLabel: ""

    readonly property string activeLabel: {
        if (hoveredLabel)
            return hoveredLabel;
        if (selectedColour) {
            for (let i = 0; i < WallpaperColours.colourSwatches.length; i++) {
                if (WallpaperColours.colourSwatches[i].id === selectedColour)
                    return WallpaperColours.colourSwatches[i].label;
            }
        }
        return "";
    }

    Layout.fillWidth: true
    spacing: Tokens.spacing.medium

    Flow {
        Layout.fillWidth: true
        spacing: Tokens.spacing.small

        Repeater {
            model: WallpaperColours.colourSwatches

            StyledRect {
                id: swatch

                required property var modelData
                readonly property bool isSelected: root.selectedColour === modelData.id

                implicitWidth: 26
                implicitHeight: 26
                radius: Tokens.rounding.full
                color: modelData.hex
                border.width: isSelected ? 2 : 1
                border.color: isSelected ? Colours.palette.primary : Qt.alpha(Colours.palette.outline, 0.35)
                scale: isSelected ? 1.12 : (stateLayer.containsMouse ? 1.08 : 1.0)

                Behavior on scale {
                    Anim {
                        type: Anim.FastSpatial
                    }
                }

                Behavior on border.color {
                    CAnim {}
                }

                MaterialIcon {
                    anchors.centerIn: parent
                    text: "check"
                    color: swatch.modelData.darkIcon ? "#1a1c1e" : "#ffffff"
                    fontStyle: Tokens.font.icon.builders.small.weight(Font.Bold).build()
                    opacity: swatch.isSelected ? 1 : 0
                    scale: swatch.isSelected ? 1 : 0.5

                    Behavior on opacity {
                        Anim {
                            type: Anim.FastEffects
                        }
                    }

                    Behavior on scale {
                        Anim {
                            type: Anim.FastSpatial
                        }
                    }
                }

                StateLayer {
                    id: stateLayer

                    radius: Tokens.rounding.full
                    color: swatch.modelData.darkIcon ? "#000000" : "#ffffff"
                    onClicked: root.selectedColour = swatch.isSelected ? "" : swatch.modelData.id
                    onContainsMouseChanged: {
                        if (containsMouse)
                            root.hoveredLabel = swatch.modelData.label;
                        else if (root.hoveredLabel === swatch.modelData.label)
                            root.hoveredLabel = "";
                    }
                }
            }
        }
    }

    StyledText {
        visible: text.length > 0
        text: root.activeLabel ? Tr.tr(root.activeLabel) : (WallpaperColours.colourIndexing ? Tr.tr("Indexing colours…") : "")
        color: Colours.palette.onSurfaceVariant
        font: Tokens.font.label.medium
    }
}
