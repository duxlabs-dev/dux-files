pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs.Common
import qs.Services
import qs.Modules
import qs.DCommon.Common as DC
import qs.DCommon.FileBrowser
import "Common/PreviewView.js" as PreviewView

ShellRoot {
    id: fixture

    readonly property var log: Log.scoped("fixture")
    property int failures: 0
    property var view: null
    property bool ready: false
    property bool pdfChecked: false

    function check(label, actual, expected) {
        const ok = JSON.stringify(actual) === JSON.stringify(expected);
        if (!ok) {
            failures++;
            log.error(`FAIL ${label}: got ${JSON.stringify(actual)} want ${JSON.stringify(expected)}`);
            return;
        }
        log.info(`ok ${label}`);
    }

    function finish() {
        if (failures === 0)
            log.info("FIXTURE PASS");
        Qt.callLater(Qt.quit);
    }

    Window {
        id: mouseWindow

        width: 700
        height: 500
        visible: true
    }

    Item {
        id: host

        width: 800
        height: 600
    }

    Component {
        id: overlayComponent

        PreviewOverlay {
            width: host.width
            height: host.height
        }
    }

    Component {
        id: paneComponent

        FilePreviewPane {
            width: 360
            height: 600
        }
    }

    Component {
        id: docComponent

        PreviewDocument {
            width: 280
            height: 400
        }
    }

    Component {
        id: slidesComponent

        PreviewSlides {
            width: 1200
            height: 700
        }
    }

    Component {
        id: tableComponent

        PreviewTable {
            width: 600
            height: 300
        }
    }

    Component {
        id: pdfComponent

        PreviewPdf {
            width: 400
            height: 400
        }
    }

    Component {
        id: textComponent

        PreviewText {
            width: 400
            height: 120
        }
    }

    Component {
        id: anchorSpy

        SignalSpy {
            signalName: "anchorActivated"
        }
    }

    Component.onCompleted: {
        DC.Style.theme = Theme;
        DC.I18n.backend = I18n;
        DC.Paths.backend = Paths;
        ClipboardService.transport = {
            "call": () => {}
        };

        const view = overlayComponent.createObject(host);
        fixture.view = view;

        view.present({
            "path": "/nonexistent/blob.bin",
            "name": "blob.bin",
            "mime": "application/octet-stream"
        });
        check("an unsupported format does not open it", view.open, false);

        view.present({
            "path": "/nonexistent/photo.png",
            "name": "photo.png",
            "mime": "image/png"
        });
        check("an image opens it", [view.open, view.kind], [true, "image"]);
        check("the view starts unzoomed and upright", [view.zoom, view.angle, view.panX, view.panY], [1, 0, 0, 0]);

        view.zoomBy(1);
        check("zooming in steps up", view.zoom, 1.25);
        view.zoomBy(-1);
        check("zooming out steps back", view.zoom, 1);

        for (let step = 0; step < 20; step++)
            view.zoomBy(1);
        check("zooming in stops at the ceiling", view.zoom, 8);
        for (let step = 0; step < 40; step++)
            view.zoomBy(-1);
        check("zooming out stops at the floor", view.zoom, 0.25);

        view.rotateBy(90);
        check("rotating right turns a quarter", view.angle, 90);
        view.rotateBy(-180);
        check("rotating left turns back and past zero", view.angle, 270);
        view.rotateBy(90);
        check("a full turn normalizes to zero", view.angle, 0);

        view.reset();
        view.zoomBy(1);
        view.panTo(100000, 100000);
        check("panning stops at the image edge", [view.panX > 0, view.panY > 0], [true, true]);
        view.panTo(-100000, -100000);
        check("panning stops at the other edge", [view.panX < 0, view.panY < 0], [true, true]);

        view.reset();
        check("resetting drops zoom, angle and pan", [view.zoom, view.angle, view.panX, view.panY], [1, 0, 0, 0]);

        fixture.ready = true;
    }

    function findItem(item, predicate) {
        for (const child of item.children ?? []) {
            if (predicate(child))
                return child;
            const match = findItem(child, predicate);
            if (match)
                return match;
        }
        return null;
    }

    TestCase {
        name: "PdfPreview"
        when: fixture.ready

        // Quickshell prints no QtTest results, so a failed test has to reach the
        // fixture and say what it compared.
        function compare(actual, expected, message) {
            if (qtest_compareInternal(actual, expected))
                return;
            fixture.log.error(`${message ?? "compare"}: got ${JSON.stringify(actual)} want ${JSON.stringify(expected)}\n${new Error().stack}`);
            fail("compare");
        }

        function cleanup() {
            if (!qtest_results.failed)
                return;
            fixture.failures++;
            fixture.log.error(`FAIL ${qtest_results.functionName}`);
        }

        function test_optional_pdf() {
            const view = fixture.view;
            view.present({
                "path": FilePaths.fromUrl(Qt.resolvedUrl("preview.pdf")),
                "name": "preview.pdf",
                "mime": "application/pdf"
            });
            compare(view.open, true);
            compare(view.kind, "pdf");

            if (PdfService.available) {
                verify(view.pageView !== null);
                tryCompare(view.pageView, "ready", true);
                compare(view.errorMessage, "");

                view.present({
                    "path": FilePaths.fromUrl(Qt.resolvedUrl("outline.pdf")),
                    "name": "outline.pdf",
                    "mime": "application/pdf"
                });
                tryCompare(view.pageView, "ready", true);
                tryVerify(() => view.pageView.hasOutline);
                compare(view.pageView.outlineItems.map(item => [item.title, item.level, item.page]), [["Chapter 1", 0, 0], ["Section 1.1", 1, 1], ["Section 1.2", 1, 2], ["Deep 1.2.1", 2, 2], ["Chapter 2", 0, 3]]);
                view.outlineOpen = true;
                const outline = fixture.findItem(view, item => item.baseLevel !== undefined && item.isCurrent !== undefined);
                verify(outline !== null);
                compare(outline.visible, true);
                outline.activated(4, outline.items[4]);
                tryCompare(view.pageView, "currentPage", 3);
                view.outlineOpen = false;
                view.zoom = 2;
                compare(view.pageView.zoom, 2);
                view.angle = 90;
                compare(view.pageView.angle, 90);

                view.present({
                    "path": FilePaths.fromUrl(Qt.resolvedUrl("missing.pdf")),
                    "name": "missing.pdf",
                    "mime": "application/pdf"
                });
                tryCompare(view.pageView, "failed", true);
                compare(view.errorMessage, "This file could not be opened");
            } else {
                compare(PdfService.unavailable, true);
                compare(view.pageView, null);
                compare(view.errorMessage, "PDF preview is not available. Install Qt PDF support to view this file.");
            }

            const label = fixture.findItem(view, item => item.text === view.errorMessage);
            verify(label !== null);
            compare(label.visible, true);
            view.dismiss();
            compare(view.open, false);
            compare(view.entry, null);
            compare(view.errorMessage, "");
            view.present({
                "path": FilePaths.fromUrl(Qt.resolvedUrl("preview.png")),
                "name": "preview.png",
                "mime": "image/png"
            });
            compare(view.kind, "image");
            compare(view.open, true);
            compare(view.pageView, null);
            const image = fixture.findItem(view, item => item.source !== undefined && item.paintedWidth !== undefined);
            verify(image !== null);
            tryCompare(image, "status", Image.Ready);
            compare(view.errorMessage, "");

            // Verify all new preview viewers instantiate cleanly via Loader
            view.present({
                "path": "/nonexistent/code.go",
                "name": "code.go",
                "mime": "text/plain"
            });
            compare(view.kind, "text");
            tryVerify(() => view.textView !== null);
            view.openFind();
            const findBar = fixture.findItem(view, item => typeof item.focusField === "function");
            verify(findBar !== null);
            compare(findBar.visible, true);
            verify(findBar.height > 0);
            const findField = fixture.findItem(findBar, item => item.cursorPosition !== undefined && item.echoMode !== undefined);
            verify(findField !== null);
            compare(findField.clip, true);
            view.closeFind();

            view.present({
                "path": "/nonexistent/readme.md",
                "name": "readme.md",
                "mime": "text/markdown"
            });
            compare(view.kind, "document");
            tryVerify(() => view.docView !== null);

            view.present({
                "path": "/nonexistent/data.csv",
                "name": "data.csv",
                "mime": "text/csv"
            });
            compare(view.kind, "table");
            tryVerify(() => view.tableView !== null);

            view.present({
                "path": "/nonexistent/deck.pptx",
                "name": "deck.pptx",
                "mime": "application/vnd.openxmlformats-officedocument.presentationml.presentation"
            });
            compare(view.kind, "slides");
            tryVerify(() => view.slidesView !== null);

            view.present({
                "path": "/nonexistent/song.mp3",
                "name": "song.mp3",
                "mime": "audio/mpeg"
            });
            compare(view.kind, "audio");
            if (MediaService.available)
                tryVerify(() => view.mediaView !== null);

            view.dismiss();
            compare(FileBrowserMetrics.previewOverlayOpen, false);

            // Verify integrated FilePreviewPane loads PreviewInline for rich files
            let expandedEntry = null;
            FileBrowserMetrics.richPreviewViewer = Qt.resolvedUrl("Modules/PreviewInline.qml");
            FileBrowserMetrics.richPreviewSupports = entry => PreviewView.inlineSupports(entry, -1, () => true);
            FileBrowserMetrics.previewExpandSupports = entry => Boolean(entry && !entry.isDir && PreviewView.kindFor(entry.mime ?? "", entry.name ?? "") !== "");
            FileBrowserMetrics.previewExpandAction = entry => {
                expandedEntry = entry;
            };

            const pane = paneComponent.createObject(host);
            verify(pane !== null);

            // Static PNG uses native FilePreviewImage but can still expand
            pane.entries = [{
                "path": FilePaths.fromUrl(Qt.resolvedUrl("preview.png")),
                "name": "preview.png",
                "extension": "png",
                "mime": "image/png",
                "isDir": false,
                "size": 128,
                "mtimeMs": 0,
                "ctimeMs": 0,
                "owner": "",
                "mode": ""
            }];
            pane.settleNow();
            compare(pane.viewer, "image");
            compare(pane.canExpand, true);
            compare(pane.compactInfo, false);

            // PDF renders inline via PreviewInline with compact info
            pane.entries = [{
                "path": FilePaths.fromUrl(Qt.resolvedUrl("preview.pdf")),
                "name": "preview.pdf",
                "extension": "pdf",
                "mime": "application/pdf",
                "isDir": false,
                "size": 1024,
                "mtimeMs": 0,
                "ctimeMs": 0,
                "owner": "",
                "mode": ""
            }];
            pane.settleNow();
            compare(pane.viewer, "rich");
            compare(pane.compactInfo, true);
            tryVerify(() => pane.viewerItem !== null);
            compare(pane.viewerItem.kind, "pdf");
            if (PdfService.available)
                tryVerify(() => pane.viewerItem.pageView !== null);

            // Markdown renders inline via PreviewDocument
            pane.entries = [{
                "path": "/nonexistent/readme.md",
                "name": "readme.md",
                "extension": "md",
                "mime": "text/markdown",
                "isDir": false,
                "size": 512,
                "mtimeMs": 0,
                "ctimeMs": 0,
                "owner": "",
                "mode": ""
            }];
            pane.settleNow();
            compare(pane.viewer, "rich");
            compare(pane.viewerItem.kind, "document");
            tryVerify(() => pane.viewerItem.docView !== null);

            // CSV renders inline via PreviewTable
            pane.entries = [{
                "path": "/nonexistent/data.csv",
                "name": "data.csv",
                "extension": "csv",
                "mime": "text/csv",
                "isDir": false,
                "size": 256,
                "mtimeMs": 0,
                "ctimeMs": 0,
                "owner": "",
                "mode": ""
            }];
            pane.settleNow();
            compare(pane.viewerItem.kind, "table");
            tryVerify(() => pane.viewerItem.tableView !== null);

            // PPTX renders inline via PreviewSlides
            pane.entries = [{
                "path": "/nonexistent/deck.pptx",
                "name": "deck.pptx",
                "extension": "pptx",
                "mime": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
                "isDir": false,
                "size": 4096,
                "mtimeMs": 0,
                "ctimeMs": 0,
                "owner": "",
                "mode": ""
            }];
            pane.settleNow();
            compare(pane.viewerItem.kind, "slides");
            tryVerify(() => pane.viewerItem.slidesView !== null);

            // Expand action wires back cleanly
            FileBrowserMetrics.previewExpandAction(pane.entry);
            compare(expandedEntry.name, "deck.pptx");

            pane.destroy();
            FileBrowserMetrics.richPreviewViewer = "";
            FileBrowserMetrics.richPreviewSupports = null;
            FileBrowserMetrics.previewExpandSupports = null;
            FileBrowserMetrics.previewExpandAction = null;

            fixture.pdfChecked = true;
        }

        function test_document_table_narrow_overflow() {
            const doc = docComponent.createObject(host);
            doc.blocks = [{
                "type": "table",
                "headers": ["Unit", "Activity", "Hours", "Start", "Due"],
                "rows": [["1", "1.1 Intro", "1.3", "12/10/2026", "13/10/2026"]]
            }];
            let tblBox = null;
            tryVerify(() => {
                tblBox = fixture.findItem(doc, item => item && item.hasOwnProperty("needsHScroll"));
                return tblBox !== null;
            });
            compare(tblBox.clip, true);
            verify(tblBox.width <= doc.width);
            compare(tblBox.needsHScroll, true);

            const tblFlick = fixture.findItem(tblBox, item => item && item.hasOwnProperty("contentWidth") && item.horizontal === true);
            verify(tblFlick !== null);
            verify(tblFlick.contentWidth > tblFlick.width);

            doc.width = 760;
            tryCompare(tblBox, "needsHScroll", false);
            compare(tblFlick.contentWidth, tblFlick.width);
            doc.destroy();
        }

        function test_document_lists_and_warnings() {
            const doc = docComponent.createObject(host);
            doc.warnings = [{
                    "code": "remote_image_blocked",
                    "count": 2,
                    "message": "Blocked 2 remote image(s) to avoid network requests."
                }, {
                    "code": "future_code",
                    "message": "Fallback text"
                }];
            doc.blocks = [{
                    "type": "list",
                    "ordered": true,
                    "items": [{
                            "ordered": true,
                            "number": 3,
                            "runs": [{
                                    "text": "a"
                                }]
                        }, {
                            "depth": 1,
                            "runs": [{
                                    "text": "x"
                                }]
                        }, {
                            "depth": 1,
                            "runs": [{
                                    "text": "y"
                                }]
                        }, {
                            "ordered": true,
                            "number": 4,
                            "runs": [{
                                    "text": "b"
                                }]
                        }]
                }];
            const markers = [];
            const collect = item => {
                for (const child of item.children ?? []) {
                    if (["3.", "4.", "•", "1.", "2."].includes(child.text))
                        markers.push(child.text);
                    collect(child);
                }
            };
            tryVerify(() => {
                markers.length = 0;
                collect(doc);
                return markers.length === 4;
            });
            compare(markers, ["3.", "•", "•", "4."]);
            const banner = fixture.findItem(doc, item => typeof item.text === "string" && item.text.indexOf("Fallback text") >= 0);
            verify(banner !== null);
            compare(banner.text, "Remote images blocked: 2 · Fallback text");
            doc.destroy();
        }

        function test_slides_single_image_fills_canvas() {
            const deck = slidesComponent.createObject(host);
            deck.slides = [{
                "index": 0,
                "title": "Slide 1",
                "blocks": [{
                    "type": "image",
                    "src": "/nonexistent/slide1.png"
                }],
                "notes": ""
            }];
            deck.currentSlide = 0;
            compare(deck.singleImageSlide, true);
            const hero = fixture.findItem(deck, item => item && item.visible && item.fillMode === Image.PreserveAspectFit && item.width > 1000);
            verify(hero !== null);
            verify(hero.height > 500);
            deck.destroy();
        }

        function test_slides_untitled_outline_is_translated() {
            const deck = slidesComponent.createObject(host);
            deck.slides = [{
                "index": 0,
                "title": "Intro",
                "blocks": [],
                "notes": ""
            }, {
                "index": 1,
                "title": "",
                "blocks": [],
                "notes": ""
            }];
            deck.outlineOpen = true;
            const outline = fixture.findItem(deck, item => item && Array.isArray(item.items) && item.items.length === 2);
            verify(outline !== null);
            compare(outline.items.map(i => i.title), ["1. Intro", "Slide 2"]);
            deck.destroy();
        }

        function test_text_refresh_keeps_scroll_and_match() {
            let lineTotal = 60;
            const fakeFiles = {
                "previewPage": (path, lineOffset, lineLimit, maxBytes, callback) => {
                    const lines = [];
                    for (let i = 0; i < lineTotal; i++)
                        lines.push(`${path} hit line ${i}`);
                    callback({
                        "binary": false,
                        "text": lines.join("\n"),
                        "lineOffset": lineOffset,
                        "lines": lineTotal,
                        "totalLines": lineTotal,
                        "hasMore": false,
                        "scanCapped": false
                    });
                }
            };
            const viewer = textComponent.createObject(host, {
                "files": fakeFiles
            });
            const flick = fixture.findItem(viewer, item => item && item.hasOwnProperty("contentY") && item.hasOwnProperty("contentHeight"));
            verify(flick !== null);

            viewer.path = "/tmp/app.log";
            tryVerify(() => flick.contentHeight > flick.height + 200);
            compare(flick.contentY, 0);

            viewer.searchQuery = "hit";
            viewer.stepMatch(1);
            viewer.stepMatch(1);
            compare(viewer.currentMatch, 2);
            flick.contentY = 180;
            compare(flick.contentY, 180);

            lineTotal = 65;
            viewer.revision = 1;
            compare(flick.contentY, 180);
            compare(viewer.currentMatch, 2);

            viewer.path = "/tmp/other.log";
            compare(viewer.currentMatch, 0);
            compare(flick.contentY, 0);
            viewer.destroy();
        }

        function richFiles(reply) {
            return {
                "previewRich": (path, options, callback) => callback(reply(path, options))
            };
        }

        function paragraphs(count) {
            const blocks = [];
            for (let i = 0; i < count; i++)
                blocks.push({
                    "type": "paragraph",
                    "runs": [{
                            "text": `paragraph ${i}`
                        }]
                });
            return blocks;
        }

        function test_document_refresh_keeps_place() {
            let total = 700;
            const doc = docComponent.createObject(host, {
                "files": richFiles(() => ({
                            "blocks": paragraphs(total),
                            "outline": [{
                                    "id": "last-part",
                                    "title": "Last part",
                                    "target": 650
                                }]
                        }))
            });
            const flick = fixture.findItem(doc, item => item && item.hasOwnProperty("contentY") && item.contentHeight > 1000);
            doc.path = "/tmp/notes.md";
            tryCompare(doc, "pageCount", 3);
            doc.goToPage(1);
            const scroller = flick ?? fixture.findItem(doc, item => item && item.hasOwnProperty("contentY") && item.contentHeight > 1000);
            tryVerify(() => scroller.contentHeight > 2000);
            scroller.contentY = 900;
            total = 701;
            doc.revision++;
            compare([doc.blocks.length, doc.blockPage, scroller.contentY], [701, 1, 900]);
            doc.jumpToAnchor("#last-part");
            tryCompare(doc, "blockPage", 2);
            tryVerify(() => scroller.contentY > 500);
            total = 10;
            doc.revision++;
            compare([doc.blockPage, scroller.contentY], [0, 0]);
            doc.path = "/tmp/other.md";
            tryCompare(scroller, "contentY", 0);
            doc.destroy();
        }

        function test_table_refresh_keeps_sort_and_scroll() {
            let rows = 200;
            const table = tableComponent.createObject(host, {
                "files": richFiles(() => {
                    const data = [];
                    for (let i = 0; i < rows; i++)
                        data.push([String(i), "b", "c", "d"]);
                    return {
                        "table": {
                            "columns": [0, 1, 2, 3].map(i => ({
                                        "index": i,
                                        "name": `c${i}`,
                                        "numeric": i === 0
                                    })),
                            "rows": data,
                            "rowOffset": 0,
                            "totalRows": rows,
                            "scanCapped": true
                        }
                    };
                })
            });
            table.path = "/tmp/a.csv";
            tryVerify(() => table.displayRows.length === 200);
            const list = fixture.findItem(table, item => item && item.hasOwnProperty("maximumContentY"));
            table.sortBy(0);
            table.sortBy(0);
            tryVerify(() => list.maximumContentY > 1000);
            list.contentY = list.originY + 600;
            list.contentX = 120;
            rows = 201;
            table.revision++;
            compare([table.displayRows[0][0], table.sortCol, table.sortDesc], ["200", 0, true]);
            compare([list.contentY - list.originY, list.contentX], [600, 120]);
            verify(fixture.findItem(table, item => typeof item.text === "string" && item.text === "Rows 1–201 of 201+ · 4 columns") !== null);
            table.destroy();
        }

        function test_table_block_shows_hidden_rows() {
            const doc = docComponent.createObject(host);
            const rows = [];
            for (let i = 0; i < 60; i++)
                rows.push([String(i)]);
            doc.blocks = [{
                    "type": "table",
                    "headers": ["n"],
                    "rows": rows
                }];
            let box = null;
            tryVerify(() => {
                box = fixture.findItem(doc, item => item && item.hasOwnProperty("hiddenRows"));
                return box !== null;
            });
            compare([box.bodyRows.length, box.hiddenRows], [40, 20]);
            const label = fixture.findItem(box, item => item.text === "Show more rows (20 hidden)");
            verify(label !== null && label.visible);
            box.extraRows += 200;
            compare([box.bodyRows.length, box.hiddenRows, label.visible], [60, 0, false]);
            doc.destroy();
        }

        function test_rich_text_keeps_white_space() {
            const doc = docComponent.createObject(host);
            doc.blocks = [{
                    "type": "paragraph",
                    "runs": [{
                            "text": "a\tb    c"
                        }]
                }];
            let edit = null;
            tryVerify(() => {
                edit = fixture.findItem(doc, item => item && item.hasOwnProperty("runs"));
                return edit !== null;
            });
            compare(edit.getText(0, edit.length), "a\tb    c");
            doc.destroy();
        }

        function test_text_copies_selection_or_whole_file() {
            const whole = "line 1\nline 2\nline 3\nline 4";
            let paged = false;
            const fakeFiles = {
                "previewPage": (path, lineOffset, lineLimit, maxBytes, callback) => callback({
                        "binary": false,
                        "text": paged ? "line 1\nline 2" : whole,
                        "lineOffset": 0,
                        "lines": paged ? 2 : 4,
                        "totalLines": 4,
                        "hasMore": paged,
                        "scanCapped": false
                    }),
                "previewWhole": (path, callback) => callback({
                        "binary": false,
                        "text": whole,
                        "truncated": false
                    })
            };
            const viewer = textComponent.createObject(host, {
                "files": fakeFiles
            });
            viewer.path = "/tmp/notes.txt";
            const editor = fixture.findItem(viewer, item => item && item.readOnly === true && item.selectByMouse === true);
            verify(editor !== null);

            editor.select(0, 6);
            viewer.copySelectionOrAll();
            compare(Quickshell.clipboardText, "line 1");
            compare(ToastService.message, "Copied");

            viewer.selectAll();
            compare(editor.selectedText.length, whole.length);
            editor.deselect();
            viewer.copySelectionOrAll();
            compare(Quickshell.clipboardText, whole);
            compare(ToastService.message, "Copied all text");

            paged = true;
            viewer.revision = 1;
            compare(viewer.hasNextPage, true);
            Quickshell.clipboardText = "";
            viewer.copyAllText();
            compare(Quickshell.clipboardText, whole);
            viewer.destroy();
        }

        function test_document_select_all_and_copy() {
            const doc = docComponent.createObject(host);
            doc.blocks = [
                {
                    "type": "heading",
                    "level": 1,
                    "runs": [
                        {
                            "text": "Title"
                        }
                    ]
                },
                {
                    "type": "paragraph",
                    "runs": [
                        {
                            "text": "Body text"
                        }
                    ]
                },
                {
                    "type": "code",
                    "text": "x := 1"
                },
                {
                    "type": "table",
                    "headers": ["A", "B"],
                    "rows": [["1", "2"]]
                }
            ];
            const edits = [];
            const collect = item => {
                for (const child of item.children ?? []) {
                    if (typeof child.syncAllSelected === "function")
                        edits.push(child);
                    collect(child);
                }
            };
            tryVerify(() => {
                edits.length = 0;
                collect(doc);
                return edits.length === 3;
            });

            doc.selectAll();
            compare(doc.allSelected, true);
            compare(edits.map(edit => edit.selectedText), ["Title", "Body text", "x := 1"]);
            doc.copySelectionOrAll("Body");
            compare(Quickshell.clipboardText, "Title\n\nBody text\n\nx := 1\n\nA\tB\n1\t2");
            compare(ToastService.message, "Copied all text");

            edits[1].select(0, 4);
            compare(doc.allSelected, false);
            compare(edits.map(edit => edit.selectedText), ["", "Body", ""]);
            doc.copySelectionOrAll(edits[1].selectedText);
            compare(Quickshell.clipboardText, "Body");
            compare(ToastService.message, "Copied");

            doc.selectAll();
            doc.path = "/nonexistent/other.md";
            doc.load();
            compare(doc.allSelected, false);
            doc.destroy();
        }

        function test_table_copies_rows_as_tsv() {
            const table = tableComponent.createObject(host);
            table.columns = [
                {
                    "index": 0,
                    "name": "Name",
                    "numeric": false
                },
                {
                    "index": 1,
                    "name": "",
                    "numeric": true
                }
            ];
            table.displayRows = [["Pen", "2"], ["Ink\tblack", "10"]];
            table.selectAll();
            compare(table.allSelected, true);
            table.copySelectionOrAll();
            compare(Quickshell.clipboardText, "Name\tColumn 2\nPen\t2\nInk black\t10");
            table.destroy();
        }

        function test_slides_copy_current_or_every_slide() {
            const deck = slidesComponent.createObject(host);
            deck.slides = [
                {
                    "index": 0,
                    "title": "Intro",
                    "blocks": [
                        {
                            "type": "heading",
                            "runs": [
                                {
                                    "text": "Intro"
                                }
                            ]
                        }
                    ],
                    "notes": "say hello"
                },
                {
                    "index": 1,
                    "title": "",
                    "blocks": [
                        {
                            "type": "paragraph",
                            "runs": [
                                {
                                    "text": "End"
                                }
                            ]
                        }
                    ],
                    "notes": ""
                }
            ];
            deck.selectAll();
            compare(deck.allSelected, true);
            deck.copySelectionOrAll();
            compare(Quickshell.clipboardText, "Intro\n\nsay hello");
            deck.stepSlide(1);
            compare(deck.allSelected, false);
            deck.copyAllSlides();
            compare(Quickshell.clipboardText, "--- Slide 1 ---\nIntro\n\nsay hello\n\n--- Slide 2 ---\nEnd");
            deck.destroy();
        }

        function test_pdf_copies_page_and_document_text() {
            if (!PdfService.available)
                skip("Qt PDF is not installed");
            const pdf = pdfComponent.createObject(host, {
                "source": Qt.resolvedUrl("text.pdf")
            });
            tryCompare(pdf, "ready", true);
            compare(pdf.pageCount, 2);
            compare(pdf.pageText(1), "Second page");

            pdf.copySelectionOrAll();
            compare(Quickshell.clipboardText, "First page");

            Quickshell.clipboardText = "";
            pdf.copyAllPages();
            tryCompare(Quickshell, "clipboardText", "First page\n\nSecond page");
            compare(ToastService.message, "Copied all text");
            pdf.destroy();
        }

        function run(text, extra) {
            return Object.assign({
                "text": text
            }, extra);
        }

        function textWith(item, text) {
            let found = null;
            tryVerify(() => {
                found = fixture.findItem(item, child => child.hasOwnProperty("copyPrefix") && child.getText(0, child.length) === text);
                return found !== null && found.width > 0 && found.height > 0;
            });
            wait(50);
            return found;
        }

        // Drags from before the character at start in one text to the one at end in another.
        function dragText(from, start, to, end) {
            const a = from.positionToRectangle(start);
            const b = to.positionToRectangle(end);
            mousePress(from, a.x + 1, a.y + a.height / 2);
            mouseMove(from, a.x + 8, a.y + a.height / 2);
            mouseMove(to, b.x + 1, b.y + b.height / 2);
            mouseRelease(to, b.x + 1, b.y + b.height / 2);
        }

        function selectionOf(viewer) {
            return fixture.findItem(viewer, item => item.hasOwnProperty("laidOut"));
        }

        function test_document_selects_across_blocks() {
            const doc = docComponent.createObject(mouseWindow.contentItem, {
                "width": 680,
                "height": 480
            });
            doc.blocks = [{
                    "type": "heading",
                    "level": 1,
                    "runs": [run("Title")]
                }, {
                    "type": "paragraph",
                    "runs": [run("First paragraph with "), run("a link", {
                            "href": "#end"
                        })]
                }, {
                    "type": "list",
                    "items": [{
                            "ordered": true,
                            "number": 1,
                            "runs": [run("one")]
                        }, {
                            "depth": 1,
                            "runs": [run("nested")]
                        }]
                }, {
                    "type": "table",
                    "headers": ["a", "b"],
                    "rows": [["1", "2"]]
                }, {
                    "type": "code",
                    "text": "x = 1\n  y = 2"
                }, {
                    "type": "blockquote",
                    "runs": [run("quoted")]
                }, {
                    "type": "paragraph",
                    "runs": [run("Last paragraph")]
                }];
            doc.outline = [{
                    "id": "end",
                    "title": "end",
                    "target": 6
                }];
            const area = selectionOf(doc);
            const first = textWith(doc, "First paragraph with a link");
            const last = textWith(doc, "Last paragraph");
            const table = fixture.findItem(doc, item => item.hasOwnProperty("blockSelected"));

            const middle = "1. one\n  • nested\n\na\tb\n1\t2\n\nx = 1\n  y = 2\n\n> quoted\n\n";
            dragText(first, 6, last, 4);
            compare(area.selectedText(), "paragraph with a link\n\n" + middle + "Last");
            compare([table.blockSelected, doc.hasSelection, last.activeFocus], [true, true, false]);

            dragText(last, 4, first, 6);
            compare(area.selectedText(), "paragraph with a link\n\n" + middle + "Last");

            const one = textWith(doc, "one");
            dragText(first, 6, one, 2);
            compare(area.selectedText(), "paragraph with a link\n\n1. on");
            compare([table.blockSelected, last.selectedText], [false, ""]);

            const end = last.positionToRectangle(4);
            mouseClick(last, end.x + 1, end.y + end.height / 2, Qt.LeftButton, Qt.ShiftModifier);
            compare(area.selectedText(), "paragraph with a link\n\n" + middle + "Last");

            doc.selectAll();
            compare([doc.allSelected, last.selectedText], [true, "Last paragraph"]);
            mouseClick(last, 5, 5);
            compare([doc.allSelected, doc.hasSelection, area.selectedText(), last.selectedText], [false, false, "", ""]);

            wait(600);
            const word = first.positionToRectangle(8);
            mouseDoubleClickSequence(first, word.x, word.y + word.height / 2);
            compare(area.selectedText(), "paragraph");
            mouseClick(first, word.x, word.y + word.height / 2);
            compare(area.selectedText(), "First paragraph with a link");

            wait(600);
            const spy = anchorSpy.createObject(doc, {
                "target": first
            });
            const link = first.positionToRectangle(24);
            mouseClick(first, link.x + 1, link.y + link.height / 2);
            compare(spy.count, 1);
            dragText(first, 23, first, 26);
            compare([spy.count, area.selectedText()], [1, "lin"]);
            doc.clearSelection();
            compare(doc.hasSelection, false);
            doc.destroy();
        }

        function test_document_drag_scrolls_past_the_edge() {
            const doc = docComponent.createObject(mouseWindow.contentItem, {
                "width": 400,
                "height": 200
            });
            doc.blocks = paragraphs(60);
            const area = selectionOf(doc);
            const first = textWith(doc, "paragraph 0");
            tryVerify(() => area.flickable.contentHeight > 1000);
            mousePress(first, 2, 5);
            mouseMove(first, 12, 5);
            mouseMove(doc, 60, 320);
            tryVerify(() => area.flickable.contentY > 400);
            mouseRelease(doc, 60, 320);
            const lines = area.selectedText().split("\n\n");
            verify(lines.length > 15);
            compare(lines[0], "paragraph 0");
            compare(lines[10], "paragraph 10");
            const stopped = area.flickable.contentY;
            wait(60);
            compare(area.flickable.contentY, stopped);
            doc.goToPage(0);
            doc.blocks = paragraphs(3);
            compare([doc.hasSelection, area.selectedText()], [false, ""]);
            doc.destroy();
        }

        function test_slides_select_across_blocks() {
            const deck = slidesComponent.createObject(mouseWindow.contentItem, {
                "width": 680,
                "height": 480
            });
            deck.slides = [{
                    "index": 0,
                    "title": "Title",
                    "blocks": [{
                            "type": "heading",
                            "runs": [run("Title")]
                        }, {
                            "type": "paragraph",
                            "runs": [run("Point A")]
                        }, {
                            "type": "paragraph",
                            "runs": [run("Point B")]
                        }],
                    "notes": ""
                }, {
                    "index": 1,
                    "title": "",
                    "blocks": [],
                    "notes": ""
                }];
            const area = selectionOf(deck);
            dragText(textWith(deck, "Title"), 2, textWith(deck, "Point B"), 5);
            compare(area.selectedText(), "tle\n\nPoint A\n\nPoint");
            deck.goToSlide(1);
            compare([deck.hasSelection, area.selectedText()], [false, ""]);
            deck.destroy();
        }

        function cleanupTestCase() {
            if (!fixture.pdfChecked)
                fixture.failures++;
            fixture.view.destroy();
            fixture.finish();
        }
    }
}
