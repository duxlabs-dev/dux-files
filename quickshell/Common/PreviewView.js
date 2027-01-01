.pragma library

const minZoom = 0.25;
const maxZoom = 8;
const zoomStep = 1.25;

const textApplications = /^application\/(json|xml|javascript|ecmascript|x-javascript|x-sh|x-shellscript|x-csh|x-perl|x-python|x-ruby|x-php|sql|toml|yaml|x-yaml|x-desktop|x-ini|x-subrip|x-trash|x-awk|x-tex|pgp-keys|pgp-signature|x-pem-file|x-x509-ca-cert|x-zerosize)$|^application\/.+\+(json|xml)$/;

function extensionOf(name) {
    if (!name)
        return "";
    const dot = name.lastIndexOf(".");
    return dot >= 0 ? name.slice(dot).toLowerCase() : "";
}

function isAnimatedImage(mime, name) {
    const ext = extensionOf(name);
    return mime === "image/gif" || mime === "image/webp" || ext === ".gif" || ext === ".webp";
}

function kindFor(mime, name) {
    const ext = extensionOf(name);
    const m = (mime || "").toLowerCase();

    if (m === "application/pdf" || ext === ".pdf")
        return "pdf";
    if (m.startsWith("image/"))
        return "image";
    if (m.startsWith("video/"))
        return "video";
    if (m.startsWith("audio/"))
        return "audio";

    if (m === "text/markdown" || m === "text/x-markdown" || [".md", ".markdown", ".mdown", ".mkd", ".mkdn", ".mdwn"].includes(ext))
        return "document";
    if (m === "text/html" || m === "application/xhtml+xml" || [".html", ".htm", ".xhtml"].includes(ext))
        return "document";
    if (m === "application/vnd.openxmlformats-officedocument.wordprocessingml.document" ||
        m === "application/vnd.oasis.opendocument.text" ||
        m === "application/vnd.oasis.opendocument.text-template" ||
        m === "application/rtf" || m === "text/rtf" ||
        [".docx", ".odt", ".ott", ".rtf"].includes(ext))
        return "document";

    if (m === "text/csv" || m === "text/tab-separated-values" ||
        m === "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" ||
        m === "application/vnd.ms-excel.sheet.macroenabled.12" ||
        m === "application/vnd.oasis.opendocument.spreadsheet" ||
        [".csv", ".tsv", ".xlsx", ".xlsm", ".ods"].includes(ext))
        return "table";

    if (m === "application/vnd.openxmlformats-officedocument.presentationml.presentation" ||
        m === "application/vnd.oasis.opendocument.presentation" ||
        [".pptx", ".odp"].includes(ext))
        return "slides";

    if (m.startsWith("text/") || textApplications.test(m))
        return "text";

    return "";
}

function inlineSupports(entry, imageSizeLimit, backendAvailable) {
    if (!entry || entry.isDir)
        return false;
    const kind = kindFor(entry.mime ?? "", entry.name ?? "");
    switch (kind) {
    case "":
        return false;
    case "image":
        return isAnimatedImage(entry.mime ?? "", entry.name ?? "") && (imageSizeLimit < 0 || (entry.size ?? 0) <= imageSizeLimit);
    case "pdf":
    case "video":
    case "audio":
        return backendAvailable(kind) === true;
    default:
        return true;
    }
}

function clampZoom(zoom) {
    return Math.min(maxZoom, Math.max(minZoom, zoom));
}

function steppedZoom(zoom, direction) {
    return clampZoom(direction > 0 ? zoom * zoomStep : zoom / zoomStep);
}

function canZoom(zoom, direction) {
    return steppedZoom(zoom, direction) !== zoom;
}

function normalizeAngle(angle) {
    return ((angle % 360) + 360) % 360;
}

function panLimit(extent, crossExtent, zoom, angle) {
    const turned = normalizeAngle(angle) % 180 !== 0;
    return Math.max(0, ((turned ? crossExtent : extent) * zoom - extent) / 2);
}

function clampPan(value, limit) {
    return Math.min(limit, Math.max(-limit, value));
}

function formatTime(ms) {
    if (!ms || ms < 0)
        return "0:00";
    const total = Math.floor(ms / 1000);
    const hours = Math.floor(total / 3600);
    const mins = Math.floor((total % 3600) / 60);
    const secs = total % 60;
    const pad = n => (n < 10 ? "0" + n : String(n));
    return hours > 0 ? `${hours}:${pad(mins)}:${pad(secs)}` : `${mins}:${pad(secs)}`;
}

// Decode width for an image shown boxWidth wide. Steps of 256 px keep a resize
// from decoding again on every pixel.
function decodeWidth(boxWidth, pixelRatio) {
    return Math.max(256, Math.ceil(boxWidth * (pixelRatio > 0 ? pixelRatio : 1) / 256) * 256);
}

function anchorTarget(outline, link) {
    if (!String(link).startsWith("#"))
        return -1;
    let id = String(link).slice(1);
    try {
        id = decodeURIComponent(id);
    } catch (e) {}
    const items = outline || [];
    const hit = items.find(item => item.id === id) ?? items.find(item => String(item.id).toLowerCase() === id.toLowerCase());
    return hit ? hit.target : -1;
}

function escapeHtml(text) {
    return String(text || "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;");
}

function runsToRichText(runs, linkColor) {
    if (!runs || runs.length === 0)
        return "";
    const parts = [];
    for (const run of runs) {
        let html = escapeHtml(run.text).replace(/\n/g, "<br/>");
        if (run.code)
            html = `<code>${html}</code>`;
        if (run.bold)
            html = `<b>${html}</b>`;
        if (run.italic)
            html = `<i>${html}</i>`;
        if (run.underline)
            html = `<u>${html}</u>`;
        if (run.strike)
            html = `<s>${html}</s>`;
        if (run.href)
            html = `<a href="${escapeHtml(run.href)}" style="color:${linkColor || "#66aaff"}">${html}</a>`;
        parts.push(html);
    }
    // Rich text folds tabs and repeated spaces otherwise.
    return `<span style="white-space:pre-wrap">${parts.join("")}</span>`;
}

function runsToPlainText(runs) {
    if (!runs || runs.length === 0)
        return "";
    return runs.map(r => r.text || "").join("");
}

// TextEdit reports line and paragraph breaks of a selection as U+2028 and U+2029.
function cleanSelectedText(text) {
    return String(text || "").replace(/\u200b/g, "").replace(/[\u2028\u2029]/g, "\n");
}

function tsvCell(cell) {
    return String(cell ?? "").replace(/[\t\r\n]+/g, " ");
}

function rowToTSV(row) {
    return (row || []).map(tsvCell).join("\t");
}

function tableToTSV(headers, rows) {
    const lines = [];
    if (headers && headers.length > 0)
        lines.push(rowToTSV(headers));
    for (const row of rows || [])
        lines.push(rowToTSV(row));
    return lines.join("\n");
}

function listItemPrefix(item) {
    const indent = "  ".repeat(Math.min(item.depth || 0, 6));
    switch (item.checked) {
    case true:
        return `${indent}[x] `;
    case false:
        return `${indent}[ ] `;
    default:
        return item.ordered === true ? `${indent}${item.number || 0}. ` : `${indent}• `;
    }
}

function listItemToPlainText(item) {
    const text = runsToPlainText(item.runs).trim();
    if (text === "")
        return "";
    return listItemPrefix(item) + text;
}

function blockToPlainText(block) {
    switch (block?.type) {
    case "heading":
    case "paragraph":
        return runsToPlainText(block.runs).trim();
    case "blockquote":
        return runsToPlainText(block.runs).trim().split("\n").map(line => "> " + line).join("\n").replace(/^> $/, "");
    case "code":
        return String(block.text || "");
    case "list":
        return (block.items || []).map(listItemToPlainText).filter(line => line !== "").join("\n");
    case "table":
        return tableToTSV(block.headers, block.rows);
    case "thematic_break":
        return "---";
    default:
        return "";
    }
}

function blocksToPlainText(blocks) {
    return (blocks || []).map(blockToPlainText).filter(text => text !== "").join("\n\n");
}

function slideToPlainText(slide) {
    if (!slide)
        return "";
    return [blocksToPlainText(slide.blocks), String(slide.notes || "").trim()].filter(text => text !== "").join("\n\n");
}

function slidesToPlainText(slides, slideLabel) {
    const parts = [];
    (slides || []).forEach((slide, index) => {
        const text = slideToPlainText(slide);
        if (text !== "")
            parts.push(slides.length > 1 ? `--- ${slideLabel(index)} ---\n${text}` : text);
    });
    return parts.join("\n\n");
}
