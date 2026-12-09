import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";
import { source } from "./qml-script.mjs";

const ctx = vm.createContext({});
vm.runInContext(source("../Common/PreviewView.js").replace(/^\.pragma.*$/gm, ""), ctx);
const view = vm.runInContext("({kindFor, isAnimatedImage, clampZoom, steppedZoom, canZoom, normalizeAngle, panLimit, clampPan, formatTime, runsToRichText})", ctx);

test("kindFor classifies media, documents, tables, slides, code and unsupported binaries", () => {
    assert.equal(view.kindFor("application/pdf"), "pdf");
    assert.equal(view.kindFor("image/png"), "image");
    assert.equal(view.kindFor("video/mp4"), "video");
    assert.equal(view.kindFor("audio/flac"), "audio");
    assert.equal(view.kindFor("text/markdown", "README.md"), "document");
    assert.equal(view.kindFor("text/html", "index.html"), "document");
    assert.equal(view.kindFor("application/vnd.openxmlformats-officedocument.wordprocessingml.document", "a.docx"), "document");
    assert.equal(view.kindFor("text/csv", "data.csv"), "table");
    assert.equal(view.kindFor("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "book.xlsx"), "table");
    assert.equal(view.kindFor("application/vnd.openxmlformats-officedocument.presentationml.presentation", "deck.pptx"), "slides");
    assert.equal(view.kindFor("text/plain", "notes.txt"), "text");
    assert.equal(view.kindFor("application/json", "config.json"), "text");
    assert.equal(view.kindFor("application/octet-stream", "blob.bin"), "");
    assert.equal(view.kindFor(""), "");
    assert.equal(view.kindFor(null), "");
});

test("animated images are distinguished from static ones", () => {
    assert.equal(view.isAnimatedImage("image/gif", "a.gif"), true);
    assert.equal(view.isAnimatedImage("image/webp", "a.webp"), true);
    assert.equal(view.isAnimatedImage("image/png", "a.png"), false);
});

test("formatTime renders mm:ss and h:mm:ss", () => {
    assert.equal(view.formatTime(0), "0:00");
    assert.equal(view.formatTime(65000), "1:05");
    assert.equal(view.formatTime(3661000), "1:01:01");
});

test("runsToRichText escapes HTML and preserves safe formatting", () => {
    const html = view.runsToRichText([
        { text: "<script>", bold: true },
        { text: " link", href: "https://example.org" }
    ], "#3399ff");
    assert.equal(html, '<b>&lt;script&gt;</b><a href="https://example.org" style="color:#3399ff"> link</a>');
});

test("stepping up and down is symmetric and clamped", () => {
    assert.equal(view.steppedZoom(2, 1), 2.5);
    assert.equal(view.steppedZoom(2, -1), 1.6);
    assert.equal(view.steppedZoom(8, 1), 8);
    assert.equal(view.steppedZoom(0.25, -1), 0.25);
});

test("a full turn returns to zero", () => {
    assert.equal(view.normalizeAngle(360), 0);
    assert.equal(view.normalizeAngle(-90), 270);
    assert.equal(view.normalizeAngle(450), 90);
});

test("a quarter turn swaps the axis that can pan", () => {
    assert.equal(view.panLimit(1000, 500, 2, 0), 500);
    assert.equal(view.panLimit(1000, 500, 1, 0), 0);
    assert.equal(view.panLimit(1000, 500, 2, 90), 0);
    assert.equal(view.panLimit(1000, 500, 1, 90), 0);
    assert.equal(view.panLimit(1000, 500, 1, 180), 0);
});

test("canZoom is false at the zoom limits", () => {
    assert.equal(view.canZoom(8, 1), false);
    assert.equal(view.canZoom(8, -1), true);
    assert.equal(view.canZoom(0.25, -1), false);
    assert.equal(view.canZoom(1, 1), true);
});
