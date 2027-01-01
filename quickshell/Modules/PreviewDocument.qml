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
    property var files: DirectoryService

    property bool loading: false
    property string errorText: ""
    property var blocks: []
    property var outline: []
    property var warnings: []
    property bool sourceToggle: false
    property int requestId: 0
    property int blockPage: 0
    property int pendingLocalJump: -1
    property bool allSelected: false

    readonly property int blockPageSize: 300
    readonly property int pageCount: Math.max(1, Math.ceil(blocks.length / blockPageSize))
    readonly property var visibleBlocks: blocks.slice(blockPage * blockPageSize, (blockPage + 1) * blockPageSize)
    readonly property bool hasOutline: outline.length > 0
    readonly property int sectionCount: outline.length
    readonly property bool hasSelection: allSelected || blockArea.active

    function componentFor(bType) {
        switch (bType) {
        case "heading":
        case "paragraph":
            return textBlockComp;
        case "blockquote":
            return quoteBlockComp;
        case "code":
            return codeBlockComp;
        case "list":
            return listBlockComp;
        case "table":
            return tableBlockComp;
        case "image":
            return imageBlockComp;
        case "page_break":
            return pageBreakComp;
        case "thematic_break":
            return thematicBreakComp;
        default:
            return null;
        }
    }

    function warningText(w) {
        const count = w?.count ?? 0;
        switch (w?.code) {
        case "input_truncated":
            return I18n.tr("Only the beginning of this document is shown", "preview warning when a document is too large to read whole");
        case "blocks_capped":
            return I18n.tr("Preview stops at the block limit", "preview warning when a document has more paragraphs, headings or tables than the preview shows");
        case "remote_image_blocked":
            return I18n.tr("Remote images blocked: %1", "preview warning, images on the web are not loaded to avoid network requests, %1 is how many").arg(count);
        case "asset_escape_blocked":
            return I18n.tr("Images outside the document folder skipped: %1", "preview warning, %1 is how many images point outside the folder of the document").arg(count);
        case "unsafe_content_omitted":
            return I18n.tr("Scripts and embedded content omitted: %1", "preview warning for html files, %1 is how many scripts, frames or embedded objects were left out").arg(count);
        default:
            return w?.message ?? "";
        }
    }

    function load(keepPosition) {
        const req = ++requestId;
        allSelected = false;
        if (path === "") {
            blocks = [];
            outline = [];
            warnings = [];
            sourceToggle = false;
            blockPage = 0;
            pendingLocalJump = -1;
            docFlick.stopMomentum();
            docFlick.contentY = 0;
            return;
        }
        loading = true;
        errorText = "";
        files.previewRich(path, {
            "mime": mime
        }, result => {
            if (!root || req !== root.requestId)
                return;
            root.loading = false;
            if (result.error) {
                root.errorText = result.error;
                root.blocks = [];
                root.outline = [];
                root.warnings = [];
                root.sourceToggle = false;
                root.blockPage = 0;
                root.pendingLocalJump = -1;
                return;
            }
            const page = keepPosition === true ? root.blockPage : 0;
            const scroll = keepPosition === true ? docFlick.contentY : 0;
            root.pendingLocalJump = -1;
            root.blocks = result.blocks ?? [];
            root.blockPage = Math.min(page, root.pageCount - 1);
            root.outline = result.outline ?? [];
            root.warnings = result.warnings ?? [];
            root.sourceToggle = result.sourceToggle === true;
            docFlick.stopMomentum();
            docColumn.forceLayout();
            docFlick.contentY = root.blockPage === page ? Math.max(0, Math.min(docFlick.contentHeight - docFlick.height, scroll)) : 0;
        });
    }

    function scrollToLocalIndex(localIdx) {
        if (localIdx < 0 || localIdx >= blockRepeater.count)
            return;
        const item = blockRepeater.itemAt(localIdx);
        if (!item)
            return;
        // Right after a part change the blocks have no position yet.
        docColumn.forceLayout();
        docFlick.stopMomentum();
        const maxY = Math.max(0, docFlick.contentHeight - docFlick.height);
        docFlick.contentY = Math.max(0, Math.min(maxY, item.y));
    }

    function jumpToBlock(index) {
        if (index < 0 || index >= blocks.length)
            return;
        const targetPage = Math.floor(index / blockPageSize);
        const localIdx = index % blockPageSize;
        if (targetPage !== blockPage) {
            pendingLocalJump = localIdx;
            blockPage = targetPage;
            Qt.callLater(() => {
                if (pendingLocalJump >= 0) {
                    const idx = pendingLocalJump;
                    pendingLocalJump = -1;
                    scrollToLocalIndex(idx);
                }
            });
            return;
        }
        scrollToLocalIndex(localIdx);
    }

    function jumpToAnchor(link) {
        const target = PreviewView.anchorTarget(outline, link);
        if (target >= 0)
            jumpToBlock(target);
    }

    function goToPage(nextPage) {
        const clamped = Math.max(0, Math.min(pageCount - 1, nextPage));
        if (clamped === blockPage)
            return;
        pendingLocalJump = -1;
        blockPage = clamped;
        docFlick.stopMomentum();
        docFlick.contentY = 0;
    }

    function currentTopBlockIndex() {
        const base = blockPage * blockPageSize;
        const threshold = docFlick.contentY + 8;
        let top = base;
        for (let i = 0; i < blockRepeater.count; i++) {
            const item = blockRepeater.itemAt(i);
            if (!item)
                continue;
            if (item.y <= threshold)
                top = base + i;
            else
                break;
        }
        return top;
    }

    function stepSection(delta) {
        if (outline.length === 0)
            return;
        const topIdx = currentTopBlockIndex();
        let cur = 0;
        for (let i = 0; i < outline.length; i++) {
            if (outline[i].target <= topIdx)
                cur = i;
        }
        const next = Math.max(0, Math.min(outline.length - 1, cur + delta));
        jumpToBlock(outline[next].target);
    }

    function scrollPage(direction) {
        docFlick.stopMomentum();
        const maxY = Math.max(0, docFlick.contentHeight - docFlick.height);
        docFlick.contentY = Math.max(0, Math.min(maxY, docFlick.contentY + direction * docFlick.height * 0.85));
    }

    function scrollStep(direction) {
        docFlick.stopMomentum();
        const maxY = Math.max(0, docFlick.contentHeight - docFlick.height);
        docFlick.contentY = Math.max(0, Math.min(maxY, docFlick.contentY + direction * Theme.fontSizeMedium * 4));
    }

    function selectAll() {
        if (blocks.length > 0)
            allSelected = true;
    }

    function copyAllText() {
        PreviewHooks.copyText(PreviewView.blocksToPlainText(blocks), I18n.tr("Copied all text", "toast after copying the whole text of a previewed file"));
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
            "label": I18n.tr("Copy all text", "context menu entry copying the whole text of a previewed file"),
            "icon": "content_copy",
            "action": () => root.copyAllText()
        });
        ctxMenu.present(source, pointX, pointY, rows);
    }

    onVisibleBlocksChanged: blockArea.clear()
    onPathChanged: reloadTimer.restart()
    onMimeChanged: reloadTimer.restart()
    onRevisionChanged: load(!loading)

    PreviewMenu {
        id: ctxMenu
    }

    Timer {
        id: reloadTimer

        interval: 0
        onTriggered: root.load()
    }

    Component {
        id: textBlockComp

        PreviewRichText {
            id: textBlock

            property var blockData: ({})
            property real maxWidth: 600

            readonly property string bType: blockData?.type ?? ""

            width: maxWidth
            host: root
            blockSelection: blockArea
            runs: blockData?.runs
            onAnchorActivated: link => root.jumpToAnchor(link)
            font.pixelSize: {
                if (bType !== "heading")
                    return Theme.fontSizeMedium;
                switch (blockData?.level ?? 1) {
                case 1:
                    return Theme.fontSizeXXLarge;
                case 2:
                    return Theme.fontSizeXLarge;
                case 3:
                    return Theme.fontSizeLarge;
                default:
                    return Theme.fontSizeMedium;
                }
            }
            font.weight: bType === "heading" ? Theme.shiftedFontWeight(Font.Bold) : Theme.fontWeight
        }
    }

    Component {
        id: quoteBlockComp

        Rectangle {
            id: quoteBox

            property var blockData: ({})
            property real maxWidth: 600

            width: maxWidth
            implicitHeight: quoteEdit.contentHeight + Theme.spacingS * 2
            height: implicitHeight
            radius: Theme.cornerRadiusS
            color: Theme.surfaceContainer

            Rectangle {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                width: 3
                radius: 2
                color: Theme.primary
            }

            PreviewRichText {
                id: quoteEdit

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Theme.spacingM
                anchors.rightMargin: Theme.spacingS
                anchors.topMargin: Theme.spacingS
                host: root
                blockSelection: blockArea
                linePrefix: "> "
                runs: quoteBox.blockData?.runs
                onAnchorActivated: link => root.jumpToAnchor(link)
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeMedium
                font.italic: true
            }
        }
    }

    Component {
        id: codeBlockComp

        Rectangle {
            id: codeBox

            property var blockData: ({})
            property real maxWidth: 600

            width: maxWidth
            implicitHeight: codeEdit.contentHeight + Theme.spacingM * 2
            height: implicitHeight
            radius: Theme.cornerRadiusM
            color: Theme.surfaceContainer
            border.width: Theme.outlineWidth
            border.color: Theme.outlineVariant

            PreviewSelectableText {
                id: codeEdit

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Theme.spacingM
                anchors.rightMargin: Theme.spacingM
                anchors.topMargin: Theme.spacingM
                host: root
                blockSelection: blockArea
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                text: codeBox.blockData?.text ?? ""
                font.family: Theme.defaultMonoFontFamily
                font.pixelSize: Theme.fontSizeSmall
            }
        }
    }

    Component {
        id: listBlockComp

        Column {
            id: listCol

            property var blockData: ({})
            property real maxWidth: 600

            width: maxWidth
            spacing: Theme.spacingXS

            Repeater {
                model: listCol.blockData?.items ?? []

                Row {
                    id: listRow

                    required property var modelData
                    required property int index

                    width: listCol.width
                    leftPadding: Math.min(modelData.depth ?? 0, 6) * Theme.spacingM
                    spacing: Theme.spacingS

                    StyledText {
                        text: {
                            if (listRow.modelData.checked === true)
                                return "☑";
                            if (listRow.modelData.checked === false)
                                return "☐";
                            return listRow.modelData.ordered === true ? `${listRow.modelData.number ?? 0}.` : "•";
                        }
                        color: listRow.modelData.checked === true ? Theme.primary : Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeMedium
                    }

                    PreviewRichText {
                        width: Math.max(1, listRow.width - listRow.leftPadding - 28)
                        host: root
                        blockSelection: blockArea
                        copyGroup: listCol
                        copyPrefix: PreviewView.listItemPrefix(listRow.modelData)
                        runs: listRow.modelData.runs
                        onAnchorActivated: link => root.jumpToAnchor(link)
                        font.pixelSize: Theme.fontSizeMedium
                    }
                }
            }
        }
    }

    Component {
        id: tableBlockComp

        PreviewTableBlock {
            host: root
            blockSelection: blockArea
        }
    }

    Component {
        id: imageBlockComp

        Image {
            id: imgBlock

            property var blockData: ({})
            property real maxWidth: 600

            readonly property string imgSrc: blockData?.src ?? ""

            width: Math.min(maxWidth, 640)
            height: status === Image.Ready && implicitWidth > 0 ? Math.min(420, implicitHeight * (width / implicitWidth)) : 0
            sourceSize.width: PreviewView.decodeWidth(width, Screen.devicePixelRatio)
            source: imgSrc !== "" ? FilePaths.toFileUrl(imgSrc) : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onPressed: mouse => root.openMenu(imgBlock, mouse.x, mouse.y, {
                        "image": imgBlock.imgSrc
                    })
            }
        }
    }

    Component {
        id: pageBreakComp

        RowLayout {
            property var blockData: ({})
            property real maxWidth: 600

            width: maxWidth
            spacing: Theme.spacingS

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.dividerWidth
                color: Theme.outlineVariant
            }

            StyledText {
                text: I18n.tr("Page %1", "page break label inside document preview").arg(blockData?.page ?? 2)
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.dividerWidth
                color: Theme.outlineVariant
            }
        }
    }

    Component {
        id: thematicBreakComp

        Rectangle {
            property var blockData: ({})
            property real maxWidth: 600

            width: maxWidth
            height: Theme.dividerWidth
            color: Theme.outlineVariant
        }
    }

    PreviewOutline {
        id: outlinePanel

        visible: root.outlineOpen && root.hasOutline
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        items: root.outline
        baseLevel: 1
        onActivated: (index, item) => root.jumpToBlock(item.target ?? 0)
    }

    Item {
        id: docHost

        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: outlinePanel.visible ? outlinePanel.right : parent.left
        anchors.leftMargin: outlinePanel.visible ? Theme.spacingM : 0
        anchors.right: parent.right

        Rectangle {
            id: warningBanner

            visible: root.warnings.length > 0
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: visible ? warnText.implicitHeight + Theme.spacingS * 2 : 0
            radius: Theme.cornerRadiusS
            color: Theme.surfaceContainerHigh

            StyledText {
                id: warnText

                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: Theme.spacingS
                text: root.warnings.map(w => root.warningText(w)).filter(t => t !== "").join(" · ")
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
            }
        }

        DFlickable {
            id: docFlick

            anchors.top: warningBanner.visible ? warningBanner.bottom : parent.top
            anchors.topMargin: warningBanner.visible ? Theme.spacingS : 0
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: pageBar.visible ? pageBar.top : parent.bottom
            anchors.bottomMargin: pageBar.visible ? Theme.spacingXS : 0
            clip: true
            contentWidth: width
            contentHeight: docColumn.implicitHeight + Theme.spacingL
            visible: !root.loading && root.errorText === ""

            MouseArea {
                id: docBackdrop

                width: docFlick.width
                height: Math.max(docFlick.height, docFlick.contentHeight)
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onPressed: mouse => {
                    if (mouse.button === Qt.RightButton) {
                        root.openMenu(docBackdrop, mouse.x, mouse.y, null);
                        return;
                    }
                    root.allSelected = false;
                    mouse.accepted = false;
                }
            }

            Column {
                id: docColumn

                readonly property real maxWidth: Math.max(1, Math.min(880, docFlick.width - Theme.spacingL))

                anchors.horizontalCenter: parent.horizontalCenter
                y: Theme.spacingXS
                width: maxWidth
                spacing: Theme.spacingM

                Repeater {
                    id: blockRepeater

                    model: root.visibleBlocks

                    Loader {
                        id: blockLoader

                        required property var modelData
                        required property int index

                        width: docColumn.width
                        sourceComponent: root.componentFor(modelData?.type ?? "")
                        onLoaded: {
                            if (!item)
                                return;
                            item.blockData = Qt.binding(() => blockLoader.modelData);
                            item.maxWidth = Qt.binding(() => docColumn.width);
                        }
                    }
                }
            }

            PreviewBlockSelection {
                id: blockArea

                width: docFlick.width
                height: Math.max(docFlick.height, docFlick.contentHeight)
                host: root
                flickable: docFlick
            }
        }

        RowLayout {
            id: pageBar

            visible: root.pageCount > 1
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            spacing: Theme.spacingS

            DActionButton {
                iconName: "chevron_left"
                enabled: root.blockPage > 0
                tooltipText: I18n.tr("Previous section", "tooltip on button loading previous section of a long document")
                onClicked: root.goToPage(root.blockPage - 1)
            }

            StyledText {
                Layout.fillWidth: true
                text: I18n.tr("Part %1 of %2", "page indicator for very long documents in preview").arg(root.blockPage + 1).arg(root.pageCount)
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
            }

            DActionButton {
                iconName: "chevron_right"
                enabled: root.blockPage < root.pageCount - 1
                tooltipText: I18n.tr("Next section", "tooltip on button loading next section of a long document")
                onClicked: root.goToPage(root.blockPage + 1)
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
}
