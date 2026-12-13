import QtQuick
import KeplrUI

Item {
    id: root
    objectName: "pluginOverlayHost"

    property var workspaceHost: null
    readonly property string pluginId: keplr.activeMediaPluginId
    readonly property var pluginInfo: (workspaceHost && pluginId !== "") ? workspaceHost.findPlugin(pluginId) : null
    readonly property string overlayUrl: {
        if (!pluginInfo || !pluginInfo.enabled || pluginInfo.lastError) return ""
        var rel = String((pluginInfo.manifest && pluginInfo.manifest.overlayQml) ? pluginInfo.manifest.overlayQml : "")
        if (rel === "") return ""
        return keplr.pluginAssetUrl(pluginInfo.path, rel)
    }

    visible: pluginId !== "" && overlayUrl !== "" && Boolean(keplr.playback.hasMedia)

    Loader {
        id: overlayLoader
        objectName: "dynamicOverlayLoader"
        anchors.fill: parent
        active: root.visible
        source: active ? root.overlayUrl : ""
        onLoaded: {
            if (item && root.workspaceHost && root.pluginId !== "") {
                if (item.hasOwnProperty("pluginApi")) {
                    item.pluginApi = root.workspaceHost.buildPluginApi(root.pluginId)
                }
            }
        }
    }
}
