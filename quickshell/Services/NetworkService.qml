pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Services

Singleton {
    id: root

    property var transport: DuxFilesService

    property var mounts: []
    property var portables: []
    property var servers: []
    property var failures: []
    property var schemes: []
    property bool available: false
    property string reason: ""
    property bool connecting: false
    property var busyIds: []

    readonly property var networkMounts: mounts.filter(mount => mount.kind === "network")
    readonly property var gvfsMounts: mounts.filter(mount => !mount.kernel && mount.path)

    function uriForPath(path) {
        for (const mount of networkMounts) {
            if (!mount.path || !mount.uri)
                continue;
            if (path === mount.path)
                return mount.uri;
            if (path.startsWith(mount.path + "/")) {
                const suffix = path.slice(mount.path.length);
                return mount.uri.replace(/\/$/, "") + suffix.split("/").map(encodeURIComponent).join("/");
            }
        }
        return "";
    }
    readonly property var deviceMounts: mounts.filter(mount => mount.kind === "device")

    signal askRequested(var ask)
    signal requestFailed(string message, string code)
    signal connected(var mount)
    signal mountsAdded(var paths)
    signal mountsRemoved(var paths)

    readonly property DaemonTopic _network: DaemonTopic {
        transport: root.transport
        topic: "network"
        handler: data => root._onEvent(data)
        onConnected: root.refresh()
    }

    function refresh() {
        transport.call("network.mounts", null, result => {
            if (result.error)
                return;
            root._applyMounts(result);
        });
        refreshRecent();
    }

    function refreshRecent() {
        transport.call("network.recent", null, result => {
            if (result.error)
                return;
            root._applyRecent(result);
        });
    }

    // Blocks in the daemon until gvfs is done, credential round trips included.
    function connectTo(uri, callback, password, autoconnect) {
        connecting = true;
        const params = {
            "uri": uri
        };
        if (password)
            params.password = password;
        if (autoconnect === true)
            params.autoconnect = true;
        transport.callReporting("network.connect", params, root.requestFailed, result => {
            root.connecting = false;
            if (!result.error && result.mount) {
                root._addMount(result.mount);
                root.refreshRecent();
            }
            if (callback)
                callback(result);
        });
    }

    function reconnect(uri) {
        transport.call("network.reconnect", {
            "uri": uri
        }, result => {
            if (result.error && result.code !== "ECANCELED") {
                root.requestFailed(result.error, result.code);
                return;
            }
            if (result.mount)
                root._addMount(result.mount);
        });
    }

    function isAutoconnect(uri) {
        return servers.some(server => server.uri === uri && server.autoconnect === true);
    }

    function setAutoconnect(id, enabled) {
        transport.callReporting("network.autoconnect", {
            "id": id,
            "enabled": enabled
        }, root.requestFailed, null);
    }

    function answer(id, params) {
        const request = Object.assign({
            "id": id
        }, params || {});
        transport.callReporting("network.answer", request, root.requestFailed, null);
    }

    function abort(id) {
        answer(id, {
            "abort": true
        });
    }

    function open(mount, opened) {
        if (mount.mounted) {
            opened?.(mount.path);
            return;
        }
        if (busyIds.includes(mount.id))
            return;
        _setBusy(mount.id, true);
        transport.callReporting("network.mount", {
            "id": mount.id
        }, root.requestFailed, result => {
            root._setBusy(mount.id, false);
            if (!result.error)
                opened?.(result.path);
        });
    }

    function toggle(mount) {
        if (mount.mounted) {
            disconnect(mount.id);
            return;
        }
        open(mount, null);
    }

    function disconnect(id, callback) {
        if (busyIds.includes(id))
            return;
        _setBusy(id, true);
        transport.callReporting("network.disconnect", {
            "id": id
        }, root.requestFailed, result => {
            root._setBusy(id, false);
            callback?.(result);
        });
    }

    function renamable(mount) {
        return !!mount && mount.mounted && !mount.kernel && mount.kind === "network";
    }

    function rename(id, name) {
        transport.callReporting("network.rename", {
            "id": id,
            "name": name
        }, root.requestFailed, result => {
            if (!result.error)
                root.refreshRecent();
        });
    }

    function trashable(paths) {
        const roots = gvfsMounts.map(mount => mount.path + "/");
        return !paths.some(path => roots.some(root => (path + "/").startsWith(root)));
    }

    function _addMount(mount) {
        if (!mounts.some(other => other.id === mount.id))
            mounts = mounts.concat([mount]);
        connected(mount);
    }

    function _setBusy(id, busy) {
        const others = busyIds.filter(other => other !== id);
        busyIds = busy ? others.concat([id]) : others;
    }

    function forget(uri) {
        transport.call("network.forget", {
            "uri": uri
        }, result => {
            if (result.error)
                return;
            root._applyRecent(result);
        });
    }

    function mountPortable(monitor, id, callback) {
        transport.callReporting("network.mountPortable", {
            "monitor": monitor,
            "id": id
        }, root.requestFailed, callback);
    }

    function _onEvent(data) {
        switch (data.kind) {
        case "ask":
            askRequested(data);
            return;
        case "mounts":
            _applyMounts(data);
            return;
        case "recent":
            _applyRecent(data);
            return;
        }
    }

    function _applyRecent(data) {
        servers = data.servers || [];
        failures = data.failures || [];
    }

    function _mountedPaths(list, kernelOnly) {
        return list.filter(mount => mount.mounted && mount.path && (mount.kernel || !kernelOnly)).map(mount => mount.path);
    }

    function _applyMounts(data) {
        const isAvailable = data.available === true;
        const nextMounts = data.mounts || [];
        const previousPaths = _mountedPaths(mounts, !isAvailable);
        const currentPaths = _mountedPaths(nextMounts, !isAvailable);
        available = isAvailable;
        reason = data.reason || "";
        schemes = data.schemes || [];
        mounts = nextMounts;
        if (data.portables !== undefined)
            portables = data.portables || [];
        const added = currentPaths.filter(path => !previousPaths.includes(path));
        const removed = previousPaths.filter(path => !currentPaths.includes(path));
        if (added.length > 0)
            mountsAdded(added);
        if (removed.length > 0)
            mountsRemoved(removed);
    }
}
