import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";
import { lift, source } from "./qml-script.mjs";

const fileOps = source("../Services/FileOpsService.qml");

function context() {
    const ctx = vm.createContext({
        FilePaths: {
            parentOf: path => {
                if (path === "" || path === "/")
                    return "";
                const cut = path.lastIndexOf("/");
                return cut <= 0 ? "/" : path.substring(0, cut);
            }
        }
    });
    lift(fileOps, "affectedDirs", ctx);
    return ctx;
}

test("removing kinds collect source parents and destination", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({ kind: "move", sources: ["/net/a/f"], dest: "/net/b" })], ["/net/a", "/net/b"]);
    assert.deepEqual([...ctx.affectedDirs({ kind: "trash", sources: ["/net/a/f"] })], ["/net/a"]);
    assert.deepEqual([...ctx.affectedDirs({ kind: "move", moved: [{ from: "/net/b/f", to: "/net/a/f" }] })], ["/net/b", "/net/a"]);
});

test("non-removing kinds only touch destination and created entries", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({ kind: "copy", sources: ["/net/a/f"], dest: "/net/b" })], ["/net/b"]);
    assert.deepEqual([...ctx.affectedDirs({ kind: "extract", created: [{ path: "/net/z/inner/file" }], dest: "/net/z/inner" })], ["/net/z/inner"]);
    assert.deepEqual([...ctx.affectedDirs({ kind: "restore", sources: ["docs"], created: [{ path: "/net/x/docs", dir: true }] })], ["/net/x"]);
});

test("undoing newFolderWith also touches the destination parent", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({ kind: "newFolderWith", replay: "undo", dest: "/net/x/group" })], ["/net/x/group", "/net/x"]);
    assert.deepEqual([...ctx.affectedDirs({ kind: "newFolderWith", replay: "redo", dest: "/net/x" })], ["/net/x"]);
});

test("dedupes and handles missing jobs", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({ kind: "move", sources: ["/n/a", "/n/b"], dest: "/n" })], ["/n"]);
    assert.deepEqual([...ctx.affectedDirs({ kind: "copy", dest: "" })], []);
    assert.deepEqual([...ctx.affectedDirs(null)], []);
});
