pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets

FlatButton {
    id: button

    readonly property string label: I18n.tr("File operations", "jobs popover header")
    readonly property bool running: FileOpsService.activeCount > 0

    visible: FileOpsService.jobs.length > 0
    iconName: running ? "" : "check_circle"
    iconColor: popover.visible ? Theme.onSelectedContainer : Theme.surfaceText
    backgroundColor: popover.visible ? Theme.selectedLayer : "transparent"
    tooltipText: popover.visible ? "" : label
    Accessible.name: label
    onClicked: popover.visible ? popover.close() : popover.open()

    Loader {
        anchors.centerIn: parent
        active: button.running && button.visible
        sourceComponent: DCircularWavyProgress {
            width: Theme.iconSize
            height: width
            wavy: false
            strokeWidth: Theme.outlineWidthFocused
            trackStrokeWidth: strokeWidth
            indeterminate: FileOpsService.activeProgress < 0
            progress: FileOpsService.activeProgress
            trackColor: Theme.outline

            StyledText {
                anchors.centerIn: parent
                visible: FileOpsService.activeCount > 1
                text: String(FileOpsService.activeCount)
                color: button.iconColor
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightMedium
            }
        }
    }

    JobsPopover {
        id: popover

        x: I18n.isRtl ? 0 : button.width - width
        y: button.height + Theme.spacingXS
    }
}
