import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.FileBrowser

FilePlaceRow {
    id: row

    required property var modelData
    required property var host

    signal menuRequested(real pointX, real pointY)

    label: modelData.name
    iconName: modelData.iconName
    preferGlyph: true
    tooltipText: modelData.kernel ? [modelData.path, modelData.source].filter(text => text).join("\n") : ""
    actionIcon: modelData.mounted ? "eject" : "play_arrow"
    actionTooltip: FilesFormat.mountAction(modelData)
    busy: NetworkService.busyIds.includes(modelData.id)
    dropPath: modelData.mounted ? modelData.path : ""
    onClicked: NetworkService.open(modelData, modelData.mounted || SettingsData.mountOnClick ? host.navigateRequested : null)
    onMiddleClicked: NetworkService.open(modelData, host.tabRequested)
    onDropped: drop => host.dropRequested(modelData.path, drop)
    onSpringLoaded: host.navigateRequested(modelData.path)
    onActionTriggered: NetworkService.toggle(modelData)

    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: point => row.menuRequested(point.position.x, point.position.y)
    }
}
