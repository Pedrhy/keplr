import QtQuick
import KeplrUI

Item {
    id: root
    objectName: "timelineBar"
    implicitHeight: 22

    property real position: 0
    property real duration: 0
    property bool seekable: false
    property bool hasMedia: false
    property string mediaSource: ""
    property color accentStart: "#3B82F6"
    property color accentEnd: "#60A5FA"
    property color trackBg: "#2A2D33"
    property color textColor: "#F3F4F6"
    property color surfaceBg: "#18191C"
    property color borderColor: "#2E3138"

    // Prevents backend time-pos updates from fighting user drag
    property bool dragging: false
    property real dragRatio: 0.0
    property bool settling: false

    // Hover preview state
    property bool hovering: false
    property real hoverRatio: 0.0
    property real hoverSeconds: 0.0

    readonly property real displayRatio: {
        if (dragging || settling) return dragRatio
        if (duration <= 0) return 0
        return Math.max(0, Math.min(1, position / duration))
    }

    Timer {
        id: settleTimer
        interval: 160
        repeat: false
        onTriggered: root.settling = false
    }

    Timer {
        id: dragSeekThrottle
        interval: 45
        repeat: false
        property real pendingSec: -1
        onTriggered: {
            if (pendingSec >= 0) {
                keplr.seekAbsolute(pendingSec)
                pendingSec = -1
            }
        }
    }

    // Hover Thumbnail Preview Popup
    Rectangle {
        id: previewPopup
        visible: root.hovering && root.hasMedia && root.duration > 0
        width: thumbImg.visible ? 172 : 78
        height: thumbImg.visible ? 124 : 30
        radius: KeplrTheme.glassCornerRadius
        color: KeplrTheme.glassElevatedColor
        border.color: KeplrTheme.glassBorderColor
        border.width: 1
        x: Math.max(0, Math.min(root.width - width, root.hoverRatio * root.width - width / 2))
        y: -height - 10
        z: 50

        Column {
            anchors.fill: parent
            anchors.margins: 5
            spacing: 4

            Image {
                id: thumbImg
                visible: status === Image.Ready && !root.mediaSource.startsWith("http") && !root.mediaSource.startsWith("rtsp")
                width: parent.width
                height: 92
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: true
                source: {
                    if (!root.hovering || !root.hasMedia || root.duration <= 0) return ""
                    if (root.mediaSource.startsWith("http") || root.mediaSource.startsWith("rtsp")) return ""
                    var bucket = Math.floor(root.hoverSeconds / 2) * 2
                    return "image://thumbnails/" + encodeURIComponent(root.mediaSource) + "?t=" + bucket
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: keplr.formatDuration(root.hoverSeconds)
                color: root.textColor
                font.pixelSize: 11
                font.family: "Consolas"
                font.bold: true
            }
        }
    }

    // Track Background
    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: root.hovering || root.dragging ? 7 : 5
        radius: height / 2
        color: root.trackBg

        Behavior on height { NumberAnimation { duration: 90 } }

        // Progress Fill
        Rectangle {
            height: parent.height
            width: Math.max(0, Math.min(parent.width, root.displayRatio * parent.width))
            radius: parent.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: root.accentStart }
                GradientStop { position: 1.0; color: root.accentEnd }
            }
        }
    }

    // Scrubber Handle
    Rectangle {
        id: handle
        visible: root.hasMedia
        width: root.dragging ? 16 : (root.hovering ? 14 : 10)
        height: width
        radius: width / 2
        color: "#FFFFFF"
        border.color: root.accentStart
        border.width: 2
        anchors.verticalCenter: parent.verticalCenter
        x: Math.max(0, Math.min(root.width - width, root.displayRatio * root.width - width / 2))

        Behavior on width { NumberAnimation { duration: 90 } }
    }

    // Mouse Interaction (never steals keyboard focus -> prevents arrow-key conflicts)
    MouseArea {
        id: mouseArea
        objectName: "timelineMouseArea"
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.hasMedia && root.duration > 0
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

        function ratioFromX(mx) {
            return Math.max(0, Math.min(1, mx / Math.max(1, width)))
        }

        onEntered: root.hovering = true
        onExited: {
            root.hovering = false
        }

        onPositionChanged: function(mouse) {
            var r = ratioFromX(mouse.x)
            root.hoverRatio = r
            root.hoverSeconds = r * root.duration
            if (pressed) {
                root.dragRatio = r
                dragSeekThrottle.pendingSec = r * root.duration
                if (!dragSeekThrottle.running) {
                    dragSeekThrottle.start()
                }
            }
        }

        onPressed: function(mouse) {
            if (mouse.button !== Qt.LeftButton) return
            root.dragging = true
            root.settling = false
            settleTimer.stop()
            var r = ratioFromX(mouse.x)
            root.dragRatio = r
            root.hoverRatio = r
            root.hoverSeconds = r * root.duration
            keplr.seekAbsolute(r * root.duration)
        }

        onReleased: function(mouse) {
            if (mouse.button !== Qt.LeftButton) return
            dragSeekThrottle.stop()
            var r = ratioFromX(mouse.x)
            root.dragRatio = r
            root.dragging = false
            root.settling = true
            keplr.seekAbsolute(r * root.duration)
            settleTimer.restart()
        }
    }
}
