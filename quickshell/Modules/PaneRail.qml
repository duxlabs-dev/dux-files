pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.DCommon.Widgets

Item {
    id: rail

    property string title: ""
    property bool active: false

    readonly property alias dragging: grip.dragging

    signal pressed
    signal dragged(point scenePosition)
    signal dropped
    signal canceled
    signal dockRequested(string side)

    height: FilesMetrics.paneBodyMargin + label.implicitHeight
    activeFocusOnTab: visible
    Accessible.role: Accessible.Grip
    Accessible.name: I18n.tr("Move this pane", "accessible name of the bar on top of a split pane that moves it to another side")

    Keys.onPressed: event => {
        switch (event.key) {
        case Qt.Key_Left:
            dockRequested("left");
            break;
        case Qt.Key_Right:
            dockRequested("right");
            break;
        case Qt.Key_Up:
            dockRequested("top");
            break;
        case Qt.Key_Down:
            dockRequested("bottom");
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    Rectangle {
        id: handle

        readonly property bool hot: grip.containsMouse || grip.dragging || rail.activeFocus

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: label.verticalCenter
        width: FilesMetrics.paneRailHandleWidth
        height: Theme.spacingXS
        radius: Theme.cornerRadiusFull
        color: hot ? Theme.primary : Theme.outline
    }

    StyledText {
        id: label

        anchors.left: parent.left
        anchors.right: handle.left
        anchors.leftMargin: FilesMetrics.paneBodyMarginH
        anchors.rightMargin: Theme.spacingS
        anchors.bottom: parent.bottom
        text: rail.title
        color: rail.active ? Theme.primary : Theme.surfaceVariantText
        font.pixelSize: Theme.fontSizeSmall
        font.weight: Theme.fontWeightMedium
        horizontalAlignment: Text.AlignLeft
        wrapMode: Text.NoWrap
        elide: Text.ElideMiddle
    }

    MouseArea {
        id: grip

        property point origin
        property bool dragging: false

        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true
        cursorShape: dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        onPressed: mouse => {
            origin = Qt.point(mouse.x, mouse.y);
            rail.pressed();
        }
        onPositionChanged: mouse => {
            if (!pressed)
                return;
            if (!dragging && Math.hypot(mouse.x - origin.x, mouse.y - origin.y) < Qt.styleHints.startDragDistance)
                return;
            dragging = true;
            rail.dragged(mapToItem(null, mouse.x, mouse.y));
        }
        onReleased: {
            if (!dragging)
                return;
            dragging = false;
            rail.dropped();
        }
        onCanceled: {
            dragging = false;
            rail.canceled();
        }
    }
}
