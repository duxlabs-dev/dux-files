import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";
import { source } from "./qml-script.mjs";

const ctx = vm.createContext({});
vm.runInContext(source("../Common/PreviewView.js").replace(/^\.pragma.*$/gm, ""), ctx);
const view = vm.runInContext("({kindFor, isAnimatedImage, inlineSupports, clampZoom, steppedZoom, canZoom, normalizeAngle, panLimit, clampPan, formatTime, runsToRichText, decodeWidth, anchorTarget, cleanSelectedText, rowToTSV, tableToTSV, blocksToPlainText, slideToPlainText, slidesToPlainText})", ctx);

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

test("inlineSupports falls back to thumbnails without a backend or past the image limit", () => {
    const entry = (name, mime, size = 1000) => ({ name, mime, size, isDir: false });
    const all = () => true;
    const none = () => false;
    assert.equal(view.inlineSupports(null, -1, all), false);
    assert.equal(view.inlineSupports({ name: "dir", isDir: true }, -1, all), false);
    assert.equal(view.inlineSupports(entry("a.bin", "application/octet-stream"), -1, all), false);
    assert.equal(view.inlineSupports(entry("a.png", "image/png"), -1, all), false);
    assert.equal(view.inlineSupports(entry("a.gif", "image/gif", 500), 1000, all), true);
    assert.equal(view.inlineSupports(entry("a.webp", "image/webp", 2000), 1000, all), false);
    assert.equal(view.inlineSupports(entry("a.webp", "image/webp", 2000), -1, all), true);
    assert.equal(view.inlineSupports(entry("a.mp4", "video/mp4"), -1, all), true);
    assert.equal(view.inlineSupports(entry("a.mp4", "video/mp4"), -1, none), false);
    assert.equal(view.inlineSupports(entry("a.pdf", "application/pdf"), -1, kind => kind === "pdf"), true);
    assert.equal(view.inlineSupports(entry("a.flac", "audio/flac"), -1, kind => kind === "pdf"), false);
    assert.equal(view.inlineSupports(entry("a.md", "text/markdown"), -1, none), true);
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
    assert.equal(html, '<span style="white-space:pre-wrap"><b>&lt;script&gt;</b><a href="https://example.org" style="color:#3399ff"> link</a></span>');
});

test("images decode near the shown size in steps", () => {
    assert.equal(view.decodeWidth(640, 1), 768);
    assert.equal(view.decodeWidth(641, 1), 768);
    assert.equal(view.decodeWidth(640, 2), 1280);
    assert.equal(view.decodeWidth(0, 0), 256);
});

test("anchors find their heading", () => {
    const outline = [{ id: "install", target: 4 }, { id: "configuración", target: 9 }];
    assert.equal(view.anchorTarget(outline, "#install"), 4);
    assert.equal(view.anchorTarget(outline, "#Install"), 4);
    assert.equal(view.anchorTarget(outline, "#configuraci%C3%B3n"), 9);
    assert.equal(view.anchorTarget(outline, "#100%"), -1);
    assert.equal(view.anchorTarget(outline, "https://example.org"), -1);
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

test("a copied selection uses plain newlines", () => {
    assert.equal(view.cleanSelectedText("one\u2029two\u2028three\u200b"), "one\ntwo\nthree");
    assert.equal(view.cleanSelectedText(null), "");
});

test("tables copy as TSV with cells kept on one line", () => {
    assert.equal(view.rowToTSV(["a\tb", "c\nd", null]), "a b\tc d\t");
    assert.equal(view.tableToTSV(["Name", "Qty"], [["Pen", "2"], ["Ink", "10"]]), "Name\tQty\nPen\t2\nInk\t10");
    assert.equal(view.tableToTSV([], [["only"]]), "only");
    assert.equal(view.tableToTSV([], []), "");
});

test("a document copies as plain text in reading order", () => {
    const text = view.blocksToPlainText([
        { "type": "heading", "level": 1, "runs": [{ "text": "Title" }] },
        { "type": "paragraph", "runs": [{ "text": "Some " }, { "text": "bold", "bold": true }, { "text": " text" }] },
        { "type": "blockquote", "runs": [{ "text": "first\nsecond" }] },
        { "type": "code", "text": "x := 1\n" },
        { "type": "list", "items": [
            { "ordered": true, "number": 3, "runs": [{ "text": "third" }] },
            { "depth": 1, "runs": [{ "text": "nested" }] },
            { "checked": true, "runs": [{ "text": "done" }] },
            { "checked": false, "runs": [{ "text": "todo" }] },
            { "runs": [{ "text": "  " }] }
        ] },
        { "type": "image", "src": "/tmp/a.png" },
        { "type": "table", "headers": ["A", "B"], "rows": [["1", "2"]] },
        { "type": "thematic_break" },
        { "type": "paragraph", "runs": [] }
    ]);
    assert.equal(text, ["Title", "Some bold text", "> first\n> second", "x := 1\n", "3. third\n  • nested\n[x] done\n[ ] todo", "A\tB\n1\t2", "---"].join("\n\n"));
    assert.equal(view.blocksToPlainText(null), "");
});

test("slides copy with their notes and a label per slide", () => {
    const slides = [
        { "blocks": [{ "type": "heading", "runs": [{ "text": "Intro" }] }], "notes": " say hello " },
        { "blocks": [], "notes": "" },
        { "blocks": [{ "type": "paragraph", "runs": [{ "text": "End" }] }] }
    ];
    const label = index => `Slide ${index + 1}`;
    assert.equal(view.slideToPlainText(slides[0]), "Intro\n\nsay hello");
    assert.equal(view.slidesToPlainText(slides, label), "--- Slide 1 ---\nIntro\n\nsay hello\n\n--- Slide 3 ---\nEnd");
    assert.equal(view.slidesToPlainText([slides[2]], label), "End");
    assert.equal(view.slidesToPlainText([], label), "");
});
