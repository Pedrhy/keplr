import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI
import "../components"

Window {
    id: win
    title: "Media & Codec Information"
    width: 640
    height: 620
    minimumWidth: 500
    minimumHeight: 440
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    onVisibleChanged: if (visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
    Connections {
        target: keplr
        function onThemeChanged() { if (win.visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false) }
    }

    readonly property var pb: keplr.playback
    readonly property var st: keplr.stats

    function buildSummaryText() {
        var lines = [
            "=== GENERAL ===",
            "Title: " + (pb.mediaTitle || "—"),
            "Source: " + (pb.currentPath || "—"),
            "Container: " + (st.containerFormat || "—"),
            "File Size: " + keplr.formatBytes(Number(st.fileSizeBytes ?? 0)),
            "Duration: " + keplr.formatDuration(Number(pb.duration ?? 0)),
            "Position: " + keplr.formatDuration(Number(pb.position ?? 0)),
            "",
            "=== VIDEO ===",
            "Codec: " + (st.videoCodec || "—"),
            "Resolution: " + (st.videoWidth > 0 ? st.videoWidth + "x" + st.videoHeight : "—"),
            "FPS (Source / Output / Display): " + (st.sourceFps ? st.sourceFps.toFixed(3) : "—") + " / " + (st.estimatedVfFps ? st.estimatedVfFps.toFixed(3) : "—") + " / " + (st.displayFps ? st.displayFps.toFixed(2) : "—"),
            "Pixel Format: " + (st.pixelFormat || "—"),
            "Bit Depth: " + (st.videoBitDepth > 0 ? st.videoBitDepth + "-bit" : "—"),
            "Color Space / Primaries / Transfer: " + (st.colorMatrix || "—") + " / " + (st.colorPrimaries || "—") + " / " + (st.gamma || "—"),
            "HDR: " + (st.isHdr ? "Yes (Peak " + Number(st.sigPeak ?? 0).toFixed(2) + ")" : "No (SDR)"),
            "Bitrate: " + (st.videoBitrateKbps > 0 ? Math.round(st.videoBitrateKbps) + " kbps" : "—"),
            "Decoder / Format: " + (st.decoderInfo || "—"),
            "Hardware Acceleration: " + (st.hardwareAccelerated ? st.hwdecCurrent : "Software"),
            "",
            "=== AUDIO ===",
            "Codec: " + (st.audioCodec || "—"),
            "Sample Rate: " + (st.audioSampleRate > 0 ? st.audioSampleRate + " Hz" : "—"),
            "Channels: " + (st.audioChannels || "—"),
            "Sample Format: " + (st.audioFormat || "—"),
            "Bitrate: " + (st.audioBitrateKbps > 0 ? Math.round(st.audioBitrateKbps) + " kbps" : "—"),
            "Active Audio Track: #" + (pb.activeAudioTrack ?? 0),
            "",
            "=== DIAGNOSTICS ===",
            "Dropped / Decoder Dropped / VO Delayed: " + (st.droppedFrames ?? 0) + " / " + (st.decoderDroppedFrames ?? 0) + " / " + (st.voDelayedFrames ?? 0),
            "Frames (Current / Total): " + (st.currentFrame ?? 0) + " / " + (st.totalFrames ?? 0),
            "Video Output: " + (st.voName || "libmpv") + " (" + (st.gpuApi || "opengl") + ")",
            "Demuxer Cache: " + Number(st.cacheDurationSec ?? 0).toFixed(1) + "s (" + Number(st.cacheUsedMb ?? 0).toFixed(1) + " MiB)"
        ]
        return lines.join("\n")
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            Text {
                text: "Media & Codec Information"
                color: keplr.theme.textPrimary ?? "#F4F7FC"
                font.pixelSize: 16
                font.bold: true
                Layout.fillWidth: true
            }
            KeplrButton {
                text: "Copy All Information"
                variant: "primary"
                onClicked: keplr.copyToClipboard(win.buildSummaryText())
            }
        }

        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ColumnLayout {
                width: win.width - 42
                spacing: 12

                Repeater {
                    model: [
                        {
                            section: "General",
                            rows: [
                                ["File / Stream Name", pb.mediaTitle || "—"],
                                ["Path / URL", pb.currentPath || "—"],
                                ["File Size", keplr.formatBytes(Number(st.fileSizeBytes ?? 0))],
                                ["Container Format", st.containerFormat || "—"],
                                ["Duration", keplr.formatDuration(Number(pb.duration ?? 0))],
                                ["Current Position", keplr.formatDuration(Number(pb.position ?? 0))]
                            ]
                        },
                        {
                            section: "Video",
                            rows: [
                                ["Codec", st.videoCodec || "—"],
                                ["Resolution", st.videoWidth > 0 ? st.videoWidth + " × " + st.videoHeight : "—"],
                                ["Frame Rate (Src / Out / Display)", (st.sourceFps ? st.sourceFps.toFixed(3) : "—") + " / " + (st.estimatedVfFps ? st.estimatedVfFps.toFixed(3) : "—") + " / " + (st.displayFps ? st.displayFps.toFixed(2) : "—") + " fps"],
                                ["Pixel Format", st.pixelFormat || "—"],
                                ["Bit Depth", st.videoBitDepth > 0 ? st.videoBitDepth + " bit" : "—"],
                                ["Color Space / Primaries", (st.colorMatrix || "—") + " / " + (st.colorPrimaries || "—")],
                                ["HDR / Transfer", (st.isHdr ? "HDR (" + (st.gamma || "PQ") + ", peak " + Number(st.sigPeak ?? 0).toFixed(2) + ")" : "SDR (" + (st.gamma || "—") + ")")],
                                ["Bitrate", st.videoBitrateKbps > 0 ? Math.round(st.videoBitrateKbps) + " kbps" : "—"],
                                ["Decoder", st.decoderInfo || "—"],
                                ["Hardware Acceleration", st.hardwareAccelerated ? "Active (" + st.hwdecCurrent + ")" : "Software"]
                            ]
                        },
                        {
                            section: "Audio",
                            rows: [
                                ["Codec", st.audioCodec || "—"],
                                ["Sample Rate", st.audioSampleRate > 0 ? st.audioSampleRate + " Hz" : "—"],
                                ["Channel Layout", st.audioChannels || "—"],
                                ["Sample Format", st.audioFormat || "—"],
                                ["Bitrate", st.audioBitrateKbps > 0 ? Math.round(st.audioBitrateKbps) + " kbps" : "—"],
                                ["Selected Audio Track", "#" + (pb.activeAudioTrack ?? 0)]
                            ]
                        },
                        {
                            section: "Subtitles",
                            rows: [
                                ["Available Tracks", String((pb.subtitleTracks ?? []).length)],
                                ["Selected Subtitle Track", pb.subtitlesVisible ? "#" + (pb.activeSubtitleTrack ?? 0) : "Hidden"],
                                ["Track Summary", (pb.subtitleTracks ?? []).map(function(t) { return "#" + t.id + " " + (t.title || t.lang || "Sub") + (t.codec ? " [" + t.codec + "]" : ""); }).join(", ") || "None"]
                            ]
                        },
                        {
                            section: "Playback Diagnostics",
                            rows: [
                                ["Dropped Frames (VO / Decoder)", (st.droppedFrames ?? 0) + " / " + (st.decoderDroppedFrames ?? 0)],
                                ["VO Delayed Frames", String(st.voDelayedFrames ?? 0)],
                                ["Frames (Current / Total)", (st.currentFrame ?? 0) + " / " + (st.totalFrames ?? 0)],
                                ["Rendering Backend", (st.voName || "libmpv") + " (" + (st.gpuApi || "opengl") + ")"],
                                ["Demuxer Cache", Number(st.cacheDurationSec ?? 0).toFixed(1) + " s · " + Number(st.cacheUsedMb ?? 0).toFixed(1) + " MiB" + (st.pausedForCache ? " (Buffering)" : "")]
                            ]
                        }
                    ]

                    delegate: Rectangle {
                        Layout.fillWidth: true
                        height: secCol.implicitHeight + 20
                        radius: KeplrTheme.glassCornerRadius
                        color: KeplrTheme.glassElevatedColor
                        border.color: KeplrTheme.glassBorderColor
                        border.width: 1

                        ColumnLayout {
                            id: secCol
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                            Text {
                                text: modelData.section.toUpperCase()
                                color: keplr.theme.accentPrimary ?? "#3B82F6"
                                font.pixelSize: 11
                                font.bold: true
                                font.letterSpacing: 0.8
                            }

                            Repeater {
                                model: modelData.rows
                                delegate: RowLayout {
                                    Layout.fillWidth: true
                                    Text {
                                        text: modelData[0]
                                        color: keplr.theme.textSecondary ?? "#B2BDD0"
                                        font.pixelSize: 12
                                        Layout.preferredWidth: 210
                                    }
                                    Text {
                                        text: modelData[1]
                                        color: keplr.theme.textPrimary ?? "#F4F7FC"
                                        font.pixelSize: 12
                                        font.family: "Consolas"
                                        wrapMode: Text.WrapAnywhere
                                        Layout.fillWidth: true
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
