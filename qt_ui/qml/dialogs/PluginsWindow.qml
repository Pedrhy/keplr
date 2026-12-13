import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI

Window {
    id: win
    title: "Plugin Manager"
    width: 720
    height: 540
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    property var plugins: []

    signal openPluginWorkspaceRequested(string entryPoint)

    function refresh() {
        plugins = keplr.invoke("plugins.list") || []
    }

    onVisibleChanged: {
        if (visible) {
            refresh()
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

        RowLayout {
            Layout.fillWidth: true
            Text { text: "Sandboxed Plugin Ecosystem"; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.pixelSize: 15; font.bold: true; Layout.fillWidth: true }
            Button {
                text: "Reload Plugins"
                onClicked: { plugins = keplr.invoke("plugins.reload") || []; keplr.refreshThemesAndLayouts() }
            }
        }

        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 8
            model: win.plugins
            delegate: Rectangle {
                width: ListView.view.width
                height: pCol.implicitHeight + 20
                radius: KeplrTheme.glassCornerRadius
                color: KeplrTheme.glassElevatedColor
                border.color: KeplrTheme.glassBorderColor
                border.width: 1

                ColumnLayout {
                    id: pCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6
                    RowLayout {
                        Layout.fillWidth: true
                        Text { text: modelData.manifest.name + " v" + modelData.manifest.version; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.bold: true; Layout.fillWidth: true }
                        Button {
                            visible: (modelData.manifest.entryPoint || "") !== ""
                            text: "Open…"
                            onClicked: {
                                win.openPluginWorkspaceRequested(modelData.manifest.entryPoint)
                                win.close()
                            }
                        }
                        Button {
                            text: modelData.enabled ? "Disable" : "Enable"
                            onClicked: {
                                keplr.invoke("plugins.setEnabled", { pluginId: modelData.manifest.id, enabled: !modelData.enabled })
                                win.refresh()
                                keplr.refreshThemesAndLayouts()
                            }
                        }
                    }
                    Text { text: modelData.manifest.description; color: keplr.theme.textSecondary ?? "#B2BDD0"; font.pixelSize: 12; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Text { visible: modelData.lastError !== ""; text: modelData.lastError; color: "#EF4444"; font.pixelSize: 11 }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        Repeater {
                            model: modelData.manifest.permissions || []
                            Button {
                                property bool granted: (modelData.grantedPermissions || []).indexOf(modelData) >= 0
                                text: (granted ? "✓ " : "○ ") + modelData
                                onClicked: {
                                    keplr.invoke("plugins.setPermission", {
                                        pluginId: win.plugins[index].manifest.id,
                                        permission: modelData,
                                        granted: !granted
                                    })
                                    win.refresh()
                                    keplr.refreshThemesAndLayouts()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
