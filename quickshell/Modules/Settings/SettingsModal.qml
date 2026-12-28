pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Modules
import qs.DCommon.Widgets
import "../../DCommon/Common/WindowFit.js" as WindowFit
import "../../DCommon/Common/WindowLayout.js" as WindowLayout

FloatingWindow {
    id: settingsModal

    readonly property string chromeLayout: WindowLayout.effective(SettingsData.windowLayout, SettingsData.windowTitleBars)

    signal closeRequested

    function show() {
        visible = true;
        view.focusStart();
    }

    function hide() {
        visible = false;
        view.clearSearch();
        closeRequested();
    }

    onClosed: hide()

    WindowBlur {
        targetWindow: settingsModal
        blurEnabled: Theme.translucentWindows
        blurWidth: settingsModal.width
        blurHeight: settingsModal.height
    }

    title: I18n.tr("Files Settings", "settings window title")
    minimumSize: WindowFit.minimumSize(settingsModal, SettingsMetrics.windowMinWidth, SettingsMetrics.windowMinHeight)
    implicitWidth: WindowFit.width(settingsModal, SettingsMetrics.windowWidth)
    implicitHeight: WindowFit.height(settingsModal, SettingsMetrics.windowHeight)
    color: Theme.windowSurface
    surfaceFormat.opaque: false
    visible: false

    SettingsView {
        id: view

        anchors.fill: parent
        hostWindow: settingsModal
        windowControls: modalControls
        chromeLayout: settingsModal.chromeLayout
        topInset: handleLoader.height
        onCloseRequested: settingsModal.hide()
        onWindowCloseRequested: settingsModal.hide()
    }

    FloatingWindowControls {
        id: modalControls
        targetWindow: settingsModal
    }

    // Declared after the resize edges so the grip wins over the top edge.
    Loader {
        id: handleLoader

        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        active: !view.isCompactMode && settingsModal.chromeLayout === "handle"
        height: active ? implicitHeight : 0
        sourceComponent: DWindowHandle {
            controls: modalControls
            onCloseRequested: settingsModal.hide()
        }
    }

    Toast {
        anchors.fill: parent
        z: 102
    }
}
