import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Templates as T
import KeplrUI

T.ComboBox {
    id: control
    implicitWidth: Math.max(114, contentItem.implicitWidth + indicator.width + 24)
    implicitHeight: 28
    focusPolicy: Qt.NoFocus
    hoverEnabled: true

    delegate: ItemDelegate {
        id: itemDel
        width: control.popup.availableWidth > 0 ? control.popup.availableWidth : control.width
        height: 30
        hoverEnabled: true
        highlighted: control.highlightedIndex === index

        contentItem: Text {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            text: control.textRole ? (Array.isArray(control.model) ? modelData[control.textRole] : model[control.textRole]) : modelData
            color: control.currentIndex === index
                ? (KeplrTheme.isLight ? KeplrTheme.accentPrimary : "#FFFFFF")
                : KeplrTheme.textPrimary
            font.pixelSize: 12
            font.weight: control.currentIndex === index ? Font.DemiBold : Font.Normal
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }

        background: Rectangle {
            radius: Math.max(4, KeplrTheme.glassCornerRadius - 3)
            anchors.fill: parent
            anchors.margins: 2
            color: itemDel.highlighted || itemDel.hovered
                ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, KeplrTheme.isLight ? 0.16 : 0.25)
                : (control.currentIndex === index ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.14) : "transparent")
            border.width: control.currentIndex === index ? 1 : 0
            border.color: control.currentIndex === index ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.45) : "transparent"

            Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
        }
    }

    indicator: Text {
        x: control.width - width - 8
        y: control.topPadding + (control.availableHeight - height) / 2
        text: "▾"
        font.pixelSize: 11
        color: KeplrTheme.textSecondary
    }

    contentItem: Text {
        leftPadding: 18
        rightPadding: 18
        text: control.displayText
        font.pixelSize: 12
        color: KeplrTheme.textPrimary
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    background: Rectangle {
        radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
        color: (control.hovered || control.pressed) ? KeplrTheme.rawBgHover : KeplrTheme.glassSurfaceColor
        border.color: control.popup.visible ? KeplrTheme.accentPrimary : KeplrTheme.glassBorderColor
        border.width: 1

        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
    }

    popup: Popup {
        popupType: Popup.Item
        y: control.height + 4
        width: Math.max(control.width, 124)
        topPadding: 5
        bottomPadding: 5
        leftPadding: 4
        rightPadding: 4
        transformOrigin: Popup.Top

        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint }
                NumberAnimation { property: "scale"; from: 0.985; to: 1.0; duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint }
            }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; to: 0.0; duration: KeplrTheme.animFastDuration; easing.type: Easing.InOutCubic }
        }

        contentItem: ListView {
            clip: contentHeight > 240
            implicitHeight: Math.min(240, contentHeight)
            model: control.popup.visible ? control.delegateModel : null
            currentIndex: control.highlightedIndex
            boundsBehavior: Flickable.StopAtBounds
            ScrollIndicator.vertical: ScrollIndicator {}
        }

        background: Rectangle {
            radius: Math.max(6, KeplrTheme.glassCornerRadius - 1)
            color: KeplrTheme.glassElevatedColor
            border.color: KeplrTheme.glassBorderColor
            border.width: 1
        }
    }
}
