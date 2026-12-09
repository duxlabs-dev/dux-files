pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Pdf
import qs.Common
import qs.DCommon.Widgets

Item {
    id: root

    property url source: ""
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
    property int bookmarkCount: 0
    readonly property bool hasOutline: bookmarkCount > 0
    readonly property int matchCount: view.searchModel ? view.searchModel.count : 0
    readonly property int currentMatch: view.searchModel ? view.searchModel.currentResult : -1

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

    onZoomChanged: applyView()
    onAngleChanged: applyView()
    onWidthChanged: applyView()
    onHeightChanged: applyView()

    PdfDocument {
        id: document

        source: root.source
    }

    PdfBookmarkModel {
        id: bookmarks

        document: document
    }

    Connections {
        function onModelReset() {
            root.bookmarkCount = bookmarks.rowCount();
        }

        function onRowsInserted() {
            root.bookmarkCount = bookmarks.rowCount();
        }

        function onRowsRemoved() {
            root.bookmarkCount = bookmarks.rowCount();
        }

        target: bookmarks
    }

    Rectangle {
        id: outlinePanel

        visible: root.outlineOpen && root.hasOutline
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        width: visible ? Math.min(260, Math.max(140, root.width * 0.35)) : 0
        color: Theme.surfaceContainer
        radius: Theme.cornerRadiusM
        border.width: Theme.outlineWidth
        border.color: Theme.outlineVariant

        DListView {
            anchors.fill: parent
            anchors.margins: Theme.spacingXS
            clip: true
            model: bookmarks
            spacing: 2

            delegate: Rectangle {
                id: bmRow

                required property string title
                required property int page
                required property int level

                width: ListView.view.width
                height: Math.max(28, bmText.implicitHeight + Theme.spacingXS * 2)
                radius: Theme.cornerRadiusS
                color: bmMouse.containsMouse ? Theme.surfaceContainerHigh : "transparent"

                StyledText {
                    id: bmText

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: Theme.spacingS + Math.min(bmRow.level, 4) * Theme.spacingM
                    anchors.rightMargin: Theme.spacingS
                    anchors.verticalCenter: parent.verticalCenter
                    text: bmRow.title
                    color: bmRow.page === root.currentPage ? Theme.primary : Theme.surfaceText
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: bmRow.page === root.currentPage ? Theme.fontWeightMedium : Theme.fontWeight
                    elide: Text.ElideRight
                }

                MouseArea {
                    id: bmMouse

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.goToPage(bmRow.page)
                }
            }
        }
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
        }
    }
}
