import QtQuick
import qs.DCommon.FileBrowser

FilePlaceRow {
    id: row

    signal menuRequested(real pointX, real pointY)

    TapHandler {
        acceptedButtons: Qt.RightButton
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        gesturePolicy: TapHandler.WithinBounds
        onTapped: point => row.menuRequested(point.position.x, point.position.y)
    }
}
