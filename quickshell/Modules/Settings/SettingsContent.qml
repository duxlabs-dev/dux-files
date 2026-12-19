import QtQuick
import qs.Common
import qs.Services
import qs.Modules
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import qs.DCommon.Common as DC
import qs.DCommon.Settings as DSettings
import "../../DCommon/Common/WindowLayout.js" as WindowLayout

Item {
    id: root

    property int currentIndex: 0
    property var hostWindow: null
    property real windowButtonsReserve: 0
    property FloatingWindowControls windowDragControls: null
    property bool showBack: false
    property string searchQuery: ""
    property var results: []
    property var matchCounts: []

    readonly property bool searching: searchQuery.trim() !== ""
    readonly property real pageHeaderHeight: pageHeader.height
    readonly property Item scroller: {
        if (searching)
            return resultsPage;
        return pages.count > currentIndex ? pages.itemAt(currentIndex).item : null;
    }
    readonly property date sampleTime: new Date()
    readonly property var pageComponents: [generalPage, appearancePage, behaviourPage, devicesPage, contextMenuPage, aboutPage]
    readonly property var pageLabels: [I18n.tr("General", "settings sidebar tab label"), I18n.tr("Appearance", "settings sidebar tab label"), I18n.tr("Behaviour", "settings sidebar tab label"), I18n.tr("Devices", "sidebar section listing drives and volumes"), I18n.tr("Context menu", "settings sidebar tab label"), I18n.tr("About", "settings sidebar tab label")]

    signal resultPicked(int page, var row)
    signal backRequested
    property var terminals: []
    property var fileManagerStatus: ({})
    property var portalStatus: ({})
    property bool portalBusy: false

    readonly property var colorSourceOptions: [
        {
            label: I18n.tr("Auto", "color source button group option following DMS"),
            value: "auto"
        },
        {
            label: I18n.tr("Preset", "color source button group option for bundled palettes"),
            value: "preset"
        },
        {
            label: I18n.tr("Custom", "color source button group option for a custom theme file"),
            value: "custom"
        }
    ]

    readonly property var fontSourceOptions: [
        {
            label: I18n.tr("Auto", "font source button group option following DMS"),
            value: "auto"
        },
        {
            label: I18n.tr("System", "font source button group option for the Qt system font"),
            value: "system"
        },
        {
            label: I18n.tr("Custom", "font source button group option for app-chosen fonts"),
            value: "custom"
        }
    ]

    readonly property var densityOptions: [
        {
            label: I18n.tr("Spacious", "interface density option with the most room between items"),
            value: "spacious"
        },
        {
            label: I18n.tr("Comfortable", "interface density option with the default spacing"),
            value: "comfortable"
        },
        {
            label: I18n.tr("Compact", "interface density option fitting the most items on screen"),
            value: "compact"
        },
        {
            label: I18n.tr("Dense", "interface density option denser than compact for small text and tight rows"),
            value: "dense"
        }
    ]

    readonly property var viewOptions: [
        {
            label: I18n.tr("List view", "view mode showing one row per item"),
            value: "list"
        },
        {
            label: I18n.tr("Grid view", "view mode showing items as tiles"),
            value: "grid"
        },
        {
            label: I18n.tr("Column view", "view mode showing folders side by side"),
            value: "columns"
        }
    ]

    readonly property var dateFormatOptions: [
        {
            label: I18n.tr("System locale", "date format option using the locale's short date and time"),
            value: "locale"
        },
        {
            label: I18n.tr("Relative", "date format option showing today, yesterday or the weekday"),
            value: "relative"
        },
        {
            label: "ISO 8601",
            value: "iso"
        },
        {
            label: I18n.tr("%1 with seconds", "date format option, year-month-day hour:minute:second, %1 is ISO 8601").arg("ISO 8601"),
            value: "isoSeconds"
        }
    ]

    readonly property var homeFolderOption: ({
            "value": "home",
            "label": I18n.tr("Home", "file browser quick access location")
        })
    readonly property var newFolderOptions: [
        {
            "value": "current",
            "label": I18n.tr("Current folder", "folder setting option keeping the folder in use")
        },
        homeFolderOption]
    property string folderPickerKey: ""

    function pickFolder(key) {
        folderPickerKey = key;
        folderPickerLoader.active = true;
        folderPickerLoader.item.open();
    }

    readonly property var gridSizeOptions: FileBrowserMetrics.gridIconSizes.map((size, index) => ({
                label: I18n.tr("%1 px", "icon size option").arg(size),
                value: index
            }))

    readonly property var listSizeOptions: FileBrowserMetrics.listIconSizes.map((size, index) => ({
                label: I18n.tr("%1 px", "icon size option").arg(size),
                value: index
            }))

    readonly property var motionDurationOptions: [I18n.tr("Off", "animation duration option"), I18n.tr("Shorter", "animation duration option"), I18n.tr("Short", "animation duration option"), I18n.tr("Medium", "animation duration option"), I18n.tr("Long", "animation duration option"), I18n.tr("Longer", "animation duration option")].map((label, index) => ({
                label: label,
                value: index - 1
            }))

    readonly property var sortOptions: [
        {
            label: I18n.tr("Name", "file browser sort criterion option"),
            value: "name"
        },
        {
            label: I18n.tr("Size", "file browser sort criterion option"),
            value: "size"
        },
        {
            label: I18n.tr("Modified", "file browser sort criterion option"),
            value: "mtime"
        },
        {
            label: I18n.tr("Type", "file browser sort criterion option"),
            value: "type"
        }
    ]

    readonly property var dragOptions: [
        {
            label: I18n.tr("Move, copy across drives", "drag default action option"),
            value: "auto"
        },
        {
            label: I18n.tr("Copy", "context menu entry copying the selection"),
            value: "copy"
        },
        {
            label: I18n.tr("Move", "drag label for moving files"),
            value: "move"
        },
        {
            label: I18n.tr("Ask every time", "drag default action option"),
            value: "ask"
        }
    ]

    readonly property var openerOptions: [
        {
            label: I18n.tr("Default application", "opener dropdown option launching the app registered for the file type"),
            value: ""
        },
        {
            label: "xdg-open",
            value: "xdg-open"
        }
    ]

    readonly property var terminalOptions: [
        {
            label: I18n.tr("Automatic", "terminal dropdown option following $TERMINAL and the installed emulators"),
            value: ""
        }
    ].concat(terminals.map(name => ({
                label: name,
                value: name
            })))

    function localeDisplayName(code) {
        const name = I18n.presentLocales[code].nativeLanguageName;
        return name.charAt(0).toUpperCase() + name.slice(1);
    }

    readonly property var languageOptions: [
        {
            label: I18n.tr("System default", "language dropdown option that follows the system language"),
            value: ""
        }
    ].concat(Object.keys(I18n.presentLocales).sort().map(code => ({
                label: root.localeDisplayName(code),
                value: code
            })))

    function optionLabels(options) {
        return options.map(o => o.label);
    }

    function labelForValue(options, value) {
        for (let i = 0; i < options.length; i++) {
            if (options[i].value === value)
                return options[i].label;
        }
        return options[0].label;
    }

    function valueForLabel(options, label) {
        for (let i = 0; i < options.length; i++) {
            if (options[i].label === label)
                return options[i].value;
        }
        return options[0].value;
    }

    function indexForValue(options, value) {
        const index = options.findIndex(option => option.value === value);
        return index < 0 ? 0 : index;
    }

    function loadTerminals() {
        DuxFilesService.call("files.apps.terminals", null, result => {
            if (result.error)
                return;
            root.terminals = result.terminals || [];
        });
    }

    function loadPortalStatus() {
        DuxFilesService.call("system.portal.get", null, result => {
            if (result.error)
                return;
            root.portalStatus = result;
        });
    }

    function setPortal(enabled) {
        root.portalBusy = true;
        DuxFilesService.call(enabled ? "system.portal.install" : "system.portal.uninstall", null, result => {
            root.portalBusy = false;
            if (result.error) {
                ToastService.info(result.error);
                root.loadPortalStatus();
                return;
            }
            root.portalStatus = result;
            if (root.portalStatus.frontend?.restartNeeded === true)
                portalRestartDialog.open();
        });
    }

    function restartPortal() {
        root.portalBusy = true;
        DuxFilesService.call("system.portal.restart", null, result => {
            root.portalBusy = false;
            if (result.error)
                ToastService.info(result.error);
            root.loadPortalStatus();
        });
    }

    function portalDescription() {
        const status = portalStatus;
        if (status.available === false)
            return FilesFormat.featureUnavailable(status.reason ?? "");
        if (status.systemManaged === true)
            return I18n.tr("The portal list is managed by the system.", "portal chooser setting description when XDG_DESKTOP_PORTAL_DIR is set");
        return "";
    }

    function portalFileLine() {
        const file = portalStatus.portalFile ?? ({});
        if (file.found !== true)
            return I18n.tr("Portal file: not installed", "portal chooser status line");
        return I18n.tr("Portal file: %1", "portal chooser status line, %1 is a path").arg(file.path ?? "");
    }

    function portalPreferenceLine() {
        const config = portalStatus.config ?? ({});
        const effective = config.effective ?? "";
        if (effective === "dfiles")
            return I18n.tr("Preference: %2 names %1", "portal chooser status line, %1 is the app name, %2 is a path").arg("Dux Files").arg(config.path ?? "");
        if (effective !== "")
            return I18n.tr("Preference: %1 is used", "portal chooser status line, %1 is another backend name").arg(effective);
        return I18n.tr("Preference: no file chooser backend configured", "portal chooser status line");
    }

    function portalBackendLine() {
        const backend = portalStatus.backend ?? ({});
        const service = portalStatus.service ?? ({});
        if (backend.owned === true)
            return I18n.tr("Backend: served by this instance", "portal chooser status line");
        if (service.found === true)
            return I18n.tr("Backend: started on demand through %1", "portal chooser status line, %1 is a path").arg(service.path ?? "");
        return I18n.tr("Backend: not reachable, no activation file", "portal chooser status line");
    }

    function loadFileManagerStatus() {
        DuxFilesService.call("system.fileManager.get", null, result => {
            if (result.error)
                return;
            root.fileManagerStatus = result;
        });
    }

    function setFileManager(enabled) {
        SettingsData.registerFileManager = enabled;
        DuxFilesService.call("system.fileManager.set", {
            "enabled": enabled
        }, result => {
            if (result.error) {
                root.loadFileManagerStatus();
                return;
            }
            root.fileManagerStatus = result;
        });
    }

    function fileManagerDescription() {
        const status = fileManagerStatus;
        if (status.available === false)
            return I18n.tr("No session bus.", "file manager registration setting description when the daemon has no session bus connection");
        if (status.queued === true && (status.owner ?? "") !== "")
            return I18n.tr("%1 holds it; Files takes over when it quits.", "file manager registration setting description while another file manager holds the name").arg(status.owner);
        if (status.queued === true)
            return I18n.tr("Another file manager holds it.", "file manager registration setting description while an unknown file manager holds the name");
        if ((status.reason ?? "") !== "")
            return I18n.tr("The session bus refused it.", "file manager registration setting description when requesting the name failed");
        return "";
    }

    function setContextMenuItemHidden(scope, id, hidden) {
        const key = scope + ":" + id;
        const current = SettingsData.hiddenContextMenuItems;
        if (hidden) {
            if (!current.includes(key))
                SettingsData.hiddenContextMenuItems = current.concat([key]);
            return;
        }
        if (current.includes(key))
            SettingsData.hiddenContextMenuItems = current.filter(entry => entry !== key);
    }

    function collectRows(item, out, state) {
        for (const child of item.children) {
            if (!child.visible)
                continue;
            if (child.isSettingsCard === true)
                state.section = child.title;
            if (child.isSettingsRow === true) {
                if (child.title !== "")
                    out.push({
                        "row": child,
                        "section": state.section
                    });
                continue;
            }
            collectRows(child, out, state);
        }
        return out;
    }

    function rebuildResults() {
        if (!searching) {
            results = [];
            matchCounts = [];
            return;
        }
        const found = [];
        const counts = [];
        for (let page = 0; page < pages.count; page++) {
            counts.push(0);
            const item = pages.itemAt(page)?.item;
            if (!item)
                continue;
            for (const hit of collectRows(item, [], {
                "section": ""
            })) {
                const score = SettingsSearch.score(searchQuery, hit.row.title, hit.row.subtitle, hit.row.keywords);
                if (score <= 0)
                    continue;
                counts[page]++;
                found.push({
                    "page": page,
                    "order": found.length,
                    "score": score,
                    "title": hit.row.title,
                    "where": [pageLabels[page], hit.section].filter(part => part !== "").join(" · "),
                    "row": hit.row
                });
            }
        }
        found.sort((a, b) => b.score - a.score || a.order - b.order);
        results = found;
        matchCounts = counts;
    }

    function pickFirst() {
        if (results.length === 0)
            return;
        resultPicked(results[0].page, results[0].row);
    }

    function revealRow(row) {
        revealTimer.row = row;
        revealTimer.restart();
    }

    function scrollToRow(row) {
        if (!row)
            return;
        let page = row.parent;
        while (page && page.isSettingsPage !== true)
            page = page.parent;
        if (!page)
            return;
        page.revealRow(row);
        flashTimer.flash(row);
    }

    onSearchQueryChanged: rebuild.restart()
    onTerminalsChanged: rebuild.restart()
    onFileManagerStatusChanged: rebuild.restart()
    onPortalStatusChanged: rebuild.restart()

    Timer {
        id: rebuild

        interval: 0
        onTriggered: root.rebuildResults()
    }

    Timer {
        id: flashTimer

        property Item row: null

        function flash(next) {
            clear();
            row = next;
            row.highlighted = true;
            restart();
        }

        function clear() {
            if (row)
                row.highlighted = false;
            row = null;
        }

        interval: SettingsMetrics.flashHold
        onTriggered: clear()
    }

    Timer {
        id: revealTimer

        property var row: null

        interval: 0
        onTriggered: {
            if (row)
                root.scrollToRow(row);
            row = null;
        }
    }

    Component.onCompleted: {
        loadTerminals();
        loadFileManagerStatus();
        loadPortalStatus();
    }

    Connections {
        target: root.hostWindow
        function onVisibleChanged() {
            if (!root.hostWindow.visible)
                return;
            root.loadFileManagerStatus();
            root.loadPortalStatus();
        }
    }

    ConfirmDialog {
        id: portalRestartDialog

        title: I18n.tr("Restart the portal service?", "dialog title before restarting xdg-desktop-portal")
        message: I18n.tr("The change takes effect after %1 restarts. Open and save dialogs other apps have open will close.", "dialog message before restarting the portal, %1 is the service name").arg("xdg-desktop-portal")
        confirmText: I18n.tr("Restart", "dialog button restarting xdg-desktop-portal")
        danger: false
        onConfirmed: root.restartPortal()
    }

    ConfirmDialog {
        id: forgetFoldersDialog

        title: I18n.tr("Forget all folder settings?", "dialog title before clearing every remembered folder sort and view")
        message: I18n.tr("Every folder goes back to the default sort and view.", "dialog message before clearing every remembered folder sort and view")
        confirmText: I18n.tr("Forget", "dialog button clearing the remembered folder settings")
        onConfirmed: FolderViews.clear()
    }

    DWindowDragArea {
        x: -SettingsMetrics.panePadding
        width: parent.width + SettingsMetrics.panePadding * 2
        height: pageHeader.height
        controls: root.windowDragControls
    }

    // The page scrolls away behind its header
    Loader {
        anchors.left: pagesHost.left
        anchors.right: pagesHost.right
        height: pageHeader.height
        active: root.scroller?.isSettingsPage ?? false
        sourceComponent: DEdgeFade {
            target: root.scroller

            Binding {
                target: root.scroller
                property: "fadeEdges"
                value: false
            }
        }
    }

    Item {
        id: pageHeader

        width: Math.min(SettingsMetrics.contentMaxWidth, parent.width)
        anchors.horizontalCenter: parent.horizontalCenter
        height: Math.max(SettingsMetrics.pageHeaderHeight, pageHeading.implicitHeight + Theme.spacingM * 2)

        DActionButton {
            id: backButton

            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            visible: root.showBack
            buttonSize: Theme.buttonHeightS
            iconName: "arrow_back"
            tooltipText: I18n.tr("Close Settings", "tooltip on the button leaving settings")
            onClicked: root.backRequested()
        }

        StyledText {
            id: pageHeading
            anchors.left: backButton.visible ? backButton.right : parent.left
            anchors.leftMargin: backButton.visible ? Theme.spacingS : 0
            anchors.right: parent.right
            anchors.rightMargin: Math.max(0, root.windowButtonsReserve - SettingsMetrics.panePadding - (root.width - pageHeader.width) / 2)
            anchors.verticalCenter: parent.verticalCenter
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
            text: root.searching ? I18n.tr("Search results", "settings page header while a search query is typed") : root.pageLabels[root.currentIndex]
            font.pixelSize: Theme.fontSizeXXLarge
            color: Theme.surfaceText
        }
    }

    Item {
        id: pagesHost

        anchors.top: pageHeader.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true

        Repeater {
            id: pages

            model: root.pageComponents.length

            Loader {
                id: pageLoader

                required property int index
                readonly property bool current: root.currentIndex === index

                width: pagesHost.width
                height: pagesHost.height
                y: current ? 0 : pagesHost.height
                active: current || root.searching
                enabled: current && !root.searching
                visible: !(current && root.searching)
                sourceComponent: root.pageComponents[index]
                onLoaded: rebuild.restart()
            }
        }
    }

    Rectangle {
        anchors.fill: pagesHost
        visible: root.searching
        color: "transparent"
        clip: true

        SettingsPage {
            id: resultsPage

            StyledText {
                visible: root.results.length === 0
                width: parent.width
                text: I18n.tr("No results", "search results header when nothing matched")
                font.pixelSize: Theme.fontSizeMedium
                color: Theme.surfaceVariantText
                horizontalAlignment: Text.AlignLeft
            }

            SettingsGroup {
                Repeater {
                    model: root.results

                    SettingsRow {
                        required property var modelData

                        clickable: true
                        showChevron: true
                        title: modelData.title
                        subtitle: modelData.where
                        onClicked: root.resultPicked(modelData.page, modelData.row)
                    }
                }
            }
        }
    }

    component OptionDropdownRow: SettingsDropdownRow {
        id: optionRow

        property var optionList: []
        property var current: null

        signal picked(var value)

        dropdownWidth: Math.max(SettingsMetrics.dropdownWidth, widest.width + SettingsMetrics.dropdownChrome)
        options: root.optionLabels(optionList)

        TextMetrics {
            id: widest
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Theme.fontWeightMedium
            text: optionRow.options.reduce((longest, label) => label.length > longest.length ? label : longest, "")
        }
        currentValue: root.labelForValue(optionList, current)
        onValueChanged: label => picked(root.valueForLabel(optionList, label))
    }

    component FolderOptionRow: OptionDropdownRow {
        id: folderRow

        required property string folderKey
        required property var baseOptions
        readonly property string chooseValue: "choose"

        dropdownWidth: SettingsMetrics.dropdownWidth
        keywords: I18n.tr("default folder directory start open home", "settings search keywords, space separated, add synonyms in your language")
        current: SettingsData[folderKey]
        optionList: {
            const options = baseOptions.slice();
            if (current.startsWith("/"))
                options.push({
                    "value": current,
                    "label": Paths.shortenHome(current)
                });
            options.push({
                "value": chooseValue,
                "label": I18n.tr("Choose folder…", "setting option opening a folder picker")
            });
            return options;
        }
        onPicked: value => {
            if (value !== chooseValue) {
                SettingsData[folderKey] = value;
                return;
            }
            currentValue = "";
            currentValue = Qt.binding(() => root.labelForValue(optionList, current));
            root.pickFolder(folderKey);
        }
    }

    component FontFamilyRow: SettingsDropdownRow {
        property string family: ""
        property string defaultFamily: Theme.defaultFontFamily
        readonly property string defaultLabel: I18n.tr("Default", "font family dropdown option for the bundled font")

        signal familyPicked(string name)

        enableFuzzySearch: true
        options: [defaultLabel]
        currentValue: family || defaultLabel
        onValueChanged: value => familyPicked(value === defaultLabel ? "" : value)
        Component.onCompleted: Qt.callLater(() => options = [defaultLabel].concat(DC.Fonts.selectableFamilies(defaultFamily)))
    }

    component OptionGroupRow: SettingsButtonGroupRow {
        property var optionList: []
        property var current: null

        signal picked(var value)

        model: root.optionLabels(optionList)
        currentIndex: root.indexForValue(optionList, current)
        onSelectionChanged: (index, selected) => {
            if (selected)
                picked(optionList[index].value);
        }
    }

    Loader {
        id: folderPickerLoader
        active: false
        sourceComponent: FileBrowserModal {
            parentModal: root.hostWindow
            bucket: "folderSetting"
            browserTitle: I18n.tr("Select folder", "folder picker window title")
            folderMode: true
            onAccepted: paths => SettingsData[root.folderPickerKey] = paths[0]
        }
    }

    Component {
        id: generalPage
        SettingsPage {
            SettingsCard {
                title: I18n.tr("Window", "general settings section label")

                OptionGroupRow {
                    visible: !SettingsData.keepRunning
                    text: I18n.tr("Close behavior", "close behavior setting label")
                    keywords: I18n.tr("quit exit hide daemon keep running", "settings search keywords, space separated, add synonyms in your language")
                    optionList: [
                        {
                            "value": "hide",
                            "label": I18n.tr("Keep running", "close behavior button group option keeping the daemon warm")
                        },
                        {
                            "value": "quit",
                            "label": I18n.tr("Quit", "close behavior button group option to quit the app")
                        }
                    ]
                    current: SettingsData.closeBehavior
                    onPicked: value => SettingsData.closeBehavior = value
                }

                DSettings.SettingsWindowModeRow {
                    size: "small"
                    value: SettingsData.settingsWindow
                    onValueSelected: value => SettingsData.settingsWindow = value
                }

                FolderOptionRow {
                    text: I18n.tr("Startup folder", "setting label for the folder shown when the app opens")
                    folderKey: "startupFolder"
                    baseOptions: [
                        {
                            "value": "last",
                            "label": I18n.tr("Last used", "startup folder option restoring the previous tabs")
                        },
                        root.homeFolderOption]
                }

                FolderOptionRow {
                    text: I18n.tr("New window folder", "setting label for the folder a new window opens in")
                    folderKey: "newWindowFolder"
                    baseOptions: root.newFolderOptions
                }

                FolderOptionRow {
                    text: I18n.tr("New tab folder", "setting label for the folder a new tab opens in")
                    folderKey: "newTabFolder"
                    baseOptions: root.newFolderOptions
                }

                SettingsToggleRow {
                    text: I18n.tr("Register as the session file manager", "setting label for owning org.freedesktop.FileManager1")
                    keywords: I18n.tr("default file manager dbus reveal", "settings search keywords, space separated, add synonyms in your language")
                    description: root.fileManagerDescription()
                    enabled: root.fileManagerStatus.available !== false
                    checked: SettingsData.registerFileManager
                    onToggled: checked => root.setFileManager(checked)
                }

                SettingsToggleRow {
                    text: I18n.tr("Open folders from other apps in a new tab", "setting label for external open requests")
                    keywords: I18n.tr("tabs external open location", "settings search keywords, space separated, add synonyms in your language")
                    checked: SettingsData.openLocationIn === "tab"
                    onToggled: checked => SettingsData.openLocationIn = checked ? "tab" : "current"
                }

                OptionDropdownRow {
                    text: I18n.tr("Opening an archive", "setting label for what happens when an archive is opened")
                    keywords: I18n.tr("zip tar unpack compressed extract browse", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Browsing shows the contents like a folder without unpacking.", "setting description for opening archives")
                    optionList: [
                        {
                            "value": "browse",
                            "label": I18n.tr("Browse it", "archive open setting option showing the archive contents like a folder")
                        },
                        {
                            "value": "extract",
                            "label": I18n.tr("Extract beside it", "archive open setting option unpacking the archive next to itself")
                        },
                        {
                            "value": "app",
                            "label": I18n.tr("Open in its application", "archive open setting option handing the archive to the default application")
                        }
                    ]
                    current: SettingsData.archiveOpen
                    onPicked: value => SettingsData.archiveOpen = value
                }

                OptionDropdownRow {
                    text: I18n.tr("Language", "interface language setting label")
                    keywords: I18n.tr("locale translation interface", "settings search keywords, space separated, add synonyms in your language")
                    optionList: root.languageOptions
                    current: SettingsData.language
                    onPicked: value => SettingsData.language = value
                }
            }

            SettingsCard {
                title: I18n.tr("Open and save dialogs", "general settings section label for the portal file chooser")

                SettingsToggleRow {
                    text: I18n.tr("Use %1 for open and save dialogs", "setting label for serving the desktop portal file chooser, %1 is the app name").arg("Dux Files")
                    keywords: I18n.tr("portal file chooser picker xdg", "settings search keywords, space separated, add synonyms in your language")
                    description: root.portalDescription()
                    enabled: root.portalStatus.available === true && root.portalStatus.systemManaged !== true
                    toggling: root.portalBusy
                    checked: root.portalStatus.active === true
                    onToggled: checked => root.setPortal(checked)
                }

                SettingsRow {
                    visible: root.portalStatus.available === true
                    iconName: root.portalStatus.portalFile?.found === true ? "check_circle" : "info"
                    iconColor: root.portalStatus.portalFile?.found === true ? Theme.success : Theme.surfaceVariantText
                    title: root.portalFileLine()
                }

                SettingsRow {
                    visible: root.portalStatus.available === true
                    iconName: root.portalStatus.config?.effective === "dfiles" ? "check_circle" : "info"
                    iconColor: root.portalStatus.config?.effective === "dfiles" ? Theme.success : Theme.surfaceVariantText
                    title: root.portalPreferenceLine()
                }

                SettingsRow {
                    visible: root.portalStatus.available === true
                    iconName: root.portalStatus.backend?.owned === true || root.portalStatus.service?.found === true ? "check_circle" : "info"
                    iconColor: root.portalStatus.backend?.owned === true || root.portalStatus.service?.found === true ? Theme.success : Theme.surfaceVariantText
                    title: root.portalBackendLine()
                }

                SettingsRow {
                    visible: root.portalStatus.frontend?.restartNeeded === true
                    iconName: "restart_alt"
                    iconColor: Theme.error
                    clickable: true
                    title: I18n.tr("Restart the portal service", "settings row restarting xdg-desktop-portal")
                    keywords: I18n.tr("xdg-desktop-portal", "settings search keywords, space separated, add synonyms in your language")
                    showChevron: true
                    onClicked: portalRestartDialog.open()
                }
            }

            SettingsCard {
                title: I18n.tr("View", "keyboard shortcut group")

                OptionGroupRow {
                    text: I18n.tr("Default view", "setting label for the view a new window starts in")
                    keywords: I18n.tr("list grid columns icons tiles", "settings search keywords, space separated, add synonyms in your language")
                    optionList: root.viewOptions
                    current: SettingsData.defaultView
                    onPicked: value => SettingsData.defaultView = value
                }

                OptionDropdownRow {
                    text: I18n.tr("Sort by", "setting label for the default sort key")
                    keywords: I18n.tr("order name size modified type date", "settings search keywords, space separated, add synonyms in your language")
                    optionList: root.sortOptions
                    current: SettingsData.defaultSort
                    onPicked: value => SettingsData.defaultSort = value
                }

                SettingsToggleRow {
                    text: I18n.tr("Sort descending", "sort direction option")
                    keywords: I18n.tr("order direction ascending reverse", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "defaultSortDescending"
                }

                SettingsToggleRow {
                    text: I18n.tr("Show hidden files", "menu entry listing dot files")
                    keywords: I18n.tr("dotfiles invisible", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Ctrl+H toggles per window.", "show hidden files setting description")
                    settingKey: "showHidden"
                }

                SettingsToggleRow {
                    text: I18n.tr("Show file extensions", "toggle showing the file type suffix in names")
                    keywords: I18n.tr("suffix type filename", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "showExtensions"
                }

                SettingsSliderRow {
                    text: I18n.tr("File name size", "slider label for the font size of file names in grid, list and column views")
                    keywords: I18n.tr("font text names icons tiles rows", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "fileNameSize"
                    minimum: 10
                    maximum: 20
                    unit: "px"
                    value: SettingsData.fileNameSize
                    onSliderValueChanged: newValue => SettingsData.fileNameSize = newValue
                }

                OptionDropdownRow {
                    text: I18n.tr("Date format", "setting label for how file timestamps are shown")
                    keywords: I18n.tr("time modified timestamp iso relative seconds", "settings search keywords, space separated, add synonyms in your language")
                    description: FileFormat.timestamp(root.sampleTime, SettingsData.dateFormat, root.sampleTime)
                    optionList: root.dateFormatOptions
                    current: SettingsData.dateFormat
                    onPicked: value => SettingsData.dateFormat = value
                }

                SettingsToggleRow {
                    text: I18n.tr("Folders before files", "folders first toggle label")
                    keywords: I18n.tr("directories first sort", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "foldersFirst"
                }

                SettingsToggleRow {
                    text: I18n.tr("Hidden files after other files", "hidden files last toggle label")
                    keywords: I18n.tr("dotfiles sort last bottom", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "hiddenLast"
                }

                SettingsToggleRow {
                    text: I18n.tr("Remember view and sort per folder", "setting label for per-folder sort and view memory")
                    keywords: I18n.tr("folder memory per-folder remember", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "rememberFolderViews"
                }

                SettingsRow {
                    clickable: true
                    iconName: "delete_sweep"
                    iconColor: Theme.error
                    enabled: SettingsData.rememberFolderViews
                    title: I18n.tr("Forget all folder settings", "settings row clearing every remembered folder sort and view")
                    keywords: I18n.tr("reset clear per-folder memory", "settings search keywords, space separated, add synonyms in your language")
                    showChevron: true
                    onClicked: forgetFoldersDialog.open()
                }

                OptionDropdownRow {
                    text: I18n.tr("Grid icon size", "setting label for the grid view icon size")
                    keywords: I18n.tr("zoom thumbnails tiles", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Ctrl+Wheel resizes per window.", "icon size setting description")
                    optionList: root.gridSizeOptions
                    current: SessionData.gridZoom
                    onPicked: value => SessionData.gridZoom = value
                }

                OptionDropdownRow {
                    text: I18n.tr("List icon size", "setting label for the list view icon size")
                    keywords: I18n.tr("zoom rows", "settings search keywords, space separated, add synonyms in your language")
                    optionList: root.listSizeOptions
                    current: SessionData.listZoom
                    onPicked: value => SessionData.listZoom = value
                }

                SettingsToggleRow {
                    text: I18n.tr("Count items in folders", "folder counts toggle label")
                    keywords: I18n.tr("size column entries", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Shown in the size column.", "folder counts toggle description")
                    settingKey: "folderCounts"
                }
            }

            SettingsCard {
                title: I18n.tr("Files", "keyboard shortcut group")

                OptionGroupRow {
                    text: I18n.tr("Open items with", "setting label choosing single or double click")
                    keywords: I18n.tr("single double click activate", "settings search keywords, space separated, add synonyms in your language")
                    optionList: [
                        {
                            "value": "double",
                            "label": I18n.tr("Double click", "click to open option")
                        },
                        {
                            "value": "single",
                            "label": I18n.tr("Single click", "click to open option")
                        }
                    ]
                    current: SettingsData.clickToOpen
                    onPicked: value => SettingsData.clickToOpen = value
                }

                SettingsToggleRow {
                    text: I18n.tr("Confirm before moving to the trash", "setting label")
                    keywords: I18n.tr("delete confirmation prompt", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "confirmTrash"
                }

                SettingsToggleRow {
                    text: I18n.tr("Keep a list of recent files", "setting label for the recently used files list")
                    keywords: I18n.tr("history recently used opened sidebar", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Shared with other apps.", "setting description for the recently used files list")
                    settingKey: "recentFiles"
                }
            }

            SettingsCard {
                title: I18n.tr("Keyboard", "general settings section label")

                SettingsToggleRow {
                    text: I18n.tr("%1 keys", "toggle label for vim style navigation, %1 is Vim").arg("Vim")
                    keywords: I18n.tr("hjkl keyboard navigation modal", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("h j k l move, / searches.", "vim keys toggle description")
                    settingKey: "vimKeys"
                }

                OptionGroupRow {
                    text: I18n.tr("Typing in the file list", "setting label choosing what typed letters do in the file list")
                    keywords: I18n.tr("type-ahead jump filter search keyboard", "settings search keywords, space separated, add synonyms in your language")
                    optionList: [
                        {
                            "value": "jump",
                            "label": I18n.tr("Jump to name", "typing in the file list option")
                        },
                        {
                            "value": "filter",
                            "label": I18n.tr("Filter", "typing in the file list option")
                        }
                    ]
                    current: SettingsData.listTyping
                    enabled: !SettingsData.vimKeys
                    onPicked: value => SettingsData.listTyping = value
                }

                SettingsRow {
                    title: I18n.tr("Keyboard shortcuts", "overlay listing every keyboard shortcut")
                    keywords: I18n.tr("keys bindings hotkeys F1", "settings search keywords, space separated, add synonyms in your language")
                    subtitle: I18n.tr("? or F1 in the main window.", "keyboard shortcuts settings row description")
                    iconName: "keyboard"
                }
            }
        }
    }

    Component {
        id: appearancePage
        SettingsPage {
            id: appearanceFlickable

            Component.onCompleted: BlurService.probe()

            SettingsCard {
                title: I18n.tr("Theme", "appearance settings section label")

                OptionGroupRow {
                    text: I18n.tr("Theme", "theme mode setting label")
                    keywords: I18n.tr("light dark mode system color scheme", "settings search keywords, space separated, add synonyms in your language")
                    description: {
                        switch (SettingsData.themeMode) {
                        case "light":
                            return I18n.tr("Always use the light theme.", "theme mode setting description");
                        case "dark":
                            return I18n.tr("Always use the dark theme.", "theme mode setting description");
                        default:
                            return PortalService.available ? I18n.tr("Following the system color scheme (currently %1).", "theme mode setting description").arg(Theme.isLightMode ? I18n.tr("light", "current scheme name in theme mode description") : I18n.tr("dark", "current scheme name in theme mode description")) : I18n.tr("System preference unavailable, using dark.", "theme mode setting description");
                        }
                    }
                    optionList: [
                        {
                            "value": "auto",
                            "label": I18n.tr("Auto", "theme mode button group option")
                        },
                        {
                            "value": "light",
                            "label": I18n.tr("Light", "theme mode button group option")
                        },
                        {
                            "value": "dark",
                            "label": I18n.tr("Dark", "theme mode button group option")
                        }
                    ]
                    current: SettingsData.themeMode
                    onPicked: value => SettingsData.themeMode = value
                }

                OptionGroupRow {
                    text: I18n.tr("Color source", "color source setting label")
                    keywords: I18n.tr("palette dms preset custom accent", "settings search keywords, space separated, add synonyms in your language")
                    description: {
                        switch (SettingsData.colorSource) {
                        case "preset":
                            return I18n.tr("Use a bundled color palette.", "color source description for preset");
                        case "custom":
                            return I18n.tr("Load colors from your own theme file.", "color source description for custom");
                        default:
                            return I18n.tr("Follow %1 colors, falling back to a preset.", "color source description for auto, %1 is Dux Shell").arg("Dux Shell");
                        }
                    }
                    optionList: root.colorSourceOptions
                    current: SettingsData.colorSource
                    onPicked: value => SettingsData.colorSource = value
                }

                SettingsRow {
                    visible: SettingsData.colorSource === "auto"
                    iconName: Theme.dmsColorsAvailable ? "check_circle" : "info"
                    iconColor: Theme.dmsColorsAvailable ? Theme.success : Theme.surfaceVariantText
                    title: Theme.dmsColorsAvailable ? I18n.tr("Using %1 dynamic colors.", "auto color source status when the shell is active, %1 is Dux Shell").arg("Dux Shell") : I18n.tr("%1 not detected, using the %2 preset.", "auto color source status when the shell is missing, %1 is Dux Shell, %2 is a preset name").arg("Dux Shell").arg(Theme.presetLabel(SettingsData.presetTheme))
                }

                SettingsRow {
                    visible: SettingsData.colorSource === "preset"
                    title: I18n.tr("Palette: %1", "selected preset palette name").arg(Theme.presetLabel(SettingsData.presetTheme))
                    keywords: I18n.tr("preset palette swatch colors", "settings search keywords, space separated, add synonyms in your language")

                    body: Flow {
                        width: parent.width
                        spacing: Theme.spacingS

                        Repeater {
                            model: Theme.presetNames()

                            Rectangle {
                                id: swatch
                                required property string modelData
                                readonly property bool active: SettingsData.presetTheme === modelData

                                width: Theme.avatarSize
                                height: Theme.avatarSize
                                radius: Theme.fullRadius(width, height)
                                color: Theme.presetColors(modelData).primary
                                border.color: active ? Theme.primary : Theme.outlineVariant
                                border.width: active ? Theme.outlineWidthFocused + Theme.outlineWidth : Theme.outlineWidth
                                Accessible.role: Accessible.RadioButton
                                Accessible.name: Theme.presetLabel(modelData)
                                Accessible.checked: active

                                StateLayer {
                                    stateColor: Theme.surfaceText
                                    cornerRadius: parent.radius
                                    onClicked: SettingsData.presetTheme = swatch.modelData
                                }
                            }
                        }
                    }
                }

                SettingsRow {
                    visible: SettingsData.colorSource === "custom"
                    clickable: true
                    iconName: "folder_open"
                    title: SettingsData.customThemeFile ? FilePaths.baseName(SettingsData.customThemeFile) : I18n.tr("No theme file selected", "custom theme empty state title")
                    keywords: I18n.tr("custom theme json file", "settings search keywords, space separated, add synonyms in your language")
                    subtitle: {
                        if (!SettingsData.customThemeFile)
                            return I18n.tr("Choose a JSON color theme file.", "custom theme hint when none selected");
                        if (Theme.customThemeLoaded)
                            return SettingsData.customThemeFile;
                        return I18n.tr("Could not read that file, expected a JSON color theme.", "custom theme error when file is invalid");
                    }
                    subtitleColor: (SettingsData.customThemeFile && !Theme.customThemeLoaded) ? Theme.error : Theme.surfaceVariantText
                    showChevron: true
                    onClicked: {
                        themePickerLoader.active = true;
                        themePickerLoader.item.open();
                    }
                }
            }

            SettingsCard {
                title: I18n.tr("Shape", "appearance settings section label")

                SettingsSliderRow {
                    text: I18n.tr("Radius strength", "global component corner rounding")
                    keywords: I18n.tr("corners rounding shape square", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("50 is the %1 default.", "radius strength slider description, %1 is Material").arg("Material")
                    minimumLabel: I18n.tr("Square", "radius strength slider label at zero")
                    value: SettingsData.radiusStrength
                    minimum: 0
                    maximum: 100
                    unit: ""
                    settingKey: "radiusStrength"
                    onSliderValueChanged: newValue => SettingsData.radiusStrength = newValue
                }
            }

            SettingsCard {
                title: I18n.tr("Density", "appearance settings section label")

                OptionGroupRow {
                    text: I18n.tr("Interface density", "interface density setting label")
                    keywords: I18n.tr("density compact dense spacious comfortable spacing padding rows", "settings search keywords, space separated, add synonyms in your language")
                    optionList: root.densityOptions
                    current: SettingsData.density
                    onPicked: value => SettingsData.setDensity(value)
                }
            }

            SettingsCard {
                title: I18n.tr("Typography", "appearance settings section label")

                OptionGroupRow {
                    text: I18n.tr("Font source", "font source setting label")
                    keywords: I18n.tr("font family typeface dms system qt", "settings search keywords, space separated, add synonyms in your language")
                    optionList: root.fontSourceOptions
                    current: SettingsData.fontSource
                    onPicked: value => SettingsData.fontSource = value
                }

                SettingsRow {
                    visible: SettingsData.fontSource === "auto" && !Theme.typography.followingDms
                    iconName: "info"
                    iconColor: Theme.surfaceVariantText
                    title: I18n.tr("%1 not detected, using %2.", "auto font source status when the shell is missing, %1 is Dux Shell, %2 is a font family").arg("Dux Shell").arg(Theme.fontFamily)
                }

                FontFamilyRow {
                    visible: !Theme.typography.followingDms && SettingsData.fontSource !== "system"
                    text: I18n.tr("Family", "font family dropdown label")
                    keywords: I18n.tr("font typeface", "settings search keywords, space separated, add synonyms in your language")
                    family: SettingsData.fontFamily
                    onFamilyPicked: name => SettingsData.fontFamily = name
                }

                FontFamilyRow {
                    visible: !Theme.typography.followingDms && SettingsData.fontSource !== "system"
                    text: I18n.tr("Monospace family", "monospace font family dropdown label")
                    keywords: I18n.tr("font typeface code mono", "settings search keywords, space separated, add synonyms in your language")
                    defaultFamily: Theme.defaultMonoFontFamily
                    family: SettingsData.monoFontFamily
                    onFamilyPicked: name => SettingsData.monoFontFamily = name
                }

                FontFamilyRow {
                    visible: !Theme.typography.followingDms && SettingsData.fontSource !== "system"
                    text: I18n.tr("Display family", "display font family dropdown label")
                    keywords: I18n.tr("font typeface headline title", "settings search keywords, space separated, add synonyms in your language")
                    defaultFamily: Theme.defaultDisplayFontFamily
                    family: SettingsData.displayFontFamily
                    onFamilyPicked: name => SettingsData.displayFontFamily = name
                }

                SettingsSliderRow {
                    visible: !Theme.typography.followingDms
                    text: I18n.tr("Weight", "font weight slider label")
                    keywords: I18n.tr("font bold typography", "settings search keywords, space separated, add synonyms in your language")
                    minimum: Font.Thin
                    maximum: Font.Black
                    step: 100
                    showStops: true
                    unit: ""
                    value: SettingsData.fontWeight
                    settingKey: "fontWeight"
                    onSliderValueChanged: newValue => SettingsData.fontWeight = newValue
                }

                SettingsSliderRow {
                    visible: !Theme.typography.followingDms
                    text: I18n.tr("Scale", "font scale slider label")
                    keywords: I18n.tr("font size text zoom typography", "settings search keywords, space separated, add synonyms in your language")
                    minimum: 75
                    maximum: 150
                    unit: "%"
                    value: Math.round(SettingsData.fontScale * 100)
                    settingKey: "fontScale"
                    onSliderValueChanged: newValue => SettingsData.fontScale = newValue / 100
                }
            }

            SettingsCard {
                title: I18n.tr("Windows", "appearance settings section label")

                SettingsRow {
                    title: I18n.tr("Window layout", "setting label choosing how the window draws its title area")
                    keywords: I18n.tr("title bar header handle hidden buttons chrome", "settings search keywords, space separated, add synonyms in your language")
                    subtitle: SettingsData.windowTitleBars ? "" : I18n.tr("Unavailable while compositor title bars are on", "window layout setting, disabled reason")
                    settingKey: "windowLayout"
                    enabled: SettingsData.windowTitleBars

                    body: DSettings.SettingsWindowLayoutPicker {
                        value: WindowLayout.normalize(SettingsData.windowLayout)
                        hiddenDescription: I18n.tr("No title area, close with Ctrl+Q", "window layout description; Ctrl+Q closes the window")
                        onChosen: value => SettingsData.windowLayout = value
                    }
                }

                // Unlike the local wrapper, this toggle is inverted against its key.
                DSettings.SettingsToggleRow {
                    text: I18n.tr("Compositor title bars", "toggle: the compositor decorates the window instead of the app")
                    keywords: I18n.tr("decorations csd ssd window header", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Applies once the window is reopened", "compositor title bars toggle description")
                    settingKey: "windowTitleBars"
                    checked: !SettingsData.windowTitleBars
                    onToggled: checked => SettingsData.windowTitleBars = !checked
                }

                SettingsSliderRow {
                    text: I18n.tr("Opacity", "window opacity slider label")
                    keywords: I18n.tr("transparency translucent glass see-through", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Lets the desktop show through the window. Text and controls stay solid.", "window opacity slider description")
                    minimum: 0
                    maximum: 100
                    unit: "%"
                    value: Math.round(SettingsData.floatingWindowTransparency * 100)
                    settingKey: "floatingWindowTransparency"
                    onSliderValueChanged: newValue => SettingsData.floatingWindowTransparency = newValue / 100
                }

                SettingsToggleRow {
                    text: I18n.tr("Foreground layers", "toggle keeping cards and panes solid over a see-through window")
                    keywords: I18n.tr("cards panes contrast glass", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Keeps cards and panes solid when the window is see-through.", "foreground layers toggle description")
                    settingKey: "floatingWindowForegroundLayers"
                }

                SettingsSliderRow {
                    text: I18n.tr("Layer opacity", "foreground layer opacity slider label")
                    enabled: SettingsData.floatingWindowForegroundLayers
                    minimum: 0
                    maximum: 100
                    unit: "%"
                    value: Math.round(SettingsData.floatingWindowForegroundTransparency * 100)
                    settingKey: "floatingWindowForegroundTransparency"
                    onSliderValueChanged: newValue => SettingsData.floatingWindowForegroundTransparency = newValue / 100
                }

                SettingsToggleRow {
                    visible: BlurService.available
                    text: I18n.tr("Background blur", "toggle asking the compositor to blur behind see-through windows")
                    keywords: I18n.tr("frosted glass compositor", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Blurs what shows through the window. Needs an opacity below 100%.", "background blur toggle description")
                    settingKey: "blurEnabled"
                }

                SettingsRow {
                    visible: BlurService.probed && !BlurService.available
                    title: I18n.tr("Background blur", "toggle asking the compositor to blur behind see-through windows")
                    subtitle: I18n.tr("Your compositor does not support background blur.", "hint shown instead of the background blur toggle")
                }
            }

            SettingsCard {
                title: I18n.tr("Motion", "appearance settings section label")

                OptionDropdownRow {
                    text: I18n.tr("Duration", "animation duration setting label")
                    keywords: I18n.tr("animation speed motion", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "motionDuration"
                    optionList: root.motionDurationOptions
                    current: SettingsData.motionDuration
                    onPicked: value => SettingsData.motionDuration = value
                }

                SettingsButtonGroupRow {
                    visible: !Theme.motionOff
                    text: I18n.tr("Spring", "spring bounce setting label")
                    keywords: I18n.tr("bounce animation motion", "settings search keywords, space separated, add synonyms in your language")
                    model: [I18n.tr("Smooth", "spring bounce option"), I18n.tr("Balanced", "spring bounce option"), I18n.tr("Playful", "spring bounce option")]
                    currentIndex: SettingsData.springBounce
                    onSelectionChanged: (index, selected) => {
                        if (selected)
                            SettingsData.springBounce = index;
                    }
                }

                SettingsToggleRow {
                    visible: !Theme.motionOff
                    text: I18n.tr("Ripple effects", "ripple effects toggle label")
                    keywords: I18n.tr("animation click feedback", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "enableRippleEffects"
                }

                SettingsToggleRow {
                    visible: !Theme.motionOff
                    text: I18n.tr("Reduce motion", "reduce motion toggle label")
                    keywords: I18n.tr("accessibility animation disable", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "reduceMotion"
                }
            }

            SettingsCard {
                title: I18n.tr("Focus ring", "appearance settings section label")

                SettingsToggleRow {
                    text: I18n.tr("Focus ring", "focus ring toggle label")
                    keywords: I18n.tr("keyboard outline accessibility", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "focusRingEnabled"
                }

                SettingsSliderRow {
                    text: I18n.tr("Thickness", "focus ring thickness slider label")
                    keywords: I18n.tr("focus ring width outline", "settings search keywords, space separated, add synonyms in your language")
                    enabled: SettingsData.focusRingEnabled
                    value: Math.round(SettingsData.focusRingWidth * 10)
                    minimum: 10
                    maximum: 40
                    step: 5
                    decimals: 1
                    unit: "px"
                    settingKey: "focusRingWidth"
                    onSliderValueChanged: newValue => SettingsData.focusRingWidth = newValue / 10
                }
            }

            Loader {
                id: themePickerLoader
                active: false
                sourceComponent: FileBrowserModal {
                    parentModal: root.hostWindow
                    bucket: "theme"
                    filters: ["*.json"]
                    onAccepted: paths => SettingsData.customThemeFile = paths[0]
                }
            }
        }
    }

    Component {
        id: behaviourPage
        SettingsPage {
            SettingsCard {
                title: I18n.tr("Open in terminal", "context menu entry opening a terminal")

                OptionDropdownRow {
                    text: I18n.tr("Terminal", "setting label for the terminal emulator")
                    keywords: I18n.tr("console emulator shell command line", "settings search keywords, space separated, add synonyms in your language")
                    description: SandboxService.sandboxed ? I18n.tr("Name the host terminal to launch.", "terminal setting description inside flatpak") : I18n.tr("Automatic uses %1.", "terminal setting description, %1 is an environment variable").arg("$TERMINAL")
                    optionList: root.terminalOptions
                    current: SettingsData.terminal
                    onPicked: value => SettingsData.terminal = value
                }
            }

            SettingsCard {
                title: I18n.tr("Open files", "behaviour settings section label for the file opener")

                OptionDropdownRow {
                    text: I18n.tr("Open files with", "file opener setting label")
                    keywords: I18n.tr("xdg-open handlr mimeo opener default application launch", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("%1 follows the handler on your %2.", "file opener setting description, %1 is a command, %2 is an environment variable").arg("xdg-open").arg("PATH")
                    optionList: root.openerOptions
                    current: SettingsData.opener
                    onPicked: value => SettingsData.opener = value
                }
            }

            SettingsCard {
                title: I18n.tr("Drag and drop", "behaviour settings section label")

                OptionDropdownRow {
                    text: I18n.tr("Dropping without a modifier", "drag default action setting label")
                    keywords: I18n.tr("drag drop copy move ask default action", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Ctrl copies, Alt asks.", "drag default action setting description")
                    optionList: root.dragOptions
                    current: SettingsData.dragAction
                    onPicked: value => SettingsData.dragAction = value
                }
            }

            SettingsCard {
                title: I18n.tr("Thumbnails", "capability row on the about page")

                SettingsToggleRow {
                    text: I18n.tr("Show thumbnails", "thumbnails toggle label")
                    keywords: I18n.tr("previews images video pdf", "settings search keywords, space separated, add synonyms in your language")
                    description: SandboxService.degraded("thumbnails") ? FilesFormat.featureUnavailable(SandboxService.reason("thumbnails")) : ""
                    settingKey: "thumbnails"
                }

                SettingsSliderRow {
                    text: I18n.tr("Skip images larger than", "thumbnail size cap slider label")
                    keywords: I18n.tr("thumbnail size limit cap megabytes", "settings search keywords, space separated, add synonyms in your language")
                    minimumLabel: I18n.tr("No limit", "thumbnail size cap slider label at zero")
                    enabled: SettingsData.thumbnails
                    minimum: 0
                    maximum: 1024
                    step: 16
                    unit: " MB"
                    value: SettingsData.thumbnailSizeLimitMb
                    settingKey: "thumbnailSizeLimitMb"
                    onSliderValueChanged: newValue => SettingsData.thumbnailSizeLimitMb = newValue
                }

                SettingsToggleRow {
                    text: I18n.tr("Thumbnails on network locations", "network thumbnails toggle label")
                    keywords: I18n.tr("remote sftp smb previews", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Downloads each file.", "network thumbnails toggle description")
                    enabled: SettingsData.thumbnails
                    settingKey: "networkThumbnails"
                }
            }

            SettingsCard {
                title: I18n.tr("Search in Files", "placeholder in the search field")

                SettingsToggleRow {
                    text: I18n.tr("Include hidden files", "search hidden files toggle label")
                    keywords: I18n.tr("search dotfiles recursive", "settings search keywords, space separated, add synonyms in your language")
                    settingKey: "searchHidden"
                }

                SettingsRow {
                    title: I18n.tr("Folders to skip", "search exclusions setting label")
                    keywords: I18n.tr("search exclude ignore", "settings search keywords, space separated, add synonyms in your language")
                    subtitle: I18n.tr("Names or paths, comma separated. Build and cache folders are skipped anyway.", "search exclusions setting description")

                    body: DTextField {
                        width: parent.width
                        outlined: true
                        text: SettingsData.searchExcludes.join(", ")
                        placeholderText: "Steam, ~/VirtualBox VMs"
                        onEditingFinished: {
                            const names = text.split(",").map(entry => entry.trim()).filter(entry => entry !== "");
                            const current = SettingsData.searchExcludes;
                            if (names.length !== current.length || names.some((name, index) => name !== current[index]))
                                SettingsData.searchExcludes = names;
                        }
                    }
                }
            }
        }
    }

    Component {
        id: devicesPage
        SettingsPage {
            SettingsCard {
                title: I18n.tr("Devices in the sidebar", "devices settings section label")

                SettingsToggleRow {
                    text: I18n.tr("Show devices", "devices setting label")
                    keywords: I18n.tr("drives usb volumes sidebar hide", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Mounted and removable drives.", "devices setting description")
                    settingKey: "showDevicesSection"
                }

                SettingsToggleRow {
                    text: I18n.tr("Show system partitions", "devices setting label")
                    keywords: I18n.tr("internal drives udisks home boot", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Such as a separate %1.", "devices setting description, %1 is a mount point").arg("/home")
                    enabled: SettingsData.showDevicesSection
                    settingKey: "showSystemPartitions"
                }

                SettingsToggleRow {
                    text: I18n.tr("Open unmounted drives on click", "devices setting label")
                    keywords: I18n.tr("mount usb removable sidebar", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Off only mounts.", "devices setting description")
                    enabled: SettingsData.showDevicesSection
                    settingKey: "mountOnClick"
                }
            }

            SettingsCard {
                title: I18n.tr("Network in the sidebar", "network settings section label")

                SettingsToggleRow {
                    text: I18n.tr("Show network", "network setting label")
                    keywords: I18n.tr("gvfs smb sftp remote servers sidebar hide", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Mounted network locations and Connect to Server.", "network setting description")
                    settingKey: "showNetworkSection"
                }

                SettingsToggleRow {
                    text: I18n.tr("Show unmounted network mounts", "network setting label")
                    keywords: I18n.tr("fstab cifs nfs sshfs automount sidebar hide", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Network entries in %1 that are not mounted.", "network setting description, %1 is a file path").arg("/etc/fstab")
                    enabled: SettingsData.showNetworkSection
                    settingKey: "showUnmountedNetworkMounts"
                }
            }

            SettingsCard {
                title: I18n.tr("Games in the sidebar", "games settings section label")

                SettingsToggleRow {
                    text: I18n.tr("Show games", "games setting label")
                    keywords: I18n.tr("steam heroic lutris proton games sidebar hide", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Only launchers with an installed game are listed.", "games setting description")
                    settingKey: "showGamesSidebar"
                }

                SettingsToggleRow {
                    text: "Steam"
                    keywords: I18n.tr("steam proton valve", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Libraries and %1 prefixes.", "steam games setting description, %1 is Proton").arg("Proton")
                    enabled: SettingsData.showGamesSidebar
                    settingKey: "showSteamGames"
                }

                SettingsToggleRow {
                    text: "Heroic"
                    keywords: I18n.tr("heroic epic gog amazon", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Games and prefixes %1 installed.", "games setting description, %1 is a game launcher name").arg("Heroic")
                    enabled: SettingsData.showGamesSidebar
                    settingKey: "showHeroicGames"
                }

                SettingsToggleRow {
                    text: "Lutris"
                    keywords: I18n.tr("lutris wine prefix", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Games and prefixes %1 installed.", "games setting description, %1 is a game launcher name").arg("Lutris")
                    enabled: SettingsData.showGamesSidebar
                    settingKey: "showLutrisGames"
                }

                SettingsToggleRow {
                    text: I18n.tr("Settings folders", "games setting label hiding the launcher config folders")
                    keywords: I18n.tr("config folder launcher wine prefix", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Each launcher's own configuration folder.", "games setting description for the settings folders")
                    enabled: SettingsData.showGamesSidebar
                    settingKey: "showGameSettingsFolders"
                }

                SettingsToggleRow {
                    text: I18n.tr("Prefixes", "games setting label hiding wine prefixes")
                    keywords: I18n.tr("wine prefix proton compatdata", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("The %1 prefix of each game.", "games setting description for the wine prefixes, %1 is Wine").arg("Wine")
                    enabled: SettingsData.showGamesSidebar
                    settingKey: "showGamePrefixes"
                }

                SettingsToggleRow {
                    text: I18n.tr("Games folders", "games setting label hiding the folders holding the games")
                    keywords: I18n.tr("games library steamapps common", "settings search keywords, space separated, add synonyms in your language")
                    description: I18n.tr("Where the launcher keeps the games.", "games setting description for the games folders")
                    enabled: SettingsData.showGamesSidebar
                    settingKey: "showGameFolders"
                }
            }

            SettingsRow {
                visible: !SandboxService.available("devices")
                iconName: "info"
                iconColor: Theme.surfaceVariantText
                title: FilesFormat.featureUnavailable(SandboxService.reason("devices"))
            }
        }
    }

    Component {
        id: contextMenuPage
        SettingsPage {
            FileContextMenu {
                id: catalogSource
                visible: false
                selectionCount: 1
                hasDirectory: true
                hasClipboard: true
                extractable: true
            }

            SettingsCard {
                title: I18n.tr("File and folder menu", "context menu settings section label for the item right-click menu")

                Repeater {
                    model: catalogSource.itemRows.filter(row => row.id !== "separator" && (FileActions.available(row.id, "folder") || FileActions.available(row.id, "recent") || FileActions.available(row.id, "results")))

                    SettingsToggleRow {
                        required property var modelData
                        text: modelData.label
                        iconName: modelData.icon
                        keywords: I18n.tr("context menu hide show right click", "settings search keywords, space separated, add synonyms in your language")
                        checked: !SettingsData.hiddenContextMenuItems.includes("item:" + modelData.id)
                        onToggled: checked => root.setContextMenuItemHidden("item", modelData.id, !checked)
                    }
                }
            }

            SettingsCard {
                title: I18n.tr("Empty area menu", "context menu settings section label for the folder background right-click menu")

                Repeater {
                    model: catalogSource.backgroundRows.filter(row => row.id !== "separator" && FileActions.available(row.id, "folder"))

                    SettingsToggleRow {
                        required property var modelData
                        text: modelData.label
                        iconName: modelData.icon
                        keywords: I18n.tr("context menu hide show right click", "settings search keywords, space separated, add synonyms in your language")
                        checked: !SettingsData.hiddenContextMenuItems.includes("background:" + modelData.id)
                        onToggled: checked => root.setContextMenuItemHidden("background", modelData.id, !checked)
                    }
                }
            }
        }
    }

    Component {
        id: aboutPage
        SettingsAboutPage {}
    }
}
