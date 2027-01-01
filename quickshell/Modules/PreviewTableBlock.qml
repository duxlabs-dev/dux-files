import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "../Common/PreviewView.js" as PreviewView

Rectangle {
    id: root

    property var blockData: ({})
    property real maxWidth: 600
    property int maxRows: 40
    property bool bordered: true
    property int extraRows: 0
    property var host: null

    readonly property bool allSelected: host?.allSelected === true

    readonly property var headerCells: blockData?.headers ?? []
    readonly property var bodyRows: (blockData?.rows ?? []).slice(0, maxRows + extraRows)
    readonly property int hiddenRows: (blockData?.rows ?? []).length - bodyRows.length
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
    implicitHeight: tblFlick.height + Theme.spacingS * 2 + (hiddenRows > 0 ? moreRows.height : 0)
    height: implicitHeight
    radius: Theme.cornerRadiusS
    color: allSelected ? Theme.primaryContainer : bordered ? Theme.surfaceContainer : Theme.surfaceContainerHigh
    border.width: bordered || allSelected ? Theme.outlineWidth : 0
    border.color: allSelected ? Theme.primary : Theme.outlineVariant
    clip: true

    onBlockDataChanged: extraRows = 0

    DFlickable {
        id: tblFlick

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Theme.spacingS
        height: tblCol.implicitHeight + (root.needsHScroll ? Theme.spacingS + 6 : 0)
        horizontal: true
        fadeEdges: false
        showScrollBar: root.needsHScroll
        wheelEnabled: root.needsHScroll
        interactive: root.needsHScroll
        clip: true
        contentWidth: Math.max(width, root.tableWidth)
        contentHeight: tblCol.implicitHeight

        Column {
            id: tblCol

            width: tblFlick.contentWidth
            spacing: Theme.spacingXS

            Row {
                visible: root.headerCells.length > 0
                width: tblCol.width
                spacing: root.colGap

                Repeater {
                    model: root.headerCells

                    StyledText {
                        required property string modelData

                        width: root.colWidth
                        text: modelData
                        color: root.allSelected ? Theme.onPrimaryContainer : Theme.surfaceText
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Theme.shiftedFontWeight(Font.Bold)
                        wrapMode: Text.Wrap
                    }
                }
            }

            Repeater {
                model: root.bodyRows

                Row {
                    id: tRow

                    required property var modelData

                    width: tblCol.width
                    spacing: root.colGap

                    Repeater {
                        model: tRow.modelData ?? []

                        StyledText {
                            required property string modelData

                            width: root.colWidth
                            text: modelData
                            color: root.allSelected ? Theme.onPrimaryContainer : Theme.surfaceVariantText
                            font.pixelSize: Theme.fontSizeSmall
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        enabled: root.host !== null
        onPressed: mouse => {
            if (mouse.button !== Qt.RightButton) {
                root.host.allSelected = false;
                mouse.accepted = false;
                return;
            }
            root.host.openMenu(root, mouse.x, mouse.y, {
                "table": PreviewView.tableToTSV(root.blockData?.headers, root.blockData?.rows)
            });
        }
    }

    Item {
        id: moreRows

        visible: root.hiddenRows > 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Theme.spacingS
        height: moreLabel.implicitHeight + Theme.spacingXS

        StyledText {
            id: moreLabel

            anchors.left: parent.left
            anchors.bottom: parent.bottom
            text: I18n.tr("Show more rows (%1 hidden)", "link below a table in a previewed document that shows only its first rows, %1 is how many are hidden").arg(root.hiddenRows)
            color: Theme.primary
            font.pixelSize: Theme.fontSizeSmall
        }

        MouseArea {
            anchors.fill: moreLabel
            cursorShape: Qt.PointingHandCursor
            onClicked: root.extraRows += 200
        }
    }
}
