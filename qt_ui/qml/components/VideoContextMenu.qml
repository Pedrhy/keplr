import QtQuick
import QtQuick.Controls
import KeplrUI

KeplrMenu {
    id: root
    property var pb: keplr.playback
    property bool isFullscreen: false
    property var audioDevices: []

    onAboutToShow: {
        var devs = keplr.invoke("playback.audioDevices")
        root.audioDevices = devs ? devs : []
    }

    signal openFileRequested()
    signal openUrlRequested()
    signal openExternalSubRequested()
    signal openMediaInfoRequested()
    signal openClipStudioRequested()
    signal openIptvRequested()
    signal openPluginRequested(string pluginId)
    signal openLibraryRequested()
    signal openAudioEqRequested()
    signal openPluginsRequested()
    signal openSettingsRequested()
    signal toggleStatsRequested()
    signal toggleFullscreenRequested()

    KeplrMenuItem {
        visible: keplr.activeMediaPluginId !== ""
        text: "← Exit Video & Back to " + keplr.activeMediaPluginName
        onTriggered: keplr.exitPluginMediaToWorkspace()
    }
    KeplrMenuSeparator { visible: keplr.activeMediaPluginId !== "" }
    KeplrMenuItem { text: "Open Media File…"; onTriggered: root.openFileRequested() }
    KeplrMenuItem { text: "Open Network Stream…"; onTriggered: root.openUrlRequested() }
    Repeater {
        model: (keplr.plugins || []).filter(function(p) { return p.manifest && p.manifest.entryQml && p.manifest.entryQml.length > 0 })
        KeplrMenuItem {
            text: "Open " + modelData.manifest.name + "…"
            onTriggered: root.openPluginRequested(modelData.manifest.id)
        }
    }
    KeplrMenuSeparator {}

    KeplrMenu {
        title: "Playback"
        KeplrMenuItem {
            text: pb.playing ? "Pause" : "Play"
            enabled: Boolean(pb.hasMedia)
            onTriggered: keplr.togglePause()
        }
        KeplrMenuItem { text: "Stop"; enabled: Boolean(pb.hasMedia); onTriggered: keplr.stop() }
        KeplrMenuItem { text: "Previous"; onTriggered: keplr.playPrevious() }
        KeplrMenuItem { text: "Next"; onTriggered: keplr.playNext() }
        KeplrMenuSeparator {}

        KeplrMenu {
            title: "Speed (" + Number(pb.speed ?? 1).toFixed(2) + "x)"
            Repeater {
                model: [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0]
                KeplrMenuItem {
                    text: modelData + "x"
                    checkable: true
                    checked: Math.abs(Number(pb.speed ?? 1) - modelData) < 0.02
                    onTriggered: keplr.invoke("playback.setSpeed", { speed: modelData })
                }
            }
        }

        KeplrMenu {
            title: "Seek"
            enabled: Boolean(pb.hasMedia)
            KeplrMenuItem { text: "Backward 30s"; shortcutText: "Ctrl+←"; onTriggered: keplr.seekRelative(-30) }
            KeplrMenuItem { text: "Backward " + keplr.seekStepSeconds + "s"; shortcutText: "←"; onTriggered: keplr.seekRelative(-keplr.seekStepSeconds) }
            KeplrMenuItem { text: "Forward " + keplr.seekStepSeconds + "s"; shortcutText: "→"; onTriggered: keplr.seekRelative(keplr.seekStepSeconds) }
            KeplrMenuItem { text: "Forward 30s"; shortcutText: "Ctrl+→"; onTriggered: keplr.seekRelative(30) }
            KeplrMenuSeparator {}
            KeplrMenuItem { text: "Frame Step Forward"; shortcutText: "."; onTriggered: keplr.invoke("playback.frameStep", { forward: true }) }
            KeplrMenuItem { text: "Frame Step Backward"; shortcutText: ","; onTriggered: keplr.invoke("playback.frameStep", { forward: false }) }
        }

        KeplrMenu {
            title: "Repeat Mode"
            KeplrMenuItem { text: "Repeat Off"; checkable: true; checked: keplr.repeatMode === "off"; onTriggered: keplr.setRepeatMode("off") }
            KeplrMenuItem { text: "Repeat All"; checkable: true; checked: keplr.repeatMode === "all"; onTriggered: keplr.setRepeatMode("all") }
            KeplrMenuItem { text: "Repeat One"; checkable: true; checked: keplr.repeatMode === "one"; onTriggered: keplr.setRepeatMode("one") }
        }

        KeplrMenuItem {
            text: "Shuffle"
            checkable: true
            checked: keplr.shuffle
            onTriggered: keplr.shuffle = !keplr.shuffle
        }
    }

    KeplrMenu {
        title: "Video"
        KeplrMenuItem { text: "Video & Codec Information…"; onTriggered: root.openMediaInfoRequested() }
        KeplrMenuItem { text: "Toggle Playback Telemetry HUD"; onTriggered: root.toggleStatsRequested() }
        KeplrMenuSeparator {}

        KeplrMenu {
            title: "Aspect Ratio"
            Repeater {
                model: ["auto", "16:9", "16:10", "4:3", "21:9", "2.35:1"]
                KeplrMenuItem {
                    text: modelData
                    checkable: true
                    checked: String(pb.aspectRatio ?? "auto") === modelData
                    onTriggered: keplr.invoke("playback.setVideoAdjust", { aspectRatio: modelData })
                }
            }
        }

        KeplrMenu {
            title: "Rotation"
            Repeater {
                model: [0, 90, 180, 270]
                KeplrMenuItem {
                    text: modelData + "°"
                    checkable: true
                    checked: Number(pb.rotation ?? 0) === modelData
                    onTriggered: keplr.invoke("playback.setVideoAdjust", { rotation: modelData })
                }
            }
        }

        KeplrMenu {
            title: "Crop"
            KeplrMenuItem { text: "None"; onTriggered: keplr.invoke("playback.setVideoAdjust", { crop: "none" }) }
            KeplrMenuItem { text: "16:9 Center"; onTriggered: keplr.invoke("playback.setVideoAdjust", { crop: "ih*16/9:ih" }) }
            KeplrMenuItem { text: "2.35:1 Cinema"; onTriggered: keplr.invoke("playback.setVideoAdjust", { crop: "iw:iw/2.35" }) }
        }

        KeplrMenu {
            title: "Deinterlacing"
            Repeater {
                model: ["auto", "yes", "no"]
                KeplrMenuItem {
                    text: modelData.toUpperCase()
                    checkable: true
                    checked: String(pb.deinterlace ?? "auto") === modelData
                    onTriggered: keplr.invoke("playback.setVideoAdjust", { deinterlace: modelData })
                }
            }
        }

        KeplrMenu {
            title: "Video Filters"
            KeplrMenuItem { text: "Clear Video Filters"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "" }) }
            KeplrMenuItem { text: "Horizontal Mirror (hflip)"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "hflip" }) }
            KeplrMenuItem { text: "Vertical Flip (vflip)"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "vflip" }) }
            KeplrMenuItem { text: "Sharpen (unsharp)"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "unsharp" }) }
        }

        KeplrMenuItem {
            text: "HDR Passthrough"
            checkable: true
            checked: Boolean(keplr.settings["video.hdrPassthrough"] ?? false)
            onTriggered: keplr.setSetting("video.hdrPassthrough", !Boolean(keplr.settings["video.hdrPassthrough"] ?? false))
        }

        KeplrMenuItem {
            text: "Take Screenshot"
            enabled: Boolean(pb.hasMedia)
            onTriggered: keplr.triggerShortcutAction("video.screenshot")
        }

        KeplrMenuItem {
            text: root.isFullscreen ? "Exit Fullscreen" : "Fullscreen"
            onTriggered: root.toggleFullscreenRequested()
        }
    }

    KeplrMenu {
        title: "Audio"
        KeplrMenu {
            title: "Audio Track"
            enabled: (pb.audioTracks ?? []).length > 0
            Repeater {
                model: pb.audioTracks ?? []
                KeplrMenuItem {
                    text: "#" + modelData.id + " " + (modelData.title || modelData.lang || "Audio") + (modelData.codec ? " (" + modelData.codec + ")" : "")
                    checkable: true
                    checked: Number(pb.activeAudioTrack) === Number(modelData.id)
                    onTriggered: keplr.invoke("playback.setAudioTrack", { id: modelData.id })
                }
            }
        }
        KeplrMenu {
            title: "Audio Device"
            Repeater {
                model: root.audioDevices
                KeplrMenuItem {
                    text: modelData.description || modelData.name || "Default"
                    checkable: true
                    checked: String(keplr.settings["audio.device"] ?? "auto") === String(modelData.name)
                    onTriggered: keplr.invoke("playback.setAudioDevice", { device: modelData.name })
                }
            }
        }
        KeplrMenu {
            title: "Audio Delay (" + Math.round(Number(pb.audioDelay ?? 0) * 1000) + " ms)"
            KeplrMenuItem { text: "-100 ms"; onTriggered: keplr.invoke("playback.setDelays", { audioDelay: Number(pb.audioDelay ?? 0) - 0.1 }) }
            KeplrMenuItem { text: "Reset (0 ms)"; onTriggered: keplr.invoke("playback.setDelays", { audioDelay: 0.0 }) }
            KeplrMenuItem { text: "+100 ms"; onTriggered: keplr.invoke("playback.setDelays", { audioDelay: Number(pb.audioDelay ?? 0) + 0.1 }) }
        }
        KeplrMenu {
            title: "Audio Filters"
            KeplrMenuItem {
                text: "Loudness Normalization"
                checkable: true
                checked: Boolean(keplr.settings["audio.normalize"] ?? false)
                onTriggered: {
                    var next = !Boolean(keplr.settings["audio.normalize"] ?? false)
                    keplr.setSetting("audio.normalize", next)
                    keplr.invoke("playback.setMpvProperty", { name: "af", value: next ? "loudnorm" : "" })
                }
            }
            KeplrMenuItem { text: "Night Mode (Dynamic Compression)"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "af", value: "acompressor" }) }
            KeplrMenuItem { text: "Clear Audio Filters"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "af", value: "" }) }
        }
        KeplrMenuItem {
            text: pb.muted ? "Unmute" : "Mute"
            onTriggered: keplr.toggleMute()
        }
        KeplrMenuItem { text: "Equalizer & Visualizer…"; onTriggered: root.openAudioEqRequested() }
    }

    KeplrMenu {
        title: "Subtitles"
        KeplrMenuItem {
            text: "Show Subtitles"
            shortcutText: "Shift+V"
            checkable: true
            checked: Boolean(pb.subtitlesVisible)
            onTriggered: keplr.invoke("playback.setSubtitlesVisible", { visible: !Boolean(pb.subtitlesVisible) })
        }
        KeplrMenu {
            title: "Subtitle Track"
            enabled: (pb.subtitleTracks ?? []).length > 0
            Repeater {
                model: pb.subtitleTracks ?? []
                KeplrMenuItem {
                    text: "#" + modelData.id + " " + (modelData.title || modelData.lang || "Track")
                    checkable: true
                    checked: Number(pb.activeSubtitleTrack) === Number(modelData.id)
                    onTriggered: {
                        keplr.invoke("playback.setSubtitleTrack", { id: modelData.id })
                        keplr.invoke("playback.setSubtitlesVisible", { visible: true })
                    }
                }
            }
        }
        KeplrMenuItem { text: "Load External Subtitle…"; onTriggered: root.openExternalSubRequested() }
        KeplrMenu {
            title: "Subtitle Delay (" + Math.round(Number(pb.subtitleDelay ?? 0) * 1000) + " ms)"
            KeplrMenuItem { text: "-250 ms"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: Number(pb.subtitleDelay ?? 0) - 0.25 }) }
            KeplrMenuItem { text: "-100 ms"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: Number(pb.subtitleDelay ?? 0) - 0.1 }) }
            KeplrMenuItem { text: "Reset (0 ms)"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: 0.0 }) }
            KeplrMenuItem { text: "+100 ms"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: Number(pb.subtitleDelay ?? 0) + 0.1 }) }
            KeplrMenuItem { text: "+250 ms"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: Number(pb.subtitleDelay ?? 0) + 0.25 }) }
        }
        KeplrMenu {
            title: "Subtitle Scale (" + Number(keplr.settings["subtitles.scalePercent"] ?? 100) + "%)"
            Repeater {
                model: [50, 75, 100, 125, 150, 200]
                KeplrMenuItem {
                    text: modelData + "%"
                    checkable: true
                    checked: Math.round(Number(keplr.settings["subtitles.scalePercent"] ?? 100)) === modelData
                    onTriggered: keplr.setSetting("subtitles.scalePercent", modelData)
                }
            }
        }
        KeplrMenu {
            title: "Subtitle Font Size (" + Number(keplr.settings["subtitles.fontSize"] ?? 42) + " px)"
            Repeater {
                model: [28, 34, 42, 50, 58]
                KeplrMenuItem {
                    text: modelData + " px"
                    checkable: true
                    checked: Number(keplr.settings["subtitles.fontSize"] ?? 42) === modelData
                    onTriggered: keplr.setSetting("subtitles.fontSize", modelData)
                }
            }
        }
        KeplrMenu {
            title: "Subtitle Font"
            Repeater {
                model: ["Segoe UI", "Noto Sans", "Arial", "Consolas"]
                KeplrMenuItem {
                    text: modelData
                    checkable: true
                    checked: String(keplr.settings["subtitles.fontFamily"] ?? "Segoe UI") === modelData
                    onTriggered: keplr.setSetting("subtitles.fontFamily", modelData)
                }
            }
        }
        KeplrMenu {
            title: "Subtitle Position"
            KeplrMenuItem { text: "Bottom (100)"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-pos", value: "100" }) }
            KeplrMenuItem { text: "Raised (88)"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-pos", value: "88" }) }
            KeplrMenuItem { text: "Top (12)"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-pos", value: "12" }) }
        }
        KeplrMenu {
            title: "Subtitle Color"
            KeplrMenuItem { text: "White"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-color", value: "#FFFFFFFF" }) }
            KeplrMenuItem { text: "Warm Yellow"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-color", value: "#FFFFE066" }) }
            KeplrMenuItem { text: "Cyan"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-color", value: "#FF67E8F9" }) }
        }
    }

    KeplrMenu {
        title: "Interface"
        KeplrMenuItem {
            text: keplr.playlistVisible ? "Hide Playlist Sidebar" : "Show Playlist Sidebar"
            onTriggered: keplr.playlistVisible = !keplr.playlistVisible
        }
        KeplrMenu {
            title: "Interface Mode"
            KeplrMenuItem { text: "Standard Mode"; checkable: true; checked: keplr.interfaceMode === "standard"; onTriggered: keplr.interfaceMode = "standard" }
            KeplrMenuItem { text: "Minimal Mode"; checkable: true; checked: keplr.interfaceMode === "minimal"; onTriggered: keplr.interfaceMode = "minimal" }
        }
        KeplrMenuItem { text: "Playback Telemetry HUD"; shortcutText: "I"; onTriggered: root.toggleStatsRequested() }
        KeplrMenuItem {
            text: "Always on Top"
            checkable: true
            checked: keplr.alwaysOnTop
            onTriggered: keplr.alwaysOnTop = !keplr.alwaysOnTop
        }
        KeplrMenuItem {
            text: keplr.pipActive ? "Exit Picture-in-Picture" : "Picture-in-Picture"
            shortcutText: "Ctrl+Shift+P"
            checkable: true
            checked: keplr.pipActive
            onTriggered: keplr.pipActive = !keplr.pipActive
        }
        KeplrMenuItem {
            text: root.isFullscreen ? "Exit Fullscreen" : "Fullscreen"
            shortcutText: "F / F11"
            onTriggered: root.toggleFullscreenRequested()
        }
    }

    KeplrMenuSeparator {}
    KeplrMenuItem { text: "Take Screenshot"; enabled: Boolean(pb.hasMedia); onTriggered: keplr.triggerShortcutAction("video.screenshot") }
    KeplrMenuItem { text: "Video & Codec Information…"; onTriggered: root.openMediaInfoRequested() }
    KeplrMenuItem { text: "Settings…"; onTriggered: root.openSettingsRequested() }
}
