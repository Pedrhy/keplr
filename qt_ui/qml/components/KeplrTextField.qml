import QtQuick
import QtQuick.Templates as T
import KeplrUI

T.TextField {
    id: control
    implicitWidth: 180
    implicitHeight: 30
    leftPadding: 10
    rightPadding: 10
    topPadding: 5
    bottomPadding: 5
    font.pixelSize: 12
    selectByMouse: true

    color: KeplrTheme.textPrimary
    placeholderTextColor: KeplrTheme.textMuted
    selectionColor: Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.35)
    selectedTextColor: color

    Text {
        anchors.fill: parent
        anchors.leftMargin: control.leftPadding
        anchors.rightMargin: control.rightPadding
        verticalAlignment: Text.AlignVCenter
        text: control.placeholderText
        color: KeplrTheme.textMuted
        font: control.font
        elide: Text.ElideRight
        visible: !control.length && !control.preeditText && control.placeholderText.length > 0
    }

    background: Rectangle {
        radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
        color: KeplrTheme.glassSurfaceColor
        border.color: control.activeFocus ? KeplrTheme.accentPrimary : KeplrTheme.glassBorderColor
        border.width: control.activeFocus ? 1.5 : 1
    }
}
