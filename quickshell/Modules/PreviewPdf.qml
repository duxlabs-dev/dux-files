pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Pdf
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Common/PreviewView.js" as PreviewView

Item {
    id: root

    property url source: ""
    property int revision: 0
    property bool reloading: false
    property int restorePage: -1
    property real zoom: 1
    property real angle: 0
    property real fitScale: 1
    property bool outlineOpen: false
    property string searchQuery: ""

    readonly property int status: document.status
    readonly property bool ready: document.status === PdfDocument.Ready
    readonly property bool failed: document.status === PdfDocument.Error
    readonly property int pageCount: document.pageCount
    readonly property int currentPage: view.currentPage
    property var outlineItems: []
    readonly property bool hasOutline: outlineItems.length > 0
    readonly property int matchCount: view.searchModel ? view.searchModel.count : 0
    readonly property int currentMatch: view.searchModel ? view.searchModel.currentResult : -1
    readonly property string selectedText: PreviewView.cleanSelectedText(view.selectedText)
    readonly property int copyMaxChars: 2 * 1024 * 1024
    readonly property int copyPagesPerTurn: 20
    property int copyRun: 0

    function rebuildOutline() {
        const items = [];
        const collect = (parent, depth) => {
            const count = parent ? bookmarks.rowCount(parent) : bookmarks.rowCount();
            for (let row = 0; row < count && items.length < 2000; row++) {
                const idx = parent ? bookmarks.index(row, 0, parent) : bookmarks.index(row, 0);
                items.push({
                    "title": String(bookmarks.data(idx, Qt.UserRole) ?? ""),
                    "page": Number(bookmarks.data(idx, Qt.UserRole + 2) ?? 0),
                    "level": depth
                });
                if (depth < 16)
                    collect(idx, depth + 1);
            }
        };
        collect(null, 0);
        outlineItems = items;
    }

    function applyView() {
        if (document.status !== PdfDocument.Ready || viewHost.width < 2 || viewHost.height < 2)
            return;
        view.scaleToPage(viewHost.width, viewHost.height);
        fitScale = view.renderScale;
        view.renderScale = fitScale * zoom;
        view.pageRotation = angle;
    }

    function goToPage(page) {
        if (document.status !== PdfDocument.Ready || document.pageCount <= 0)
            return;
        const clamped = Math.max(0, Math.min(document.pageCount - 1, page));
        view.goToPage(clamped);
    }

    function stepPage(delta) {
        goToPage(currentPage + delta);
    }

    function scrollPage(direction) {
        stepPage(direction);
    }

    function firstPage() {
        goToPage(0);
    }

    function lastPage() {
        goToPage(document.pageCount - 1);
    }

    function searchNext() {
        if (matchCount > 0)
            view.searchForward();
    }

    function searchPrev() {
        if (matchCount > 0)
            view.searchBack();
    }

    // PdfMultiPageView keeps one selection per page delegate and exposes none of them.
    function pageSelections() {
        const found = [];
        const visit = (item, depth) => {
            if (!item || depth > 5)
                return;
            if (item.selection && typeof item.selection.clear === "function")
                found.push(item.selection);
            for (const child of item.children ?? [])
                visit(child, depth + 1);
            if (item.contentItem)
                visit(item.contentItem, depth + 1);
        };
        visit(view, 0);
        return found;
    }

    function clearSelection() {
        for (const selection of pageSelections())
            selection.clear();
    }

    function selectAll() {
        if (ready)
            view.selectAll();
    }

    function pageText(page) {
        extractor.page = page;
        extractor.selectAll();
        const text = PreviewView.cleanSelectedText(extractor.text);
        extractor.clear();
        return text;
    }

    function copyPageText() {
        if (!ready)
            return;
        if (!PreviewHooks.copyText(pageText(currentPage), I18n.tr("Copied", "toast after copying files")))
            ToastService.info(I18n.tr("This page has no text to copy", "toast when copying the text of a scanned or image-only PDF page"));
    }

    // Reads a few pages per turn so a long document does not freeze the window.
    function copyAllPages() {
        if (!ready)
            return;
        const run = ++copyRun;
        const parts = [];
        let size = 0;
        let page = 0;
        const step = () => {
            if (!root || run !== root.copyRun)
                return;
            const stop = Math.min(root.pageCount, page + root.copyPagesPerTurn);
            for (; page < stop && size < root.copyMaxChars; page++) {
                const text = root.pageText(page);
                if (text === "")
                    continue;
                parts.push(text);
                size += text.length;
            }
            if (page < root.pageCount && size < root.copyMaxChars) {
                Qt.callLater(step);
                return;
            }
            const notice = page < root.pageCount ? I18n.tr("Copied the beginning of the text", "toast after copying a previewed text file too large to copy whole") : I18n.tr("Copied all text", "toast after copying the whole text of a previewed file");
            if (!PreviewHooks.copyText(parts.join("\n\n"), notice))
                ToastService.info(I18n.tr("This document has no text to copy", "toast when copying the text of a scanned or image-only PDF"));
        };
        step();
    }

    function copySelectionOrAll() {
        if (!PreviewHooks.copyText(selectedText, I18n.tr("Copied", "toast after copying files")))
            copyPageText();
    }

    function openMenu(source, pointX, pointY) {
        if (!ready)
            return;
        const rows = ctxMenu.contextRows({
            "selection": selectedText
        });
        if (selectedText !== "")
            rows.push({
                "label": I18n.tr("Clear selection", "context menu entry dropping the text selection in a previewed PDF"),
                "icon": "deselect",
                "action": () => root.clearSelection()
            });
        rows.push(ctxMenu.selectAllRow(root));
        rows.push({
            "separator": true
        });
        rows.push({
            "label": I18n.tr("Copy page text", "context menu entry copying the text of the PDF page on screen"),
            "icon": "description",
            "action": () => root.copyPageText()
        });
        if (pageCount > 1)
            rows.push({
                "label": I18n.tr("Copy all pages", "context menu entry copying the text of every page of a PDF"),
                "icon": "library_books",
                "action": () => root.copyAllPages()
            });
        ctxMenu.present(source, pointX, pointY, rows);
    }

    onRevisionChanged: {
        if (document.status !== PdfDocument.Ready && document.status !== PdfDocument.Error)
            return;
        restorePage = currentPage;
        reloading = true;
        reloading = false;
    }
    onSourceChanged: {
        restorePage = -1;
        copyRun++;
    }
    onZoomChanged: applyView()
    onAngleChanged: applyView()
    onWidthChanged: applyView()
    onHeightChanged: applyView()

    PdfDocument {
        id: document

        source: root.reloading ? "" : root.source
    }

    PdfSelection {
        id: extractor

        visible: false
        document: document
    }

    PreviewMenu {
        id: ctxMenu
    }

    PdfBookmarkModel {
        id: bookmarks

        document: document
    }

    Connections {
        function onModelReset() {
            root.rebuildOutline();
        }

        function onRowsInserted() {
            root.rebuildOutline();
        }

        function onRowsRemoved() {
            root.rebuildOutline();
        }

        target: bookmarks
    }

    PreviewOutline {
        id: outlinePanel

        visible: root.outlineOpen && root.hasOutline
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        maximumWidth: 260
        items: root.outlineItems
        isCurrent: item => item.page === root.currentPage
        onActivated: (index, item) => root.goToPage(item.page)
    }

    Item {
        id: viewHost

        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: outlinePanel.visible ? outlinePanel.right : parent.left
        anchors.leftMargin: outlinePanel.visible ? Theme.spacingS : 0
        anchors.right: parent.right

        onWidthChanged: root.applyView()
        onHeightChanged: root.applyView()

        PdfMultiPageView {
            id: view

            anchors.fill: parent
            document: document
            searchString: root.searchQuery
            focus: false
            activeFocusOnTab: false
        }

        // Qt only drops a page selection on a touch tap; a plain click should too.
        TapHandler {
            acceptedButtons: Qt.LeftButton
            gesturePolicy: TapHandler.DragThreshold
            grabPermissions: PointerHandler.ApprovesTakeOverByAnything
            onTapped: {
                if (root.selectedText !== "")
                    Qt.callLater(root.clearSelection);
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onPressed: mouse => root.openMenu(viewHost, mouse.x, mouse.y)
        }
    }

    Connections {
        target: document

        function onStatusChanged() {
            root.applyView();
            if (document.status === PdfDocument.Ready && root.restorePage >= 0) {
                const page = root.restorePage;
                root.restorePage = -1;
                root.goToPage(page);
            }
        }
    }
}
