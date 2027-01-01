pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

Singleton {
    id: root

    readonly property BackendProbe _probe: BackendProbe {
        probeUrl: Qt.resolvedUrl("SyntaxProbe.qml")
        name: "SyntaxService"
        moduleName: "org.kde.syntaxhighlighting"
    }

    readonly property bool available: _probe.available
    readonly property bool unavailable: _probe.unavailable

    function ensureProbed() {
        _probe.ensureProbed();
    }
}
