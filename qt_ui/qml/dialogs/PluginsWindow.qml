import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import KeplrUI

Window {
    id: win
    title: "Plugin Manager"
    width: 760
    height: 560
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    property var plugins: []
    property string statusMsg: ""
    property bool statusError: false

    signal openPluginWorkspaceRequested(string pluginId)

    function refresh() {
        keplr.refreshPlugins()
        plugins = keplr.plugins || []
    }

    onVisibleChanged: {
        if (visible) {
            statusMsg = ""
            refresh()
            windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
        }
    }
    Connections {
        target: keplr
        function onThemeChanged() { if (win.visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false) }
        function onPluginsChanged() { if (win.visible) win.plugins = keplr.plugins || [] }
    }

    FileDialog {
        id: installArchiveDlg
        title: "Install Standalone Plugin Package"
        nameFilters: ["Keplr Plugins (*.keplr-plugin *.zip)", "All files (*)"]
        onAccepted: {
            var res = keplr.installPluginArchive(selectedFile.toString())
            if (res.ok && res.data) {
                win.statusError = false
                win.statusMsg = "Installed '" + res.data.manifest.name + "' v" + res.data.manifest.version
                win.refresh()
            } else {
                win.statusError = true
                win.statusMsg = res.error || "Failed to install plugin package."
            }
        }
    }

    FolderDialog {
        id: installFolderDlg
        title: "Install Unpacked Plugin Folder"
        onAccepted: {
            var res = keplr.installPluginFolder(selectedFolder.toString())
            if (res.ok && res.data) {
                win.statusError = false
                win.statusMsg = "Installed '" + res.data.manifest.name + "' v" + res.data.manifest.version
                win.refresh()
            } else {
                win.statusError = true
                win.statusMsg = res.error || "Failed to install plugin folder."
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Text { text: "Sandboxed Plugin Ecosystem"; color: KeplrTheme.textPrimary; font.pixelSize: 15; font.bold: true; Layout.fillWidth: true }
            KeplrButton {
                objectName: "installPluginArchiveBtn"
                text: "+ Install Plugin (.keplr-plugin / .zip)"
                variant: "primary"
                onClicked: installArchiveDlg.open()
            }
            KeplrButton {
                objectName: "installPluginFolderBtn"
                text: "+ Folder"
                onClicked: installFolderDlg.open()
            }
            KeplrButton {
                objectName: "reloadPluginsBtn"
                text: "Reload"
                onClicked: { keplr.invoke("plugins.reload"); win.refresh(); keplr.refreshThemesAndLayouts() }
            }
        }

        Text {
            visible: win.statusMsg !== ""
            Layout.fillWidth: true
            text: win.statusMsg
            color: win.statusError ? "#EF4444" : "#10B981"
            font.pixelSize: 12
            wrapMode: Text.Wrap
        }

        Item {
            visible: win.plugins.length === 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            Column {
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 480)
                spacing: 8
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "No plugins installed"
                    color: KeplrTheme.textPrimary
                    font.pixelSize: 15
                    font.bold: true
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: "Keplr ships clean with zero preinstalled plugins. Click '+ Install Plugin (.keplr-plugin / .zip)', '+ Folder', or drop a .keplr-plugin file onto the player window to add one."
                    color: KeplrTheme.textSecondary
                    font.pixelSize: 12
                }
            }
        }

        ListView {
            visible: win.plugins.length > 0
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
                        spacing: 6
                        Text {
                            text: modelData.manifest.name + " v" + modelData.manifest.version
                            color: KeplrTheme.textPrimary
                            font.bold: true
                            Layout.fillWidth: true
                        }
                        KeplrButton {
                            visible: (modelData.manifest.entryQml || "") !== ""
                            text: "Open…"
                            variant: "primary"
                            onClicked: {
                                win.openPluginWorkspaceRequested(modelData.manifest.id)
                                win.close()
                            }
                        }
                        KeplrButton {
                            text: modelData.enabled ? "Disable" : "Enable"
                            onClicked: {
                                keplr.invoke("plugins.setEnabled", { pluginId: modelData.manifest.id, enabled: !modelData.enabled })
                                win.refresh()
                                keplr.refreshThemesAndLayouts()
                            }
                        }
                        KeplrButton {
                            text: "Remove"
                            variant: "ghost"
                            onClicked: {
                                keplr.invoke("plugins.uninstall", { pluginId: modelData.manifest.id })
                                win.refresh()
                                keplr.refreshThemesAndLayouts()
                            }
                        }
                    }
                    Text { text: modelData.manifest.description; color: KeplrTheme.textSecondary; font.pixelSize: 12; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Text { visible: modelData.lastError !== ""; text: modelData.lastError; color: "#EF4444"; font.pixelSize: 11 }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        Repeater {
                            model: modelData.manifest.permissions || []
                            KeplrButton {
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
