import QtQuick
import qs.Common
import qs.Services
import "../Common/PreviewView.js" as PreviewView

TextEdit {
    property var runs: []

    readOnly: true
    selectByMouse: true
    textFormat: TextEdit.RichText
    wrapMode: TextEdit.Wrap
    text: PreviewView.runsToRichText(runs, String(Theme.primary))
    color: Theme.surfaceText
    selectionColor: Theme.primary
    selectedTextColor: Theme.primaryText
    onLinkActivated: link => {
        if (/^(https?|mailto):/i.test(link))
            DuxFilesService.openUri(link);
    }
}
