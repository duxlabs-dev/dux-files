pragma ComponentBehavior: Bound

import QtQuick
import qs.DCommon.FileBrowser

Item {
    id: root

    property bool active: false
    property Item target: null
    readonly property Item barItem: {
        if (!target)
            return null;
        for (const child of target.children) {
            if (child instanceof PathSearchBar)
                return child;
        }
        return target;
    }
    readonly property rect cutout: {
        if (!active || !barItem)
            return Qt.rect(0, 0, 0, 0);
        // Touch geometry properties so the cutout follows resizes and barTakesAll transitions.
        const w = barItem.width;
        const h = barItem.height;
        void (barItem.x + barItem.y + target.x + target.y + root.width + root.height);
        return barItem.mapToItem(root, 0, 0, w, h);
    }

    signal dismissed(point position)

    anchors.fill: parent
    z: 1
    visible: active

    component GuardStrip: Item {
        id: strip

        HoverHandler {
            blocking: true
            cursorShape: Qt.ArrowCursor
        }

        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            onPressedChanged: {
                if (pressed)
                    root.dismissed(root.mapFromItem(strip, point.position.x, point.position.y));
            }
        }
    }

    GuardStrip {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Math.max(0, root.cutout.y)
    }

    GuardStrip {
        anchors.top: parent.top
        anchors.topMargin: Math.max(0, root.cutout.y + root.cutout.height)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
    }

    GuardStrip {
        y: Math.max(0, root.cutout.y)
        height: Math.max(0, root.cutout.height)
        anchors.left: parent.left
        width: Math.max(0, root.cutout.x)
    }

    GuardStrip {
        y: Math.max(0, root.cutout.y)
        height: Math.max(0, root.cutout.height)
        anchors.left: parent.left
        anchors.leftMargin: Math.max(0, root.cutout.x + root.cutout.width)
        anchors.right: parent.right
    }
}
