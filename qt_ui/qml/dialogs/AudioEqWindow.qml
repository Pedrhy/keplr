import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI
import "../components"

Window {
    id: win
    title: "Audio Equalizer & Visualizer"
    width: 720
    height: 540
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    readonly property var freqs: ["31Hz", "62Hz", "125Hz", "250Hz", "500Hz", "1kHz", "2kHz", "4kHz", "8kHz", "16kHz"]
    property bool eqEnabled: false
    property string eqPreset: "Flat"
    property var eqBands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    property var presets: []
    property bool vizEnabled: Boolean(keplr.settings["audio.visualizerEnabled"] ?? false)

    function loadEq() {
        var res = keplr.invoke("audio.getEqualizer")
        if (res) {
            eqEnabled = Boolean(res.current.enabled)
            eqPreset = String(res.current.preset || "Flat")
            eqBands = res.current.bands || [0,0,0,0,0,0,0,0,0,0]
            presets = res.presets || []
        }
    }

    function applyEq() {
        keplr.invoke("audio.setEqualizer", {
            eq: { enabled: eqEnabled, preset: eqPreset, bands: eqBands }
        })
    }

    onVisibleChanged: {
        if (visible) {
            loadEq()
            windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
        }
    }
    Connections {
        target: keplr
        function onThemeChanged() { if (win.visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false) }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            Text { text: "10-Band Parametric Equalizer"; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.pixelSize: 15; font.bold: true; Layout.fillWidth: true }
            KeplrCheckBox {
                text: eqEnabled ? "Enabled" : "Bypassed"
                checked: eqEnabled
                onToggled: { eqEnabled = checked; applyEq() }
            }
        }

        Flow {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: win.presets
                KeplrButton {
                    text: modelData[0]
                    checkable: true
                    checked: win.eqPreset === modelData[0]
                    onClicked: {
                        win.eqPreset = modelData[0]
                        win.eqBands = modelData[1].slice()
                        if (win.eqPreset !== "Flat") win.eqEnabled = true
                        win.applyEq()
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 200
            radius: KeplrTheme.glassCornerRadius
            color: KeplrTheme.glassElevatedColor
            border.color: KeplrTheme.glassBorderColor
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.margins: 12
                Repeater {
                    model: 10
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: (win.eqBands[index] > 0 ? "+" : "") + Number(win.eqBands[index]).toFixed(1)
                            color: keplr.theme.textSecondary ?? "#B2BDD0"
                            font.pixelSize: 10
                            font.family: "Consolas"
                        }
                        KeplrSlider {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.fillHeight: true
                            orientation: Qt.Vertical
                            from: -12; to: 12; stepSize: 0.5
                            value: Number(win.eqBands[index])
                            onMoved: {
                                var copy = win.eqBands.slice()
                                copy[index] = value
                                win.eqBands = copy
                                win.eqPreset = "Custom"
                                win.applyEq()
                            }
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: win.freqs[index]
                            color: keplr.theme.textMuted ?? "#707D94"
                            font.pixelSize: 11
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Text { text: "WASAPI Loopback FFT Spectrum"; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.pixelSize: 14; font.bold: true; Layout.fillWidth: true }
            KeplrButton {
                text: win.vizEnabled ? "Disable Visualizer" : "Enable Visualizer"
                onClicked: {
                    win.vizEnabled = !win.vizEnabled
                    keplr.invoke("audio.setVisualizer", { enabled: win.vizEnabled })
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 10
            color: "#0A0B0D"
            border.color: keplr.theme.border ?? "#2E3138"

            Row {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 4
                visible: win.vizEnabled
                Repeater {
                    model: keplr.spectrum.bars ?? []
                    Rectangle {
                        width: Math.max(3, (parent.width - 39 * 4) / 40)
                        height: Math.max(4, Number(modelData) * parent.height)
                        anchors.bottom: parent.bottom
                        radius: 3
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: keplr.theme.accentSecondary ?? "#60A5FA" }
                            GradientStop { position: 1.0; color: keplr.theme.accentPrimary ?? "#3B82F6" }
                        }
                    }
                }
            }

            Text {
                visible: !win.vizEnabled
                anchors.centerIn: parent
                text: "Visualizer idle (0% CPU). Click Enable Visualizer to display live FFT audio bars."
                color: keplr.theme.textMuted ?? "#707D94"
            }
        }
    }
}
