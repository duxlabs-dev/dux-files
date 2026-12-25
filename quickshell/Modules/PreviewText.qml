pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Common/PreviewView.js" as PreviewView

Item {
    id: root

    property string path: ""
    property int revision: 0
    property string fileName: ""
    property string searchQuery: ""
    property var files: DirectoryService

    property string contentText: ""
    property bool binary: false
    property bool loading: false
    property string errorText: ""
    property int lineOffset: 0
    property int lineCount: 0
    property int totalLines: 0
    property bool hasMore: false
    property bool scanCapped: false
    property bool lineCut: false
    property int requestId: 0
    property string loadedPath: ""
    property int loadedOffset: -1
    property var matches: []
    property int currentMatch: -1

    readonly property int pageLines: 500
    readonly property int pageMaxBytes: 262144
    readonly property int matchCount: matches.length
    readonly property bool hasPrevPage: lineOffset > 0
    readonly property bool hasNextPage: hasMore

    function clearFile() {
        loadedPath = "";
        loadedOffset = -1;
        contentText = "";
        binary = false;
        lineOffset = 0;
        lineCount = 0;
        totalLines = 0;
        hasMore = false;
        scanCapped = false;
        lineCut = false;
        matches = [];
        currentMatch = -1;
    }

    function loadPage(offset, keepScroll) {
        const req = ++requestId;
        const targetPath = path;
        const targetOffset = Math.max(0, offset);
        if (targetPath === "") {
            loading = false;
            errorText = "";
            clearFile();
            return;
        }
        loading = true;
        errorText = "";
        SyntaxService.ensureProbed();
        files.previewPage(targetPath, targetOffset, pageLines, pageMaxBytes, result => {
            if (!root || req !== root.requestId)
                return;
            root.loading = false;
            if (result.error) {
                root.errorText = result.error;
                root.clearFile();
                return;
            }
            const sameView = keepScroll === true && root.loadedPath === targetPath && root.loadedOffset === targetOffset;
            const prevY = flick.contentY;
            const prevMatch = root.currentMatch;
            root.loadedPath = targetPath;
            root.loadedOffset = targetOffset;
            root.binary = result.binary === true;
            root.contentText = result.text ?? "";
            root.lineOffset = result.lineOffset ?? 0;
            root.lineCount = result.lines ?? 0;
            root.totalLines = result.totalLines ?? root.lineCount;
            root.hasMore = result.hasMore === true;
            root.scanCapped = result.scanCapped === true;
            root.lineCut = result.lineCut === true;
            if (sameView) {
                root.recomputeMatches(true, prevMatch);
                flick.contentY = Math.max(0, Math.min(Math.max(0, flick.contentHeight - flick.height), prevY));
            } else {
                flick.contentY = 0;
                root.recomputeMatches(false, -1);
            }
        });
    }

    function prevPage() {
        if (hasPrevPage)
            loadPage(Math.max(0, lineOffset - pageLines), false);
    }

    function nextPage() {
        if (hasNextPage)
            loadPage(lineOffset + Math.max(1, lineCount), false);
    }

    function recomputeMatches(keepPosition, previousMatch) {
        const q = searchQuery.trim().toLowerCase();
        if (q === "" || contentText === "") {
            matches = [];
            currentMatch = -1;
            return;
        }
        const hay = contentText.toLowerCase();
        const found = [];
        let pos = 0;
        while (found.length < 500) {
            const idx = hay.indexOf(q, pos);
            if (idx < 0)
                break;
            found.push({
                "start": idx,
                "end": idx + q.length
            });
            pos = idx + q.length;
        }
        matches = found;
        if (keepPosition === true) {
            currentMatch = found.length > 0 ? Math.min(Math.max(0, previousMatch), found.length - 1) : -1;
            return;
        }
        currentMatch = found.length > 0 ? 0 : -1;
        revealMatch();
    }

    function stepMatch(delta) {
        if (matches.length === 0)
            return;
        currentMatch = (currentMatch + delta + matches.length) % matches.length;
        revealMatch();
    }

    function revealMatch() {
        if (currentMatch < 0 || currentMatch >= matches.length)
            return;
        const m = matches[currentMatch];
        editor.select(m.start, m.end);
        const rect = editor.positionToRectangle(m.start);
        const targetY = Math.max(0, Math.min(Math.max(0, flick.contentHeight - flick.height), rect.y - flick.height / 3));
        flick.contentY = targetY;
    }

    function scrollPage(direction) {
        flick.contentY = Math.max(0, Math.min(Math.max(0, flick.contentHeight - flick.height), flick.contentY + direction * flick.height * 0.85));
    }

    function scrollStep(direction) {
        flick.stopMomentum();
        const maxY = Math.max(0, flick.contentHeight - flick.height);
        flick.contentY = Math.max(0, Math.min(maxY, flick.contentY + direction * Theme.fontSizeMedium * 4));
    }

    function selectAll() {
        if (binary || contentText === "")
            return;
        editor.forceActiveFocus();
        editor.selectAll();
    }

    function copyAllText() {
        if (binary || path === "")
            return;
        const notice = I18n.tr("Copied all text", "toast after copying the whole text of a previewed file");
        if (lineOffset === 0 && !hasMore) {
            PreviewHooks.copyText(contentText, notice);
            return;
        }
        files.previewWhole(path, result => {
            if (!root || result.error || result.binary === true)
                return;
            PreviewHooks.copyText(result.text ?? "", result.truncated === true ? I18n.tr("Copied the beginning of the text", "toast after copying a previewed text file too large to copy whole") : notice);
        });
    }

    function copySelectionOrAll() {
        if (!PreviewHooks.copyText(editor.selectedText, I18n.tr("Copied", "toast after copying files")))
            copyAllText();
    }

    function openMenu(source, pointX, pointY) {
        const rows = ctxMenu.contextRows({
            "selection": PreviewView.cleanSelectedText(editor.selectedText)
        });
        rows.push(ctxMenu.selectAllRow(root));
        rows.push({
            "label": I18n.tr("Copy all text", "context menu entry copying the whole text of a previewed file"),
            "icon": "content_copy",
            "action": () => root.copyAllText()
        });
        ctxMenu.present(source, pointX, pointY, rows);
    }

    onPathChanged: loadPage(0, false)
    onRevisionChanged: loadPage(loadedPath === path ? lineOffset : 0, true)
    onSearchQueryChanged: recomputeMatches(false, -1)

    PreviewMenu {
        id: ctxMenu
    }

    Loader {
        id: highlighterLoader

        active: SyntaxService.available && !root.binary && root.contentText !== ""
        source: active ? "PreviewHighlighter.qml" : ""
        onLoaded: {
            item.textDocument = Qt.binding(() => editor);
            item.fileName = Qt.binding(() => root.fileName);
            item.lightMode = Qt.binding(() => Theme.isLightMode);
        }
    }

    DFlickable {
        id: flick

        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: pageBar.visible ? pageBar.top : parent.bottom
        anchors.bottomMargin: pageBar.visible ? Theme.spacingS : 0
        clip: true
        contentWidth: width
        contentHeight: editor.contentHeight
        visible: !root.binary && root.errorText === ""

        TextEdit {
            id: editor

            width: flick.width
            height: Math.max(flick.height, contentHeight)
            text: root.contentText
            readOnly: true
            selectByMouse: true
            persistentSelection: true
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
            font.family: Theme.defaultMonoFontFamily
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceText
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            renderType: Text.NativeRendering
            leftPadding: Theme.spacingS
            rightPadding: Theme.spacingS
            topPadding: Theme.spacingXS
            bottomPadding: Theme.spacingXS

            Keys.onPressed: event => {
                if (!event.matches(StandardKey.Copy))
                    return;
                root.copySelectionOrAll();
                event.accepted = true;
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onPressed: mouse => root.openMenu(editor, mouse.x, mouse.y)
            }
        }
    }

    StyledText {
        anchors.centerIn: parent
        visible: root.binary || root.errorText !== ""
        text: root.errorText !== "" ? root.errorText : I18n.tr("Binary file", "preview note when a file has no readable text")
        color: Theme.surfaceVariantText
        font.pixelSize: Theme.fontSizeMedium
    }

    RowLayout {
        id: pageBar

        visible: root.hasPrevPage || root.hasNextPage || root.scanCapped || root.lineCut
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: Theme.spacingS

        DActionButton {
            iconName: "chevron_left"
            enabled: root.hasPrevPage
            tooltipText: I18n.tr("Previous lines", "tooltip on button loading previous lines of a large text file")
            onClicked: root.prevPage()
        }

        StyledText {
            Layout.fillWidth: true
            text: root.lineCut
                ? I18n.tr("Line %1 is too long to show whole", "status indicator for paged text preview when a line is cut, %1 is its number").arg(root.lineOffset + root.lineCount)
                : root.scanCapped
                ? I18n.tr("Lines %1–%2 of %3+", "status indicator for paged text preview when the file is longer than the preview reads, %3 is the number of lines read").arg(root.lineOffset + 1).arg(root.lineOffset + root.lineCount).arg(root.totalLines)
                : I18n.tr("Lines %1–%2 of %3", "status indicator for paged text preview").arg(root.lineOffset + 1).arg(root.lineOffset + root.lineCount).arg(root.totalLines)
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        DActionButton {
            iconName: "chevron_right"
            enabled: root.hasNextPage
            tooltipText: I18n.tr("Next lines", "tooltip on button loading next lines of a large text file")
            onClicked: root.nextPage()
        }
    }
}
