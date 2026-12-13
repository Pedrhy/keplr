import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI

Item {
    id: root
    objectName: "pluginWorkspaceHost"

    property bool workspaceOpen: false
    property Item backdropSource: null
    property string activePluginId: ""
    property var activePluginInfo: null
    property string errorText: ""
    property string loadedEntryUrl: ""
    property var sharedStates: ({})

    property var _pendingHttp: ({})
    property int _reqSeq: 1

    opacity: workspaceOpen ? 1.0 : 0.0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: KeplrTheme.animDuration; easing.type: Easing.OutQuint } }

    function findPlugin(pid) {
        var list = keplr.plugins || []
        for (var i = 0; i < list.length; ++i) {
            if (list[i].manifest && list[i].manifest.id === pid) return list[i]
        }
        return null
    }

    function openPlugin(pid) {
        errorText = ""
        activePluginId = pid
        keplr.refreshPlugins()
        syncPluginState()
        workspaceOpen = true
    }

    function closeWorkspace() {
        keplr.invoke("playback.stopThemeAudio")
        workspaceOpen = false
    }

    function syncPluginState() {
        if (!activePluginId) {
            activePluginInfo = null
            loadedEntryUrl = ""
            return
        }
        var info = findPlugin(activePluginId)
        activePluginInfo = info
        if (!info || !info.enabled || info.lastError) {
            loadedEntryUrl = ""
            return
        }
        var rel = String((info.manifest && info.manifest.entryQml) ? info.manifest.entryQml : "")
        if (rel === "") {
            loadedEntryUrl = ""
            errorText = "Plugin does not declare an entryQml workspace."
            return
        }
        var u = keplr.pluginAssetUrl(info.path, rel)
        if (u === "") {
            loadedEntryUrl = ""
            errorText = "Unable to locate plugin entry asset: " + rel
            return
        }
        loadedEntryUrl = u
    }

    function enableAndGrantCurrent() {
        if (!activePluginId) return
        errorText = ""
        var res = keplr.invokeWithStatus("plugins.enableWithPermissions", { pluginId: activePluginId })
        if (!res.ok) {
            errorText = res.error || "Failed to enable plugin."
        }
        keplr.refreshPlugins()
        keplr.refreshThemesAndLayouts()
        syncPluginState()
    }

    function handleBackAction() {
        if (pluginLoader.item && typeof pluginLoader.item.onBackRequested === "function") {
            if (pluginLoader.item.onBackRequested()) return true
        }
        closeWorkspace()
        return true
    }

    function buildPluginApi(pid) {
        return {
            pluginId: pid,
            getInfo: function() { return root.findPlugin(pid) },
            getConfig: function() {
                var res = keplr.invoke("plugins.getConfig", { pluginId: pid })
                return res || ({})
            },
            saveConfig: function(cfg) {
                keplr.invoke("plugins.updateConfig", { pluginId: pid, config: cfg })
                keplr.refreshPlugins()
            },
            mergeConfig: function(patch) {
                keplr.invoke("plugins.mergeConfig", { pluginId: pid, patch: patch })
                keplr.refreshPlugins()
            },
            httpRequest: function(opts, callback) {
                var rid = "req_" + (root._reqSeq++)
                var pending = Object.assign({}, root._pendingHttp)
                pending[rid] = callback
                root._pendingHttp = pending
                var res = keplr.pluginHttpRequest(
                    pid,
                    rid,
                    String(opts.method || "GET"),
                    String(opts.url || ""),
                    opts.headers || ({}),
                    opts.body !== undefined ? opts.body : null
                )
                if (!res.ok) {
                    var p2 = Object.assign({}, root._pendingHttp)
                    delete p2[rid]
                    root._pendingHttp = p2
                    if (callback) callback({ ok: false, status: 0, text: "", json: null, error: res.error || "Permission denied" })
                }
            },
            playMedia: function(opts) {
                keplr.invoke("playback.stopThemeAudio")
                var info = root.findPlugin(pid)
                var pname = (info && info.manifest) ? info.manifest.name : pid
                if (opts.sessionState !== undefined) {
                    var copy = Object.assign({}, root.sharedStates)
                    copy[pid] = opts.sessionState
                    root.sharedStates = copy
                }
                root.workspaceOpen = false
                keplr.playPluginMedia(
                    pid,
                    pname,
                    String(opts.url || ""),
                    String(opts.title || pname),
                    Number(opts.startAtSec ?? 0),
                    opts.queue || [],
                    Number(opts.queueIndex ?? 0)
                )
            },
            addExternalSubtitle: function(subUrl) {
                keplr.invoke("playback.addExternalSubtitle", { path: String(subUrl) })
            },
            playThemeAudio: function(url, headersStr, vol) {
                keplr.invoke("playback.playThemeAudio", {
                    pluginId: pid,
                    url: String(url || ""),
                    headers: String(headersStr || ""),
                    volume: Number(vol ?? 35)
                })
            },
            setThemeVolume: function(vol) {
                keplr.invoke("playback.setThemeVolume", { volume: Number(vol ?? 35) })
            },
            stopThemeAudio: function() {
                keplr.invoke("playback.stopThemeAudio")
            },
            getSharedState: function() {
                return root.sharedStates[pid] || null
            },
            setSharedState: function(val) {
                var copy = Object.assign({}, root.sharedStates)
                copy[pid] = val
                root.sharedStates = copy
            },
            showToast: function(msg) { keplr.showToast(String(msg)) },
            openWorkspace: function() { root.openPlugin(pid) },
            closeWorkspace: function() { root.closeWorkspace() },
            exitPlaybackToPlugin: function() { keplr.exitPluginMediaToWorkspace() }
        }
    }

    Connections {
        target: keplr
        function onPluginsChanged() {
            if (root.workspaceOpen) root.syncPluginState()
        }
        function onPluginHttpResponse(pluginId, requestId, response) {
            var cb = root._pendingHttp[requestId]
            if (!cb) return
            var pending = Object.assign({}, root._pendingHttp)
            delete pending[requestId]
            root._pendingHttp = pending
            cb(response)
        }
    }

    KeplrGlassPanel {
        anchors.fill: parent
        backdropSource: root.backdropSource
        glassEnabled: KeplrTheme.glassEnabled
        isLight: KeplrTheme.isLight
        baseColor: KeplrTheme.rawBgBase
        panelOpacity: KeplrTheme.glassEnabled ? Math.max(0.88, KeplrTheme.settingsEffectiveAlpha) : 0.98
        blurIntensity: KeplrTheme.blurIntensity
        cornerRadius: 0
        showBorder: false
        showTopHighlight: false
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.AllButtons
    }

    // Dynamic Plugin Loader when enabled & permitted
    Loader {
        id: pluginLoader
        objectName: "dynamicPluginLoader"
        anchors.fill: parent
        active: root.workspaceOpen && root.loadedEntryUrl !== ""
        source: active ? root.loadedEntryUrl : ""
        onLoaded: {
            if (item && root.activePluginId !== "") {
                if (item.hasOwnProperty("pluginApi")) {
                    item.pluginApi = root.buildPluginApi(root.activePluginId)
                }
                if (typeof item.onPluginActivated === "function") {
                    item.onPluginActivated()
                }
            }
        }
    }

    // Generic Plugin Not-Installed / Permission Consent Card
    Item {
        id: consentView
        objectName: "pluginConsentCard"
        anchors.fill: parent
        visible: root.workspaceOpen && root.loadedEntryUrl === ""

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - 40, 520)
            height: cCol.implicitHeight + 40
            radius: KeplrTheme.glassCornerRadius
            color: KeplrTheme.glassElevatedColor
            border.color: KeplrTheme.glassBorderColor
            border.width: 1

            ColumnLayout {
                id: cCol
                anchors.fill: parent
                anchors.margins: 20
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    KeplrIcon { name: "jellyfin"; size: 22; iconColor: KeplrTheme.accentPrimary }
                    Text {
                        Layout.fillWidth: true
                        text: root.activePluginInfo && root.activePluginInfo.manifest
                            ? root.activePluginInfo.manifest.name
                            : "Plugin Not Installed"
                        color: KeplrTheme.textPrimary
                        font.pixelSize: 16
                        font.bold: true
                    }
                    KeplrButton {
                        objectName: "pluginConsentCloseBtn"
                        text: "Close"
                        onClicked: root.closeWorkspace()
                    }
                }

                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    color: KeplrTheme.textSecondary
                    font.pixelSize: 13
                    text: root.activePluginInfo && root.activePluginInfo.manifest
                        ? root.activePluginInfo.manifest.description
                        : ("No plugin matching '" + root.activePluginId + "' is installed. Use Plugin Manager -> Install Plugin (.keplr-plugin / .zip) to add it.")
                }

                Text {
                    visible: root.activePluginInfo && root.activePluginInfo.manifest
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    color: KeplrTheme.textMuted
                    font.pixelSize: 12
                    text: root.activePluginInfo && root.activePluginInfo.manifest
                        ? ("Requested sandbox permissions: " + (root.activePluginInfo.manifest.permissions || []).join(", "))
                        : ""
                }

                Text {
                    visible: root.errorText !== "" || (root.activePluginInfo && root.activePluginInfo.lastError !== "")
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    color: "#EF4444"
                    font.pixelSize: 12
                    text: root.errorText || (root.activePluginInfo ? root.activePluginInfo.lastError : "")
                }

                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    KeplrButton {
                        objectName: "pluginEnableGrantBtn"
                        visible: root.activePluginInfo !== null
                        text: "Enable Plugin & Grant Permissions"
                        variant: "primary"
                        onClicked: root.enableAndGrantCurrent()
                    }
                }
            }
        }
    }
}
