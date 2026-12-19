import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";
import { lift, source } from "./qml-script.mjs";

test("a re-prompt from the same server keeps the anonymous choice", () => {
    const ctx = vm.createContext({
        ask: null,
        anonymousUri: "",
        saveLocked: false,
        saveOptions: ["Never"],
        userField: { commitInputMethod() {} },
        domainField: { commitInputMethod() {} },
        passwordField: { commitInputMethod() {} },
        anonymousToggle: { checked: false },
        autoconnectToggle: {},
        saveDropdown: {},
        NetworkService: { answer() {}, abort() {} },
        open() {},
        close() {}
    });
    const dialog = source("../Modules/CredentialDialog.qml");
    lift(dialog, "present", ctx);
    lift(dialog, "submit", ctx);
    const prompt = (id, uri, canAnonymous = true) => ({ id, uri, canAnonymous });

    ctx.present(prompt("op1/1", "ftp://nas/"));
    assert.equal(ctx.anonymousToggle.checked, false);
    ctx.anonymousToggle.checked = true;
    ctx.submit();

    ctx.present(prompt("op1/2", "ftp://nas/"));
    assert.equal(ctx.anonymousToggle.checked, true);

    ctx.present(prompt("op1/3", "ftp://nas/", false));
    assert.equal(ctx.anonymousToggle.checked, false, "a prompt that hides the toggle never answers anonymously");

    ctx.present(prompt("op2/1", "ftp://other/"));
    assert.equal(ctx.anonymousToggle.checked, false);

    ctx.present(prompt("op3/1", "ftp://nas/"));
    ctx.anonymousToggle.checked = false;
    ctx.submit();
    ctx.present(prompt("op3/2", "ftp://nas/"));
    assert.equal(ctx.anonymousToggle.checked, false, "unticking it is remembered too");
});
