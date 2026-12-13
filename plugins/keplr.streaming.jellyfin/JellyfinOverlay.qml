import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI

Item {
    id: overlayRoot
    objectName: "jellyfinOverlay"

    property var pluginApi: null

    readonly property var session: pluginApi ? pluginApi.getSharedState() : null
    readonly property double posSec: Number(keplr.playback.position ?? 0)
    readonly property double durSec: Number(keplr.playback.duration ?? 0)
    readonly property bool isPlaying: Boolean(keplr.playback.playing)
    readonly property bool hasMedia: Boolean(keplr.playback.hasMedia)

    property string dismissedSegmentKey: ""
    property bool upNextDismissed: false
    property var activeSegment: null
    property double lastKnownPos: 0
    onPosSecChanged: { if (hasMedia && posSec > 0.2) lastKnownPos = posSec }

    function authHeaders() {
        if (!session) return ({})
        var dev = String(session.deviceId || "keplr-desktop-jf").replace(/"/g, "")
        var auth = 'MediaBrowser Client="Keplr", Device="Keplr Desktop", DeviceId="' + dev + '", Version="1.1.0", Token="' + String(session.accessToken || "").replace(/"/g, "") + '"'
        return {
            "Authorization": auth,
            "X-Emby-Authorization": auth,
            "X-Emby-Token": String(session.accessToken || "")
        }
    }

    function report(action, posOverride) {
        if (!pluginApi || !session || !session.itemId) return
        var ep = action === "start" ? "/Sessions/Playing" : (action === "stop" ? "/Sessions/Playing/Stopped" : "/Sessions/Playing/Progress")
        pluginApi.httpRequest({
            method: "POST",
            url: session.serverUrl + ep,
            headers: authHeaders(),
            body: {
                ItemId: session.itemId,
                MediaSourceId: session.mediaSourceId || session.itemId,
                PlaySessionId: session.playSessionId || "",
                PlayMethod: session.playMethod || "DirectPlay",
                PositionTicks: Math.round(Math.max(0, posOverride !== undefined ? posOverride : posSec) * 10000000.0),
                IsPaused: !isPlaying,
                CanSeek: true
            }
        }, function() {})
    }

    function updateActiveSegment() {
        if (!session || !session.segments || !hasMedia) {
            activeSegment = null
            return
        }
        var found = null
        for (var i = 0; i < session.segments.length; ++i) {
            var seg = session.segments[i]
            if (posSec >= Number(seg.startSec) && posSec < Number(seg.endSec) - 0.5) {
                var key = seg.kind + ":" + seg.startSec
                if (key !== dismissedSegmentKey) {
                    found = seg
                    if (session.autoSkipIntro && seg.kind === "Intro") {
                        dismissedSegmentKey = key
                        keplr.seekAbsolute(Number(seg.endSec))
                        return
                    }
                    break
                }
            }
        }
        activeSegment = found
    }

    Component.onDestruction: {
        if (session && session.startReported) {
            report("stop", lastKnownPos > 0 ? lastKnownPos : posSec)
        }
    }

    Timer {
        id: progressSyncTimer
        interval: 10000
        repeat: true
        running: overlayRoot.session !== null && overlayRoot.hasMedia
        onTriggered: overlayRoot.report("progress")
    }

    function probeSegmentsForItem(itemId) {
        if (!pluginApi || !session || !itemId) return
        var hdrs = authHeaders()
        var collected = []
        var pending = 3
        function applyCollected() {
            if (--pending > 0) return
            if (!overlayRoot.session || overlayRoot.session.itemId !== itemId) return
            var s2 = Object.assign({}, overlayRoot.session)
            s2.segments = collected
            overlayRoot.pluginApi.setSharedState(s2)
            overlayRoot.updateActiveSegment()
        }
        pluginApi.httpRequest({ method: "GET", url: session.serverUrl + "/MediaSegments/" + itemId, headers: hdrs }, function(sr) {
            if (sr.ok && sr.json && sr.json.Items) {
                for (var i = 0; i < sr.json.Items.length; ++i) {
                    var m = sr.json.Items[i]
                    collected.push({ kind: String(m.Type || "Intro"), startSec: Number(m.StartTicks || 0) / 10000000.0, endSec: Number(m.EndTicks || 0) / 10000000.0 })
                }
            }
            applyCollected()
        })
        pluginApi.httpRequest({ method: "GET", url: session.serverUrl + "/Episode/" + itemId + "/IntroSkipperSegments", headers: hdrs }, function(sr) {
            if (sr.ok && sr.json) {
                if (sr.json.Introduction && Number(sr.json.Introduction.IntroEnd || 0) > 0) {
                    collected.push({ kind: "Intro", startSec: Number(sr.json.Introduction.IntroStart || 0), endSec: Number(sr.json.Introduction.IntroEnd) })
                }
                if (sr.json.Credits && Number(sr.json.Credits.IntroEnd || 0) > 0) {
                    collected.push({ kind: "Outro", startSec: Number(sr.json.Credits.IntroStart || 0), endSec: Number(sr.json.Credits.IntroEnd) })
                }
            }
            applyCollected()
        })
        pluginApi.httpRequest({ method: "GET", url: session.serverUrl + "/Episode/" + itemId + "/IntroTimestamps", headers: hdrs }, function(sr) {
            if (sr.ok && sr.json && sr.json.Valid && Number(sr.json.IntroEnd || 0) > 0) {
                collected.push({ kind: "Intro", startSec: Number(sr.json.IntroStart || 0), endSec: Number(sr.json.IntroEnd) })
            }
            applyCollected()
        })
    }

    Connections {
        target: keplr
        function onCustomQueueItemActivated(item) {
            if (!overlayRoot.session || !item || !item.jellyfinItemId) return
            if (overlayRoot.session.startReported) {
                overlayRoot.report("stop", overlayRoot.lastKnownPos)
            }
            var newId = String(item.jellyfinItemId)
            var s = Object.assign({}, overlayRoot.session)
            s.itemId = newId
            s.mediaSourceId = String(item.mediaSourceId || newId)
            s.playUrl = String(item.url || "")
            s.externalSubUrl = String(item.externalSubUrl || "")
            s.startReported = false
            s.subAttached = false
            s.segments = []
            s.nextEpisode = null
            if (s.queue && s.queue.length > 0) {
                for (var i = 0; i < s.queue.length; ++i) {
                    if (String(s.queue[i].jellyfinItemId) === newId) {
                        s.nextEpisode = (i + 1 < s.queue.length) ? s.queue[i + 1] : null
                        break
                    }
                }
            }
            overlayRoot.lastKnownPos = 0
            overlayRoot.activeSegment = null
            overlayRoot.dismissedSegmentKey = ""
            overlayRoot.upNextDismissed = false
            overlayRoot.pluginApi.setSharedState(s)
            overlayRoot.probeSegmentsForItem(newId)
        }
        function onPlaybackChanged() {
            if (!overlayRoot.session || !overlayRoot.hasMedia) return
            if (!overlayRoot.session.startReported && overlayRoot.durSec > 0) {
                var s = Object.assign({}, overlayRoot.session)
                s.startReported = true
                if (!s.subAttached && s.externalSubUrl && s.externalSubUrl !== "") {
                    s.subAttached = true
                    overlayRoot.pluginApi.addExternalSubtitle(s.externalSubUrl)
                }
                overlayRoot.pluginApi.setSharedState(s)
                overlayRoot.report("start")
            }
            overlayRoot.updateActiveSegment()
        }
    }

    // Floating Skip Intro / Skip Credits Button (Bottom-Right)
    Rectangle {
        id: skipSegCard
        objectName: "jfSkipSegmentCard"
        visible: overlayRoot.activeSegment !== null
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 24
        anchors.bottomMargin: 24
        width: skipRow.implicitWidth + 24
        height: 44
        radius: 10
        color: KeplrTheme.glassEnabled ? Qt.rgba(0.08, 0.10, 0.14, 0.86) : KeplrTheme.rawBgElevated
        border.color: KeplrTheme.accentPrimary
        border.width: 1

        RowLayout {
            id: skipRow
            anchors.centerIn: parent
            spacing: 10
            KeplrButton {
                objectName: "jfSkipSegmentBtn"
                text: overlayRoot.activeSegment
                    ? ("Skip " + overlayRoot.activeSegment.kind + " →")
                    : "Skip →"
                variant: "primary"
                onClicked: {
                    if (!overlayRoot.activeSegment) return
                    var targetEnd = Number(overlayRoot.activeSegment.endSec)
                    overlayRoot.dismissedSegmentKey = overlayRoot.activeSegment.kind + ":" + overlayRoot.activeSegment.startSec
                    overlayRoot.activeSegment = null
                    keplr.seekAbsolute(targetEnd)
                }
            }
        }
    }

    // Floating Up Next Episode Card near End of Episode
    readonly property bool showUpNext: session && session.nextEpisode && !upNextDismissed && durSec > 30 && ((durSec - posSec) <= 15 || (activeSegment && activeSegment.kind === "Outro"))

    Rectangle {
        objectName: "jfUpNextCard"
        visible: overlayRoot.showUpNext
        anchors.right: parent.right
        anchors.bottom: skipSegCard.visible ? skipSegCard.top : parent.bottom
        anchors.rightMargin: 24
        anchors.bottomMargin: skipSegCard.visible ? 10 : 24
        width: Math.min(340, upNextCol.implicitWidth + 28)
        height: upNextCol.implicitHeight + 24
        radius: 10
        color: KeplrTheme.glassEnabled ? Qt.rgba(0.08, 0.10, 0.14, 0.88) : KeplrTheme.rawBgElevated
        border.color: KeplrTheme.glassBorderColor
        border.width: 1

        ColumnLayout {
            id: upNextCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 6
            Text { text: "UP NEXT"; color: KeplrTheme.accentPrimary; font.pixelSize: 11; font.bold: true }
            Text {
                Layout.fillWidth: true
                text: (overlayRoot.session && overlayRoot.session.nextEpisode) ? overlayRoot.session.nextEpisode.title : ""
                color: KeplrTheme.textPrimary
                font.pixelSize: 13
                font.bold: true
                elide: Text.ElideRight
            }
            RowLayout {
                spacing: 8
                KeplrButton { text: "▶ Play Next"; variant: "primary"; onClicked: keplr.playNext() }
                KeplrButton { text: "Dismiss"; onClicked: overlayRoot.upNextDismissed = true }
            }
        }
    }
}
