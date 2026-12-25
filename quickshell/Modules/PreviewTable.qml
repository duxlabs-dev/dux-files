pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Common/PreviewView.js" as PreviewView

Item {
    id: root

    property string path: ""
    property string mime: ""
    property int revision: 0
    property var files: DirectoryService

    property bool loading: false
    property string errorText: ""
    property bool sourceToggle: false
    property var sheets: []
    property int activeSheet: 0
    property var columns: []
    property var rawRows: []
    property var displayRows: []
    property int rowOffset: 0
    property int totalRows: 0
    property bool hasMore: false
    property int sortCol: -1
    property bool sortDesc: false
    property int requestId: 0
    property bool scanCapped: false
    property bool allSelected: false

    readonly property var headerNames: columns.map((column, index) => column.name || I18n.tr("Column %1", "table header when the column has no name, %1 is its position").arg(index + 1))
    readonly property string copiedNotice: I18n.tr("Copied", "toast after copying files")
    readonly property int pageSize: 500
    readonly property real colWidth: 160
    readonly property real indexWidth: 56
    readonly property real headerHeight: 34
    readonly property real rowHeight: 30
    readonly property real tableWidth: Math.max(width, columns.length * colWidth + indexWidth)

    function clearFile() {
        sourceToggle = false;
        sheets = [];
        activeSheet = 0;
        columns = [];
        rawRows = [];
        displayRows = [];
        rowOffset = 0;
        totalRows = 0;
        hasMore = false;
        scanCapped = false;
        sortCol = -1;
        sortDesc = false;
    }

    function load(sheetIdx, offset, keepView) {
        const req = ++requestId;
        allSelected = false;
        if (path === "") {
            loading = false;
            errorText = "";
            clearFile();
            return;
        }
        loading = true;
        errorText = "";
        files.previewRich(path, {
            "mime": mime,
            "sheet": sheetIdx,
            "offset": Math.max(0, offset),
            "limit": pageSize
        }, result => {
            if (!root || req !== root.requestId)
                return;
            root.loading = false;
            if (result.error || !result.table) {
                root.errorText = result.error ?? I18n.tr("This file could not be opened", "large preview placeholder");
                root.clearFile();
                return;
            }
            const t = result.table;
            const keep = keepView === true && (t.columns ?? []).length === root.columns.length;
            const scrollX = rowList.contentX;
            const scrollY = rowList.contentY - rowList.originY;
            root.sourceToggle = result.sourceToggle === true;
            root.sheets = t.sheets ?? [];
            root.activeSheet = t.activeSheet ?? 0;
            root.columns = t.columns ?? [];
            root.rawRows = t.rows ?? [];
            root.rowOffset = t.rowOffset ?? 0;
            root.totalRows = t.totalRows ?? root.rawRows.length;
            root.hasMore = t.hasMore === true;
            root.scanCapped = t.scanCapped === true;
            if (!keep) {
                root.sortCol = -1;
                root.sortDesc = false;
            }
            root.applySort();
            rowList.positionViewAtBeginning();
            rowList.contentX = keep ? scrollX : 0;
            if (keep) {
                rowList.forceLayout();
                rowList.contentY = Math.max(rowList.originY, Math.min(rowList.maximumContentY, rowList.originY + scrollY));
            }
        });
    }

    function selectSheet(idx) {
        if (idx >= 0 && idx < sheets.length && idx !== activeSheet)
            load(idx, 0);
    }

    function stepSheet(delta) {
        if (sheets.length <= 1)
            return;
        const next = (activeSheet + delta + sheets.length) % sheets.length;
        load(next, 0);
    }

    function sortBy(colIdx) {
        if (sortCol === colIdx)
            sortDesc = !sortDesc;
        else {
            sortCol = colIdx;
            sortDesc = false;
        }
        applySort();
    }

    function applySort() {
        const colIdx = sortCol;
        if (colIdx < 0) {
            displayRows = rawRows;
            return;
        }
        const numeric = columns[colIdx]?.numeric === true;
        const copy = rawRows.slice();
        copy.sort((a, b) => {
            const va = String(a[colIdx] ?? "").trim();
            const vb = String(b[colIdx] ?? "").trim();
            if (va === "" && vb === "")
                return 0;
            if (va === "")
                return 1;
            if (vb === "")
                return -1;
            let cmp = 0;
            if (numeric) {
                const na = Number(va);
                const nb = Number(vb);
                if (!Number.isNaN(na) && !Number.isNaN(nb))
                    cmp = na - nb;
                else
                    cmp = va.localeCompare(vb);
            } else {
                cmp = va.localeCompare(vb, undefined, {
                    "sensitivity": "base"
                });
            }
            return sortDesc ? -cmp : cmp;
        });
        displayRows = copy;
    }

    function prevRows() {
        if (rowOffset > 0)
            load(activeSheet, Math.max(0, rowOffset - pageSize));
    }

    function nextRows() {
        if (hasMore)
            load(activeSheet, rowOffset + Math.max(1, rawRows.length));
    }

    function scrollPage(direction) {
        rowList.contentY = Math.max(rowList.originY, Math.min(rowList.maximumContentY, rowList.contentY + direction * rowList.height * 0.85));
    }

    function scrollStep(direction) {
        rowList.stopMomentum();
        rowList.contentY = Math.max(rowList.originY, Math.min(rowList.maximumContentY, rowList.contentY + direction * rowHeight * 2));
    }

    function selectAll() {
        if (displayRows.length > 0)
            allSelected = true;
    }

    function copyAllText() {
        PreviewHooks.copyText(PreviewView.tableToTSV(headerNames, displayRows), copiedNotice);
    }

    function copySelectionOrAll() {
        copyAllText();
    }

    function openMenu(source, pointX, pointY, row, column) {
        const rows = [];
        const cell = String(row?.[column] ?? "");
        if (cell !== "")
            rows.push({
                "label": I18n.tr("Copy cell", "context menu entry copying the table cell under the pointer"),
                "icon": "content_copy",
                "action": () => PreviewHooks.copyText(cell, root.copiedNotice)
            });
        if (row)
            rows.push({
                "label": I18n.tr("Copy row", "context menu entry copying the table row under the pointer as tab-separated text"),
                "icon": "table_rows",
                "action": () => PreviewHooks.copyText(PreviewView.rowToTSV(row), root.copiedNotice)
            });
        if (rows.length > 0)
            rows.push({
                "separator": true
            });
        rows.push(ctxMenu.selectAllRow(root));
        rows.push({
            "label": I18n.tr("Copy table", "context menu entry copying the table under the pointer as tab-separated text"),
            "icon": "table_chart",
            "action": () => root.copyAllText()
        });
        ctxMenu.present(source, pointX, pointY, rows);
    }

    onPathChanged: reloadTimer.restart()
    onMimeChanged: reloadTimer.restart()
    onRevisionChanged: load(activeSheet, rowOffset, !loading)

    PreviewMenu {
        id: ctxMenu
    }

    Timer {
        id: reloadTimer

        interval: 0
        onTriggered: root.load(0, 0)
    }

    DFlickable {
        id: sheetTabs

        visible: root.sheets.length > 1
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: visible ? Theme.buttonHeightXS + Theme.spacingXS : 0
        contentWidth: sheetRow.implicitWidth
        contentHeight: height
        horizontal: true
        showScrollBar: false
        fadeEdges: false
        clip: true

        Row {
            id: sheetRow

            spacing: Theme.spacingXS
            anchors.verticalCenter: parent.verticalCenter

            Repeater {
                model: root.sheets

                Rectangle {
                    id: tabPill

                    required property var modelData
                    required property int index

                    readonly property bool selected: index === root.activeSheet

                    height: Theme.buttonHeightXXS
                    width: tabLabel.implicitWidth + Theme.spacingM * 2
                    radius: Theme.cornerRadiusS
                    color: selected ? Theme.primaryContainer : (tabMouse.containsMouse ? Theme.surfaceContainerHigh : Theme.surfaceContainer)

                    StyledText {
                        id: tabLabel

                        anchors.centerIn: parent
                        text: tabPill.modelData.name || I18n.tr("Sheet %1", "spreadsheet tab label when the sheet has no name, %1 is its position").arg(tabPill.index + 1)
                        color: tabPill.selected ? Theme.onPrimaryContainer : Theme.surfaceText
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: tabPill.selected ? Theme.fontWeightMedium : Theme.fontWeight
                    }

                    MouseArea {
                        id: tabMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectSheet(tabPill.index)
                    }
                }
            }
        }
    }

    DListView {
        id: rowList

        anchors.top: sheetTabs.visible ? sheetTabs.bottom : parent.top
        anchors.topMargin: sheetTabs.visible ? Theme.spacingS : 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: footerBar.visible ? footerBar.top : parent.bottom
        anchors.bottomMargin: footerBar.visible ? Theme.spacingS : 0
        clip: true
        visible: !root.loading && root.errorText === ""
        model: root.displayRows
        contentWidth: root.tableWidth
        sidewaysTarget: rowList
        flickableDirection: root.tableWidth > width ? Flickable.HorizontalAndVerticalFlick : Flickable.VerticalFlick
        headerPositioning: ListView.OverlayHeader

        ScrollBar.horizontal: DHorizontalScrollbar {
            targetFlickable: rowList
        }

        header: Rectangle {
            id: headerBg

            z: 2
            width: root.tableWidth
            height: root.headerHeight
            color: Theme.surfaceContainerHigh
            radius: Theme.cornerRadiusS

            Row {
                anchors.fill: parent

                StyledText {
                    width: root.indexWidth
                    height: root.headerHeight
                    text: "#"
                    color: Theme.surfaceVariantText
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }

                Repeater {
                    model: root.columns

                    Rectangle {
                        id: colHeader

                        required property var modelData
                        required property int index

                        width: root.colWidth
                        height: root.headerHeight
                        color: hdrMouse.containsMouse ? Theme.surfaceContainer : "transparent"

                        StyledText {
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spacingS
                            anchors.rightMargin: Theme.spacingS
                            text: {
                                const name = root.headerNames[colHeader.index] ?? "";
                                if (root.sortCol !== colHeader.index)
                                    return name;
                                return name + (root.sortDesc ? " ↓" : " ↑");
                            }
                            color: root.sortCol === colHeader.index ? Theme.primary : Theme.surfaceText
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Theme.fontWeightMedium
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: hdrMouse

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.sortBy(colHeader.index)
                        }
                    }
                }
            }
        }

        delegate: Rectangle {
            id: dataRow

            required property var modelData
            required property int index

            width: root.tableWidth
            height: root.rowHeight
            color: root.allSelected ? Theme.primaryContainer : index % 2 === 1 ? Theme.surfaceContainer : "transparent"

            Row {
                anchors.fill: parent

                StyledText {
                    width: root.indexWidth
                    height: root.rowHeight
                    text: String(root.rowOffset + dataRow.index + 1)
                    color: Theme.surfaceVariantText
                    font.pixelSize: Theme.fontSizeSmall
                    font.family: Theme.defaultMonoFontFamily
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }

                Repeater {
                    model: dataRow.modelData ?? []

                    StyledText {
                        required property string modelData
                        required property int index

                        width: root.colWidth
                        height: root.rowHeight
                        leftPadding: Theme.spacingS
                        rightPadding: Theme.spacingS
                        text: modelData
                        color: root.allSelected ? Theme.onPrimaryContainer : Theme.surfaceText
                        font.pixelSize: Theme.fontSizeSmall
                        horizontalAlignment: (root.columns[index]?.numeric === true) ? Text.AlignRight : Text.AlignLeft
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onPressed: mouse => {
                    if (mouse.button !== Qt.RightButton) {
                        root.allSelected = false;
                        mouse.accepted = false;
                        return;
                    }
                    root.openMenu(dataRow, mouse.x, mouse.y, dataRow.modelData, Math.floor((mouse.x - root.indexWidth) / root.colWidth));
                }
            }
        }
    }

    RowLayout {
        id: footerBar

        visible: root.rowOffset > 0 || root.hasMore || root.totalRows > 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: Theme.spacingS

        DActionButton {
            visible: root.rowOffset > 0 || root.hasMore
            iconName: "chevron_left"
            enabled: root.rowOffset > 0
            tooltipText: I18n.tr("Previous rows", "tooltip on button showing previous rows in table preview")
            onClicked: root.prevRows()
        }

        StyledText {
            Layout.fillWidth: true
            text: (root.scanCapped
                ? I18n.tr("Rows %1–%2 of %3+ · %4 columns", "table preview status line when the file has more rows than the preview reads, %3 is the number of rows read")
                : I18n.tr("Rows %1–%2 of %3 · %4 columns", "table preview status line"))
                .arg(root.totalRows === 0 ? 0 : root.rowOffset + 1)
                .arg(root.rowOffset + root.displayRows.length)
                .arg(root.totalRows)
                .arg(root.columns.length)
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        DActionButton {
            visible: root.rowOffset > 0 || root.hasMore
            iconName: "chevron_right"
            enabled: root.hasMore
            tooltipText: I18n.tr("Next rows", "tooltip on button showing next rows in table preview")
            onClicked: root.nextRows()
        }
    }

    StyledText {
        anchors.centerIn: parent
        visible: root.errorText !== ""
        text: root.errorText
        color: Theme.surfaceVariantText
        font.pixelSize: Theme.fontSizeMedium
    }
}
