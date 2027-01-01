pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import "../Common/PreviewView.js" as PreviewView

FocusScope {
    id: overlay

    property var entry: null
    property bool open: false
    property real zoom: 1
    property real angle: 0
    property real panX: 0
    property real panY: 0
    property bool sourceMode: false
    property bool outlineOpen: false
    property bool findOpen: false
    property string findQuery: ""
    property real mediaVolume: 0.8
    property bool mediaMuted: false
    property bool canStepEntries: false
    property bool canOpen: true

    readonly property string path: entry?.path ?? ""
    readonly property string name: entry?.name ?? ""
    readonly property string mime: entry?.mime ?? ""
    readonly property string kind: open && entry ? PreviewView.kindFor(entry.mime, entry.name) : ""
    readonly property bool animatedImage: kind === "image" && PreviewView.isAnimatedImage(mime, name)
    readonly property string effectiveKind: (sourceMode && (kind === "document" || kind === "table")) ? "text" : kind
    readonly property bool turned: PreviewView.normalizeAngle(angle) % 180 !== 0
    readonly property real devicePixelRatio: Window.window?.devicePixelRatio ?? Screen.devicePixelRatio
    readonly property int rasterBucket: Math.min(4, Math.max(1, Math.ceil(zoom)))

    readonly property var pageView: content.pageView
    readonly property var mediaView: content.mediaView
    readonly property var textView: content.textView
    readonly property var docView: content.docView
    readonly property var tableView: content.tableView
    readonly property var slidesView: content.slidesView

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

    readonly property string errorMessage: {
        if (effectiveKind === "pdf" && PdfService.unavailable)
            return I18n.tr("PDF preview is not available. Install %1 support to view this file.", "large preview warning when an optional module is missing, %1 is Qt PDF").arg("Qt PDF");
        if ((effectiveKind === "video" || effectiveKind === "audio") && MediaService.unavailable)
            return I18n.tr("Media preview is not available. Install %1 support to view this file.", "large preview warning when an optional module is missing, %1 is Qt Multimedia").arg("Qt Multimedia");
        if ((effectiveKind === "image" && !animatedImage && picture.status === Image.Error)
                || (effectiveKind === "image" && animatedImage && animatedPicture.status === AnimatedImage.Error)
                || (effectiveKind === "pdf" && content.pdfFailed)
                || ((effectiveKind === "video" || effectiveKind === "audio") && content.mediaFailed))
            return I18n.tr("This file could not be opened", "large preview placeholder");
        return "";
    }

    signal closed
    signal openRequested(var target)
    signal stepEntryRequested(int delta)

    visible: open
    opacity: open ? 1 : 0
    z: 2
    focus: open

    Behavior on opacity {
        enabled: Theme.animationsEnabled
        NumberAnimation {
            duration: Theme.expressiveDurations.expressiveEffects
        }
    }

    onOpenChanged: FileBrowserMetrics.previewOverlayOpen = open
    Component.onDestruction: {
        if (open)
            FileBrowserMetrics.previewOverlayOpen = false;
    }

    function present(target) {
        if (!supports(target))
            return;
        entry = target;
        reset();
        sourceMode = false;
        findOpen = false;
        findQuery = "";
        open = true;
        if (kind === "pdf")
            PdfService.ensureProbed();
        else if (kind === "video" || kind === "audio")
            MediaService.ensureProbed();
        else if (kind === "text")
            SyntaxService.ensureProbed();
        forceActiveFocus();
    }

    function supports(target) {
        if (!target || target.isDir)
            return false;
        return PreviewView.kindFor(target.mime ?? "", target.name ?? "") !== "";
    }

    function dismiss() {
        if (!open)
            return;
        if (mediaView)
            mediaView.stopPlayback();
        open = false;
        entry = null;
        sourceMode = false;
        findOpen = false;
        findQuery = "";
        closed();
    }

    function reset() {
        zoom = 1;
        angle = 0;
        panX = 0;
        panY = 0;
    }

    function panLimitX() {
        return PreviewView.panLimit(stage.width, stage.height, zoom, angle);
    }

    function panLimitY() {
        return PreviewView.panLimit(stage.height, stage.width, zoom, angle);
    }

    function panTo(x, y) {
        panX = PreviewView.clampPan(x, panLimitX());
        panY = PreviewView.clampPan(y, panLimitY());
    }

    function zoomBy(direction) {
        zoom = PreviewView.steppedZoom(zoom, direction);
        panTo(panX, panY);
    }

    function rotateBy(step) {
        angle = PreviewView.normalizeAngle(angle + step);
        panTo(panX, panY);
    }

    function openFind() {
        if (!canSearch)
            return;
        findOpen = true;
        findBar.focusField();
    }

    function closeFind() {
        findOpen = false;
        findQuery = "";
        overlay.forceActiveFocus();
    }

    readonly property var scrollView: {
        switch (effectiveKind) {
        case "text":
            return textView;
        case "document":
            return docView;
        case "table":
            return tableView;
        case "slides":
            return slidesView;
        default:
            return null;
        }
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

    Keys.onPressed: event => {
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
        const alt = (event.modifiers & Qt.AltModifier) !== 0;

        if (ctrl && event.key === Qt.Key_F && canSearch) {
            openFind();
            event.accepted = true;
            return;
        }
        if (event.matches(StandardKey.SelectAll) && content.canCopyText) {
            content.selectAll();
            event.accepted = true;
            return;
        }
        if (event.matches(StandardKey.Copy) && content.canCopyText) {
            content.copySelectionOrAll();
            event.accepted = true;
            return;
        }
        if (ctrl && event.key === Qt.Key_O && entry && canOpen) {
            openRequested(entry);
            event.accepted = true;
            return;
        }
        if (ctrl && shift && event.key === Qt.Key_S && canToggleSource) {
            sourceMode = !sourceMode;
            event.accepted = true;
            return;
        }
        if (ctrl && event.key === Qt.Key_Tab && effectiveKind === "table" && tableView) {
            tableView.stepSheet(shift ? -1 : 1);
            event.accepted = true;
            return;
        }

        switch (event.key) {
        case Qt.Key_Escape:
            if (findOpen)
                closeFind();
            else if (content.hasPdfSelection)
                pageView.clearSelection();
            else
                dismiss();
            break;
        case Qt.Key_Space:
            if (effectiveKind === "video" || effectiveKind === "audio")
                mediaView?.togglePlay();
            else
                dismiss();
            break;
        case Qt.Key_F4:
            dismiss();
            break;
        case Qt.Key_Plus:
        case Qt.Key_Equal:
            if (effectiveKind === "image" || effectiveKind === "pdf")
                zoomBy(1);
            else
                return;
            break;
        case Qt.Key_Minus:
            if (effectiveKind === "image" || effectiveKind === "pdf")
                zoomBy(-1);
            else
                return;
            break;
        case Qt.Key_0:
            if (effectiveKind === "image" || effectiveKind === "pdf")
                reset();
            else
                return;
            break;
        case Qt.Key_R:
            if (effectiveKind === "image" || effectiveKind === "pdf")
                rotateBy(shift ? -90 : 90);
            else
                return;
            break;
        case Qt.Key_M:
            if (effectiveKind === "video" || effectiveKind === "audio")
                mediaMuted = !mediaMuted;
            else
                return;
            break;
        case Qt.Key_K:
            if (effectiveKind === "video" || effectiveKind === "audio")
                mediaView?.togglePlay();
            else
                return;
            break;
        case Qt.Key_PageUp:
            if (effectiveKind === "pdf")
                pageView?.stepPage(-1);
            else if (effectiveKind === "slides")
                slidesView?.stepSlide(-1);
            else if (effectiveKind === "document")
                docView?.scrollPage(-1);
            else if (effectiveKind === "text")
                textView?.scrollPage(-1);
            else if (effectiveKind === "table")
                tableView?.scrollPage(-1);
            else
                return;
            break;
        case Qt.Key_PageDown:
            if (effectiveKind === "pdf")
                pageView?.stepPage(1);
            else if (effectiveKind === "slides")
                slidesView?.stepSlide(1);
            else if (effectiveKind === "document")
                docView?.scrollPage(1);
            else if (effectiveKind === "text")
                textView?.scrollPage(1);
            else if (effectiveKind === "table")
                tableView?.scrollPage(1);
            else
                return;
            break;
        case Qt.Key_Home:
            if (effectiveKind === "pdf")
                pageView?.firstPage();
            else if (effectiveKind === "slides")
                slidesView?.goToSlide(0);
            else
                return;
            break;
        case Qt.Key_End:
            if (effectiveKind === "pdf")
                pageView?.lastPage();
            else if (effectiveKind === "slides" && slidesView)
                slidesView.goToSlide(slidesView.slideCount - 1);
            else
                return;
            break;
        case Qt.Key_Left:
            if (alt && canStepEntries)
                stepEntryRequested(-1);
            else if (effectiveKind === "image")
                panTo(panX + 48, panY);
            else if (effectiveKind === "slides")
                slidesView?.stepSlide(-1);
            else if (effectiveKind === "video" || effectiveKind === "audio")
                mediaView?.seekBy(-5000);
            else if (canStepEntries)
                stepEntryRequested(-1);
            else
                return;
            break;
        case Qt.Key_Right:
            if (alt && canStepEntries)
                stepEntryRequested(1);
            else if (effectiveKind === "image")
                panTo(panX - 48, panY);
            else if (effectiveKind === "slides")
                slidesView?.stepSlide(1);
            else if (effectiveKind === "video" || effectiveKind === "audio")
                mediaView?.seekBy(5000);
            else if (canStepEntries)
                stepEntryRequested(1);
            else
                return;
            break;
        case Qt.Key_Up:
            if (alt && effectiveKind === "document")
                docView?.stepSection(-1);
            else if (effectiveKind === "image")
                panTo(panX, panY + 48);
            else if (scrollView)
                scrollView.scrollStep(-1);
            else
                return;
            break;
        case Qt.Key_Down:
            if (alt && effectiveKind === "document")
                docView?.stepSection(1);
            else if (effectiveKind === "image")
                panTo(panX, panY - 48);
            else if (scrollView)
                scrollView.scrollStep(1);
            else
                return;
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.scrimColor
        opacity: 0.7
    }

    MouseArea {
        anchors.fill: parent
        onClicked: overlay.dismiss()
    }

    Rectangle {
        id: card

        anchors.fill: parent
        anchors.margins: Theme.spacingXL
        radius: Theme.cornerRadiusL
        color: Theme.foregroundColor(Theme.cardSurface, true)
        border.width: Theme.outlineWidth
        border.color: Theme.outlineVariant

        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        RowLayout {
            id: header

            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Theme.spacingM
            height: Theme.buttonHeightS
            spacing: Theme.spacingXS

            DActionButton {
                visible: overlay.canStepEntries
                iconName: "chevron_left"
                tooltipText: I18n.tr("Previous file", "tooltip on button previewing the previous file")
                onClicked: overlay.stepEntryRequested(-1)
            }

            DActionButton {
                visible: overlay.canStepEntries
                iconName: "chevron_right"
                tooltipText: I18n.tr("Next file", "tooltip on button previewing the next file")
                onClicked: overlay.stepEntryRequested(1)
            }

            StyledText {
                Layout.fillWidth: true
                text: overlay.name
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Theme.fontWeightMedium
                elide: Text.ElideMiddle
            }

            DActionButton {
                visible: overlay.hasOutline
                iconName: "toc"
                tooltipText: I18n.tr("Toggle outline", "tooltip on button showing or hiding sections/outline")
                onClicked: overlay.outlineOpen = !overlay.outlineOpen
            }

            DActionButton {
                visible: overlay.canToggleSource
                iconName: overlay.sourceMode ? "article" : "code"
                tooltipText: overlay.sourceMode
                    ? I18n.tr("Show rendered view", "tooltip on button switching from source back to rendered preview")
                    : I18n.tr("Show source", "tooltip on button switching preview to raw source view")
                onClicked: overlay.sourceMode = !overlay.sourceMode
            }

            DActionButton {
                visible: overlay.canSearch
                iconName: "search"
                tooltipText: I18n.tr("Find in preview", "tooltip on button opening the preview search bar")
                onClicked: overlay.findOpen ? overlay.closeFind() : overlay.openFind()
            }

            DActionButton {
                visible: content.canCopyText
                iconName: "select_all"
                tooltipText: I18n.tr("Select all", "menu entry selecting every item in the folder")
                onClicked: content.selectAll()
            }

            DActionButton {
                visible: content.canCopyText
                iconName: "content_copy"
                tooltipText: I18n.tr("Copy all text", "context menu entry copying the whole text of a previewed file")
                onClicked: content.copyAllText()
            }

            DActionButton {
                visible: overlay.entry !== null && overlay.canOpen
                iconName: "open_in_new"
                tooltipText: I18n.tr("Open", "tooltip on button opening the previewed file in its default app")
                onClicked: {
                    if (overlay.entry)
                        overlay.openRequested(overlay.entry);
                }
            }

            DActionButton {
                id: closeButton

                iconName: "close"
                tooltipText: I18n.tr("Close", "tooltip on the button closing the large preview")
                onClicked: overlay.dismiss()
            }
        }

        PreviewFindBar {
            id: findBar

            visible: overlay.findOpen && overlay.canSearch
            anchors.top: header.bottom
            anchors.topMargin: Theme.spacingXS
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Theme.spacingM
            anchors.rightMargin: Theme.spacingM
            height: visible ? implicitHeight : 0
            query: overlay.findQuery
            matchCount: overlay.activeMatchCount
            matchIndex: overlay.activeMatchIndex
            onQueryEdited: text => overlay.findQuery = text
            onStepRequested: delta => overlay.stepSearch(delta)
            onCloseRequested: overlay.closeFind()
        }

        Item {
            id: stage

            anchors.top: findBar.visible ? findBar.bottom : header.bottom
            anchors.bottom: controls.visible ? controls.top : parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Theme.spacingM
            clip: true

            Image {
                id: picture

                anchors.fill: parent
                anchors.margins: Theme.spacingS
                source: visible && overlay.path !== "" ? FilePaths.toFileUrl(overlay.path) : ""
                sourceSize.width: Math.max(1, Math.ceil(width * overlay.devicePixelRatio * overlay.rasterBucket))
                sourceSize.height: Math.max(1, Math.ceil(height * overlay.devicePixelRatio * overlay.rasterBucket))
                visible: overlay.effectiveKind === "image" && !overlay.animatedImage
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                smooth: true
                scale: overlay.zoom
                rotation: overlay.angle

                transform: Translate {
                    x: overlay.panX
                    y: overlay.panY
                }
            }

            AnimatedImage {
                id: animatedPicture

                anchors.fill: parent
                anchors.margins: Theme.spacingS
                source: visible && overlay.path !== "" ? FilePaths.toFileUrl(overlay.path) : ""
                visible: overlay.effectiveKind === "image" && overlay.animatedImage
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                playing: visible && overlay.open
                smooth: true
                scale: overlay.zoom
                rotation: overlay.angle

                transform: Translate {
                    x: overlay.panX
                    y: overlay.panY
                }
            }

            PreviewContent {
                id: content

                anchors.fill: parent
                path: overlay.path
                mime: overlay.mime
                name: overlay.name
                kind: overlay.effectiveKind
                zoom: overlay.zoom
                angle: overlay.angle
                outlineOpen: overlay.outlineOpen
                findQuery: overlay.findQuery
                mediaVolume: overlay.mediaVolume
                mediaMuted: overlay.mediaMuted
                onMediaVolumeEdited: volume => overlay.mediaVolume = volume
                onMediaMutedEdited: muted => overlay.mediaMuted = muted
            }

            MouseArea {
                id: pans

                anchors.fill: parent
                enabled: overlay.effectiveKind === "image" && (overlay.zoom > 1 || overlay.turned)
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                acceptedButtons: Qt.LeftButton

                property real originX: 0
                property real originY: 0
                property real startX: 0
                property real startY: 0

                onPressed: mouse => {
                    originX = mouse.x;
                    originY = mouse.y;
                    startX = overlay.panX;
                    startY = overlay.panY;
                }
                onPositionChanged: mouse => {
                    if (!pressed)
                        return;
                    overlay.panTo(startX + mouse.x - originX, startY + mouse.y - originY);
                }
            }

            WheelHandler {
                enabled: overlay.effectiveKind === "image"
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x;
                    if (delta !== 0)
                        overlay.zoomBy(delta > 0 ? 1 : -1);
                }
            }

            StyledText {
                anchors.centerIn: parent
                width: parent.width - Theme.spacingXL * 2
                visible: overlay.errorMessage !== ""
                text: overlay.errorMessage
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeMedium
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
            }
        }

        RowLayout {
            id: controls

            visible: overlay.effectiveKind === "image" || overlay.effectiveKind === "pdf"
            enabled: overlay.effectiveKind !== "pdf" || overlay.pageView?.ready === true
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottomMargin: Theme.spacingM
            spacing: Theme.spacingXS

            DActionButton {
                visible: overlay.effectiveKind === "pdf" && (overlay.pageView?.pageCount ?? 0) > 1
                iconName: "first_page"
                enabled: (overlay.pageView?.currentPage ?? 0) > 0
                tooltipText: I18n.tr("First page", "tooltip on first page button in PDF preview")
                onClicked: overlay.pageView?.firstPage()
            }

            DActionButton {
                visible: overlay.effectiveKind === "pdf" && (overlay.pageView?.pageCount ?? 0) > 1
                iconName: "chevron_left"
                enabled: (overlay.pageView?.currentPage ?? 0) > 0
                tooltipText: I18n.tr("Previous page", "tooltip on previous page button in PDF preview")
                onClicked: overlay.pageView?.stepPage(-1)
            }

            StyledText {
                visible: overlay.effectiveKind === "pdf" && (overlay.pageView?.pageCount ?? 0) > 0
                text: `${(overlay.pageView?.currentPage ?? 0) + 1} / ${overlay.pageView?.pageCount ?? 1}`
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
                leftPadding: Theme.spacingXS
                rightPadding: Theme.spacingXS
            }

            DActionButton {
                visible: overlay.effectiveKind === "pdf" && (overlay.pageView?.pageCount ?? 0) > 1
                iconName: "chevron_right"
                enabled: (overlay.pageView?.currentPage ?? 0) < (overlay.pageView?.pageCount ?? 1) - 1
                tooltipText: I18n.tr("Next page", "tooltip on next page button in PDF preview")
                onClicked: overlay.pageView?.stepPage(1)
            }

            DActionButton {
                visible: overlay.effectiveKind === "pdf" && (overlay.pageView?.pageCount ?? 0) > 1
                iconName: "last_page"
                enabled: (overlay.pageView?.currentPage ?? 0) < (overlay.pageView?.pageCount ?? 1) - 1
                tooltipText: I18n.tr("Last page", "tooltip on last page button in PDF preview")
                onClicked: overlay.pageView?.lastPage()
            }

            DActionButton {
                iconName: "zoom_out"
                enabled: PreviewView.canZoom(overlay.zoom, -1)
                tooltipText: I18n.tr("Zoom out", "tooltip on the button zooming the large preview out")
                onClicked: overlay.zoomBy(-1)
            }

            StyledText {
                Layout.preferredWidth: Theme.spacingXL * 2
                text: Math.round(overlay.zoom * 100) + "%"
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: Text.AlignHCenter
            }

            DActionButton {
                iconName: "zoom_in"
                enabled: PreviewView.canZoom(overlay.zoom, 1)
                tooltipText: I18n.tr("Zoom in", "tooltip on the button zooming the large preview in")
                onClicked: overlay.zoomBy(1)
            }

            DActionButton {
                iconName: "restart_alt"
                tooltipText: I18n.tr("Reset the view", "tooltip on the button restoring zoom and rotation")
                onClicked: overlay.reset()
            }

            DActionButton {
                iconName: "rotate_left"
                tooltipText: I18n.tr("Rotate left", "tooltip on the button turning the large preview left")
                onClicked: overlay.rotateBy(-90)
            }

            DActionButton {
                iconName: "rotate_right"
                tooltipText: I18n.tr("Rotate right", "tooltip on the button turning the large preview right")
                onClicked: overlay.rotateBy(90)
            }
        }

        Shortcut {
            sequences: ["Escape"]
            enabled: overlay.open && !overlay.findOpen
            onActivated: {
                if (content.hasPdfSelection)
                    overlay.pageView.clearSelection();
                else
                    overlay.dismiss();
            }
        }
    }
}
