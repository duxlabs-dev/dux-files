import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.FileBrowser

Item {
    id: root

    property string path: ""
    property string mime: ""
    property string name: ""
    property string kind: ""
    property int revision: 0
    property real zoom: 1
    property real angle: 0
    property bool outlineOpen: false
    property string findQuery: ""
    property real mediaVolume: 0.8
    property bool mediaMuted: false
    property bool autoPlay: true

    readonly property var pageView: pdfLoader.item
    readonly property var mediaView: mediaLoader.item
    readonly property var textView: textLoader.item
    readonly property var docView: docLoader.item
    readonly property var tableView: tableLoader.item
    readonly property var slidesView: slidesLoader.item
    readonly property bool pdfFailed: pdfLoader.status === Loader.Error || pageView?.failed === true
    readonly property bool mediaFailed: mediaLoader.status === Loader.Error || mediaView?.failed === true

    readonly property var textSource: {
        switch (kind) {
        case "pdf":
            return pageView?.ready === true ? pageView : null;
        case "text":
            return textView && !textView.binary && textView.contentText !== "" ? textView : null;
        case "document":
            return (docView?.blocks?.length ?? 0) > 0 ? docView : null;
        case "table":
            return (tableView?.displayRows?.length ?? 0) > 0 ? tableView : null;
        case "slides":
            return slidesView?.activeSlide ? slidesView : null;
        default:
            return null;
        }
    }
    readonly property bool canCopyText: textSource !== null
    readonly property bool hasSelection: {
        if (kind === "pdf")
            return (pageView?.selectedText ?? "") !== "";
        return textSource?.hasSelection === true;
    }

    signal mediaVolumeEdited(real volume)
    signal mediaMutedEdited(bool muted)

    function clearSelection() {
        textSource?.clearSelection();
    }

    function selectAll() {
        textSource?.selectAll();
    }

    function copySelectionOrAll() {
        textSource?.copySelectionOrAll();
    }

    function copyAllText() {
        if (kind === "pdf")
            pageView?.copyAllPages();
        else
            textSource?.copyAllText();
    }

    Loader {
        id: pdfLoader

        anchors.fill: parent
        active: root.kind === "pdf" && root.path !== "" && PdfService.available
        source: active ? "PreviewPdf.qml" : ""
        onLoaded: {
            item.source = Qt.binding(() => FilePaths.toFileUrl(root.path));
            item.revision = Qt.binding(() => root.revision);
            item.zoom = Qt.binding(() => root.zoom);
            item.angle = Qt.binding(() => root.angle);
            item.outlineOpen = Qt.binding(() => root.outlineOpen);
            item.searchQuery = Qt.binding(() => root.findQuery);
        }
    }

    Loader {
        id: mediaLoader

        anchors.fill: parent
        active: (root.kind === "video" || root.kind === "audio") && root.path !== "" && MediaService.available
        source: active ? "PreviewMedia.qml" : ""
        onLoaded: {
            item.autoPlay = Qt.binding(() => root.autoPlay);
            item.source = Qt.binding(() => FilePaths.toFileUrl(root.path));
            item.isAudio = Qt.binding(() => root.kind === "audio");
            item.title = Qt.binding(() => root.name);
            item.volume = Qt.binding(() => root.mediaVolume);
            item.muted = Qt.binding(() => root.mediaMuted);
            item.volumeEdited.connect(v => root.mediaVolumeEdited(v));
            item.mutedEdited.connect(m => root.mediaMutedEdited(m));
        }
    }

    Loader {
        id: textLoader

        anchors.fill: parent
        active: root.kind === "text" && root.path !== ""
        source: active ? "PreviewText.qml" : ""
        onLoaded: {
            item.path = Qt.binding(() => root.path);
            item.revision = Qt.binding(() => root.revision);
            item.fileName = Qt.binding(() => root.name);
            item.searchQuery = Qt.binding(() => root.findQuery);
        }
    }

    Loader {
        id: docLoader

        anchors.fill: parent
        active: root.kind === "document" && root.path !== ""
        source: active ? "PreviewDocument.qml" : ""
        onLoaded: {
            item.mime = Qt.binding(() => root.mime);
            item.path = Qt.binding(() => root.path);
            item.revision = Qt.binding(() => root.revision);
            item.outlineOpen = Qt.binding(() => root.outlineOpen);
        }
    }

    Loader {
        id: tableLoader

        anchors.fill: parent
        active: root.kind === "table" && root.path !== ""
        source: active ? "PreviewTable.qml" : ""
        onLoaded: {
            item.mime = Qt.binding(() => root.mime);
            item.path = Qt.binding(() => root.path);
            item.revision = Qt.binding(() => root.revision);
        }
    }

    Loader {
        id: slidesLoader

        anchors.fill: parent
        active: root.kind === "slides" && root.path !== ""
        source: active ? "PreviewSlides.qml" : ""
        onLoaded: {
            item.mime = Qt.binding(() => root.mime);
            item.path = Qt.binding(() => root.path);
            item.revision = Qt.binding(() => root.revision);
            item.outlineOpen = Qt.binding(() => root.outlineOpen);
        }
    }
}
