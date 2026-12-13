import QtQuick

Canvas {
    id: root
    property string name: "play"
    property color iconColor: "#F4F7FC"
    property real size: 16
    implicitWidth: size
    implicitHeight: size
    width: size
    height: size

    onNameChanged: requestPaint()
    onIconColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        ctx.strokeStyle = iconColor
        ctx.fillStyle = iconColor
        ctx.lineWidth = Math.max(1.5, width * 0.09)
        ctx.lineCap = "round"
        ctx.lineJoin = "round"

        var s = Math.min(width, height)
        var u = s / 24.0

        if (name === "play") {
            ctx.beginPath()
            ctx.moveTo(7 * u, 4 * u)
            ctx.lineTo(20 * u, 12 * u)
            ctx.lineTo(7 * u, 20 * u)
            ctx.closePath()
            ctx.fill()
        } else if (name === "pause") {
            ctx.fillRect(6 * u, 4 * u, 4 * u, 16 * u)
            ctx.fillRect(14 * u, 4 * u, 4 * u, 16 * u)
        } else if (name === "stop") {
            ctx.fillRect(6 * u, 6 * u, 12 * u, 12 * u)
        } else if (name === "prev") {
            ctx.beginPath()
            ctx.moveTo(19 * u, 5 * u)
            ctx.lineTo(9 * u, 12 * u)
            ctx.lineTo(19 * u, 19 * u)
            ctx.closePath()
            ctx.fill()
            ctx.beginPath()
            ctx.moveTo(5 * u, 5 * u)
            ctx.lineTo(5 * u, 19 * u)
            ctx.stroke()
        } else if (name === "next") {
            ctx.beginPath()
            ctx.moveTo(5 * u, 5 * u)
            ctx.lineTo(15 * u, 12 * u)
            ctx.lineTo(5 * u, 19 * u)
            ctx.closePath()
            ctx.fill()
            ctx.beginPath()
            ctx.moveTo(19 * u, 5 * u)
            ctx.lineTo(19 * u, 19 * u)
            ctx.stroke()
        } else if (name === "volume" || name === "mute") {
            ctx.beginPath()
            ctx.moveTo(3 * u, 9 * u)
            ctx.lineTo(7 * u, 9 * u)
            ctx.lineTo(12 * u, 5 * u)
            ctx.lineTo(12 * u, 19 * u)
            ctx.lineTo(7 * u, 15 * u)
            ctx.lineTo(3 * u, 15 * u)
            ctx.closePath()
            ctx.stroke()
            if (name === "volume") {
                ctx.beginPath()
                ctx.arc(13 * u, 12 * u, 4 * u, -0.7, 0.7)
                ctx.stroke()
                ctx.beginPath()
                ctx.arc(13 * u, 12 * u, 7.5 * u, -0.7, 0.7)
                ctx.stroke()
            } else {
                ctx.beginPath()
                ctx.moveTo(16 * u, 9 * u); ctx.lineTo(21 * u, 15 * u)
                ctx.moveTo(21 * u, 9 * u); ctx.lineTo(16 * u, 15 * u)
                ctx.stroke()
            }
        } else if (name === "repeat" || name === "repeatOne") {
            ctx.beginPath()
            ctx.moveTo(4 * u, 11 * u)
            ctx.lineTo(4 * u, 7 * u)
            ctx.lineTo(19 * u, 7 * u)
            ctx.moveTo(16 * u, 4 * u); ctx.lineTo(19 * u, 7 * u); ctx.lineTo(16 * u, 10 * u)
            ctx.moveTo(20 * u, 13 * u)
            ctx.lineTo(20 * u, 17 * u)
            ctx.lineTo(5 * u, 17 * u)
            ctx.moveTo(8 * u, 14 * u); ctx.lineTo(5 * u, 17 * u); ctx.lineTo(8 * u, 20 * u)
            ctx.stroke()
            if (name === "repeatOne") {
                ctx.font = "bold " + Math.round(9 * u) + "px sans-serif"
                ctx.fillText("1", 10 * u, 15 * u)
            }
        } else if (name === "playlist") {
            ctx.beginPath()
            ctx.moveTo(8 * u, 6 * u); ctx.lineTo(20 * u, 6 * u)
            ctx.moveTo(8 * u, 12 * u); ctx.lineTo(20 * u, 12 * u)
            ctx.moveTo(8 * u, 18 * u); ctx.lineTo(20 * u, 18 * u)
            ctx.stroke()
            ctx.fillRect(3.5 * u, 5 * u, 2 * u, 2 * u)
            ctx.fillRect(3.5 * u, 11 * u, 2 * u, 2 * u)
            ctx.fillRect(3.5 * u, 17 * u, 2 * u, 2 * u)
        } else if (name === "fullscreen") {
            ctx.beginPath()
            ctx.moveTo(4 * u, 9 * u); ctx.lineTo(4 * u, 4 * u); ctx.lineTo(9 * u, 4 * u)
            ctx.moveTo(15 * u, 4 * u); ctx.lineTo(20 * u, 4 * u); ctx.lineTo(20 * u, 9 * u)
            ctx.moveTo(20 * u, 15 * u); ctx.lineTo(20 * u, 20 * u); ctx.lineTo(15 * u, 20 * u)
            ctx.moveTo(9 * u, 20 * u); ctx.lineTo(4 * u, 20 * u); ctx.lineTo(4 * u, 15 * u)
            ctx.stroke()
        } else if (name === "fullscreenExit") {
            ctx.beginPath()
            ctx.moveTo(9 * u, 4 * u); ctx.lineTo(9 * u, 9 * u); ctx.lineTo(4 * u, 9 * u)
            ctx.moveTo(15 * u, 4 * u); ctx.lineTo(15 * u, 9 * u); ctx.lineTo(20 * u, 9 * u)
            ctx.moveTo(20 * u, 15 * u); ctx.lineTo(15 * u, 15 * u); ctx.lineTo(15 * u, 20 * u)
            ctx.moveTo(4 * u, 15 * u); ctx.lineTo(9 * u, 15 * u); ctx.lineTo(9 * u, 20 * u)
            ctx.stroke()
        } else if (name === "seekBack") {
            ctx.beginPath()
            ctx.moveTo(12 * u, 6 * u); ctx.lineTo(5 * u, 12 * u); ctx.lineTo(12 * u, 18 * u)
            ctx.moveTo(19 * u, 6 * u); ctx.lineTo(12 * u, 12 * u); ctx.lineTo(19 * u, 18 * u)
            ctx.stroke()
        } else if (name === "seekFwd") {
            ctx.beginPath()
            ctx.moveTo(5 * u, 6 * u); ctx.lineTo(12 * u, 12 * u); ctx.lineTo(5 * u, 18 * u)
            ctx.moveTo(12 * u, 6 * u); ctx.lineTo(19 * u, 12 * u); ctx.lineTo(12 * u, 18 * u)
            ctx.stroke()
        } else if (name === "chevronLeft") {
            ctx.beginPath()
            ctx.moveTo(15 * u, 6 * u)
            ctx.lineTo(9 * u, 12 * u)
            ctx.lineTo(15 * u, 18 * u)
            ctx.stroke()
        } else if (name === "minimize") {
            ctx.beginPath()
            ctx.moveTo(5 * u, 13 * u); ctx.lineTo(19 * u, 13 * u)
            ctx.stroke()
        } else if (name === "maximize") {
            ctx.strokeRect(5.5 * u, 5.5 * u, 13 * u, 13 * u)
        } else if (name === "restore") {
            ctx.strokeRect(5 * u, 8 * u, 10.5 * u, 10.5 * u)
            ctx.beginPath()
            ctx.moveTo(8.5 * u, 8 * u); ctx.lineTo(8.5 * u, 5 * u)
            ctx.lineTo(19 * u, 5 * u); ctx.lineTo(19 * u, 15.5 * u); ctx.lineTo(15.5 * u, 15.5 * u)
            ctx.stroke()
        } else if (name === "pip") {
            ctx.strokeRect(2.5 * u, 4.5 * u, 19 * u, 15 * u)
            ctx.fillRect(12 * u, 11 * u, 7.5 * u, 6 * u)
        } else if (name === "folder") {
            ctx.beginPath()
            ctx.moveTo(3 * u, 6 * u); ctx.lineTo(9 * u, 6 * u); ctx.lineTo(11 * u, 8.5 * u)
            ctx.lineTo(21 * u, 8.5 * u); ctx.lineTo(21 * u, 19 * u); ctx.lineTo(3 * u, 19 * u)
            ctx.closePath()
            ctx.stroke()
        } else if (name === "close") {
            ctx.beginPath()
            ctx.moveTo(6 * u, 6 * u); ctx.lineTo(18 * u, 18 * u)
            ctx.moveTo(18 * u, 6 * u); ctx.lineTo(6 * u, 18 * u)
            ctx.stroke()
        } else if (name === "settings" || name === "menu") {
            ctx.beginPath()
            ctx.moveTo(4 * u, 7 * u); ctx.lineTo(20 * u, 7 * u)
            ctx.moveTo(4 * u, 12 * u); ctx.lineTo(20 * u, 12 * u)
            ctx.moveTo(4 * u, 17 * u); ctx.lineTo(20 * u, 17 * u)
            ctx.stroke()
        } else if (name === "heart") {
            ctx.beginPath()
            ctx.moveTo(12 * u, 20 * u)
            ctx.bezierCurveTo(4 * u, 14 * u, 3 * u, 7 * u, 7.5 * u, 5 * u)
            ctx.bezierCurveTo(10 * u, 4 * u, 12 * u, 7 * u, 12 * u, 7 * u)
            ctx.bezierCurveTo(12 * u, 7 * u, 14 * u, 4 * u, 16.5 * u, 5 * u)
            ctx.bezierCurveTo(21 * u, 7 * u, 20 * u, 14 * u, 12 * u, 20 * u)
            ctx.stroke()
        } else if (name === "info") {
            ctx.beginPath()
            ctx.arc(12 * u, 12 * u, 9 * u, 0, Math.PI * 2)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(12 * u, 11 * u); ctx.lineTo(12 * u, 17 * u)
            ctx.stroke()
            ctx.fillRect(11.2 * u, 7 * u, 1.6 * u, 1.8 * u)
        } else if (name === "audioTrack") {
            ctx.beginPath()
            ctx.arc(7.5 * u, 17.5 * u, 2.5 * u, 0, Math.PI * 2)
            ctx.arc(16.5 * u, 15.5 * u, 2.5 * u, 0, Math.PI * 2)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(10 * u, 17.5 * u); ctx.lineTo(10 * u, 6 * u); ctx.lineTo(19 * u, 4.5 * u); ctx.lineTo(19 * u, 15.5 * u)
            ctx.stroke()
        } else if (name === "subtitles") {
            ctx.strokeRect(3 * u, 5 * u, 18 * u, 14 * u)
            ctx.beginPath()
            ctx.moveTo(6 * u, 11 * u); ctx.lineTo(13 * u, 11 * u)
            ctx.moveTo(15 * u, 11 * u); ctx.lineTo(18 * u, 11 * u)
            ctx.moveTo(6 * u, 15 * u); ctx.lineTo(9.5 * u, 15 * u)
            ctx.moveTo(11.5 * u, 15 * u); ctx.lineTo(18 * u, 15 * u)
            ctx.stroke()
        } else if (name === "videoTune") {
            ctx.beginPath()
            ctx.moveTo(4 * u, 7 * u); ctx.lineTo(20 * u, 7 * u)
            ctx.moveTo(4 * u, 12 * u); ctx.lineTo(20 * u, 12 * u)
            ctx.moveTo(4 * u, 17 * u); ctx.lineTo(20 * u, 17 * u)
            ctx.stroke()
            ctx.fillRect(8 * u, 5 * u, 3 * u, 4 * u)
            ctx.fillRect(14 * u, 10 * u, 3 * u, 4 * u)
            ctx.fillRect(7 * u, 15 * u, 3 * u, 4 * u)
        } else if (name === "pin") {
            ctx.beginPath()
            ctx.moveTo(8 * u, 4 * u); ctx.lineTo(16 * u, 4 * u)
            ctx.lineTo(15 * u, 10 * u); ctx.lineTo(18 * u, 13 * u); ctx.lineTo(6 * u, 13 * u); ctx.lineTo(9 * u, 10 * u)
            ctx.closePath()
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(12 * u, 13 * u); ctx.lineTo(12 * u, 21 * u)
            ctx.stroke()
        } else if (name === "more") {
            ctx.fillRect(4.5 * u, 10.5 * u, 3 * u, 3 * u)
            ctx.fillRect(10.5 * u, 10.5 * u, 3 * u, 3 * u)
            ctx.fillRect(16.5 * u, 10.5 * u, 3 * u, 3 * u)
        } else if (name === "jellyfin") {
            // Layered media-hub prism silhouette
            ctx.beginPath()
            ctx.moveTo(12 * u, 3.5 * u)
            ctx.bezierCurveTo(16.2 * u, 3.5 * u, 20.5 * u, 15.2 * u, 18.8 * u, 18.5 * u)
            ctx.bezierCurveTo(17.1 * u, 21.0 * u, 6.9 * u, 21.0 * u, 5.2 * u, 18.5 * u)
            ctx.bezierCurveTo(3.5 * u, 15.2 * u, 7.8 * u, 3.5 * u, 12 * u, 3.5 * u)
            ctx.closePath()
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(10.2 * u, 9.5 * u)
            ctx.lineTo(15.4 * u, 12.6 * u)
            ctx.lineTo(10.2 * u, 15.7 * u)
            ctx.closePath()
            ctx.fill()
        } else if (name === "search") {
            ctx.beginPath()
            ctx.arc(10.5 * u, 10.5 * u, 6 * u, 0, Math.PI * 2)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(15 * u, 15 * u)
            ctx.lineTo(20 * u, 20 * u)
            ctx.stroke()
        } else if (name === "check") {
            ctx.beginPath()
            ctx.moveTo(5 * u, 12.5 * u)
            ctx.lineTo(9.5 * u, 17 * u)
            ctx.lineTo(19 * u, 7 * u)
            ctx.stroke()
        }
    }
}
