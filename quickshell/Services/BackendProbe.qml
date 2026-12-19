pragma ComponentBehavior: Bound

import QtQuick

QtObject {
    id: root

    required property url probeUrl
    required property string name
    required property string moduleName

    readonly property var log: Log.scoped(name)
    readonly property bool available: _probe?.status === Component.Ready
    readonly property bool unavailable: _probe?.status === Component.Error
    property Component _probe: null

    function ensureProbed() {
        if (_probe)
            return;
        _probe = Qt.createComponent(probeUrl, Component.PreferSynchronous, root);
        if (unavailable)
            log.warn(`${moduleName} not available`);
    }
}
