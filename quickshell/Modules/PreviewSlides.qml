pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser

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

    readonly property int slideCount: slides.length
    readonly property var activeSlide: (currentSlide >= 0 && currentSlide < slides.length) ? slides[currentSlide] : null
    readonly property bool hasNotes: (activeSlide?.notes ?? "") !== ""
    readonly property bool singleImageSlide: {
        const b = activeSlide?.blocks ?? [];
        return b.length === 1 && b[0].type === "image" && (b[0].src ?? "") !== "";
    }

    function load() {
        const req = ++requestId;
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

    Rectangle {
        id: slideOutline

        visible: root.outlineOpen && root.slideCount > 0
        anchors.top: parent.top
        anchors.bottom: navBar.top
        anchors.bottomMargin: Theme.spacingS
        anchors.left: parent.left
        width: visible ? Math.min(240, Math.max(130, root.width * 0.35)) : 0
        color: Theme.surfaceContainer
        radius: Theme.cornerRadiusM
        border.width: Theme.outlineWidth
        border.color: Theme.outlineVariant

        DListView {
            anchors.fill: parent
            anchors.margins: Theme.spacingXS
            clip: true
            model: root.slides
            spacing: 2

            delegate: Rectangle {
                id: sRow

                required property var modelData
                required property int index

                readonly property bool selected: index === root.currentSlide

                width: ListView.view.width
                height: Math.max(30, sTitle.implicitHeight + Theme.spacingXS * 2)
                radius: Theme.cornerRadiusS
                color: selected ? Theme.primaryContainer : (sMouse.containsMouse ? Theme.surfaceContainerHigh : "transparent")

                StyledText {
                    id: sTitle

                    anchors.fill: parent
                    anchors.leftMargin: Theme.spacingS
                    anchors.rightMargin: Theme.spacingS
                    verticalAlignment: Text.AlignVCenter
                    text: `${sRow.index + 1}. ${sRow.modelData.title ?? ""}`
                    color: sRow.selected ? Theme.onPrimaryContainer : Theme.surfaceText
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: sRow.selected ? Theme.fontWeightMedium : Theme.fontWeight
                    elide: Text.ElideRight
                }

                MouseArea {
                    id: sMouse

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.goToSlide(sRow.index)
                }
            }
        }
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
        border.color: Theme.outlineVariant
        visible: !root.loading && root.errorText === "" && root.activeSlide !== null

        Image {
            id: heroSlideImage

            visible: root.singleImageSlide
            anchors.fill: parent
            anchors.margins: Theme.spacingM
            source: visible ? FilePaths.toFileUrl(root.activeSlide.blocks[0].src) : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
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
                                runs: blk.modelData.runs
                                font.pixelSize: blk.bType === "heading" ? Theme.fontSizeLarge + 6 : Theme.fontSizeMedium + 1
                                font.weight: blk.bType === "heading" ? Theme.shiftedFontWeight(Font.Bold) : Theme.fontWeight
                            }

                            Image {
                                visible: blk.bType === "image" && (blk.modelData.src ?? "") !== ""
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: parent.width
                                height: status === Image.Ready && sourceSize.width > 0
                                    ? Math.min(Math.max(380, slideScroll.height * 0.85), sourceSize.height * (width / sourceSize.width))
                                    : 0
                                source: visible ? FilePaths.toFileUrl(blk.modelData.src) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                smooth: true
                            }

                            PreviewTableBlock {
                                visible: blk.bType === "table"
                                width: parent.width
                                maxWidth: parent.width
                                maxRows: 25
                                bordered: false
                                blockData: blk.bType === "table" ? blk.modelData : ({})
                            }
                        }
                    }
                }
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

                TextEdit {
                    id: notesEdit

                    width: parent.width
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                    text: root.activeSlide?.notes ?? ""
                    color: Theme.surfaceText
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
