import QtQuick
import qs.Common
import qs.DCommon.Widgets

OverlayDialog {
    id: root

    property string message: ""
    property string subject: ""
    property string confirmText: I18n.tr("Delete", "confirm dialog default confirm button")
    property bool danger: true

    signal confirmed

    function confirm() {
        confirmed();
        close();
    }

    supportingText: message
    onAccepted: confirm()

    actions: [
        DButton {
            id: confirmButton
            text: root.confirmText
            variant: root.danger ? "tonal" : "filled"
            danger: root.danger
            onClicked: root.confirm()
        }
    ]

    // the popup focuses its item with PopupFocusReason, which draws no focus ring on controls;
    // redo it with a keyboard reason once the open sequence settles
    onVisibleChanged: {
        if (visible)
            Qt.callLater(root.focusConfirm);
    }

    function focusConfirm() {
        if (!root.visible)
            return;
        // setFocus skips a reason update while the item already holds the scope focus
        confirmButton.focus = false;
        confirmButton.forceActiveFocus(Qt.TabFocusReason);
    }
}
