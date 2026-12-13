import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import KeplrUI
import "../components"

Window {
    id: win
    title: "Keplr Settings"
    width: 880
    height: 670
    readonly property real settingsWindowAlpha: KeplrTheme.glassEnabled ? Math.max(0.26, KeplrTheme.effectiveAlpha * 0.72) : 1.0
    readonly property color settingsCardColor: Qt.rgba(
        KeplrTheme.rawBgElevated.r,
        KeplrTheme.rawBgElevated.g,
        KeplrTheme.rawBgElevated.b,
        KeplrTheme.glassEnabled ? Math.max(0.44, Math.min(1.0, KeplrTheme.effectiveAlpha + 0.08)) : 1.0
    )
    color: Qt.rgba(KeplrTheme.rawBgBase.r, KeplrTheme.rawBgBase.g, KeplrTheme.rawBgBase.b, settingsWindowAlpha)

    palette.window: KeplrTheme.rawBgElevated
    palette.windowText: KeplrTheme.textPrimary
    palette.base: KeplrTheme.rawBgSurface
    palette.text: KeplrTheme.textPrimary
    palette.button: KeplrTheme.rawBgSurface
    palette.buttonText: KeplrTheme.textPrimary
    palette.light: KeplrTheme.rawBgHover
    palette.mid: KeplrTheme.rawBgHover
    palette.highlight: KeplrTheme.accentPrimary
    palette.highlightedText: "#FFFFFF"
    palette.toolTipBase: KeplrTheme.rawBgElevated
    palette.toolTipText: KeplrTheme.textPrimary

    onVisibleChanged: {
        if (visible) {
            windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
        }
    }

    Connections {
        target: keplr
        function onThemeChanged() {
            if (win.visible) {
                windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
            }
        }
    }

    property int currentTab: 0
    property string capturingActionId: ""
    property string conflictMsg: ""
    property var updateInfo: null

    function formatShortcutEvent(ev) {
        if (ev.key === Qt.Key_Control || ev.key === Qt.Key_Shift
            || ev.key === Qt.Key_Alt || ev.key === Qt.Key_Meta || ev.key === 0) {
            return ""
        }
        var parts = []
        if (ev.modifiers & Qt.ControlModifier) parts.push("Ctrl")
        if (ev.modifiers & Qt.ShiftModifier) parts.push("Shift")
        if (ev.modifiers & Qt.AltModifier) parts.push("Alt")
        if (ev.modifiers & Qt.MetaModifier) parts.push("Meta")

        var k = ""
        if (ev.key === Qt.Key_Space) k = "Space"
        else if (ev.key === Qt.Key_Left) k = "Left"
        else if (ev.key === Qt.Key_Right) k = "Right"
        else if (ev.key === Qt.Key_Up) k = "Up"
        else if (ev.key === Qt.Key_Down) k = "Down"
        else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) k = "Enter"
        else if (ev.key === Qt.Key_Backspace) k = "Backspace"
        else if (ev.key === Qt.Key_Tab || ev.key === Qt.Key_Backtab) k = "Tab"
        else if (ev.key === Qt.Key_Delete) k = "Delete"
        else if (ev.key === Qt.Key_Escape) k = "Esc"
        else if (ev.key >= Qt.Key_F1 && ev.key <= Qt.Key_F12) k = "F" + (ev.key - Qt.Key_F1 + 1)
        else if (ev.key >= Qt.Key_A && ev.key <= Qt.Key_Z) k = String.fromCharCode(ev.key)
        else if (ev.key >= Qt.Key_0 && ev.key <= Qt.Key_9) k = String.fromCharCode(ev.key)
        else if (ev.key === Qt.Key_BracketLeft) k = "["
        else if (ev.key === Qt.Key_BracketRight) k = "]"
        else if (ev.key === Qt.Key_Period) k = "."
        else if (ev.key === Qt.Key_Comma) k = ","
        else k = (ev.text && ev.text.length > 0 && ev.text.charCodeAt(0) >= 32) ? ev.text.toUpperCase() : ""

        if (k === "") return ""
        parts.push(k)
        return parts.join("+")
    }

    function commitCapturedShortcut(ev) {
        if (win.capturingActionId === "") return false
        if (ev.key === Qt.Key_Escape && ev.modifiers === Qt.NoModifier) {
            win.capturingActionId = ""
            ev.accepted = true
            return true
        }
        var seq = formatShortcutEvent(ev)
        if (seq === "") return false
        ev.accepted = true
        var conflict = keplr.invoke("shortcuts.findConflict", { actionId: win.capturingActionId, keySeq: seq })
        win.conflictMsg = conflict ? ("Reassigned '" + seq + "' from '" + conflict + "'") : ""
        keplr.setShortcut(win.capturingActionId, seq)
        win.capturingActionId = ""
        return true
    }

    FileDialog {
        id: exportThemeDlg; fileMode: FileDialog.SaveFile; nameFilters: ["JSON (*.json)"]
        onAccepted: keplr.exportTheme(keplr.urlToLocalPath(selectedFile.toString()))
    }
    FileDialog {
        id: importThemeDlg; nameFilters: ["JSON (*.json)"]
        onAccepted: keplr.importTheme(keplr.urlToLocalPath(selectedFile.toString()))
    }
    FileDialog {
        id: exportBackupDlg; fileMode: FileDialog.SaveFile; nameFilters: ["JSON (*.json)"]
        onAccepted: { keplr.invoke("settings.exportBackup", { path: keplr.urlToLocalPath(selectedFile.toString()) }); keplr.showToast("Settings exported") }
    }
    FileDialog {
        id: importBackupDlg; nameFilters: ["JSON (*.json)"]
        onAccepted: { keplr.invoke("settings.importBackup", { path: keplr.urlToLocalPath(selectedFile.toString()) }); keplr.showToast("Settings restored") }
    }

    RowLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 12

        // Left category rail
        Rectangle {
            Layout.preferredWidth: 204
            Layout.fillHeight: true
            radius: KeplrTheme.glassCornerRadius
            color: win.settingsCardColor
            border.color: KeplrTheme.glassBorderColor
            border.width: 1

            ListView {
                anchors.fill: parent
                anchors.margins: 6
                spacing: 2
                model: ["Appearance & Liquid Glass", "General & Interface", "Playback & Subtitles", "Toolbar Customization", "Keyboard Shortcuts", "Streaming & Updates", "Advanced & Backup"]
                delegate: Rectangle {
                    width: ListView.view.width
                    height: 36
                    radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
                    color: win.currentTab === index
                        ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.22)
                        : (railMouse.containsMouse ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.10) : "transparent")
                    border.width: win.currentTab === index ? 1 : 0
                    border.color: KeplrTheme.accentPrimary

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 10
                        anchors.rightMargin: 8
                        text: modelData
                        color: win.currentTab === index ? KeplrTheme.textPrimary : KeplrTheme.textSecondary
                        font.pixelSize: 12
                        font.weight: win.currentTab === index ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }
                    MouseArea {
                        id: railMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.currentTab = index
                    }
                }
            }
        }

        // Body
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: KeplrTheme.glassCornerRadius
            color: win.settingsCardColor
            border.color: KeplrTheme.glassBorderColor
            border.width: 1

            ScrollView {
                anchors.fill: parent
                anchors.margins: 16
                clip: true

                ColumnLayout {
                    width: 580
                    spacing: 12

                    // TAB 0: Appearance & Liquid Glass
                    ColumnLayout {
                        visible: win.currentTab === 0
                        Layout.fillWidth: true
                        spacing: 10

                        Text { text: "Themes & Liquid Glass"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        Flow {
                            Layout.fillWidth: true
                            spacing: 8
                            Repeater {
                                model: keplr.themes.filter(function(t) { return t.id !== "keplr-glass-dark" && t.id !== "keplr-glass-light" })
                                KeplrButton {
                                    text: modelData.name
                                    checkable: true
                                    checked: keplr.theme.id === modelData.id && !KeplrTheme.glassEnabled
                                    onClicked: keplr.applyTheme(modelData.id)
                                }
                            }
                            KeplrButton {
                                objectName: "liquidGlassThemeBtn"
                                text: "Liquid Glass"
                                checkable: true
                                checked: KeplrTheme.glassEnabled
                                onClicked: keplr.applyTheme(KeplrTheme.isLight ? "keplr-glass-light" : "keplr-glass-dark")
                            }
                        }

                        KeplrCheckBox {
                            text: "Enable Smooth UI Animations"
                            checked: Boolean(keplr.settings["appearance.animationsEnabled"] ?? true)
                            onToggled: keplr.setSetting("appearance.animationsEnabled", checked)
                        }

                        // Shown inside Liquid Glass theme: Dark Glass / Light Glass + Blur & Transparency
                        Rectangle {
                            visible: KeplrTheme.glassEnabled
                            Layout.fillWidth: true
                            implicitHeight: lgInnerCol.implicitHeight + 20
                            radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
                            color: KeplrTheme.glassSurfaceColor
                            border.color: KeplrTheme.glassBorderColor
                            border.width: 1

                            ColumnLayout {
                                id: lgInnerCol
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        text: "Liquid Glass Style"
                                        color: KeplrTheme.textPrimary
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }
                                    Item { Layout.fillWidth: true }
                                    KeplrButton {
                                        text: "Dark Glass"
                                        checkable: true
                                        checked: KeplrTheme.glassEnabled && !KeplrTheme.isLight
                                        onClicked: keplr.applyTheme("keplr-glass-dark")
                                    }
                                    KeplrButton {
                                        text: "Light Glass"
                                        checkable: true
                                        checked: KeplrTheme.glassEnabled && KeplrTheme.isLight
                                        onClicked: keplr.applyTheme("keplr-glass-light")
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: "Blur Intensity (" + KeplrTheme.blurIntensity + " px)"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 200 }
                                    KeplrSlider {
                                        Layout.fillWidth: true
                                        from: 0; to: 48; stepSize: 2
                                        value: KeplrTheme.blurIntensity
                                        onMoved: keplr.updateTheme(Object.assign({}, keplr.theme, { blurIntensity: Math.round(value) }))
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Text {
                                        text: "Transparency (" + KeplrTheme.transparencyPercent + "%)"
                                        color: KeplrTheme.textSecondary
                                        Layout.preferredWidth: 200
                                    }
                                    KeplrSlider {
                                        objectName: "transparencySlider"
                                        Layout.fillWidth: true
                                        from: 0; to: 100; stepSize: 2
                                        value: KeplrTheme.transparencyPercent
                                        onMoved: {
                                            var pct = Math.round(value)
                                            var alpha = Math.max(0.15, 1.0 - (pct / 100.0))
                                            keplr.updateTheme(Object.assign({}, keplr.theme, {
                                                transparencyPercent: pct,
                                                panelOpacity: alpha
                                            }))
                                        }
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Corner Radius (" + KeplrTheme.glassCornerRadius + " px)"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 210 }
                            KeplrSlider {
                                Layout.fillWidth: true
                                from: 0; to: 20; stepSize: 1
                                value: KeplrTheme.glassCornerRadius
                                onMoved: keplr.updateTheme(Object.assign({}, keplr.theme, { cornerRadius: Math.round(value) }))
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text { text: "Accent Swatches:"; color: KeplrTheme.textSecondary }
                            Repeater {
                                model: ["#3B82F6", "#60A5FA", "#E5E7EB", "#06B6D4", "#10B981", "#F59E0B"]
                                Rectangle {
                                    width: 24; height: 24; radius: 12
                                    color: modelData
                                    border.width: String(keplr.theme.accentPrimary).toLowerCase() === modelData.toLowerCase() ? 2 : 1
                                    border.color: "#FFFFFF"
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: keplr.updateTheme(Object.assign({}, keplr.theme, { accentPrimary: modelData, gradientStart: modelData }))
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text { text: "Accent Primary Hex:"; color: KeplrTheme.textSecondary }
                            KeplrTextField {
                                Layout.preferredWidth: 110
                                text: String(keplr.theme.accentPrimary ?? "#3B82F6")
                                onEditingFinished: keplr.updateTheme(Object.assign({}, keplr.theme, { accentPrimary: text, gradientStart: text }))
                            }
                            Text { text: "Secondary:"; color: KeplrTheme.textSecondary }
                            KeplrTextField {
                                Layout.preferredWidth: 110
                                text: String(keplr.theme.accentSecondary ?? "#60A5FA")
                                onEditingFinished: keplr.updateTheme(Object.assign({}, keplr.theme, { accentSecondary: text, gradientEnd: text }))
                            }
                        }

                        RowLayout {
                            spacing: 8
                            KeplrTextField { id: customTName; placeholderText: "New custom theme name…" }
                            KeplrButton { text: "Save Custom Theme"; variant: "primary"; onClicked: { if (customTName.text.trim()) { keplr.saveCustomTheme(customTName.text.trim()); customTName.text = "" } } }
                            KeplrButton { text: "Export"; onClicked: exportThemeDlg.open() }
                            KeplrButton { text: "Import"; onClicked: importThemeDlg.open() }
                        }
                    }

                    // TAB 1: Interface Modes & Auto-Hide
                    ColumnLayout {
                        visible: win.currentTab === 1
                        Layout.fillWidth: true
                        spacing: 10

                        Text { text: "Interface Mode & Controls"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        RowLayout {
                            spacing: 8
                            KeplrButton { text: "Standard Mode"; checkable: true; checked: keplr.interfaceMode === "standard"; onClicked: keplr.interfaceMode = "standard" }
                            KeplrButton { text: "Minimal Mode"; checkable: true; checked: keplr.interfaceMode === "minimal"; onClicked: keplr.interfaceMode = "minimal" }
                        }

                        KeplrCheckBox {
                            text: "Auto-hide controls & cursor during playback / fullscreen"
                            checked: Boolean(keplr.settings["appearance.autoHideControls"] ?? true)
                            onToggled: keplr.setSetting("appearance.autoHideControls", checked)
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Auto-hide delay (" + Number(keplr.settings["appearance.autoHideDelayMs"] ?? 2500) + " ms)"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 220 }
                            KeplrSlider {
                                Layout.fillWidth: true
                                from: 800; to: 6000; stepSize: 200
                                value: Number(keplr.settings["appearance.autoHideDelayMs"] ?? 2500)
                                onMoved: keplr.setSetting("appearance.autoHideDelayMs", Math.round(value))
                            }
                        }

                        KeplrCheckBox {
                            text: "Show Playlist Sidebar"
                            checked: keplr.playlistVisible
                            onToggled: keplr.playlistVisible = checked
                        }
                        RowLayout {
                            spacing: 8
                            Text { text: "Sidebar Position:"; color: KeplrTheme.textSecondary }
                            KeplrButton { text: "Left"; checkable: true; checked: keplr.sidebarSide === "left"; onClicked: keplr.sidebarSide = "left" }
                            KeplrButton { text: "Right"; checkable: true; checked: keplr.sidebarSide === "right"; onClicked: keplr.sidebarSide = "right" }
                        }
                        KeplrCheckBox {
                            text: "Always on Top"
                            checked: keplr.alwaysOnTop
                            onToggled: keplr.alwaysOnTop = checked
                        }
                        KeplrCheckBox {
                            text: "Auto-play immediately when opening a media file"
                            checked: Boolean(keplr.settings["playback.autoplay"] ?? true)
                            onToggled: keplr.setSetting("playback.autoplay", checked)
                        }
                        KeplrCheckBox {
                            text: "Start in Fullscreen"
                            checked: Boolean(keplr.settings["appearance.startFullscreen"] ?? false)
                            onToggled: keplr.setSetting("appearance.startFullscreen", checked)
                        }

                        Rectangle { Layout.fillWidth: true; height: 1; color: KeplrTheme.glassBorderColor; Layout.topMargin: 4; Layout.bottomMargin: 4 }

                        Text { text: "Windows File Associations & Default Player"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        Text {
                            text: "Register Keplr in Windows 'Open with' and Default Apps (works in both Installed and Portable builds)."
                            color: KeplrTheme.textSecondary
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }
                        RowLayout {
                            spacing: 8
                            KeplrButton {
                                objectName: "registerAssocBtn"
                                text: "Register File Associations"
                                onClicked: {
                                    var res = keplr.registerFileAssociations()
                                    if (res && res.message) keplr.showToast(res.message)
                                }
                            }
                            KeplrButton {
                                objectName: "setDefaultPlayerBtn"
                                text: "Set as Default Player"
                                variant: "primary"
                                onClicked: {
                                    keplr.registerFileAssociations()
                                    keplr.openDefaultAppsSettings()
                                    keplr.showToast("Registered associations and opened Windows Default Apps")
                                }
                            }
                        }
                    }

                    // TAB 2: Playback, Seek Step & Subtitles
                    ColumnLayout {
                        visible: win.currentTab === 2
                        Layout.fillWidth: true
                        spacing: 10

                        Text { text: "Playback, Seeking & Decoding"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        RowLayout {
                            Text { text: "Hardware Decoding:"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 180 }
                            KeplrComboBox {
                                model: ["auto-safe", "d3d11va", "dxva2", "nvdec", "no"]
                                currentIndex: Math.max(0, model.indexOf(String(keplr.settings["playback.hwdec"] ?? "auto-safe")))
                                onActivated: keplr.setSetting("playback.hwdec", currentText)
                            }
                        }
                        KeplrCheckBox {
                            objectName: "hdrPassthroughCheck"
                            text: "HDR Passthrough (enable Windows HDR colorspace hint)"
                            checked: Boolean(keplr.settings["video.hdrPassthrough"] ?? false)
                            onToggled: keplr.setSetting("video.hdrPassthrough", checked)
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Seek step (seconds):"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 180 }
                            RowLayout {
                                objectName: "seekStepSpinBox"
                                spacing: 4
                                property int value: keplr.seekStepSeconds
                                KeplrButton {
                                    text: "−"
                                    implicitWidth: 30; implicitHeight: 28
                                    leftPadding: 0; rightPadding: 0
                                    onClicked: keplr.setSetting("playback.seekStepSeconds", Math.max(1, keplr.seekStepSeconds - 1))
                                }
                                Rectangle {
                                    width: 52; height: 28
                                    radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
                                    color: KeplrTheme.glassSurfaceColor
                                    border.color: KeplrTheme.glassBorderColor
                                    Text {
                                        anchors.centerIn: parent
                                        text: keplr.seekStepSeconds + "s"
                                        color: KeplrTheme.textPrimary
                                        font.pixelSize: 12
                                        font.family: "Consolas"
                                        font.weight: Font.DemiBold
                                    }
                                }
                                KeplrButton {
                                    text: "+"
                                    implicitWidth: 30; implicitHeight: 28
                                    leftPadding: 0; rightPadding: 0
                                    onClicked: keplr.setSetting("playback.seekStepSeconds", Math.min(60, keplr.seekStepSeconds + 1))
                                }
                            }
                            Text { text: "(Applied to -/+ buttons and Left/Right arrow keys)"; color: KeplrTheme.textMuted; font.pixelSize: 11 }
                        }
                        RowLayout {
                            Text { text: "Default Repeat Mode:"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 180 }
                            KeplrButton { text: "Off"; checkable: true; checked: keplr.repeatMode === "off"; onClicked: keplr.setRepeatMode("off") }
                            KeplrButton { text: "Repeat All"; checkable: true; checked: keplr.repeatMode === "all"; onClicked: keplr.setRepeatMode("all") }
                            KeplrButton { text: "Repeat One"; checkable: true; checked: keplr.repeatMode === "one"; onClicked: keplr.setRepeatMode("one") }
                        }
                        KeplrCheckBox {
                            text: "Resume local media from last playback position"
                            checked: Boolean(keplr.settings["general.resumePlayback"] ?? true)
                            onToggled: keplr.setSetting("general.resumePlayback", checked)
                        }

                        Rectangle { Layout.fillWidth: true; height: 1; color: KeplrTheme.glassBorderColor }
                        Text { text: "Subtitle Rendering & Scaling (libmpv)"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }

                        KeplrCheckBox {
                            text: "Auto-load matching external subtitles"
                            checked: Boolean(keplr.settings["subtitles.autoLoad"] ?? true)
                            onToggled: keplr.setSetting("subtitles.autoLoad", checked)
                        }
                        RowLayout {
                            Text { text: "Subtitle Font:"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 180 }
                            KeplrComboBox {
                                Layout.preferredWidth: 180
                                model: ["Segoe UI", "Noto Sans", "Arial", "Consolas"]
                                currentIndex: Math.max(0, model.indexOf(String(keplr.settings["subtitles.fontFamily"] ?? "Segoe UI")))
                                onActivated: keplr.setSetting("subtitles.fontFamily", currentText)
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: "Subtitle Scale (" + Math.round(Number(keplr.settings["subtitles.scalePercent"] ?? 100)) + "%)"
                                color: KeplrTheme.textSecondary
                                Layout.preferredWidth: 180
                            }
                            KeplrSlider {
                                objectName: "subScaleSlider"
                                Layout.fillWidth: true
                                from: 50; to: 200; stepSize: 5
                                value: Number(keplr.settings["subtitles.scalePercent"] ?? 100)
                                onMoved: keplr.setSetting("subtitles.scalePercent", Math.round(value))
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: "Base Font Size (" + Number(keplr.settings["subtitles.fontSize"] ?? 42) + " px)"
                                color: KeplrTheme.textSecondary
                                Layout.preferredWidth: 180
                            }
                            KeplrSlider {
                                Layout.fillWidth: true
                                from: 24; to: 64; stepSize: 1
                                value: Number(keplr.settings["subtitles.fontSize"] ?? 42)
                                onMoved: keplr.setSetting("subtitles.fontSize", Math.round(value))
                            }
                        }
                        RowLayout {
                            Text { text: "ASS Style Override:"; color: KeplrTheme.textSecondary; Layout.preferredWidth: 180 }
                            KeplrComboBox {
                                Layout.preferredWidth: 180
                                model: ["strip", "force", "scale", "no"]
                                currentIndex: Math.max(0, model.indexOf(String(keplr.settings["subtitles.assOverride"] ?? "strip")))
                                onActivated: keplr.setSetting("subtitles.assOverride", currentText)
                            }
                        }
                    }

                    // TAB 3: Toolbar Customization
                    ColumnLayout {
                        id: toolbarTabCol
                        visible: win.currentTab === 3
                        Layout.fillWidth: true
                        spacing: 6

                        function labelForRightBtn(id) {
                            switch (id) {
                            case "audioMenu": return "Audio Controls Menu"
                            case "subMenu": return "Subtitle Controls Menu"
                            case "videoMenu": return "Video Options Menu"
                            case "volume": return "Volume & Mute"
                            case "pip": return "Picture-in-Picture"
                            case "repeat": return "Repeat (Off / All / One)"
                            case "playlist": return "Playlist Toggle"
                            default: return id
                            }
                        }

                        function toggleToolbarButton(id, enabled) {
                            var list = (keplr.layout.toolbarButtons || []).slice()
                            var i = list.indexOf(id)
                            if (enabled && i < 0) list.push(id)
                            if (!enabled && i >= 0) list.splice(i, 1)
                            keplr.updateLayout(Object.assign({}, keplr.layout, { toolbarButtons: list }))
                        }

                        function moveRightButton(idx, delta) {
                            var order = (keplr.layout.rightButtonOrder || ["audioMenu", "subMenu", "videoMenu", "volume", "pip", "repeat", "playlist"]).slice()
                            var target = idx + delta
                            if (idx < 0 || idx >= order.length || target < 0 || target >= order.length) return
                            var tmp = order[idx]
                            order[idx] = order[target]
                            order[target] = tmp
                            keplr.updateLayout(Object.assign({}, keplr.layout, { rightButtonOrder: order }))
                        }

                        function setControlCollapsed(id, insideCollapse) {
                            var pinned = (keplr.layout.pinnedRightButtons || []).slice()
                            var i = pinned.indexOf(id)
                            if (insideCollapse && i >= 0) pinned.splice(i, 1)
                            else if (!insideCollapse && i < 0) pinned.push(id)
                            keplr.updateLayout(Object.assign({}, keplr.layout, { pinnedRightButtons: pinned }))
                        }

                        function setPinnedSide(side) {
                            keplr.updateLayout(Object.assign({}, keplr.layout, { pinnedRightSide: side === "left" ? "left" : "right" }))
                        }

                        Text { text: "Center Transport Controls (Fixed Position)"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        Flow {
                            Layout.fillWidth: true
                            spacing: 12
                            Repeater {
                                model: [
                                    ["prev", "Previous"],
                                    ["seekBack", "Rewind (-Seek Step)"],
                                    ["stop", "Stop"],
                                    ["seekFwd", "Forward (+Seek Step)"],
                                    ["next", "Next"]
                                ]
                                KeplrCheckBox {
                                    text: modelData[1]
                                    checked: (keplr.layout.toolbarButtons || []).indexOf(modelData[0]) >= 0
                                    onToggled: toolbarTabCol.toggleToolbarButton(modelData[0], checked)
                                }
                            }
                        }

                        Rectangle { Layout.fillWidth: true; height: 1; color: KeplrTheme.glassBorderColor; Layout.topMargin: 2; Layout.bottomMargin: 2 }

                        Text { text: "Bottom-Right Controls (Order & Collapse)"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        Text {
                            text: "Move controls left/right before Fullscreen. Tick 'Collapse' to tuck inside the arrow; untick to keep outside collapse."
                            color: KeplrTheme.textSecondary
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }

                        // Header Row with Position & Collapse labels
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Layout.topMargin: 2
                            Text {
                                Layout.fillWidth: true
                                text: "Control"
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.preferredWidth: 68
                                horizontalAlignment: Text.AlignHCenter
                                text: "Position"
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.preferredWidth: 60
                                horizontalAlignment: Text.AlignHCenter
                                text: "Collapse"
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }

                        Repeater {
                            model: keplr.layout.rightButtonOrder || ["audioMenu", "subMenu", "videoMenu", "volume", "pip", "repeat", "playlist"]
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                readonly property string btnId: modelData
                                readonly property bool isVisibleBtn: (keplr.layout.toolbarButtons || []).indexOf(btnId) >= 0
                                readonly property bool isInsideCollapse: (keplr.layout.pinnedRightButtons || []).indexOf(btnId) < 0
                                readonly property int totalCount: (keplr.layout.rightButtonOrder || []).length

                                KeplrCheckBox {
                                    Layout.fillWidth: true
                                    text: toolbarTabCol.labelForRightBtn(btnId)
                                    checked: isVisibleBtn
                                    onToggled: toolbarTabCol.toggleToolbarButton(btnId, checked)
                                }

                                Row {
                                    Layout.preferredWidth: 68
                                    spacing: 4
                                    KeplrButton {
                                        objectName: "moveLeftRightBtn_" + btnId
                                        text: "←"
                                        ToolTip.visible: hovered; ToolTip.text: "Move Left"
                                        implicitWidth: 32; implicitHeight: 24
                                        leftPadding: 0; rightPadding: 0
                                        enabled: index > 0
                                        onClicked: toolbarTabCol.moveRightButton(index, -1)
                                    }
                                    KeplrButton {
                                        objectName: "moveRightRightBtn_" + btnId
                                        text: "→"
                                        ToolTip.visible: hovered; ToolTip.text: "Move Right"
                                        implicitWidth: 32; implicitHeight: 24
                                        leftPadding: 0; rightPadding: 0
                                        enabled: index < totalCount - 1
                                        onClicked: toolbarTabCol.moveRightButton(index, 1)
                                    }
                                }

                                Item {
                                    Layout.preferredWidth: 60
                                    Layout.preferredHeight: 24
                                    KeplrCheckBox {
                                        objectName: "collapseCheck_" + btnId
                                        anchors.centerIn: parent
                                        checked: isInsideCollapse
                                        ToolTip.visible: hovered
                                        ToolTip.text: checked
                                            ? "Tucked inside collapse arrow"
                                            : "Stays visible outside collapse arrow"
                                        onToggled: toolbarTabCol.setControlCollapsed(btnId, checked)
                                    }
                                }
                            }
                        }

                        // Fixed Fullscreen row (Always rightmost & outside collapse)
                        KeplrCheckBox {
                            Layout.fillWidth: true
                            text: "Fullscreen (Always rightmost, stays outside collapse)"
                            checked: (keplr.layout.toolbarButtons || []).indexOf("fullscreen") >= 0
                            onToggled: toolbarTabCol.toggleToolbarButton("fullscreen", checked)
                        }

                        // Option to place non-collapsed controls LEFT or RIGHT of the collapse arrow
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 8
                            Text {
                                Layout.fillWidth: true
                                text: "Outside-Collapse Controls Side:"
                                color: KeplrTheme.textPrimary
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                            KeplrButton {
                                objectName: "pinnedSideLeftBtn"
                                text: "Left of Arrow"
                                checkable: true
                                checked: String(keplr.layout.pinnedRightSide ?? "right") === "left"
                                implicitHeight: 26
                                onClicked: toolbarTabCol.setPinnedSide("left")
                            }
                            KeplrButton {
                                objectName: "pinnedSideRightBtn"
                                text: "Right of Arrow"
                                checkable: true
                                checked: String(keplr.layout.pinnedRightSide ?? "right") !== "left"
                                implicitHeight: 26
                                onClicked: toolbarTabCol.setPinnedSide("right")
                            }
                        }

                        KeplrButton { text: "Restore Default Layout"; onClicked: keplr.restoreDefaultLayout() }
                    }

                    // TAB 4: Keyboard Shortcuts
                    ColumnLayout {
                        id: shortcutsTabCol
                        visible: win.currentTab === 4
                        Layout.fillWidth: true
                        spacing: 8
                        Keys.onPressed: function(ev) { win.commitCapturedShortcut(ev) }

                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Keyboard Shortcuts"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true; Layout.fillWidth: true }
                            KeplrButton {
                                objectName: "resetShortcutsButton"
                                text: "Reset to Default"
                                onClicked: {
                                    keplr.resetShortcutsToDefault()
                                    win.capturingActionId = ""
                                    win.conflictMsg = ""
                                }
                            }
                        }
                        Text { visible: win.conflictMsg !== ""; text: win.conflictMsg; color: "#F59E0B"; font.pixelSize: 12 }
                        Repeater {
                            model: keplr.shortcuts
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: modelData.label + " (" + modelData.category + ")"; color: KeplrTheme.textPrimary; Layout.fillWidth: true; font.pixelSize: 12 }
                                Rectangle {
                                    id: shortcutBadge
                                    objectName: "shortcutBadge_" + modelData.id
                                    readonly property bool recording: win.capturingActionId === modelData.id
                                    implicitWidth: Math.max(120, badgeText.implicitWidth + 24)
                                    implicitHeight: 28
                                    radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
                                    color: recording
                                        ? Qt.rgba(KeplrTheme.accentPrimary.r, KeplrTheme.accentPrimary.g, KeplrTheme.accentPrimary.b, 0.28)
                                        : (badgeMouse.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassSurfaceColor)
                                    border.width: recording ? 1.5 : 1
                                    border.color: recording ? KeplrTheme.accentPrimary : KeplrTheme.glassBorderColor
                                    focus: recording

                                    Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }

                                    Text {
                                        id: badgeText
                                        anchors.centerIn: parent
                                        text: shortcutBadge.recording ? "Press shortcut…" : (modelData.currentKey || "Unbound")
                                        color: shortcutBadge.recording ? "#FFFFFF" : KeplrTheme.textPrimary
                                        font.pixelSize: 12
                                        font.family: shortcutBadge.recording ? "Segoe UI" : "Consolas"
                                        font.weight: shortcutBadge.recording ? Font.DemiBold : Font.Normal
                                    }

                                    MouseArea {
                                        id: badgeMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            win.capturingActionId = modelData.id
                                            shortcutBadge.forceActiveFocus()
                                        }
                                    }

                                    Keys.onPressed: function(ev) {
                                        if (win.capturingActionId === modelData.id) {
                                            win.commitCapturedShortcut(ev)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // TAB 5: Streaming & Updates
                    ColumnLayout {
                        visible: win.currentTab === 5
                        Layout.fillWidth: true
                        spacing: 10
                        Text { text: "Network Streaming & Updates"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        Text { text: "Custom User-Agent"; color: KeplrTheme.textSecondary }
                        KeplrTextField { Layout.fillWidth: true; text: String(keplr.settings["streaming.userAgent"] ?? ""); onEditingFinished: keplr.setSetting("streaming.userAgent", text) }
                        Text { text: "Update Manifest URL"; color: KeplrTheme.textSecondary }
                        KeplrTextField { Layout.fillWidth: true; text: String(keplr.settings["updates.manifestUrl"] ?? ""); onEditingFinished: keplr.setSetting("updates.manifestUrl", text) }
                        KeplrButton { text: "Check for Updates"; variant: "primary"; onClicked: win.updateInfo = keplr.invoke("updates.check") }
                        Text { visible: win.updateInfo !== null; text: win.updateInfo ? win.updateInfo.message : ""; color: KeplrTheme.textPrimary }
                    }

                    // TAB 6: Advanced & Backup
                    ColumnLayout {
                        visible: win.currentTab === 6
                        Layout.fillWidth: true
                        spacing: 10
                        Text { text: "Advanced MPV & Configuration Backup"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true }
                        TextArea {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 110
                            placeholderText: "Custom libmpv options (key=value per line)"
                            text: String(keplr.settings["advanced.mpvExtraOptions"] ?? "")
                            color: KeplrTheme.textPrimary
                            background: Rectangle {
                                radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
                                color: KeplrTheme.glassSurfaceColor
                                border.color: KeplrTheme.glassBorderColor
                            }
                            onEditingFinished: keplr.setSetting("advanced.mpvExtraOptions", text)
                        }
                        RowLayout {
                            spacing: 8
                            KeplrButton { text: "Export Backup…"; onClicked: exportBackupDlg.open() }
                            KeplrButton { text: "Restore Backup…"; onClicked: importBackupDlg.open() }
                            KeplrButton { text: "Reset Defaults"; onClicked: { keplr.invoke("settings.resetAll"); keplr.showToast("Settings reset") } }
                        }
                    }
                }
            }
        }
    }
}
