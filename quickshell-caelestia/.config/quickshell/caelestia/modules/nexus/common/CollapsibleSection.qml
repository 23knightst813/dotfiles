pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.services
import qs.modules.nexus.common

ColumnLayout {
    id: root

    required property string title
    property string description: ""
    property string icon: "keyboard"
    property int itemCount: 0
    property int modifiedCount: 0
    property int conflictCount: 0
    property bool expanded: true
    property bool forceExpanded: false
    readonly property bool effectiveExpanded: expanded || forceExpanded

    default property alias contentData: bodyColumn.data

    signal toggled(newExpanded: bool)

    Layout.fillWidth: true
    spacing: Tokens.spacing.extraSmall / 2

    ConnectedRect {
        id: headerCard

        Layout.fillWidth: true
        first: true
        last: !root.effectiveExpanded
        implicitHeight: headerLayout.implicitHeight + Tokens.padding.large * 2
        color: root.effectiveExpanded ? Colours.layer(Colours.palette.m3surfaceContainerHigh, 2) : Colours.tPalette.m3surfaceContainer

        StateLayer {
            topLeftRadius: headerCard.topLeftRadius
            topRightRadius: headerCard.topRightRadius
            bottomLeftRadius: headerCard.bottomLeftRadius
            bottomRightRadius: headerCard.bottomRightRadius
            onClicked: {
                root.expanded = !root.effectiveExpanded;
                root.toggled(root.expanded);
            }
        }

        RowLayout {
            id: headerLayout

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Tokens.padding.largeIncreased
            anchors.rightMargin: Tokens.padding.largeIncreased
            spacing: Tokens.spacing.medium

            StyledRect {
                implicitWidth: implicitHeight
                implicitHeight: secIcon.implicitHeight + Tokens.padding.small * 2
                radius: Tokens.rounding.full
                color: root.effectiveExpanded ? Colours.palette.m3primaryContainer : Colours.palette.m3secondaryContainer

                MaterialIcon {
                    id: secIcon

                    anchors.centerIn: parent
                    text: root.icon
                    fill: root.effectiveExpanded ? 1 : 0
                    color: root.effectiveExpanded ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSecondaryContainer
                    fontStyle: Tokens.font.icon.medium
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: 0
                spacing: 0

                StyledText {
                    Layout.fillWidth: true
                    text: root.title
                    font: Tokens.font.body.medium
                    elide: Text.ElideRight
                }

                StyledText {
                    Layout.fillWidth: true
                    visible: root.description.length > 0
                    text: root.description
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.label.small
                    elide: Text.ElideRight
                }
            }

            // Conflict badge
            StyledRect {
                visible: root.conflictCount > 0
                implicitWidth: conflictRow.implicitWidth + Tokens.padding.medium * 2
                implicitHeight: conflictRow.implicitHeight + Tokens.padding.extraSmall * 2
                radius: Tokens.rounding.full
                color: Colours.palette.m3errorContainer

                RowLayout {
                    id: conflictRow

                    anchors.centerIn: parent
                    spacing: Tokens.spacing.extraSmall

                    MaterialIcon {
                        text: "warning"
                        fill: 1
                        color: Colours.palette.m3onErrorContainer
                        fontStyle: Tokens.font.icon.small
                    }

                    StyledText {
                        text: root.conflictCount.toString()
                        color: Colours.palette.m3onErrorContainer
                        font: Tokens.font.label.small
                    }
                }
            }

            // Modified count badge
            StyledRect {
                visible: root.modifiedCount > 0
                implicitWidth: modText.implicitWidth + Tokens.padding.medium * 2
                implicitHeight: modText.implicitHeight + Tokens.padding.extraSmall * 2
                radius: Tokens.rounding.full
                color: Colours.palette.m3tertiaryContainer

                StyledText {
                    id: modText

                    anchors.centerIn: parent
                    text: Tr.tr("%1 custom").arg(root.modifiedCount)
                    color: Colours.palette.m3onTertiaryContainer
                    font: Tokens.font.label.small
                }
            }

            // Total item count pill
            StyledRect {
                implicitWidth: countText.implicitWidth + Tokens.padding.medium * 2
                implicitHeight: countText.implicitHeight + Tokens.padding.extraSmall * 2
                radius: Tokens.rounding.full
                color: Colours.palette.m3surfaceContainerHighest

                StyledText {
                    id: countText

                    anchors.centerIn: parent
                    text: root.itemCount.toString()
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.label.small
                }
            }

            MaterialIcon {
                text: "expand_more"
                color: Colours.palette.m3onSurfaceVariant
                fontStyle: Tokens.font.icon.medium
                rotation: root.effectiveExpanded ? 180 : 0

                Behavior on rotation {
                    Anim {}
                }
            }
        }
    }

    ColumnLayout {
        id: bodyColumn

        Layout.fillWidth: true
        visible: root.effectiveExpanded
        spacing: Tokens.spacing.extraSmall / 2
    }
}
