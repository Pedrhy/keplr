import QtQuick
import QtQuick.Layouts
import KeplrUI
import "../components"

Window {
    id: win
    title: "About Keplr"
    width: 440
    height: 300
    minimumWidth: 400
    minimumHeight: 270
    flags: Qt.Dialog | Qt.WindowTitleHint | Qt.WindowCloseButtonHint
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    onVisibleChanged: if (visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
    Connections {
        target: keplr
        function onThemeChanged() { if (win.visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false) }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 22
        spacing: 12

        RowLayout {
            spacing: 12
            Image {
                source: "qrc:/qt/qml/KeplrUI/assets/icons/icon.png"
                sourceSize.width: 48
                sourceSize.height: 48
                Layout.preferredWidth: 48
                Layout.preferredHeight: 48
                fillMode: Image.PreserveAspectFit
            }
            ColumnLayout {
                spacing: 2
                Text {
                    text: "KEPLR"
                    color: keplr.theme.textPrimary ?? "#F4F7FC"
                    font.pixelSize: 18
                    font.bold: true
                    font.letterSpacing: 1.4
                }
                Text {
                    text: "Version 1.0.0 — Native Desktop Media Architecture"
                    color: keplr.theme.accentPrimary ?? "#3B82F6"
                    font.pixelSize: 12
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: keplr.theme.border ?? "#2E3138"
        }

        Text {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            color: keplr.theme.textSecondary ?? "#B2BDD0"
            font.pixelSize: 12
            lineHeight: 1.45
            text: "Powered by a modular Rust backend (tokio, rusqlite WAL+FTS5, FFmpeg/FFprobe), libmpv hardware-accelerated OpenGL FBO rendering, and native Qt 6.8 Quick/QML."
        }

        Item { Layout.fillHeight: true }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            KeplrButton {
                text: "Close"
                variant: "primary"
                onClicked: win.close()
            }
        }
    }
}
