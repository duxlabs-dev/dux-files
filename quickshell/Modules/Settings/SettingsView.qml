pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.DCommon.Settings as DSettings
import qs.DCommon.Widgets

FocusScope {
    id: root

    required property var hostWindow
    required property FloatingWindowControls windowControls
    required property string chromeLayout
    property real topInset: 0
    property bool inline: false
    property int currentTabIndex: 0
    property bool menuVisible: false
    readonly property bool isCompactMode: width < SettingsMetrics.compactBreakpoint
    readonly property bool isFloatingWindowSurface: true
    readonly property color surfaceColor: hostWindow.color

    signal closeRequested
    signal windowCloseRequested

    function focusStart() {
        if (isCompactMode) {
            forceActiveFocus();
            return;
        }
        sidebar.focusSearch();
    }

    function clearSearch() {
        sidebar.clearSearch();
    }

    function showPage(page) {
        currentTabIndex = page;
        if (!isCompactMode)
            return;
        menuVisible = false;
        contentScope.forceActiveFocus();
    }

    focus: true
    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true
    onIsCompactModeChanged: {
        menuVisible = false;
        if (!isCompactMode && !contentScope.activeFocus)
            sidebar.focusSearch();
    }
    onMenuVisibleChanged: {
        if (menuVisible)
            sidebar.focusSearch();
    }

    Keys.onEscapePressed: {
        if (!sidebar.clearSearch())
            closeRequested();
    }

    Column {
        anchors.fill: parent
        topPadding: header.integrated ? root.topInset : header.height
        spacing: 0

        Item {
            width: parent.width
            height: parent.height - parent.topPadding
            clip: true

            Rectangle {
                anchors.fill: sidebar
                color: SettingsMetrics.sidebarColor
                visible: sidebar.visible && color.a > 0
            }

            DSettings.SettingsSidebar {
                id: sidebar
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: root.isCompactMode ? parent.width : implicitWidth
                visible: root.isCompactMode ? root.menuVisible : true
                vimKeys: true
                groups: content.groups
                currentPage: root.currentTabIndex
                results: content.results
                onPageRequested: page => root.showPage(page)
                onResultRequested: (result, keyboard) => {
                    root.showPage(result.page);
                    content.showResult(result, keyboard);
                }
            }

            FocusScope {
                id: contentScope

                anchors.left: root.isCompactMode ? (root.menuVisible ? sidebar.right : parent.left) : sidebar.right
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom

                Rectangle {
                    anchors.fill: parent
                    color: SettingsMetrics.paneColor

                    Rectangle {
                        anchors.left: parent.left
                        width: Theme.layerOutlineWidth
                        height: parent.height
                        color: Theme.outlineMedium
                        visible: width > 0 && !root.isCompactMode
                    }
                }

                SettingsContent {
                    id: content

                    anchors.fill: parent
                    anchors.leftMargin: SettingsMetrics.panePadding
                    anchors.rightMargin: SettingsMetrics.panePadding
                    currentIndex: root.currentTabIndex
                    hostWindow: root.hostWindow
                    showBack: root.inline
                    windowButtonsReserve: header.ownsPageHeader ? header.buttonsReserve : 0
                    windowDragControls: header.integrated && !header.compositorDecorated ? root.windowControls : null
                    searchQuery: sidebar.query
                    onBackRequested: root.closeRequested()
                }
            }
        }
    }

    DWindowHeader {
        id: header

        readonly property bool integrated: !root.isCompactMode
        readonly property bool ownsPageHeader: integrated && !compositorDecorated && root.chromeLayout === "integrated"

        anchors.right: parent.right
        width: integrated ? buttonsReserve : parent.width
        height: integrated ? content.pageHeaderHeight : implicitHeight
        buttonsOnly: integrated
        visible: !integrated || ownsPageHeader
        controls: root.windowControls
        title: integrated ? "" : I18n.tr("Settings", "settings window header title")
        onCloseRequested: root.windowCloseRequested()

        DActionButton {
            visible: root.isCompactMode
            iconName: "menu"
            buttonSize: Theme.buttonHeightXXS
            Accessible.name: I18n.tr("Menu", "settings header button that shows the section list on narrow windows")
            onClicked: root.menuVisible = !root.menuVisible
        }
    }

    DWindowDragArea {
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.topInset
        controls: root.windowControls
    }
}
