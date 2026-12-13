pragma Singleton
import QtQuick

QtObject {
    id: root

    readonly property var th: (typeof keplr !== "undefined" && keplr && keplr.theme) ? keplr.theme : ({})
    readonly property bool glassEnabled: Boolean(th.glassEnabled ?? false)
    readonly property bool isLight: Boolean(th.isLight ?? false)
    readonly property int blurIntensity: Number(th.blurIntensity ?? 28)
    readonly property int glassCornerRadius: Number(th.cornerRadius ?? 10)
    readonly property int cornerRadius: glassCornerRadius
    readonly property bool animationsEnabled: {
        var s = (typeof keplr !== "undefined" && keplr && keplr.settings) ? keplr.settings : ({})
        return s["appearance.animationsEnabled"] === undefined ? true : Boolean(s["appearance.animationsEnabled"])
    }
    readonly property int animDuration: animationsEnabled ? 290 : 0
    readonly property int animFastDuration: animationsEnabled ? 210 : 0
    readonly property int animCollapseDuration: animationsEnabled ? 580 : 0

    // Transparency 0% = fully opaque (alpha 1.0); 62% = default glass (alpha 0.38); 100% = max glass translucency (alpha 0.15)
    readonly property int transparencyPercent: {
        if (!glassEnabled) return 0
        if (th.transparencyPercent !== undefined && th.transparencyPercent !== null) {
            return Math.max(0, Math.min(100, Math.round(Number(th.transparencyPercent))))
        }
        var alpha = Math.max(0.15, Math.min(1.0, Number(th.panelOpacity ?? 0.38)))
        return Math.max(0, Math.min(100, Math.round((1.0 - alpha) * 100)))
    }

    readonly property real effectiveAlpha: Math.max(0.15, Math.min(1.0, 1.0 - (transparencyPercent / 100.0)))
    readonly property real panelOpacity: effectiveAlpha

    readonly property color rawBgBase: Qt.color(th.bgBase ?? (isLight ? "#F3F5F9" : "#111214"))
    readonly property color rawBgElevated: Qt.color(th.bgElevated ?? (isLight ? "#FFFFFF" : "#18191C"))
    readonly property color rawBgSurface: Qt.color(th.bgSurface ?? (isLight ? "#EAEFF6" : "#202226"))
    readonly property color rawBgHover: Qt.color(th.bgHover ?? (isLight ? "#DCE3F0" : "#2A2D33"))
    readonly property color rawBorder: Qt.color(th.border ?? (isLight ? "#CCD6E5" : "#2E3138"))

    readonly property color textPrimary: Qt.color(th.textPrimary ?? (isLight ? "#0F172A" : "#F3F4F6"))
    readonly property color textSecondary: Qt.color(th.textSecondary ?? (isLight ? "#334155" : "#9CA3AF"))
    readonly property color textMuted: Qt.color(th.textMuted ?? (isLight ? "#64748B" : "#6B7280"))
    readonly property color accentPrimary: Qt.color(th.accentPrimary ?? "#3B82F6")
    readonly property color accentSecondary: Qt.color(th.accentSecondary ?? "#60A5FA")
    readonly property color gradientStart: Qt.color(th.gradientStart ?? (th.accentPrimary ?? "#3B82F6"))
    readonly property color gradientEnd: Qt.color(th.gradientEnd ?? (th.accentSecondary ?? "#60A5FA"))

    readonly property color glassBaseColor: Qt.rgba(
        rawBgBase.r, rawBgBase.g, rawBgBase.b,
        glassEnabled ? effectiveAlpha : 1.0
    )

    readonly property color glassSurfaceColor: Qt.rgba(
        rawBgSurface.r, rawBgSurface.g, rawBgSurface.b,
        glassEnabled ? effectiveAlpha : 1.0
    )

    readonly property color glassElevatedColor: Qt.rgba(
        rawBgElevated.r, rawBgElevated.g, rawBgElevated.b,
        glassEnabled ? effectiveAlpha : 1.0
    )

    readonly property color glassBorderColor: glassEnabled
        ? (isLight ? Qt.rgba(1, 1, 1, 0.72) : Qt.rgba(1, 1, 1, 0.22))
        : rawBorder

    readonly property color glassHighlightColor: glassEnabled
        ? (isLight ? Qt.rgba(1, 1, 1, 0.92) : Qt.rgba(1, 1, 1, 0.26))
        : Qt.rgba(0, 0, 0, 0)
}
