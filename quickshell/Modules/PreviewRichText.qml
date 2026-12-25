import QtQuick
import qs.Common
import qs.Services
import "../Common/PreviewView.js" as PreviewView

PreviewSelectableText {
    property var runs: []

    signal anchorActivated(string link)

    textFormat: TextEdit.RichText
    wrapMode: TextEdit.Wrap
    text: PreviewView.runsToRichText(runs, String(Theme.primary))
    onLinkActivated: link => {
        if (link.startsWith("#"))
            anchorActivated(link);
        else if (/^(https?|mailto):/i.test(link))
            DuxFilesService.openUri(link);
    }
}
