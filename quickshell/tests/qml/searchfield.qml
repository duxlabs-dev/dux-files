pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs.Common
import qs.Services
import qs.Modules
import qs.DCommon.Common as DC
import qs.DCommon.FileBrowser
import qs.DCommon.Widgets

ShellRoot {
    id: root

    readonly property var log: Log.scoped("fixture")
    property bool ready: false

    Component.onCompleted: {
        DC.Style.theme = Theme;
        DC.Style.settings = SettingsData;
        DC.I18n.backend = I18n;
        DC.Paths.backend = Paths;
        DC.Log.backend = Log;
        DC.Host.session = SessionService;
        DC.Host.cache = CacheData;
        const home = Paths.strip(Paths.home);
        FolderHistory.loaded = true;
        FolderHistory.entries = ["/Videos/Recordings", "/Pictures/Screenshots", "/Projects/Files"].map((path, index) => ({
                    "path": home + path,
                    "visits": 3 - index,
                    "last": Date.now()
                }));
        ready = true;
    }

    FloatingWindow {
        id: window

        implicitWidth: FilesMetrics.windowMinWidth
        implicitHeight: FilesMetrics.windowMinWidth
        visible: true

        FilesTopbar {
            id: topbar

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            showSplit: true
            currentPath: "/tmp"
        }

        Item {
            id: elsewhere

            anchors.bottom: parent.bottom
            width: 10
            height: 10
            activeFocusOnTab: true
        }
    }

    SignalSpy {
        id: searchSpy

        target: topbar
        signalName: "searchRequested"
    }

    TestCase {
        name: "SearchField"
        when: root.ready && window.width > 0

        function findIn(item, type) {
            if (item instanceof type)
                return item;
            for (const child of item.children) {
                const found = findIn(child, type);
                if (found)
                    return found;
            }
            return null;
        }

        function openedPopup(bar, popup) {
            topbar.focusSearch();
            tryVerify(() => popup.opened);
            verify(popup.width >= FileBrowserMetrics.suggestionMinWidth);
            const left = bar.x + popup.x;
            verify(left >= 0 && left + popup.width <= topbar.width, "popup stays inside the topbar");
            verify(left <= bar.x && left + popup.width >= bar.x + bar.width, "popup covers the field");
            return left;
        }

        function test_narrowSearch() {
            const bar = findIn(topbar, PathSearchBar);
            const search = findIn(bar, DSearchField);
            const popup = bar.data.find(child => child instanceof PathSuggestions);
            tryVerify(() => topbar.folded);
            compare([search.visible, bar.pathSlot.visible], [false, true]);

            const openLeft = openedPopup(bar, popup);
            compare([search.visible, bar.pathSlot.visible], [true, false]);
            const list = findIn(popup.contentItem, DListView);
            compare(list.count, 3);
            for (let i = 0; i < list.count; i++) {
                const name = list.itemAtIndex(i).children.filter(child => child instanceof StyledText).pop();
                verify(name.width >= name.implicitWidth, `row ${i} name is not elided`);
            }

            elsewhere.forceActiveFocus();
            compare(topbar.searchFocused, false);
            compare([popup.visible, search.visible, bar.x + popup.x], [true, true, openLeft]);
            tryVerify(() => !popup.visible);
            compare([search.visible, bar.pathSlot.visible], [false, true]);

            topbar.openFilter("report");
            compare([search.visible, popup.visible], [true, false]);
            search.accepted();
            compare(searchSpy.count, 1);
            compare(searchSpy.signalArguments[0][0], "report");
            topbar.clearSearch();
            elsewhere.forceActiveFocus();
            tryVerify(() => !search.visible);

            SettingsData.language = "ar";
            openedPopup(bar, popup);
            elsewhere.forceActiveFocus();
            tryVerify(() => !search.visible);
            SettingsData.language = "en";
            root.log.info("FIXTURE PASS");
        }
    }
}
