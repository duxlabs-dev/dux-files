pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.FileBrowser
import qs.DCommon.Widgets

Item {
    id: menus

    required property var mainWindow
    required property Item anchorItem

    function selectionIsDirectory() {
        const entries = mainWindow.selectedEntries();
        return entries.length > 0 && entries.every(entry => entry.isDir);
    }

    function selectionIsImage() {
        const entries = mainWindow.selectedEntries();
        return entries.length === 1 && !entries[0].isDir && (entries[0].mime ?? "").startsWith("image/");
    }

    function selectionIsExtractable() {
        const entries = mainWindow.selectedEntries();
        return entries.length > 0 && entries.every(entry => !entry.isDir && FilesFormat.extractable(entry.mime));
    }

    function showItemMenu(pointX, pointY) {
        openWithMenu.close();
        backgroundMenu.close();
        const point = mainWindow.activePane.mapToItem(anchorItem, pointX, pointY);
        itemMenu.live = true;
        itemMenu.openAt(point.x, point.y);
    }

    function showColumnsMenu(pointX, pointY) {
        itemMenu.close();
        backgroundMenu.close();
        const point = mainWindow.activePane.mapToItem(anchorItem, pointX, pointY);
        columnsMenu.openAt(point.x, point.y);
    }

    function showColumnsSubmenu(parentMenu, row) {
        parentMenu.openSubmenu(columnsMenu, row);
    }

    function toggleColumn(id) {
        const shown = SessionData.listColumns;
        SessionData.listColumns = shown.includes(id) ? shown.filter(entry => entry !== id) : shown.concat([id]);
    }

    function showBackgroundMenu(pointX, pointY) {
        openWithMenu.close();
        itemMenu.close();
        const point = mainWindow.activePane.mapToItem(anchorItem, pointX, pointY);
        backgroundMenu.openAt(point.x, point.y);
    }

    function showOpenWithMenu(mimes, paths, source) {
        if (paths.length === 0)
            return;
        const anchor = source === "background" ? backgroundMenu : itemMenu;
        openWithMenu.mimes = mimes;
        openWithMenu.paths = paths;
        openWithMenu.apps = [];
        if (anchor.visible) {
            anchor.openSubmenu(openWithMenu);
        } else {
            itemMenu.close();
            backgroundMenu.close();
            openWithMenu.openAt(anchor.x, anchor.y);
        }
        const token = ++openWithMenu.requestSerial;
        AppsService.sections(mimes, paths, response => {
            if (response.error || token !== openWithMenu.requestSerial || !openWithMenu.visible)
                return;
            openWithMenu.mimes = response.mimeTypes || [];
            const recommended = response.recommended || [];
            const preferred = recommended.find(app => app.isDefault === true);
            const rest = recommended.filter(app => app !== preferred);
            openWithMenu.apps = (preferred ? [preferred] : []).concat(response.recent || [], rest).slice(0, 5);
            if (openWithMenu.highlightedItem)
                openWithMenu.highlightEdge(false);
        });
    }

    function showNewDocumentMenu() {
        if (backgroundMenu.visible) {
            newDocumentMenu.presentBeside(backgroundMenu);
            return;
        }
        openWithMenu.close();
        itemMenu.close();
        newDocumentMenu.present(backgroundMenu.x, backgroundMenu.y);
    }

    function showNewDocumentSubmenu(parentMenu, row) {
        newDocumentMenu.presentBeside(parentMenu, row);
    }

    function showContextMenuAtCursor() {
        const pane = mainWindow.activePane;
        if (mainWindow.selectedPaths().length === 0) {
            showBackgroundMenu(pane.width / 2, pane.height / 2);
            return;
        }
        const rect = pane.cursorRect();
        if (rect.width === 0) {
            showItemMenu(pane.width / 2, pane.height / 2);
            return;
        }
        showItemMenu(rect.x + Math.min(rect.width, rect.height), rect.y + rect.height);
    }

    function presentPlaceMenu(kind, path, source, pointX, pointY) {
        placeMenu.present(kind, path, source, pointX, pointY);
    }

    function presentMountMenu(mount, source, pointX, pointY) {
        placeMenu.presentMount(mount, source, pointX, pointY);
    }

    function presentTabMenu(index, source, pointX, pointY) {
        tabMenu.present(index, source, pointX, pointY);
    }

    function presentWindowMenu(source, pointX, pointY) {
        const point = source.mapToItem(menus.anchorItem, pointX, pointY);
        windowMenu.openAt(point.x, point.y);
    }

    FileContextMenu {
        id: itemMenu

        // The rows rebuild on every input change, so the inputs only follow the selection while the menu is up.
        property bool live: false

        anchorItem: menus.anchorItem
        selectionCount: live ? menus.mainWindow.selectedPaths().length : 0
        hasDirectory: live && menus.selectionIsDirectory()
        singleImage: live && menus.selectionIsImage()
        hasClipboard: live && ClipboardService.hasFiles
        extractable: live && menus.selectionIsExtractable()
        copyUriAvailable: live ? NetworkService.uriForPath(menus.mainWindow.selectedPaths().length > 0 ? menus.mainWindow.selectedPaths()[0] : menus.mainWindow.activePane.path) !== "" : false
        inResults: live && menus.mainWindow.activePane.resultsActive
        inTrash: live && menus.mainWindow.activePane.trashActive
        trashAvailable: !live || NetworkService.trashable(menus.mainWindow.selectedPaths())
        inRecent: live && menus.mainWindow.activePane.recentActive
        inArchive: live && menus.mainWindow.activePane.archiveActive
        selectedBookmarked: live && menus.selectionIsDirectory() && BookmarksService.has(menus.mainWindow.selectedPaths()[0] ?? "")
        onActionTriggered: id => menus.mainWindow.actions.runAction(id)
        onClosed: live = false
    }

    NewDocumentMenu {
        id: newDocumentMenu

        anchorItem: menus.anchorItem
        folder: menus.mainWindow.currentPath
        opScope: menus.mainWindow.opScope
    }

    PlaceMenu {
        id: placeMenu

        anchorItem: menus.anchorItem
        onTabRequested: path => menus.mainWindow.tabManager.newTab(path, false)
        onWindowRequested: path => menus.mainWindow.actions.newWindowAt(path)
        onPaneRequested: path => menus.mainWindow.actions.openInOtherPane(path)
        onRenameRequested: path => menus.mainWindow.dialogs.renameBookmark(path)
        onShareRenameRequested: mount => menus.mainWindow.dialogs.renameShare(mount)
        onRemoveRequested: path => BookmarksService.remove(path)
        onCopyPathRequested: path => menus.mainWindow.paneActions.copyText(path)
        onPropertiesRequested: path => menus.mainWindow.dialogs.showPropertiesFor([path])
        onMountToggled: mount => NetworkService.toggle(mount)
        onAutoconnectToggled: (mount, enabled) => NetworkService.setAutoconnect(mount.id, enabled)
        onEmptyTrashRequested: menus.mainWindow.dialogs.confirmEmptyTrash()
        onClearRecentRequested: menus.mainWindow.dialogs.confirmClearRecent()
    }

    DMenu {
        id: tabMenu

        property int index: -1

        anchorItem: menus.anchorItem

        function present(target, source, pointX, pointY) {
            index = target;
            const point = source.mapToItem(menus.anchorItem, pointX, pointY);
            openAt(point.x, point.y);
        }

        DMenuItem {
            text: I18n.tr("Duplicate tab", "tab context menu entry opening a copy of this tab beside it")
            iconName: "tab_duplicate"
            onClicked: {
                tabMenu.close();
                menus.mainWindow.tabManager.duplicateTab(tabMenu.index);
            }
        }

        DMenuItem {
            text: I18n.tr("Reopen the closed tab", "keyboard shortcut")
            iconName: "history"
            enabled: menus.mainWindow.tabManager.closedTabs.length > 0
            onClicked: {
                tabMenu.close();
                menus.mainWindow.tabManager.reopenTab();
            }
        }

        DMenuDivider {}

        DMenuItem {
            text: I18n.tr("Close tab", "tooltip on the button closing a tab")
            iconName: "close"
            enabled: menus.mainWindow.tabManager.tabs.length > 1
            onClicked: {
                tabMenu.close();
                menus.mainWindow.tabManager.closeTab(tabMenu.index);
            }
        }

        DMenuItem {
            text: I18n.tr("Close other tabs", "tab context menu entry closing every tab but this one")
            iconName: "tab_close"
            enabled: menus.mainWindow.tabManager.tabs.length > 1
            onClicked: {
                tabMenu.close();
                menus.mainWindow.tabManager.closeOtherTabs(tabMenu.index);
            }
        }

        DMenuItem {
            text: I18n.tr("Close tabs to the right", "tab context menu entry closing the tabs after this one")
            iconName: "tab_close_right"
            enabled: tabMenu.index < menus.mainWindow.tabManager.tabs.length - 1
            onClicked: {
                tabMenu.close();
                menus.mainWindow.tabManager.closeTabsToRight(tabMenu.index);
            }
        }
    }

    DMenu {
        id: windowMenu

        readonly property var controls: menus.mainWindow.windowControls

        anchorItem: menus.anchorItem

        DMenuItem {
            visible: windowMenu.controls.canMaximize
            text: menus.mainWindow.maximized ? I18n.tr("Restore", "window menu entry returning a maximized window to its size") : I18n.tr("Maximize", "window menu entry filling the screen with the window")
            iconName: menus.mainWindow.maximized ? "fullscreen_exit" : "fullscreen"
            onClicked: {
                windowMenu.close();
                windowMenu.controls.tryToggleMaximize();
            }
        }

        DMenuItem {
            text: FileActions.label("closeWindow")
            iconName: FileActions.icon("closeWindow")
            onClicked: {
                windowMenu.close();
                menus.mainWindow.requestClose();
            }
        }
    }

    DMenu {
        id: columnsMenu

        anchorItem: menus.anchorItem

        Repeater {
            model: FileColumns.optional

            DMenuItem {
                required property var modelData

                text: FileColumns.label(modelData.id)
                checked: SessionData.listColumns.includes(modelData.id)
                onClicked: {
                    columnsMenu.close();
                    menus.toggleColumn(modelData.id);
                }
            }
        }
    }

    FileContextMenu {
        id: backgroundMenu

        anchorItem: menus.anchorItem
        forFolder: true
        hasClipboard: ClipboardService.hasFiles
        inTrash: menus.mainWindow.activePane.trashActive
        inRecent: menus.mainWindow.activePane.recentActive
        inArchive: menus.mainWindow.activePane.archiveActive
        trashCount: TrashService.count
        recentCount: menus.mainWindow.activePane.recentView?.model.total ?? 0
        onActionTriggered: id => menus.mainWindow.actions.runAction(id)
    }

    DMenu {
        id: openWithMenu

        property var apps: []
        property var mimes: []
        property var paths: []
        property int requestSerial: 0

        anchorItem: menus.anchorItem
        onClosed: apps = []

        Repeater {
            model: openWithMenu.apps

            DMenuItem {
                required property var modelData

                text: modelData.name
                appIcon: modelData.icon ?? ""
                checked: modelData.isDefault === true
                onClicked: {
                    openWithMenu.close();
                    AppsService.openWith(openWithMenu.paths, modelData.id, response => menus.mainWindow.openFlow.reportError(response));
                }
            }
        }

        DMenuDivider {
            visible: openWithMenu.apps.length > 0
        }

        DMenuItem {
            text: I18n.tr("Other application…", "open with menu entry opening the full application picker")
            iconName: "more_horiz"
            onClicked: {
                openWithMenu.close();
                menus.mainWindow.dialogs.askOpenWith(openWithMenu.mimes, openWithMenu.paths);
            }
        }
    }
}
