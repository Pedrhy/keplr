import QtQuick
import QtQuick.Effects
import KeplrUI

/**
 * @brief Global Liquid Glass surface:
 *  - Uses KeplrTheme shared surface tokens (glassSurfaceColor, glassElevatedColor,
 *    glassBorderColor, glassHighlightColor, glassCornerRadius, effectiveAlpha)
 *  - Renders live GPU frosted-glass backdrop blur when backdropSource is provided
 *  - Maintains crisp 1px specular top highlight rim & readable high-contrast layering
 */
Item {
    id: root
    property Item backdropSource: null
    property bool glassEnabled: KeplrTheme.glassEnabled
    property bool isLight: KeplrTheme.isLight
    property color baseColor: KeplrTheme.rawBgElevated
    property real panelOpacity: KeplrTheme.effectiveAlpha
    property int blurIntensity: KeplrTheme.blurIntensity
    property int cornerRadius: KeplrTheme.glassCornerRadius
    property color borderColor: KeplrTheme.glassBorderColor
    property color highlightColor: KeplrTheme.glassHighlightColor
    property bool showBorder: true
    property bool showTopHighlight: false
    property bool enableLiveBlur: glassEnabled && backdropSource !== null && blurIntensity > 0 && visible

    // GPU Backdrop Blur Layer (layer-enabled Item mask + maskThresholdMin:0.5 + autoPaddingEnabled:false guarantees crisp rounded corners)
    Item {
        id: blurCornerMask
        anchors.fill: parent
        visible: false
        layer.enabled: root.enableLiveBlur && root.cornerRadius > 0
        layer.smooth: true
        Rectangle {
            anchors.fill: parent
            radius: root.cornerRadius
            color: "#FFFFFF"
        }
    }

    Item {
        id: blurClip
        anchors.fill: parent
        clip: true
        visible: root.enableLiveBlur

        ShaderEffectSource {
            id: backdropSample
            anchors.fill: parent
            sourceItem: root.backdropSource
            live: root.enableLiveBlur
            hideSource: false
            smooth: true
            sourceRect: {
                if (!root.enableLiveBlur || !root.backdropSource) return Qt.rect(0, 0, 1, 1)
                var pt = root.mapToItem(root.backdropSource, 0, 0)
                var sx = Math.max(0, Math.min(pt.x, Math.max(0, root.backdropSource.width - 1)))
                var sy = Math.max(0, Math.min(pt.y, Math.max(0, root.backdropSource.height - 1)))
                return Qt.rect(
                    sx,
                    sy,
                    Math.max(1, Math.min(root.width, root.backdropSource.width - sx)),
                    Math.max(1, Math.min(root.height, root.backdropSource.height - sy))
                )
            }
            visible: false
        }

        MultiEffect {
            anchors.fill: parent
            source: backdropSample
            autoPaddingEnabled: false
            blurEnabled: true
            blurMax: 48
            blur: Math.max(0.05, Math.min(1.0, root.blurIntensity / 42.0))
            saturation: root.isLight ? 0.18 : 0.26
            brightness: root.isLight ? 0.08 : -0.06
            maskEnabled: root.cornerRadius > 0
            maskSource: blurCornerMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 0.3
        }
    }

    // Translucent Glass Tint + Directional Sheen + Soft Border
    Rectangle {
        anchors.fill: parent
        radius: root.cornerRadius
        gradient: Gradient {
            GradientStop {
                position: 0.0
                color: {
                    var a = root.glassEnabled ? Math.max(0.15, Math.min(1.0, root.panelOpacity * 0.94)) : 1.0
                    return Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, a)
                }
            }
            GradientStop {
                position: 1.0
                color: {
                    var a = root.glassEnabled ? Math.max(0.15, Math.min(1.0, root.panelOpacity)) : 1.0
                    return Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, a)
                }
            }
        }
        border.width: root.showBorder ? 1 : 0
        border.color: root.showBorder ? (root.glassEnabled ? KeplrTheme.glassBorderColor : root.borderColor) : "transparent"

        // Subtle inner 1px specular reflection at the top edge
        Rectangle {
            visible: root.glassEnabled && root.showTopHighlight
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 1
            height: 1
            radius: parent.radius
            color: root.highlightColor
        }
    }
}
