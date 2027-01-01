pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import "../Common/PreviewView.js" as PreviewView

Item {
    id: root

    property string path: ""
    property string mime: ""
    property int revision: 0
    property bool outlineOpen: false
    property bool notesOpen: true

    property bool loading: false
    property string errorText: ""
    property var slides: []
    property int currentSlide: 0
    property int requestId: 0
    property bool allSelected: false

    readonly property int slideCount: slides.length
    readonly property var activeSlide: (currentSlide >= 0 && currentSlide < slides.length) ? slides[currentSlide] : null
    readonly property bool hasNotes: (activeSlide?.notes ?? "") !== ""
    readonly property bool singleImageSlide: {
        const b = activeSlide?.blocks ?? [];
        return b.length === 1 && b[0].type === "image" && (b[0].src ?? "") !== "";
    }

    readonly property bool hasSelection: allSelected || blockArea.active

    function slideLabel(index) {
        return I18n.tr("Slide %1", "slide outline entry when the slide has no title, %1 is its number").arg(index + 1);
    }

    function load() {
        const req = ++requestId;
        allSelected = false;
        if (path === "") {
            slides = [];
            currentSlide = 0;
            return;
        }
        loading = true;
        errorText = "";
        DirectoryService.previewRich(path, {
            "mime": mime
        }, result => {
            if (!root || req !== root.requestId)
                return;
            root.loading = false;
            if (result.error || !result.slides) {
                root.errorText = result.error ?? I18n.tr("This file could not be opened", "large preview placeholder");
                root.slides = [];
                return;
            }
            root.slides = result.slides.items ?? [];
            root.currentSlide = Math.max(0, Math.min(root.currentSlide, root.slides.length - 1));
        });
    }

    function goToSlide(idx) {
        if (slides.length === 0)
            return;
        currentSlide = Math.max(0, Math.min(slides.length - 1, idx));
        slideScroll.contentY = 0;
    }

    function stepSlide(delta) {
        goToSlide(currentSlide + delta);
    }

    function scrollPage(direction) {
        stepSlide(direction);
    }

    function scrollStep(direction) {
        slideScroll.stopMomentum();
        const maxY = Math.max(0, slideScroll.contentHeight - slideScroll.height);
        slideScroll.contentY = Math.max(0, Math.min(maxY, slideScroll.contentY + direction * Theme.fontSizeMedium * 4));
    }

    function selectAll() {
        if (activeSlide)
            allSelected = true;
    }

    function copyAllText() {
        PreviewHooks.copyText(PreviewView.slideToPlainText(activeSlide), I18n.tr("Copied", "toast after copying files"));
    }

    function copyAllSlides() {
        PreviewHooks.copyText(PreviewView.slidesToPlainText(slides, slideLabel), I18n.tr("Copied all text", "toast after copying the whole text of a previewed file"));
    }

    function clearSelection() {
        allSelected = false;
        blockArea.clear();
    }

    function copySelectionOrAll(selection) {
        if (!allSelected && PreviewHooks.copyText(selection ?? blockArea.selectedText(), I18n.tr("Copied", "toast after copying files")))
            return;
        copyAllText();
    }

    function openMenu(source, pointX, pointY, context) {
        const rows = ctxMenu.contextRows(allSelected ? null : Object.assign({}, context, {
            "selection": context?.selection || blockArea.selectedText()
        }));
        if (rows.length > 0)
            rows.push({
                "separator": true
            });
        rows.push(ctxMenu.selectAllRow(root));
        rows.push({
            "label": I18n.tr("Copy slide text", "context menu entry copying the text and notes of the slide on screen"),
            "icon": "content_copy",
            "action": () => root.copyAllText()
        });
        if (slideCount > 1)
            rows.push({
                "label": I18n.tr("Copy all slides", "context menu entry copying the text of every slide"),
                "icon": "library_books",
                "action": () => root.copyAllSlides()
            });
        ctxMenu.present(source, pointX, pointY, rows);
    }

    onActiveSlideChanged: clearSelection()
    onPathChanged: {
        currentSlide = 0;
        reloadTimer.restart();
    }
    onMimeChanged: reloadTimer.restart()
    onRevisionChanged: load()

    Timer {
        id: reloadTimer

        interval: 0
        onTriggered: root.load()
    }

    PreviewMenu {
        id: ctxMenu
    }

    PreviewOutline {
        id: slideOutline

        visible: root.outlineOpen && root.slideCount > 0
        anchors.top: parent.top
        anchors.bottom: navBar.top
        anchors.bottomMargin: Theme.spacingS
        anchors.left: parent.left
        minimumWidth: 130
        maximumWidth: 240
        items: root.slides.map((slide, i) => ({
                    "title": slide.title ? `${i + 1}. ${slide.title}` : root.slideLabel(i)
                }))
        isCurrent: (item, index) => index === root.currentSlide
        onActivated: index => root.goToSlide(index)
    }

    Rectangle {
        id: slideCard

        anchors.top: parent.top
        anchors.left: slideOutline.visible ? slideOutline.right : parent.left
        anchors.leftMargin: slideOutline.visible ? Theme.spacingM : 0
        anchors.right: parent.right
        anchors.bottom: notesBox.visible ? notesBox.top : navBar.top
        anchors.bottomMargin: Theme.spacingS
        radius: Theme.cornerRadiusM
        color: Theme.surfaceContainer
        border.width: Theme.outlineWidth
        border.color: root.allSelected ? Theme.primary : Theme.outlineVariant
        visible: !root.loading && root.errorText === "" && root.activeSlide !== null

        MouseArea {
            id: slideBackdrop

            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPressed: mouse => {
                if (mouse.button === Qt.RightButton) {
                    root.openMenu(slideBackdrop, mouse.x, mouse.y, null);
                    return;
                }
                root.allSelected = false;
                mouse.accepted = false;
            }
        }

        Image {
            id: heroSlideImage

            visible: root.singleImageSlide
            anchors.fill: parent
            anchors.margins: Theme.spacingM
            source: visible ? FilePaths.toFileUrl(root.activeSlide.blocks[0].src) : ""
            sourceSize.width: PreviewView.decodeWidth(width, Screen.devicePixelRatio)
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onPressed: mouse => root.openMenu(heroSlideImage, mouse.x, mouse.y, {
                        "image": root.activeSlide.blocks[0].src
                    })
            }
        }

        DFlickable {
            id: slideScroll

            visible: !root.singleImageSlide
            anchors.fill: parent
            anchors.margins: Theme.spacingL
            clip: true
            contentWidth: width
            contentHeight: slideContent.implicitHeight

            Column {
                id: slideContent

                width: Math.min(1120, slideScroll.width)
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.spacingM

                Repeater {
                    model: root.activeSlide?.blocks ?? []

                    Item {
                        id: blk

                        required property var modelData

                        readonly property string bType: modelData.type ?? ""

                        width: slideContent.width
                        height: blkCol.implicitHeight

                        Column {
                            id: blkCol

                            width: parent.width
                            spacing: Theme.spacingXS

                            PreviewRichText {
                                visible: blk.bType === "heading" || blk.bType === "paragraph"
                                width: parent.width
                                host: root
                                blockSelection: blockArea
                                runs: blk.modelData.runs
                                font.pixelSize: blk.bType === "heading" ? Theme.fontSizeXLarge : Theme.fontSizeMedium
                                font.weight: blk.bType === "heading" ? Theme.shiftedFontWeight(Font.Bold) : Theme.fontWeight
                            }

                            Image {
                                id: slideImage

                                visible: blk.bType === "image" && (blk.modelData.src ?? "") !== ""
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: parent.width
                                height: status === Image.Ready && implicitWidth > 0
                                    ? Math.min(Math.max(380, slideScroll.height * 0.85), implicitHeight * (width / implicitWidth))
                                    : 0
                                source: visible ? FilePaths.toFileUrl(blk.modelData.src) : ""
                                sourceSize.width: PreviewView.decodeWidth(width, Screen.devicePixelRatio)
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                smooth: true

                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.RightButton
                                    onPressed: mouse => root.openMenu(slideImage, mouse.x, mouse.y, {
                                            "image": blk.modelData.src
                                        })
                                }
                            }

                            PreviewTableBlock {
                                visible: blk.bType === "table"
                                width: parent.width
                                maxWidth: parent.width
                                maxRows: 25
                                bordered: false
                                host: root
                                blockSelection: blockArea
                                blockData: blk.bType === "table" ? blk.modelData : ({})
                            }
                        }
                    }
                }
            }

            PreviewBlockSelection {
                id: blockArea

                width: slideScroll.width
                height: Math.max(slideScroll.height, slideScroll.contentHeight)
                host: root
                flickable: slideScroll
            }
        }
    }

    Rectangle {
        id: notesBox

        visible: root.notesOpen && root.hasNotes
        anchors.left: slideCard.left
        anchors.right: slideCard.right
        anchors.bottom: navBar.top
        anchors.bottomMargin: Theme.spacingS
        height: visible ? Math.min(120, notesEdit.implicitHeight + Theme.spacingM * 2 + 18) : 0
        radius: Theme.cornerRadiusS
        color: Theme.surfaceContainerHigh
        border.width: Theme.outlineWidth
        border.color: Theme.outlineVariant

        Column {
            anchors.fill: parent
            anchors.margins: Theme.spacingS
            spacing: Theme.spacingXXS

            StyledText {
                text: I18n.tr("Speaker notes", "label above slide speaker notes in preview")
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightMedium
            }

            DFlickable {
                width: parent.width
                height: Math.max(20, parent.height - 20)
                clip: true
                contentWidth: width
                contentHeight: notesEdit.implicitHeight

                PreviewSelectableText {
                    id: notesEdit

                    width: parent.width
                    host: root
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    text: root.activeSlide?.notes ?? ""
                    font.pixelSize: Theme.fontSizeSmall
                }
            }
        }
    }

    RowLayout {
        id: navBar

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: Theme.spacingS

        DActionButton {
            visible: root.width >= 320
            iconName: "first_page"
            enabled: root.currentSlide > 0
            tooltipText: I18n.tr("First slide", "tooltip on button jumping to first slide")
            onClicked: root.goToSlide(0)
        }

        DActionButton {
            iconName: "chevron_left"
            enabled: root.currentSlide > 0
            tooltipText: I18n.tr("Previous slide", "tooltip on button going to previous slide")
            onClicked: root.stepSlide(-1)
        }

        StyledText {
            Layout.fillWidth: true
            text: root.slideCount > 0
                ? (root.width < 320
                    ? `${root.currentSlide + 1} / ${root.slideCount}`
                    : I18n.tr("Slide %1 of %2", "slide counter in presentation preview").arg(root.currentSlide + 1).arg(root.slideCount))
                : ""
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        DActionButton {
            visible: root.hasNotes
            iconName: "sticky_note_2"
            tooltipText: I18n.tr("Toggle speaker notes", "tooltip on button toggling speaker notes")
            onClicked: root.notesOpen = !root.notesOpen
        }

        DActionButton {
            iconName: "chevron_right"
            enabled: root.currentSlide < root.slideCount - 1
            tooltipText: I18n.tr("Next slide", "tooltip on button going to next slide")
            onClicked: root.stepSlide(1)
        }

        DActionButton {
            visible: root.width >= 320
            iconName: "last_page"
            enabled: root.currentSlide < root.slideCount - 1
            tooltipText: I18n.tr("Last slide", "tooltip on button jumping to last slide")
            onClicked: root.goToSlide(root.slideCount - 1)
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
