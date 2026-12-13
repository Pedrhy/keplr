import QtQuick
import QtQuick.Controls
import KeplrUI

Rectangle {
    id: root
    property bool visibleOverlay: false
    readonly property var st: keplr.stats

    visible: visibleOverlay
    width: 330
    height: col.implicitHeight + 22
    radius: KeplrTheme.glassCornerRadius
    color: KeplrTheme.glassEnabled
        ? KeplrTheme.glassElevatedColor
        : Qt.rgba(KeplrTheme.rawBgElevated.r, KeplrTheme.rawBgElevated.g, KeplrTheme.rawBgElevated.b, 0.88)
    border.color: KeplrTheme.glassBorderColor
    border.width: 1

    Column {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 11
        spacing: 4

        Row {
            width: parent.width
            Text {
                text: "PLAYBACK TELEMETRY"
                color: KeplrTheme.accentPrimary
                font.pixelSize: 10
                font.bold: true
                font.letterSpacing: 1
                width: parent.width - 20
            }
            Text {
                text: "×"
                color: KeplrTheme.textMuted
                font.pixelSize: 14
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.visibleOverlay = false
                }
            }
        }

        Repeater {
            model: [
                { k: "Resolution", v: (st.videoWidth > 0 ? st.videoWidth + "×" + st.videoHeight : "—") + (st.isHdr ? " HDR" : " SDR") },
                { k: "FPS (Src / Out / Disp)", v: (st.sourceFps ? st.sourceFps.toFixed(2) : "—") + " / " + (st.estimatedVfFps ? st.estimatedVfFps.toFixed(2) : "—") + " / " + (st.displayFps ? st.displayFps.toFixed(2) : "—") },
                { k: "Video Codec", v: (st.videoCodec || "—") + (st.videoBitrateKbps > 0 ? " @ " + Math.round(st.videoBitrateKbps) + " kbps" : "") },
                { k: "Audio", v: (st.audioCodec || "—") + (st.audioSampleRate > 0 ? " · " + (st.audioSampleRate / 1000).toFixed(1) + "kHz" : "") + (st.audioChannels ? " · " + st.audioChannels : "") },
                { k: "Decoder / VO", v: (st.hardwareAccelerated ? "HW (" + st.hwdecCurrent + ")" : "Software") + " · " + (st.voName || "libmpv") },
                { k: "Dropped / Total", v: (st.droppedFrames ?? 0) + " / " + (st.totalFrames ?? 0) },
                { k: "Cache", v: Number(st.cacheDurationSec ?? 0).toFixed(1) + "s · " + Number(st.cacheUsedMb ?? 0).toFixed(1) + " MiB" }
            ]
            delegate: Row {
                width: col.width
                Text { text: modelData.k; color: KeplrTheme.textSecondary; font.pixelSize: 11; width: 138 }
                Text { text: modelData.v; color: KeplrTheme.textPrimary; font.pixelSize: 11; font.family: "Consolas"; horizontalAlignment: Text.AlignRight; width: parent.width - 138; elide: Text.ElideRight }
            }
        }
    }
}
