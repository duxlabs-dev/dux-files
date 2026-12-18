pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser

FilePlaceSection {
    id: section

    readonly property var shownMounts: NetworkService.networkMounts.filter(mount => mount.mounted || SettingsData.showUnmountedNetworkMounts)

    signal navigateRequested(string path)
    signal tabRequested(string path)
    signal dropRequested(string path, var drop)
    signal connectRequested
    signal menuRequested(var mount, real pointX, real pointY)

    visible: SettingsData.showNetworkSection
    title: I18n.tr("Network", "sidebar section listing remote locations")
    emptyText: {
        if (NetworkService.available)
            return "";
        if (!SandboxService.loaded)
            return "";
        if (!SandboxService.available("network"))
            return FilesFormat.featureUnavailable(SandboxService.reason("network"));
        return I18n.tr("Network locations are unavailable because %1 is not running", "sidebar explanation when the network service is missing, %1 is the service name").arg("gvfs");
    }
    showEmpty: true

    Repeater {
        model: section.shownMounts

        NetworkMountRow {
            id: mountRow

            host: section
            onMenuRequested: (pointX, pointY) => {
                const point = mountRow.mapToItem(section, pointX, pointY);
                section.menuRequested(mountRow.modelData, point.x, point.y);
            }
        }
    }

    FilePlaceRow {
        visible: NetworkService.available
        label: I18n.tr("Connect to Server…", "sidebar entry opening the connect to server dialog")
        glyph: "lan"
        preferGlyph: true
        busy: NetworkService.connecting
        onClicked: section.connectRequested()
    }
}
