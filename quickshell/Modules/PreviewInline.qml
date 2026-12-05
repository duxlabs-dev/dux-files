pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import "../Common/PreviewView.js" as PreviewView

Item {
    id: viewer

    property var pane: null
    property var activeEntry: null
    property int requestId: 0
    property bool sourceMode: false
    property bool outlineOpen: false
    property bool findOpen: false
    property string findQuery: ""
    property real zoom: 1
    property real mediaVolume: 0.8
    property bool mediaMuted: false
    property int pixelWidth: 0
    property int pixelHeight: 0

    readonly property string path: activeEntry?.path ?? ""
    readonly property string name: activeEntry?.name ?? ""
    readonly property string mime: activeEntry?.mime ?? ""
    readonly property string kind: activeEntry ? PreviewView.kindFor(mime, name) : ""
    readonly property bool animatedImage: kind === "image" && PreviewView.isAnimatedImage(mime, name)
    readonly property string effectiveKind: (sourceMode && (kind === "document" || kind === "table")) ? "text" : kind
    readonly property bool overlayActive: FileBrowserMetrics.previewOverlayOpen

    readonly property var pageView: pdfLoader.item
    readonly property var mediaView: mediaLoader.item
    readonly property var textView: textLoader.item
    readonly property var docView: docLoader.item
    readonly property var tableView: tableLoader.item
    readonly property var slidesView: slidesLoader.item

    readonly property bool hasOutline: {
        if (effectiveKind === "pdf")
            return pageView?.hasOutline === true;
        if (effectiveKind === "document")
            return docView?.hasOutline === true;
        if (effectiveKind === "slides")
            return (slidesView?.slideCount ?? 0) > 1;
        return false;
    }
    readonly property bool canToggleSource: {
        if (kind === "document")
            return docView?.sourceToggle === true || sourceMode;
        if (kind === "table")
            return tableView?.sourceToggle === true || sourceMode;
        return false;
    }
    readonly property bool canSearch: effectiveKind === "pdf" || effectiveKind === "text"
    readonly property int activeMatchCount: effectiveKind === "pdf" ? (pageView?.matchCount ?? 0) : (textView?.matchCount ?? 0)
    readonly property int activeMatchIndex: effectiveKind === "pdf" ? (pageView?.currentMatch ?? -1) : (textView?.currentMatch ?? -1)
    readonly property bool showToolbar: effectiveKind === "pdf" || hasOutline || canToggleSource || canSearch

    readonly property bool showsContent: {
        if (effectiveKind === "")
            return false;
        if (effectiveKind === "image")
            return animatedPicture.status === AnimatedImage.Ready;
        return true;
    }
    readonly property string note: ""
    readonly property var rows: {
        const list = [];
        if (effectiveKind === "image" && pixelWidth > 0) {
            list.push({
                "id": "dimensions",
                "label": I18n.tr("Dimensions", "preview row label for the width and height of an image"),
                "value": I18n.tr("%1 × %2", "image width and height in pixels").arg(pixelWidth).arg(pixelHeight)
            });
        } else if (effectiveKind === "pdf" && (pageView?.pageCount ?? 0) > 0) {
            list.push({
                "id": "pages",
                "label": I18n.tr("Pages", "preview row label for PDF page count"),
                "value": String(pageView.pageCount)
            });
        } else if ((effectiveKind === "video" || effectiveKind === "audio") && (mediaView?.duration ?? 0) > 0) {
            list.push({
                "id": "duration",
                "label": I18n.tr("Duration", "preview row label for media length"),
                "value": PreviewView.formatTime(mediaView.duration)
            });
        } else if (effectiveKind === "slides" && (slidesView?.slideCount ?? 0) > 0) {
            list.push({
                "id": "slides",
                "label": I18n.tr("Slides", "preview row label for presentation slide count"),
                "value": String(slidesView.slideCount)
            });
        } else if (effectiveKind === "table" && (tableView?.totalRows ?? 0) > 0) {
            list.push({
                "id": "rows",
                "label": I18n.tr("Rows", "preview row label for table row count"),
                "value": String(tableView.totalRows)
            });
            if ((tableView?.sheets?.length ?? 0) > 1) {
                list.push({
                    "id": "sheets",
                    "label": I18n.tr("Sheets", "preview row label for spreadsheet sheet count"),
                    "value": String(tableView.sheets.length)
                });
            }
        }
        return list;
    }

    readonly property string errorMessage: {
        if (effectiveKind === "pdf" && PdfService.unavailable)
            return I18n.tr("PDF preview is not available. Install %1 support to view this file.", "large preview warning when an optional module is missing, %1 is Qt PDF").arg("Qt PDF");
        if ((effectiveKind === "video" || effectiveKind === "audio") && MediaService.unavailable)
            return I18n.tr("Media preview is not available. Install %1 support to view this file.", "large preview warning when an optional module is missing, %1 is Qt Multimedia").arg("Qt Multimedia");
        if ((effectiveKind === "image" && animatedPicture.status === AnimatedImage.Error)
                || (effectiveKind === "pdf" && (pdfLoader.status === Loader.Error || pageView?.failed))
                || ((effectiveKind === "video" || effectiveKind === "audio") && (mediaLoader.status === Loader.Error || mediaView?.failed)))
            return I18n.tr("This file could not be opened", "large preview placeholder");
        return "";
    }

    function stop() {
        requestId++;
        if (mediaView)
            mediaView.stopPlayback();
        activeEntry = null;
        sourceMode = false;
        outlineOpen = false;
        findOpen = false;
        findQuery = "";
        zoom = 1;
        pixelWidth = 0;
        pixelHeight = 0;
    }

    function load(initial) {
        const next = pane?.settledEntries?.[0] ?? null;
        if (!next) {
            stop();
            return;
        }
        const samePath = !initial && activeEntry && activeEntry.path === next.path;
        const nextKind = PreviewView.kindFor(next.mime ?? "", next.name ?? "");
        if (samePath && (nextKind === "video" || nextKind === "audio")) {
            activeEntry = next;
            return;
        }
        requestId++;
        if (!samePath) {
            if (mediaView)
                mediaView.stopPlayback();
            sourceMode = false;
            outlineOpen = false;
            findOpen = false;
            findQuery = "";
            zoom = 1;
            pixelWidth = 0;
            pixelHeight = 0;
        }
        activeEntry = next;
        if (nextKind === "pdf")
            PdfService.ensureProbed();
        else if (nextKind === "video" || nextKind === "audio")
            MediaService.ensureProbed();
        else if (nextKind === "text")
            SyntaxService.ensureProbed();
        else if (nextKind === "image")
            measureImage(next.path);
    }

    function measureImage(targetPath) {
        if (typeof pane?.backend?.imageSize !== "function")
            return;
        const req = requestId;
        pane.backend.imageSize(targetPath, result => {
            if (!viewer || req !== viewer.requestId || result.error)
                return;
            viewer.pixelWidth = result.width ?? 0;
            viewer.pixelHeight = result.height ?? 0;
        });
    }

    function openFind() {
        if (!canSearch)
            return;
        findOpen = true;
        findField.forceActiveFocus();
        findField.selectAll();
    }

    function closeFind() {
        findOpen = false;
        findQuery = "";
    }

    function stepSearch(delta) {
        if (effectiveKind === "pdf" && pageView) {
            if (delta > 0)
                pageView.searchNext();
            else
                pageView.searchPrev();
            return;
        }
        if (effectiveKind === "text" && textView)
            textView.stepMatch(delta);
    }

    function scrollPage(direction) {
        if (effectiveKind === "pdf" && pageView)
            pageView.scrollPage(direction);
        else if (effectiveKind === "document" && docView)
            docView.scrollPage(direction);
        else if (effectiveKind === "text" && textView)
            textView.scrollPage(direction);
        else if (effectiveKind === "table" && tableView)
            tableView.scrollPage(direction);
        else if (effectiveKind === "slides" && slidesView)
            slidesView.scrollPage(direction);
    }

    onOverlayActiveChanged: {
        if (overlayActive && mediaView)
            mediaView.pausePlayback();
    }

    onVisibleChanged: {
        if (!visible && mediaView)
            mediaView.stopPlayback();
    }

    Component.onCompleted: load(true)
    Component.onDestruction: {
        if (mediaView)
            mediaView.stopPlayback();
    }

    Connections {
        target: viewer.pane

        function onRevisionChanged() {
            viewer.load(false);
        }

        function onCurrentChanged() {
            if (!viewer.pane.current)
                viewer.stop();
        }
    }

    RowLayout {
        id: toolbar

        visible: viewer.showToolbar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.rightMargin: viewer.pane ? Math.max(0, viewer.pane.topControlsReserve - Theme.spacingXS) : 0
        height: visible ? Math.max(Theme.buttonHeightXS, viewer.pane?.topControlsHeight ?? 0) : 0
        spacing: Theme.spacingXXS

        DActionButton {
            visible: viewer.effectiveKind === "pdf" && (viewer.pageView?.pageCount ?? 0) > 1
            iconName: "chevron_left"
            iconSize: Theme.iconSizeSmall
            enabled: (viewer.pageView?.currentPage ?? 0) > 0
            tooltipText: I18n.tr("Previous page", "tooltip on previous page button in PDF preview")
            onClicked: viewer.pageView?.stepPage(-1)
        }

        StyledText {
            visible: viewer.effectiveKind === "pdf" && (viewer.pageView?.pageCount ?? 0) > 0
            text: `${(viewer.pageView?.currentPage ?? 0) + 1}/${viewer.pageView?.pageCount ?? 1}`
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
            leftPadding: Theme.spacingXXS
            rightPadding: Theme.spacingXXS
        }

        DActionButton {
            visible: viewer.effectiveKind === "pdf" && (viewer.pageView?.pageCount ?? 0) > 1
            iconName: "chevron_right"
            iconSize: Theme.iconSizeSmall
            enabled: (viewer.pageView?.currentPage ?? 0) < (viewer.pageView?.pageCount ?? 1) - 1
            tooltipText: I18n.tr("Next page", "tooltip on next page button in PDF preview")
            onClicked: viewer.pageView?.stepPage(1)
        }

        DActionButton {
            visible: viewer.effectiveKind === "pdf" && viewer.width >= 300
            iconName: "zoom_out"
            iconSize: Theme.iconSizeSmall
            enabled: viewer.zoom > 0.5
            tooltipText: I18n.tr("Zoom out", "tooltip on the button zooming the large preview out")
            onClicked: viewer.zoom = PreviewView.steppedZoom(viewer.zoom, -1)
        }

        DActionButton {
            visible: viewer.effectiveKind === "pdf" && viewer.width >= 300
            iconName: "zoom_in"
            iconSize: Theme.iconSizeSmall
            enabled: viewer.zoom < 4
            tooltipText: I18n.tr("Zoom in", "tooltip on the button zooming the large preview in")
            onClicked: viewer.zoom = PreviewView.steppedZoom(viewer.zoom, 1)
        }

        Item {
            Layout.fillWidth: true
        }

        DActionButton {
            visible: viewer.hasOutline
            iconName: "toc"
            iconSize: Theme.iconSizeSmall
            tooltipText: I18n.tr("Toggle outline", "tooltip on button showing or hiding sections/outline")
            onClicked: viewer.outlineOpen = !viewer.outlineOpen
        }

        DActionButton {
            visible: viewer.canToggleSource
            iconName: viewer.sourceMode ? "article" : "code"
            iconSize: Theme.iconSizeSmall
            tooltipText: viewer.sourceMode
                ? I18n.tr("Show rendered view", "tooltip on button switching from source back to rendered preview")
                : I18n.tr("Show source", "tooltip on button switching preview to raw source view")
            onClicked: viewer.sourceMode = !viewer.sourceMode
        }

        DActionButton {
            visible: viewer.canSearch
            iconName: "search"
            iconSize: Theme.iconSizeSmall
            tooltipText: I18n.tr("Find in preview", "tooltip on button opening the preview search bar")
            onClicked: viewer.findOpen ? viewer.closeFind() : viewer.openFind()
        }
    }

    Rectangle {
        id: findBar

        visible: viewer.findOpen && viewer.canSearch
        anchors.top: toolbar.visible ? toolbar.bottom : parent.top
        anchors.topMargin: toolbar.visible ? Theme.spacingXS : 0
        anchors.left: parent.left
        anchors.right: parent.right
        height: visible ? Theme.buttonHeightXS + Theme.spacingXXS : 0
        radius: Theme.cornerRadiusS
        color: Theme.surfaceContainer

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spacingS
            anchors.rightMargin: Theme.spacingXXS
            spacing: Theme.spacingXXS

            DIcon {
                name: "search"
                size: Theme.iconSizeSmall
                color: Theme.surfaceVariantText
            }

            TextInput {
                id: findField

                Layout.fillWidth: true
                text: viewer.findQuery
                color: Theme.surfaceText
                selectionColor: Theme.primary
                selectedTextColor: Theme.primaryText
                font.pixelSize: Theme.fontSizeSmall
                verticalAlignment: TextInput.AlignVCenter
                onTextChanged: viewer.findQuery = text
                Keys.onReturnPressed: event => {
                    viewer.stepSearch((event.modifiers & Qt.ShiftModifier) ? -1 : 1);
                    event.accepted = true;
                }
                Keys.onEscapePressed: event => {
                    viewer.closeFind();
                    event.accepted = true;
                }
            }

            StyledText {
                visible: viewer.findQuery !== ""
                text: viewer.activeMatchCount > 0
                    ? `${Math.max(0, viewer.activeMatchIndex) + 1}/${viewer.activeMatchCount}`
                    : "0"
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
            }

            DActionButton {
                iconName: "keyboard_arrow_up"
                iconSize: Theme.iconSizeSmall
                enabled: viewer.activeMatchCount > 0
                tooltipText: I18n.tr("Previous match", "tooltip on previous search match button")
                onClicked: viewer.stepSearch(-1)
            }

            DActionButton {
                iconName: "keyboard_arrow_down"
                iconSize: Theme.iconSizeSmall
                enabled: viewer.activeMatchCount > 0
                tooltipText: I18n.tr("Next match", "tooltip on next search match button")
                onClicked: viewer.stepSearch(1)
            }

            DActionButton {
                iconName: "close"
                iconSize: Theme.iconSizeSmall
                tooltipText: I18n.tr("Close find", "tooltip on button closing the preview search bar")
                onClicked: viewer.closeFind()
            }
        }
    }

    Item {
        id: contentArea

        anchors.top: findBar.visible ? findBar.bottom : (toolbar.visible ? toolbar.bottom : parent.top)
        anchors.topMargin: (findBar.visible || toolbar.visible) ? Theme.spacingXS : 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true

        AnimatedImage {
            id: animatedPicture

            anchors.fill: parent
            source: visible && viewer.path !== "" ? FilePaths.toFileUrl(viewer.path) : ""
            visible: viewer.effectiveKind === "image" && viewer.animatedImage
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            cache: false
            playing: visible && !viewer.overlayActive
            smooth: true
        }

        Loader {
            id: pdfLoader

            anchors.fill: parent
            active: viewer.effectiveKind === "pdf" && viewer.path !== "" && PdfService.available
            source: active ? "PreviewPdf.qml" : ""
            onLoaded: {
                item.source = Qt.binding(() => FilePaths.toFileUrl(viewer.path));
                item.zoom = Qt.binding(() => viewer.zoom);
                item.outlineOpen = Qt.binding(() => viewer.outlineOpen);
                item.searchQuery = Qt.binding(() => viewer.findQuery);
            }
        }

        Loader {
            id: mediaLoader

            anchors.fill: parent
            active: (viewer.effectiveKind === "video" || viewer.effectiveKind === "audio") && viewer.path !== "" && MediaService.available
            source: active ? "PreviewMedia.qml" : ""
            onLoaded: {
                item.autoPlay = Qt.binding(() => !viewer.overlayActive);
                item.source = Qt.binding(() => FilePaths.toFileUrl(viewer.path));
                item.isAudio = Qt.binding(() => viewer.effectiveKind === "audio");
                item.title = Qt.binding(() => viewer.name);
                item.volume = Qt.binding(() => viewer.mediaVolume);
                item.muted = Qt.binding(() => viewer.mediaMuted);
                item.volumeEdited.connect(v => viewer.mediaVolume = v);
                item.mutedEdited.connect(m => viewer.mediaMuted = m);
            }
        }

        Loader {
            id: textLoader

            anchors.fill: parent
            active: viewer.effectiveKind === "text" && viewer.path !== ""
            source: active ? "PreviewText.qml" : ""
            onLoaded: {
                item.path = Qt.binding(() => viewer.path);
                item.fileName = Qt.binding(() => viewer.name);
                item.searchQuery = Qt.binding(() => viewer.findQuery);
            }
        }

        Loader {
            id: docLoader

            anchors.fill: parent
            active: viewer.effectiveKind === "document" && viewer.path !== ""
            source: active ? "PreviewDocument.qml" : ""
            onLoaded: {
                item.path = Qt.binding(() => viewer.path);
                item.mime = Qt.binding(() => viewer.mime);
                item.outlineOpen = Qt.binding(() => viewer.outlineOpen);
            }
        }

        Loader {
            id: tableLoader

            anchors.fill: parent
            active: viewer.effectiveKind === "table" && viewer.path !== ""
            source: active ? "PreviewTable.qml" : ""
            onLoaded: {
                item.path = Qt.binding(() => viewer.path);
                item.mime = Qt.binding(() => viewer.mime);
            }
        }

        Loader {
            id: slidesLoader

            anchors.fill: parent
            active: viewer.effectiveKind === "slides" && viewer.path !== ""
            source: active ? "PreviewSlides.qml" : ""
            onLoaded: {
                item.path = Qt.binding(() => viewer.path);
                item.mime = Qt.binding(() => viewer.mime);
                item.outlineOpen = Qt.binding(() => viewer.outlineOpen);
            }
        }

        StyledText {
            anchors.centerIn: parent
            width: parent.width - Theme.spacingL * 2
            visible: viewer.errorMessage !== ""
            text: viewer.errorMessage
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
        }
    }
}
