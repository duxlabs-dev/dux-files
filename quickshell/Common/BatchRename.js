.pragma library

const maxNameBytes = 255;

function plan(items, rule, clashes) {
    const pattern = numberPattern(items, rule);
    const renames = items.map((item, index) => renamed(item, stemFor(item, rule, pattern, rule.start + index)));
    const uses = {};
    for (const rename of renames)
        uses[rename.target] = (uses[rename.target] ?? 0) + 1;
    const nested = insideRenamed(renames);
    for (const rename of renames)
        rename.problem = problemOf(rename, uses, clashes, nested);
    return renames;
}

function renamed(item, stem) {
    const kept = stem === item.stem ? stem : stem.trim();
    const to = kept + item.extension;
    return {
        "path": item.path,
        "parent": item.parent,
        "from": item.name,
        "to": to,
        "stem": kept,
        "target": (item.parent === "/" ? "" : item.parent) + "/" + to,
        "changed": to !== item.name,
        "problem": ""
    };
}

function stemFor(item, rule, pattern, number) {
    if (rule.text === "")
        return item.stem;
    switch (rule.mode) {
    case "replace":
        return item.stem.split(rule.text).join(rule.replacement);
    case "add":
        return placed(item.stem, rule.text, rule.position);
    default:
        return placed(item.stem, numbered(pattern, number), rule.position);
    }
}

function placed(stem, text, position) {
    switch (position) {
    case "before":
        return text + stem;
    case "after":
        return stem + text;
    default:
        return text;
    }
}

function numbered(pattern, number) {
    return pattern.replace(/#+(?!.*#)/, run => String(number).padStart(run.length, "0"));
}

function numberPattern(items, rule) {
    if (rule.position !== "whole" || rule.text.includes("#") || extensionsDiffer(items))
        return rule.text;
    return rule.text + " #";
}

function extensionsDiffer(items) {
    return new Set(items.map(item => item.extension.toLowerCase())).size === items.length;
}

function insideRenamed(renames) {
    const moving = new Set(renames.filter(rename => rename.changed).map(rename => rename.path));
    const inside = new Set();
    for (const parent of new Set(renames.map(rename => rename.parent))) {
        for (let folder = parent; folder !== ""; folder = folder.substring(0, folder.lastIndexOf("/"))) {
            if (!moving.has(folder))
                continue;
            inside.add(parent);
            break;
        }
    }
    return inside;
}

function problemOf(rename, uses, clashes, nested) {
    if (!rename.changed)
        return "";
    if (rename.stem === "" || rename.to === "." || rename.to === ".." || rename.to.includes("/"))
        return "invalid";
    if (byteLength(rename.to) > maxNameBytes)
        return "long";
    if (uses[rename.target] > 1)
        return "duplicate";
    if (nested.has(rename.parent))
        return "nested";
    return clashes[rename.target] ?? "";
}

function byteLength(text) {
    let bytes = 0;
    for (const character of text) {
        const code = character.codePointAt(0);
        bytes += code < 0x80 ? 1 : code < 0x800 ? 2 : code < 0x10000 ? 3 : 4;
    }
    return bytes;
}
