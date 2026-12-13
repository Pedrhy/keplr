import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI
import "../components"

Window {
    id: win
    title: "Open Network Stream"
    width: 560
    height: 430
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    property var savedStreams: []

    function refreshStreams() {
        var res = keplr.invoke("streams.list")
        savedStreams = res ? res : []
    }

    onVisibleChanged: {
        if (visible) {
            refreshStreams()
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
        spacing: 10

        Text { text: "Stream URL (HTTP / HTTPS / RTSP / HLS / RTMP)"; color: KeplrTheme.textSecondary; font.pixelSize: 12 }
        KeplrTextField {
            id: urlField
            Layout.fillWidth: true
            placeholderText: "https://example.com/stream.m3u8"
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            KeplrTextField { id: nameField; Layout.fillWidth: true; placeholderText: "Bookmark Name (optional)" }
            KeplrTextField {
                id: uaField
                Layout.fillWidth: true
                text: String(keplr.settings["streaming.userAgent"] ?? "Keplr/1.0")
                placeholderText: "Custom User-Agent"
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            KeplrButton {
                text: "Save Bookmark"
                onClicked: {
                    if (urlField.text.trim().length > 0) {
                        keplr.invoke("streams.save", {
                            name: nameField.text.trim() || urlField.text.trim(),
                            url: urlField.text.trim(),
                            userAgent: uaField.text.trim()
                        })
                        win.refreshStreams()
                    }
                }
            }
            KeplrButton {
                text: "Play Stream"
                variant: "primary"
                onClicked: {
                    if (urlField.text.trim().length > 0) {
                        if (uaField.text.trim().length > 0) {
                            keplr.invoke("playback.setMpvProperty", { name: "user-agent", value: uaField.text.trim() })
                        }
                        keplr.loadFile(urlField.text.trim(), nameField.text.trim(), 0.0)
                        win.close()
                    }
                }
            }
        }

        Text { text: "Saved Streams"; color: KeplrTheme.textMuted; font.pixelSize: 11; font.bold: true }
        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: win.savedStreams
            delegate: Rectangle {
                width: ListView.view.width
                height: 44
                radius: Math.max(6, KeplrTheme.glassCornerRadius - 2)
                color: KeplrTheme.glassElevatedColor
                border.color: KeplrTheme.glassBorderColor
                border.width: 1
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Text { text: modelData.name; color: KeplrTheme.textPrimary; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                        Text { text: modelData.url; color: KeplrTheme.textMuted; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
                    }
                    KeplrButton {
                        text: "Play"
                        variant: "primary"
                        onClicked: {
                            keplr.loadFile(modelData.url, modelData.name, 0.0)
                            win.close()
                        }
                    }
                    KeplrButton {
                        text: "×"
                        onClicked: {
                            keplr.invoke("streams.delete", { id: modelData.id })
                            win.refreshStreams()
                        }
                    }
                }
            }
        }
    }
}
