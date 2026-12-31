pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser

Item {
    id: chips

    property string scope: "folder"
    property var types: []
    property string modified: ""
    property string size: ""
    property bool includeHidden: SettingsData.searchHidden
    property bool includeIgnored: false
    property bool fuzzy: false
    property bool contents: false
    property bool contentsAvailable: false
    property bool regex: false
    property bool direct: false

    property bool menuOpen: false
    readonly property var filterState: ({
            "scope": scope,
            "types": types,
            "modified": modified,
            "size": size,
            "includeHidden": includeHidden,
            "includeIgnored": includeIgnored,
            "fuzzy": fuzzy,
            "contents": contents && contentsAvailable,
            "regex": regex,
            "direct": direct
        })
    readonly property int menuFilterCount: [modified !== "", size !== "", includeHidden, includeIgnored, fuzzy, contents && contentsAvailable, regex, direct].filter(active => active).length
    readonly property var toggles: [
        {
            "key": "fuzzy",
            "icon": "blur_on",
            "label": I18n.tr("Fuzzy", "search chip also matching names whose letters appear in order")
        },
        {
            "key": "regex",
            "icon": "regular_expression",
            "label": I18n.tr("Regex", "search chip treating the query as a regular expression")
        },
        {
            "key": "contents",
            "icon": "find_in_page",
            "label": I18n.tr("Contents", "search chip matching the text inside indexed files")
        },
        {
            "key": "includeHidden",
            "icon": "visibility",
            "label": I18n.tr("Show hidden files", "menu entry listing dot files")
        },
        {
            "key": "includeIgnored",
            "icon": "rule_folder",
            "label": I18n.tr("Include ignored", "search chip walking gitignored entries and heavy folders too")
        },
        {
            "key": "direct",
            "icon": "hard_drive",
            "label": I18n.tr("Search the disk", "search chip bypassing the danksearch index and walking the folder")
        }
    ]

    signal changed

    function reset() {
        scope = "folder";
        types = [];
        modified = "";
        size = "";
        contents = false;
    }

    function focusFirst() {
        scopeChips.requestFocus(false);
    }

    function indexOf(entries, value) {
        return Math.max(0, entries.findIndex(entry => entry.value === value));
    }

    function labelOf(entries, value) {
        return value === "" ? "" : entries[indexOf(entries, value)].label;
    }

    function pick(menu, key, value) {
        menu.close();
        chips[key] = value;
        changed();
    }

    function toggle(key) {
        if (key === "includeHidden")
            SettingsData.searchHidden = !SettingsData.searchHidden;
        else
            chips[key] = !chips[key];
        changed();
    }

    onScopeChanged: scopeChips.currentIndex = indexOf(SearchFilters.scopes, scope)

    implicitHeight: filterChip.height
    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true

    DFlickable {
        id: strip

        readonly property real overflow: Math.max(0, contentWidth - width)
        readonly property bool mirrored: I18n.isRtl
        property real scrolled: 0

        function fromStart(position) {
            return mirrored ? overflow - position : position;
        }

        function place() {
            contentX = fromStart(Math.min(overflow, scrolled));
        }

        function scrollTo(position) {
            scrolled = fromStart(Math.max(0, Math.min(overflow, position)));
            place();
        }

        function revealFocused() {
            const item = Window.activeFocusItem;
            if (!item?.visualFocus || !ItemTree.isInside(item, chipRow))
                return;
            const start = item.mapToItem(chipRow, 0, 0).x;
            const furthest = Math.max(0, start - fadeLength);
            const nearest = Math.min(overflow, start + item.width + fadeLength - width);
            scrollTo(Math.max(nearest, Math.min(furthest, contentX)));
        }

        anchors.left: parent.left
        width: Math.min(chipRow.width, chips.width - filterChip.width - Theme.spacingS)
        height: parent.height
        contentWidth: chipRow.width
        contentHeight: height
        horizontal: true
        showScrollBar: false
        wheelEnabled: false
        clip: true
        layer.enabled: overflow > 0 && GraphicsInfo.api !== GraphicsInfo.Software
        layer.effect: DSideFade {
            view: strip
        }
        onContentXChanged: {
            if (moving)
                scrolled = fromStart(contentX);
        }
        onMirroredChanged: place()
        onOverflowChanged: {
            place();
            Qt.callLater(revealFocused);
        }

        WheelHandler {
            enabled: strip.overflow > 0
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const vertical = strip.mirrored ? -event.angleDelta.y : event.angleDelta.y;
                strip.scrollTo(strip.contentX - (vertical || event.angleDelta.x));
            }
        }

        Connections {
            target: strip.Window.window

            function onActiveFocusItemChanged() {
                strip.revealFocused();
            }
        }

        Row {
            id: chipRow

            spacing: Theme.spacingS

            DFilterChips {
                id: scopeChips

                width: singleRowWidth
                model: SearchFilters.scopes
                currentIndex: chips.indexOf(SearchFilters.scopes, chips.scope)
                showCounts: false
                onSelectionChanged: index => {
                    chips.scope = SearchFilters.scopes[index].value;
                    chips.changed();
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dividerWidth
                height: Theme.iconSizeSmall
                color: Theme.outlineVariant
            }

            DFilterChips {
                width: singleRowWidth
                model: SearchFilters.types
                multiSelect: true
                selectedValues: chips.types
                showCounts: false
                onSelectionToggled: (index, selected) => {
                    const value = SearchFilters.types[index].value;
                    chips.types = selected ? chips.types.concat([value]) : chips.types.filter(entry => entry !== value);
                    chips.changed();
                }
            }
        }
    }

    DFilterChips {
        id: filterChip

        anchors.left: strip.right
        anchors.leftMargin: Theme.spacingS
        width: singleRowWidth
        model: [
            {
                "value": "filters",
                "icon": "tune",
                "label": I18n.tr("Filters", "search chip opening the menu with the date, size and matching filters"),
                "count": chips.menuFilterCount,
                "opensMenu": true
            }
        ]
        multiSelect: true
        showCheck: false
        selectedValues: chips.menuFilterCount > 0 ? ["filters"] : []
        onSelectionToggled: filterMenu.visible ? filterMenu.close() : filterMenu.open()
    }

    DMenu {
        id: filterMenu

        x: Math.max(0, I18n.isRtl ? filterChip.x : filterChip.x + filterChip.width - width)
        y: filterChip.height + Theme.spacingXS
        onAboutToShow: chips.menuOpen = true
        onAboutToHide: chips.menuOpen = false

        DMenuItem {
            id: modifiedRow

            text: FileColumns.label("modified")
            iconName: "schedule"
            shortcutText: chips.labelOf(SearchFilters.modified, chips.modified)
            submenu: true
            onClicked: filterMenu.openSubmenu(modifiedMenu, modifiedRow)
        }

        DMenuItem {
            id: sizeRow

            text: FileColumns.label("size")
            iconName: "straighten"
            shortcutText: chips.labelOf(SearchFilters.sizes, chips.size)
            submenu: true
            onClicked: filterMenu.openSubmenu(sizeMenu, sizeRow)
        }

        DMenuDivider {}

        Repeater {
            model: chips.toggles

            DMenuItem {
                required property var modelData

                visible: modelData.key !== "contents" || chips.contentsAvailable
                text: modelData.label
                iconName: modelData.icon
                checkable: true
                checked: chips[modelData.key]
                Accessible.role: Accessible.CheckBox
                onClicked: chips.toggle(modelData.key)
            }
        }
    }

    component ChoiceMenu: DMenu {
        id: choiceMenu

        required property string key
        required property var choices

        Repeater {
            model: choiceMenu.choices

            DMenuItem {
                required property var modelData

                text: modelData.label
                checkable: true
                checked: chips[choiceMenu.key] === modelData.value
                Accessible.role: Accessible.RadioButton
                onClicked: chips.pick(choiceMenu, choiceMenu.key, modelData.value)
            }
        }
    }

    ChoiceMenu {
        id: modifiedMenu

        key: "modified"
        choices: SearchFilters.modified
    }

    ChoiceMenu {
        id: sizeMenu

        key: "size"
        choices: SearchFilters.sizes
    }
}
