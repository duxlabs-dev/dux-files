pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Common as DC
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import "../DCommon/Common/WindowFit.js" as WindowFit
import "../DCommon/Common/WindowLayout.js" as WindowLayout

FloatingWindow {
    id: window

    property var request: null

    readonly property string requestId: request?.id ?? ""
    readonly property string method: request?.method ?? "open"
    readonly property bool saving: method === "save"
    readonly property bool savingFiles: method === "saveFiles"
    readonly property bool folderMode: savingFiles || (method === "open" && request?.directory === true)
    readonly property bool multiple: method === "open" && request?.multiple === true
    readonly property var filters: request?.filters ?? []
    readonly property var choices: request?.choices ?? []
    readonly property var incomingFiles: request?.files ?? []
    readonly property var filterGlobs: filterIndex >= 0 && filterIndex < filters.length ? (filters[filterIndex].globs ?? []) : []
    readonly property string opScope: "chooser" + requestId
    readonly property string typedTarget: {
        const typed = nameField.displayText.trim();
        if (typed.startsWith("/") || typed.startsWith("~"))
            return FilePaths.normalize(typed);
        return typed === "" || pane.path === "" ? "" : FilePaths.join(pane.path, typed);
    }
    readonly property bool canAccept: {
        if (pane.virtualActive)
            return false;
        switch (method) {
        case "save":
            return typedTarget !== "" && FileFormat.validName(FilePaths.baseName(typedTarget));
        case "saveFiles":
            return pane.path !== "";
        default:
            {
                if (folderMode)
                    return pane.path !== "";
                const files = pane.selectedEntries.filter(entry => !entry.isDir).length;
                return multiple ? files > 0 : files === 1;
            }
        }
    }
    readonly property string acceptText: {
        if ((request?.acceptLabel ?? "") !== "")
            return request.acceptLabel;
        switch (method) {
        case "save":
            return I18n.tr("Save", "file browser save button");
        case "saveFiles":
            return I18n.tr("Save here", "file chooser accept button when several files go into the chosen folder");
        default:
            return folderMode ? I18n.tr("Use this folder", "file browser folder selection confirm button") : I18n.tr("Open", "file browser open button");
        }
    }
    readonly property string defaultTitle: {
        switch (method) {
        case "save":
            return I18n.tr("Save file", "file chooser default title when saving one file");
        case "saveFiles":
            return I18n.tr("Save files", "file chooser default title when saving several files into a folder");
        default:
            if (folderMode)
                return I18n.tr("Select folder", "file chooser default title when picking a folder");
            return multiple ? I18n.tr("Open files", "file chooser default title when picking several files") : I18n.tr("Open file", "file chooser default title when picking one file");
        }
    }

    property int filterIndex: -1
    property var choiceValues: ({})
    property bool showHidden: SettingsData.showHidden
    property string sortKey: SettingsData.defaultSort
    property bool sortDescending: SettingsData.defaultSortDescending
    property string viewMode: SettingsData.defaultView
    property bool previewOpen: true
    property bool sidebarShown: true
    property string errorText: ""
    property string overwriteTarget: ""
    property var pendingTargets: []
    property bool settled: false
    property bool restoring: false
    property bool motionReady: false

    readonly property string chromeLayout: WindowLayout.effective(SettingsData.windowLayout, SettingsData.windowTitleBars)
    readonly property bool compact: width < FilesMetrics.sidebarOverlayBreakpoint
    readonly property bool sidebarDocked: sidebarShown && !compact
    readonly property bool textEditing: surface.focusItem instanceof TextInput || surface.focusItem instanceof TextEdit
    readonly property bool dialogOpen: overwriteDialog.visible || connectDialog.visible || unlockDialog.visible || conflictDialog.visible || errorDialog.visible || credentialDialog.visible || paneActions.trashDialogOpen

    appId: "dev.duxlabs.files.chooser"
    title: (request?.title ?? "") !== "" ? request.title : defaultTitle
    implicitWidth: WindowFit.width(window, FileBrowserMetrics.pickerWidth)
    implicitHeight: WindowFit.height(window, FileBrowserMetrics.pickerHeight)
    minimumSize: WindowFit.minimumSize(window, FileBrowserMetrics.pickerMinWidth, FileBrowserMetrics.pickerMinHeight)
    color: Theme.windowSurface
    surfaceFormat.opaque: false
    visible: request !== null

    onClosed: cancel()
    // The saved layout is in place before the window maps, so only later changes animate.
    onBackingWindowVisibleChanged: {
        if (backingWindowVisible)
            Qt.callLater(() => motionReady = true);
    }

    WindowBlur {
        targetWindow: window
        blurEnabled: Theme.translucentWindows
        blurWidth: window.width
        blurHeight: window.height
    }
    Component.onCompleted: start()
    Component.onDestruction: FileOpsService.forget(opScope)

    function start() {
        if (!request)
            return;
        const saved = FileBrowserSettings.load("chooser");
        restoring = true;
        viewMode = saved.viewMode || SettingsData.defaultView;
        sortKey = saved.sortKey;
        sortDescending = saved.sortDesc;
        showHidden = saved.showHidden ?? SettingsData.showHidden;
        sidebarShown = saved.showSidebar;
        previewOpen = saved.showPreview;
        restoring = false;
        filterIndex = request.currentFilter >= 0 ? request.currentFilter : (filters.length > 0 ? 0 : -1);
        const values = ({});
        for (const choice of choices)
            values[choice.id] = choice.initial ?? "";
        choiceValues = values;
        nameField.text = request.currentName ?? "";
        openStart(saved.lastPath);
        focusStart();
    }

    function openStart(lastPath) {
        const fallback = lastPath || Paths.strip(Paths.home);
        const file = request.currentFile ?? "";
        const folder = request.currentFolder ?? "";
        if (file !== "") {
            DirectoryService.stat(file, result => {
                if (result.error || result.entry?.isDir) {
                    pane.navigate(folder || fallback);
                    return;
                }
                pane.reveal([file]);
            });
            return;
        }
        pane.navigate(folder || fallback);
    }

    function focusStart() {
        if (!saving) {
            pane.focusBody();
            return;
        }
        nameField.forceActiveFocus();
        selectStem();
    }

    function selectStem() {
        nameField.select(0, FileFormat.stemLength(nameField.text, false));
    }

    function persist(patch) {
        if (restoring)
            return;
        FileBrowserSettings.save("chooser", patch);
    }

    function setSort(key) {
        const descending = key === sortKey ? !sortDescending : false;
        sortKey = key;
        sortDescending = descending;
        persist({
            "sortKey": key,
            "sortDesc": descending
        });
    }

    function sortBy(key) {
        if (pane.resultsActive || pane.virtualActive) {
            pane.sortBy(key);
            return;
        }
        sortKey = key;
        persist({
            "sortKey": key
        });
    }

    function setDirection(descending) {
        if (descending === pane.effectiveSortDescending)
            return;
        if (pane.resultsActive || pane.virtualActive) {
            pane.flipSort();
            return;
        }
        sortDescending = descending;
        persist({
            "sortDesc": descending
        });
    }

    function setViewMode(mode) {
        viewMode = mode;
        persist({
            "viewMode": mode
        });
    }

    function setShowHidden(show) {
        showHidden = show;
        persist({
            "showHidden": show
        });
    }

    function setSidebarShown(show) {
        sidebarShown = show;
        persist({
            "showSidebar": show
        });
    }

    function setPreviewOpen(open) {
        previewOpen = open;
        persist({
            "showPreview": open
        });
    }

    function respond(answer) {
        if (settled)
            return;
        settled = true;
        ChooserService.answer(requestId, answer);
        if (pane.path !== "")
            persist({
                "lastPath": pane.path
            });
    }

    function cancel() {
        respond({
            "response": 1
        });
    }

    function finish(paths) {
        respond({
            "response": 0,
            "paths": paths,
            "choices": choices.map(choice => ({
                        "id": choice.id,
                        "value": choiceValues[choice.id] ?? choice.initial ?? ""
                    })),
            "currentFilter": filterIndex
        });
    }

    function activate(entry) {
        errorText = "";
        if (entry.isDir) {
            pane.navigate(entry.path);
            return;
        }
        switch (method) {
        case "open":
            if (!folderMode)
                finish([entry.path]);
            return;
        case "save":
            nameField.text = entry.name;
            acceptCurrent();
            return;
        }
    }

    function openEntries(entries) {
        if (entries.length === 1 && entries[0].isDir) {
            pane.navigate(entries[0].path);
            return;
        }
        if (saving) {
            const file = entries.find(entry => !entry.isDir);
            if (file)
                nameField.text = file.name;
            acceptCurrent();
            return;
        }
        acceptCurrent();
    }

    function acceptCurrent() {
        nameField.commitInputMethod();
        if (!canAccept)
            return;
        errorText = "";
        const selected = pane.selectedEntries;
        switch (method) {
        case "save":
            checkSave(typedTarget);
            return;
        case "saveFiles":
            {
                const dirs = selected.filter(entry => entry.isDir);
                checkSaveFiles(dirs.length === 1 ? dirs[0].path : pane.path);
                return;
            }
        default:
            if (folderMode) {
                const dirs = selected.filter(entry => entry.isDir);
                finish([dirs.length === 1 ? dirs[0].path : pane.path]);
                return;
            }
            {
                const files = selected.filter(entry => !entry.isDir).map(entry => entry.path);
                if (files.length === 0)
                    return;
                finish(multiple ? files : [files[0]]);
            }
        }
    }

    function checkSave(target) {
        DirectoryService.stat(target, result => {
            if (result.error) {
                if (result.code === "ENOENT") {
                    window.finish([target]);
                    return;
                }
                window.errorText = FileFormat.operationError(result.code, result.error);
                return;
            }
            if (result.entry?.isDir) {
                nameField.text = "";
                pane.navigate(target);
                return;
            }
            window.overwriteTarget = target;
            overwriteDialog.open();
        });
    }

    function checkSaveFiles(folder) {
        const targets = incomingFiles.map(name => FilePaths.join(folder, name));
        if (targets.length === 0) {
            finish([]);
            return;
        }
        DirectoryService.statAll(targets, entries => {
            if (entries.length === 0) {
                window.finish(targets);
                return;
            }
            window.pendingTargets = targets;
            window.overwriteTarget = entries.map(entry => FilePaths.baseName(entry.path)).join(", ");
            overwriteDialog.open();
        });
    }

    function confirmOverwrite() {
        if (savingFiles) {
            const targets = pendingTargets;
            pendingTargets = [];
            overwriteTarget = "";
            finish(targets);
            return;
        }
        const target = overwriteTarget;
        overwriteTarget = "";
        finish([target]);
    }

    function clearSearch() {
        topbar.clearSearch();
    }

    function focusSearch() {
        topbar.focusSearch();
    }

    function escapeBack() {
        if (!pane.resultsActive && pane.nameFilter === "")
            return false;
        clearSearch();
        return true;
    }

    function editorContains(position) {
        const local = topbar.mapFromItem(surface, position.x, position.y);
        return (topbar.searchFocused || pane.editingPath) && topbar.barContains(local.x, local.y);
    }

    function dismissEditors(position) {
        const inPane = pane.mapFromItem(surface, position.x, position.y);
        pane.dismissPathEditor(inPane.x, inPane.y);
        if (!topbar.searchFocused)
            return;
        const inTopbar = topbar.mapFromItem(surface, position.x, position.y);
        if (!topbar.barContains(inTopbar.x, inTopbar.y))
            pane.focusBody();
    }

    function setChoice(id, value) {
        choiceValues = Object.assign({}, choiceValues, {
            [id]: value
        });
    }

    component FooterDropdown: DDropdown {
        triggerHeight: FilesMetrics.topbarControlSize
        triggerRadius: Theme.fullRadius(width, triggerHeight)
        normalBorderColor: "transparent"
    }

    FocusScope {
        id: surface

        readonly property bool isFloatingWindowSurface: true
        readonly property color surfaceColor: window.color
        readonly property Item focusItem: Window.activeFocusItem

        anchors.fill: parent
        focus: true
        LayoutMirroring.enabled: I18n.isRtl
        LayoutMirroring.childrenInherit: true

        FocusFallback {
            onTriggered: pane.focusBody()
        }

        Keys.onPressed: event => {
            if (chooserPreview.open)
                return;
            switch (event.key) {
            case Qt.Key_Escape:
                if (!window.escapeBack())
                    window.cancel();
                break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
                if (window.textEditing || !window.folderMode)
                    return;
                window.acceptCurrent();
                break;
            default:
                if (window.textEditing || ItemTree.isInside(surface.focusItem, pane))
                    return;
                pane.handleStrayKey(event);
                return;
            }
            event.accepted = true;
        }

        DWindowHeader {
            id: header

            anchors.top: parent.top
            anchors.topMargin: handleLoader.height
            anchors.left: parent.left
            anchors.right: parent.right
            height: visible ? implicitHeight : 0
            visible: window.chromeLayout === "integrated"
            bottomPadding: FilesMetrics.cardPadding
            controls: windowControls
            title: window.title
            onCloseRequested: window.cancel()
        }

        FilesTopbar {
            id: topbar

            anchors.top: header.bottom
            anchors.topMargin: header.height > 0 || handleLoader.active ? 0 : FilesMetrics.cardPadding
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: FilesMetrics.topbarInset
            anchors.rightMargin: FilesMetrics.topbarInset
            showSidebarToggle: !window.compact
            sidebarShown: window.sidebarDocked
            showNewFolder: true
            showOverflow: false
            allowColumns: false
            showPreview: true
            previewOpen: window.previewOpen
            previewAvailable: previewDrawer.fits
            hiddenShown: window.showHidden
            pathEditing: pane.editingPath
            placeTitle: pane.placeTitle
            itemTotal: pane.itemTotal
            hiddenTotal: pane.hiddenTotal
            backEnabled: pane.canGoBack
            forwardEnabled: pane.canGoForward
            upEnabled: pane.canGoUp
            sortKey: pane.effectiveSortKey
            sortDescending: pane.effectiveSortDescending
            resultsActive: pane.resultsActive
            viewMode: window.viewMode
            zoomLevel: pane.zoomLevel
            trashActive: pane.trashActive
            recentActive: pane.recentActive
            readOnly: pane.archiveActive
            filterText: pane.nameFilter
            currentPath: pane.path
            searchRoot: pane.searchRoot
            searchOptions: pane.searchOptions
            onFilterChanged: text => pane.nameFilter = text
            onSearchRequested: query => pane.startSearch(query, null)
            onSearchCleared: {
                pane.closeSearch();
                pane.focusBody();
            }
            onLocationRequested: location => {
                if (location.kind === "folder")
                    pane.navigate(location.path);
                else
                    pane.openTypedLocation(location);
                pane.focusBody();
            }
            onMatchRequested: entry => {
                pane.openMatch(entry);
                pane.focusBody();
            }
            onResultsRequested: {
                pane.focusBody();
                pane.body.jumpTo(0, Qt.NoModifier);
            }
            onSidebarToggled: window.setSidebarShown(!window.sidebarShown)
            onHiddenToggled: window.setShowHidden(!window.showHidden)
            onPreviewToggled: window.setPreviewOpen(!window.previewOpen)
            onViewModeSelected: mode => window.setViewMode(mode)
            onZoomRequested: level => pane.setZoom(window.viewMode, level)
            onSortKeySelected: key => window.sortBy(key)
            onSortDirectionSelected: descending => window.setDirection(descending)
            onBackRequested: pane.back()
            onForwardRequested: pane.forward()
            onUpRequested: pane.up()
            onNewFolderRequested: menus.runAction("newFolder")
        }

        Item {
            id: sidebarSlot

            anchors.top: topbar.bottom
            anchors.topMargin: FilesMetrics.cardPadding
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            property real openness: window.sidebarDocked ? 1 : 0

            width: sidebarSplitter.sidebarWidth * openness
            clip: true

            Behavior on openness {
                enabled: Theme.animationsEnabled && window.motionReady
                NumberAnimation {
                    id: sidebarSlide

                    duration: Theme.expressiveDurations.expressiveSlowEffects
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.expressiveCurves.expressiveSlowEffects
                }
            }

            Sidebar {
                id: sidebar

                anchors.fill: parent
                anchors.margins: FilesMetrics.sidebarPadding
                anchors.topMargin: 0
                visible: parent.width > 0
                currentPath: pane.path
                onNavigateRequested: path => pane.navigate(path)
                onTabRequested: path => pane.navigate(path)
                onUnlockRequested: device => unlockDialog.ask(device)
                onConnectRequested: connectDialog.ask()
                onLeaveRequested: pane.focusBody()
            }
        }

        Item {
            id: content

            anchors.top: sidebarSlot.top
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottomMargin: FilesMetrics.contentMarginV
            anchors.leftMargin: Math.max(FilesMetrics.contentMarginH, sidebarSlot.width)
            anchors.rightMargin: FilesMetrics.contentMarginH

            CardSegment {
                id: listSegment

                first: true
                anchors.top: parent.top
                anchors.bottom: actionSegment.top
                anchors.right: previewDrawer.left
                anchors.bottomMargin: Theme.groupedListGap

                FilesPane {
                    id: pane

                    anchors.fill: parent
                    focus: !window.saving
                    framed: false
                    internalPreview: false
                    pathBarHost: topbar.pathSlot
                    bottomInset: selectionBar.wanted ? FilesMetrics.selectionBarRoom : 0
                    folderViews: false
                    showHidden: window.showHidden
                    sortKey: window.sortKey
                    sortDescending: window.sortDescending
                    viewMode: window.viewMode
                    previewOpen: window.previewOpen
                    filters: window.filterGlobs
                    multiSelect: window.multiple
                    escapeClearsSelection: false
                    typeAhead: true
                    dragEnabled: false
                    dropEnabled: false
                    archiveBanner: false
                    onActivateRequested: entry => window.activate(entry)
                    onOpenRequested: entries => window.openEntries(entries)
                    onItemMenuRequested: (index, pointX, pointY, modifiers) => menus.showItemMenu(pointX, pointY)
                    onBackgroundMenuRequested: (pointX, pointY) => menus.showBackgroundMenu(pointX, pointY)
                    onTabRequested: path => pane.navigate(path)
                    onRenameRequested: (target, name) => FileOpsService.rename(target, name, window.opScope)
                    onSortRequested: key => window.setSort(key)
                    onPreviewToggleRequested: window.setPreviewOpen(!window.previewOpen)
                    onPreviewKeyRequested: (action, step) => previewDrawer.handleKey(action, step)
                    onServerDialogRequested: connectDialog.ask()
                    onConnectFailed: (uri, result) => connectDialog.showFailure(uri, result)
                    onFilterRequested: text => topbar.openFilter(text)
                    onFilterFocusRequested: topbar.focusFilter()
                    onPathChanged: {
                        window.errorText = "";
                        if (path !== "")
                            FolderHistory.visit(path);
                    }
                }

                Loader {
                    id: selectionBar

                    readonly property bool wanted: !pane.editingPath && pane.selection.count > 0
                    property real fade: 0

                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: FilesMetrics.selectionBarMargin
                    active: wanted || fade > 0
                    sourceComponent: SelectionToolbar {
                        shown: selectionBar.wanted
                        count: pane.selection.count
                        bytes: pane.body.selectedBytes()
                        actionsShown: false
                        onFadeChanged: selectionBar.fade = fade
                        onCleared: pane.selection.clear()
                    }
                }
            }

            CardSegment {
                id: actionSegment

                last: true
                anchors.bottom: parent.bottom
                height: footer.height + FilesMetrics.cardPadding * 2
            }

            Column {
                id: footer

                anchors.bottom: actionSegment.bottom
                anchors.left: actionSegment.left
                anchors.right: actionSegment.right
                anchors.margins: FilesMetrics.cardPadding
                spacing: Theme.spacingS

                Flow {
                    width: parent.width
                    spacing: Theme.spacingM
                    visible: window.choices.length > 0

                    Repeater {
                        model: window.choices

                        delegate: Row {
                            id: choiceRow

                            required property var modelData

                            readonly property bool isToggle: (modelData.options ?? []).length === 0
                            readonly property string value: window.choiceValues[modelData.id] ?? ""

                            spacing: Theme.spacingS

                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: choiceRow.modelData.label
                                color: Theme.surfaceText
                                font.pixelSize: Theme.fontSizeMedium
                            }

                            DToggle {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: choiceRow.isToggle
                                hideText: true
                                text: choiceRow.modelData.label
                                checked: choiceRow.value === "true"
                                onToggled: value => window.setChoice(choiceRow.modelData.id, value ? "true" : "false")
                            }

                            FooterDropdown {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !choiceRow.isToggle
                                options: (choiceRow.modelData.options ?? []).map(option => option.label)
                                currentValue: (choiceRow.modelData.options ?? []).find(option => option.id === choiceRow.value)?.label ?? ""
                                onValueChanged: value => {
                                    const option = (choiceRow.modelData.options ?? []).find(option => option.label === value);
                                    if (option)
                                        window.setChoice(choiceRow.modelData.id, option.id);
                                }
                            }
                        }
                    }
                }

                StyledText {
                    width: parent.width
                    visible: window.savingFiles && window.incomingFiles.length > 0
                    text: I18n.tr("Saving %1 into the chosen folder", "file chooser footer listing the names an app wants to save").arg(window.incomingFiles.join(", "))
                    color: Theme.surfaceVariantText
                    font.pixelSize: Theme.fontSizeSmall
                    elide: Text.ElideMiddle
                }

                StyledText {
                    width: parent.width
                    visible: window.errorText !== ""
                    text: window.errorText
                    color: Theme.error
                    font.pixelSize: Theme.fontSizeSmall
                    elide: Text.ElideRight
                }

                Item {
                    id: actionRow

                    width: parent.width
                    height: FilesMetrics.topbarControlSize

                    DTextField {
                        id: nameField

                        anchors.left: parent.left
                        anchors.right: filterDropdown.visible ? filterDropdown.left : buttons.left
                        anchors.rightMargin: Theme.spacingM
                        anchors.verticalCenter: parent.verticalCenter
                        visible: window.saving
                        fieldHeight: FilesMetrics.topbarControlSize
                        cornerRadius: Theme.fullRadius(width, height)
                        backgroundColor: Theme.toolbarFieldSurface
                        borderWidth: 0
                        focusedBorderWidth: Math.max(Theme.outlineWidthFocused, Theme.focusRingWidth)
                        placeholderText: I18n.tr("Enter filename...", "file browser save filename input placeholder")
                        isError: text.trim() !== "" && !window.canAccept
                        onAccepted: window.acceptCurrent()
                        Keys.onEscapePressed: event => {
                            event.accepted = true;
                            if (!window.escapeBack())
                                window.cancel();
                        }
                    }

                    FooterDropdown {
                        id: filterDropdown

                        anchors.right: buttons.left
                        anchors.rightMargin: Theme.spacingM
                        anchors.verticalCenter: parent.verticalCenter
                        visible: window.filters.length > 0
                        dropdownWidth: Math.min(FilesMetrics.chooserFilterWidth, actionRow.width * FilesMetrics.chooserFilterShare)
                        options: window.filters.map(filter => filter.name)
                        currentValue: window.filterIndex >= 0 && window.filterIndex < window.filters.length ? window.filters[window.filterIndex].name : ""
                        onValueChanged: value => {
                            const index = window.filters.findIndex(filter => filter.name === value);
                            if (index >= 0)
                                window.filterIndex = index;
                        }
                    }

                    Row {
                        id: buttons

                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spacingS
                        LayoutMirroring.enabled: I18n.isRtl

                        TextButton {
                            text: I18n.tr("Cancel", "dialog button to cancel")
                            onClicked: window.cancel()
                        }

                        DButton {
                            enabled: window.canAccept
                            text: window.acceptText
                            onClicked: window.acceptCurrent()
                        }
                    }
                }
            }

            FilePreviewDrawer {
                id: previewDrawer

                readonly property bool fits: widthFor(available) > 0

                anchors.top: parent.top
                anchors.bottom: actionSegment.top
                anchors.bottomMargin: width > 0 ? FilesMetrics.contentSpacing : 0
                anchors.right: parent.right
                animated: window.motionReady
                chipColor: Theme.cardSurface
                rowColor: Theme.chipLayer
                closable: false
                body: pane.body
                mountRoots: NetworkService.gvfsMounts
                open: window.previewOpen
                available: content.width
                preferredWidth: CacheData.previewWidth
                onResized: width => pane.setPreviewWidth(width)
                onFocusRequested: pane.focusBody()
            }
        }

        DSidebarSplitter {
            id: sidebarSplitter

            anchors.top: sidebarSlot.top
            anchors.bottom: sidebarSlot.bottom
            anchors.left: sidebarSlot.right
            anchors.leftMargin: -width / 2
            visible: window.sidebarDocked && !sidebarSlide.running
            cacheKey: "filePicker"
            defaultWidth: FilesMetrics.sidebarWidth
            minimumWidth: FilesMetrics.sidebarMinWidth
            maximumWidth: surface.width - Math.max(FilesMetrics.windowMinWidth, FilesMetrics.previewMinWidth + FilesMetrics.contentMarginH)
        }

        Item {
            readonly property bool editorActive: pane.editingPath || topbar.searchFocused

            anchors.fill: parent
            z: 1

            HoverHandler {
                id: hoverTracker

                enabled: parent.editorActive
            }

            HoverHandler {
                enabled: parent.editorActive && !window.editorContains(hoverTracker.point.position)
                blocking: true
                cursorShape: Qt.ArrowCursor
            }

            TapHandler {
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                enabled: parent.editorActive
                onPressedChanged: {
                    if (pressed)
                        window.dismissEditors(point.position);
                }
            }
        }

        PaneActions {
            id: paneActions

            opScope: window.opScope
            panes: [pane]
            handlesJobs: true
        }

        Connections {
            target: pane.selection
            enabled: window.saving

            function onPathsChanged() {
                const selected = pane.selectedEntries;
                if (selected.length !== 1 || selected[0].isDir)
                    return;
                nameField.text = selected[0].name;
            }
        }

        ConfirmDialog {
            id: overwriteDialog

            title: I18n.tr("This item already exists", "file conflict dialog header")
            message: window.savingFiles ? I18n.tr("%1 already exist in this folder. Do you want to overwrite them?", "file chooser overwrite dialog message, %1 lists the file names").arg(window.overwriteTarget) : I18n.tr("%1 already exists in this folder.", "file conflict dialog explanation").arg(FilePaths.baseName(window.overwriteTarget))
            confirmText: I18n.tr("Replace", "file conflict dialog button to overwrite the existing item")
            onConfirmed: window.confirmOverwrite()
            onClosed: {
                if (!window.settled)
                    window.focusStart();
            }
        }

        ChooserMenus {
            id: menus

            anchors.fill: parent
            chooser: window
            pane: pane
            actions: paneActions
        }

        ServiceErrorToasts {
            active: surface.Window.active
        }

        CredentialDialog {
            id: credentialDialog
        }

        Connections {
            target: NetworkService
            enabled: surface.Window.active

            function onAskRequested(ask) {
                credentialDialog.present(ask);
            }
        }

        ConnectServerDialog {
            id: connectDialog

            onConnected: path => pane.navigate(path)
        }

        UnlockDialog {
            id: unlockDialog

            onUnlocked: mountPoint => {
                if (mountPoint !== "")
                    pane.navigate(mountPoint);
            }
        }

        ConflictDialog {
            id: conflictDialog

            opScope: window.opScope
        }

        OperationErrorDialog {
            id: errorDialog

            opScope: window.opScope
        }

        PreviewOverlay {
            id: chooserPreview

            anchors.fill: parent
            canOpen: false
            onClosed: pane.focusBody()
        }

        Toast {
            x: content.x + listSegment.x
            y: content.y + listSegment.y
            width: listSegment.width
            height: listSegment.height
            shown: surface.Window.active
        }
    }

    Instantiator {
        model: Shortcuts.chooser()

        Shortcut {
            required property var modelData

            enabled: !window.dialogOpen && !chooserPreview.open && (modelData.scope === "path" || !window.textEditing)
            sequences: window.textEditing ? modelData.keys.filter(key => key.length > 1) : modelData.keys
            onActivated: menus.runAction(modelData.id)
        }
    }

    Connections {
        target: WindowService

        function onPreviewExpandRequested(entry, backingWindow) {
            if (backingWindow !== surface.Window.window)
                return;
            chooserPreview.present(entry);
        }
    }

    FloatingWindowControls {
        id: windowControls

        targetWindow: window
    }

    // After the resize edges, so the top edge under the grip moves the window instead.
    Loader {
        id: handleLoader

        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        active: window.chromeLayout === "handle"
        height: active ? implicitHeight : 0
        sourceComponent: DWindowHandle {
            controls: windowControls
            onCloseRequested: window.cancel()
        }
    }
}
