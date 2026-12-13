import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI

Item {
    id: root
    objectName: "jellyfinWorkspace"

    property bool workspaceOpen: false
    property Item backdropSource: null

    property var status: ({
        pluginId: "keplr.streaming.jellyfin",
        pluginEnabled: false,
        hasPermissions: false,
        serverUrl: "",
        serverName: "",
        username: "",
        userId: "",
        preferredBitrateMbps: 0,
        connected: false
    })
    property string viewMode: "home" // "home" | "library" | "details"
    property var viewStack: []
    property bool loading: false
    property string errorMessage: ""
    property string infoMessage: ""

    // Server / Login / Quick Connect state
    property string quickConnectCode: ""
    property string quickConnectSecret: ""
    property bool quickConnectAvailable: false

    // Home data
    property var libraries: []
    property var continueWatching: []
    property var nextUp: []
    property var latestItems: []

    // Library grid state
    property string activeLibraryId: ""
    property string activeLibraryTitle: "All Media"
    property string searchQuery: ""
    property string activeFilter: "all"
    property string activeSort: "recent"
    property var libraryItems: []
    property int libraryTotal: 0

    // Details & Season/Episode state
    property var detailItem: null
    property var seasons: []
    property string activeSeasonId: ""
    property var seasonEpisodes: []
    property int selectedAudioIdx: -1
    property int selectedSubIdx: -1
    property int selectedBitrateMbps: 0

    // Active native playback session synced to Jellyfin
    property var activeSession: null

    opacity: workspaceOpen ? 1.0 : 0.0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }

    function openWorkspace() {
        workspaceOpen = true
        refreshStatus(true)
    }

    function closeWorkspace() {
        quickConnectTimer.stop()
        workspaceOpen = false
    }

    function refreshStatus(autoLoadHome) {
        var st = keplr.invoke("jellyfin.status")
        if (st) {
            status = st
            selectedBitrateMbps = Number(st.preferredBitrateMbps ?? 0)
            if (serverUrlField.text.trim() === "" && st.serverUrl) {
                serverUrlField.text = st.serverUrl
            }
            if (usernameField.text.trim() === "" && st.username) {
                usernameField.text = st.username
            }
            if (autoLoadHome && st.connected && libraries.length === 0) {
                loadHome()
            }
        }
    }

    function enablePluginAndGrant() {
        errorMessage = ""
        infoMessage = ""
        var res = keplr.invokeWithStatus("jellyfin.enableAndGrant")
        if (res.ok) {
            status = res.data
            if (status.connected) loadHome()
        } else {
            errorMessage = res.error || "Failed to enable Jellyfin plugin."
        }
    }

    function testServerConnection() {
        errorMessage = ""
        infoMessage = ""
        loading = true
        var res = keplr.invokeWithStatus("jellyfin.testServer", { serverUrl: serverUrlField.text.trim() })
        loading = false
        if (res.ok && res.data) {
            quickConnectAvailable = Boolean(res.data.quickConnectEnabled)
            if (res.data.serverUrl) serverUrlField.text = res.data.serverUrl
            infoMessage = "Connected to " + (res.data.serverName || "Jellyfin")
                + (res.data.version ? " (v" + res.data.version + ")" : "")
                + (quickConnectAvailable ? " · Quick Connect enabled" : "")
        } else {
            errorMessage = res.error || "Unable to reach Jellyfin server."
        }
    }

    function performLogin() {
        errorMessage = ""
        infoMessage = ""
        loading = true
        var res = keplr.invokeWithStatus("jellyfin.login", {
            serverUrl: serverUrlField.text.trim(),
            username: usernameField.text.trim(),
            password: passwordField.text
        })
        loading = false
        if (res.ok && res.data) {
            passwordField.text = ""
            quickConnectTimer.stop()
            quickConnectCode = ""
            quickConnectSecret = ""
            status = res.data
            loadHome()
        } else {
            errorMessage = res.error || "Sign-in failed. Check server URL, username, and password."
        }
    }

    function startQuickConnect() {
        errorMessage = ""
        infoMessage = ""
        loading = true
        var res = keplr.invokeWithStatus("jellyfin.quickConnectStart", {
            serverUrl: serverUrlField.text.trim()
        })
        loading = false
        if (res.ok && res.data) {
            quickConnectCode = res.data.code || ""
            quickConnectSecret = res.data.secret || ""
            if (quickConnectSecret.length > 0) {
                quickConnectTimer.start()
            }
        } else {
            errorMessage = res.error || "Quick Connect is not available on this server."
        }
    }

    function performLogout() {
        stopActiveSession()
        keplr.invokeWithStatus("jellyfin.logout")
        libraries = []
        continueWatching = []
        nextUp = []
        latestItems = []
        libraryItems = []
        detailItem = null
        viewStack = []
        viewMode = "home"
        refreshStatus(false)
    }

    function loadHome() {
        if (!status.connected) return
        errorMessage = ""
        loading = true
        var res = keplr.invokeWithStatus("jellyfin.home")
        loading = false
        if (res.ok && res.data) {
            libraries = res.data.libraries || []
            continueWatching = res.data.continueWatching || []
            nextUp = res.data.nextUp || []
            latestItems = res.data.latest || []
            viewMode = "home"
        } else {
            errorMessage = res.error || "Failed to load Jellyfin home."
        }
    }

    function openLibrary(parentId, title, resetFilters) {
        activeLibraryId = parentId || ""
        activeLibraryTitle = title || "Browse Jellyfin"
        if (resetFilters) {
            activeFilter = "all"
            searchQuery = ""
            searchInput.text = ""
        }
        viewMode = "library"
        fetchLibraryItems()
    }

    function fetchLibraryItems() {
        if (!status.connected) return
        errorMessage = ""
        loading = true
        var res = keplr.invokeWithStatus("jellyfin.items", {
            parentId: activeLibraryId,
            search: searchQuery,
            filter: activeFilter,
            sortBy: activeSort,
            limit: 100,
            startIndex: 0
        })
        loading = false
        if (res.ok && res.data) {
            libraryItems = res.data.items || []
            libraryTotal = Number(res.data.total ?? libraryItems.length)
        } else {
            errorMessage = res.error || "Failed to query Jellyfin items."
        }
    }

    function openItemDetails(item) {
        if (!item || !item.id) return
        viewStack = viewStack.concat([{ mode: viewMode, libId: activeLibraryId, libTitle: activeLibraryTitle }])
        errorMessage = ""
        loading = true
        var res = keplr.invokeWithStatus("jellyfin.itemDetails", { itemId: item.id })
        loading = false
        if (res.ok && res.data) {
            detailItem = res.data
            viewMode = "details"
            seasons = res.data.seasons || []
            seasonEpisodes = []
            selectedAudioIdx = -1
            selectedSubIdx = -1

            var aList = res.data.audioStreams || []
            for (var i = 0; i < aList.length; ++i) {
                if (aList[i].isDefault) { selectedAudioIdx = Number(aList[i].index); break }
            }
            if (selectedAudioIdx < 0 && aList.length > 0) selectedAudioIdx = Number(aList[0].index)

            if (res.data.itemType === "Series" && seasons.length > 0) {
                loadSeasonEpisodes(res.data.id, seasons[0].id)
            }
        } else {
            errorMessage = res.error || "Failed to load item details."
        }
    }

    function loadSeasonEpisodes(seriesId, seasonId) {
        activeSeasonId = seasonId || ""
        var res = keplr.invokeWithStatus("jellyfin.episodes", {
            seriesId: seriesId,
            seasonId: activeSeasonId
        })
        if (res.ok && res.data) {
            seasonEpisodes = res.data
        }
    }

    function navigateBack() {
        if (viewStack.length > 0) {
            var prev = viewStack[viewStack.length - 1]
            viewStack = viewStack.slice(0, viewStack.length - 1)
            if (prev.mode === "library") {
                activeLibraryId = prev.libId || ""
                activeLibraryTitle = prev.libTitle || "Library"
                viewMode = "library"
            } else {
                viewMode = "home"
            }
        } else if (viewMode !== "home") {
            viewMode = "home"
        } else {
            closeWorkspace()
        }
    }

    function toggleFavoriteItem(item) {
        if (!item || !item.id) return
        var res = keplr.invokeWithStatus("jellyfin.toggleFavorite", {
            itemId: item.id,
            favorite: !Boolean(item.isFavorite)
        })
        if (res.ok && detailItem && detailItem.id === item.id) {
            var copy = Object.assign({}, detailItem)
            copy.isFavorite = Boolean(res.data.isFavorite)
            detailItem = copy
        }
        if (viewMode === "library") fetchLibraryItems()
    }

    function togglePlayedItem(item) {
        if (!item || !item.id) return
        var res = keplr.invokeWithStatus("jellyfin.togglePlayed", {
            itemId: item.id,
            played: !Boolean(item.played)
        })
        if (res.ok && detailItem && detailItem.id === item.id) {
            var copy = Object.assign({}, detailItem)
            copy.played = Boolean(res.data.played)
            if (copy.played) { copy.resumeSec = 0; copy.progressRatio = 0 }
            detailItem = copy
        }
        if (viewMode === "details" && detailItem && detailItem.itemType === "Series") {
            loadSeasonEpisodes(detailItem.id, activeSeasonId)
        }
    }

    function stopActiveSession() {
        if (activeSession && activeSession.itemId) {
            keplr.invoke("jellyfin.reportSession", {
                action: "stop",
                itemId: activeSession.itemId,
                mediaSourceId: activeSession.mediaSourceId || activeSession.itemId,
                playSessionId: activeSession.playSessionId || "",
                playMethod: activeSession.playMethod || "DirectPlay",
                positionSec: Number(keplr.playback.position ?? 0),
                isPaused: true
            })
            activeSession = null
        }
    }

    function playItemInKeplr(itemId, fromStart, audioIdx, subIdx, bitrateMbps) {
        if (!itemId) return
        errorMessage = ""
        loading = true
        var res = keplr.invokeWithStatus("jellyfin.buildPlaybackPlan", {
            itemId: itemId,
            audioStreamIndex: audioIdx !== undefined ? audioIdx : -1,
            subtitleStreamIndex: subIdx !== undefined ? subIdx : -1,
            maxBitrateMbps: bitrateMbps !== undefined ? bitrateMbps : selectedBitrateMbps,
            fromStart: Boolean(fromStart)
        })
        loading = false
        if (!res.ok || !res.data) {
            errorMessage = res.error || "Failed to build Jellyfin playback stream."
            return
        }

        var plan = res.data
        stopActiveSession()

        activeSession = {
            itemId: plan.itemId,
            mediaSourceId: plan.mediaSourceId,
            playSessionId: plan.playSessionId,
            playMethod: plan.playMethod || "DirectPlay",
            playUrl: plan.playUrl,
            externalSubUrl: plan.externalSubUrl || "",
            startReported: false,
            subAttached: false
        }

        if (plan.queue && plan.queue.length > 0) {
            keplr.setCustomQueue(plan.queue, Number(plan.queueIndex ?? 0))
        }

        root.workspaceOpen = false
        keplr.loadFile(plan.playUrl, plan.title || "Jellyfin Stream", Number(plan.startAtSec ?? 0))
    }

    Timer {
        id: quickConnectTimer
        interval: 2000
        repeat: true
        onTriggered: {
            if (!root.workspaceOpen || root.quickConnectSecret === "") { stop(); return }
            var res = keplr.invokeWithStatus("jellyfin.quickConnectCheck", {
                serverUrl: serverUrlField.text.trim(),
                secret: root.quickConnectSecret
            })
            if (res.ok && res.data && res.data.authenticated) {
                stop()
                root.quickConnectCode = ""
                root.quickConnectSecret = ""
                root.status = res.data.status || keplr.invoke("jellyfin.status")
                root.loadHome()
            }
        }
    }

    Timer {
        id: sessionProgressTimer
        interval: 10000
        repeat: true
        running: root.activeSession !== null && Boolean(keplr.playback.hasMedia)
        onTriggered: {
            if (!root.activeSession) return
            keplr.invoke("jellyfin.reportSession", {
                action: "progress",
                itemId: root.activeSession.itemId,
                mediaSourceId: root.activeSession.mediaSourceId,
                playSessionId: root.activeSession.playSessionId,
                playMethod: root.activeSession.playMethod,
                positionSec: Number(keplr.playback.position ?? 0),
                isPaused: !Boolean(keplr.playback.playing)
            })
        }
    }

    Connections {
        target: keplr
        function onCustomQueueItemActivated(item) {
            if (!item || !item.jellyfinItemId) {
                root.stopActiveSession()
                return
            }
            root.stopActiveSession()
            root.activeSession = {
                itemId: String(item.jellyfinItemId),
                mediaSourceId: String(item.mediaSourceId || item.jellyfinItemId),
                playSessionId: String(item.playSessionId || ""),
                playMethod: String(item.playMethod || "DirectPlay"),
                playUrl: String(item.url || ""),
                externalSubUrl: String(item.externalSubUrl || ""),
                startReported: false,
                subAttached: false
            }
        }
        function onPlaybackChanged() {
            if (!root.activeSession) return
            var pb = keplr.playback
            var cur = String(pb.currentPath ?? "")
            var has = Boolean(pb.hasMedia)
            if (!has) {
                if (root.activeSession.startReported) {
                    root.stopActiveSession()
                }
                return
            }
            var matchesJellyfin = (cur === root.activeSession.playUrl || cur.indexOf("/Videos/") >= 0)
            if (!matchesJellyfin) {
                if (root.activeSession.startReported) {
                    root.stopActiveSession()
                }
                return
            }
            if (!root.activeSession.startReported && Number(pb.duration ?? 0) > 0) {
                var sess = root.activeSession
                sess.startReported = true
                if (!sess.subAttached && sess.externalSubUrl !== "") {
                    sess.subAttached = true
                    keplr.invoke("playback.addExternalSubtitle", { path: sess.externalSubUrl })
                }
                root.activeSession = sess
                keplr.invoke("jellyfin.reportSession", {
                    action: "start",
                    itemId: sess.itemId,
                    mediaSourceId: sess.mediaSourceId,
                    playSessionId: sess.playSessionId,
                    playMethod: sess.playMethod,
                    positionSec: Number(pb.position ?? 0),
                    isPaused: !Boolean(pb.playing)
                })
            } else if (root.activeSession.startReported && !root.activeSession.subAttached && root.activeSession.externalSubUrl !== "" && Number(pb.duration ?? 0) > 0) {
                var sess2 = root.activeSession
                sess2.subAttached = true
                root.activeSession = sess2
                keplr.invoke("playback.addExternalSubtitle", { path: sess2.externalSubUrl })
            }
        }
    }

    // Translucent Liquid Glass / Theme Backdrop covering main stage
    KeplrGlassPanel {
        anchors.fill: parent
        backdropSource: root.backdropSource
        glassEnabled: KeplrTheme.glassEnabled
        isLight: KeplrTheme.isLight
        baseColor: KeplrTheme.rawBgBase
        panelOpacity: KeplrTheme.glassEnabled ? Math.max(0.86, KeplrTheme.settingsEffectiveAlpha) : 0.98
        blurIntensity: KeplrTheme.blurIntensity
        cornerRadius: 0
        showBorder: false
        showTopHighlight: false
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.AllButtons
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 14

        // Top Navigation Bar
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            KeplrButton {
                objectName: "jellyfinBackBtn"
                visible: root.status.connected && root.viewMode !== "home"
                text: "← Back"
                onClicked: root.navigateBack()
            }

            KeplrIcon {
                name: "jellyfin"
                size: 20
                iconColor: KeplrTheme.accentPrimary
            }
            Text {
                text: "Jellyfin"
                color: KeplrTheme.textPrimary
                font.pixelSize: 16
                font.bold: true
            }
            Text {
                visible: root.status.connected
                text: "· " + (root.status.serverName || root.status.serverUrl) + " (" + root.status.username + ")"
                color: KeplrTheme.textSecondary
                font.pixelSize: 12
                elide: Text.ElideRight
            }

            KeplrButton {
                objectName: "jellyfinHomeBtn"
                visible: root.status.connected
                text: "Home"
                variant: root.viewMode === "home" ? "primary" : "ghost"
                onClicked: { root.viewStack = []; root.loadHome() }
            }

            KeplrButton {
                objectName: "jellyfinBrowseBtn"
                visible: root.status.connected
                text: "Browse"
                variant: root.viewMode === "library" ? "primary" : "ghost"
                onClicked: root.openLibrary("", "All Media", false)
            }

            Item { Layout.fillWidth: true }

            KeplrTextField {
                id: searchInput
                objectName: "jellyfinSearchField"
                visible: root.status.connected
                Layout.preferredWidth: 230
                placeholderText: "Search movies, shows, episodes…"
                onAccepted: {
                    root.searchQuery = text.trim()
                    root.openLibrary("", root.searchQuery ? ("Search: " + root.searchQuery) : "All Media", false)
                }
            }
            KeplrButton {
                objectName: "jellyfinSearchBtn"
                visible: root.status.connected
                text: "Search"
                onClicked: {
                    root.searchQuery = searchInput.text.trim()
                    root.openLibrary("", root.searchQuery ? ("Search: " + root.searchQuery) : "All Media", false)
                }
            }

            KeplrButton {
                objectName: "jellyfinReturnPlayerBtn"
                visible: Boolean(keplr.playback.hasMedia)
                text: "▶ Return to Player"
                variant: "primary"
                onClicked: root.closeWorkspace()
            }

            KeplrButton {
                objectName: "jellyfinSignOutBtn"
                visible: root.status.connected
                text: "Sign Out"
                variant: "ghost"
                onClicked: root.performLogout()
            }

            KeplrButton {
                objectName: "jellyfinCloseBtn"
                text: "Close"
                onClicked: root.closeWorkspace()
            }
        }

        // Error / Status Banner
        Rectangle {
            visible: root.errorMessage.length > 0 || root.infoMessage.length > 0
            Layout.fillWidth: true
            height: bannerText.implicitHeight + 14
            radius: 8
            color: root.errorMessage.length > 0 ? Qt.rgba(0.92, 0.25, 0.25, 0.16) : Qt.rgba(0.16, 0.68, 0.45, 0.16)
            border.color: root.errorMessage.length > 0 ? "#EF4444" : "#10B981"
            border.width: 1
            Text {
                id: bannerText
                anchors.fill: parent
                anchors.margins: 7
                text: root.errorMessage.length > 0 ? root.errorMessage : root.infoMessage
                color: KeplrTheme.textPrimary
                font.pixelSize: 12
                wrapMode: Text.Wrap
            }
        }

        // STATE 1: Sandboxed Plugin Permission Consent Card
        Item {
            visible: !root.status.pluginEnabled || !root.status.hasPermissions
            Layout.fillWidth: true
            Layout.fillHeight: true

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 500)
                height: consentCol.implicitHeight + 40
                radius: KeplrTheme.glassCornerRadius
                color: KeplrTheme.glassElevatedColor
                border.color: KeplrTheme.glassBorderColor
                border.width: 1

                ColumnLayout {
                    id: consentCol
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 12

                    RowLayout {
                        spacing: 10
                        KeplrIcon { name: "jellyfin"; size: 24; iconColor: KeplrTheme.accentPrimary }
                        Text {
                            text: "Enable Jellyfin Plugin"
                            color: KeplrTheme.textPrimary
                            font.pixelSize: 16
                            font.bold: true
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        color: KeplrTheme.textSecondary
                        font.pixelSize: 13
                        text: "Keplr's Jellyfin Media Server plugin lets you sign in to your server, browse libraries, Continue Watching, Next Up, and Episodes inside Keplr while playing every stream directly through Keplr's native libmpv engine."
                    }

                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        color: KeplrTheme.textMuted
                        font.pixelSize: 12
                        text: "Requested sandbox permissions: network.http, streaming.provide, subtitles.provide"
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Item { Layout.fillWidth: true }
                        KeplrButton {
                            objectName: "jellyfinEnableGrantBtn"
                            text: "Enable Plugin & Grant Permissions"
                            variant: "primary"
                            onClicked: root.enablePluginAndGrant()
                        }
                    }
                }
            }
        }

        // STATE 2: Server Connect & Sign-In Card
        Item {
            visible: root.status.pluginEnabled && root.status.hasPermissions && !root.status.connected
            Layout.fillWidth: true
            Layout.fillHeight: true

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 480)
                height: loginCol.implicitHeight + 40
                radius: KeplrTheme.glassCornerRadius
                color: KeplrTheme.glassElevatedColor
                border.color: KeplrTheme.glassBorderColor
                border.width: 1

                ColumnLayout {
                    id: loginCol
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 10

                    Text {
                        text: "Connect to Jellyfin Server"
                        color: KeplrTheme.textPrimary
                        font.pixelSize: 16
                        font.bold: true
                    }

                    Text { text: "Server URL"; color: KeplrTheme.textSecondary; font.pixelSize: 12 }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        KeplrTextField {
                            id: serverUrlField
                            objectName: "jellyfinServerField"
                            Layout.fillWidth: true
                            placeholderText: "http://192.168.1.50:8096 or https://media.example.com"
                            onAccepted: root.testServerConnection()
                        }
                        KeplrButton {
                            objectName: "jellyfinTestBtn"
                            text: "Test"
                            onClicked: root.testServerConnection()
                        }
                    }

                    Text { text: "Username"; color: KeplrTheme.textSecondary; font.pixelSize: 12 }
                    KeplrTextField {
                        id: usernameField
                        objectName: "jellyfinUserField"
                        Layout.fillWidth: true
                        placeholderText: "Username"
                    }

                    Text { text: "Password"; color: KeplrTheme.textSecondary; font.pixelSize: 12 }
                    KeplrTextField {
                        id: passwordField
                        objectName: "jellyfinPassField"
                        Layout.fillWidth: true
                        placeholderText: "Password (leave empty if none)"
                        echoMode: TextInput.Password
                        onAccepted: root.performLogin()
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        KeplrButton {
                            objectName: "jellyfinQuickConnectBtn"
                            text: "Use Quick Connect"
                            onClicked: root.startQuickConnect()
                        }
                        Item { Layout.fillWidth: true }
                        KeplrButton {
                            objectName: "jellyfinSignInBtn"
                            text: root.loading ? "Connecting…" : "Sign In"
                            variant: "primary"
                            enabled: !root.loading && serverUrlField.text.trim().length > 0 && usernameField.text.trim().length > 0
                            onClicked: root.performLogin()
                        }
                    }

                    Rectangle {
                        visible: root.quickConnectCode.length > 0
                        Layout.fillWidth: true
                        height: qcText.implicitHeight + 16
                        radius: 8
                        color: KeplrTheme.glassSurfaceColor
                        border.color: KeplrTheme.accentPrimary
                        border.width: 1
                        Text {
                            id: qcText
                            anchors.centerIn: parent
                            text: "Quick Connect Code:  " + root.quickConnectCode + "  (authorize in Jellyfin Dashboard)"
                            color: KeplrTheme.accentPrimary
                            font.pixelSize: 13
                            font.bold: true
                        }
                    }
                }
            }
        }

        // STATE 3A: HOME VIEW
        ScrollView {
            visible: root.status.connected && root.viewMode === "home"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ColumnLayout {
                width: root.width - 42
                spacing: 18

                // Libraries Strip
                Text {
                    visible: root.libraries.length > 0
                    text: "Your Libraries"
                    color: KeplrTheme.textPrimary
                    font.pixelSize: 14
                    font.bold: true
                }
                Flow {
                    visible: root.libraries.length > 0
                    Layout.fillWidth: true
                    spacing: 10
                    Repeater {
                        model: root.libraries
                        Rectangle {
                            width: 165
                            height: 54
                            radius: 10
                            color: libMouse.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                            border.color: KeplrTheme.glassBorderColor
                            border.width: 1
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 8
                                KeplrIcon { name: "folder"; size: 16; iconColor: KeplrTheme.accentPrimary }
                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.name
                                    color: KeplrTheme.textPrimary
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                            }
                            MouseArea {
                                id: libMouse
                                objectName: "jellyfinLibCard_" + index
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.openLibrary(modelData.id, modelData.name, true)
                            }
                        }
                    }
                }

                // Continue Watching
                Text {
                    visible: root.continueWatching.length > 0
                    text: "Continue Watching"
                    color: KeplrTheme.textPrimary
                    font.pixelSize: 14
                    font.bold: true
                }
                ListView {
                    visible: root.continueWatching.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 190
                    orientation: ListView.Horizontal
                    spacing: 12
                    clip: true
                    model: root.continueWatching
                    delegate: Rectangle {
                        width: 248
                        height: 184
                        radius: 10
                        color: cwMouse.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                        border.color: KeplrTheme.glassBorderColor
                        border.width: 1

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 118
                                radius: 7
                                clip: true
                                color: KeplrTheme.rawBgBase
                                Image {
                                    anchors.fill: parent
                                    source: modelData.backdropUrl || modelData.posterUrl
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                                // Resume progress bar
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 4
                                    color: Qt.rgba(0, 0, 0, 0.5)
                                    Rectangle {
                                        width: parent.width * Number(modelData.progressRatio ?? 0)
                                        height: parent.height
                                        color: KeplrTheme.accentPrimary
                                    }
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.name
                                color: KeplrTheme.textPrimary
                                font.pixelSize: 13
                                font.bold: true
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.subtitle || ""
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: cwMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openItemDetails(modelData)
                        }
                    }
                }

                // Next Up
                Text {
                    visible: root.nextUp.length > 0
                    text: "Next Up"
                    color: KeplrTheme.textPrimary
                    font.pixelSize: 14
                    font.bold: true
                }
                ListView {
                    visible: root.nextUp.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 190
                    orientation: ListView.Horizontal
                    spacing: 12
                    clip: true
                    model: root.nextUp
                    delegate: Rectangle {
                        width: 248
                        height: 184
                        radius: 10
                        color: nuMouse.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                        border.color: KeplrTheme.glassBorderColor
                        border.width: 1
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 118
                                radius: 7
                                clip: true
                                color: KeplrTheme.rawBgBase
                                Image {
                                    anchors.fill: parent
                                    source: modelData.backdropUrl || modelData.posterUrl
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.name
                                color: KeplrTheme.textPrimary
                                font.pixelSize: 13
                                font.bold: true
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.subtitle || ""
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }
                        MouseArea {
                            id: nuMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openItemDetails(modelData)
                        }
                    }
                }

                // Latest Added
                Text {
                    visible: root.latestItems.length > 0
                    text: "Latest Media"
                    color: KeplrTheme.textPrimary
                    font.pixelSize: 14
                    font.bold: true
                }
                Flow {
                    visible: root.latestItems.length > 0
                    Layout.fillWidth: true
                    spacing: 12
                    Repeater {
                        model: root.latestItems
                        Rectangle {
                            width: 156
                            height: 256
                            radius: 10
                            color: ltMouse.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                            border.color: KeplrTheme.glassBorderColor
                            border.width: 1
                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 5
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 7
                                    clip: true
                                    color: KeplrTheme.rawBgBase
                                    Image {
                                        anchors.fill: parent
                                        source: modelData.posterUrl
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                    }
                                    Rectangle {
                                        visible: Boolean(modelData.played)
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 6
                                        width: 22; height: 22; radius: 11
                                        color: KeplrTheme.accentPrimary
                                        KeplrIcon { anchors.centerIn: parent; name: "check"; size: 12; iconColor: "#FFFFFF" }
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.name
                                    color: KeplrTheme.textPrimary
                                    font.pixelSize: 12
                                    font.bold: true
                                    elide: Text.ElideRight
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.subtitle || ""
                                    color: KeplrTheme.textSecondary
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }
                            }
                            MouseArea {
                                id: ltMouse
                                objectName: "jellyfinLatestCard_" + index
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.openItemDetails(modelData)
                            }
                        }
                    }
                }
            }
        }

        // STATE 3B: LIBRARY / SEARCH GRID VIEW
        ColumnLayout {
            visible: root.status.connected && root.viewMode === "library"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: root.activeLibraryTitle + " (" + root.libraryTotal + ")"
                    color: KeplrTheme.textPrimary
                    font.pixelSize: 14
                    font.bold: true
                }
                Item { Layout.fillWidth: true }
                Repeater {
                    model: [
                        ["all", "All"],
                        ["movies", "Movies"],
                        ["series", "Series"],
                        ["unwatched", "Unwatched"],
                        ["favorites", "Favorites"]
                    ]
                    KeplrButton {
                        text: modelData[1]
                        variant: root.activeFilter === modelData[0] ? "primary" : "ghost"
                        onClicked: { root.activeFilter = modelData[0]; root.fetchLibraryItems() }
                    }
                }
                KeplrComboBox {
                    Layout.preferredWidth: 145
                    model: ["Recently Added", "Name A-Z", "Release Year", "Rating"]
                    currentIndex: root.activeSort === "name" ? 1 : (root.activeSort === "year" ? 2 : (root.activeSort === "rating" ? 3 : 0))
                    onActivated: function(idx) {
                        root.activeSort = idx === 1 ? "name" : (idx === 2 ? "year" : (idx === 3 ? "rating" : "recent"))
                        root.fetchLibraryItems()
                    }
                }
            }

            GridView {
                id: libraryGrid
                objectName: "jellyfinLibraryGrid"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                cellWidth: 172
                cellHeight: 274
                model: root.libraryItems
                delegate: Item {
                    width: 172
                    height: 274
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 6
                        radius: 10
                        color: gridMouse.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                        border.color: KeplrTheme.glassBorderColor
                        border.width: 1

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 5
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 7
                                clip: true
                                color: KeplrTheme.rawBgBase
                                Image {
                                    anchors.fill: parent
                                    source: modelData.posterUrl
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                                Rectangle {
                                    visible: Boolean(modelData.played)
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 6
                                    width: 22; height: 22; radius: 11
                                    color: KeplrTheme.accentPrimary
                                    KeplrIcon { anchors.centerIn: parent; name: "check"; size: 12; iconColor: "#FFFFFF" }
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.name
                                color: KeplrTheme.textPrimary
                                font.pixelSize: 12
                                font.bold: true
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.subtitle || ""
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: gridMouse
                            objectName: "jellyfinGridCard_" + index
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openItemDetails(modelData)
                        }
                    }
                }
            }
        }

        // STATE 3C: ITEM DETAILS + SERIES SEASONS / EPISODES
        ScrollView {
            visible: root.status.connected && root.viewMode === "details" && root.detailItem !== null
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ColumnLayout {
                width: root.width - 42
                spacing: 16

                // Hero Card
                Rectangle {
                    Layout.fillWidth: true
                    height: Math.max(240, heroRow.implicitHeight + 32)
                    radius: 12
                    clip: true
                    color: KeplrTheme.glassElevatedColor
                    border.color: KeplrTheme.glassBorderColor
                    border.width: 1

                    Image {
                        anchors.fill: parent
                        source: root.detailItem ? (root.detailItem.backdropUrl || "") : ""
                        fillMode: Image.PreserveAspectCrop
                        opacity: 0.24
                        asynchronous: true
                    }

                    RowLayout {
                        id: heroRow
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 18

                        Rectangle {
                            Layout.preferredWidth: 148
                            Layout.preferredHeight: 216
                            radius: 8
                            clip: true
                            color: KeplrTheme.rawBgBase
                            Image {
                                anchors.fill: parent
                                source: root.detailItem ? (root.detailItem.posterUrl || "") : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: root.detailItem ? root.detailItem.name : ""
                                color: KeplrTheme.textPrimary
                                font.pixelSize: 20
                                font.bold: true
                                wrapMode: Text.Wrap
                            }

                            Text {
                                Layout.fillWidth: true
                                text: {
                                    if (!root.detailItem) return ""
                                    var parts = []
                                    if (root.detailItem.subtitle) parts.push(root.detailItem.subtitle)
                                    if (root.detailItem.officialRating) parts.push(root.detailItem.officialRating)
                                    if (Number(root.detailItem.rating ?? 0) > 0) parts.push("★ " + root.detailItem.rating)
                                    if (root.detailItem.resolutionLabel) parts.push(root.detailItem.resolutionLabel)
                                    if (root.detailItem.videoCodec) parts.push(root.detailItem.videoCodec)
                                    return parts.join("  ·  ")
                                }
                                color: KeplrTheme.accentPrimary
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                wrapMode: Text.Wrap
                            }

                            Text {
                                Layout.fillWidth: true
                                text: root.detailItem ? (root.detailItem.overview || "") : ""
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 13
                                wrapMode: Text.Wrap
                                maximumLineCount: 4
                                elide: Text.ElideRight
                            }

                            // Audio, Subtitle & Quality Controls for playable Movie/Episode
                            Flow {
                                visible: root.detailItem && root.detailItem.itemType !== "Series"
                                Layout.fillWidth: true
                                spacing: 8

                                KeplrComboBox {
                                    id: audioStreamCombo
                                    objectName: "jellyfinAudioCombo"
                                    width: 200
                                    visible: root.detailItem && (root.detailItem.audioStreams || []).length > 0
                                    model: {
                                        var arr = root.detailItem ? (root.detailItem.audioStreams || []) : []
                                        return arr.map(function(s) { return s.label })
                                    }
                                    onActivated: function(idx) {
                                        var arr = root.detailItem.audioStreams || []
                                        if (idx >= 0 && idx < arr.length) root.selectedAudioIdx = Number(arr[idx].index)
                                    }
                                }

                                KeplrComboBox {
                                    id: subStreamCombo
                                    objectName: "jellyfinSubCombo"
                                    width: 200
                                    model: {
                                        var arr = ["No Subtitle"]
                                        var subs = root.detailItem ? (root.detailItem.subtitleStreams || []) : []
                                        for (var i = 0; i < subs.length; ++i) arr.push(subs[i].label)
                                        return arr
                                    }
                                    onActivated: function(idx) {
                                        if (idx <= 0) { root.selectedSubIdx = -1; return }
                                        var subs = root.detailItem.subtitleStreams || []
                                        if (idx - 1 < subs.length) root.selectedSubIdx = Number(subs[idx - 1].index)
                                    }
                                }

                                KeplrComboBox {
                                    id: bitrateCombo
                                    objectName: "jellyfinQualityCombo"
                                    width: 170
                                    model: ["Direct Play (Original)", "1080p · 20 Mbps", "720p · 8 Mbps", "480p · 3 Mbps"]
                                    currentIndex: root.selectedBitrateMbps === 20 ? 1 : (root.selectedBitrateMbps === 8 ? 2 : (root.selectedBitrateMbps === 3 ? 3 : 0))
                                    onActivated: function(idx) {
                                        root.selectedBitrateMbps = idx === 1 ? 20 : (idx === 2 ? 8 : (idx === 3 ? 3 : 0))
                                        keplr.invoke("jellyfin.setPreferredBitrate", { mbps: root.selectedBitrateMbps })
                                    }
                                }
                            }

                            RowLayout {
                                spacing: 8
                                KeplrButton {
                                    objectName: "jellyfinPlayBtn"
                                    visible: root.detailItem && root.detailItem.itemType !== "Series"
                                    text: Number(root.detailItem ? root.detailItem.resumeSec : 0) > 10
                                        ? ("▶ Resume (" + keplr.formatDuration(Number(root.detailItem.resumeSec)) + ")")
                                        : "▶ Play in Keplr"
                                    variant: "primary"
                                    onClicked: root.playItemInKeplr(root.detailItem.id, false, root.selectedAudioIdx, root.selectedSubIdx, root.selectedBitrateMbps)
                                }
                                KeplrButton {
                                    objectName: "jellyfinPlayStartBtn"
                                    visible: root.detailItem && root.detailItem.itemType !== "Series" && Number(root.detailItem ? root.detailItem.resumeSec : 0) > 10
                                    text: "Play from Start"
                                    onClicked: root.playItemInKeplr(root.detailItem.id, true, root.selectedAudioIdx, root.selectedSubIdx, root.selectedBitrateMbps)
                                }
                                KeplrButton {
                                    objectName: "jellyfinFavBtn"
                                    text: (root.detailItem && root.detailItem.isFavorite) ? "♥ Favorited" : "♡ Favorite"
                                    onClicked: root.toggleFavoriteItem(root.detailItem)
                                }
                                KeplrButton {
                                    objectName: "jellyfinPlayedBtn"
                                    text: (root.detailItem && root.detailItem.played) ? "✓ Watched" : "Mark Watched"
                                    onClicked: root.togglePlayedItem(root.detailItem)
                                }
                            }
                        }
                    }
                }

                // Seasons & Episodes (for Series)
                RowLayout {
                    visible: root.seasons.length > 0
                    Layout.fillWidth: true
                    spacing: 8
                    Text { text: "Seasons:"; color: KeplrTheme.textSecondary; font.pixelSize: 13; font.bold: true }
                    Repeater {
                        model: root.seasons
                        KeplrButton {
                            text: modelData.name
                            variant: root.activeSeasonId === modelData.id ? "primary" : "ghost"
                            onClicked: root.loadSeasonEpisodes(root.detailItem.id, modelData.id)
                        }
                    }
                }

                ColumnLayout {
                    visible: root.seasonEpisodes.length > 0
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: root.seasonEpisodes
                        Rectangle {
                            Layout.fillWidth: true
                            height: 92
                            radius: 10
                            color: epMouse.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                            border.color: KeplrTheme.glassBorderColor
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 12

                                Rectangle {
                                    Layout.preferredWidth: 128
                                    Layout.fillHeight: true
                                    radius: 6
                                    clip: true
                                    color: KeplrTheme.rawBgBase
                                    Image {
                                        anchors.fill: parent
                                        source: modelData.thumbUrl || modelData.posterUrl
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3
                                    Text {
                                        Layout.fillWidth: true
                                        text: (modelData.episodeCode ? modelData.episodeCode + " · " : "") + modelData.name
                                        color: KeplrTheme.textPrimary
                                        font.pixelSize: 13
                                        font.bold: true
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.overview || ""
                                        color: KeplrTheme.textSecondary
                                        font.pixelSize: 12
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                    }
                                }

                                KeplrButton {
                                    objectName: "jellyfinEpPlayBtn_" + index
                                    text: Number(modelData.resumeSec ?? 0) > 10 ? "Resume" : "▶ Play"
                                    variant: "primary"
                                    onClicked: root.playItemInKeplr(modelData.id, false, -1, -1, root.selectedBitrateMbps)
                                }
                            }

                            MouseArea {
                                id: epMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                z: -1
                                onClicked: root.openItemDetails(modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
