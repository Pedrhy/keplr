import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import KeplrUI

T.MenuItem {
    id: control
    property string shortcutText: ""
    implicitWidth: Math.max(236, contentRow.implicitWidth + 24)
    implicitHeight: 32
    hoverEnabled: true

    readonly property color hoverTint: KeplrTheme.isLight
        ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.16)
        : Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.24)
    readonly property color pressTint: KeplrTheme.isLight
        ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.28)
        : Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.38)
    readonly property color itemTextCol: !control.enabled
        ? KeplrTheme.textMuted
        : KeplrTheme.textPrimary

    background: Rectangle {
        anchors.fill: parent
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        anchors.topMargin: 1
        anchors.bottomMargin: 1
        radius: Math.max(4, KeplrTheme.glassCornerRadius - 2)
        color: !control.enabled ? "transparent"
             : control.down ? control.pressTint
             : (control.highlighted || control.hovered) ? control.hoverTint
             : "transparent"
        border.width: (control.highlighted || control.hovered) && control.enabled ? 1 : 0
        border.color: Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, KeplrTheme.isLight ? 0.35 : 0.45)

        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
        Behavior on border.color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
    }

    indicator: Item { visible: false; width: 0; height: 0 }
    arrow: Item { visible: false; width: 0; height: 0 }

    contentItem: RowLayout {
        id: contentRow
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        spacing: 6

        // Fixed left icon/checkmark slot so checkable & action items (e.g. Fullscreen) align identically
        Item {
            Layout.preferredWidth: 18
            Layout.preferredHeight: 18
            Layout.alignment: Qt.AlignVCenter

            Text {
                anchors.centerIn: parent
                visible: control.checkable && control.checked
                text: "✓"
                font.pixelSize: 12
                font.bold: true
                color: KeplrTheme.accentPrimary
            }
        }

        // Left-aligned label
        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            horizontalAlignment: Text.AlignLeft
            text: control.text
            color: control.itemTextCol
            font.pixelSize: 12
            font.weight: (control.checkable && control.checked) ? Font.DemiBold : Font.Normal
            elide: Text.ElideRight
        }

        // Optional right-aligned shortcut label
        Text {
            visible: control.shortcutText.length > 0 && control.subMenu === null
            Layout.alignment: Qt.AlignVCenter
            horizontalAlignment: Text.AlignRight
            text: control.shortcutText
            color: KeplrTheme.textMuted
            font.pixelSize: 11
            font.family: "Consolas"
        }

        // Right-aligned submenu chevron
        Text {
            visible: control.subMenu !== null
            Layout.preferredWidth: 14
            Layout.alignment: Qt.AlignVCenter
            horizontalAlignment: Text.AlignRight
            text: "›"
            font.pixelSize: 15
            font.bold: true
            color: (control.highlighted || control.hovered) ? control.itemTextCol : KeplrTheme.textSecondary
        }
    }
}
