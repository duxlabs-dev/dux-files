import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.DCommon.Widgets

Rectangle {
    id: root

    property string query: ""
    property int matchCount: 0
    property int matchIndex: -1
    property bool compact: false

    readonly property int buttonIconSize: compact ? Theme.iconSizeSmall : Theme.iconSizeMedium
    readonly property real gap: compact ? Theme.spacingXXS : Theme.spacingXS

    signal queryEdited(string text)
    signal stepRequested(int delta)
    signal closeRequested

    function focusField() {
        field.forceActiveFocus();
        field.selectAll();
    }

    implicitHeight: (compact ? Theme.buttonHeightXS : Theme.buttonHeightS) + gap
    radius: Theme.cornerRadiusS
    color: Theme.surfaceContainer

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.spacingS
        anchors.rightMargin: root.gap
        spacing: root.gap

        DIcon {
            name: "search"
            size: Theme.iconSizeSmall
            color: Theme.surfaceVariantText
        }

        TextInput {
            id: field

            Layout.fillWidth: true
            clip: true
            text: root.query
            color: Theme.surfaceText
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            font.pixelSize: Theme.fontSizeSmall
            verticalAlignment: TextInput.AlignVCenter
            onTextChanged: root.queryEdited(text)
            Keys.priority: Keys.AfterItem
            Keys.onPressed: event => {
                if (event.modifiers & Qt.AltModifier)
                    return;
                switch (event.key) {
                case Qt.Key_Left:
                case Qt.Key_Right:
                case Qt.Key_Home:
                case Qt.Key_End:
                    event.accepted = true;
                    break;
                }
            }
            Keys.onReturnPressed: event => {
                root.stepRequested((event.modifiers & Qt.ShiftModifier) ? -1 : 1);
                event.accepted = true;
            }
            Keys.onEscapePressed: event => {
                root.closeRequested();
                event.accepted = true;
            }
        }

        StyledText {
            visible: root.query !== ""
            text: root.matchCount > 0
                ? `${Math.max(0, root.matchIndex) + 1}/${root.matchCount}`
                : I18n.tr("No matches", "preview search status when nothing matched")
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }

        DActionButton {
            iconName: "keyboard_arrow_up"
            iconSize: root.buttonIconSize
            enabled: root.matchCount > 0
            tooltipText: I18n.tr("Previous match", "tooltip on previous search match button")
            onClicked: root.stepRequested(-1)
        }

        DActionButton {
            iconName: "keyboard_arrow_down"
            iconSize: root.buttonIconSize
            enabled: root.matchCount > 0
            tooltipText: I18n.tr("Next match", "tooltip on next search match button")
            onClicked: root.stepRequested(1)
        }

        DActionButton {
            iconName: "close"
            iconSize: root.buttonIconSize
            tooltipText: I18n.tr("Close find", "tooltip on button closing the preview search bar")
            onClicked: root.closeRequested()
        }
    }
}
