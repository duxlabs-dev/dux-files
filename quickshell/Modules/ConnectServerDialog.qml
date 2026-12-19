pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser

OverlayDialog {
    id: root

    property string errorText: ""
    property string server: ""
    property var shares: []

    readonly property var recentServers: NetworkService.servers.filter(server => !NetworkService.failures.some(failure => failure.uri === server.uri))

    component SectionHeader: StyledText {
        color: Theme.primary
        font.pixelSize: Theme.fontSizeSmall
        font.weight: Theme.fontWeightMedium
    }

    signal connected(string path)

    function ask() {
        reset();
        addressField.text = schemeDropdown.currentValue === "" ? "" : schemeDropdown.currentValue + "://";
        open();
        addressField.forceActiveFocus();
    }

    function reset() {
        errorText = "";
        server = "";
        shares = [];
    }

    function submit(uri) {
        const target = (uri || addressField.displayText).trim();
        addressField.commitInputMethod();
        if (target === "")
            return;
        errorText = "";
        NetworkService.connectTo(target, result => root.present(target, result), "", autoconnectToggle.checked);
    }

    function present(target, result) {
        if (result.shares) {
            showShares(result);
            return;
        }
        const path = localPath(result);
        if (path === "") {
            showFailure(target, result);
            return;
        }
        connected(path);
        close();
    }

    function localPath(result) {
        if (result.error)
            return "";
        return result.location || result.mount?.path || "";
    }

    function showShares(result) {
        errorText = "";
        server = result.server;
        shares = result.shares;
        addressField.text = result.server;
        if (!visible)
            open();
    }

    function failureText(failure) {
        switch (failure.reason) {
        case "password":
            return I18n.tr("Password required", "reason a network share could not be connected automatically");
        case "unreachable":
            return I18n.tr("Server not reachable", "reason a network share could not be connected automatically");
        default:
            return failure.message ?? "";
        }
    }

    function showFailure(target, result) {
        errorText = result.error || I18n.tr("Connected, but the share has no local folder. The %1 service may not be running.", "connect dialog error when a mounted share has no fuse path, %1 is the service name").arg("gvfs FUSE");
        if (visible)
            return;
        addressField.text = target;
        open();
    }

    title: I18n.tr("Connect to Server", "connect to server dialog header")
    onAccepted: submit("")
    onAboutToShow: autoconnectToggle.checked = false

    Column {
        width: parent.width
        spacing: Theme.spacingM

        DDropdown {
            id: schemeDropdown

            width: parent.width
            visible: NetworkService.schemes.length > 0
            text: I18n.tr("Protocol", "label for the network protocol picker")
            options: NetworkService.schemes
            currentValue: NetworkService.schemes[0] ?? ""
            onValueChanged: value => addressField.text = value + "://"
        }

        DTextField {
            id: addressField

            width: parent.width
            outlined: true
            isError: root.errorText !== ""
            supportingText: root.errorText
            labelText: I18n.tr("Address", "label for a server address input")
            placeholderText: "sftp://host/path"
            onAccepted: root.submit("")
        }

        DToggle {
            id: autoconnectToggle

            width: parent.width
            text: I18n.tr("Autoconnect", "option that connects a network share automatically at login and when the network comes back")
            onToggled: checked => autoconnectToggle.checked = checked
        }

        SectionHeader {
            visible: root.server !== ""
            text: I18n.tr("Shares on %1", "header above the shares of a browsed server, %1 is the server").arg(root.server)
        }

        StyledText {
            visible: root.server !== "" && root.shares.length === 0
            text: I18n.tr("This server offers no shares", "connect dialog note when a browsed server lists nothing")
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }

        Repeater {
            model: root.shares

            FilePlaceRow {
                required property var modelData

                width: parent.width
                label: modelData.name
                subtitle: modelData.comment ?? ""
                iconName: "folder-remote"
                busy: NetworkService.connecting
                onClicked: root.submit(modelData.uri)
            }
        }

        SectionHeader {
            visible: root.server === "" && NetworkService.failures.length > 0
            text: I18n.tr("Failed autoconnect", "header above network shares that could not be connected automatically")
        }

        Repeater {
            id: failedRows

            // keeps each row, and its focus, across the events that replace the list
            model: ScriptModel {
                objectProp: "uri"
                values: root.server === "" ? NetworkService.failures : []
            }
            onItemRemoved: (index, item) => {
                if (!item.activeFocus)
                    return;
                const reason = item.focusReason;
                Qt.callLater(() => (failedRows.itemAt(Math.min(index, failedRows.count - 1)) ?? addressField).forceActiveFocus(reason));
            }

            FilePlaceRow {
                required property var modelData

                readonly property string customName: NetworkService.servers.find(server => server.uri === modelData.uri)?.customName ?? ""
                readonly property string reason: root.failureText(modelData)

                width: parent.width
                label: customName || modelData.uri
                subtitle: customName ? [reason, modelData.uri].filter(Boolean).join(", ") : reason
                Accessible.description: subtitle
                tooltipText: I18n.tr("Reconnect", "action that connects a failed network share again")
                glyph: "link_off"
                actionIcon: "delete"
                actionTooltip: I18n.tr("Delete", "confirm dialog default confirm button")
                busy: modelData.connecting === true
                onClicked: {
                    if (!busy)
                        NetworkService.reconnect(modelData.uri);
                }
                onActionTriggered: NetworkService.forget(modelData.uri)
                Keys.onDeletePressed: event => {
                    if (!event.isAutoRepeat && !busy)
                        actionTriggered();
                }
            }
        }

        SectionHeader {
            visible: root.server === "" && root.recentServers.length > 0
            text: I18n.tr("Recent", "header above previously used servers")
        }

        Repeater {
            model: ScriptModel {
                objectProp: "uri"
                values: root.server === "" ? root.recentServers : []
            }

            FilePlaceRow {
                required property var modelData

                width: parent.width
                label: modelData.customName || modelData.uri
                subtitle: modelData.customName ? modelData.uri : ""
                Accessible.description: subtitle
                iconName: "folder-remote"
                actionIcon: "close"
                busy: NetworkService.connecting
                onClicked: root.submit(modelData.uri)
                onActionTriggered: NetworkService.forget(modelData.uri)
            }
        }
    }

    actions: [
        DButton {
            text: I18n.tr("Connect", "connect to server dialog action")
            enabled: !NetworkService.connecting
            onClicked: root.submit("")
        }
    ]
}
