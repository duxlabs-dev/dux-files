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
    property bool outlineOpen: false

    property bool loading: false
    property string errorText: ""
    property var blocks: []
    property var outline: []
    property var warnings: []
    property bool sourceToggle: false
    property int requestId: 0
    property int blockPage: 0
    property int pendingLocalJump: -1

    readonly property int blockPageSize: 300
    readonly property int pageCount: Math.max(1, Math.ceil(blocks.length / blockPageSize))
    readonly property var visibleBlocks: blocks.slice(blockPage * blockPageSize, (blockPage + 1) * blockPageSize)
    readonly property bool hasOutline: outline.length > 0
    readonly property int sectionCount: outline.length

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

    function load() {
        const req = ++requestId;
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
        DirectoryService.previewRich(path, {
            "mime": mime
        }, result => {
            if (!root || req !== root.requestId)
                return;
            root.loading = false;
            if (result.error) {
                root.errorText = result.error;
                root.blocks = [];
                root.outline = [];
                root.blockPage = 0;
                return;
            }
            root.blockPage = 0;
            root.pendingLocalJump = -1;
            root.blocks = result.blocks ?? [];
            root.outline = result.outline ?? [];
            root.warnings = result.warnings ?? [];
            root.sourceToggle = result.sourceToggle === true;
            docFlick.stopMomentum();
            docFlick.contentY = 0;
        });
    }

    function scrollToLocalIndex(localIdx) {
        if (localIdx < 0 || localIdx >= blockRepeater.count)
            return;
        const item = blockRepeater.itemAt(localIdx);
        if (!item)
            return;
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

    onPathChanged: load()

    Component {
        id: textBlockComp

        TextEdit {
            id: textBlock

            property var blockData: ({})
            property real maxWidth: 600

            readonly property string bType: blockData?.type ?? ""

            width: maxWidth
            readOnly: true
            selectByMouse: true
            textFormat: TextEdit.RichText
            wrapMode: TextEdit.Wrap
            text: PreviewView.runsToRichText(blockData?.runs, String(Theme.primary))
            color: Theme.surfaceText
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            font.pixelSize: {
                if (bType !== "heading")
                    return Theme.fontSizeMedium;
                const lvl = blockData?.level ?? 1;
                if (lvl === 1)
                    return Theme.fontSizeLarge + 6;
                if (lvl === 2)
                    return Theme.fontSizeLarge + 2;
                return Theme.fontSizeLarge;
            }
            font.weight: bType === "heading" ? Theme.shiftedFontWeight(Font.Bold) : Theme.fontWeight
            onLinkActivated: link => {
                if (/^(https?|mailto):/i.test(link))
                    DuxFilesService.openUri(link);
            }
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

            TextEdit {
                id: quoteEdit

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Theme.spacingM
                anchors.rightMargin: Theme.spacingS
                anchors.topMargin: Theme.spacingS
                readOnly: true
                selectByMouse: true
                textFormat: TextEdit.RichText
                wrapMode: TextEdit.Wrap
                text: PreviewView.runsToRichText(quoteBox.blockData?.runs, String(Theme.primary))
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

            TextEdit {
                id: codeEdit

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Theme.spacingM
                anchors.rightMargin: Theme.spacingM
                anchors.topMargin: Theme.spacingM
                readOnly: true
                selectByMouse: true
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                text: codeBox.blockData?.text ?? ""
                color: Theme.surfaceText
                selectionColor: Theme.primary
                selectedTextColor: Theme.primaryText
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
                            return listCol.blockData?.ordered ? `${listRow.index + 1}.` : "•";
                        }
                        color: listRow.modelData.checked === true ? Theme.primary : Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeMedium
                    }

                    TextEdit {
                        width: Math.max(1, listRow.width - listRow.leftPadding - 28)
                        readOnly: true
                        selectByMouse: true
                        textFormat: TextEdit.RichText
                        wrapMode: TextEdit.Wrap
                        text: PreviewView.runsToRichText(listRow.modelData.runs, String(Theme.primary))
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                        onLinkActivated: link => {
                            if (/^(https?|mailto):/i.test(link))
                                DuxFilesService.openUri(link);
                        }
                    }
                }
            }
        }
    }

    Component {
        id: tableBlockComp

        Rectangle {
            id: tblBox

            property var blockData: ({})
            property real maxWidth: 600

            readonly property var headerCells: blockData?.headers ?? []
            readonly property var bodyRows: (blockData?.rows ?? []).slice(0, 40)
            readonly property int colCount: {
                let n = headerCells.length;
                for (let i = 0; i < bodyRows.length; i++)
                    n = Math.max(n, (bodyRows[i] ?? []).length);
                return Math.max(1, n);
            }
            readonly property real innerWidth: Math.max(1, width - Theme.spacingS * 2)
            readonly property real colGap: Theme.spacingS
            readonly property real minColWidth: 80
            readonly property real colWidth: Math.max(minColWidth, (innerWidth - colGap * Math.max(0, colCount - 1)) / colCount)
            readonly property real tableWidth: colCount * colWidth + colGap * Math.max(0, colCount - 1)
            readonly property bool needsHScroll: tableWidth > innerWidth + 1

            width: maxWidth
            implicitHeight: tblCol.implicitHeight + Theme.spacingS * 2 + (needsHScroll ? Theme.spacingS + 6 : 0)
            height: implicitHeight
            radius: Theme.cornerRadiusS
            color: Theme.surfaceContainer
            border.width: Theme.outlineWidth
            border.color: Theme.outlineVariant
            clip: true

            DFlickable {
                id: tblFlick

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.spacingS
                height: tblCol.implicitHeight + (tblBox.needsHScroll ? Theme.spacingS + 6 : 0)
                horizontal: true
                fadeEdges: false
                showScrollBar: tblBox.needsHScroll
                wheelEnabled: tblBox.needsHScroll
                interactive: tblBox.needsHScroll
                clip: true
                contentWidth: Math.max(width, tblBox.tableWidth)
                contentHeight: tblCol.implicitHeight

                Column {
                    id: tblCol

                    width: tblFlick.contentWidth
                    spacing: Theme.spacingXS

                    Row {
                        visible: tblBox.headerCells.length > 0
                        width: tblCol.width
                        spacing: tblBox.colGap

                        Repeater {
                            model: tblBox.headerCells

                            StyledText {
                                required property string modelData

                                width: tblBox.colWidth
                                text: modelData
                                color: Theme.surfaceText
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Theme.shiftedFontWeight(Font.Bold)
                                wrapMode: Text.Wrap
                            }
                        }
                    }

                    Repeater {
                        model: tblBox.bodyRows

                        Row {
                            id: tRow

                            required property var modelData
                            width: tblCol.width
                            spacing: tblBox.colGap

                            Repeater {
                                model: tRow.modelData ?? []

                                StyledText {
                                    required property string modelData

                                    width: tblBox.colWidth
                                    text: modelData
                                    color: Theme.surfaceVariantText
                                    font.pixelSize: Theme.fontSizeSmall
                                    wrapMode: Text.Wrap
                                }
                            }
                        }
                    }
                }
            }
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
            height: status === Image.Ready ? Math.min(420, sourceSize.height * (width / Math.max(1, sourceSize.width))) : 0
            source: imgSrc !== "" ? FilePaths.toFileUrl(imgSrc) : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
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
                Layout.preferredHeight: 1
                color: Theme.outlineVariant
            }

            StyledText {
                text: I18n.tr("Page %1", "page break label inside document preview").arg(blockData?.page ?? 2)
                color: Theme.surfaceVariantText
                font.pixelSize: Theme.fontSizeSmall
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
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
            height: 1
            color: Theme.outlineVariant
        }
    }

    Rectangle {
        id: outlinePanel

        visible: root.outlineOpen && root.hasOutline
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        width: visible ? Math.min(250, Math.max(140, root.width * 0.35)) : 0
        color: Theme.surfaceContainer
        radius: Theme.cornerRadiusM
        border.width: Theme.outlineWidth
        border.color: Theme.outlineVariant

        DListView {
            anchors.fill: parent
            anchors.margins: Theme.spacingXS
            clip: true
            model: root.outline
            spacing: 2

            delegate: Rectangle {
                id: secRow

                required property var modelData

                width: ListView.view ? ListView.view.width : 0
                height: Math.max(28, secText.implicitHeight + Theme.spacingXS * 2)
                radius: Theme.cornerRadiusS
                color: secMouse.containsMouse ? Theme.surfaceContainerHigh : "transparent"

                StyledText {
                    id: secText

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: Theme.spacingS + Math.max(0, Math.min((secRow.modelData.level ?? 1) - 1, 4)) * Theme.spacingM
                    anchors.rightMargin: Theme.spacingS
                    anchors.verticalCenter: parent.verticalCenter
                    text: secRow.modelData.title ?? ""
                    color: Theme.surfaceText
                    font.pixelSize: Theme.fontSizeSmall
                    elide: Text.ElideRight
                }

                MouseArea {
                    id: secMouse

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.jumpToBlock(secRow.modelData.target ?? 0)
                }
            }
        }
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

                anchors.fill: parent
                anchors.margins: Theme.spacingS
                text: root.warnings.map(w => w.message).join(" · ")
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
