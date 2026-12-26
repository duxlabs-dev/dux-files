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

test("collects destination and source parents", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({ sources: ["/net/a/f1.txt", "/net/a/f2.txt"], dest: "/net/b" })], ["/net/a", "/net/b"]);
});

test("covers moves, renames and created entries", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({ moved: [{ from: "/net/x/old", to: "/net/y/new" }] })], ["/net/x", "/net/y"]);
    assert.deepEqual([...ctx.affectedDirs({ sources: ["/net/a/old"], created: [{ path: "/net/a/new" }] })], ["/net/a"]);
});

test("dedupes and skips empty paths", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({ sources: ["/n/a", "/n/b"], dest: "/n" })], ["/n"]);
    assert.deepEqual([...ctx.affectedDirs({ dest: "" })], []);
});

test("handles missing jobs and unknown fields", () => {
    const ctx = context();
    assert.deepEqual([...ctx.affectedDirs({})], []);
    assert.deepEqual([...ctx.affectedDirs(null)], []);
    assert.deepEqual([...ctx.affectedDirs({ sources: [], dest: "/net/c" })], ["/net/c"]);
});
