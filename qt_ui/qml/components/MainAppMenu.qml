import QtQuick
import QtQuick.Controls
import KeplrUI

KeplrMenu {
    id: root
    property var pb: keplr.playback
    property bool isFullscreen: false

    signal openFileRequested()
    signal openUrlRequested()
    signal openMediaInfoRequested()
    signal openClipStudioRequested()
    signal openIptvRequested()
    signal openPluginRequested(string pluginId)
    signal openLibraryRequested()
    signal openAudioEqRequested()
    signal openPluginsRequested()
    signal openSettingsRequested()
    signal openAboutRequested()
    signal toggleStatsRequested()
    signal toggleFullscreenRequested()

    KeplrMenuItem { text: "Open Media File…"; shortcutText: "Ctrl+O"; onTriggered: root.openFileRequested() }
    KeplrMenuItem { text: "Open Network Stream…"; shortcutText: "Ctrl+U"; onTriggered: root.openUrlRequested() }
    KeplrMenuSeparator {}

    KeplrMenu {
        title: "Playback"
        KeplrMenuItem {
            text: pb.playing ? "Pause" : "Play"
            enabled: Boolean(pb.hasMedia)
            onTriggered: keplr.togglePause()
        }
        KeplrMenuItem { text: "Stop"; enabled: Boolean(pb.hasMedia); onTriggered: keplr.stop() }
        KeplrMenuItem { text: "Previous Track"; onTriggered: keplr.playPrevious() }
        KeplrMenuItem { text: "Next Track"; onTriggered: keplr.playNext() }
        KeplrMenuSeparator {}
        KeplrMenu {
            title: "Repeat Mode"
            KeplrMenuItem { text: "Repeat Off"; checkable: true; checked: keplr.repeatMode === "off"; onTriggered: keplr.setRepeatMode("off") }
            KeplrMenuItem { text: "Repeat All"; checkable: true; checked: keplr.repeatMode === "all"; onTriggered: keplr.setRepeatMode("all") }
            KeplrMenuItem { text: "Repeat One"; checkable: true; checked: keplr.repeatMode === "one"; onTriggered: keplr.setRepeatMode("one") }
        }
        KeplrMenuItem {
            text: "Shuffle Queue"
            checkable: true
            checked: keplr.shuffle
            onTriggered: keplr.shuffle = !keplr.shuffle
        }
    }

    KeplrMenu {
        title: "Playlist"
        KeplrMenuItem {
            text: keplr.playlistVisible ? "Hide Playlist Sidebar" : "Show Playlist Sidebar"
            onTriggered: keplr.playlistVisible = !keplr.playlistVisible
        }
        KeplrMenuItem {
            text: keplr.sidebarSide === "left" ? "Dock Playlist on Right" : "Dock Playlist on Left"
            onTriggered: keplr.sidebarSide = (keplr.sidebarSide === "left" ? "right" : "left")
        }
    }

    KeplrMenu {
        title: "Themes"
        Repeater {
            model: keplr.themes
            KeplrMenuItem {
                text: modelData.name
                checkable: true
                checked: keplr.theme.id === modelData.id
                onTriggered: keplr.applyTheme(modelData.id)
            }
        }
    }

    KeplrMenu {
        title: "Interface Mode"
        KeplrMenuItem {
            text: "Standard Mode"
            checkable: true
            checked: keplr.interfaceMode === "standard"
            onTriggered: keplr.interfaceMode = "standard"
        }
        KeplrMenuItem {
            text: "Minimal Mode"
            checkable: true
            checked: keplr.interfaceMode === "minimal"
            onTriggered: keplr.interfaceMode = "minimal"
        }
        KeplrMenuSeparator {}
        KeplrMenuItem {
            text: "Picture-in-Picture"
            shortcutText: "Ctrl+Shift+P"
            checkable: true
            checked: keplr.pipActive
            onTriggered: keplr.pipActive = !keplr.pipActive
        }
        KeplrMenuItem {
            text: "Always on Top"
            checkable: true
            checked: keplr.alwaysOnTop
            onTriggered: keplr.alwaysOnTop = !keplr.alwaysOnTop
        }
        KeplrMenuItem {
            text: root.isFullscreen ? "Exit Fullscreen" : "Fullscreen"
            shortcutText: "F / F11"
            onTriggered: root.toggleFullscreenRequested()
        }
    }

    KeplrMenu {
        title: "Workspaces / Tools"
        KeplrMenuItem { text: "Media & Codec Information…"; onTriggered: root.openMediaInfoRequested() }
        KeplrMenuItem { text: "Playback Telemetry HUD"; onTriggered: root.toggleStatsRequested() }
        KeplrMenuSeparator {}
        KeplrMenuItem { text: "Clipping & Recording Studio…"; onTriggered: root.openClipStudioRequested() }
        KeplrMenuItem { text: "IPTV & EPG Guide…"; onTriggered: root.openIptvRequested() }
        KeplrMenuItem { text: "Media Library…"; onTriggered: root.openLibraryRequested() }
        KeplrMenuItem { text: "Audio Equalizer & Visualizer…"; onTriggered: root.openAudioEqRequested() }
        KeplrMenuItem { text: "Plugin Manager…"; onTriggered: root.openPluginsRequested() }
        KeplrMenuSeparator {
            visible: pluginUiRepeater.count > 0
        }
        Repeater {
            id: pluginUiRepeater
            model: (keplr.plugins || []).filter(function(p) { return p.manifest && p.manifest.entryQml && p.manifest.entryQml.length > 0 })
            KeplrMenuItem {
                text: modelData.manifest.name + "…"
                onTriggered: root.openPluginRequested(modelData.manifest.id)
            }
        }
    }

    KeplrMenuSeparator {}
    KeplrMenuItem { text: "Settings…"; onTriggered: root.openSettingsRequested() }
    KeplrMenuItem { text: "About Keplr"; onTriggered: root.openAboutRequested() }
}
