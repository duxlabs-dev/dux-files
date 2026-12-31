pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser

FileToolbar {
    id: topbar

    property bool previewExpandable: false
    property bool trashActive: false
    property bool recentActive: false
    property bool readOnly: false
    property bool folderRemembered: false
    property bool folderHasSettings: false
    property bool showOverflow: true
    property int itemTotal: 0
    property int hiddenTotal: 0

    readonly property bool virtualActive: trashActive || recentActive
    readonly property bool creationBlocked: virtualActive || readOnly
    readonly property int clipboardCount: ClipboardService.paths.length
    readonly property string itemsText: itemTotal > 0 || hiddenTotal > 0 ? FileFormat.count(itemTotal) : ""
    readonly property string clipboardText: {
        switch (true) {
        case clipboardCount === 0:
            return "";
        case ClipboardService.cut && clipboardCount === 1:
            return I18n.tr("1 item cut", "clipboard indicator for a single cut item");
        case ClipboardService.cut:
            return I18n.tr("%1 items cut", "clipboard indicator for cut items").arg(clipboardCount);
        case clipboardCount === 1:
            return I18n.tr("1 item copied", "clipboard indicator for a single copied item");
        default:
            return I18n.tr("%1 items copied", "clipboard indicator for copied items").arg(clipboardCount);
        }
    }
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

    signal previewExpandRequested
    signal useForAllFoldersRequested
    signal resetFolderRequested
    signal propertiesRequested
    signal newDocumentRequested(var parentMenu, var row)
    signal columnsMenuRequested(var parentMenu, var row)
    signal newWindowRequested
    signal copyPathRequested
    signal reloadRequested
    signal terminalRequested
    signal settingsRequested
    signal closeWindowRequested
    signal shortcutsRequested
    signal locationRequested(var location)

    function openFolder(path) {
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

    backend: DirectoryService
    folderJump: FolderHistory
    searchable: !creationBlocked
    searchPlaceholder: I18n.tr("Search in Files", "placeholder in the search field")
    newFolderEnabled: currentPath !== "" && !creationBlocked
    shortStatus: clipboardText || itemsText
    status: {
        const parts = [itemsText, hiddenTotal > 0 ? I18n.tr("%1 hidden", "count of hidden items left out of a folder listing").arg(hiddenTotal) : "", clipboardText].filter(part => part !== "");
        return parts.join(" · ");
    }
    sortKeys: {
        switch (true) {
        case resultsActive:
            return resultSortKeys;
        case trashActive:
            return trashSortKeys;
        case recentActive:
            return recentSortKeys;
        default:
            return defaultSortKeys;
        }
    }
    onFolderRequested: path => openFolder(path)

    viewRows: [
        DMenuItem {
            visible: topbar.previewExpandable
            text: I18n.tr("Open the preview in a large view", "keyboard shortcut opening the preview overlay")
            iconName: "open_in_full"
            onClicked: topbar.pick(topbar.viewMenu, () => topbar.previewExpandRequested())
        },
        DMenuDivider {},
        DMenuItem {
            id: columnsRow

            visible: topbar.allowColumns && topbar.viewMode === "list" && !topbar.virtualActive && !topbar.resultsActive
            text: I18n.tr("Columns", "view menu entry choosing which list columns are shown")
            iconName: "view_column"
            submenu: true
            onClicked: topbar.columnsMenuRequested(topbar.viewMenu, columnsRow)
        },
        DMenuItem {
            visible: topbar.folderRemembered
            text: I18n.tr("Use these settings for all folders", "view menu entry making this folder's sort and view the defaults")
            iconName: "done_all"
            onClicked: topbar.pick(topbar.viewMenu, () => topbar.useForAllFoldersRequested())
        },
        DMenuItem {
            visible: topbar.folderRemembered
            enabled: topbar.folderHasSettings
            text: I18n.tr("Reset this folder", "view menu entry dropping this folder's own sort and view")
            iconName: "restart_alt"
            onClicked: topbar.pick(topbar.viewMenu, () => topbar.resetFolderRequested())
        }
    ]

    JobsButton {}

    FlatButton {
        id: overflowButton

        visible: topbar.showOverflow
        iconName: "more_vert"
        tooltipText: I18n.tr("More actions", "tooltip on the overflow menu button")
        onClicked: topbar.toggleMenu(moreMenu, overflowButton)

        DMenu {
            id: moreMenu

            parent: topbar
            anchorItem: topbar

            DMenuItem {
                visible: !topbar.creationBlocked
                text: FileActions.label("newFolder")
                iconName: FileActions.icon("newFolder")
                onClicked: topbar.pick(moreMenu, () => topbar.newFolderRequested())
            }

            DMenuItem {
                id: newDocumentRow

                visible: !topbar.creationBlocked
                text: FileActions.label("newDocument")
                iconName: FileActions.icon("newDocument")
                submenu: true
                onClicked: topbar.newDocumentRequested(moreMenu, newDocumentRow)
            }

            DMenuItem {
                text: FileActions.label("newWindow")
                iconName: FileActions.icon("newWindow")
                onClicked: topbar.pick(moreMenu, () => topbar.newWindowRequested())
            }

            DMenuDivider {}

            DMenuItem {
                enabled: !topbar.virtualActive
                text: FileActions.label("copyPath")
                iconName: FileActions.icon("copyPath")
                onClicked: topbar.pick(moreMenu, () => topbar.copyPathRequested())
            }

            DMenuItem {
                text: FileActions.label("reload")
                iconName: FileActions.icon("reload")
                onClicked: topbar.pick(moreMenu, () => topbar.reloadRequested())
            }

            DMenuItem {
                visible: SandboxService.available("terminal")
                enabled: !topbar.creationBlocked
                text: FileActions.label("openTerminal")
                iconName: FileActions.icon("openTerminal")
                onClicked: topbar.pick(moreMenu, () => topbar.terminalRequested())
            }

            DMenuItem {
                visible: !topbar.creationBlocked
                text: FileActions.label("properties")
                iconName: FileActions.icon("properties")
                onClicked: topbar.pick(moreMenu, () => topbar.propertiesRequested())
            }

            DMenuItem {
                visible: topbar.clipboardCount > 0
                text: I18n.tr("Clear the clipboard", "tooltip on the button dropping the copied or cut items")
                iconName: "content_paste_off"
                onClicked: topbar.pick(moreMenu, () => ClipboardService.clear())
            }

            DMenuDivider {}

            DMenuItem {
                text: FileActions.label("shortcuts")
                iconName: FileActions.icon("shortcuts")
                onClicked: topbar.pick(moreMenu, () => topbar.shortcutsRequested())
            }

            DMenuItem {
                text: FileActions.label("settings")
                iconName: FileActions.icon("settings")
                onClicked: topbar.pick(moreMenu, () => topbar.settingsRequested())
            }

            DMenuItem {
                text: FileActions.label("closeWindow")
                iconName: FileActions.icon("closeWindow")
                onClicked: topbar.pick(moreMenu, () => topbar.closeWindowRequested())
            }
        }
    }
}
