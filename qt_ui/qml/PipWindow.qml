import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Keplr 1.0
import "components"

Window {
    id: pipWin
    title: "Keplr PiP"
    width: Number(keplr.settings["pip.width"] ?? 440)
    height: Number(keplr.settings["pip.height"] ?? 250)
    minimumWidth: 260
    minimumHeight: 155
    color: "#000000"
    flags: Qt.Window | Qt.FramelessWindowHint | (Boolean(keplr.settings["pip.alwaysOnTop"] ?? true) ? Qt.WindowStaysOnTopHint : 0)

    onClosing: keplr.pipActive = false

    onVisibleChanged: {
        if (visible) {
            windowFx.setAlwaysOnTop(pipWin, Boolean(keplr.settings["pip.alwaysOnTop"] ?? true))
        }
    }

    readonly property var pb: keplr.playback

    MpvVideoItem {
        id: pipMpv
        anchors.fill: parent
        backend: keplr
        active: pipWin.visible && keplr.pipActive
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        property point clickPos: Qt.point(0, 0)
        onPressed: function(mouse) {
            clickPos = Qt.point(mouse.x, mouse.y)
        }
        onPositionChanged: function(mouse) {
            if (pressed) {
                pipWin.x += mouse.x - clickPos.x
                pipWin.y += mouse.y - clickPos.y
            }
        }
        onDoubleClicked: keplr.pipActive = false
    }

    // Top bar
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 34
        color: Qt.rgba(0.04, 0.05, 0.08, 0.78)
        visible: hoverArea.containsMouse || !Boolean(pb.playing)

        RowLayout {
            anchors.fill: parent
            anchors.margins: 6
            Text {
                text: pb.mediaTitle || "Keplr PiP"
                color: "#F8FAFC"
                font.pixelSize: 12
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            ToolButton {
                width: 24; height: 24
                ToolTip.visible: hovered; ToolTip.text: "Return to Main Window"
                onClicked: keplr.pipActive = false
                contentItem: KeplrIcon { anchors.centerIn: parent; name: "fullscreen"; size: 12; iconColor: "#FFFFFF" }
            }
            ToolButton {
                width: 24; height: 24
                ToolTip.visible: hovered; ToolTip.text: "Close PiP"
                onClicked: keplr.pipActive = false
                contentItem: KeplrIcon { anchors.centerIn: parent; name: "close"; size: 12; iconColor: "#FFFFFF" }
            }
        }
    }

    // Bottom mini transport
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 54
        color: Qt.rgba(0.04, 0.05, 0.08, 0.78)
        visible: hoverArea.containsMouse || !Boolean(pb.playing)

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 6
            spacing: 2
            TimelineBar {
                Layout.fillWidth: true
                position: Number(pb.position ?? 0)
                duration: Number(pb.duration ?? 0)
                seekable: Boolean(pb.seekable)
                hasMedia: Boolean(pb.hasMedia)
                mediaSource: ""
            }
            RowLayout {
                Layout.fillWidth: true
                ToolButton {
                    width: 26; height: 24
                    onClicked: keplr.togglePause()
                    contentItem: KeplrIcon { anchors.centerIn: parent; name: pb.playing ? "pause" : "play"; size: 13; iconColor: "#FFFFFF" }
                }
                Text {
                    text: keplr.formatDuration(Number(pb.position ?? 0)) + " / " + keplr.formatDuration(Number(pb.duration ?? 0))
                    color: "#CBD5E1"
                    font.pixelSize: 11
                    font.family: "Consolas"
                    Layout.fillWidth: true
                }
                ToolButton {
                    width: 24; height: 24
                    onClicked: keplr.toggleMute()
                    contentItem: KeplrIcon { anchors.centerIn: parent; name: pb.muted ? "mute" : "volume"; size: 12; iconColor: "#FFFFFF" }
                }
            }
        }
    }
}
