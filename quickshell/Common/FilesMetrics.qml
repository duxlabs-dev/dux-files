pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.DCommon.FileBrowser

Singleton {
    id: root

    readonly property real windowMinWidth: Theme.smallBreakpoint
    readonly property real windowMinHeight: Theme.smallBreakpoint * 2 / 3
    readonly property real sidebarWidth: FileBrowserMetrics.sidebarWidth
    readonly property real sidebarMinWidth: sidebarWidth * 0.75
    readonly property real sidebarPadding: FileBrowserMetrics.sidebarPadding
    readonly property real sidebarSectionSpacing: Theme.spacingL
    readonly property int sidebarOverlayBreakpoint: FileBrowserMetrics.sidebarBreakpoint

    readonly property real topbarControlSize: FileBrowserMetrics.controlSize
    readonly property real topbarInset: FileBrowserMetrics.toolbarInset
    readonly property real previewMinWidth: FileBrowserMetrics.previewDrawerMinWidth
    readonly property real chooserFilterWidth: Theme.sidebarWidth * 0.75
    readonly property real chooserFilterShare: 0.25
    readonly property real cardPadding: Theme.spacingS

    readonly property real contentMarginV: FileBrowserMetrics.contentMargin
    readonly property real contentMarginH: contentMarginV
    readonly property real contentSpacing: FileBrowserMetrics.contentSpacing
    readonly property real paneRadius: FileBrowserMetrics.paneRadius
    readonly property real paneBodyMargin: FileBrowserMetrics.paneMargin
    readonly property real paneBodyMarginH: FileBrowserMetrics.paneMarginHorizontal
    readonly property real paneRailHeight: Theme.iconSize
    readonly property real paneRailHandleWidth: Theme.iconSizeLarge
    readonly property real splitterWidth: FileBrowserMetrics.splitterWidth
    readonly property real splitterHandleHeight: FileBrowserMetrics.splitterHandleHeight
    readonly property real minimumPaneFraction: 0.2

    readonly property real selectionBarButtonSize: Theme.buttonHeightS + Theme.spacingS
    readonly property real selectionBarHeight: selectionBarButtonSize + Theme.spacingL
    readonly property real selectionBarMargin: Theme.spacingL
    readonly property real selectionBarRoom: selectionBarHeight + selectionBarMargin * 2
    readonly property real selectionBarRise: Theme.spacingL
    readonly property real selectionBarEnterScale: 0.95

    readonly property int tabShortcutCount: 9
    readonly property int closedTabHistory: 10
    readonly property int defaultGridZoom: FileBrowserMetrics.defaultGridZoom
    readonly property int defaultListZoom: FileBrowserMetrics.defaultListZoom
    readonly property int defaultColumnZoom: FileBrowserMetrics.defaultColumnZoom

    function defaultZoom(viewMode) {
        return FileBrowserMetrics.defaultZoom(viewMode);
    }
    readonly property real tabMinWidth: Theme.sidebarWidth * 0.6
    readonly property real tabMaxWidth: Theme.sidebarWidth * 0.9
    readonly property int tabHoverDelay: FileBrowserMetrics.springLoadDelay

    readonly property real dragGhostSize: FileBrowserMetrics.gridIconSizes[0]
    readonly property int openConfirmLimit: 10

    readonly property real popoverWidth: Theme.smallBreakpoint * 0.75
    readonly property real propertiesIconSize: FileBrowserMetrics.listIconSizes[3]
    readonly property real propertiesLabelWidth: FileBrowserMetrics.detailLabelWidth
    readonly property real renameStartWidth: Theme.sidebarWidth * 0.4
    readonly property real renamePreviewRowHeight: Theme.buttonHeightXS
    readonly property int renamePreviewRows: 7
    readonly property int renameCheckDelay: 150

    readonly property int folderHistoryWriteDelay: 10000
    readonly property int folderVerifyInterval: 60000
}
