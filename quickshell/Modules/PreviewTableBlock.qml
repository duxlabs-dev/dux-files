import QtQuick
import qs.Common
import qs.DCommon.Widgets

Rectangle {
    id: root

    property var blockData: ({})
    property real maxWidth: 600
    property int maxRows: 40
    property bool bordered: true

    readonly property var headerCells: blockData?.headers ?? []
    readonly property var bodyRows: (blockData?.rows ?? []).slice(0, maxRows)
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
    color: bordered ? Theme.surfaceContainer : Theme.surfaceContainerHigh
    border.width: bordered ? Theme.outlineWidth : 0
    border.color: Theme.outlineVariant
    clip: true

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
                        color: Theme.surfaceText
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
