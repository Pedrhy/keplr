import QtQuick
import QtQuick.Templates as T
import KeplrUI

T.CheckBox {
    id: control
    implicitWidth: contentItem.implicitWidth + indicator.width + spacing + leftPadding + rightPadding
    implicitHeight: Math.max(24, contentItem.implicitHeight + topPadding + bottomPadding)
    spacing: 8
    padding: 2
    hoverEnabled: true
    focusPolicy: Qt.NoFocus

    indicator: Rectangle {
        implicitWidth: 18
        implicitHeight: 18
        x: control.leftPadding
        y: parent.height / 2 - height / 2
        radius: 5
        color: control.checked
            ? KeplrTheme.accentPrimary
            : (control.hovered ? KeplrTheme.rawBgHover : KeplrTheme.glassSurfaceColor)
        border.width: 1
        border.color: control.checked || control.hovered ? KeplrTheme.accentPrimary : KeplrTheme.glassBorderColor

        Text {
            anchors.centerIn: parent
            visible: control.checked
            text: "✓"
            font.pixelSize: 12
            font.bold: true
            color: "#FFFFFF"
        }
    }

    contentItem: Text {
        text: control.text
        font.pixelSize: 12
        color: control.enabled ? KeplrTheme.textPrimary : KeplrTheme.textMuted
        verticalAlignment: Text.AlignVCenter
        leftPadding: control.indicator.width + control.spacing
        elide: Text.ElideRight
    }
}
