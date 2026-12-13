import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import Keplr 1.0
import KeplrUI

Rectangle {
    id: root
    property var theme: keplr.theme
    property bool isRightSide: keplr.sidebarSide === "right"
    property bool glassMode: KeplrTheme.glassEnabled

    color: KeplrTheme.glassElevatedColor
    border.color: KeplrTheme.glassBorderColor
    border.width: 1

    property var playlists: []
    property var groups: []
    property int selectedPlaylistId: -1
    property string selectedGroup: "All"
    property bool showUrlInput: false
    property Item backdropSource: null
    readonly property bool resizing: resizeMouse.pressed

    KeplrGlassPanel {
        anchors.fill: parent
        backdropSource: root.backdropSource
        glassEnabled: KeplrTheme.glassEnabled
        isLight: KeplrTheme.isLight
        baseColor: KeplrTheme.rawBgElevated
        panelOpacity: KeplrTheme.effectiveAlpha
        blurIntensity: KeplrTheme.blurIntensity
        cornerRadius: 0
        borderColor: KeplrTheme.glassBorderColor
    }

    VirtualPlaylistModel {
        id: playlistModel
        backend: keplr
        playlistId: root.selectedPlaylistId
        group: root.selectedGroup
    }

    function refreshMetadata() {
        var pls = keplr.invoke("playlist.list")
        playlists = pls ? pls : []
        var gArgs = selectedPlaylistId > 0 ? { playlistId: selectedPlaylistId } : {}
        var gs = keplr.invoke("playlist.listGroups", gArgs)
        groups = gs ? gs : []
        playlistModel.reload()
    }

    Component.onCompleted: refreshMetadata()

    Connections {
        target: keplr
        function onImportProgressChanged() {
            var prog = keplr.importProgress
            if (prog && prog.status === "completed") {
                if (prog.playlistId) root.selectedPlaylistId = Number(prog.playlistId)
                root.refreshMetadata()
            }
        }
    }

    FileDialog {
        id: importDialog
        title: "Import Playlist"
        nameFilters: ["Playlists (*.m3u *.m3u8 *.pls *.xspf)", "All Files (*)"]
        onAccepted: {
            var p = keplr.urlToLocalPath(selectedFile.toString())
            keplr.invoke("playlist.importFile", { filePath: p })
        }
    }

    FileDialog {
        id: exportDialog
        title: "Export Playlist"
        fileMode: FileDialog.SaveFile
        nameFilters: ["M3U8 (*.m3u8)", "PLS (*.pls)", "XSPF (*.xspf)"]
        onAccepted: {
            if (root.selectedPlaylistId <= 0) return
            var p = keplr.urlToLocalPath(selectedFile.toString())
            var fmt = p.split('.').pop() || "m3u8"
            var cnt = keplr.invoke("playlist.export", { playlistId: root.selectedPlaylistId, destPath: p, format: fmt })
            keplr.showToast("Exported " + cnt + " entries")
        }
    }

    // Resize Handle on inner edge
    Rectangle {
        width: 5
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: root.isRightSide ? parent.left : undefined
        anchors.right: root.isRightSide ? undefined : parent.right
        color: resizeMouse.containsMouse || resizeMouse.pressed ? (theme.accentPrimary ?? "#3B82F6") : "transparent"
        Behavior on color { ColorAnimation { duration: KeplrTheme.animFastDuration } }
        z: 10

        MouseArea {
            id: resizeMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.SizeHorCursor
            property real startX: 0
            property int startW: 340
            onPressed: function(mouse) {
                startX = mapToGlobal(mouse.x, 0).x
                startW = keplr.playlistWidth
            }
            onPositionChanged: function(mouse) {
                if (!pressed) return
                var gx = mapToGlobal(mouse.x, 0).x
                var delta = root.isRightSide ? (startX - gx) : (gx - startX)
                keplr.playlistWidth = Math.max(240, Math.min(600, Math.round(startW + delta)))
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        // Header
        RowLayout {
            Layout.fillWidth: true
            Text {
                text: "Playlist"
                color: theme.textPrimary ?? "#F4F7FC"
                font.pixelSize: 13
                font.bold: true
            }
            Text {
                text: playlistModel.totalCount.toLocaleString() + " items"
                color: theme.textMuted ?? "#707D94"
                font.pixelSize: 11
                font.family: "Consolas"
            }
            Item { Layout.fillWidth: true }
            ToolButton {
                width: 24; height: 24
                focusPolicy: Qt.NoFocus
                ToolTip.visible: hovered; ToolTip.text: "Dock Left / Right"
                onClicked: keplr.sidebarSide = (keplr.sidebarSide === "right" ? "left" : "right")
                contentItem: Text { text: root.isRightSide ? "⇄" : "⇄"; color: theme.textSecondary ?? "#B2BDD0"; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
            }
            ToolButton {
                width: 24; height: 24
                focusPolicy: Qt.NoFocus
                ToolTip.visible: hovered; ToolTip.text: "Hide Playlist (Ctrl+L)"
                onClicked: keplr.playlistVisible = false
                contentItem: KeplrIcon { anchors.centerIn: parent; name: "close"; size: 12; iconColor: theme.textSecondary ?? "#B2BDD0" }
            }
        }

        // Playlist Selector & Actions
        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            KeplrComboBox {
                id: plCombo
                Layout.fillWidth: true
                model: [{ id: -1, name: "All Playlists" }].concat(root.playlists)
                textRole: "name"
                onActivated: function(idx) {
                    var obj = model[idx]
                    root.selectedPlaylistId = obj ? Number(obj.id) : -1
                    root.selectedGroup = "All"
                    root.refreshMetadata()
                }
            }

            KeplrButton {
                text: "Import"
                onClicked: importDialog.open()
            }
            KeplrButton {
                text: "URL"
                checked: root.showUrlInput
                onClicked: root.showUrlInput = !root.showUrlInput
            }
        }

        // Remote Playlist URL Import
        ColumnLayout {
            visible: root.showUrlInput
            Layout.fillWidth: true
            spacing: 4
            KeplrTextField {
                id: urlNameField
                Layout.fillWidth: true
                placeholderText: "Playlist / IPTV Name"
            }
            KeplrTextField {
                id: urlStrField
                Layout.fillWidth: true
                placeholderText: "https://example.com/playlist.m3u8"
            }
            RowLayout {
                Layout.fillWidth: true
                KeplrButton {
                    text: "Fetch & Import"
                    variant: "primary"
                    Layout.fillWidth: true
                    onClicked: {
                        if (urlStrField.text.trim().length > 0) {
                            keplr.invoke("playlist.importUrl", {
                                url: urlStrField.text.trim(),
                                name: urlNameField.text.trim() || "Remote Playlist",
                                kind: "iptv"
                            })
                            root.showUrlInput = false
                        }
                    }
                }
                KeplrButton {
                    text: "Export"
                    enabled: root.selectedPlaylistId > 0
                    onClicked: exportDialog.open()
                }
            }
        }

        // Import Progress
        Rectangle {
            visible: keplr.importProgress && keplr.importProgress.status === "running"
            Layout.fillWidth: true
            height: 30
            radius: 6
            color: Qt.rgba(0.36, 0.55, 1.0, 0.16)
            RowLayout {
                anchors.fill: parent
                anchors.margins: 6
                Text {
                    text: "Importing… " + (keplr.importProgress ? keplr.importProgress.importedCount : 0)
                    color: theme.textPrimary ?? "#F4F7FC"
                    font.pixelSize: 11
                    Layout.fillWidth: true
                }
                KeplrButton {
                    text: "Cancel"
                    onClicked: keplr.invoke("playlist.cancelImport", { jobId: keplr.importProgress.jobId })
                }
            }
        }

        // Search & Group Filter
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            KeplrTextField {
                id: searchBox
                Layout.fillWidth: true
                placeholderText: "Search (FTS5)…"
                onTextChanged: searchDebounce.restart()
                Timer {
                    id: searchDebounce
                    interval: 120
                    onTriggered: playlistModel.search = searchBox.text
                }
            }
            KeplrComboBox {
                Layout.preferredWidth: 108
                model: ["All"].concat(root.groups.map(function(g) { return g[0] }))
                onActivated: function(idx) {
                    root.selectedGroup = model[idx]
                }
            }
        }

        // Quick Filter Chips
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            KeplrButton {
                text: "★ Favs"
                checkable: true
                checked: playlistModel.favoritesOnly
                onClicked: playlistModel.favoritesOnly = !playlistModel.favoritesOnly
            }
            KeplrButton {
                text: "Recent"
                checkable: true
                checked: playlistModel.recentOnly
                onClicked: playlistModel.recentOnly = !playlistModel.recentOnly
            }
            Item { Layout.fillWidth: true }
            KeplrButton {
                text: keplr.shuffle ? "Shuffle On" : "Shuffle"
                checkable: true
                checked: keplr.shuffle
                onClicked: keplr.shuffle = !keplr.shuffle
            }
        }

        // Virtualized 50,000+ ListView
        ListView {
            id: listView
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            reuseItems: true
            model: playlistModel
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: Rectangle {
                required property int index
                required property int itemId
                required property string title
                required property string url
                required property real durationSec
                required property string groupTitle
                required property bool isFavorite

                width: listView.width
                height: 44
                radius: 6
                color: {
                    if (keplr.playback.currentPath === url && keplr.playback.hasMedia) {
                        return Qt.rgba(0.36, 0.55, 1.0, 0.22)
                    }
                    return rowMouse.containsMouse ? (theme.bgHover ?? "#2A2D33") : "transparent"
                }

                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        keplr.setActiveQueue(
                            root.selectedPlaylistId,
                            playlistModel.search,
                            playlistModel.group,
                            playlistModel.favoritesOnly,
                            playlistModel.recentOnly,
                            playlistModel.sortBy,
                            index
                        )
                        keplr.loadFile(url, title, 0.0)
                        keplr.invoke("playlist.markPlayed", { itemId: itemId })
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 6
                    spacing: 8

                    Text {
                        text: String(index + 1)
                        color: theme.textMuted ?? "#6B7280"
                        font.pixelSize: 11
                        font.family: "Consolas"
                        Layout.preferredWidth: 34
                        horizontalAlignment: Text.AlignRight
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Text {
                            text: title
                            color: (keplr.playback.currentPath === url && keplr.playback.hasMedia)
                                ? (theme.accentPrimary ?? "#3B82F6")
                                : (theme.textPrimary ?? "#F3F4F6")
                            font.pixelSize: 12
                            font.bold: keplr.playback.currentPath === url && keplr.playback.hasMedia
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Text {
                            text: groupTitle.length > 0 ? groupTitle : url
                            color: theme.textMuted ?? "#707D94"
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }

                    Text {
                        visible: durationSec > 0
                        text: keplr.formatDuration(durationSec)
                        color: theme.textMuted ?? "#707D94"
                        font.pixelSize: 11
                        font.family: "Consolas"
                    }

                    ToolButton {
                        width: 24; height: 24
                        focusPolicy: Qt.NoFocus
                        onClicked: playlistModel.toggleFavoriteAt(index)
                        contentItem: Text {
                            text: isFavorite ? "♥" : "♡"
                            color: isFavorite ? "#EF4444" : (theme.textMuted ?? "#707D94")
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }
        }
    }
}
