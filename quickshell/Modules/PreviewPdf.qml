pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Pdf
import qs.Common
import qs.DCommon.Widgets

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

    function copySelection() {
        view.copySelectionToClipboard();
    }

    onRevisionChanged: {
        if (document.status !== PdfDocument.Ready && document.status !== PdfDocument.Error)
            return;
        restorePage = currentPage;
        reloading = true;
        reloading = false;
    }
    onSourceChanged: restorePage = -1
    onZoomChanged: applyView()
    onAngleChanged: applyView()
    onWidthChanged: applyView()
    onHeightChanged: applyView()

    PdfDocument {
        id: document

        source: root.reloading ? "" : root.source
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
