pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import "../DCommon/FileBrowser/PathCompletion.js" as PathCompletion

Item {
    id: topbar

    property bool splitView: false
    property bool backEnabled: false
    property bool forwardEnabled: false
    property bool upEnabled: false
    property bool compact: false
    property bool showJobs: false
    property string viewMode: "list"
    property bool previewOpen: false
    property bool previewExpandable: false
    property string sortKey: "name"
    property bool sortDescending: false
    property bool trashActive: false
    property bool recentActive: false
    property bool readOnly: false
    property string filterText: ""
    property string currentPath: ""
    property bool searchFocused: false
    property bool folderRemembered: false
    property bool folderHasSettings: false
    property bool showSidebarToggle: true
    property bool sidebarShown: false
    property bool showNewFolder: false
    property bool showSplit: true
    property bool showOverflow: true
    property bool allowColumns: true
    property bool showHiddenToggle: false
    property bool hiddenShown: false
    property bool showViewControls: true
    property bool flatNavigation: false
    property bool hostsPath: false
    property string placeTitle: ""
    property int selectionCount: 0
    property real selectionBytes: -1
    property bool selectionActions: true
    property bool showTabOverview: false
    property bool overviewOpen: false
    property int tabCount: 1
    property bool searchForced: false
    property bool pathEditing: false

    readonly property alias pathSlot: pathSlot
    readonly property real centerWidth: width - leftActions.width - rightActions.width - FilesMetrics.topbarSpacing * 2
    readonly property real uncollapsedCenterWidth: width - leftActions.width - rightActions.fixedWidth - FilesMetrics.topbarSpacing * 2
    readonly property real searchShareWidth: Math.max(FilesMetrics.searchMinWidth, Math.min(FilesMetrics.searchMaxWidth, centerWidth * FilesMetrics.searchShare))
    readonly property bool searchNarrow: hostsPath && uncollapsedCenterWidth < FilesMetrics.searchCollapseBelow
    readonly property bool searchTakesAll: !hostsPath || (searchNarrow && (searchFocused || searchForced || search.text !== ""))
    readonly property bool searchCollapsed: searchNarrow && !searchTakesAll
    readonly property bool selectionShown: hostsPath && selectionCount > 1
    readonly property string selectionText: {
        const items = I18n.tr("%1 selected", "count of selected items").arg(selectionCount);
        return selectionBytes < 0 ? items : `${items} · ${FileFormat.size(selectionBytes)}`;
    }

    readonly property bool virtualActive: trashActive || recentActive
    readonly property bool creationBlocked: virtualActive || readOnly
    readonly property color restingColor: hostsPath ? "transparent" : Theme.chipLayer
    readonly property var viewModes: allViewModes.filter(mode => allowColumns || mode.value !== "columns")
    readonly property var allViewModes: [
        {
            "value": "grid",
            "icon": "grid_view",
            "label": I18n.tr("Grid view", "view mode showing items as tiles")
        },
        {
            "value": "list",
            "icon": "view_list",
            "label": I18n.tr("List view", "view mode showing one row per item")
        },
        {
            "value": "columns",
            "icon": "view_column",
            "label": I18n.tr("Column view", "view mode showing folders side by side")
        }
    ]
    readonly property string previewLabel: I18n.tr("Preview", "view menu entry and shortcut showing or hiding the preview drawer")
    readonly property string previewExpandLabel: I18n.tr("Open the preview in a large view", "keyboard shortcut opening the preview overlay")
    readonly property string useForAllLabel: I18n.tr("Use these settings for all folders", "view menu entry making this folder's sort and view the defaults")
    readonly property string resetFolderLabel: I18n.tr("Reset this folder", "view menu entry dropping this folder's own sort and view")
    readonly property var currentViewMode: viewModes.find(mode => mode.value === viewMode) ?? viewModes[0]
    readonly property real minimumWidth: leftActions.width + (hostsPath ? rightActions.collapsedWidth : rightActions.fixedWidth) + FilesMetrics.topbarSpacing * 2 + FilesMetrics.pathMinWidth
    property bool resultsActive: false
    readonly property var resultSortKeys: [
        {
            "key": "",
            "icon": "sort",
            "label": I18n.tr("Relevance", "sort criterion for search results, best match first")
        },
        {
            "key": "name",
            "icon": "sort_by_alpha",
            "label": FileColumns.label("name")
        },
        {
            "key": "mtime",
            "icon": "history",
            "label": FileColumns.label("modified")
        },
        {
            "key": "size",
            "icon": "straighten",
            "label": FileColumns.label("size")
        },
        {
            "key": "location",
            "icon": "folder_open",
            "label": FileColumns.label("location")
        }
    ]
    readonly property var sortKeys: sortButton.defaultKeys
    readonly property var trashSortKeys: [
        {
            "key": "deleted",
            "icon": "delete",
            "label": FileColumns.label("deleted")
        },
        {
            "key": "name",
            "icon": "sort_by_alpha",
            "label": FileColumns.label("name")
        },
        {
            "key": "origin",
            "icon": "folder_open",
            "label": FileColumns.label("origin")
        },
        {
            "key": "size",
            "icon": "straighten",
            "label": FileColumns.label("size")
        }
    ]
    readonly property var recentSortKeys: [
        {
            "key": "used",
            "icon": "schedule",
            "label": FileColumns.label("used")
        },
        {
            "key": "name",
            "icon": "sort_by_alpha",
            "label": FileColumns.label("name")
        },
        {
            "key": "location",
            "icon": "folder_open",
            "label": FileColumns.label("location")
        },
        {
            "key": "mtime",
            "icon": "history",
            "label": FileColumns.label("modified")
        },
        {
            "key": "size",
            "icon": "straighten",
            "label": FileColumns.label("size")
        }
    ]
    readonly property var activeSortKeys: {
        switch (true) {
        case resultsActive:
            return resultSortKeys;
        case trashActive:
            return trashSortKeys;
        case recentActive:
            return recentSortKeys;
        default:
            return sortKeys;
        }
    }
    readonly property var recentSuggestions: searchFocused && search.text === "" ? FolderHistory.top(FileBrowserMetrics.suggestionRows, currentPath).map(match => PathCompletion.row(match, "visited")) : []

    signal sidebarToggled
    signal hiddenToggled
    signal backRequested
    signal forwardRequested
    signal upRequested
    signal splitToggled
    signal viewModeSelected(string mode)
    signal zoomRequested(int step)
    signal previewToggled
    signal previewExpandRequested
    signal sortKeySelected(string key)
    signal sortDirectionToggled
    signal useForAllFoldersRequested
    signal resetFolderRequested
    signal propertiesRequested
    signal newFolderRequested
    signal newDocumentRequested(var parentMenu, var row)
    signal columnsMenuRequested(var parentMenu, var row)
    signal newWindowRequested
    signal copyPathRequested
    signal reloadRequested
    signal terminalRequested
    signal settingsRequested
    signal closeWindowRequested
    signal shortcutsRequested
    signal filterChanged(string text)
    signal searchRequested(string query)
    signal searchCleared
    signal locationRequested(var location)
    signal resultsRequested
    signal selectionCleared
    signal selectionActionRequested(string action)
    signal overviewToggled
    signal overviewDropHovered

    function focusSearch() {
        searchForced = true;
        search.forceActiveFocus();
        search.selectAll();
    }

    function openFilter(text) {
        search.text = filterText + text;
        focusFilter();
    }

    function focusFilter() {
        searchForced = true;
        search.forceActiveFocus();
        search.cursorPosition = search.text.length;
    }

    function searchContains(x, y) {
        return search.contains(search.mapFromItem(topbar, x, y));
    }

    function pathContains(x, y) {
        return pathSlot.contains(pathSlot.mapFromItem(topbar, x, y));
    }

    function clearSearch() {
        search.text = "";
        searchCleared();
    }

    function openRecent(path) {
        DirectoryService.resolveLocation(path, currentPath, result => {
            if (result.error) {
                if (result.code === "ENOENT")
                    FolderHistory.forget(path);
                ToastService.info(FileFormat.operationError(result.code, result.error));
                return;
            }
            topbar.locationRequested(result.location);
        });
    }

    function cycleSortKey() {
        const keys = activeSortKeys;
        const index = keys.findIndex(entry => entry.key === sortKey);
        sortKeySelected(keys[(index + 1) % keys.length].key);
    }

    onRecentSuggestionsChanged: {
        if (recentSuggestions.length > 0)
            FolderHistory.verify(recentSuggestions.map(row => row.path));
    }

    onFilterTextChanged: {
        if (search.text !== filterText)
            search.text = filterText;
    }

    implicitHeight: FilesMetrics.topbarControlSize
    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true

    Row {
        id: leftActions

        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: FilesMetrics.topbarGroupSpacing

        FlatButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: topbar.showSidebarToggle
            iconName: topbar.sidebarShown ? "menu_open" : "menu"
            tooltipText: I18n.tr("Toggle sidebar", "tooltip on the button showing or hiding the sidebar")
            onClicked: topbar.sidebarToggled()
        }

        FlatButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: topbar.flatNavigation
            enabled: topbar.backEnabled
            iconName: I18n.isRtl ? "arrow_forward" : "arrow_back"
            tooltipText: I18n.tr("Back", "tooltip on the button going to the previous location")
            onClicked: topbar.backRequested()
        }

        FlatButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: topbar.flatNavigation
            enabled: topbar.forwardEnabled
            iconName: I18n.isRtl ? "arrow_back" : "arrow_forward"
            tooltipText: I18n.tr("Forward", "tooltip on the button going to the next location")
            onClicked: topbar.forwardRequested()
        }

        NavButtonPair {
            anchors.verticalCenter: parent.verticalCenter
            visible: !topbar.flatNavigation
            backEnabled: topbar.backEnabled
            forwardEnabled: topbar.forwardEnabled
            onBackRequested: topbar.backRequested()
            onForwardRequested: topbar.forwardRequested()
        }

        FlatButton {
            anchors.verticalCenter: parent.verticalCenter
            enabled: topbar.upEnabled
            iconName: "arrow_upward"
            backgroundColor: topbar.flatNavigation ? "transparent" : Theme.chipLayer
            tooltipText: I18n.tr("Go to the parent folder", "tooltip on the button going up to the parent folder")
            onClicked: topbar.upRequested()
        }

        FlatButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: topbar.showNewFolder
            enabled: topbar.currentPath !== "" && !topbar.creationBlocked
            iconName: FileActions.icon("newFolder")
            backgroundColor: topbar.restingColor
            tooltipText: I18n.tr("New folder", "file browser toolbar button creating a folder")
            onClicked: topbar.newFolderRequested()
        }
    }

    Item {
        id: rightActions

        readonly property real fixedWidth: rightLeading.width + rightTrailing.width + (rightLeading.width > 0 && rightTrailing.width > 0 ? FilesMetrics.topbarSpacing : 0)
        readonly property real collapsedWidth: fixedWidth + searchButton.width + (fixedWidth > 0 ? FilesMetrics.topbarSpacing : 0)

        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: Math.max(rightLeading.height, searchButton.height, rightTrailing.height)
        width: searchButton.visible ? collapsedWidth : fixedWidth

        Row {
            id: rightLeading

            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: FilesMetrics.topbarSpacing

            FlatButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: topbar.showHiddenToggle
                iconName: topbar.hiddenShown ? "visibility" : "visibility_off"
                iconColor: topbar.hiddenShown ? Theme.onSelectedContainer : Theme.surfaceText
                backgroundColor: topbar.hiddenShown ? Theme.selectedLayer : topbar.restingColor
                tooltipText: FileActions.label("showHidden")
                onClicked: topbar.hiddenToggled()
            }

            FlatButton {
                id: viewButton

                anchors.verticalCenter: parent.verticalCenter
                visible: topbar.showViewControls && !topbar.compact
                iconName: topbar.currentViewMode.icon
                backgroundColor: Theme.chipLayer
                tooltipText: I18n.tr("View", "keyboard shortcut group")
                onClicked: menu.toggle(viewButton, "view")
            }

            FlatButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: topbar.showViewControls && !topbar.compact
                iconName: "view_sidebar"
                iconColor: topbar.previewOpen ? Theme.onPrimary : Theme.surfaceText
                backgroundColor: topbar.previewOpen ? Theme.primary : Theme.chipLayer
                tooltipText: topbar.previewLabel
                onClicked: topbar.previewToggled()
            }

            FlatButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: topbar.showViewControls && !topbar.compact && topbar.previewExpandable
                iconName: "open_in_full"
                backgroundColor: Theme.chipLayer
                tooltipText: topbar.previewExpandLabel
                onClicked: topbar.previewExpandRequested()
            }

            FlatButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: topbar.showViewControls && !topbar.compact && topbar.showSplit
                iconName: "splitscreen_vertical_add"
                iconColor: topbar.splitView ? Theme.onPrimary : Theme.surfaceText
                backgroundColor: topbar.splitView ? Theme.primary : Theme.chipLayer
                tooltipText: I18n.tr("Split view", "tooltip on the button showing a second pane")
                onClicked: topbar.splitToggled()
            }

            FileSortButton {
                id: sortButton

                anchors.verticalCenter: parent.verticalCenter
                visible: topbar.showViewControls
                keys: topbar.activeSortKeys
                sortKey: topbar.sortKey
                descending: topbar.sortDescending
                showLabel: !topbar.compact
                onSortKeySelected: key => topbar.sortKeySelected(key)
                onDirectionToggled: topbar.sortDirectionToggled()
            }

            JobsButton {
                anchors.verticalCenter: parent.verticalCenter
                hosted: topbar.showJobs
                focusPolicy: Qt.TabFocus
                buttonSize: FilesMetrics.topbarControlSize
                iconSize: Theme.iconSizeMedium
                backgroundColor: Theme.chipLayer
            }
        }

        FlatButton {
            id: searchButton

            anchors.left: rightLeading.right
            anchors.leftMargin: rightLeading.width > 0 ? FilesMetrics.topbarSpacing : 0
            anchors.verticalCenter: parent.verticalCenter
            visible: topbar.searchCollapsed
            iconName: "search"
            tooltipText: I18n.tr("Search in Files", "placeholder in the search field")
            onClicked: topbar.focusSearch()
        }

        Row {
            id: rightTrailing

            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: FilesMetrics.topbarSpacing

            FlatButton {
                id: overviewButton

                anchors.verticalCenter: parent.verticalCenter
                readonly property color contentColor: overviewDrop.containsDrag ? Theme.onPrimaryContainer : topbar.overviewOpen ? Theme.onSelectedContainer : Theme.surfaceText

                visible: topbar.showTabOverview
                backgroundColor: overviewDrop.containsDrag ? Theme.primaryContainer : topbar.overviewOpen ? Theme.selectedLayer : "transparent"
                tooltipText: I18n.tr("Show all tabs", "tooltip on the button opening the tab overview")
                onClicked: topbar.overviewToggled()

                // On whole device pixels with coverage antialiasing: a feathered or off-grid outline smears at fractional scales.
                Shape {
                    id: tabCountBox

                    readonly property real dpr: Window.window?.devicePixelRatio ?? 1
                    readonly property real stroke: Math.max(1, Math.round(Theme.outlineWidthFocused * dpr)) / dpr
                    readonly property point scene: {
                        topbar.width;
                        topbar.height;
                        overviewButton.x;
                        return overviewButton.mapToItem(null, 0, 0);
                    }

                    function snap(value) {
                        return Math.round(value * dpr) / dpr;
                    }

                    x: snap(scene.x + (overviewButton.width - width) / 2) - scene.x
                    y: snap(scene.y + (overviewButton.height - height) / 2) - scene.y
                    width: snap(Math.max(height, tabCountText.implicitWidth + Theme.spacingXS))
                    height: snap(Theme.iconSizeMedium - Theme.spacingXS)
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        strokeWidth: tabCountBox.stroke
                        strokeColor: overviewButton.contentColor
                        fillColor: "transparent"

                        PathRectangle {
                            x: tabCountBox.stroke / 2
                            y: tabCountBox.stroke / 2
                            width: tabCountBox.width - tabCountBox.stroke
                            height: tabCountBox.height - tabCountBox.stroke
                            radius: Theme.cornerRadiusXS
                        }
                    }

                    StyledText {
                        id: tabCountText

                        x: parent.snap((parent.width - implicitWidth) / 2)
                        y: parent.snap((parent.height - implicitHeight) / 2)
                        text: String(Math.min(topbar.tabCount, FilesMetrics.tabCountCap))
                        color: overviewButton.contentColor
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Theme.fontWeightMedium
                    }
                }

                DropArea {
                    id: overviewDrop

                    anchors.fill: parent
                    enabled: !topbar.overviewOpen
                    onEntered: overviewSpring.restart()
                    onExited: overviewSpring.stop()
                }

                Timer {
                    id: overviewSpring

                    interval: FilesMetrics.tabHoverDelay
                    onTriggered: topbar.overviewDropHovered()
                }
            }

            FlatButton {
                id: overflowButton

                anchors.verticalCenter: parent.verticalCenter
                visible: topbar.showOverflow
                iconName: "more_vert"
                backgroundColor: topbar.restingColor
                tooltipText: I18n.tr("More actions", "tooltip on the overflow menu button")
                onClicked: menu.toggle(overflowButton, "more")
            }
        }

        DMenu {
            id: menu

            property Item anchor: overflowButton
            property string section: "more"

            readonly property bool viewOnly: section === "view"
            readonly property bool moreRows: section === "more"
            readonly property bool foldedView: moreRows && (topbar.compact || !topbar.showViewControls)
            readonly property bool modeRows: viewOnly || (foldedView && topbar.showViewControls)
            readonly property bool viewRows: viewOnly || foldedView
            readonly property bool folderRows: viewRows && topbar.folderRemembered

            x: anchor.parent.x + anchor.x + anchor.width - width
            y: anchor.parent.y + anchor.y + anchor.height + Theme.spacingXS

            function toggle(button, which) {
                if (visible && section === which) {
                    close();
                    return;
                }
                anchor = button;
                section = which;
                open();
            }

            function pick(action) {
                close();
                action();
            }

            Repeater {
                model: topbar.viewModes

                DMenuItem {
                    required property var modelData

                    visible: menu.modeRows
                    text: modelData.label
                    iconName: modelData.icon
                    checked: topbar.viewMode === modelData.value
                    onClicked: menu.pick(() => topbar.viewModeSelected(modelData.value))
                }
            }

            DMenuDivider {
                visible: menu.viewOnly
            }

            DMenuItem {
                visible: menu.viewRows
                text: I18n.tr("Zoom in", "menu entry making the file view bigger")
                iconName: "zoom_in"
                onClicked: topbar.zoomRequested(1)
            }

            DMenuItem {
                visible: menu.viewRows
                text: I18n.tr("Zoom out", "menu entry making the file view smaller")
                iconName: "zoom_out"
                onClicked: topbar.zoomRequested(-1)
            }

            DMenuDivider {
                visible: menu.viewOnly
            }

            DMenuItem {
                visible: menu.modeRows
                text: topbar.previewLabel
                iconName: "view_sidebar"
                checked: topbar.previewOpen
                onClicked: menu.pick(() => topbar.previewToggled())
            }

            DMenuItem {
                visible: menu.viewRows && topbar.previewExpandable
                text: topbar.previewExpandLabel
                iconName: "open_in_full"
                onClicked: menu.pick(() => topbar.previewExpandRequested())
            }

            DMenuItem {
                visible: menu.foldedView && topbar.showSplit
                text: I18n.tr("Split view", "tooltip on the button showing a second pane")
                iconName: "splitscreen_vertical_add"
                checked: topbar.splitView
                onClicked: menu.pick(() => topbar.splitToggled())
            }

            DMenuItem {
                id: columnsRow

                visible: menu.viewRows && topbar.allowColumns && topbar.viewMode === "list" && !topbar.virtualActive && !topbar.resultsActive
                text: I18n.tr("Columns", "view menu entry choosing which list columns are shown")
                iconName: "view_column"
                submenu: true
                onClicked: topbar.columnsMenuRequested(menu, columnsRow)
            }

            DMenuDivider {
                visible: menu.viewOnly && topbar.folderRemembered
            }

            DMenuItem {
                visible: menu.folderRows
                text: topbar.useForAllLabel
                iconName: "done_all"
                onClicked: menu.pick(() => topbar.useForAllFoldersRequested())
            }

            DMenuItem {
                visible: menu.folderRows
                enabled: topbar.folderHasSettings
                text: topbar.resetFolderLabel
                iconName: "restart_alt"
                onClicked: menu.pick(() => topbar.resetFolderRequested())
            }

            DMenuDivider {
                visible: menu.foldedView
            }

            DMenuItem {
                visible: menu.moreRows && !topbar.creationBlocked
                text: FileActions.label("newFolder")
                iconName: FileActions.icon("newFolder")
                onClicked: menu.pick(() => topbar.newFolderRequested())
            }

            DMenuItem {
                id: newDocumentRow

                visible: menu.moreRows && !topbar.creationBlocked
                text: FileActions.label("newDocument")
                iconName: FileActions.icon("newDocument")
                submenu: true
                onClicked: topbar.newDocumentRequested(menu, newDocumentRow)
            }

            DMenuDivider {
                visible: menu.moreRows && !topbar.creationBlocked
            }

            DMenuItem {
                visible: menu.moreRows
                text: FileActions.label("newWindow")
                iconName: FileActions.icon("newWindow")
                onClicked: menu.pick(() => topbar.newWindowRequested())
            }

            DMenuItem {
                visible: menu.moreRows && !topbar.creationBlocked
                text: FileActions.label("properties")
                iconName: FileActions.icon("properties")
                onClicked: menu.pick(() => topbar.propertiesRequested())
            }

            DMenuItem {
                visible: menu.moreRows
                enabled: !topbar.virtualActive
                text: FileActions.label("copyPath")
                iconName: FileActions.icon("copyPath")
                onClicked: menu.pick(() => topbar.copyPathRequested())
            }

            DMenuItem {
                visible: menu.moreRows
                text: FileActions.label("reload")
                iconName: FileActions.icon("reload")
                onClicked: menu.pick(() => topbar.reloadRequested())
            }

            DMenuItem {
                visible: menu.moreRows && SandboxService.available("terminal")
                enabled: !topbar.creationBlocked
                text: FileActions.label("openTerminal")
                iconName: FileActions.icon("openTerminal")
                onClicked: menu.pick(() => topbar.terminalRequested())
            }

            DMenuItem {
                visible: menu.moreRows
                text: FileActions.label("shortcuts")
                iconName: FileActions.icon("shortcuts")
                onClicked: menu.pick(() => topbar.shortcutsRequested())
            }

            DMenuItem {
                visible: menu.moreRows
                text: FileActions.label("settings")
                iconName: FileActions.icon("settings")
                onClicked: menu.pick(() => topbar.settingsRequested())
            }

            DMenuItem {
                visible: menu.moreRows
                text: FileActions.label("closeWindow")
                iconName: FileActions.icon("closeWindow")
                onClicked: menu.pick(() => topbar.closeWindowRequested())
            }
        }
    }

    DSearchField {
        id: search

        anchors.right: rightActions.left
        anchors.rightMargin: FilesMetrics.topbarSpacing
        anchors.verticalCenter: parent.verticalCenter
        visible: !topbar.searchCollapsed
        width: {
            if (topbar.searchTakesAll)
                return topbar.centerWidth;
            if (topbar.searchFocused || topbar.searchForced)
                return Math.min(topbar.centerWidth, Math.max(topbar.searchShareWidth, FileBrowserMetrics.suggestionMinWidth));
            if (topbar.pathEditing && topbar.hostsPath)
                return Math.min(topbar.searchShareWidth, Math.max(0, topbar.centerWidth - FileBrowserMetrics.suggestionMinWidth - FilesMetrics.topbarSpacing));
            return topbar.searchShareWidth;
        }
        fieldHeight: FilesMetrics.topbarControlSize
        leftIconSize: Theme.iconSizeMedium
        backgroundColor: Theme.surfaceContainerLowest
        bottomLeftRadius: radius * (1 - recentPopup.attachment)
        bottomRightRadius: bottomLeftRadius
        color: Theme.blend(Theme.foregroundColor(backgroundColor, !usePopupTransparency), recentPopup.containerColor, recentPopup.attachment)
        borderWidth: 0
        border.pixelAligned: false
        focusedBorderWidth: Math.max(Theme.outlineWidthFocused, Theme.focusRingWidth)
        placeholderText: I18n.tr("Search in Files", "placeholder in the search field")
        keyForwardTargets: [topbar]
        onFocusStateChanged: hasFocus => {
            topbar.searchFocused = hasFocus;
            if (!hasFocus)
                topbar.searchForced = false;
        }
        onTextChanged: {
            recentPopup.highlightIndex = -1;
            if (text !== topbar.filterText)
                topbar.filterChanged(text);
        }
        onAccepted: {
            const picked = recentPopup.highlightedRow();
            if (picked) {
                topbar.openRecent(picked.path);
                return;
            }
            if (text.trim() !== "")
                topbar.searchRequested(text.trim());
        }
    }

    Item {
        id: pathArea

        anchors.left: leftActions.right
        anchors.right: search.visible ? search.left : rightActions.left
        anchors.leftMargin: FilesMetrics.topbarSpacing
        anchors.rightMargin: FilesMetrics.topbarSpacing
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        visible: topbar.hostsPath && !topbar.searchTakesAll

        Item {
            id: pathSlot

            anchors.fill: parent
            visible: !topbar.selectionShown
        }

        StyledText {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Theme.spacingM
            anchors.verticalCenter: parent.verticalCenter
            visible: !topbar.selectionShown && topbar.placeTitle !== ""
            text: topbar.placeTitle
            color: Theme.surfaceText
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Theme.fontWeightMedium
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideMiddle
        }

        Item {
            anchors.fill: parent
            visible: topbar.selectionShown

            FlatButton {
                id: clearSelection

                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                iconName: "close"
                tooltipText: I18n.tr("Clear the selection", "tooltip on the button clearing the file selection")
                onClicked: topbar.selectionCleared()
            }

            StyledText {
                anchors.left: clearSelection.right
                anchors.right: selectionButtons.visible ? selectionButtons.left : parent.right
                anchors.leftMargin: Theme.spacingS
                anchors.rightMargin: Theme.spacingS
                anchors.verticalCenter: parent.verticalCenter
                text: topbar.selectionText
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Theme.fontWeightMedium
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
            }

            Row {
                id: selectionButtons

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: FilesMetrics.topbarSpacing
                visible: topbar.selectionActions

                Repeater {
                    model: ["copy", "cut", "trash"]

                    FlatButton {
                        required property string modelData

                        iconName: FileActions.icon(modelData)
                        iconColor: modelData === "trash" ? Theme.error : Theme.surfaceText
                        backgroundColor: Theme.chipLayer
                        tooltipText: FileActions.label(modelData)
                        onClicked: topbar.selectionActionRequested(modelData)
                    }
                }
            }
        }
    }

    Keys.onPressed: event => {
        switch (event.key) {
        case Qt.Key_Escape:
            topbar.clearSearch();
            break;
        case Qt.Key_Down:
            if (recentPopup.rows.length > 0) {
                recentPopup.move(1);
                break;
            }
            if (topbar.filterText === "")
                return;
            topbar.resultsRequested();
            break;
        case Qt.Key_Up:
            if (recentPopup.rows.length === 0)
                return;
            recentPopup.move(-1);
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    PathSuggestions {
        id: recentPopup

        anchorItem: search
        width: search.width
        rows: topbar.recentSuggestions
        visible: topbar.recentSuggestions.length > 0
        onChosen: row => topbar.openRecent(row.path)
    }
}
