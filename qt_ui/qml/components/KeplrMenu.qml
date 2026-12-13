import QtQuick
import QtQuick.Controls
import QtQuick.Templates as T
import KeplrUI

T.Menu {
    id: control
    // Keep menus & submenus inside the existing window scene graph so fullscreen DWM/HDR never flickers on right-click
    popupType: Popup.Item
    implicitWidth: Math.max(implicitBackgroundWidth + leftInset + rightInset,
                            Math.max(244, contentWidth + leftPadding + rightPadding))
    implicitHeight: Math.max(implicitBackgroundHeight + topInset + bottomInset,
                             contentHeight + topPadding + bottomPadding)
    margins: 0
    overlap: 2
    topPadding: 6
    bottomPadding: 6
    leftPadding: 4
    rightPadding: 4
    transformOrigin: Popup.TopLeft

    enter: Transition {
        ParallelAnimation {
            NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint }
            NumberAnimation { property: "scale"; from: 0.985; to: 1.0; duration: KeplrTheme.animFastDuration; easing.type: Easing.OutQuint }
        }
    }
    exit: Transition {
        NumberAnimation { property: "opacity"; to: 0.0; duration: KeplrTheme.animFastDuration; easing.type: Easing.InOutCubic }
    }

    onAboutToShow: {
        menuList.contentY = 0
        menuList.positionViewAtBeginning()
    }
    onOpened: {
        menuList.contentY = 0
        menuList.positionViewAtBeginning()
    }

    // Popup anchored cleanly beneath trigger item, clamped inside window bounds
    function popupAlignedTo(anchorItem, rightAlign) {
        if (!anchorItem) {
            control.popup()
            return
        }
        var target = control.parent ? control.parent : anchorItem
        var pt = anchorItem.mapToItem(target, rightAlign ? (anchorItem.width - control.implicitWidth) : 0, anchorItem.height + 4)
        var maxX = Math.max(8, target.width - control.implicitWidth - 8)
        var maxY = Math.max(8, target.height - Math.min(control.implicitHeight, 520) - 8)
        var clampedX = Math.max(8, Math.min(maxX, pt.x))
        var clampedY = Math.max(8, Math.min(maxY, pt.y))
        control.popup(target, clampedX, clampedY)
    }

    delegate: KeplrMenuItem {}

    contentItem: ListView {
        id: menuList
        implicitHeight: contentHeight
        model: control.contentModel
        interactive: Window.window ? (contentHeight > Window.window.height - control.topPadding - control.bottomPadding - 16) : false
        clip: interactive
        boundsBehavior: Flickable.StopAtBounds
        highlightMoveDuration: 0
        currentIndex: control.currentIndex
        ScrollIndicator.vertical: ScrollIndicator {}
    }

    background: Rectangle {
        implicitWidth: 244
        implicitHeight: 40
        radius: KeplrTheme.glassCornerRadius
        color: KeplrTheme.glassElevatedColor
        border.color: KeplrTheme.glassBorderColor
        border.width: 1
    }
}
