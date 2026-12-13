import QtQuick
import QtQuick.Templates as T
import KeplrUI

T.Slider {
    id: control
    implicitWidth: 200
    implicitHeight: control.horizontal ? 24 : 140
    hoverEnabled: true
    focusPolicy: Qt.NoFocus

    background: Item {
        x: control.leftPadding + (control.horizontal ? 0 : (control.availableWidth - width) / 2)
        y: control.topPadding + (control.horizontal ? (control.availableHeight - height) / 2 : 0)
        implicitWidth: control.horizontal ? 200 : 6
        implicitHeight: control.horizontal ? 6 : 140
        width: control.horizontal ? control.availableWidth : implicitWidth
        height: control.horizontal ? implicitHeight : control.availableHeight

        Rectangle {
            id: trackBg
            anchors.fill: parent
            radius: 3
            color: KeplrTheme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(1, 1, 1, 0.14)
            border.color: KeplrTheme.glassBorderColor
            border.width: 1

            Rectangle {
                radius: 3
                color: control.enabled ? KeplrTheme.accentPrimary : KeplrTheme.textMuted
                x: 0
                y: control.horizontal ? 0 : (control.visualPosition * parent.height)
                width: control.horizontal ? (control.visualPosition * parent.width) : parent.width
                height: control.horizontal ? parent.height : ((1.0 - control.visualPosition) * parent.height)
            }
        }
    }

    handle: Rectangle {
        x: control.leftPadding + (control.horizontal
            ? (control.visualPosition * (control.availableWidth - width))
            : (control.availableWidth - width) / 2)
        y: control.topPadding + (control.horizontal
            ? (control.availableHeight - height) / 2
            : (control.visualPosition * (control.availableHeight - height)))
        width: (control.hovered || control.pressed) ? 16 : 14
        height: (control.hovered || control.pressed) ? 16 : 14
        radius: width / 2
        color: control.pressed
            ? KeplrTheme.accentSecondary
            : (control.hovered ? KeplrTheme.accentPrimary : (KeplrTheme.isLight ? "#FFFFFF" : "#F1F5F9"))
        border.width: 2
        border.color: KeplrTheme.accentPrimary
        opacity: control.enabled ? 1.0 : 0.45

        Behavior on width { NumberAnimation { duration: 80 } }
        Behavior on height { NumberAnimation { duration: 80 } }
    }
}
