import QtQuick
import qs.Common
import qs.Services

MenuPlaceRow {
    id: row

    required property var modelData
    required property var host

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
}
