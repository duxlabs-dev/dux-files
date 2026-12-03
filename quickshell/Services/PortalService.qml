pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Services

Singleton {
    id: root

    // org.freedesktop.appearance color-scheme: 0 = no preference, 1 = prefer dark, 2 = prefer light
    property int systemColorScheme: 0
    property bool available: false

    readonly property bool systemPrefersLight: available && systemColorScheme !== 1

    // Qt names hicolor when no platform theme chose an icon theme; the desktop's own setting applies then.
    property string qtIconTheme: ""
    readonly property bool followsDesktopIconTheme: "iconTheme" in Quickshell && !Quickshell.env("QS_ICON_THEME") && (qtIconTheme === "" || qtIconTheme === "hicolor")

    function _apply(data) {
        if (!data)
            return;
        available = data.available === true;
        systemColorScheme = data.colorScheme || 0;
    }

    function _applyIconTheme(data) {
        if (!followsDesktopIconTheme || !data?.theme)
            return;
        Quickshell.iconTheme = data.theme;
    }

    function refresh() {
        DuxFilesService.call("system.colorScheme.get", null, result => {
            if (result.error)
                return;
            root._apply(result);
        });
        DuxFilesService.call("system.iconTheme.get", null, result => {
            if (result.error)
                return;
            root._applyIconTheme(result);
        });
    }

    Component.onCompleted: {
        if ("iconTheme" in Quickshell)
            qtIconTheme = Quickshell.iconTheme;
        if (DuxFilesService.connected)
            refresh();
    }

    Connections {
        target: DuxFilesService

        function onColorSchemeUpdate(data) {
            root._apply(data);
        }

        function onIconThemeUpdate(data) {
            root._applyIconTheme(data);
        }

        function onConnectedChanged() {
            if (DuxFilesService.connected)
                root.refresh();
        }
    }
}
