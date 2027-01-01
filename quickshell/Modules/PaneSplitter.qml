pragma ComponentBehavior: Bound

import QtQuick
import qs.Common

Item {
    id: splitter

    property bool vertical: false

    signal moved(real delta)
    signal reset

    implicitWidth: FilesMetrics.splitterWidth
    implicitHeight: FilesMetrics.splitterWidth

    Rectangle {
        anchors.centerIn: parent
        width: splitter.vertical ? FilesMetrics.splitterHandleHeight : Theme.spacingXXS
        height: splitter.vertical ? Theme.spacingXXS : FilesMetrics.splitterHandleHeight
        radius: Theme.cornerRadiusFull
        color: handle.containsMouse || handle.pressed ? Theme.primary : Theme.outlineVariant
        opacity: handle.containsMouse || handle.pressed ? 1 : Theme.pendingOpacity

        Behavior on color {
            enabled: Theme.animationsEnabled
            ColorAnimation {
                duration: Theme.expressiveDurations.expressiveFastEffects
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.expressiveCurves.expressiveFastEffects
            }
        }
    }

    MouseArea {
        id: handle

        property point origin

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: splitter.vertical ? Qt.SplitVCursor : Qt.SplitHCursor
        acceptedButtons: Qt.LeftButton
        onPressed: mouse => origin = Qt.point(mouse.x, mouse.y)
        onPositionChanged: mouse => {
            if (!pressed)
                return;
            if (splitter.vertical) {
                splitter.moved(mouse.y - origin.y);
                return;
            }
            splitter.moved(I18n.isRtl ? origin.x - mouse.x : mouse.x - origin.x);
        }
        onDoubleClicked: splitter.reset()
    }
}
