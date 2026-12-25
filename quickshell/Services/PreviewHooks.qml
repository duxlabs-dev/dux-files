pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.DCommon.FileBrowser
import "../Common/PreviewView.js" as PreviewView

Singleton {
    id: root

    readonly property real imageSizeLimit: SettingsData.thumbnailSizeLimitMb > 0 ? SettingsData.thumbnailSizeLimitMb * 1000000 : -1

    function register() {
        FileBrowserMetrics.richPreviewViewer = Qt.resolvedUrl("../Modules/PreviewInline.qml");
        FileBrowserMetrics.richPreviewSupports = entry => PreviewView.inlineSupports(entry, root.imageSizeLimit, root.backendAvailable);
        FileBrowserMetrics.previewExpandSupports = entry => Boolean(entry && !entry.isDir && PreviewView.kindFor(entry.mime ?? "", entry.name ?? "") !== "");
        FileBrowserMetrics.previewExpandAction = (entry, backingWindow) => WindowService.previewExpandRequested(entry, backingWindow);
    }

    function copyText(text, notice) {
        const clean = PreviewView.cleanSelectedText(text);
        if (clean === "")
            return false;
        Quickshell.clipboardText = clean;
        ClipboardService.clear();
        ToastService.info(notice);
        return true;
    }

    // Probing writes the service, so it can't run inside the pane's binding.
    function backendAvailable(kind) {
        const service = kind === "pdf" ? PdfService : MediaService;
        if (!service.available && !service.unavailable)
            Qt.callLater(service.ensureProbed);
        return service.available;
    }
}
