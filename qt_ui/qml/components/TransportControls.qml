import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI

Item {
    id: root
    property var theme: keplr.theme
    property Item backdropSource: null
    property string mode: keplr.interfaceMode // "standard" | "minimal"
    property bool minimal: mode === "minimal"
    property bool isFullscreen: false
    property bool floating: true
    property bool glassMode: KeplrTheme.glassEnabled
    property real panelOpacity: KeplrTheme.effectiveAlpha
    property int cornerRadius: KeplrTheme.glassCornerRadius
    property bool popupMenuOpened: audioMenu.opened || subMenu.opened || videoMenu.opened || volPopup.opened
    property bool manualPinnedCollapsed: false
    property bool manualExpandedOverride: false

    signal openFileClicked()
    signal toggleFullscreenClicked()
    signal openExternalSubRequested()
    signal openMediaInfoRequested()
    signal openAudioEqRequested()
    signal toggleStatsRequested()
    signal openContextMenuRequested()

    height: minimal ? 66 : 76

    KeplrGlassPanel {
        anchors.fill: parent
        backdropSource: root.backdropSource
        glassEnabled: root.glassMode
        isLight: KeplrTheme.isLight
        baseColor: KeplrTheme.rawBgElevated
        panelOpacity: root.panelOpacity
        blurIntensity: KeplrTheme.blurIntensity
        cornerRadius: root.floating ? root.cornerRadius : 0
        showBorder: false
        showTopHighlight: false
    }

    readonly property var pb: keplr.playback
    readonly property int seekStep: keplr.seekStepSeconds
    readonly property var buttons: keplr.layout.toolbarButtons ?? [
        "prev", "seekBack", "playPause", "stop", "seekFwd", "next",
        "audioMenu", "subMenu", "videoMenu",
        "volume", "pip", "repeat", "playlist", "fullscreen"
    ]
    readonly property var defaultRightOrder: ["audioMenu", "subMenu", "videoMenu", "volume", "pip", "repeat", "playlist"]
    readonly property var rightOrder: {
        var raw = keplr.layout.rightButtonOrder ?? defaultRightOrder
        var out = []
        for (var i = 0; i < raw.length; ++i) {
            if (defaultRightOrder.indexOf(raw[i]) >= 0 && out.indexOf(raw[i]) < 0) out.push(raw[i])
        }
        for (var j = 0; j < defaultRightOrder.length; ++j) {
            if (out.indexOf(defaultRightOrder[j]) < 0) out.push(defaultRightOrder[j])
        }
        return out
    }
    readonly property var pinnedRightIds: keplr.layout.pinnedRightButtons ?? []
    readonly property string pinnedRightSide: String(keplr.layout.pinnedRightSide ?? "right") === "left" ? "left" : "right"
    readonly property var drawerButtonIds: {
        if (root.minimal) return []
        var out = []
        for (var i = 0; i < rightOrder.length; ++i) {
            var id = rightOrder[i]
            if (buttons.indexOf(id) >= 0 && pinnedRightIds.indexOf(id) < 0) out.push(id)
        }
        return out
    }
    readonly property var pinnedLeftIds: {
        if (root.minimal || pinnedRightSide !== "left") return []
        var out = []
        for (var i = 0; i < rightOrder.length; ++i) {
            var id = rightOrder[i]
            if (buttons.indexOf(id) >= 0 && pinnedRightIds.indexOf(id) >= 0) out.push(id)
        }
        return out
    }
    readonly property var pinnedRightEndIds: {
        if (root.minimal) return ["volume"]
        if (pinnedRightSide !== "right") return []
        var out = []
        for (var i = 0; i < rightOrder.length; ++i) {
            var id = rightOrder[i]
            if (buttons.indexOf(id) >= 0 && pinnedRightIds.indexOf(id) >= 0) out.push(id)
        }
        return out
    }
    readonly property bool isLight: KeplrTheme.isLight
    readonly property color iconNormal: KeplrTheme.textSecondary
    readonly property color iconHoverBg: isLight ? Qt.rgba(0, 0, 0, 0.08) : KeplrTheme.rawBgHover
    readonly property color accentCol: KeplrTheme.accentPrimary
    readonly property int btnSize: minimal ? 30 : 32
    readonly property int iconPx: 14

    property var audioDevices: []

    function popupAbove(popupItem, anchorBtn) {
        if (!popupItem || !anchorBtn) return
        if (popupItem.opened) { popupItem.close(); return }
        var pt = anchorBtn.mapToItem(root, anchorBtn.width / 2 - popupItem.implicitWidth / 2, -popupItem.implicitHeight - 6)
        var winW = Window.window ? Window.window.width : root.width
        var rootOrigin = root.mapToItem(null, 0, 0)
        var maxX = winW - rootOrigin.x - popupItem.implicitWidth - 8
        var minX = 8 - rootOrigin.x
        var cx = Math.max(minX, Math.min(maxX, pt.x))
        if (typeof popupItem.popup === "function") {
            popupItem.popup(root, cx, -popupItem.implicitHeight - 6)
        } else {
            popupItem.x = cx
            popupItem.y = -popupItem.height - 6
            popupItem.open()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.topMargin: 5
        anchors.bottomMargin: 7
        spacing: 4

        TimelineBar {
            Layout.fillWidth: true
            implicitHeight: 22
            position: Number(pb.position ?? 0)
            duration: Number(pb.duration ?? 0)
            seekable: Boolean(pb.seekable)
            hasMedia: Boolean(pb.hasMedia)
            mediaSource: String(pb.currentPath ?? "")
            accentStart: KeplrTheme.gradientStart
            accentEnd: KeplrTheme.gradientEnd
            trackBg: KeplrTheme.rawBgSurface
            textColor: KeplrTheme.textPrimary
            surfaceBg: KeplrTheme.rawBgElevated
            borderColor: KeplrTheme.glassBorderColor
        }

        Item {
            id: controlsRow
            objectName: "controlsRow"
            Layout.fillWidth: true
            Layout.preferredHeight: 36

            readonly property real expandedRightWidth: rightDrawerRow.implicitWidth
                + (rightPinnedLeftRow.visible ? rightPinnedLeftRow.implicitWidth + 4 : 0)
                + (rightPinnedRow.visible ? rightPinnedRow.implicitWidth + 4 : 0)
                + (rightCollapseBtn.visible ? (rightCollapseBtn.width + 4) : 0)
                + (fullscreenSlot.visible ? (fullscreenSlot.width + 4) : 0)
            readonly property real expandedGap: (width - transportCluster.width) / 2 - expandedRightWidth
            readonly property bool autoCollapsed: !root.minimal && root.drawerButtonIds.length > 0 && width > 0 && expandedGap < 16
            onAutoCollapsedChanged: {
                if (!autoCollapsed) root.manualExpandedOverride = false
            }
            readonly property bool rightCollapsed: !root.minimal && root.drawerButtonIds.length > 0 && (root.manualPinnedCollapsed || (autoCollapsed && !root.manualExpandedOverride))

            // Left: Time Display (current / clickable total <-> live remaining)
            Row {
                id: timeDisplay
                objectName: "timeDisplay"
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 0

                readonly property bool showRemaining: Boolean(keplr.settings["playback.showRemainingTime"] ?? false)
                readonly property double posSec: Math.max(0, Number(pb.position ?? 0))
                readonly property double durSec: Math.max(0, Number(pb.duration ?? 0))
                readonly property double remSec: Math.max(0, durSec - posSec)

                Text {
                    id: currentTimeLabel
                    objectName: "currentTimeLabel"
                    anchors.verticalCenter: parent.verticalCenter
                    text: keplr.formatDuration(timeDisplay.posSec) + " / "
                    color: KeplrTheme.textPrimary
                    font.pixelSize: 12
                    font.family: "Consolas"
                }

                Rectangle {
                    id: durationToggleBtn
                    objectName: "durationToggleButton"
                    anchors.verticalCenter: parent.verticalCenter
                    width: durationTimeLabel.implicitWidth + 8
                    height: durationTimeLabel.implicitHeight + 4
                    radius: 4
                    color: durationHoverArea.containsMouse ? root.iconHoverBg : "transparent"
                    Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }

                    Text {
                        id: durationTimeLabel
                        objectName: "durationTimeLabel"
                        anchors.centerIn: parent
                        text: timeDisplay.showRemaining
                            ? ("-" + keplr.formatDuration(timeDisplay.remSec))
                            : keplr.formatDuration(timeDisplay.durSec)
                        color: timeDisplay.showRemaining ? KeplrTheme.accentPrimary : KeplrTheme.textPrimary
                        font.pixelSize: 12
                        font.family: "Consolas"
                    }

                    MouseArea {
                        id: durationHoverArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton
                        onClicked: keplr.setSetting("playback.showRemainingTime", !timeDisplay.showRemaining)
                    }

                    ToolTip.visible: durationHoverArea.containsMouse
                    ToolTip.text: timeDisplay.showRemaining
                        ? "Remaining time — click to show total duration"
                        : "Total duration — click to show remaining time"
                }
            }

            // Dead-Center: Transport Controls strictly anchored at 50% width regardless of side widths
            Row {
                id: transportCluster
                objectName: "transportCluster"
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                // Previous (hidden in Minimal)
                ToolButton {
                    visible: !root.minimal && buttons.indexOf("prev") >= 0
                    width: root.btnSize; height: root.btnSize
                    focusPolicy: Qt.NoFocus
                    onClicked: keplr.playPrevious()
                    ToolTip.visible: hovered; ToolTip.text: "Previous (P)"
                    scale: pressed ? 0.97 : 1.0
                    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                    background: Rectangle {
                        radius: 8
                        color: parent.hovered ? root.iconHoverBg : "transparent"
                        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                    }
                    contentItem: KeplrIcon { anchors.centerIn: parent; name: "prev"; size: root.iconPx; iconColor: root.iconNormal }
                }

                // Customizable Rewind (-seekStepSeconds) — immediately left of Play/Pause
                ToolButton {
                    objectName: "seekBackButton"
                    visible: buttons.indexOf("seekBack") >= 0 || root.minimal
                    width: root.btnSize + 4; height: root.btnSize
                    enabled: Boolean(pb.hasMedia)
                    focusPolicy: Qt.NoFocus
                    onClicked: keplr.seekRelative(-root.seekStep)
                    ToolTip.visible: hovered
                    ToolTip.text: "Rewind " + root.seekStep + "s (Left Arrow)"
                    scale: pressed ? 0.97 : 1.0
                    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                    background: Rectangle {
                        radius: 8
                        color: parent.hovered ? root.iconHoverBg : "transparent"
                        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                    }
                    contentItem: Row {
                        anchors.centerIn: parent
                        spacing: 1
                        KeplrIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "seekBack"
                            size: 11
                            iconColor: parent.parent.enabled ? root.iconNormal : KeplrTheme.textMuted
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "-" + root.seekStep
                            font.pixelSize: 9
                            font.bold: true
                            font.family: "Consolas"
                            color: parent.parent.enabled ? root.iconNormal : KeplrTheme.textMuted
                        }
                    }
                }

                // Play / Pause
                ToolButton {
                    objectName: "playPauseButton"
                    width: 36; height: 36
                    focusPolicy: Qt.NoFocus
                    onClicked: {
                        if (pb.hasMedia) keplr.togglePause()
                        else root.openFileClicked()
                    }
                    ToolTip.visible: hovered; ToolTip.text: pb.playing ? "Pause (Space)" : "Play (Space)"
                    scale: pressed ? 0.97 : 1.0
                    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                    background: Rectangle {
                        radius: width / 2
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: KeplrTheme.gradientStart }
                            GradientStop { position: 1.0; color: KeplrTheme.gradientEnd }
                        }
                        opacity: parent.hovered ? 1.0 : 0.92
                        Behavior on opacity { NumberAnimation { duration: KeplrTheme.animFastDuration } }
                    }
                    contentItem: KeplrIcon { anchors.centerIn: parent; name: pb.playing ? "pause" : "play"; size: 15; iconColor: "#FFFFFF" }
                }

                // Stop (hidden in Minimal)
                ToolButton {
                    visible: !root.minimal && buttons.indexOf("stop") >= 0
                    width: root.btnSize; height: root.btnSize
                    enabled: Boolean(pb.hasMedia)
                    focusPolicy: Qt.NoFocus
                    onClicked: keplr.stop()
                    ToolTip.visible: hovered; ToolTip.text: "Stop (S)"
                    scale: pressed ? 0.97 : 1.0
                    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                    background: Rectangle {
                        radius: 8
                        color: parent.hovered ? root.iconHoverBg : "transparent"
                        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                    }
                    contentItem: KeplrIcon { anchors.centerIn: parent; name: "stop"; size: root.iconPx - 1; iconColor: parent.enabled ? root.iconNormal : KeplrTheme.textMuted }
                }

                // Customizable Forward (+seekStepSeconds) — immediately right of Play/Pause / Stop
                ToolButton {
                    objectName: "seekFwdButton"
                    visible: buttons.indexOf("seekFwd") >= 0 || root.minimal
                    width: root.btnSize + 4; height: root.btnSize
                    enabled: Boolean(pb.hasMedia)
                    focusPolicy: Qt.NoFocus
                    onClicked: keplr.seekRelative(root.seekStep)
                    ToolTip.visible: hovered
                    ToolTip.text: "Forward " + root.seekStep + "s (Right Arrow)"
                    scale: pressed ? 0.97 : 1.0
                    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                    background: Rectangle {
                        radius: 8
                        color: parent.hovered ? root.iconHoverBg : "transparent"
                        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                    }
                    contentItem: Row {
                        anchors.centerIn: parent
                        spacing: 1
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+" + root.seekStep
                            font.pixelSize: 9
                            font.bold: true
                            font.family: "Consolas"
                            color: parent.parent.enabled ? root.iconNormal : KeplrTheme.textMuted
                        }
                        KeplrIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "seekFwd"
                            size: 11
                            iconColor: parent.parent.enabled ? root.iconNormal : KeplrTheme.textMuted
                        }
                    }
                }

                // Next (hidden in Minimal)
                ToolButton {
                    visible: !root.minimal && buttons.indexOf("next") >= 0
                    width: root.btnSize; height: root.btnSize
                    focusPolicy: Qt.NoFocus
                    onClicked: keplr.playNext()
                    ToolTip.visible: hovered; ToolTip.text: "Next (N)"
                    scale: pressed ? 0.97 : 1.0
                    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
                    background: Rectangle {
                        radius: 8
                        color: parent.hovered ? root.iconHoverBg : "transparent"
                        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                    }
                    contentItem: KeplrIcon { anchors.centerIn: parent; name: "next"; size: root.iconPx; iconColor: root.iconNormal }
                }
            }

            // Right Cluster: [Pinned Left?] [Arrow Toggle] [Collapsible Drawer] [Pinned Right?] [Fullscreen]
            Row {
                id: rightControlsCluster
                objectName: "rightControlsCluster"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                // Uncollapsed controls placed LEFT of collapse arrow (when chosen in Settings)
                Row {
                    id: rightPinnedLeftRow
                    objectName: "rightPinnedLeftRow"
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.pinnedLeftIds.length > 0
                    spacing: 4

                    Repeater {
                        model: root.pinnedLeftIds
                        Loader {
                            anchors.verticalCenter: parent.verticalCenter
                            sourceComponent: root.componentForRightButton(modelData)
                        }
                    }
                }

                // Sleek Toggle Arrow Button (‹ / ›)
                ToolButton {
                    id: rightCollapseBtn
                    objectName: "rightCollapseButton"
                    visible: !root.minimal && root.drawerButtonIds.length > 0
                    width: root.btnSize; height: root.btnSize
                    focusPolicy: Qt.NoFocus
                    onClicked: {
                        if (controlsRow.rightCollapsed) {
                            root.manualPinnedCollapsed = false
                            root.manualExpandedOverride = controlsRow.autoCollapsed
                        } else {
                            root.manualPinnedCollapsed = true
                            root.manualExpandedOverride = false
                        }
                    }
                    ToolTip.visible: hovered
                    ToolTip.text: controlsRow.rightCollapsed ? "Expand Controls" : "Collapse Controls"
                    scale: pressed ? 0.94 : 1.0
                    Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
                    background: Rectangle {
                        radius: 8
                        color: parent.hovered ? root.iconHoverBg : "transparent"
                        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                    }
                    contentItem: KeplrIcon {
                        objectName: "rightCollapseIcon"
                        anchors.centerIn: parent
                        name: "chevronLeft"
                        size: root.iconPx + 1
                        iconColor: controlsRow.rightCollapsed ? root.accentCol : root.iconNormal
                        rotation: controlsRow.rightCollapsed ? 0 : 180
                        Behavior on rotation { NumberAnimation { duration: KeplrTheme.animCollapseDuration; easing.type: Easing.InOutCubic } }
                    }
                }

                // Smoothly Collapsible Secondary Controls Container
                Item {
                    id: rightDrawerClip
                    objectName: "rightControlsDrawer"
                    height: root.btnSize
                    clip: true
                    readonly property real targetW: (root.minimal || controlsRow.rightCollapsed || root.drawerButtonIds.length === 0) ? 0 : rightDrawerRow.implicitWidth
                    width: targetW
                    implicitWidth: width
                    opacity: (root.minimal || controlsRow.rightCollapsed || root.drawerButtonIds.length === 0) ? 0.0 : 1.0
                    visible: root.drawerButtonIds.length > 0 && (width > 0.5 || !controlsRow.rightCollapsed)

                    Behavior on width {
                        NumberAnimation { duration: KeplrTheme.animCollapseDuration; easing.type: Easing.InOutCubic }
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: KeplrTheme.animCollapseDuration; easing.type: Easing.InOutCubic }
                    }

                    Row {
                        id: rightDrawerRow
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Repeater {
                            model: root.drawerButtonIds
                            Loader {
                                anchors.verticalCenter: parent.verticalCenter
                                sourceComponent: root.componentForRightButton(modelData)
                            }
                        }
                    }
                }

                // Uncollapsed controls placed RIGHT of collapse arrow (between drawer and Fullscreen)
                Row {
                    id: rightPinnedRow
                    objectName: "rightPinnedRow"
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.pinnedRightEndIds.length > 0
                    spacing: 4

                    Repeater {
                        model: root.pinnedRightEndIds
                        Loader {
                            anchors.verticalCenter: parent.verticalCenter
                            sourceComponent: root.componentForRightButton(modelData)
                        }
                    }
                }

                // Fullscreen Toggle: Always rightmost and ALWAYS outside collapse
                Loader {
                    id: fullscreenSlot
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property bool shouldShow: root.minimal || buttons.indexOf("fullscreen") >= 0
                    visible: shouldShow
                    active: shouldShow
                    sourceComponent: compFullscreen
                }
            }
        }
    }

    function componentForRightButton(btnId) {
        switch (btnId) {
        case "audioMenu": return compAudioMenu
        case "subMenu": return compSubMenu
        case "videoMenu": return compVideoMenu
        case "volume": return compVolume
        case "pip": return compPip
        case "repeat": return compRepeat
        case "playlist": return compPlaylist
        case "fullscreen": return compFullscreen
        default: return null
        }
    }

    Component {
        id: compAudioMenu
        ToolButton {
            id: audioMenuBtn
            objectName: "audioMenuButton"
            width: root.btnSize; height: root.btnSize
            focusPolicy: Qt.NoFocus
            onClicked: {
                var devs = keplr.invoke("playback.audioDevices")
                root.audioDevices = devs ? devs : []
                root.popupAbove(audioMenu, audioMenuBtn)
            }
            ToolTip.visible: hovered && !audioMenu.opened; ToolTip.text: "Audio Controls (Tracks, Delay, Device, EQ)"
            scale: pressed ? 0.94 : 1.0
            Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
            background: Rectangle {
                radius: 8
                color: audioMenu.opened ? Qt.rgba(accentCol.r, accentCol.g, accentCol.b, 0.22) : (parent.hovered ? root.iconHoverBg : "transparent")
                Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
            }
            contentItem: KeplrIcon {
                anchors.centerIn: parent; name: "audioTrack"; size: root.iconPx
                iconColor: audioMenu.opened ? root.accentCol : root.iconNormal
            }
        }
    }

    Component {
        id: compSubMenu
        ToolButton {
            id: subMenuBtn
            objectName: "subMenuButton"
            width: root.btnSize; height: root.btnSize
            focusPolicy: Qt.NoFocus
            onClicked: root.popupAbove(subMenu, subMenuBtn)
            ToolTip.visible: hovered && !subMenu.opened; ToolTip.text: "Subtitle Controls (Tracks, Scale, Font, Load)"
            scale: pressed ? 0.94 : 1.0
            Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
            background: Rectangle {
                radius: 8
                color: subMenu.opened ? Qt.rgba(accentCol.r, accentCol.g, accentCol.b, 0.22) : (parent.hovered ? root.iconHoverBg : "transparent")
                Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
            }
            contentItem: KeplrIcon {
                anchors.centerIn: parent; name: "subtitles"; size: root.iconPx
                iconColor: (subMenu.opened || ((pb.subtitleTracks ?? []).length > 0 && pb.subtitlesVisible))
                    ? root.accentCol : root.iconNormal
            }
        }
    }

    Component {
        id: compVideoMenu
        ToolButton {
            id: videoMenuBtn
            objectName: "videoMenuButton"
            width: root.btnSize; height: root.btnSize
            focusPolicy: Qt.NoFocus
            onClicked: root.popupAbove(videoMenu, videoMenuBtn)
            ToolTip.visible: hovered && !videoMenu.opened; ToolTip.text: "Video & EQ Options (Aspect, Crop, Filters, Info)"
            scale: pressed ? 0.94 : 1.0
            Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
            background: Rectangle {
                radius: 8
                color: videoMenu.opened ? Qt.rgba(accentCol.r, accentCol.g, accentCol.b, 0.22) : (parent.hovered ? root.iconHoverBg : "transparent")
                Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
            }
            contentItem: KeplrIcon {
                anchors.centerIn: parent; name: "videoTune"; size: root.iconPx
                iconColor: videoMenu.opened ? root.accentCol : root.iconNormal
            }
        }
    }

    Component {
        id: compVolume
        Row {
            objectName: "volumeControlGroup"
            spacing: 3
            ToolButton {
                id: volMuteBtn
                objectName: "volumeMuteButton"
                width: root.btnSize; height: root.btnSize
                focusPolicy: Qt.NoFocus
                onClicked: {
                    if (root.minimal) {
                        root.popupAbove(volPopup, volMuteBtn)
                    } else {
                        keplr.toggleMute()
                    }
                }
                ToolTip.visible: hovered; ToolTip.text: root.minimal ? ("Volume " + Number(pb.volume ?? 85) + "%") : (pb.muted ? "Unmute (M)" : "Mute (M)")
                scale: pressed ? 0.94 : 1.0
                Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
                background: Rectangle {
                    radius: 7
                    color: parent.hovered ? root.iconHoverBg : "transparent"
                    Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
                }
                contentItem: KeplrIcon {
                    anchors.centerIn: parent
                    name: (pb.muted || Number(pb.volume ?? 85) === 0) ? "mute" : "volume"
                    size: root.iconPx
                    iconColor: root.iconNormal
                }
            }

            KeplrSlider {
                id: volSlider
                objectName: "volumeSlider"
                visible: !root.minimal
                width: 72
                height: 28
                from: 0
                to: Number(keplr.settings["audio.maxVolume"] ?? 150)
                value: Number(pb.volume ?? 85)
                onMoved: keplr.setVolume(Math.round(value))
            }
        }
    }

    Component {
        id: compPip
        ToolButton {
            objectName: "pipButton"
            width: root.btnSize; height: root.btnSize
            focusPolicy: Qt.NoFocus
            onClicked: keplr.pipActive = !keplr.pipActive
            ToolTip.visible: hovered; ToolTip.text: "Picture-in-Picture (Ctrl+Shift+P)"
            scale: pressed ? 0.94 : 1.0
            Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
            background: Rectangle {
                radius: 8
                color: keplr.pipActive ? Qt.rgba(accentCol.r, accentCol.g, accentCol.b, 0.22) : (parent.hovered ? root.iconHoverBg : "transparent")
                Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
            }
            contentItem: KeplrIcon {
                anchors.centerIn: parent; name: "pip"; size: root.iconPx
                iconColor: keplr.pipActive ? root.accentCol : root.iconNormal
            }
        }
    }

    Component {
        id: compRepeat
        ToolButton {
            objectName: "repeatButton"
            width: root.btnSize; height: root.btnSize
            focusPolicy: Qt.NoFocus
            onClicked: keplr.cycleRepeatMode()
            ToolTip.visible: hovered
            ToolTip.text: keplr.repeatMode === "one" ? "Repeat: One"
                        : keplr.repeatMode === "all" ? "Repeat: All"
                        : "Repeat: Off"
            scale: pressed ? 0.94 : 1.0
            Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
            background: Rectangle {
                radius: 8
                color: keplr.repeatMode !== "off"
                    ? Qt.rgba(accentCol.r, accentCol.g, accentCol.b, 0.22)
                    : (parent.hovered ? root.iconHoverBg : "transparent")
                Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
            }
            contentItem: KeplrIcon {
                anchors.centerIn: parent
                name: keplr.repeatMode === "one" ? "repeatOne" : "repeat"
                size: root.iconPx
                iconColor: keplr.repeatMode !== "off" ? root.accentCol : root.iconNormal
            }
        }
    }

    Component {
        id: compPlaylist
        ToolButton {
            objectName: "playlistButton"
            width: root.btnSize; height: root.btnSize
            focusPolicy: Qt.NoFocus
            onClicked: keplr.playlistVisible = !keplr.playlistVisible
            ToolTip.visible: hovered; ToolTip.text: "Toggle Playlist (Ctrl+L)"
            scale: pressed ? 0.94 : 1.0
            Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutCubic } }
            background: Rectangle {
                radius: 8
                color: keplr.playlistVisible
                    ? Qt.rgba(accentCol.r, accentCol.g, accentCol.b, 0.22)
                    : (parent.hovered ? root.iconHoverBg : "transparent")
                Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
            }
            contentItem: KeplrIcon {
                anchors.centerIn: parent; name: "playlist"; size: root.iconPx
                iconColor: keplr.playlistVisible ? root.accentCol : root.iconNormal
            }
        }
    }

    Component {
        id: compFullscreen
        ToolButton {
            id: fullscreenBtn
            objectName: "fullscreenButton"
            width: root.btnSize; height: root.btnSize
            focusPolicy: Qt.NoFocus
            onClicked: root.toggleFullscreenClicked()
            ToolTip.visible: hovered; ToolTip.text: root.isFullscreen ? "Exit Fullscreen (F)" : "Fullscreen (F)"
            scale: pressed ? 0.97 : 1.0
            Behavior on scale { NumberAnimation { duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint } }
            background: Rectangle {
                radius: 8
                color: parent.hovered ? root.iconHoverBg : "transparent"
                Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
            }
            contentItem: KeplrIcon {
                objectName: "fullscreenIcon"
                anchors.centerIn: parent
                name: root.isFullscreen ? "fullscreenExit" : "fullscreen"
                size: root.iconPx
                iconColor: root.isFullscreen ? root.accentCol : root.iconNormal
            }
        }
    }

    // Minimal Mode Volume Flyout Popover
    Popup {
        id: volPopup
        objectName: "volumeFlyoutPopup"
        popupType: Popup.Item
        implicitWidth: 184
        implicitHeight: 42
        padding: 6
        background: Rectangle {
            radius: KeplrTheme.glassCornerRadius
            color: KeplrTheme.glassElevatedColor
            border.color: KeplrTheme.glassBorderColor
            border.width: 1
        }
        contentItem: RowLayout {
            spacing: 6
            ToolButton {
                width: 26; height: 26
                focusPolicy: Qt.NoFocus
                onClicked: keplr.toggleMute()
                contentItem: KeplrIcon {
                    anchors.centerIn: parent
                    name: (pb.muted || Number(pb.volume ?? 85) === 0) ? "mute" : "volume"
                    size: 13
                    iconColor: root.iconNormal
                }
            }
            KeplrSlider {
                id: popVolSlider
                Layout.fillWidth: true
                from: 0
                to: Number(keplr.settings["audio.maxVolume"] ?? 150)
                value: Number(pb.volume ?? 85)
                onMoved: keplr.setVolume(Math.round(value))
            }
            Text {
                text: Number(pb.volume ?? 85) + "%"
                color: KeplrTheme.textSecondary
                font.pixelSize: 10
                font.family: "Consolas"
                Layout.preferredWidth: 32
            }
        }
    }

    // Audio Quick Popup Menu
    KeplrMenu {
        id: audioMenu
        objectName: "toolbarAudioMenu"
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
            KeplrMenuItem { text: "Night Compression"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "af", value: "acompressor" }) }
            KeplrMenuItem { text: "Clear Audio Filters"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "af", value: "" }) }
        }
        KeplrMenuSeparator {}
        KeplrMenuItem { text: pb.muted ? "Unmute Audio" : "Mute Audio"; shortcutText: "M"; onTriggered: keplr.toggleMute() }
        KeplrMenuItem { text: "Equalizer & Visualizer…"; onTriggered: root.openAudioEqRequested() }
    }

    // Subtitle Quick Popup Menu
    KeplrMenu {
        id: subMenu
        objectName: "toolbarSubMenu"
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
            KeplrMenuItem { text: "Reset Sync (0 ms)"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: 0.0 }) }
            KeplrMenuItem { text: "+100 ms"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: Number(pb.subtitleDelay ?? 0) + 0.1 }) }
            KeplrMenuItem { text: "+250 ms"; onTriggered: keplr.invoke("playback.setDelays", { subDelay: Number(pb.subtitleDelay ?? 0) + 0.25 }) }
        }
        KeplrMenu {
            title: "Scale (" + Math.round(Number(keplr.settings["subtitles.scalePercent"] ?? 100)) + "%)"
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
            title: "Font Size (" + Number(keplr.settings["subtitles.fontSize"] ?? 42) + " px)"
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
            title: "Font Family"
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
            title: "Subtitle Styling"
            KeplrMenuItem { text: "White Text"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-color", value: "#FFFFFFFF" }) }
            KeplrMenuItem { text: "Warm Yellow Text"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-color", value: "#FFFFE066" }) }
            KeplrMenuItem { text: "Bold Border (3px)"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-border-size", value: "3.0" }) }
            KeplrMenuItem { text: "Subtle Border (1.5px)"; onTriggered: keplr.invoke("playback.setMpvProperty", { name: "sub-border-size", value: "1.5" }) }
        }
    }

    // Video & EQ Quick Options Popup Menu
    KeplrMenu {
        id: videoMenu
        objectName: "toolbarVideoMenu"
        KeplrMenu {
            title: "Playback Speed (" + Number(pb.speed ?? 1).toFixed(2) + "x)"
            Repeater {
                model: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
                KeplrMenuItem {
                    text: modelData + "x"
                    checkable: true
                    checked: Math.abs(Number(pb.speed ?? 1) - modelData) < 0.02
                    onTriggered: keplr.invoke("playback.setSpeed", { speed: modelData })
                }
            }
        }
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
            title: "Crop"
            KeplrMenuItem { text: "None"; onTriggered: keplr.invoke("playback.setVideoAdjust", { crop: "none" }) }
            KeplrMenuItem { text: "16:9 Center"; onTriggered: keplr.invoke("playback.setVideoAdjust", { crop: "ih*16/9:ih" }) }
            KeplrMenuItem { text: "2.35:1 Cinema"; onTriggered: keplr.invoke("playback.setVideoAdjust", { crop: "iw:iw/2.35" }) }
        }
        KeplrMenu {
            title: "Rotation (" + Number(pb.rotation ?? 0) + "°)"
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
            KeplrMenuItem { text: "Clear Filters"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "" }) }
            KeplrMenuItem { text: "Mirror (hflip)"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "hflip" }) }
            KeplrMenuItem { text: "Flip (vflip)"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "vflip" }) }
            KeplrMenuItem { text: "Sharpen (unsharp)"; onTriggered: keplr.invoke("playback.setVideoAdjust", { vf: "unsharp" }) }
        }
        KeplrMenuSeparator {}
        KeplrMenuItem {
            text: "HDR Passthrough"
            checkable: true
            checked: Boolean(keplr.settings["video.hdrPassthrough"] ?? false)
            onTriggered: keplr.setSetting("video.hdrPassthrough", !Boolean(keplr.settings["video.hdrPassthrough"] ?? false))
        }
        KeplrMenuItem { text: "Audio Equalizer & Visualizer…"; onTriggered: root.openAudioEqRequested() }
        KeplrMenuItem { text: "Take Screenshot"; shortcutText: "Ctrl+S"; enabled: Boolean(pb.hasMedia); onTriggered: keplr.triggerShortcutAction("video.screenshot") }
        KeplrMenuItem { text: "Playback Telemetry HUD"; shortcutText: "I"; onTriggered: root.toggleStatsRequested() }
        KeplrMenuItem { text: "Video & Codec Information…"; onTriggered: root.openMediaInfoRequested() }
    }
}
