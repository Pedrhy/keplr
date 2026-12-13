import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import KeplrUI
import "../components"

Window {
    id: win
    title: "Clipping & Recording Studio"
    width: 720
    height: 620
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    property string mode: "localLosslessCopy"
    property string outputDir: ""
    property string advisory: ""

    function refreshAdvisory() {
        advisory = String(keplr.invoke("recording.precisionAdvisory", { mode: mode }) ?? "")
    }

    onVisibleChanged: {
        if (visible) {
            windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
            if (!sourceField.text && keplr.playback.currentPath) {
                sourceField.text = String(keplr.playback.currentPath)
            }
            if (outputDir === "") {
                outputDir = String(keplr.invoke("recording.defaultOutputDir") ?? "")
            }
            refreshAdvisory()
        }
    }

    Connections {
        target: keplr
        function onThemeChanged() { if (win.visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false) }
    }

    FolderDialog {
        id: outFolderDialog
        title: "Select Output Directory"
        onAccepted: outputDir = keplr.urlToLocalPath(selectedFolder.toString())
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: [
                    { id: "localLosslessCopy", label: "Lossless Copy" },
                    { id: "localReencode", label: "Re-encode (Frame-Accurate)" },
                    { id: "streamRemux", label: "Stream Remux" },
                    { id: "liveStreamCapture", label: "Live Stream Capture" }
                ]
                Button {
                    text: modelData.label
                    checkable: true
                    checked: win.mode === modelData.id
                    onClicked: { win.mode = modelData.id; win.refreshAdvisory() }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: advTxt.implicitHeight + 14
            radius: 8
            color: Qt.rgba(0.96, 0.62, 0.04, 0.14)
            border.color: Qt.rgba(0.96, 0.62, 0.04, 0.4)
            Text {
                id: advTxt
                anchors.fill: parent
                anchors.margins: 8
                text: win.advisory
                color: "#FBBF24"
                font.pixelSize: 12
                wrapMode: Text.Wrap
            }
        }

        RowLayout {
            Layout.fillWidth: true
            TextField { id: sourceField; Layout.fillWidth: true; placeholderText: "Media file path or stream URL…" }
            Button { text: "Use Current"; onClicked: sourceField.text = String(keplr.playback.currentPath ?? "") }
        }

        RowLayout {
            visible: win.mode === "localLosslessCopy" || win.mode === "localReencode"
            Layout.fillWidth: true
            spacing: 8
            Text { text: "Start (s):"; color: keplr.theme.textSecondary ?? "#B2BDD0" }
            TextField {
                id: startField
                Layout.preferredWidth: 90
                text: keplr.clipStartSec.toFixed(1)
                onEditingFinished: keplr.clipStartSec = Number(text) || 0
            }
            Button {
                text: "Mark In"
                onClicked: {
                    keplr.clipStartSec = Number(keplr.playback.position ?? 0)
                    startField.text = keplr.clipStartSec.toFixed(1)
                }
            }
            Text { text: "End (s):"; color: keplr.theme.textSecondary ?? "#B2BDD0" }
            TextField {
                id: endField
                Layout.preferredWidth: 90
                text: keplr.clipEndSec.toFixed(1)
                onEditingFinished: keplr.clipEndSec = Number(text) || 0
            }
            Button {
                text: "Mark Out"
                onClicked: {
                    keplr.clipEndSec = Number(keplr.playback.position ?? 0)
                    endField.text = keplr.clipEndSec.toFixed(1)
                }
            }
            Button {
                text: "Preview"
                onClicked: {
                    if (sourceField.text.trim().length > 0) {
                        if (keplr.playback.currentPath !== sourceField.text.trim()) {
                            keplr.loadFile(sourceField.text.trim(), "", keplr.clipStartSec)
                        } else {
                            keplr.seekAbsolute(keplr.clipStartSec)
                            keplr.play()
                        }
                        keplr.invoke("playback.setAbLoop", { a: keplr.clipStartSec, b: keplr.clipEndSec })
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            TextField { id: nameField; Layout.fillWidth: true; text: "keplr_clip"; placeholderText: "Filename prefix" }
            ComboBox { id: fmtCombo; model: ["mp4", "mkv", "ts", "webm"] }
            ComboBox { id: codecCombo; visible: win.mode === "localReencode"; model: ["libx264", "libx265", "libvpx-vp9"] }
        }

        RowLayout {
            Layout.fillWidth: true
            TextField { Layout.fillWidth: true; text: win.outputDir; onTextChanged: win.outputDir = text; placeholderText: "Output Directory" }
            Button { text: "Browse…"; onClicked: outFolderDialog.open() }
            Button {
                text: win.mode === "liveStreamCapture" ? "Start Recording" : "Export Clip"
                onClicked: {
                    if (!sourceField.text.trim()) return
                    var stamp = new Date().toISOString().replace(/[:.]/g, "-").slice(0, 19)
                    var fmt = fmtCombo.currentText
                    var outPath = win.outputDir + "/" + (nameField.text.trim() || "keplr_clip") + "_" + stamp + "." + fmt
                    keplr.invoke("recording.startJob", {
                        request: {
                            mode: win.mode,
                            source: sourceField.text.trim(),
                            outputPath: outPath,
                            startSec: (win.mode === "localLosslessCopy" || win.mode === "localReencode") ? keplr.clipStartSec : null,
                            endSec: (win.mode === "localLosslessCopy" || win.mode === "localReencode") ? keplr.clipEndSec : null,
                            format: fmt,
                            videoCodec: codecCombo.currentText,
                            audioCodec: "aac",
                            crf: 18,
                            userAgent: null
                        }
                    })
                    keplr.showToast("Background export started")
                }
            }
        }

        Text { text: "Background Jobs"; color: keplr.theme.textMuted ?? "#707D94"; font.bold: true; font.pixelSize: 11 }
        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: keplr.recordingJobs
            delegate: Rectangle {
                width: ListView.view.width
                height: 62
                radius: 8
                color: keplr.theme.bgElevated ?? "#18191C"
                border.color: keplr.theme.border ?? "#2E3138"
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 4
                    RowLayout {
                        Layout.fillWidth: true
                        Text { text: modelData.outputPath; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.pixelSize: 12; elide: Text.ElideMiddle; Layout.fillWidth: true }
                        Button {
                            visible: modelData.status === "running"
                            text: "Cancel"
                            onClicked: keplr.invoke("recording.cancelJob", { id: modelData.id })
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        ProgressBar { Layout.fillWidth: true; from: 0; to: 100; value: Number(modelData.progressPct ?? 0) }
                        Text {
                            text: String(modelData.status).toUpperCase() + " " + Number(modelData.progressPct ?? 0).toFixed(1) + "%"
                            color: keplr.theme.textSecondary ?? "#B2BDD0"
                            font.pixelSize: 11
                            font.family: "Consolas"
                        }
                    }
                }
            }
        }
    }
}
