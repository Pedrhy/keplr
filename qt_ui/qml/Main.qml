import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Effects
import QtQuick.Layouts
import Keplr 1.0
import KeplrUI
import "components"
import "dialogs"

ApplicationWindow {
    id: mainWin
    visible: true
    title: keplr.playback.hasMedia && keplr.playback.mediaTitle
        ? (keplr.playback.mediaTitle + " — Keplr")
        : "Keplr"
    width: 1280
    height: 780
    minimumWidth: isPipMode ? 260 : 680
    minimumHeight: isPipMode ? 146 : 420
    flags: Qt.Window
        | Qt.FramelessWindowHint
        | Qt.WindowMinimizeButtonHint
        | Qt.WindowMaximizeButtonHint
        | Qt.WindowSystemMenuHint
        | ((isPipMode || keplr.alwaysOnTop) ? Qt.WindowStaysOnTopHint : 0)
    color: "transparent"

    palette.window: KeplrTheme.rawBgElevated
    palette.windowText: KeplrTheme.textPrimary
    palette.base: KeplrTheme.rawBgSurface
    palette.alternateBase: KeplrTheme.rawBgElevated
    palette.text: KeplrTheme.textPrimary
    palette.placeholderText: KeplrTheme.textMuted
    palette.button: KeplrTheme.rawBgSurface
    palette.buttonText: KeplrTheme.textPrimary
    palette.mid: KeplrTheme.rawBgHover
    palette.light: KeplrTheme.rawBgHover
    palette.midlight: KeplrTheme.rawBgSurface
    palette.dark: KeplrTheme.accentPrimary
    palette.highlight: KeplrTheme.accentPrimary
    palette.highlightedText: "#FFFFFF"
    palette.brightText: "#FFFFFF"
    palette.toolTipBase: KeplrTheme.rawBgElevated
    palette.toolTipText: KeplrTheme.textPrimary

    property string lastAppliedMode: "standard"
    property var preFsState: null
    readonly property bool isFullscreen: visibility === Window.FullScreen
    readonly property bool isMaximized: visibility === Window.Maximized
    readonly property int windowRadius: (visibility === Window.Windowed && !isFullscreen) ? 8 : 0
    property bool isPipMode: keplr.pipActive
    property bool isMinimalMode: !isPipMode && keplr.interfaceMode === "minimal"
    property bool isMinimalOrFs: isFullscreen || isMinimalMode
    property bool autoHideEnabled: Boolean(keplr.settings["appearance.autoHideControls"] ?? true)
    property int autoHideDelayMs: Number(keplr.settings["appearance.autoHideDelayMs"] ?? 2500)

    property bool controlsRevealed: true
    property bool topPillHovered: false
    property bool transportHovered: false
    readonly property bool controlsHovered: topPillHovered || transportHovered
    property bool statsVisible: false
    property bool lastPlayingState: false
    property bool lastHasMedia: false

    property var prePipState: null
    property var pendingWindowGeom: null
    property var lastStableWindowedGeom: null

    function recordStableGeom() {
        if (mainWin.visibility !== Window.Windowed) return
        if (mainWin.isPipMode || applyPendingGeomTimer.running || mainWin.pendingWindowGeom !== null) return
        mainWin.lastStableWindowedGeom = {
            x: mainWin.x,
            y: mainWin.y,
            width: mainWin.width,
            height: mainWin.height
        }
    }

    readonly property bool shouldShowOverlayControls: {
        if (isPipMode) return false
        if (!keplr.playback.hasMedia) return true
        if (!keplr.playback.playing) return true // Keep HUD visible when paused
        if (!isMinimalOrFs && !autoHideEnabled) return true
        return controlsRevealed
            || controlsHovered
            || contextMenu.opened
            || mainAppMenu.opened
            || overlayTransport.popupMenuOpened
    }

    function wakeControls() {
        controlsRevealed = true
        if (autoHideEnabled && keplr.playback.hasMedia && keplr.playback.playing && !isPipMode
            && (isMinimalOrFs || keplr.interfaceMode === "standard")) {
            hideTimer.restart()
        } else {
            hideTimer.stop()
        }
    }

    function enterFullscreen() {
        saveGeometryTimer.stop()
        if (mainWin.visibility === Window.FullScreen) return
        var wasMax = mainWin.visibility === Window.Maximized
        var snap = mainWin.lastStableWindowedGeom
        mainWin.preFsState = {
            wasMaximized: wasMax,
            x: snap ? snap.x : mainWin.x,
            y: snap ? snap.y : mainWin.y,
            width: snap ? snap.width : mainWin.width,
            height: snap ? snap.height : mainWin.height
        }
        if (keplr.pipActive) {
            mainWin.prePipState = null
            keplr.pipActive = false
        }
        mainWin.pendingWindowGeom = null
        // Always unwind Maximized -> Windowed first so Qt's Windows QPA preserves frameless margins and normal placement
        if (wasMax) {
            mainWin.showNormal()
        }
        mainWin.showFullScreen()
        windowFx.applyEffects(mainWin, KeplrTheme.glassEnabled, KeplrTheme.isLight, keplr.alwaysOnTop)
        reapplyEffectsTimer.restart()
        mainWin.wakeControls()
    }

    function exitFullscreen() {
        if (mainWin.visibility !== Window.FullScreen) return
        var st = mainWin.preFsState
        mainWin.preFsState = null
        mainWin.pendingWindowGeom = null
        // Always transition FullScreen -> Windowed -> Maximized so Qt's Windows QPA preserves 0,0,0,0 frameless margins
        mainWin.showNormal()
        if (st) {
            var rx = st.x
            var ry = st.y
            var rw = Math.max(680, st.width)
            var rh = Math.max(420, st.height)
            if (st.wasMaximized) {
                mainWin.showMaximized()
            } else {
                windowFx.setWindowGeometry(mainWin, rx, ry, rw, rh)
                mainWin.pendingWindowGeom = { x: rx, y: ry, width: rw, height: rh }
                applyPendingGeomTimer.restart()
            }
        }
        windowFx.applyEffects(mainWin, KeplrTheme.glassEnabled, KeplrTheme.isLight, keplr.alwaysOnTop || keplr.pipActive)
        mainWin.wakeControls()
    }

    function toggleFullscreen() {
        if (mainWin.isFullscreen) {
            mainWin.exitFullscreen()
        } else {
            mainWin.enterFullscreen()
        }
    }

    function performHeaderDrag(dragHost, pressPos, mouse) {
        if (mainWin.isFullscreen || mainWin.isPipMode) return false
        var dx = mouse.x - pressPos.x
        var dy = mouse.y - pressPos.y
        if (mainWin.visibility === Window.Maximized) {
            var snap = mainWin.lastStableWindowedGeom
            var rw = snap ? Math.max(680, snap.width) : Math.max(680, Number(keplr.settings["appearance.windowWidth"] ?? 1280))
            var rh = snap ? Math.max(420, snap.height) : Math.max(420, Number(keplr.settings["appearance.windowHeight"] ?? 780))
            var ratioX = Math.max(0.15, Math.min(0.85, pressPos.x / Math.max(1, dragHost.width)))
            var gp = dragHost.mapToGlobal(mouse.x, mouse.y)
            var nx = Math.round(gp.x - rw * ratioX)
            var ny = Math.max(0, Math.round(gp.y - Math.min(pressPos.y, 32)))
            windowFx.restoreForDrag(mainWin, nx, ny, rw, rh)
            mainWin.lastStableWindowedGeom = { x: nx, y: ny, width: rw, height: rh }
            reapplyEffectsTimer.restart()
            if (!mainWin.startSystemMove()) {
                return false
            }
            return true
        }
        if (!mainWin.startSystemMove()) {
            mainWin.x += dx
            mainWin.y += dy
            return false
        }
        return true
    }

    function openContextMenuAt(cx, cy) {
        var mx = Math.max(8, Math.min(rootFocusItem.width - contextMenu.implicitWidth - 8, cx))
        var my = Math.max(8, Math.min(rootFocusItem.height - Math.min(contextMenu.implicitHeight, 440) - 8, cy))
        contextMenu.popup(rootFocusItem, mx, my)
    }

    Timer {
        id: hideTimer
        interval: Math.max(550, mainWin.autoHideDelayMs)
        repeat: false
        onTriggered: {
            if (!keplr.playback.hasMedia || !keplr.playback.playing) {
                return
            }
            if (mainWin.controlsHovered
                || contextMenu.opened
                || mainAppMenu.opened
                || overlayTransport.popupMenuOpened) {
                hideTimer.restart()
                return
            }
            mainWin.controlsRevealed = false
        }
    }

    Timer {
        id: saveGeometryTimer
        interval: 350
        repeat: false
        onTriggered: {
            if (mainWin.visibility === Window.Windowed
                && !keplr.pipActive
                && !applyPendingGeomTimer.running
                && mainWin.pendingWindowGeom === null) {
                keplr.setSetting("appearance.windowWidth", mainWin.width)
                keplr.setSetting("appearance.windowHeight", mainWin.height)
            }
        }
    }

    Timer {
        id: applyPendingGeomTimer
        interval: 55
        repeat: false
        onTriggered: {
            if (mainWin.pendingWindowGeom !== null && mainWin.visibility === Window.Windowed) {
                var g = mainWin.pendingWindowGeom
                mainWin.pendingWindowGeom = null
                windowFx.setWindowGeometry(mainWin, g.x, g.y, g.width, g.height)
            }
            mainWin.recordStableGeom()
            windowFx.applyEffects(mainWin, KeplrTheme.glassEnabled, KeplrTheme.isLight, keplr.alwaysOnTop || keplr.pipActive)
        }
    }

    Timer {
        id: reapplyEffectsTimer
        interval: 40
        repeat: false
        onTriggered: {
            windowFx.applyEffects(mainWin, KeplrTheme.glassEnabled, KeplrTheme.isLight, keplr.alwaysOnTop || keplr.pipActive)
        }
    }

    onXChanged: recordStableGeom()
    onYChanged: recordStableGeom()
    onWidthChanged: {
        recordStableGeom()
        if (mainWin.visibility === Window.Windowed && !keplr.pipActive && !applyPendingGeomTimer.running) {
            saveGeometryTimer.restart()
        }
    }
    onHeightChanged: {
        recordStableGeom()
        if (mainWin.visibility === Window.Windowed && !keplr.pipActive && !applyPendingGeomTimer.running) {
            saveGeometryTimer.restart()
        }
    }
    onVisibilityChanged: {
        recordStableGeom()
        windowFx.applyEffects(mainWin, KeplrTheme.glassEnabled, KeplrTheme.isLight, keplr.alwaysOnTop || keplr.pipActive)
        reapplyEffectsTimer.restart()
    }

    Component.onCompleted: {
        mainWin.lastAppliedMode = keplr.interfaceMode
        mainWin.width = Number(keplr.settings["appearance.windowWidth"] ?? 1280)
        mainWin.height = Number(keplr.settings["appearance.windowHeight"] ?? 780)
        recordStableGeom()
        windowFx.applyEffects(mainWin, KeplrTheme.glassEnabled, KeplrTheme.isLight, keplr.alwaysOnTop)
        if (Boolean(keplr.settings["appearance.startFullscreen"] ?? false)) {
            mainWin.enterFullscreen()
        }
    }

    Connections {
        target: keplr
        function onOpenPluginWorkspaceRequested(pluginId) {
            pluginWorkspaceHost.openPlugin(pluginId)
        }
        function onThemeChanged() {
            windowFx.applyEffects(mainWin, KeplrTheme.glassEnabled, KeplrTheme.isLight, keplr.alwaysOnTop || keplr.pipActive)
        }
        function onPipActiveChanged() {
            saveGeometryTimer.stop()
            if (keplr.pipActive) {
                var snap = mainWin.lastStableWindowedGeom
                mainWin.prePipState = {
                    x: snap ? snap.x : mainWin.x,
                    y: snap ? snap.y : mainWin.y,
                    width: snap ? snap.width : mainWin.width,
                    height: snap ? snap.height : mainWin.height,
                    visibility: mainWin.visibility,
                    wasFullscreen: mainWin.isFullscreen,
                    mode: keplr.interfaceMode
                }
                if (mainWin.visibility === Window.FullScreen || mainWin.visibility === Window.Maximized) {
                    mainWin.showNormal()
                }
                var geom = windowFx.screenAvailableGeometry(mainWin)
                var pipW = 480
                var pipH = 270
                var pipX = Math.round(geom.x + geom.width - pipW - 20)
                var pipY = Math.round(geom.y + geom.height - pipH - 20)
                mainWin.pendingWindowGeom = { x: pipX, y: pipY, width: pipW, height: pipH }
                applyPendingGeomTimer.restart()
            } else if (mainWin.prePipState !== null) {
                var st = mainWin.prePipState
                mainWin.prePipState = null
                mainWin.lastAppliedMode = st.mode
                if (keplr.interfaceMode !== st.mode) {
                    keplr.interfaceMode = st.mode
                }
                if (st.wasFullscreen || st.visibility === Window.FullScreen) {
                    mainWin.pendingWindowGeom = null
                    mainWin.enterFullscreen()
                } else if (st.visibility === Window.Maximized) {
                    mainWin.pendingWindowGeom = null
                    mainWin.showMaximized()
                    reapplyEffectsTimer.restart()
                } else {
                    if (mainWin.visibility !== Window.Windowed) {
                        mainWin.showNormal()
                    }
                    mainWin.pendingWindowGeom = { x: st.x, y: st.y, width: st.width, height: st.height }
                    applyPendingGeomTimer.restart()
                }
                mainWin.wakeControls()
            }
        }
        function onLayoutChanged() {
            windowFx.setAlwaysOnTop(mainWin, keplr.alwaysOnTop || keplr.pipActive)
            if (keplr.pipActive) return

            var mode = keplr.interfaceMode
            if (mode !== mainWin.lastAppliedMode) {
                mainWin.lastAppliedMode = mode
                reapplyEffectsTimer.restart()
                mainWin.wakeControls()
            }
        }
        function onPlaybackChanged() {
            var nowPlaying = Boolean(keplr.playback.playing)
            var nowMedia = Boolean(keplr.playback.hasMedia)
            if (nowPlaying !== mainWin.lastPlayingState || nowMedia !== mainWin.lastHasMedia) {
                mainWin.lastPlayingState = nowPlaying
                mainWin.lastHasMedia = nowMedia
                mainWin.wakeControls()
            }
        }
        function onToggleFullscreenRequested() { mainWin.toggleFullscreen() }
        function onOpenFileDialogRequested() { openMediaDlg.open() }
        function onOpenUrlDialogRequested() { openUrlWin.show(); openUrlWin.raise() }
        function onOpenMediaInfoRequested() { mediaInfoWin.show(); mediaInfoWin.raise() }
        function onOpenSettingsRequested() { settingsWin.show(); settingsWin.raise() }
    }

    // Native File Dialogs (always URL-decoded via keplr.urlToLocalPath)
    FileDialog {
        id: openMediaDlg
        objectName: "openMediaDialog"
        title: "Open Media File"
        nameFilters: [
            "Media Files (*.mp4 *.mkv *.avi *.mov *.webm *.wmv *.flv *.m4v *.ts *.m2ts *.mp3 *.flac *.aac *.ogg *.opus *.wav *.m4a)",
            "All Files (*)"
        ]
        onAccepted: keplr.loadFile(keplr.urlToLocalPath(selectedFile.toString()))
    }

    FileDialog {
        id: openSubDlg
        objectName: "openSubDialog"
        title: "Load External Subtitle"
        nameFilters: ["Subtitles (*.srt *.ass *.ssa *.vtt *.sub)", "All Files (*)"]
        onAccepted: {
            keplr.invoke("playback.addExternalSubtitle", { path: keplr.urlToLocalPath(selectedFile.toString()) })
            keplr.showToast("External subtitle loaded")
        }
    }

    // Secondary Native Windows (progressive disclosure)
    MediaInfoDialog { id: mediaInfoWin; objectName: "mediaInfoDialog" }
    OpenUrlDialog { id: openUrlWin; objectName: "openUrlDialog" }
    ClipStudioWindow { id: clipStudioWin; objectName: "clipStudioWindow" }
    AudioEqWindow { id: audioEqWin; objectName: "audioEqWindow" }
    IptvEpgWindow { id: iptvWin; objectName: "iptvEpgWindow" }
    LibraryWindow { id: libraryWin; objectName: "libraryWindow" }
    PluginsWindow {
        id: pluginsWin
        objectName: "pluginsWindow"
        onOpenPluginWorkspaceRequested: function(pluginId) {
            pluginWorkspaceHost.openPlugin(pluginId)
        }
    }
    SettingsWindow { id: settingsWin; objectName: "settingsWindow" }
    AboutDialog { id: aboutWin; objectName: "aboutDialog" }

    // Global Keyboard Shortcut Handler & Dynamic Reactive Shortcut Bindings
    Shortcut {
        sequences: [StandardKey.Cancel]
        enabled: mainWin.isFullscreen && !settingsWin.visible
        onActivated: mainWin.exitFullscreen()
    }

    Repeater {
        model: keplr.shortcuts
        delegate: Item {
            width: 0
            height: 0
            visible: false
            Shortcut {
                readonly property string boundSeq: keplr.shortcutFor(modelData.id, keplr.shortcuts)
                sequence: boundSeq
                context: Qt.WindowShortcut
                enabled: !settingsWin.visible && !openUrlWin.visible && !pluginWorkspaceHost.workspaceOpen && boundSeq.length > 0
                onActivated: rootFocusItem.dispatchShortcut(modelData.id)
            }
        }
    }

    Item {
        id: rootFocusItem
        anchors.fill: parent
        focus: true
        property string lastScAct: ""
        property double lastScMs: 0

        function dispatchShortcut(act) {
            var now = Date.now()
            if (act === lastScAct && (now - lastScMs) < 15) return
            lastScAct = act
            lastScMs = now
            keplr.triggerShortcutAction(act)
        }

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                if (pluginWorkspaceHost.workspaceOpen) {
                    pluginWorkspaceHost.handleBackAction()
                    event.accepted = true
                    return
                }
                if (mainWin.isPipMode) {
                    keplr.pipActive = false
                    event.accepted = true
                    return
                }
                if (mainWin.isFullscreen) {
                    mainWin.exitFullscreen()
                    event.accepted = true
                    return
                }
            }
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_J) {
                if (pluginWorkspaceHost.workspaceOpen) pluginWorkspaceHost.closeWorkspace()
                else {
                    var list = keplr.plugins || []
                    var opened = false
                    for (var i = 0; i < list.length; ++i) {
                        if (list[i].manifest && list[i].manifest.entryQml) {
                            pluginWorkspaceHost.openPlugin(list[i].manifest.id)
                            opened = true
                            break
                        }
                    }
                    if (!opened) { pluginsWin.show(); pluginsWin.raise() }
                }
                event.accepted = true
                return
            }
            if (pluginWorkspaceHost.workspaceOpen) return
            if (event.key === Qt.Key_F11) {
                mainWin.toggleFullscreen()
                event.accepted = true
                return
            }
            if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_P) {
                keplr.pipActive = !keplr.pipActive
                event.accepted = true
                return
            }
            var act = keplr.actionForKeyEvent(event.key, event.modifiers)
            if (act.length > 0) {
                event.accepted = true
                dispatchShortcut(act)
            }
        }

        // Rounded Window Corner Mask matching DWM DWMWCP_ROUND
        Item {
            id: windowCornerMaskRect
            anchors.fill: windowWorkspace
            visible: mainWin.windowRadius > 0
            Rectangle {
                anchors.fill: parent
                radius: mainWin.windowRadius
                color: "#FFFFFF"
            }
        }

        ShaderEffectSource {
            id: windowCornerMaskTex
            anchors.fill: windowWorkspace
            sourceItem: windowCornerMaskRect
            hideSource: true
            live: mainWin.windowRadius > 0
            smooth: true
            visible: false
        }

        // Main Workspace Container (Video extends cleanly behind translucent topBar; masked by windowCornerComposite when Windowed)
        Item {
            id: windowWorkspace
            objectName: "windowWorkspace"
            anchors.fill: parent
            clip: true

            Rectangle {
                id: windowRootBg
                objectName: "windowRootBg"
                anchors.fill: parent
                z: -1
                radius: mainWin.windowRadius
                color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase
            }

            // 1. UNIFIED FRAMELESS HEADER (visible in Standard Mode; hidden in Minimal, PiP, and Fullscreen)
            Item {
                id: topBar
                objectName: "topBar"
                z: 20
                readonly property bool targetVisible: !mainWin.isMinimalOrFs && !mainWin.isPipMode
                opacity: targetVisible ? 1.0 : 0.0
                visible: opacity > 0.01
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 40
                transform: Translate {
                    y: topBar.targetVisible ? 0 : -6
                    Behavior on y { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }
                }
                Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }

                // Same KeplrGlassPanel translucency & blur formula over live video as TransportControls
                KeplrGlassPanel {
                    anchors.fill: parent
                    backdropSource: videoBackdrop
                    glassEnabled: KeplrTheme.glassEnabled
                    isLight: KeplrTheme.isLight
                    baseColor: KeplrTheme.rawBgElevated
                    panelOpacity: KeplrTheme.effectiveAlpha
                    blurIntensity: KeplrTheme.blurIntensity
                    cornerRadius: 0
                    showBorder: false
                    showTopHighlight: false
                }
                Rectangle {
                    visible: !KeplrTheme.glassEnabled
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 1
                    color: KeplrTheme.rawBorder
                }

                // Native Windows Drag-to-Move (Aero Snap) + Double-Click Maximize/Restore across empty bar space
                MouseArea {
                    id: headerDragArea
                    objectName: "headerDragArea"
                    anchors.fill: parent
                    z: 1
                    acceptedButtons: Qt.LeftButton
                    property point pressPos: Qt.point(0, 0)
                    property bool dragStarted: false

                    onPressed: function(mouse) {
                        pressPos = Qt.point(mouse.x, mouse.y)
                        dragStarted = false
                    }
                    onPositionChanged: function(mouse) {
                        if (!pressed) return
                        var dx = mouse.x - pressPos.x
                        var dy = mouse.y - pressPos.y
                        if (!dragStarted && (Math.abs(dx) > 4 || Math.abs(dy) > 4)) {
                            dragStarted = mainWin.performHeaderDrag(headerDragArea, pressPos, mouse)
                        } else if (dragStarted && mainWin.visibility === Window.Windowed) {
                            mainWin.x += dx
                            mainWin.y += dy
                        }
                    }
                    onDoubleClicked: {
                        if (mainWin.visibility === Window.Maximized) mainWin.showNormal()
                        else mainWin.showMaximized()
                    }
                }

                // LEFT ZONE: App Icon, Hamburger Menu, Open File, Stream URL, Standard/Minimal Mode Selector
                RowLayout {
                    id: leftHeaderZone
                    objectName: "leftHeaderZone"
                    z: 2
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Image {
                        source: "qrc:/qt/qml/KeplrUI/assets/icons/icon.png"
                        sourceSize.width: 20
                        sourceSize.height: 20
                        Layout.preferredWidth: 20
                        Layout.preferredHeight: 20
                        fillMode: Image.PreserveAspectFit
                    }

                    ToolButton {
                        id: mainMenuBtn
                        objectName: "mainMenuButton"
                        width: 30; height: 28
                        focusPolicy: Qt.NoFocus
                        ToolTip.visible: hovered && !mainAppMenu.opened; ToolTip.text: "Main Menu"
                        scale: pressed ? 0.97 : 1.0
                        Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                        background: Rectangle {
                            radius: 7
                            color: mainMenuBtn.hovered || mainAppMenu.opened
                                ? KeplrTheme.rawBgHover
                                : "transparent"
                            Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                        }
                        onClicked: {
                            if (mainAppMenu.opened) mainAppMenu.close()
                            else mainAppMenu.popupAlignedTo(mainMenuBtn, false)
                        }
                        contentItem: KeplrIcon {
                            anchors.centerIn: parent
                            name: "menu"
                            size: 15
                            iconColor: KeplrTheme.textPrimary
                        }
                    }

                    KeplrButton {
                        objectName: "headerOpenFileBtn"
                        text: "Open File"
                        variant: "ghost"
                        onClicked: openMediaDlg.open()
                    }

                    KeplrButton {
                        objectName: "headerStreamUrlBtn"
                        text: "Stream URL"
                        variant: "ghost"
                        onClicked: { openUrlWin.show(); openUrlWin.raise() }
                    }

                    KeplrComboBox {
                        objectName: "interfaceModeCombo"
                        Layout.preferredWidth: 108
                        model: ["Standard", "Minimal"]
                        currentIndex: keplr.interfaceMode === "minimal" ? 1 : 0
                        onActivated: function(i) {
                            keplr.interfaceMode = i === 1 ? "minimal" : "standard"
                        }
                    }

                    KeplrButton {
                        id: backToPluginHeaderBtn
                        objectName: "backToPluginHeaderBtn"
                        visible: keplr.activeMediaPluginId !== "" && !pluginWorkspaceHost.workspaceOpen
                        text: "← Back to " + keplr.activeMediaPluginName
                        variant: "primary"
                        onClicked: keplr.exitPluginMediaToWorkspace()
                    }
                }

                // CENTER ZONE: Horizontally centered media filename or KEPLR, strictly bounded between left & right zones
                Item {
                    id: centerHeaderZone
                    objectName: "centerHeaderZone"
                    z: 1
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property real leftBound: leftHeaderZone.x + leftHeaderZone.width + 12
                    readonly property real rightBound: rightHeaderZone.x - 12
                    readonly property real availW: Math.max(0, rightBound - leftBound)
                    readonly property real naturalW: Math.min(availW, Math.max(110, headerTitleText.implicitWidth + 8))
                    x: Math.max(leftBound, Math.min(rightBound - naturalW, (topBar.width - naturalW) / 2))
                    width: naturalW
                    height: parent.height

                    Text {
                        id: headerTitleText
                        objectName: "headerMediaTitle"
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        horizontalAlignment: Text.AlignHCenter
                        text: keplr.playback.hasMedia && keplr.playback.mediaTitle
                            ? keplr.playback.mediaTitle
                            : "KEPLR"
                        color: KeplrTheme.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                }

                // RIGHT ZONE: Custom frameless window controls (Minimize, Maximize/Restore, Close)
                RowLayout {
                    id: rightHeaderZone
                    objectName: "rightHeaderZone"
                    z: 2
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    ToolButton {
                        id: winMinBtn
                        objectName: "winMinimizeBtn"
                        width: 34; height: 28
                        focusPolicy: Qt.NoFocus
                        ToolTip.visible: hovered; ToolTip.text: "Minimize"
                        onClicked: mainWin.showMinimized()
                        scale: pressed ? 0.97 : 1.0
                        Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                        background: Rectangle {
                            radius: 6
                            color: winMinBtn.hovered ? KeplrTheme.rawBgHover : "transparent"
                            Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                        }
                        contentItem: KeplrIcon {
                            anchors.centerIn: parent
                            name: "minimize"
                            size: 12
                            iconColor: KeplrTheme.textSecondary
                        }
                    }

                    ToolButton {
                        id: winMaxBtn
                        objectName: "winMaximizeBtn"
                        width: 34; height: 28
                        focusPolicy: Qt.NoFocus
                        ToolTip.visible: hovered; ToolTip.text: mainWin.visibility === Window.Maximized ? "Restore" : "Maximize"
                        onClicked: {
                            if (mainWin.visibility === Window.Maximized) mainWin.showNormal()
                            else mainWin.showMaximized()
                        }
                        scale: pressed ? 0.97 : 1.0
                        Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                        background: Rectangle {
                            radius: 6
                            color: winMaxBtn.hovered ? KeplrTheme.rawBgHover : "transparent"
                            Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                        }
                        contentItem: KeplrIcon {
                            objectName: "winMaxRestoreIcon"
                            anchors.centerIn: parent
                            name: mainWin.visibility === Window.Maximized ? "restore" : "maximize"
                            size: 12
                            iconColor: KeplrTheme.textSecondary
                        }
                    }

                    ToolButton {
                        id: winCloseBtn
                        objectName: "winCloseBtn"
                        width: 34; height: 28
                        focusPolicy: Qt.NoFocus
                        ToolTip.visible: hovered; ToolTip.text: "Close"
                        onClicked: mainWin.close()
                        scale: pressed ? 0.97 : 1.0
                        Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                        background: Rectangle {
                            radius: 6
                            color: winCloseBtn.hovered ? Qt.rgba(0.91, 0.07, 0.14, 0.90) : "transparent"
                            Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                        }
                        contentItem: KeplrIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 12
                            iconColor: winCloseBtn.hovered ? "#FFFFFF" : KeplrTheme.textPrimary
                        }
                    }
                }
            }

            // 3. VIDEO STAGE + HIDEABLE PLAYLIST SPLIT (Full-height so video shows behind glass topBar)
            RowLayout {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: dockedTransport.visible ? dockedTransport.top : parent.bottom
                layoutDirection: keplr.sidebarSide === "left" ? Qt.RightToLeft : Qt.LeftToRight
                spacing: 0

                // Video Canvas Container (expands to 100% width when playlist is hidden or Minimal/PiP)
                Item {
                    id: videoStage
                    objectName: "videoStage"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    Item {
                        id: videoBackdrop
                        anchors.fill: parent

                        Rectangle {
                            anchors.fill: parent
                            color: keplr.playback.hasMedia
                                ? "#000000"
                                : (KeplrTheme.glassEnabled ? "transparent" : "#05070B")
                        }

                        // Native GPU OpenGL libmpv viewport (always active for glitch-free PiP transitions)
                        MpvVideoItem {
                            id: mainMpvView
                            objectName: "mainMpvView"
                            anchors.fill: parent
                            backend: keplr
                            active: true
                        }
                    }

                    // Video Mouse & Native Right-Click Interaction (z: 1 so Empty State buttons above it receive left clicks!)
                    MouseArea {
                        id: videoMouse
                        objectName: "videoMouse"
                        anchors.fill: parent
                        z: 1
                        visible: !mainWin.isPipMode
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        property real lastMoveX: -1
                        property real lastMoveY: -1
                        cursorShape: (!mainWin.shouldShowOverlayControls && Boolean(keplr.playback.hasMedia))
                            ? Qt.BlankCursor
                            : Qt.ArrowCursor

                        onPositionChanged: function(mouse) {
                            if (lastMoveX < 0 || Math.abs(mouse.x - lastMoveX) >= 2 || Math.abs(mouse.y - lastMoveY) >= 2) {
                                lastMoveX = mouse.x
                                lastMoveY = mouse.y
                                mainWin.wakeControls()
                            }
                        }
                        onEntered: mainWin.wakeControls()
                        onClicked: function(mouse) {
                            rootFocusItem.forceActiveFocus()
                            mainWin.wakeControls()
                            if (mouse.button === Qt.RightButton) {
                                var pt = videoMouse.mapToItem(rootFocusItem, mouse.x, mouse.y)
                                mainWin.openContextMenuAt(pt.x, pt.y)
                            } else if (mouse.button === Qt.LeftButton && keplr.playback.hasMedia) {
                                keplr.togglePause()
                            }
                        }
                        onDoubleClicked: function(mouse) {
                            if (mouse.button === Qt.LeftButton) {
                                mainWin.toggleFullscreen()
                            }
                        }
                        onWheel: function(wheel) {
                            if (keplr.playback.hasMedia) {
                                var delta = wheel.angleDelta.y > 0 ? 5 : -5
                                keplr.setVolume(Number(keplr.playback.volume ?? 85) + delta)
                                mainWin.wakeControls()
                            }
                        }
                    }

                    // Picture-in-Picture Drag & Hover Surface (z: 2)
                    MouseArea {
                        id: pipMouse
                        objectName: "pipMouseArea"
                        anchors.fill: parent
                        z: 2
                        visible: mainWin.isPipMode
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        property point dragStart: Qt.point(0, 0)
                        property bool dragged: false

                        onPressed: function(mouse) {
                            dragStart = Qt.point(mouse.x, mouse.y)
                            dragged = false
                        }
                        onPositionChanged: function(mouse) {
                            if (pressed) {
                                var dx = mouse.x - dragStart.x
                                var dy = mouse.y - dragStart.y
                                if (Math.abs(dx) > 2 || Math.abs(dy) > 2) {
                                    dragged = true
                                }
                                mainWin.x += dx
                                mainWin.y += dy
                            }
                        }
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.RightButton) {
                                var pt = pipMouse.mapToItem(rootFocusItem, mouse.x, mouse.y)
                                mainWin.openContextMenuAt(pt.x, pt.y)
                            } else if (!dragged && keplr.playback.hasMedia) {
                                keplr.togglePause()
                            }
                        }
                        onDoubleClicked: function(mouse) {
                            if (mouse.button === Qt.LeftButton) {
                                keplr.pipActive = false
                            }
                        }
                    }

                    // Clean Empty-State Hero when no media is loaded (z: 5 ABOVE videoMouse so buttons are always clickable!)
                    Column {
                        id: emptyStateOverlay
                        objectName: "emptyStateOverlay"
                        anchors.centerIn: parent
                        z: 5
                        spacing: 12
                        visible: !Boolean(keplr.playback.hasMedia) && !mainWin.isPipMode

                        Image {
                            anchors.horizontalCenter: parent.horizontalCenter
                            source: "qrc:/qt/qml/KeplrUI/assets/icons/icon.png"
                            sourceSize.width: 52
                            sourceSize.height: 52
                            width: 52; height: 52
                            fillMode: Image.PreserveAspectFit
                            opacity: 0.92
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "KEPLR"
                            color: KeplrTheme.accentPrimary
                            font.pixelSize: 12
                            font.bold: true
                            font.letterSpacing: 2.8
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Drop a video, audio, or playlist to play"
                            color: KeplrTheme.textSecondary
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }
                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 10
                            KeplrButton {
                                objectName: "emptyOpenFileBtn"
                                text: "Open Media File…"
                                variant: "primary"
                                onClicked: openMediaDlg.open()
                            }
                            KeplrButton {
                                objectName: "emptyOpenUrlBtn"
                                text: "Open Stream URL…"
                                onClicked: { openUrlWin.show(); openUrlWin.raise() }
                            }
                            KeplrButton {
                                objectName: "emptyLibraryBtn"
                                text: "Media Library"
                                onClicked: { libraryWin.show(); libraryWin.raise() }
                            }
                            Repeater {
                                model: (keplr.plugins || []).filter(function(p) { return p.manifest && p.manifest.entryQml && p.manifest.entryQml.length > 0 })
                                KeplrButton {
                                    objectName: "emptyPluginBtn_" + modelData.manifest.id
                                    text: modelData.manifest.name.replace(" Media Server", "")
                                    onClicked: pluginWorkspaceHost.openPlugin(modelData.manifest.id)
                                }
                            }
                            KeplrButton {
                                objectName: "emptyPluginsBtn"
                                text: "Plugins"
                                onClicked: { pluginsWin.show(); pluginsWin.raise() }
                            }
                        }
                    }

                    // Drag & Drop Media or Playlists
                    DropArea {
                        anchors.fill: parent
                        z: 6
                        onDropped: function(drop) {
                            if (drop.hasUrls && drop.urls.length > 0) {
                                var p = keplr.urlToLocalPath(drop.urls[0].toString())
                                var low = p.toLowerCase()
                                if (low.endsWith(".m3u") || low.endsWith(".m3u8") || low.endsWith(".pls") || low.endsWith(".xspf")) {
                                    keplr.invoke("playlist.importFile", { filePath: p })
                                    keplr.playlistVisible = true
                                } else if (low.endsWith(".keplr-plugin")) {
                                    var inst = keplr.installPluginArchive(p)
                                    if (inst.ok && inst.data && inst.data.manifest) {
                                        keplr.showToast("Installed plugin: " + inst.data.manifest.name)
                                        pluginsWin.show()
                                        pluginsWin.raise()
                                    } else {
                                        keplr.showToast(inst.error || "Plugin install failed")
                                    }
                                } else {
                                    keplr.loadFile(p)
                                }
                            }
                        }
                    }

                    // Stats Telemetry Overlay
                    StatsOverlay {
                        z: 8
                        anchors.top: parent.top
                        anchors.topMargin: topBar.visible ? 54 : 14
                        anchors.left: parent.left
                        anchors.leftMargin: 14
                        visibleOverlay: mainWin.statsVisible && !mainWin.isPipMode
                    }

                    // Dynamic Plugin Video Overlay Host (Skip Intro, Up Next, etc.)
                    PluginOverlayHost {
                        id: pluginOverlayHost
                        objectName: "pluginOverlayHost"
                        workspaceHost: pluginWorkspaceHost
                        z: 9
                        anchors.fill: parent
                        anchors.topMargin: topBar.visible ? 44 : 10
                        anchors.bottomMargin: (dockedTransport.visible || overlayTransport.visible) ? 88 : 18
                    }

                    // OSD / Mode Toast Notification (borderless + smooth slide-in/fade)
                    Item {
                        id: osdToastBanner
                        objectName: "osdToastBanner"
                        property string lastMsg: ""
                        readonly property bool toastActive: keplr.osdToast.length > 0
                        Connections {
                            target: keplr
                            function onOsdToastChanged() {
                                if (keplr.osdToast.length > 0) osdToastBanner.lastMsg = keplr.osdToast
                            }
                        }
                        visible: opacity > 0.01
                        opacity: toastActive ? 1.0 : 0.0
                        z: 9
                        anchors.top: parent.top
                        anchors.topMargin: topBar.visible ? 54 : (minimalTopPill.targetPill ? 62 : 16)
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        width: osdText.implicitWidth + 28
                        height: 32
                        transform: Translate {
                            x: osdToastBanner.toastActive ? 0 : 6
                            Behavior on x { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }
                        }
                        Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }

                        KeplrGlassPanel {
                            anchors.fill: parent
                            backdropSource: videoBackdrop
                            glassEnabled: KeplrTheme.glassEnabled
                            isLight: KeplrTheme.isLight
                            baseColor: KeplrTheme.rawBgElevated
                            panelOpacity: KeplrTheme.effectiveAlpha
                            blurIntensity: KeplrTheme.blurIntensity
                            cornerRadius: KeplrTheme.glassCornerRadius
                            showBorder: false
                            showTopHighlight: false
                        }

                        Text {
                            id: osdText
                            anchors.centerIn: parent
                            text: osdToastBanner.lastMsg
                            color: KeplrTheme.textPrimary
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }

                    // PiP Floating Hover HUD (Play/Pause, Mute, Exit PiP)
                    Item {
                        id: pipHoverHud
                        objectName: "pipHoverHud"
                        z: 10
                        readonly property bool targetPipHud: mainWin.isPipMode && (pipMouse.containsMouse || pipHudHover.hovered || !Boolean(keplr.playback.playing))
                        opacity: targetPipHud ? 1.0 : 0.0
                        visible: opacity > 0.01
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: 10
                        height: 38
                        Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutCubic } }

                        KeplrGlassPanel {
                            anchors.fill: parent
                            backdropSource: videoBackdrop
                            glassEnabled: KeplrTheme.glassEnabled
                            isLight: KeplrTheme.isLight
                            baseColor: KeplrTheme.rawBgElevated
                            panelOpacity: Math.max(0.75, KeplrTheme.effectiveAlpha)
                            blurIntensity: KeplrTheme.blurIntensity
                            cornerRadius: KeplrTheme.glassCornerRadius
                            showBorder: false
                            showTopHighlight: false
                        }

                        HoverHandler { id: pipHudHover }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 6

                            ToolButton {
                                objectName: "pipPlayPauseBtn"
                                width: 28; height: 28
                                focusPolicy: Qt.NoFocus
                                ToolTip.visible: hovered; ToolTip.text: keplr.playback.playing ? "Pause" : "Play"
                                onClicked: keplr.togglePause()
                                background: Rectangle { radius: 7; color: parent.hovered ? KeplrTheme.rawBgHover : "transparent" }
                                contentItem: KeplrIcon {
                                    anchors.centerIn: parent
                                    name: keplr.playback.playing ? "pause" : "play"
                                    size: 13
                                    iconColor: KeplrTheme.textPrimary
                                }
                            }

                            ToolButton {
                                objectName: "pipMuteBtn"
                                width: 28; height: 28
                                focusPolicy: Qt.NoFocus
                                ToolTip.visible: hovered; ToolTip.text: keplr.playback.muted ? "Unmute" : "Mute"
                                onClicked: keplr.toggleMute()
                                background: Rectangle { radius: 7; color: parent.hovered ? KeplrTheme.rawBgHover : "transparent" }
                                contentItem: KeplrIcon {
                                    anchors.centerIn: parent
                                    name: keplr.playback.muted ? "mute" : "volume"
                                    size: 13
                                    iconColor: KeplrTheme.textPrimary
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: keplr.playback.mediaTitle || "Keplr PiP"
                                color: KeplrTheme.textPrimary
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }

                            KeplrButton {
                                objectName: "exitPipButton"
                                text: "Exit PiP"
                                variant: "primary"
                                implicitHeight: 24
                                leftPadding: 10; rightPadding: 10
                                onClicked: keplr.pipActive = false
                            }
                        }
                    }

                    // MINIMAL MODE / FULLSCREEN FLOATING GLASS TOP PILL (borderless + smooth auto-hide slide/fade)
                    Item {
                        id: minimalTopPill
                        objectName: "minimalTopPill"
                        z: 10
                        readonly property bool targetPill: !mainWin.isPipMode && mainWin.isMinimalOrFs && mainWin.shouldShowOverlayControls
                        opacity: targetPill ? 1.0 : 0.0
                        visible: opacity > 0.01
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: 14
                        height: 40
                        transform: Translate {
                            y: minimalTopPill.targetPill ? 0 : -6
                            Behavior on y { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }
                        }
                        Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }

                        KeplrGlassPanel {
                            anchors.fill: parent
                            backdropSource: videoBackdrop
                            glassEnabled: KeplrTheme.glassEnabled
                            isLight: KeplrTheme.isLight
                            baseColor: KeplrTheme.rawBgElevated
                            panelOpacity: KeplrTheme.effectiveAlpha
                            blurIntensity: KeplrTheme.blurIntensity
                            cornerRadius: KeplrTheme.glassCornerRadius
                            showBorder: false
                            showTopHighlight: false
                        }

                        HoverHandler {
                            onHoveredChanged: {
                                mainWin.topPillHovered = hovered
                                mainWin.wakeControls()
                            }
                        }

                        MouseArea {
                            id: minimalHeaderDragArea
                            objectName: "minimalHeaderDragArea"
                            anchors.fill: parent
                            z: 0
                            acceptedButtons: Qt.LeftButton
                            property point pressPos: Qt.point(0, 0)
                            property bool dragStarted: false

                            onPressed: function(mouse) {
                                pressPos = Qt.point(mouse.x, mouse.y)
                                dragStarted = false
                            }
                            onPositionChanged: function(mouse) {
                                if (!pressed) return
                                var dx = mouse.x - pressPos.x
                                var dy = mouse.y - pressPos.y
                                if (!dragStarted && (Math.abs(dx) > 4 || Math.abs(dy) > 4)) {
                                    dragStarted = mainWin.performHeaderDrag(minimalHeaderDragArea, pressPos, mouse)
                                } else if (dragStarted && mainWin.visibility === Window.Windowed) {
                                    mainWin.x += dx
                                    mainWin.y += dy
                                }
                            }
                            onDoubleClicked: {
                                if (mainWin.isFullscreen) return
                                if (mainWin.visibility === Window.Maximized) mainWin.showNormal()
                                else mainWin.showMaximized()
                            }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 8
                            z: 2
                            spacing: 6

                            Image {
                                source: "qrc:/qt/qml/KeplrUI/assets/icons/icon.png"
                                sourceSize.width: 18
                                sourceSize.height: 18
                                Layout.preferredWidth: 18
                                Layout.preferredHeight: 18
                                fillMode: Image.PreserveAspectFit
                            }
                            Text {
                                text: keplr.playback.mediaTitle || "Keplr"
                                color: KeplrTheme.textPrimary
                                font.pixelSize: 13
                                font.bold: true
                                elide: Text.ElideMiddle
                                Layout.fillWidth: true
                            }
                            KeplrButton {
                                objectName: "minimalBackToPluginBtn"
                                visible: keplr.activeMediaPluginId !== ""
                                text: "← " + keplr.activeMediaPluginName
                                variant: "primary"
                                onClicked: keplr.exitPluginMediaToWorkspace()
                            }
                            KeplrButton {
                                objectName: "exitMinimalModeBtn"
                                visible: mainWin.isMinimalMode
                                text: "Exit Minimal Mode"
                                onClicked: keplr.interfaceMode = "standard"
                            }
                            ToolButton {
                                objectName: "minimalFullscreenBtn"
                                width: 30; height: 28
                                focusPolicy: Qt.NoFocus
                                ToolTip.visible: hovered
                                ToolTip.text: mainWin.isFullscreen ? "Exit Fullscreen (F)" : "Fullscreen (F)"
                                onClicked: mainWin.toggleFullscreen()
                                scale: pressed ? 0.97 : 1.0
                                Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                                background: Rectangle {
                                    radius: 6
                                    color: parent.hovered ? KeplrTheme.rawBgHover : "transparent"
                                    Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                                }
                                contentItem: KeplrIcon {
                                    anchors.centerIn: parent
                                    name: mainWin.isFullscreen ? "fullscreenExit" : "fullscreen"
                                    size: 13
                                    iconColor: mainWin.isFullscreen ? KeplrTheme.accentPrimary : KeplrTheme.textPrimary
                                }
                            }
                            Rectangle {
                                visible: mainWin.isMinimalMode
                                Layout.preferredWidth: 1
                                Layout.preferredHeight: 16
                                color: KeplrTheme.glassBorderColor
                            }
                            ToolButton {
                                objectName: "minimalWinMinimizeBtn"
                                visible: mainWin.isMinimalMode
                                width: 32; height: 28
                                focusPolicy: Qt.NoFocus
                                ToolTip.visible: hovered; ToolTip.text: "Minimize"
                                onClicked: mainWin.showMinimized()
                                scale: pressed ? 0.97 : 1.0
                                Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                                background: Rectangle {
                                    radius: 6
                                    color: parent.hovered ? KeplrTheme.rawBgHover : "transparent"
                                    Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                                }
                                contentItem: KeplrIcon {
                                    anchors.centerIn: parent
                                    name: "minimize"
                                    size: 12
                                    iconColor: KeplrTheme.textSecondary
                                }
                            }
                            ToolButton {
                                objectName: "minimalWinMaximizeBtn"
                                visible: mainWin.isMinimalMode
                                width: 32; height: 28
                                focusPolicy: Qt.NoFocus
                                ToolTip.visible: hovered; ToolTip.text: mainWin.visibility === Window.Maximized ? "Restore" : "Maximize"
                                onClicked: {
                                    if (mainWin.visibility === Window.Maximized) mainWin.showNormal()
                                    else mainWin.showMaximized()
                                }
                                scale: pressed ? 0.97 : 1.0
                                Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                                background: Rectangle {
                                    radius: 6
                                    color: parent.hovered ? KeplrTheme.rawBgHover : "transparent"
                                    Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                                }
                                contentItem: KeplrIcon {
                                    objectName: "minimalWinMaxRestoreIcon"
                                    anchors.centerIn: parent
                                    name: mainWin.visibility === Window.Maximized ? "restore" : "maximize"
                                    size: 12
                                    iconColor: KeplrTheme.textSecondary
                                }
                            }
                            ToolButton {
                                id: minWinCloseBtn
                                objectName: "minimalWinCloseBtn"
                                visible: mainWin.isMinimalMode
                                width: 32; height: 28
                                focusPolicy: Qt.NoFocus
                                ToolTip.visible: hovered; ToolTip.text: "Close"
                                onClicked: mainWin.close()
                                scale: pressed ? 0.97 : 1.0
                                Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                                background: Rectangle {
                                    radius: 6
                                    color: minWinCloseBtn.hovered ? Qt.rgba(0.91, 0.07, 0.14, 0.90) : "transparent"
                                    Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                                }
                                contentItem: KeplrIcon {
                                    anchors.centerIn: parent
                                    name: "close"
                                    size: 12
                                    iconColor: minWinCloseBtn.hovered ? "#FFFFFF" : KeplrTheme.textPrimary
                                }
                            }
                        }
                    }

                    // Floating Overlay Transport Bar (Minimal, Fullscreen, or Auto-Hide Standard)
                    TransportControls {
                        id: overlayTransport
                        objectName: "overlayTransport"
                        z: 10
                        backdropSource: videoBackdrop
                        readonly property bool targetOverlay: !mainWin.isPipMode && (mainWin.isMinimalOrFs || mainWin.autoHideEnabled) && mainWin.shouldShowOverlayControls
                        opacity: targetOverlay ? 1.0 : 0.0
                        visible: opacity > 0.01
                        readonly property bool liftSubtitles: targetOverlay && Boolean(keplr.playback.hasMedia)
                        function syncSubPos(force) {
                            var want = liftSubtitles ? "85" : "100"
                            if (force || overlayTransport._lastSubPos !== want) {
                                overlayTransport._lastSubPos = want
                                keplr.invoke("playback.setMpvProperty", { name: "sub-pos", value: want })
                            }
                        }
                        onLiftSubtitlesChanged: syncSubPos(true)
                        Connections {
                            target: keplr
                            function onPlaybackChanged() { overlayTransport.syncSubPos(false) }
                            function onSettingsChanged() { overlayTransport.syncSubPos(true) }
                        }
                        property string _lastSubPos: ""
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: mainWin.isFullscreen ? 18 : 12
                        mode: mainWin.isMinimalMode ? "minimal" : keplr.interfaceMode
                        isFullscreen: mainWin.isFullscreen
                        transform: Translate {
                            y: overlayTransport.targetOverlay ? 0 : 6
                            Behavior on y { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }
                        }
                        Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }
                        onOpenFileClicked: openMediaDlg.open()
                        onToggleFullscreenClicked: mainWin.toggleFullscreen()
                        onOpenExternalSubRequested: openSubDlg.open()
                        onOpenMediaInfoRequested: { mediaInfoWin.show(); mediaInfoWin.raise() }
                        onOpenAudioEqRequested: { audioEqWin.show(); audioEqWin.raise() }
                        onToggleStatsRequested: mainWin.statsVisible = !mainWin.statsVisible
                        onOpenContextMenuRequested: {
                            var pt = overlayTransport.mapToItem(rootFocusItem, overlayTransport.width - 240, -10)
                            mainWin.openContextMenuAt(pt.x, Math.max(20, pt.y - 260))
                        }

                        onPopupMenuOpenedChanged: {
                            if (!popupMenuOpened) mainWin.wakeControls()
                        }
                        HoverHandler {
                            onHoveredChanged: {
                                mainWin.transportHovered = hovered
                                mainWin.wakeControls()
                            }
                        }
                    }
                }

                // Hideable & Resizable Playlist Sidebar (Zero space reserved when hidden + smooth drawer transition!)
                PlaylistDrawer {
                    id: playlistDrawer
                    objectName: "playlistDrawer"
                    readonly property bool targetOpen: keplr.playlistVisible && !mainWin.isFullscreen && !mainWin.isMinimalMode && !mainWin.isPipMode
                    Layout.preferredWidth: targetOpen ? keplr.playlistWidth : 0
                    opacity: targetOpen ? 1.0 : 0.0
                    visible: Layout.preferredWidth > 1 || targetOpen
                    Layout.fillHeight: true
                    Layout.topMargin: topBar.visible ? topBar.height : 0
                    Behavior on Layout.preferredWidth {
                        enabled: !playlistDrawer.resizing
                        NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint }
                    }
                    Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }
                }
            }

            // Docked Bottom Bar (when Auto-Hide is disabled in Standard mode)
            TransportControls {
                id: dockedTransport
                objectName: "dockedTransport"
                backdropSource: videoBackdrop
                floating: false
                visible: !mainWin.isMinimalOrFs && !mainWin.autoHideEnabled && !mainWin.isPipMode
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                mode: keplr.interfaceMode
                isFullscreen: mainWin.isFullscreen
                onOpenFileClicked: openMediaDlg.open()
                onToggleFullscreenClicked: mainWin.toggleFullscreen()
                onOpenExternalSubRequested: openSubDlg.open()
                onOpenMediaInfoRequested: { mediaInfoWin.show(); mediaInfoWin.raise() }
                onOpenAudioEqRequested: { audioEqWin.show(); audioEqWin.raise() }
                onToggleStatsRequested: mainWin.statsVisible = !mainWin.statsVisible
                onOpenContextMenuRequested: {
                    mainWin.openContextMenuAt(mainWin.width - 250, mainWin.height - 320)
                }
            }

            // Dynamic Standalone Plugin Workspace Host
            PluginWorkspaceHost {
                id: pluginWorkspaceHost
                backdropSource: videoBackdrop
                z: 18
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.top: topBar.visible ? topBar.bottom : parent.top
            }
        }

        ShaderEffectSource {
            id: windowWorkspaceTex
            anchors.fill: windowWorkspace
            sourceItem: windowWorkspace
            hideSource: mainWin.windowRadius > 0
            live: mainWin.windowRadius > 0
            smooth: true
            visible: false
        }

        MultiEffect {
            id: windowCornerComposite
            anchors.fill: windowWorkspace
            z: 1
            visible: mainWin.windowRadius > 0
            source: windowWorkspaceTex
            autoPaddingEnabled: false
            maskEnabled: true
            maskSource: windowCornerMaskTex
            maskThresholdMin: 0.5
            maskSpreadAtMin: 0.3
        }

        // Native Frameless Perimeter Resize Handles (Edge & Corner system resize + cursors)
        Item {
            anchors.fill: parent
            z: 50
            visible: mainWin.visibility === Window.Windowed && !mainWin.isFullscreen

            MouseArea { anchors { top: parent.top; bottom: parent.bottom; left: parent.left; topMargin: 8; bottomMargin: 8 } width: 5; cursorShape: Qt.SizeHorCursor; onPressed: mainWin.startSystemResize(Qt.LeftEdge) }
            MouseArea { anchors { top: parent.top; bottom: parent.bottom; right: parent.right; topMargin: 8; bottomMargin: 8 } width: 5; cursorShape: Qt.SizeHorCursor; onPressed: mainWin.startSystemResize(Qt.RightEdge) }
            MouseArea { anchors { top: parent.top; left: parent.left; right: parent.right; leftMargin: 8; rightMargin: 8 } height: 3; cursorShape: Qt.SizeVerCursor; onPressed: mainWin.startSystemResize(Qt.TopEdge) }
            MouseArea { anchors { bottom: parent.bottom; left: parent.left; right: parent.right; leftMargin: 8; rightMargin: 8 } height: 5; cursorShape: Qt.SizeVerCursor; onPressed: mainWin.startSystemResize(Qt.BottomEdge) }

            MouseArea { anchors { top: parent.top; left: parent.left } width: 8; height: 6; cursorShape: Qt.SizeFDiagCursor; onPressed: mainWin.startSystemResize(Qt.TopEdge | Qt.LeftEdge) }
            MouseArea { anchors { top: parent.top; right: parent.right } width: 8; height: 6; cursorShape: Qt.SizeBDiagCursor; onPressed: mainWin.startSystemResize(Qt.TopEdge | Qt.RightEdge) }
            MouseArea { anchors { bottom: parent.bottom; left: parent.left } width: 8; height: 8; cursorShape: Qt.SizeBDiagCursor; onPressed: mainWin.startSystemResize(Qt.BottomEdge | Qt.LeftEdge) }
            MouseArea { anchors { bottom: parent.bottom; right: parent.right } width: 8; height: 8; cursorShape: Qt.SizeFDiagCursor; onPressed: mainWin.startSystemResize(Qt.BottomEdge | Qt.RightEdge) }
        }

        // Main Application Menu (anchored left-aligned under top-left hamburger button)
        MainAppMenu {
            id: mainAppMenu
            objectName: "mainAppMenu"
            isFullscreen: mainWin.isFullscreen
            onOpenFileRequested: openMediaDlg.open()
            onOpenUrlRequested: { openUrlWin.show(); openUrlWin.raise() }
            onOpenMediaInfoRequested: { mediaInfoWin.show(); mediaInfoWin.raise() }
            onOpenClipStudioRequested: { clipStudioWin.show(); clipStudioWin.raise() }
            onOpenIptvRequested: { iptvWin.show(); iptvWin.raise() }
            onOpenPluginRequested: function(pluginId) { pluginWorkspaceHost.openPlugin(pluginId) }
            onOpenLibraryRequested: { libraryWin.show(); libraryWin.raise() }
            onOpenAudioEqRequested: { audioEqWin.show(); audioEqWin.raise() }
            onOpenPluginsRequested: { pluginsWin.show(); pluginsWin.raise() }
            onOpenSettingsRequested: { settingsWin.show(); settingsWin.raise() }
            onOpenAboutRequested: { aboutWin.show(); aboutWin.raise() }
            onToggleStatsRequested: mainWin.statsVisible = !mainWin.statsVisible
            onToggleFullscreenRequested: mainWin.toggleFullscreen()
        }

        // VLC-Style Native Video Context Menu (right-click clamped inside window)
        VideoContextMenu {
            id: contextMenu
            objectName: "contextMenu"
            isFullscreen: mainWin.isFullscreen
            onOpenFileRequested: openMediaDlg.open()
            onOpenUrlRequested: { openUrlWin.show(); openUrlWin.raise() }
            onOpenExternalSubRequested: openSubDlg.open()
            onOpenMediaInfoRequested: { mediaInfoWin.show(); mediaInfoWin.raise() }
            onOpenClipStudioRequested: { clipStudioWin.show(); clipStudioWin.raise() }
            onOpenIptvRequested: { iptvWin.show(); iptvWin.raise() }
            onOpenPluginRequested: function(pluginId) { pluginWorkspaceHost.openPlugin(pluginId) }
            onOpenLibraryRequested: { libraryWin.show(); libraryWin.raise() }
            onOpenAudioEqRequested: { audioEqWin.show(); audioEqWin.raise() }
            onOpenPluginsRequested: { pluginsWin.show(); pluginsWin.raise() }
            onOpenSettingsRequested: { settingsWin.show(); settingsWin.raise() }
            onToggleStatsRequested: mainWin.statsVisible = !mainWin.statsVisible
            onToggleFullscreenRequested: mainWin.toggleFullscreen()
        }
    }
}
