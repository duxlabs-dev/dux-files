import QtQuick
import "../Common/PreviewView.js" as PreviewView

// Selects across the blocks of a document, each its own item, as if they were
// one text. Lies over them and takes the left button.
//
// A unit is a PreviewSelectableText or a PreviewTableBlock: positionNear(x, y),
// selectBetween(start, end), unitLength, copyText(), copyGroup, claimsPress(x, y).
MouseArea {
    id: area

    property var host: null
    property var flickable: null
    property var units: []
    property bool active: false

    // Units top to bottom with their edges, measured when a press starts.
    property var laidOut: []
    property var anchorAt: null
    property var focusAt: null
    property point pressPoint
    property point viewPoint
    property bool moved: false
    property real wordTime: 0

    function add(unit) {
        units.push(unit);
    }

    function remove(unit) {
        units = units.filter(other => other !== unit);
        laidOut = [];
    }

    function layOut() {
        const list = [];
        for (const unit of units) {
            if (!unit.visible || unit.height <= 0)
                continue;
            const top = unit.mapToItem(area, 0, 0).y;
            list.push({
                "unit": unit,
                "top": top,
                "bottom": top + unit.height
            });
        }
        laidOut = list.sort((a, b) => a.top - b.top);
    }

    function unitAt(x, y) {
        for (const unit of units) {
            if (unit.visible && unit.contains(unit.mapFromItem(area, x, y)))
                return unit;
        }
        return null;
    }

    function placeAt(x, y) {
        if (laidOut.length === 0)
            return null;
        let index = 0;
        while (index + 1 < laidOut.length && laidOut[index + 1].top <= y)
            index++;
        const entry = laidOut[index];
        if (y < entry.top)
            return {
                "index": index,
                "position": 0
            };
        if (y > entry.bottom)
            return {
                "index": index,
                "position": entry.unit.unitLength
            };
        const local = entry.unit.mapFromItem(area, x, y);
        return {
            "index": index,
            "position": entry.unit.positionNear(local.x, local.y)
        };
    }

    function range() {
        if (!anchorAt || !focusAt)
            return null;
        const forward = anchorAt.index < focusAt.index || (anchorAt.index === focusAt.index && anchorAt.position <= focusAt.position);
        return forward ? [anchorAt, focusAt] : [focusAt, anchorAt];
    }

    function applySelection() {
        const ends = range();
        let any = false;
        laidOut.forEach((entry, index) => {
            let start = 0;
            let end = 0;
            if (ends && index >= ends[0].index && index <= ends[1].index) {
                start = index === ends[0].index ? ends[0].position : 0;
                end = index === ends[1].index ? ends[1].position : entry.unit.unitLength;
            }
            any = any || end > start;
            entry.unit.selectBetween(start, end);
        });
        active = any;
    }

    function clear() {
        anchorAt = null;
        focusAt = null;
        for (const unit of units)
            unit.selectBetween(0, 0);
        active = false;
    }

    function selectedText() {
        if (!active)
            return "";
        const parts = [];
        let group = null;
        for (const entry of laidOut) {
            const text = entry.unit.copyText();
            if (text === "")
                continue;
            if (parts.length > 0)
                parts.push(group !== null && group === entry.unit.copyGroup ? "\n" : "\n\n");
            parts.push(text);
            group = entry.unit.copyGroup;
        }
        return parts.join("");
    }

    function extendTo(x, y) {
        const place = placeAt(x, y);
        if (!place || !anchorAt)
            return;
        focusAt = place;
        applySelection();
    }

    acceptedButtons: Qt.LeftButton
    preventStealing: true

    onPressed: mouse => {
        const unit = unitAt(mouse.x, mouse.y);
        if (host)
            host.allSelected = false;
        if (unit?.claimsPress(unit.mapFromItem(area, mouse.x, mouse.y)) === true) {
            clear();
            mouse.accepted = false;
            return;
        }
        pressPoint = Qt.point(mouse.x, mouse.y);
        moved = false;
        const extend = (mouse.modifiers & Qt.ShiftModifier) !== 0 && anchorAt !== null && laidOut.length > 0;
        if (!extend) {
            const wholeBlock = Date.now() - wordTime < Application.styleHints.mouseDoubleClickInterval;
            clear();
            layOut();
            anchorAt = placeAt(mouse.x, mouse.y);
            focusAt = anchorAt;
            if (wholeBlock && anchorAt && unit) {
                anchorAt = {
                    "index": anchorAt.index,
                    "position": 0
                };
                focusAt = {
                    "index": anchorAt.index,
                    "position": unit.unitLength
                };
                applySelection();
            }
        } else {
            extendTo(mouse.x, mouse.y);
        }
        wordTime = 0;
        // A focused text keeps the window's file shortcuts off, so Ctrl+C copies text.
        const text = laidOut[focusAt?.index ?? -1]?.unit;
        if (text)
            text.forceActiveFocus();
    }

    onPositionChanged: mouse => {
        if (!pressed)
            return;
        if (!moved && Math.abs(mouse.x - pressPoint.x) + Math.abs(mouse.y - pressPoint.y) < 4)
            return;
        moved = true;
        if (flickable)
            viewPoint = mapToItem(flickable, mouse.x, mouse.y);
        extendTo(mouse.x, mouse.y);
    }

    onReleased: mouse => {
        if (moved || active)
            return;
        const unit = unitAt(mouse.x, mouse.y);
        if (!unit)
            return;
        const local = unit.mapFromItem(area, mouse.x, mouse.y);
        const link = unit.linkNear(local.x, local.y);
        if (link !== "")
            unit.linkActivated(link);
    }

    onDoubleClicked: mouse => {
        const word = laidOut[anchorAt?.index ?? -1]?.unit.wordAt(anchorAt.position);
        if (!word)
            return;
        const index = anchorAt.index;
        anchorAt = {
            "index": index,
            "position": word[0]
        };
        focusAt = {
            "index": index,
            "position": word[1]
        };
        applySelection();
        wordTime = Date.now();
    }

    HoverHandler {
        id: hover

        cursorShape: {
            const at = hover.point.position;
            const unit = hover.hovered ? area.unitAt(at.x, at.y) : null;
            if (!unit)
                return Qt.ArrowCursor;
            return unit.cursorNear(unit.mapFromItem(area, at.x, at.y));
        }
    }

    Timer {
        readonly property real overshoot: {
            if (!area.flickable)
                return 0;
            if (area.viewPoint.y < 0)
                return area.viewPoint.y;
            return Math.max(0, area.viewPoint.y - area.flickable.height);
        }

        interval: 16
        repeat: true
        running: area.pressed && area.moved && overshoot !== 0
        onTriggered: {
            const view = area.flickable;
            const maxY = Math.max(0, view.contentHeight - view.height);
            const next = Math.max(0, Math.min(maxY, view.contentY + Math.max(-40, Math.min(40, overshoot / 3))));
            if (next === view.contentY)
                return;
            view.contentY = next;
            const at = area.mapFromItem(view, area.viewPoint.x, area.viewPoint.y);
            area.extendTo(at.x, at.y);
        }
    }
}
