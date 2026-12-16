.pragma library

const minZoom = 0.25;
const maxZoom = 8;
const zoomStep = 1.25;

function kindFor(mime, textual) {
    switch (mime ?? "") {
    case "":
    case "inode/directory":
        return "generic";
    case "application/pdf":
        return "pdf";
    case "text/markdown":
    case "text/x-markdown":
        return "markdown";
    }
    switch (mime.split("/")[0]) {
    case "image":
        return "image";
    case "video":
        return "video";
    case "audio":
        return "audio";
    }
    return textual ? "text" : "generic";
}

function readsText(kind) {
    return kind === "text" || kind === "markdown";
}

function playsMedia(kind) {
    return kind === "video" || kind === "audio";
}

function transforms(kind) {
    return kind === "image" || kind === "pdf";
}

function clampZoom(zoom) {
    return Math.min(maxZoom, Math.max(minZoom, zoom));
}

function steppedZoom(zoom, direction) {
    return clampZoom(direction > 0 ? zoom * zoomStep : zoom / zoomStep);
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

function clock(ms) {
    const total = Math.max(0, Math.floor(ms / 1000));
    const hours = Math.floor(total / 3600);
    const minutes = Math.floor(total / 60) % 60;
    const seconds = String(total % 60).padStart(2, "0");
    return hours > 0 ? `${hours}:${String(minutes).padStart(2, "0")}:${seconds}` : `${minutes}:${seconds}`;
}

function attribute(tag, name) {
    const match = tag.match(new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s>]+))`, "i"));
    return match ? match[1] ?? match[2] ?? match[3] : "";
}

const zeroWidthSpace = "\u200B";
const localImage = /\[[^[\]\\`<|\r\n]*\]\([ \t]*(?:<([^<>\\|\r\n]*)>|([^\s()<>\\|]*))(?:[ \t]+(?:"[^"\\|\r\n]*"|'[^'\\|\r\n]*'|\([^()\\|\r\n]*\)))?[ \t]*\)/y;

function isRemote(src) {
    const url = src.trim();
    return url.includes("&") || (/^([a-z][a-z0-9+.-]*:|\/\/)/i.test(url) && !/^(file|data):/i.test(url));
}

function imageMarkdown(alt, src) {
    return src === "" || isRemote(src) ? alt : `![${alt.replace(/[[\]\\`<|\r\n]/g, "")}](<${src}>)`;
}

function htmlImage(tag) {
    return imageMarkdown(attribute(tag, "alt"), attribute(tag, "src"));
}

function rewriteImages(text) {
    return text.replace(/^[ \t]*(<img\b[^<>]*>)[ \t]*$/gim, (whole, tag) => `\n${htmlImage(tag)}\n`).replace(/<img\b[^<>]*>/gi, htmlImage).replace(/!\[([^[\]]*)\]\(\s*<?\s*([^\s()<>[\]]*)[^()[\]]*\)/g, (whole, alt, src) => isRemote(src) ? alt : whole).replace(/!\[([^[\]]*)\](\[[^[\]]*\])?(?!\()/g, "$1");
}

function localProse(text) {
    const unstyled = text.replace(/<style\b[\s\S]*?(<\/style>|$)/gi, block => block.replace(/[^\n]/g, ""));
    return rewriteImages(unstyled.replace(/^[ \t]*<\/?(div|p|center|span|picture|source|br|link)\b[^<>]*>[ \t]*$/gim, ""));
}

function defuseImages(text) {
    return text.replace(/!\[/g, (marker, offset) => {
        localImage.lastIndex = offset + 1;
        const image = localImage.exec(text);
        return image && !isRemote(image[1] ?? image[2]) ? marker : `!${zeroWidthSpace}[`;
    });
}

function defuse(text) {
    return defuseImages(text).replace(/<img\b|url\(|\sbackground\s*=/gi, found => found[0] + zeroWidthSpace + found.slice(1));
}

function fenceOpening(line) {
    return line.match(/^ {0,3}(`{3,}(?=[^`]*$)|~{3,})/)?.[1] ?? "";
}

function fenceClosing(fence) {
    return new RegExp(`^ {0,3}${fence[0]}{${fence.length},}[ \\t]*$`);
}

function localMarkdown(text) {
    const chunks = [];
    let closing = null;
    for (const line of text.split(/\r\n?|\n/)) {
        const fence = closing ? "" : fenceOpening(line);
        const code = closing !== null || fence !== "";
        if (chunks[chunks.length - 1]?.code !== code)
            chunks.push({ code, lines: [] });
        chunks[chunks.length - 1].lines.push(line);
        if (fence !== "")
            closing = fenceClosing(fence);
        else if (closing?.test(line))
            closing = null;
    }
    return defuse(chunks.map(chunk => chunk.code ? chunk.lines.join("\n") : localProse(chunk.lines.join("\n"))).join("\n"));
}
