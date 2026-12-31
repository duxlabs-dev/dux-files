pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Common as DC
import qs.DCommon.Widgets

Item {
    id: host

    required property var mainWindow
    property Item focusItem: null
    property bool overlayOpen: false
    property bool overlayLoaded: false
    property bool focusPending: false
    property real contentMinWidth: FilesMetrics.windowMinWidth
    property real dockedTop: 0

    readonly property bool compact: width < FilesMetrics.sidebarOverlayBreakpoint
    readonly property bool docked: !compact
    readonly property bool dockedOpen: docked && !SettingsData.sidebarCollapsed
    readonly property bool focused: ItemTree.isInside(focusItem, dockedSidebar) || (overlaySidebarLoader.item !== null && ItemTree.isInside(focusItem, overlaySidebarLoader.item))
    readonly property alias dockedWidth: sidebarSlot.width
    readonly property alias dockedFullWidth: sidebarSlot.expandedWidth
    readonly property alias sliding: slideAnimation.running

    onOverlayOpenChanged: {
        if (overlayOpen)
            overlayLoaded = true;
    }

    onCompactChanged: {
        if (!compact)
            overlayOpen = false;
    }

    function toggle() {
        if (compact) {
            overlayOpen = !overlayOpen;
            return;
        }
        SettingsData.sidebarCollapsed = !SettingsData.sidebarCollapsed;
    }

    function takeFocus() {
        if (compact)
            overlayOpen = true;
        else
            SettingsData.sidebarCollapsed = false;
        const sidebar = compact ? overlaySidebarLoader.item : dockedSidebar;
        const shown = compact ? (overlaySidebarLoader.item?.visible ?? false) : dockedSidebar.visible;
        if (!sidebar || !shown) {
            focusPending = true;
            return;
        }
        sidebar.focusCurrent();
    }

    function focusIfPending(sidebar) {
        if (!focusPending)
            return;
        focusPending = false;
        sidebar.focusCurrent();
    }

    function leave() {
        overlayOpen = false;
        mainWindow.activePane.focusBody();
    }

    function dockedScrollerAt(item, x, y) {
        if (!dockedOpen)
            return null;
        const point = sidebarSlot.mapFromItem(item, x, y);
        const inside = point.x >= 0 && point.x <= sidebarSlot.width && point.y >= 0;
        return inside ? dockedSidebar : null;
    }

    component WindowSidebar: Sidebar {
        id: sidebar

        anchors.margins: FilesMetrics.sidebarPadding
        anchors.topMargin: 0
        currentPath: host.mainWindow.currentPath
        onVisibleChanged: {
            if (visible)
                host.focusIfPending(sidebar);
        }
        onNavigateRequested: path => {
            host.mainWindow.openPath(path, false);
            host.leave();
        }
        onTabRequested: path => host.mainWindow.tabManager.newTab(path, true)
        onUnlockRequested: device => host.mainWindow.dialogs.askUnlock(device)
        onConnectRequested: host.mainWindow.dialogs.askServer()
        onMountMenuRequested: (mount, pointX, pointY) => host.mainWindow.menus.presentMountMenu(mount, sidebar, pointX, pointY)
        onBookmarkMenuRequested: (path, pointX, pointY) => host.mainWindow.menus.presentPlaceMenu("bookmark", path, sidebar, pointX, pointY)
        onTrashMenuRequested: (pointX, pointY) => host.mainWindow.menus.presentPlaceMenu("trash", TrashService.filesPath, sidebar, pointX, pointY)
        onRecentMenuRequested: (pointX, pointY) => host.mainWindow.menus.presentPlaceMenu("recent", RecentService.path, sidebar, pointX, pointY)
        onBookmarkRenameRequested: path => host.mainWindow.dialogs.renameBookmark(path)
        onShareRenameRequested: mount => host.mainWindow.dialogs.renameShare(mount)
        onLeaveRequested: host.leave()
        onDropRequested: (path, drop) => {
            if (DragService.extractArkDrop(drop, path))
                return;
            host.mainWindow.drag.applyDrop(DragService.pathsFrom(drop), path, DragService.overrideFor(drop.proposedAction));
        }
    }

    Item {
        id: sidebarSlot

        readonly property real maximumWidth: Math.max(FilesMetrics.sidebarMinWidth, host.width - host.contentMinWidth)
        readonly property real expandedWidth: sidebarSplitter.sidebarWidth

        anchors.top: parent.top
        anchors.topMargin: host.dockedTop
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        property real openness: host.dockedOpen ? 1 : 0

        width: expandedWidth * openness
        clip: true

        Behavior on openness {
            enabled: Theme.animationsEnabled
            NumberAnimation {
                id: slideAnimation

                duration: Theme.expressiveDurations.expressiveSlowEffects
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.expressiveCurves.expressiveSlowEffects
            }
        }

        WindowSidebar {
            id: dockedSidebar

            anchors.top: parent.top
            anchors.bottom: dockedJobs.top
            anchors.left: parent.left
            anchors.bottomMargin: dockedJobs.visible ? FilesMetrics.sidebarSectionSpacing : 0
            width: Math.max(0, parent.expandedWidth - FilesMetrics.sidebarPadding * 2)
            visible: parent.width > 0
        }

        SidebarJobs {
            id: dockedJobs

            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.margins: FilesMetrics.sidebarPadding
            width: dockedSidebar.width
            maximumHeight: parent.height * FilesMetrics.sidebarJobsShare
        }
    }

    DSidebarSplitter {
        id: sidebarSplitter

        anchors.top: sidebarSlot.top
        anchors.bottom: sidebarSlot.bottom
        anchors.left: sidebarSlot.right
        anchors.leftMargin: -width / 2
        visible: host.dockedOpen && !slideAnimation.running
        cacheKey: "files"
        defaultWidth: FilesMetrics.sidebarWidth
        minimumWidth: FilesMetrics.sidebarMinWidth
        maximumWidth: sidebarSlot.maximumWidth
    }

    Rectangle {
        anchors.fill: parent
        visible: opacity > 0
        opacity: host.overlayOpen ? 1 : 0
        color: Theme.withAlpha(Theme.scrimColor, Theme.scrimAlpha)

        Behavior on opacity {
            enabled: Theme.animationsEnabled
            NumberAnimation {
                duration: Theme.expressiveDurations.expressiveFastEffects
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.expressiveCurves.expressiveFastEffects
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: host.overlayOpen = false
        }
    }

    Rectangle {
        id: sidebarOverlay

        readonly property real inset: FilesMetrics.sidebarPadding
        property real openness: host.overlayOpen ? 1 : 0

        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.margins: inset
        width: Math.max(FilesMetrics.sidebarMinWidth, Math.min(host.width - FilesMetrics.contentMarginH * 2, sidebarSplitter.preferredWidth))
        visible: openness > 0
        // animate openness, not x, so resizing the docked sidebar never slides the closed drawer in
        x: inset - (width + inset * 2) * (1 - openness)
        // the compositor blur cannot reach the listing under the drawer
        color: Theme.blendAlpha(Theme.surfaceContainerLow, Math.max(Theme.floatingWindowForegroundAlpha, Theme.drawerMinAlpha))
        radius: Theme.windowRadius

        DC.ElevationShadow {
            anchors.fill: parent
            z: -1
            level: Theme.elevationLevel1
            targetRadius: Theme.windowRadius
            targetColor: sidebarOverlay.color
            shadowEnabled: Theme.elevationEnabled
        }

        Behavior on openness {
            enabled: Theme.animationsEnabled
            NumberAnimation {
                duration: Theme.expressiveDurations.expressiveDefaultSpatial
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.expressiveCurves.expressiveDefaultSpatial
            }
        }

        FlatButton {
            id: overlayToggle

            anchors.top: parent.top
            anchors.left: parent.left
            anchors.margins: FilesMetrics.sidebarPadding
            iconName: "menu_open"
            tooltipText: I18n.tr("Toggle sidebar", "tooltip on the button showing or hiding the sidebar")
            onClicked: host.overlayOpen = false
        }

        Loader {
            id: overlaySidebarLoader

            anchors.fill: parent
            anchors.margins: FilesMetrics.sidebarPadding
            anchors.topMargin: overlayToggle.y + overlayToggle.height + FilesMetrics.sidebarPadding
            active: host.overlayLoaded
            onLoaded: {
                if (!item.visible)
                    return;
                DevicesService.refreshUsage(false);
                host.focusIfPending(item);
            }
            sourceComponent: WindowSidebar {}
        }
    }
}
