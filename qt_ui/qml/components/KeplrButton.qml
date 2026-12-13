import QtQuick
import QtQuick.Templates as T
import KeplrUI

T.Button {
    id: control
    property string variant: "surface" // surface | ghost | primary
    property int radiusOverride: -1

    implicitWidth: Math.max(30, contentItem.implicitWidth + leftPadding + rightPadding)
    implicitHeight: Math.max(28, contentItem.implicitHeight + topPadding + bottomPadding)
    leftPadding: 11
    rightPadding: 11
    topPadding: 5
    bottomPadding: 5
    focusPolicy: Qt.NoFocus
    hoverEnabled: true

    readonly property color accentCol: KeplrTheme.accentPrimary

    background: Rectangle {
        radius: control.radiusOverride >= 0 ? control.radiusOverride : Math.max(6, KeplrTheme.glassCornerRadius - 2)
        color: {
            if (!control.enabled) return Qt.rgba(0.5, 0.5, 0.5, 0.08)
            if (variant === "primary") {
                return control.down ? Qt.darker(accentCol, 1.15)
                     : control.hovered ? Qt.lighter(accentCol, 1.1)
                     : accentCol
            }
            if (control.checked) {
                return Qt.rgba(accentCol.r, accentCol.g, accentCol.b, KeplrTheme.isLight ? 0.22 : 0.42)
            }
            if (variant === "ghost") {
                return control.down ? KeplrTheme.rawBgHover
                     : control.hovered ? Qt.rgba(KeplrTheme.isLight ? 0 : 1, KeplrTheme.isLight ? 0 : 1, KeplrTheme.isLight ? 0 : 1, KeplrTheme.isLight ? 0.07 : 0.12)
                     : "transparent"
            }
            if (control.down || control.hovered) return KeplrTheme.rawBgHover
            return KeplrTheme.glassSurfaceColor
        }
        border.width: variant === "ghost" && !control.hovered && !control.checked ? 0 : 1
        border.color: control.checked ? accentCol : KeplrTheme.glassBorderColor

        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
    }

    scale: control.down ? 0.97 : 1.0
    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }

    contentItem: Text {
        text: control.text
        font.pixelSize: 12
        font.weight: (variant === "primary" || control.checked) ? Font.DemiBold : Font.Normal
        color: {
            if (!control.enabled) return KeplrTheme.textMuted
            if (variant === "primary") return "#FFFFFF"
            if (control.checked) return KeplrTheme.isLight ? Qt.darker(accentCol, 1.35) : "#FFFFFF"
            return KeplrTheme.textPrimary
        }
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
