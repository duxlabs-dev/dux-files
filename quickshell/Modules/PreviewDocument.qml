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

    readonly property bool hasOutline: outline.length > 0
    readonly property int sectionCount: outline.length

    function load() {
        const req = ++requestId;
        if (path === "") {
            blocks = [];
            outline = [];
            warnings = [];
            sourceToggle = false;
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
                return;
            }
            root.blocks = result.blocks ?? [];
            root.outline = result.outline ?? [];
            root.warnings = result.warnings ?? [];
            root.sourceToggle = result.sourceToggle === true;
            blockList.positionViewAtBeginning();
        });
    }

    function jumpToBlock(index) {
        if (index >= 0 && index < blocks.length)
            blockList.positionViewAtIndex(index, ListView.Beginning);
    }

    function stepSection(delta) {
        if (outline.length === 0)
            return;
        const topIdx = blockList.indexAt(0, blockList.contentY + 8);
        let cur = 0;
        for (let i = 0; i < outline.length; i++) {
            if (outline[i].target <= topIdx)
                cur = i;
        }
        const next = Math.max(0, Math.min(outline.length - 1, cur + delta));
        jumpToBlock(outline[next].target);
    }

    function scrollPage(direction) {
        blockList.contentY = Math.max(0, Math.min(Math.max(0, blockList.contentHeight - blockList.height), blockList.contentY + direction * blockList.height * 0.85));
    }

    onPathChanged: load()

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

                width: ListView.view.width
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

        DListView {
            id: blockList

            anchors.top: warningBanner.visible ? warningBanner.bottom : parent.top
            anchors.topMargin: warningBanner.visible ? Theme.spacingS : 0
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            clip: true
            spacing: Theme.spacingM
            model: root.blocks
            visible: !root.loading && root.errorText === ""

            delegate: Item {
                id: blockItem

                required property var modelData
                required property int index

                readonly property string bType: modelData.type ?? ""
                readonly property real maxWidth: Math.min(880, ListView.view.width - Theme.spacingL)

                width: ListView.view.width
                height: blockColumn.implicitHeight

                Column {
                    id: blockColumn

                    anchors.horizontalCenter: parent.horizontalCenter
                    width: blockItem.maxWidth
                    spacing: Theme.spacingXS

                    // Heading / Paragraph
                    TextEdit {
                        visible: blockItem.bType === "heading" || blockItem.bType === "paragraph"
                        width: parent.width
                        readOnly: true
                        selectByMouse: true
                        textFormat: TextEdit.RichText
                        wrapMode: TextEdit.Wrap
                        text: PreviewView.runsToRichText(blockItem.modelData.runs, String(Theme.primary))
                        color: Theme.surfaceText
                        selectionColor: Theme.primary
                        selectedTextColor: Theme.primaryText
                        font.pixelSize: {
                            if (blockItem.bType !== "heading")
                                return Theme.fontSizeMedium;
                            const lvl = blockItem.modelData.level ?? 1;
                            if (lvl === 1)
                                return Theme.fontSizeLarge + 6;
                            if (lvl === 2)
                                return Theme.fontSizeLarge + 2;
                            return Theme.fontSizeLarge;
                        }
                        font.weight: blockItem.bType === "heading" ? Theme.shiftedFontWeight(Font.Bold) : Theme.fontWeight
                        onLinkActivated: link => {
                            if (/^(https?|mailto):/i.test(link))
                                DuxFilesService.openUri(link);
                        }
                    }

                    // Blockquote
                    Rectangle {
                        visible: blockItem.bType === "blockquote"
                        width: parent.width
                        height: quoteEdit.implicitHeight + Theme.spacingS * 2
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
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: Theme.spacingM
                            anchors.rightMargin: Theme.spacingS
                            readOnly: true
                            selectByMouse: true
                            textFormat: TextEdit.RichText
                            wrapMode: TextEdit.Wrap
                            text: PreviewView.runsToRichText(blockItem.modelData.runs, String(Theme.primary))
                            color: Theme.surfaceVariantText
                            font.pixelSize: Theme.fontSizeMedium
                            font.italic: true
                        }
                    }

                    // Code block
                    Rectangle {
                        visible: blockItem.bType === "code"
                        width: parent.width
                        height: codeEdit.implicitHeight + Theme.spacingM * 2
                        radius: Theme.cornerRadiusM
                        color: Theme.surfaceContainer
                        border.width: Theme.outlineWidth
                        border.color: Theme.outlineVariant

                        TextEdit {
                            id: codeEdit

                            anchors.fill: parent
                            anchors.margins: Theme.spacingM
                            readOnly: true
                            selectByMouse: true
                            textFormat: TextEdit.PlainText
                            wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                            text: blockItem.modelData.text ?? ""
                            color: Theme.surfaceText
                            selectionColor: Theme.primary
                            selectedTextColor: Theme.primaryText
                            font.family: Theme.defaultMonoFontFamily
                            font.pixelSize: Theme.fontSizeSmall
                        }
                    }

                    // List
                    Column {
                        visible: blockItem.bType === "list"
                        width: parent.width
                        spacing: Theme.spacingXS

                        Repeater {
                            model: blockItem.bType === "list" ? (blockItem.modelData.items ?? []) : []

                            Row {
                                id: listRow

                                required property var modelData
                                required property int index

                                width: parent.width
                                leftPadding: Math.min(modelData.depth ?? 0, 6) * Theme.spacingM
                                spacing: Theme.spacingS

                                StyledText {
                                    text: {
                                        if (listRow.modelData.checked === true)
                                            return "☑";
                                        if (listRow.modelData.checked === false)
                                            return "☐";
                                        return blockItem.modelData.ordered ? `${listRow.index + 1}.` : "•";
                                    }
                                    color: listRow.modelData.checked === true ? Theme.primary : Theme.surfaceVariantText
                                    font.pixelSize: Theme.fontSizeMedium
                                }

                                TextEdit {
                                    width: Math.max(80, parent.width - parent.leftPadding - 28)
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

                    // Embedded table
                    Rectangle {
                        visible: blockItem.bType === "table"
                        width: parent.width
                        height: tblCol.implicitHeight + Theme.spacingS * 2
                        radius: Theme.cornerRadiusS
                        color: Theme.surfaceContainer
                        border.width: Theme.outlineWidth
                        border.color: Theme.outlineVariant

                        Column {
                            id: tblCol

                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: Theme.spacingS
                            spacing: Theme.spacingXS

                            Row {
                                visible: (blockItem.modelData.headers ?? []).length > 0
                                width: parent.width
                                spacing: Theme.spacingS

                                Repeater {
                                    model: blockItem.bType === "table" ? (blockItem.modelData.headers ?? []) : []

                                    StyledText {
                                        required property string modelData
                                        width: Math.max(60, (tblCol.width - Theme.spacingS * Math.max(0, (blockItem.modelData.headers ?? []).length - 1)) / Math.max(1, (blockItem.modelData.headers ?? []).length))
                                        text: modelData
                                        color: Theme.surfaceText
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.weight: Theme.shiftedFontWeight(Font.Bold)
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }

                            Repeater {
                                model: blockItem.bType === "table" ? (blockItem.modelData.rows ?? []).slice(0, 40) : []

                                Row {
                                    id: tRow

                                    required property var modelData
                                    width: parent.width
                                    spacing: Theme.spacingS

                                    Repeater {
                                        model: tRow.modelData ?? []

                                        StyledText {
                                            required property string modelData
                                            width: Math.max(60, (tblCol.width - Theme.spacingS * Math.max(0, (tRow.modelData ?? []).length - 1)) / Math.max(1, (tRow.modelData ?? []).length))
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

                    // Embedded / local image
                    Image {
                        visible: blockItem.bType === "image" && (blockItem.modelData.src ?? "") !== ""
                        width: Math.min(parent.width, 640)
                        height: status === Image.Ready ? Math.min(420, implicitHeight * (width / Math.max(1, implicitWidth))) : 0
                        source: visible ? FilePaths.toFileUrl(blockItem.modelData.src) : ""
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        smooth: true
                    }

                    // Page break marker
                    RowLayout {
                        visible: blockItem.bType === "page_break"
                        width: parent.width
                        spacing: Theme.spacingS

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.outlineVariant
                        }

                        StyledText {
                            text: I18n.tr("Page %1", "page break label inside document preview").arg(blockItem.modelData.page ?? 2)
                            color: Theme.surfaceVariantText
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.outlineVariant
                        }
                    }

                    // Thematic break
                    Rectangle {
                        visible: blockItem.bType === "thematic_break"
                        width: parent.width
                        height: 1
                        color: Theme.outlineVariant
                    }
                }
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
