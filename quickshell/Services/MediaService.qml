pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

Singleton {
    id: root

    readonly property BackendProbe _probe: BackendProbe {
        probeUrl: Qt.resolvedUrl("MediaProbe.qml")
        name: "MediaService"
        moduleName: "QtMultimedia"
    }

    readonly property bool available: _probe.available
    readonly property bool unavailable: _probe.unavailable

    function ensureProbed() {
        _probe.ensureProbed();
    }
}
