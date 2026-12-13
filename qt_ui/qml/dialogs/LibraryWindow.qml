import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import KeplrUI

Window {
    id: win
    title: "Media Library & Watch History"
    width: 960
    height: 620
    color: KeplrTheme.glassEnabled ? KeplrTheme.glassBaseColor : KeplrTheme.rawBgBase

    property var folders: []
    property var items: []
    property var history: []
    property string filter: "all"
    property string search: ""

    function refresh() {
        folders = keplr.invoke("library.listFolders") || []
        items = keplr.invoke("library.query", { search: search, filter: filter, limit: 200, offset: 0 }) || []
        history = keplr.invoke("playback.history", { limit: 60 }) || []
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

    FolderDialog {
        id: addFolderDlg
        title: "Add Media Library Folder"
        onAccepted: {
            var p = keplr.urlToLocalPath(selectedFolder.toString())
            keplr.invoke("library.addFolder", { path: p })
            win.refresh()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Text { text: "Media Library"; color: keplr.theme.textPrimary ?? "#F4F7FC"; font.pixelSize: 15; font.bold: true }
            Item { Layout.fillWidth: true }
            Button { text: "+ Add Folder"; onClicked: addFolderDlg.open() }
            Button {
                text: (keplr.libraryProgress && keplr.libraryProgress.scanning) ? "Cancel Scan" : "Scan Library"
                onClicked: {
                    if (keplr.libraryProgress && keplr.libraryProgress.scanning) keplr.invoke("library.cancelScan")
                    else keplr.invoke("library.startScan")
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: [
                    ["all", "All Media"],
                    ["continue", "Continue Watching"],
                    ["recent", "Recently Played"],
                    ["favorites", "Favorites"],
                    ["video", "Videos"],
                    ["audio", "Audio"],
                    ["history", "Watch History"]
                ]
                Button {
                    text: modelData[1]
                    checkable: true
                    checked: win.filter === modelData[0]
                    onClicked: { win.filter = modelData[0]; win.refresh() }
                }
            }
            Item { Layout.fillWidth: true }
            TextField {
                Layout.preferredWidth: 220
                placeholderText: "Search library…"
                onTextChanged: { win.search = text; win.refresh() }
            }
        }

        ListView {
            visible: win.filter === "history"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: win.history
            delegate: ItemDelegate {
                width: ListView.view.width
                text: (modelData.title || modelData.mediaPath) + "  (" + keplr.formatDuration(modelData.positionSec) + " / " + keplr.formatDuration(modelData.durationSec) + ")"
                onClicked: keplr.loadFile(modelData.mediaPath, modelData.title || "", -1.0)
            }
        }

        GridView {
            visible: win.filter !== "history"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            cellWidth: 220
            cellHeight: 185
            model: win.items
            delegate: Rectangle {
                width: 208
                height: 174
                radius: 8
                color: keplr.theme.bgElevated ?? "#18191C"
                border.color: keplr.theme.border ?? "#2E3138"

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 6
                    spacing: 4
                    Rectangle {
                        Layout.fillWidth: true
                        height: 112
                        radius: 6
                        color: "#090B10"
                        clip: true
                        Image {
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            source: modelData.thumbnailPath ? ("file:///" + modelData.thumbnailPath) : ""
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: keplr.loadFile(modelData.path, modelData.title, modelData.resumeSec > 10 ? modelData.resumeSec : 0.0)
                        }
                    }
                    Text {
                        text: modelData.title
                        color: keplr.theme.textPrimary ?? "#F4F7FC"
                        font.pixelSize: 12
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: modelData.width > 0 ? (modelData.width + "×" + modelData.height) : String(modelData.mediaType).toUpperCase()
                            color: keplr.theme.textMuted ?? "#707D94"
                            font.pixelSize: 11
                            Layout.fillWidth: true
                        }
                        ToolButton {
                            width: 24; height: 22
                            onClicked: { keplr.invoke("library.toggleFavorite", { mediaId: modelData.id }); win.refresh() }
                            contentItem: Text { text: modelData.isFavorite ? "♥" : "♡"; color: modelData.isFavorite ? "#EF4444" : "#888" }
                        }
                    }
                }
            }
        }
    }
}
