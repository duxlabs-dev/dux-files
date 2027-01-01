pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtTest
import Quickshell
import qs.Common
import qs.Services
import qs.Modules
import qs.DCommon.Common as DC
import qs.DCommon.Widgets

ShellRoot {
    id: fixture

    readonly property var log: Log.scoped("fixture")
    property int failures: 0
    property var sent: []
    property var window: null
    property bool ready: false

    function check(label, actual, expected) {
        const ok = JSON.stringify(actual) === JSON.stringify(expected);
        if (!ok) {
            failures++;
            log.error(`FAIL ${label}: got ${JSON.stringify(actual)} want ${JSON.stringify(expected)}`);
            return false;
        }
        log.info(`ok ${label}`);
        return true;
    }

    function deletes() {
        return sent.filter(call => call.method === "files.op.delete").length;
    }

    Component {
        id: mainWindow

        MainWindow {
            windowId: 1
        }
    }

    Component {
        id: fieldDialog

        OverlayDialog {
            title: I18n.tr("Field focus fixture", "test dialog title")

            TextField {
                text: "ab"
            }

            actions: [
                DButton {
                    text: I18n.tr("OK", "test dialog confirm button")
                }
            ]
        }
    }

    Component.onCompleted: {
        DC.Style.theme = Theme;
        DC.Style.settings = SettingsData;
        DC.I18n.backend = I18n;
        DC.Paths.backend = Paths;
        DC.Log.backend = Log;
        DC.Host.session = SessionService;
        DC.Host.cache = CacheData;
        DC.Host.files = DirectoryService;
        window = mainWindow.createObject(fixture);
        ready = true;
    }

    readonly property QtObject fakeTransport: QtObject {
        property bool connected: true

        function subscribeTopic(topic, cb) {
        }

        function unsubscribeTopic(topic, cb) {
        }

        function call(method, params, callback) {
            sendRequest(method, params, response => callback?.(DuxFilesService.unwrap(response)));
        }

        function sendRequest(method, params, callback) {
            fixture.sent = fixture.sent.concat([
                {
                    "method": method,
                    "params": params
                }
            ]);
            if (!callback)
                return;
            if (method === "files.op.jobs") {
                callback({
                    "result": {}
                });
                return;
            }
            callback({
                "result": {
                    "job": {
                        "id": "j1",
                        "kind": "delete",
                        "state": "running",
                        "progress": {
                            "filesDone": 0,
                            "filesTotal": 1,
                            "bytesDone": 0,
                            "bytesTotal": 0,
                            "currentPath": "",
                            "bytesPerSec": 0,
                            "estimating": false
                        }
                    }
                }
            });
        }
    }

    TestCase {
        name: "DialogFocus"
        when: fixture.ready

        // tryVerify failures never reach stdout here and would leave the marker printed;
        // every wait is followed by a counted check so a timeout fails the fixture
        function waitFor(label, condition) {
            tryVerify(condition);
            check(label, condition(), true);
        }

        function test_dialogArrowFocus() {
            const win = fixture.window;
            SettingsData.motionDuration = -1;
            FileOpsService.transport = fixture.fakeTransport;
            win.minimumSize = Qt.size(900, 620);
            win.implicitWidth = 900;
            win.implicitHeight = 620;

            const focus = () => win.contentItem.Window?.window?.activeFocusItem;
            const dialogOf = () => {
                let dialog = focus();
                while (dialog && !(dialog instanceof DDialog))
                    dialog = dialog.parent;
                return dialog;
            };
            const buttonsOf = dialog => {
                const found = [];
                const walk = item => {
                    for (const child of item.children) {
                        if (child instanceof DButton)
                            found.push(child);
                        walk(child);
                    }
                };
                walk(dialog);
                return found;
            };
            const openDialog = () => {
                win.dialogs.confirmDelete(["/tmp/test.txt"], "test.txt");
                waitFor("confirm dialog opens", () => win.dialogs.anyOpen);
                waitFor("dialog takes focus", () => focus() !== null);
                const dialog = dialogOf();
                const buttons = buttonsOf(dialog);
                const cancel = buttons.find(button => button.text === "Cancel");
                const del = buttons.find(button => button.text === "Delete");
                check("cancel button found", cancel !== undefined, true);
                check("delete button found", del !== undefined, true);
                // the forced keyboard-reason focus (and its ring) lands one loop turn after open
                waitFor("confirm button holds keyboard focus", () => focus() === del && del.visualFocus);
                return {
                    dialog,
                    cancel,
                    del
                };
            };

            // fresh open: the confirm button holds keyboard focus and Enter still confirms
            let screen = openDialog();
            check("initial focus is the confirm button", focus() === screen.del, true);
            check("the confirm button shows its focus ring", screen.del.visualFocus, true);
            keyPress(Qt.Key_Return);
            waitFor("dialog closes on enter at open", () => !win.dialogs.anyOpen);
            check("enter at open confirms", fixture.deletes(), 1);

            // reopen focuses the confirm again; left reaches Cancel, Enter there cancels
            screen = openDialog();
            check("reopen focuses the confirm button", focus() === screen.del, true);
            keyPress(Qt.Key_Left);
            waitFor("left lands on Cancel", () => focus() === screen.cancel);
            keyPress(Qt.Key_Return);
            waitFor("dialog closes on enter at Cancel", () => !win.dialogs.anyOpen);
            check("enter on focused Cancel cancels", fixture.deletes(), 1);

            // arrows walk the row and stop at the edges
            screen = openDialog();
            keyPress(Qt.Key_Left);
            waitFor("left reaches Cancel again", () => focus() === screen.cancel);
            keyPress(Qt.Key_Right);
            waitFor("right returns to Delete", () => focus() === screen.del);
            keyPress(Qt.Key_Right);
            check("right stops at the last action", focus() === screen.del, true);
            keyPress(Qt.Key_Left);
            waitFor("left walks back to Cancel", () => focus() === screen.cancel);
            keyPress(Qt.Key_Escape);
            waitFor("dialog closes on escape", () => !win.dialogs.anyOpen);
            check("escape cancels", fixture.deletes(), 1);

            // Enter on the focused confirm deletes; modified arrows stay untouched
            screen = openDialog();
            keyPress(Qt.Key_Right);
            check("right stops at the confirm", focus() === screen.del, true);
            keyPress(Qt.Key_Return);
            waitFor("dialog closes on enter at Delete", () => !win.dialogs.anyOpen);
            check("enter on focused Delete confirms", fixture.deletes(), 2);

            screen = openDialog();
            keyPress(Qt.Key_Right, Qt.ControlModifier);
            check("ctrl+right does not move focus", focus() === screen.del, true);
            keyPress(Qt.Key_Escape);
            waitFor("dialog closes on second escape", () => !win.dialogs.anyOpen);
            check("no extra delete was requested", fixture.deletes(), 2);
        }

        function test_dialogTextFieldArrows() {
            const win = fixture.window;
            SettingsData.motionDuration = -1;
            const dialog = fieldDialog.createObject(win.contentItem);
            if (!check("field dialog created", dialog !== null, true))
                return;
            dialog.open();
            waitFor("field dialog opens", () => dialog.visible);
            const findField = item => {
                if (item instanceof TextField)
                    return item;
                for (const child of item.children) {
                    const found = findField(child);
                    if (found)
                        return found;
                }
                return null;
            };
            const field = findField(dialog.contentItem);
            if (!check("text field found", field !== null, true))
                return;
            field.forceActiveFocus(Qt.TabFocusReason);
            waitFor("text field takes focus", () => field.activeFocus);

            // a text input at its edge ignores the arrow, and the dialog must not steal it
            field.cursorPosition = 0;
            keyPress(Qt.Key_Left);
            check("left at text start stays in the field", field.activeFocus, true);
            field.cursorPosition = field.text.length;
            keyPress(Qt.Key_Right);
            check("right at text end stays in the field", field.activeFocus, true);

            dialog.close();
            waitFor("field dialog closes", () => !dialog.visible);
        }

        function cleanupTestCase() {
            if (fixture.failures === 0)
                fixture.log.info("FIXTURE PASS");
            Qt.callLater(Qt.quit);
        }
    }
}
