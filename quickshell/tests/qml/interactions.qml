pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs.Common
import qs.Services
import qs.Modules
import qs.Modules.Settings
import qs.DCommon.Common as DC
import qs.DCommon.FileBrowser
import qs.DCommon.Widgets
import qs.DCommon.Settings as DSettings

ShellRoot {
    id: root

    readonly property var log: Log.scoped("fixture")

    property var window: null
    property bool ready: false
    property bool hooksReadyBeforeWindow: false
    property int mountRequests: 0
    property var mountReply: null

    Component {
        id: mainWindow

        MainWindow {
            windowId: 1
        }
    }

    Component.onCompleted: {
        DC.Style.theme = Theme;
        DC.Style.settings = SettingsData;
        DC.I18n.backend = I18n;
        DC.Paths.backend = Paths;
        DC.Log.backend = Log;
        DC.Host.session = SessionService;
        DC.Host.cache = CacheData;
        DC.Host.files = DirectoryService;
        PreviewHooks.register();
        hooksReadyBeforeWindow = typeof FileBrowserMetrics.richPreviewSupports === "function" && FileBrowserMetrics.richPreviewSupports({
            "name": "notes.md",
            "mime": "text/markdown",
            "isDir": false
        }) === true;
        window = mainWindow.createObject(root);
        ready = true;
    }

    readonly property QtObject fakeTransport: QtObject {
        property bool connected: true
        function subscribeTopic(topic, callback) {
        }
        function unsubscribeTopic(topic, callback) {
        }
        function callReporting(method, params, failed, callback) {
            call(method, params, result => {
                if (result.error)
                    failed(result.error, result.code);
                callback?.(result);
            });
        }

        function call(method, params, callback) {
            sendRequest(method, params, response => callback?.(DuxFilesService.unwrap(response)));
        }
        function sendRequest(method, params, callback) {
            let result = {};
            switch (method) {
            case "devices.mount":
                root.mountRequests++;
                root.mountReply = callback;
                return;
            case "devices.list":
                result = {
                    available: true,
                    devices: [
                        {
                            id: "root",
                            name: "System SSD",
                            system: true,
                            hidden: false,
                            mounted: true,
                            mountPoint: "/",
                            mountPoints: ["/"],
                            device: "/dev/nvme0n1p2",
                            fstype: "ext4",
                            iconName: "drive-harddisk"
                        },
                        {
                            id: "home",
                            name: "Home",
                            system: false,
                            protected: true,
                            hidden: true,
                            mounted: true,
                            mountPoint: "/home",
                            mountPoints: ["/home"],
                            device: "/dev/nvme0n1p3",
                            iconName: "drive-harddisk"
                        },
                        {
                            id: "data",
                            name: "Projects",
                            system: false,
                            hidden: true,
                            mounted: true,
                            mountPoint: "/mnt/projects",
                            mountPoints: ["/mnt/projects", "/srv/projects"],
                            device: "/dev/nvme1n1p1",
                            fstype: "btrfs",
                            iconName: "drive-harddisk"
                        },
                        {
                            id: "usb",
                            name: "Backup",
                            system: false,
                            hidden: false,
                            mounted: false,
                            mountPoint: "",
                            mountPoints: [],
                            device: "/dev/sda1",
                            fstype: "ext4",
                            iconName: "drive-removable-media"
                        }
                    ]
                };
                break;
            case "devices.usage":
                result = {
                    usage: [
                        {
                            mountPoint: "/",
                            total: 1000000000000,
                            used: 250000000000,
                            free: 750000000000
                        },
                        {
                            mountPoint: "/mnt/projects",
                            total: 2000000000000,
                            used: 1200000000000,
                            free: 800000000000
                        },
                        {
                            mountPoint: "/srv/projects",
                            total: 2000000000000,
                            used: 1200000000000,
                            free: 800000000000
                        }
                    ]
                };
                break;
            case "network.mounts":
                result = {
                    available: true,
                    mounts: [
                        {
                            id: "nas",
                            name: "NAS",
                            path: "/run/user/1000/gvfs/nas",
                            kind: "network",
                            iconName: "folder-remote"
                        }
                    ]
                };
                break;
            }
            if (callback)
                callback({
                    result
                });
        }
    }

    SignalSpy {
        id: dragSpy
        signalName: "itemDragStarted"
    }

    TestCase {
        name: "Interactions"
        when: root.ready
        function check(actual, expected) {
            compare(actual, expected);
        }
        function entries(directory) {
            directory.entries.clear();
            directory.error = "";
            directory.loading = false;
            for (let i = 0; i < 60; i++)
                directory.entries.append({
                    name: "Document " + i + ".txt",
                    path: "/tmp/document" + i,
                    isDir: false,
                    isSymlink: false,
                    symlinkBroken: false,
                    size: 1024,
                    mtimeMs: 1000,
                    ctimeMs: 1000,
                    mode: "-rw-r--r--",
                    owner: "brandon",
                    group: "brandon",
                    iconName: "text-plain",
                    thumbnail: "",
                    mime: "text/plain",
                    extension: "txt",
                    displayName: "",
                    untrusted: false,
                    unreadable: false,
                    hidden: false
                });
        }
        function test_interactions() {
            const win = root.window;
            const surface = win.contentItem.children.find(child => child.isFloatingWindowSurface === true);
            SettingsData.motionDuration = -1;
            win.minimumSize = Qt.size(1100, 760);
            win.implicitWidth = 1100;
            win.implicitHeight = 760;
            DevicesService.transport = root.fakeTransport;
            NetworkService.transport = root.fakeTransport;
            tryCompare(surface, "width", 1100);
            const pane = win.activePane;
            pane.navigate("/tmp");
            pane.setViewMode("grid");
            tryVerify(() => pane.body.view?.cellWidth > 0);
            entries(pane.body.directory);
            let view = pane.body.view;
            tryVerify(() => view.itemAtIndex(0) !== null);
            dragSpy.target = view;
            view.positionViewAtBeginning();
            const tile = view.itemAtIndex(0);
            const blankY = FileBrowserMetrics.gridTileVerticalPadding / 2;
            check(tile.containsContent(tile.width / 2, blankY), false);
            mousePress(tile, tile.width / 2, blankY);
            mouseMove(view, view.cellWidth * 2 - 2, view.cellHeight - 2);
            tryVerify(() => pane.selection.paths.includes("/tmp/document0"));
            tryCompare(pane.selection.paths, "length", 2);
            mouseRelease(view, view.cellWidth * 2 - 2, view.cellHeight - 2);
            check(dragSpy.count, 0);
            check(pane.selection.paths.length, 2);
            check(win.topbar.pathSlot.visible, true);
            check(findIn(surface, SelectionToolbar)?.countText, "2");
            check(view.bottomMargin, FilesMetrics.selectionBarRoom);
            const visual = tile.hitTargets[0];
            mouseClick(visual, visual.width / 2, visual.height / 2);
            check(pane.selection.paths, ["/tmp/document0"]);
            tryCompare(findIn(surface, SelectionToolbar) ?? {}, "countText", "1");
            pane.selection.clear();
            tryVerify(() => findIn(surface, SelectionToolbar) === null);
            check(view.bottomMargin, 0);
            mouseClick(visual, visual.width / 2, visual.height / 2);
            mousePress(visual, visual.width / 2, visual.height / 2);
            mouseMove(visual, visual.width / 2 + 40, visual.height / 2);
            mouseRelease(visual, visual.width / 2 + 40, visual.height / 2);
            check(dragSpy.count, 1);
            DragService.end();
            pane.selection.select("/tmp/document10");
            mousePress(tile, tile.width / 2, blankY, Qt.LeftButton, Qt.ControlModifier);
            mouseMove(view, view.cellWidth * 2 - 2, view.cellHeight - 2);
            mouseRelease(view, view.cellWidth * 2 - 2, view.cellHeight - 2, Qt.LeftButton, Qt.ControlModifier);
            check(pane.selection.paths.includes("/tmp/document10"), true);
            check(pane.selection.paths.includes("/tmp/document1"), true);
            check(view.indicesIn(Qt.rect(view.cellWidth - FileBrowserMetrics.gridGap + 1, 20, FileBrowserMetrics.gridGap - 2, 20)).length, 0);
            SettingsData.language = "ar";
            tryVerify(() => view.itemAtIndex(0).x > view.width / 2);
            const firstTile = view.itemAtIndex(0);
            check(view.indicesIn(Qt.rect(firstTile.x + 1, firstTile.y + 1, 10, 10)), [0]);
            SettingsData.language = "en";
            tryVerify(() => view.itemAtIndex(0).x < view.width / 2);
            const before = view.contentY;
            mouseWheel(surface, surface.width - 4, 200, 0, -120);
            tryVerify(() => view.contentY > before);
            view.positionViewAtBeginning();
            mousePress(view, view.cellWidth - 2, view.cellHeight - 2);
            mouseMove(view, view.cellWidth - 2, view.height - 2);
            tryVerify(() => view.contentY > view.originY);
            mouseRelease(view, view.cellWidth - 2, view.height - 2);
            pane.setViewMode("list");
            tryVerify(() => pane.body.view !== view && pane.body.view?.itemAtIndex(0) !== null);
            view = pane.body.view;
            dragSpy.target = view;
            dragSpy.clear();
            view.positionViewAtBeginning();
            const row = view.itemAtIndex(0);
            const name = row.hitTargets[1];
            const blankX = name.x + name.contentWidth + Theme.spacingL;
            check(row.containsContent(blankX, row.height / 2), false);
            mousePress(row, blankX, row.height / 2);
            mouseMove(view, view.width - 80, view.rowPitch * 4);
            tryVerify(() => pane.selection.paths.length > 1);
            mouseRelease(view, view.width - 80, view.rowPitch * 4);
            check(dragSpy.count, 0);
            mouseClick(row, blankX, row.height / 2);
            check(pane.selection.paths, ["/tmp/document0"]);
            pane.body.directory.entries.setProperty(0, "isDir", true);
            view.chevrons = true;
            tryVerify(() => row.hitTargets[2].width > 0);
            const chevron = row.hitTargets[2];
            pane.selection.clear();
            mouseClick(chevron, chevron.width / 2, chevron.height / 2);
            check(pane.selection.paths, ["/tmp/document0"]);
            view.chevrons = false;
            pane.body.directory.entries.setProperty(0, "isDir", false);
            view.positionViewAtBeginning();
            mouseWheel(surface, surface.width - 4, 200, 0, -120);
            tryVerify(() => view.contentY > view.originY);
            function sidebarIn(item) {
                if (item instanceof Sidebar && item.visible)
                    return item;
                for (const child of item.children) {
                    const found = sidebarIn(child);
                    if (found)
                        return found;
                }
                return null;
            }
            const sidebar = sidebarIn(surface);
            verify(sidebar !== null);
            const rows = sidebar.rows();
            const system = rows.find(item => item.label === "/");
            const projects = rows.find(item => item.label === "/mnt/projects");
            verify(system !== undefined);
            verify(projects !== undefined);
            check(system.subtitle, "/dev/nvme0n1p2");
            check(projects.subtitle, "/dev/nvme1n1p1");
            check(system.actionIcon, "");
            const home = rows.find(item => item.label === "/home");
            verify(home !== undefined);
            check(home.actionIcon, "");
            check(home.actionTooltip, "");
            check(projects.actionTooltip, "Unmount");
            check(system.ringValue, 0.25);
            check(projects.ringValue, 0.6);
            verify(system.tooltipText.includes("/dev/nvme0n1p2"));
            verify(projects.tooltipText.includes("/mnt/projects"));
            projects.clicked();
            check(pane.path, "/mnt/projects");
            const backup = rows.find(item => item.label === "Backup");
            check(backup.actionTooltip, "Mount");
            backup.clicked();
            backup.clicked();
            check(root.mountRequests, 1);
            root.mountReply({
                error: "cancelled",
                code: "CANCELLED"
            });
            pane.restoreState({
                path: "computer:",
                back: ["/tmp", "computer:"]
            });
            check(pane.path, "/");
            pane.back();
            check(pane.path, "/");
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
            const topbarJobs = findIn(win.topbar, JobsButton);
            verify(topbarJobs !== null);
            FileOpsService.jobs = [
                {
                    id: "j1",
                    kind: "copy",
                    state: "running",
                    progress: {
                        bytesTotal: 0,
                        bytesDone: 0,
                        filesTotal: 0,
                        filesDone: 0,
                        currentPath: ""
                    }
                }
            ];
            tryCompare(topbarJobs, "visible", true);
            FileOpsService.jobs = [];
            tryCompare(topbarJobs, "visible", false);
            pane.navigate("/tmp");
            const directory = pane.body.directory;
            entries(directory);
            directory.entries.setProperty(0, "isDir", true);
            directory.entries.setProperty(0, "mime", "inode/directory");
            directory.entries.setProperty(3, "mime", "application/zip");
            directory.entries.setProperty(3, "name", "archive.zip");
            directory.entries.remove(4, directory.entries.count - 4);
            const preview = win.preview;
            pane.selection.select("/tmp/document1");
            preview.present(win.previewTarget);
            check(preview.entry?.path, "/tmp/document1");
            preview.stepEntryRequested(-1);
            check([preview.open, preview.entry?.path, pane.selection.paths], [true, "/tmp/document1", ["/tmp/document1"]]);
            preview.stepEntryRequested(1);
            check(preview.entry?.path, "/tmp/document2");
            for (const key of [Qt.Key_Down, Qt.Key_Up, Qt.Key_PageDown, Qt.Key_End]) {
                keyClick(key);
                check([preview.open, preview.entry?.path, pane.selection.paths], [true, "/tmp/document2", ["/tmp/document2"]]);
            }
            preview.zoom = 2;
            preview.stepEntryRequested(1);
            check([preview.open, preview.entry?.path, preview.zoom, pane.selection.paths], [true, "/tmp/document2", 2, ["/tmp/document2"]]);
            preview.dismiss();
            check(root.hooksReadyBeforeWindow, true);
            const second = mainWindow.createObject(root, {
                "windowId": 2
            });
            second.destroy();
            wait(0);
            check(FileBrowserMetrics.richPreviewSupports({
                "name": "notes.md",
                "mime": "text/markdown",
                "isDir": false
            }), true);

            const host = win.sidebar;
            const splitter = findIn(host, DSidebarSplitter);
            function sidebarsIn(item) {
                return (item instanceof Sidebar ? [item] : []).concat(...item.children.map(sidebarsIn));
            }
            function drawerVisible() {
                return sidebarsIn(host).find(item => item !== sidebar)?.visible ?? false;
            }
            check([host.docked, splitter.visible, drawerVisible()], [true, true, false]);
            SettingsData.motionDuration = 2;
            const grip = splitter.mapToItem(host, splitter.width / 2, splitter.height / 2);
            const startWidth = host.dockedWidth;
            mousePress(host, grip.x, grip.y);
            for (let step = 1; step <= 4; step++) {
                mouseMove(host, grip.x + step * Theme.spacingXL, grip.y);
                check(drawerVisible(), false);
            }
            mouseRelease(host, grip.x + 4 * Theme.spacingXL, grip.y);
            check([host.dockedWidth, drawerVisible()], [startWidth + 4 * Theme.spacingXL, false]);
            splitter.reset();
            SettingsData.motionDuration = -1;
            check(host.dockedWidth, startWidth);

            win.previewOpen = true;
            SessionData.columnPaneWidth = FileBrowserMetrics.columnMinPaneWidth;
            pane.setViewMode("columns");
            pane.selection.select("/tmp/document1");
            const bar = findIn(surface, SelectionToolbar);
            const details = findIn(pane.body.view, FilePreviewPane);
            tryCompare(details, "visible", true);
            details.detailsExpanded = true;
            tryCompare(bar, "countText", "1");
            const barInPreview = () => bar.mapToItem(details, 0, 0);
            verify(barInPreview().x + bar.width <= 0);
            SettingsData.language = "ar";
            tryVerify(() => barInPreview().x >= details.width);
            SettingsData.language = "en";

            win.toggleSplit();
            win.setSplitRatio(1 - FilesMetrics.minimumPaneFraction);
            win.activePaneIndex = 1;
            win.secondPane.setViewMode("list");
            entries(win.secondPane.body.directory);
            win.secondPane.selection.select("/tmp/document1");
            tryCompare(details, "visible", true);
            tryVerify(() => findIn(surface, SelectionToolbar)?.mapToItem(details, 0, 0).y >= details.height);
            win.toggleSplit();

            pane.navigate("/");
            entries(pane.body.directory);
            pane.selection.select("/tmp/document1");
            const narrowBar = findIn(surface, SelectionToolbar);
            tryCompare(details, "visible", true);
            tryVerify(() => narrowBar.mapToItem(details, 0, 0).y >= details.height);
            const reservedHeight = pane.body.height;
            mouseClick(narrowBar, FilesMetrics.selectionBarButtonSize / 2, narrowBar.height / 2);
            tryCompare(pane.selection, "count", 0);
            tryVerify(() => pane.body.height > reservedHeight);
            pane.setViewMode("list");
            SessionData.columnPaneWidth = 0;

            const dialogs = win.dialogs;
            check(SettingsData.settingsWindow, "window");
            dialogs.openSettings();
            check([dialogs.settingsOpen, dialogs.inlineSettingsOpen, surface.visible, findIn(win.contentItem, SettingsView) === null], [true, false, true, true]);
            SettingsData.settingsWindow = "inline";
            check([dialogs.settingsOpen, dialogs.inlineSettingsOpen, surface.visible], [true, true, false]);
            const modeRow = findIn(findIn(win.contentItem, SettingsView), DSettings.SettingsWindowModeRow);
            verify(modeRow !== null);
            check(modeRow.currentIndex, 0);
            modeRow.valueSelected("window");
            check([SettingsData.settingsWindow, dialogs.settingsOpen, dialogs.inlineSettingsOpen, surface.visible], ["window", true, false, true]);
            SettingsData.settingsWindow = "inline";
            const inlineView = findIn(win.contentItem, SettingsView);
            verify(inlineView !== null);
            check(win.shortcutsEnabled, false);
            inlineView.closeRequested();
            check([dialogs.settingsOpen, surface.visible, findIn(win.contentItem, SettingsView) === null], [false, true, true]);
            dialogs.openSettings();
            dialogs.openSettings();
            check(dialogs.settingsOpen, false);
            dialogs.openSettings();
            win.openLocations([
                {
                    kind: "folder",
                    path: "/tmp",
                    select: []
                }
            ], true);
            check([dialogs.settingsOpen, pane.path], [false, "/tmp"]);
            SettingsData.settingsWindow = "window";
            root.log.info("FIXTURE PASS");
        }
    }
}
