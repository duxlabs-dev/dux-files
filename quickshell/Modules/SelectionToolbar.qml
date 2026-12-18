pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.DCommon.Common as DC
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser

// Floating pill with the selection actions; the host unloads it once it has faded out.
Item {
    id: toolbar

    property bool shown: false
    property int count: 0
    property real bytes: -1
    property bool actionsShown: true
    property real fade: 0
    property real rise: 0
    property string countText: ""
    property string summary: ""

    readonly property var actions: ["copy", "cut", "trash"]

    signal cleared
    signal actionRequested(string action)

    // Held while fading out; delayed so a count that changes before shown does not leak in.
    Binding on countText {
        when: toolbar.shown
        delayed: true
        value: String(toolbar.count)
        restoreMode: Binding.RestoreNone
    }

    Binding on summary {
        when: toolbar.shown
        delayed: true
        value: {
            const items = I18n.tr("%1 selected", "count of selected items").arg(toolbar.count);
            return toolbar.bytes < 0 ? items : `${items} · ${FileFormat.size(toolbar.bytes)}`;
        }
        restoreMode: Binding.RestoreNone
    }

    implicitWidth: pill.width
    implicitHeight: pill.height
    enabled: shown
    opacity: fade
    scale: FilesMetrics.selectionBarEnterScale + (1 - FilesMetrics.selectionBarEnterScale) * rise
    transform: Translate {
        y: (1 - toolbar.rise) * FilesMetrics.selectionBarRise
    }
    Accessible.role: Accessible.ToolBar
    Accessible.name: I18n.tr("Selection", "keyboard shortcut group")

    Component.onCompleted: {
        fade = Qt.binding(() => toolbar.shown ? 1 : 0);
        rise = Qt.binding(() => toolbar.shown ? 1 : 0);
    }

    Behavior on fade {
        enabled: Theme.animationsEnabled

        NumberAnimation {
            duration: Theme.expressiveDurations.expressiveFastEffects
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.expressiveCurves.expressiveFastEffects
        }
    }

    Behavior on rise {
        enabled: Theme.animationsEnabled

        NumberAnimation {
            duration: Theme.expressiveDurations.expressiveFastSpatial
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.expressiveCurves.expressiveFastSpatial
        }
    }

    component ToolButton: DActionButton {
        anchors.verticalCenter: parent?.verticalCenter
        focusPolicy: Qt.TabFocus
        buttonSize: FilesMetrics.selectionBarButtonSize
        iconSize: Theme.iconSize
        iconColor: Theme.surfaceVariantText
        tooltipSide: "top"
    }

    Rectangle {
        id: pill

        width: row.width + Theme.spacingS * 2
        height: FilesMetrics.selectionBarHeight
        radius: Theme.fullRadius(width, height)
        color: Theme.surfaceContainerHigh

        DC.ElevationShadow {
            anchors.fill: parent
            z: -1
            level: Theme.elevationLevel2
            targetRadius: pill.radius
            targetColor: pill.color
            shadowEnabled: Theme.elevationEnabled
        }

        Row {
            id: row

            anchors.centerIn: parent
            spacing: Theme.spacingXS

            ToolButton {
                iconName: "close"
                tooltipText: I18n.tr("Clear the selection", "tooltip on the button clearing the file selection")
                onClicked: toolbar.cleared()
            }

            NumericText {
                id: countLabel

                anchors.verticalCenter: parent.verticalCenter
                leftPadding: Theme.spacingXS
                rightPadding: Theme.spacingXS
                text: toolbar.countText
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Theme.fontWeightMedium
                font.features: {
                    "tnum": 1
                }
                Accessible.name: toolbar.summary

                MouseArea {
                    id: countHover

                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.NoButton
                }

                DTooltipHost {
                    target: countLabel
                    hoverArea: countHover
                    side: "top"
                    text: toolbar.summary
                }
            }

            Repeater {
                model: toolbar.actionsShown ? toolbar.actions : []

                ToolButton {
                    required property string modelData

                    iconName: FileActions.icon(modelData)
                    iconColor: modelData === "trash" ? Theme.error : Theme.surfaceVariantText
                    tooltipText: FileActions.label(modelData)
                    onClicked: toolbar.actionRequested(modelData)
                }
            }
        }
    }
}
