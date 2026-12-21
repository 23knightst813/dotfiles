import QtQuick
import Quickshell
import Quickshell.Widgets
import Caelestia.Config
import Caelestia.Scheme
import qs.components
import qs.services
import qs.modules.launcher.services

Item {
    id: root

    required property Games.Game modelData
    required property var list

    readonly property string iconSource: root.modelData?.iconName ? Quickshell.iconPath(root.modelData.iconName, "") : ""

    implicitHeight: Tokens.sizes.launcher.itemHeight

    anchors.left: parent?.left
    anchors.right: parent?.right

    StateLayer {
        id: stateLayer

        radius: Tokens.rounding.large
        onClicked: root.modelData?.onClicked(root.list)
    }

    Item {
        anchors.fill: parent
        anchors.leftMargin: Tokens.padding.medium
        anchors.rightMargin: Tokens.padding.medium
        anchors.margins: Tokens.padding.small

        ClipRect {
            id: artworkBox

            anchors.verticalCenter: parent.verticalCenter
            implicitHeight: parent.height * 0.8
            implicitWidth: Math.round(implicitHeight * 1.6)
            radius: Tokens.rounding.small
            color: Colours.palette.surfaceContainerHigh

            Image {
                id: artwork

                anchors.fill: parent
                source: root.modelData?.image ?? ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                smooth: true
                mipmap: true
                visible: Boolean(root.modelData?.image) && status !== Image.Error
            }

            IconImage {
                anchors.centerIn: parent
                implicitSize: parent.height * 0.78
                asynchronous: true
                source: root.iconSource
                visible: !artwork.visible && root.iconSource.length > 0
            }

            MaterialIcon {
                anchors.centerIn: parent
                text: "sports_esports"
                color: Colours.palette.onSurfaceVariant
                fontStyle: Tokens.font.icon.large
                visible: !artwork.visible && root.iconSource.length === 0
            }
        }

        Column {
            anchors.left: artworkBox.right
            anchors.leftMargin: Tokens.spacing.medium
            anchors.right: playIcon.left
            anchors.rightMargin: Tokens.spacing.small
            anchors.verticalCenter: parent.verticalCenter
            spacing: 0

            StyledText {
                text: root.modelData?.name ?? ""
                font: Tokens.font.body.medium
                elide: Text.ElideRight
                anchors.left: parent.left
                anchors.right: parent.right
            }

            StyledText {
                text: root.modelData?.source ?? ""
                font: Tokens.font.body.small
                color: Colours.palette.outline
                elide: Text.ElideRight
                anchors.left: parent.left
                anchors.right: parent.right
            }
        }

        MaterialIcon {
            id: playIcon

            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: "play_arrow"
            color: Colours.palette.onSurfaceVariant
            fontStyle: Tokens.font.icon.large
            opacity: stateLayer.containsMouse ? 1 : 0.45

            Behavior on opacity {
                Anim {
                    type: Anim.DefaultEffects
                }
            }
        }
    }
}
