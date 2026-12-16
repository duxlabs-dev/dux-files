pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Modules
import qs.DCommon.Widgets
import "../../DCommon/Common/WindowFit.js" as WindowFit
import "../../DCommon/Common/WindowLayout.js" as WindowLayout

FloatingWindow {
    id: settingsModal

    property int currentTabIndex: 0
    property bool isCompactMode: width < SettingsMetrics.compactBreakpoint
    property bool menuVisible: false
    readonly property bool compactSearch: isCompactMode && menuVisible && content.searching
    readonly property string chromeLayout: WindowLayout.effective(SettingsData.windowLayout, SettingsData.windowTitleBars)

    function show() {
        visible = true;
        if (!isCompactMode)
            sidebar.focusSearch();
    }

    function hide() {
        visible = false;
        sidebar.clearSearch();
    }

    function reveal(page, row) {
        currentTabIndex = page;
        sidebar.clearSearch();
        if (isCompactMode)
            menuVisible = false;
        content.revealRow(row);
    }

    onClosed: hide()

    WindowBlur {
        targetWindow: settingsModal
        blurEnabled: Theme.translucentWindows
        blurWidth: settingsModal.width
        blurHeight: settingsModal.height
    }

    title: I18n.tr("Files Settings", "settings window title")
    minimumSize: WindowFit.minimumSize(settingsModal, SettingsMetrics.windowMinWidth, SettingsMetrics.windowMinHeight)
    implicitWidth: WindowFit.width(settingsModal, SettingsMetrics.windowWidth)
    implicitHeight: WindowFit.height(settingsModal, SettingsMetrics.windowHeight)
    color: Theme.windowSurface
    surfaceFormat.opaque: false
    visible: false

    onIsCompactModeChanged: menuVisible = false

    FocusScope {
        anchors.fill: parent
        focus: true

        readonly property bool isFloatingWindowSurface: true
        readonly property color surfaceColor: settingsModal.color

        LayoutMirroring.enabled: I18n.isRtl
        LayoutMirroring.childrenInherit: true

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) {
                if (!sidebar.clearSearch() && !sidebar.clearHighlight())
                    settingsModal.hide();
                event.accepted = true;
                return;
            }
            if (contentScope.activeFocus || !sidebar.visible)
                return;
            switch (event.key) {
            case Qt.Key_Down:
            case Qt.Key_J:
                sidebar.moveHighlight(1);
                break;
            case Qt.Key_Up:
            case Qt.Key_K:
                sidebar.moveHighlight(-1);
                break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
                if (!sidebar.selectHighlighted())
                    return;
                break;
            default:
                return;
            }
            event.accepted = true;
        }

        Column {
            anchors.fill: parent
            topPadding: header.integrated ? handleLoader.height : header.height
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

                SettingsSidebar {
                    id: sidebar
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: settingsModal.compactSearch ? undefined : parent.bottom
                    height: settingsModal.compactSearch ? implicitHeight : undefined
                    width: settingsModal.isCompactMode ? parent.width : implicitWidth
                    visible: settingsModal.isCompactMode ? settingsModal.menuVisible : true
                    fieldOnly: settingsModal.compactSearch
                    currentIndex: settingsModal.currentTabIndex
                    matchCounts: content.matchCounts
                    onTabSelected: index => {
                        settingsModal.currentTabIndex = index;
                        sidebar.clearSearch();
                        if (settingsModal.isCompactMode)
                            settingsModal.menuVisible = false;
                    }
                    onSearchAccepted: content.pickFirst()
                }

                FocusScope {
                    id: contentScope

                    anchors.left: settingsModal.isCompactMode ? (settingsModal.menuVisible && !settingsModal.compactSearch ? sidebar.right : parent.left) : sidebar.right
                    anchors.right: parent.right
                    anchors.top: settingsModal.compactSearch ? sidebar.bottom : parent.top
                    anchors.bottom: parent.bottom

                    Rectangle {
                        anchors.fill: parent
                        color: SettingsMetrics.paneColor

                        Rectangle {
                            anchors.left: parent.left
                            width: Theme.layerOutlineWidth
                            height: parent.height
                            color: Theme.outlineMedium
                            visible: width > 0 && !settingsModal.isCompactMode
                        }
                    }

                    SettingsContent {
                        id: content

                        anchors.fill: parent
                        anchors.leftMargin: SettingsMetrics.panePadding
                        anchors.rightMargin: SettingsMetrics.panePadding
                        currentIndex: settingsModal.currentTabIndex
                        hostWindow: settingsModal
                        windowButtonsReserve: header.ownsPageHeader ? header.buttonsReserve : 0
                        windowDragControls: header.integrated && !header.compositorDecorated ? windowControls : null
                        searchQuery: sidebar.query
                        onResultPicked: (page, row) => settingsModal.reveal(page, row)
                    }
                }
            }
        }

        DWindowHeader {
            id: header

            readonly property bool integrated: !settingsModal.isCompactMode
            readonly property bool ownsPageHeader: integrated && !compositorDecorated && settingsModal.chromeLayout === "integrated"

            anchors.right: parent.right
            width: integrated ? buttonsReserve : parent.width
            height: integrated ? content.pageHeaderHeight : implicitHeight
            buttonsOnly: integrated
            visible: !integrated || ownsPageHeader
            controls: windowControls
            title: integrated ? "" : I18n.tr("Settings", "settings window header title")
            onCloseRequested: settingsModal.hide()

            DActionButton {
                visible: settingsModal.isCompactMode
                iconName: "menu"
                buttonSize: Theme.buttonHeightXXS
                Accessible.name: I18n.tr("Menu", "settings header button that shows the section list on narrow windows")
                onClicked: settingsModal.menuVisible = !settingsModal.menuVisible
            }
        }
    }

    DWindowDragArea {
        anchors.left: parent.left
        anchors.right: parent.right
        height: handleLoader.height
        controls: windowControls
    }

    FloatingWindowControls {
        id: windowControls
        targetWindow: settingsModal
    }

    // Declared after the resize edges so the grip wins over the top edge.
    Loader {
        id: handleLoader

        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        active: header.integrated && settingsModal.chromeLayout === "handle"
        height: active ? implicitHeight : 0
        sourceComponent: DWindowHandle {
            controls: windowControls
            onCloseRequested: settingsModal.hide()
        }
    }

    Toast {
        anchors.fill: parent
        z: 102
    }
}
