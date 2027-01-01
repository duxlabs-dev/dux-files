import QtQuick
import qs.Common
import "../Common/PreviewView.js" as PreviewView

// host is the viewer: allSelected, selectAll(), copySelectionOrAll(selection), openMenu(source, x, y, context).
TextEdit {
    id: edit

    property var host: null

    readonly property bool allSelected: host?.allSelected === true
    property bool syncing: false

    function fullySelected() {
        return selectionStart === 0 && selectionEnd === length;
    }

    function syncAllSelected() {
        syncing = true;
        if (allSelected)
            selectAll();
        else if (fullySelected())
            deselect();
        syncing = false;
    }

    // Selecting inside one block ends the document-wide selection.
    function noteSelectionEdit() {
        if (allSelected && !syncing && !fullySelected())
            host.allSelected = false;
    }

    readOnly: true
    selectByMouse: true
    persistentSelection: allSelected
    color: Theme.surfaceText
    selectionColor: Theme.primary
    selectedTextColor: Theme.primaryText

    onAllSelectedChanged: syncAllSelected()
    Component.onCompleted: {
        if (allSelected)
            syncAllSelected();
    }
    onSelectionStartChanged: noteSelectionEdit()
    onSelectionEndChanged: noteSelectionEdit()

    Keys.onPressed: event => {
        if (!host)
            return;
        if (event.matches(StandardKey.SelectAll)) {
            host.selectAll();
            event.accepted = true;
            return;
        }
        if (event.matches(StandardKey.Copy)) {
            host.copySelectionOrAll(selectedText);
            event.accepted = true;
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        enabled: edit.host !== null
        onPressed: mouse => edit.host.openMenu(edit, mouse.x, mouse.y, {
                "link": edit.linkAt(mouse.x, mouse.y),
                "selection": PreviewView.cleanSelectedText(edit.selectedText)
            })
    }
}
