import QtQuick
import QtQuick.Templates as T
import KeplrUI

T.MenuSeparator {
    id: control
    implicitWidth: 220
    implicitHeight: 9
    padding: 0
    topPadding: 4
    bottomPadding: 4
    leftPadding: 10
    rightPadding: 10

    background: Item {}

    contentItem: Rectangle {
        implicitWidth: parent.width
        implicitHeight: 1
        color: KeplrTheme.glassBorderColor
    }
}
