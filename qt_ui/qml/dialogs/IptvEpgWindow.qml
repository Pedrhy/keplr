import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import Keplr 1.0
import KeplrUI

Window {
    id: win
    title: "IPTV & XMLTV Program Guide"
    width: 980
    height: 640
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    property var playlists: []
    property var groups: []
    property int selectedPlaylistId: -1
    property string selectedGroup: "All"
    property var selectedChannel: null
    property var nowNext: null
    property var schedule: []
    property string epgStatus: ""

    VirtualPlaylistModel {
        id: iptvModel
        backend: keplr
        playlistId: win.selectedPlaylistId
        group: win.selectedGroup
    }

    function refreshAll() {
        var pls = keplr.invoke("playlist.list")
        playlists = pls ? pls : []
        var gs = keplr.invoke("playlist.listGroups", selectedPlaylistId > 0 ? { playlistId: selectedPlaylistId } : {})
        groups = gs ? gs : []
        iptvModel.reload()
    }

    onVisibleChanged: {
        if (visible) {
            refreshAll()
            windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false)
        }
    }
    Connections {
        target: keplr
        function onThemeChanged() { if (win.visible) windowFx.applyEffects(win, KeplrTheme.glassEnabled, KeplrTheme.isLight, false) }
    }

    FileDialog {
        id: xmltvDialog
        title: "Load XMLTV EPG File"
        nameFilters: ["XMLTV (*.xml *.xmltv)", "All Files (*)"]
        onAccepted: {
            var p = keplr.urlToLocalPath(selectedFile.toString())
            var res = keplr.invoke("epg.importFile", { path: p })
            if (res) epgStatus = "Loaded " + res[0] + " channels, " + res[1] + " programmes"
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Text { text: "IPTV & XMLTV Program Guide"; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.pixelSize: 15; font.bold: true }
            Item { Layout.fillWidth: true }
            TextField { id: epgUrlField; Layout.preferredWidth: 260; text: String(keplr.settings["iptv.epgXmltvUrl"] ?? ""); placeholderText: "XMLTV URL…" }
            Button {
                text: "Sync XMLTV"
                onClicked: {
                    if (epgUrlField.text.trim()) {
                        var res = keplr.invoke("epg.importUrl", { url: epgUrlField.text.trim() })
                        if (res) epgStatus = "Loaded " + res[0] + " channels, " + res[1] + " programmes"
                    }
                }
            }
            Button { text: "Load XMLTV File"; onClicked: xmltvDialog.open() }
        }

        Text { visible: epgStatus !== ""; text: epgStatus; color: "#10B981"; font.pixelSize: 12 }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            // Categories
            Rectangle {
                Layout.preferredWidth: 210
                Layout.fillHeight: true
                radius: 8
                color: keplr.theme.bgElevated ?? "#18191C"
                border.color: keplr.theme.border ?? "#2E3138"

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 6
                    ComboBox {
                        Layout.fillWidth: true
                        model: [{ id: -1, name: "All Sources" }].concat(win.playlists)
                        textRole: "name"
                        onActivated: function(i) {
                            win.selectedPlaylistId = model[i] ? Number(model[i].id) : -1
                            win.selectedGroup = "All"
                            win.refreshAll()
                        }
                    }
                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: [["All", iptvModel.totalCount]].concat(win.groups)
                        delegate: ItemDelegate {
                            width: ListView.view.width
                            text: modelData[0] + " (" + modelData[1] + ")"
                            highlighted: win.selectedGroup === modelData[0]
                            onClicked: win.selectedGroup = modelData[0]
                        }
                    }
                }
            }

            // Channels
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 8
                color: keplr.theme.bgElevated ?? "#18191C"
                border.color: keplr.theme.border ?? "#2E3138"
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 6
                    TextField { Layout.fillWidth: true; placeholderText: "Search channels…"; onTextChanged: iptvModel.search = text }
                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        reuseItems: true
                        model: iptvModel
                        delegate: ItemDelegate {
                            required property int index
                            required property int itemId
                            required property string title
                            required property string url
                            required property string groupTitle
                            required property string tvgId
                            required property string tvgName

                            width: ListView.view.width
                            text: title + (groupTitle ? "  [" + groupTitle + "]" : "")
                            onClicked: {
                                win.selectedChannel = { title: title, url: url, tvgId: tvgId, tvgName: tvgName }
                                var key = tvgId || tvgName || title
                                win.nowNext = keplr.invoke("epg.nowNext", { channelId: key })
                                win.schedule = keplr.invoke("epg.schedule", { channelId: key, limit: 20 }) || []
                            }
                            onDoubleClicked: {
                                keplr.setActiveQueue(win.selectedPlaylistId, iptvModel.search, iptvModel.group, false, false, "position", index)
                                keplr.loadFile(url, title, 0.0)
                                keplr.invoke("playlist.markPlayed", { itemId: itemId })
                            }
                        }
                    }
                }
            }

            // EPG Schedule
            Rectangle {
                Layout.preferredWidth: 300
                Layout.fillHeight: true
                radius: 8
                color: keplr.theme.bgElevated ?? "#18191C"
                border.color: keplr.theme.border ?? "#2E3138"
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8
                    Text { text: win.selectedChannel ? win.selectedChannel.title : "Program Schedule"; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.bold: true; font.pixelSize: 13 }
                    Button {
                        visible: win.selectedChannel !== null
                        text: "Play Channel"
                        onClicked: {
                            if (win.selectedChannel) keplr.loadFile(win.selectedChannel.url, win.selectedChannel.title, 0.0)
                        }
                    }
                    Rectangle {
                        visible: win.nowNext && win.nowNext.current
                        Layout.fillWidth: true
                        height: 64
                        radius: 6
                        color: keplr.theme.bgSurface ?? "#202226"
                        Column {
                            anchors.fill: parent; anchors.margins: 8; spacing: 2
                            Text { text: "LIVE NOW"; color: "#10B981"; font.pixelSize: 10; font.bold: true }
                            Text { text: win.nowNext && win.nowNext.current ? win.nowNext.current.title : ""; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.pixelSize: 12; elide: Text.ElideRight; width: parent.width }
                        }
                    }
                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: win.schedule
                        delegate: ItemDelegate {
                            width: ListView.view.width
                            text: new Date(modelData.startUtc * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) + " · " + modelData.title
                        }
                    }
                }
            }
        }
    }
}
