import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.FileBrowser
import qs.DCommon.Widgets

DMenu {
    id: menu

    property string path: ""
    property string place: "folder"
    property var mount: null

    readonly property bool bookmark: place === "bookmark"
    readonly property bool trash: place === "trash"
    readonly property bool recent: place === "recent"
    readonly property bool folder: place === "folder"
    readonly property bool unmounted: mount !== null && !mount.mounted
    readonly property bool hasLocation: folder || (mount !== null && mount.mounted && path !== "")
    readonly property bool share: NetworkService.renamable(mount)

    signal tabRequested(string path)
    signal windowRequested(string path)
    signal paneRequested(string path)
    signal renameRequested(string path)
    signal shareRenameRequested(var mount)
    signal removeRequested(string path)
    signal copyPathRequested(string path)
    signal propertiesRequested(string path)
    signal mountToggled(var mount)
    signal autoconnectToggled(var mount, bool enabled)
    signal emptyTrashRequested
    signal clearRecentRequested

    function present(kind, target, source, pointX, pointY, targetMount) {
        place = kind;
        path = target;
        mount = targetMount ?? null;
        const point = source.mapToItem(anchorItem, pointX, pointY);
        openAt(point.x, point.y);
    }

    function presentMount(target, source, pointX, pointY) {
        present("mount", target.path ?? "", source, pointX, pointY, target);
    }

    DMenuItem {
        visible: !menu.unmounted
        text: FileActions.label("openInNewTab")
        iconName: FileActions.icon("openInNewTab")
        onClicked: {
            menu.close();
            menu.tabRequested(menu.path);
        }
    }

    DMenuItem {
        visible: !menu.unmounted
        text: FileActions.label("openInNewWindow")
        iconName: FileActions.icon("openInNewWindow")
        onClicked: {
            menu.close();
            menu.windowRequested(menu.path);
        }
    }

    DMenuItem {
        visible: !menu.unmounted
        text: FileActions.label("openInPane")
        iconName: FileActions.icon("openInPane")
        onClicked: {
            menu.close();
            menu.paneRequested(menu.path);
        }
    }

    DMenuDivider {
        visible: menu.share
    }

    DMenuItem {
        visible: menu.bookmark || menu.share
        text: FileActions.label("rename")
        iconName: FileActions.icon("rename")
        onClicked: {
            menu.close();
            if (menu.share) {
                menu.shareRenameRequested(menu.mount);
                return;
            }
            menu.renameRequested(menu.path);
        }
    }

    DMenuItem {
        visible: menu.bookmark
        text: FileActions.label("removeBookmark")
        iconName: FileActions.icon("removeBookmark")
        onClicked: {
            menu.close();
            menu.removeRequested(menu.path);
        }
    }

    DMenuItem {
        visible: menu.share
        text: I18n.tr("Autoconnect", "option that connects a network share automatically at login and when the network comes back")
        iconName: "autorenew"
        checked: menu.share && NetworkService.isAutoconnect(menu.mount.uri)
        Accessible.checkable: true
        Accessible.checked: checked
        onClicked: {
            menu.close();
            menu.autoconnectToggled(menu.mount, !checked);
        }
    }

    DMenuDivider {
        visible: !menu.bookmark && !menu.unmounted
    }

    DMenuItem {
        visible: menu.mount !== null && menu.mount.actionText !== ""
        text: menu.mount ? menu.mount.actionText ?? FilesFormat.mountAction(menu.mount) : ""
        iconName: menu.mount?.actionIcon ?? (menu.unmounted ? "play_arrow" : "eject")
        onClicked: {
            menu.close();
            // drives and unmounted devices bring their own action
            if (menu.mount.run) {
                menu.mount.run();
                return;
            }
            menu.mountToggled(menu.mount);
        }
    }

    DMenuItem {
        visible: menu.hasLocation
        text: FileActions.label("copyPath")
        iconName: FileActions.icon("copyPath")
        onClicked: {
            menu.close();
            menu.copyPathRequested(menu.path);
        }
    }

    DMenuItem {
        visible: menu.hasLocation
        text: FileActions.label("properties")
        iconName: FileActions.icon("properties")
        onClicked: {
            menu.close();
            menu.propertiesRequested(menu.path);
        }
    }

    DMenuItem {
        visible: menu.trash
        text: FileActions.label("emptyTrash")
        iconName: FileActions.icon("emptyTrash")
        danger: FileActions.danger("emptyTrash")
        enabled: TrashService.count > 0
        onClicked: {
            menu.close();
            menu.emptyTrashRequested();
        }
    }

    DMenuItem {
        visible: menu.recent
        text: FileActions.label("clearRecent")
        iconName: FileActions.icon("clearRecent")
        enabled: RecentService.count !== 0
        onClicked: {
            menu.close();
            menu.clearRecentRequested();
        }
    }
}
