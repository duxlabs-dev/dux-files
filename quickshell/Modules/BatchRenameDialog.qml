pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import "../Common/BatchRename.js" as BatchRename

OverlayDialog {
    id: root

    property var items: []
    property var clashes: ({})
    property bool submitting: false
    property string mode: "number"

    readonly property string numberPosition: numberPositions[numberChips.currentIndex].value
    readonly property string addPosition: addPositions[addChips.currentIndex].value
    readonly property var modes: [
        {
            "value": "number",
            "text": I18n.tr("Number", "bulk rename mode giving every item a name with a number")
        },
        {
            "value": "replace",
            "text": I18n.tr("Replace text", "bulk rename mode replacing part of every name")
        },
        {
            "value": "add",
            "text": I18n.tr("Add text", "bulk rename mode adding text to every name")
        }
    ]
    readonly property var addPositions: [
        {
            "value": "before",
            "label": I18n.tr("Before the name", "bulk rename option putting the text in front of the current name")
        },
        {
            "value": "after",
            "label": I18n.tr("After the name", "bulk rename option putting the text behind the current name")
        }
    ]
    readonly property var numberPositions: [
        {
            "value": "whole",
            "label": I18n.tr("Replace the name", "bulk rename option dropping the current name")
        }
    ].concat(addPositions)
    readonly property var numberTemplates: ({
            "whole": I18n.tr("New name #", "bulk rename starting text, # stands for the number and has to stay"),
            "before": "#_",
            "after": "_#"
        })

    readonly property Item controls: {
        switch (mode) {
        case "replace":
            return replaceControls;
        case "add":
            return addControls;
        default:
            return numberControls;
        }
    }
    readonly property var rule: {
        switch (mode) {
        case "replace":
            return {
                "mode": mode,
                "text": findField.displayText,
                "replacement": replacementField.displayText,
                "position": "",
                "start": 0
            };
        case "add":
            return {
                "mode": mode,
                "text": addField.displayText,
                "position": addPosition,
                "start": 0
            };
        default:
            return {
                "mode": mode,
                "text": numberField.displayText,
                "position": numberPosition,
                "start": Number(startField.displayText || 1)
            };
        }
    }
    readonly property var renames: BatchRename.plan(items, rule, clashes)
    readonly property var changes: renames.filter(rename => rename.changed)
    readonly property var blocked: changes.find(rename => rename.problem !== "") ?? null
    readonly property bool ready: changes.length > 0 && blocked === null
    readonly property string status: {
        if (blocked)
            return problemText(blocked);
        if (rule.text === "")
            return "";
        if (changes.length === 0)
            return I18n.tr("No names change", "bulk rename note when the current settings leave every name as it is");
        return I18n.tr("%1 of %2 will be renamed", "bulk rename summary, %1 is how many names change, %2 is how many items are selected").arg(changes.length).arg(items.length);
    }

    signal submitted(var paths, var names)

    function ask(body) {
        const chosen = [];
        for (let i = 0; i < body.directory.count; i++) {
            const entry = body.directory.entries.get(i);
            if (!body.selection.contains(entry.path))
                continue;
            const cut = FileFormat.stemLength(entry.name, entry.isDir);
            chosen.push({
                "path": entry.path,
                "parent": FilePaths.parentOf(entry.path),
                "name": entry.name,
                "stem": entry.name.substring(0, cut),
                "extension": entry.name.substring(cut)
            });
        }
        mode = SessionData.lastUsed("renameMode", "number");
        numberChips.currentIndex = 0;
        addChips.currentIndex = 0;
        numberField.text = numberTemplates.whole;
        startField.text = "1";
        findField.text = "";
        replacementField.text = "";
        addField.text = "";
        items = chosen;
        recheck();
        preview.resetScroll();
        open();
        focusField();
    }

    function focusField() {
        switch (mode) {
        case "replace":
            findField.forceActiveFocus();
            return;
        case "add":
            addField.forceActiveFocus();
            return;
        }
        numberField.forceActiveFocus();
        const hash = numberField.text.indexOf("#");
        numberField.select(0, numberPosition === "whole" && hash > 0 ? numberField.text.substring(0, hash).trim().length : numberField.text.length);
    }

    function followTemplate() {
        if (Object.values(numberTemplates).includes(numberField.text))
            numberField.text = numberTemplates[numberPosition];
    }

    function problemText(rename) {
        switch (rename.problem) {
        case "long":
            return I18n.tr("%1 is too long for a name", "bulk rename problem, %1 is the new name").arg(rename.to);
        case "duplicate":
            return I18n.tr("More than one item would be named %1", "bulk rename problem, %1 is the new name").arg(rename.to);
        case "taken":
            return I18n.tr("%1 already exists in this folder.", "file conflict dialog explanation").arg(rename.to);
        case "nested":
            return I18n.tr("%1 is inside a folder that is also being renamed", "bulk rename problem, %1 is the current name").arg(rename.from);
        default:
            return I18n.tr("A name cannot be empty or contain a slash", "inline rename validation message");
        }
    }

    function recheck() {
        setClashes({});
        submitting = false;
        settle.restart();
    }

    function setClashes(found) {
        if (Object.keys(found).length > 0 || Object.keys(clashes).length > 0)
            clashes = found;
    }

    function checkClashes(done) {
        settle.stop();
        if (!ready)
            return;
        const asked = rule;
        FileOpsService.renameClashes(changes.map(rename => rename.path), changes.map(rename => rename.to), found => {
            if (asked !== rule || items.length === 0)
                return;
            setClashes(found);
            done?.();
        });
    }

    function submit() {
        if (!ready || submitting)
            return;
        submitting = true;
        checkClashes(finish);
    }

    function finish() {
        if (!ready) {
            submitting = false;
            return;
        }
        SessionData.remember({
            "renameMode": mode
        });
        submitted(changes.map(rename => rename.path), changes.map(rename => rename.to));
        close();
    }

    onRuleChanged: recheck()

    title: I18n.tr("Rename %1 items", "bulk rename dialog header").arg(items.length)
    acceptEnabled: ready
    onAccepted: submit()
    onClosed: {
        items = [];
        settle.stop();
    }

    Timer {
        id: settle

        interval: FilesMetrics.renameCheckDelay
        onTriggered: root.checkClashes()
    }

    DButtonGroup {
        width: parent.width
        fillWidth: true
        size: "small"
        arrowKeysSelect: false
        model: root.modes
        currentIndex: root.modes.findIndex(entry => entry.value === root.mode)
        onSelectionChanged: (index, selected) => {
            if (!selected)
                return;
            root.mode = root.modes[index].value;
            root.focusField();
        }
    }

    Column {
        id: numberControls

        width: parent.width
        visible: root.mode === "number"
        spacing: Theme.spacingM

        RowLayout {
            width: parent.width
            spacing: Theme.spacingS

            DTextField {
                id: numberField

                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                outlined: true
                labelText: root.numberPosition === "whole" ? I18n.tr("New name", "bulk rename field holding the name every item gets") : I18n.tr("Text to add", "bulk rename field holding the text added to every name")
                supportingText: I18n.tr("# becomes the number, ## gives 01, 02, 03", "bulk rename hint under the name field")
                onAccepted: root.submit()
            }

            DTextField {
                id: startField

                Layout.preferredWidth: FilesMetrics.renameStartWidth
                Layout.alignment: Qt.AlignTop
                outlined: true
                labelText: I18n.tr("Start at", "bulk rename field holding the first number")
                validator: RegularExpressionValidator {
                    regularExpression: /^[0-9]{0,9}$/
                }
                onAccepted: root.submit()
            }
        }

        DFilterChips {
            id: numberChips

            width: parent.width
            model: root.numberPositions
            showCounts: false
            onSelectionChanged: root.followTemplate()
        }
    }

    RowLayout {
        id: replaceControls

        width: parent.width
        visible: root.mode === "replace"
        spacing: Theme.spacingS

        DTextField {
            id: findField

            Layout.fillWidth: true
            outlined: true
            labelText: I18n.tr("Find", "bulk rename field holding the text to look for in every name")
            onAccepted: root.submit()
        }

        DTextField {
            id: replacementField

            Layout.fillWidth: true
            outlined: true
            labelText: I18n.tr("Replace with", "bulk rename field holding the text put in place of the found text")
            onAccepted: root.submit()
        }
    }

    Column {
        id: addControls

        width: parent.width
        visible: root.mode === "add"
        spacing: Theme.spacingM

        DTextField {
            id: addField

            width: parent.width
            outlined: true
            labelText: I18n.tr("Text to add", "bulk rename field holding the text added to every name")
            onAccepted: root.submit()
        }

        DFilterChips {
            id: addChips

            width: parent.width
            model: root.addPositions
            showCounts: false
        }
    }

    Rectangle {
        width: parent.width
        height: preview.height + Theme.spacingS * 2
        radius: Theme.cornerRadiusM
        color: Theme.chipSurface

        DListView {
            id: preview

            x: Theme.spacingM
            y: Theme.spacingS
            width: parent.width - Theme.spacingM * 2
            height: FilesMetrics.renamePreviewRowHeight * Math.min(FilesMetrics.renamePreviewRows, count) + numberControls.implicitHeight - root.controls.implicitHeight
            clip: true
            rowFadeEnabled: false
            model: root.items.length

            delegate: RowLayout {
                id: row

                required property int index
                readonly property var rename: root.renames[index] ?? null
                readonly property bool changed: rename?.changed ?? false

                width: preview.width
                height: FilesMetrics.renamePreviewRowHeight
                spacing: Theme.spacingS

                StyledText {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    text: row.rename?.from ?? ""
                    color: Theme.surfaceVariantText
                    font.pixelSize: Theme.fontSizeSmall
                    elide: Text.ElideMiddle
                }

                DIcon {
                    name: I18n.isRtl ? "arrow_back" : "arrow_forward"
                    size: Theme.iconSizeSmall
                    color: Theme.surfaceVariantText
                    opacity: row.changed ? 1 : 0
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    text: row.rename?.to ?? ""
                    color: {
                        if (row.rename?.problem)
                            return Theme.error;
                        return row.changed ? Theme.surfaceText : Theme.surfaceVariantText;
                    }
                    font.pixelSize: Theme.fontSizeSmall
                    elide: Text.ElideMiddle
                }
            }
        }
    }

    StyledText {
        width: parent.width
        text: root.status || " "
        color: root.blocked ? Theme.error : Theme.surfaceVariantText
        font.pixelSize: Theme.fontSizeSmall
        horizontalAlignment: Text.AlignLeft
        elide: Text.ElideMiddle
    }

    actions: [
        DButton {
            text: I18n.tr("Rename", "rename dialog header")
            enabled: root.ready
            onClicked: root.submit()
        }
    ]
}
