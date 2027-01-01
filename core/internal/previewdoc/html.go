package previewdoc

import (
	"bytes"
	"fmt"
	"path/filepath"
	"strconv"
	"strings"

	xhtml "golang.org/x/net/html"
)

var htmlOmittedTags = map[string]bool{
	"script": true, "style": true, "noscript": true,
	"iframe": true, "frame": true, "frameset": true,
	"object": true, "embed": true, "applet": true,
	"form": true, "input": true, "button": true,
	"textarea": true, "select": true, "canvas": true,
	"svg": true, "template": true, "head": true,
	"meta": true, "link": true,
}

func inspectHTML(path string) (Result, error) {
	raw, fileSize, truncated, err := readBounded(path, maxDocBytes)
	if err != nil {
		return Result{}, err
	}
	doc, err := xhtml.Parse(bytes.NewReader(decodeHTML(raw)))
	if err != nil {
		return Result{}, err
	}

	w := &htmlWalker{
		docDir: filepath.Dir(path),
		slugs:  make(map[string]int),
		limit:  maxBlocks,
	}
	w.walk(doc, 0)

	var warnings []Warning
	if truncated {
		warnings = append(warnings, Warning{Code: "input_truncated", Message: "HTML truncated for preview."})
	}
	if w.omittedActive > 0 {
		warnings = append(warnings, Warning{
			Code:    "unsafe_content_omitted",
			Count:   w.omittedActive,
			Message: fmt.Sprintf("Omitted %d active or embedded element(s).", w.omittedActive),
		})
	}
	if w.remoteImages > 0 {
		warnings = append(warnings, Warning{
			Code:    "remote_image_blocked",
			Count:   w.remoteImages,
			Message: fmt.Sprintf("Blocked %d remote image(s) to avoid network requests.", w.remoteImages),
		})
	}
	if w.escapedImages > 0 {
		warnings = append(warnings, Warning{
			Code:    "asset_escape_blocked",
			Count:   w.escapedImages,
			Message: fmt.Sprintf("Skipped %d image path(s) outside the document folder.", w.escapedImages),
		})
	}
	if w.capped {
		warnings = append(warnings, Warning{Code: "blocks_capped", Message: "Block limit reached."})
	}

	return Result{
		Kind:         "document",
		Title:        w.pageTitle,
		Size:         fileSize,
		Truncated:    truncated || w.capped,
		SourceToggle: true,
		Warnings:     warnings,
		Outline:      w.outline,
		Blocks:       w.blocks,
	}, nil
}

type htmlWalker struct {
	docDir        string
	slugs         map[string]int
	blocks        []Block
	outline       []OutlineItem
	pageTitle     string
	omittedActive int
	remoteImages  int
	escapedImages int
	limit         int
	capped        bool
}

func (w *htmlWalker) addBlock(b Block) bool {
	if len(w.blocks) >= w.limit {
		w.capped = true
		return false
	}
	b.Runs = tidyRuns(b.Runs)
	w.blocks = append(w.blocks, b)
	return true
}

func (w *htmlWalker) addBlocks(bs []Block) {
	for _, b := range bs {
		w.addBlock(b)
	}
}

// headingID prefers the author's id: it is what the #links of the page name.
func (w *htmlWalker) headingID(n *xhtml.Node, title string) string {
	if id := strings.TrimSpace(htmlAttr(n, "id")); id != "" {
		return claimSlug(w.slugs, id)
	}
	return uniqueSlug(w.slugs, title)
}

func (w *htmlWalker) walk(n *xhtml.Node, depth int) {
	if n == nil || depth > 64 || w.capped {
		return
	}
	if n.Type == xhtml.ElementNode {
		tag := strings.ToLower(n.Data)
		if htmlOmittedTags[tag] {
			if tag == "head" {
				for c := n.FirstChild; c != nil; c = c.NextSibling {
					if c.Type == xhtml.ElementNode && strings.EqualFold(c.Data, "title") {
						w.pageTitle = strings.TrimSpace(collapseWS(htmlExtractText(c)))
					}
				}
			} else if tag != "meta" && tag != "link" {
				w.omittedActive++
			}
			return
		}
		switch tag {
		case "h1", "h2", "h3", "h4", "h5", "h6":
			lvl := int(tag[1] - '0')
			var imgs []Block
			runs := tidyRuns(w.collectInline(n, htmlInline{}, depth+1, &imgs))
			title := strings.TrimSpace(runsPlainText(runs))
			if title != "" {
				id := w.headingID(n, title)
				idx := len(w.blocks)
				if w.addBlock(Block{Type: "heading", ID: id, Level: lvl, Runs: runs}) {
					w.outline = append(w.outline, OutlineItem{ID: id, Title: title, Level: lvl, Target: idx})
				}
			}
			w.addBlocks(imgs)
			return
		case "p":
			var imgs []Block
			runs := tidyRuns(w.collectInline(n, htmlInline{}, depth+1, &imgs))
			if strings.TrimSpace(runsPlainText(runs)) != "" {
				w.addBlock(Block{Type: "paragraph", Runs: runs})
			}
			w.addBlocks(imgs)
			return
		case "pre":
			code := strings.TrimRight(htmlPreText(n), "\n")
			if code != "" {
				w.addBlock(Block{Type: "code", Language: htmlCodeLang(n), Text: code})
			}
			return
		case "blockquote":
			var imgs []Block
			runs := tidyRuns(w.collectInline(n, htmlInline{}, depth+1, &imgs))
			if strings.TrimSpace(runsPlainText(runs)) != "" {
				w.addBlock(Block{Type: "blockquote", Runs: runs})
			}
			w.addBlocks(imgs)
			return
		case "ul", "ol":
			var imgs []Block
			items := w.collectList(n, 0, depth+1, &imgs)
			if len(items) > 0 {
				w.addBlock(Block{Type: "list", Ordered: tag == "ol", Items: items})
			}
			w.addBlocks(imgs)
			return
		case "table":
			w.emitTable(n, depth+1)
			return
		case "hr":
			w.addBlock(Block{Type: "thematic_break"})
			return
		case "img":
			w.emitStandaloneImg(n)
			return
		}
	}
	if n.Type != xhtml.ElementNode {
		for c := n.FirstChild; c != nil; c = c.NextSibling {
			w.walk(c, depth+1)
		}
		return
	}
	w.walkMixed(n, depth)
}

var htmlInlineTags = map[string]bool{
	"a": true, "span": true, "b": true, "strong": true, "i": true, "em": true,
	"u": true, "ins": true, "del": true, "s": true, "code": true, "kbd": true,
	"samp": true, "br": true, "small": true, "sub": true, "sup": true,
	"mark": true, "abbr": true, "cite": true, "q": true, "label": true,
	"font": true, "big": true, "tt": true, "var": true, "time": true, "img": true,
}

// htmlBreakTags start and end a line when they are flattened into a list item
// or a quote.
var htmlBreakTags = map[string]bool{
	"p": true, "div": true, "pre": true, "blockquote": true, "ul": true, "ol": true,
	"li": true, "dl": true, "dt": true, "dd": true, "table": true, "tr": true,
	"h1": true, "h2": true, "h3": true, "h4": true, "h5": true, "h6": true,
	"section": true, "article": true, "header": true, "footer": true, "figure": true,
	"figcaption": true, "details": true, "summary": true,
}

// lineBreakMark is a line break tidyRuns drops at the edges of a block and
// folds with its neighbours. The HTML parser never returns a NUL in text.
const lineBreakMark = "\x00"

func isInlineNode(c *xhtml.Node) bool {
	switch c.Type {
	case xhtml.TextNode:
		return true
	case xhtml.ElementNode:
		return htmlInlineTags[strings.ToLower(c.Data)]
	}
	return false
}

func (w *htmlWalker) walkMixed(n *xhtml.Node, depth int) {
	c := n.FirstChild
	for c != nil {
		if !isInlineNode(c) {
			w.walk(c, depth+1)
			c = c.NextSibling
			continue
		}
		var imgs []Block
		var runs []Run
		for ; c != nil && isInlineNode(c); c = c.NextSibling {
			runs = append(runs, w.collectNode(c, htmlInline{}, depth+1, &imgs)...)
		}
		runs = tidyRuns(runs)
		if strings.TrimSpace(runsPlainText(runs)) != "" {
			w.addBlock(Block{Type: "paragraph", Runs: runs})
		}
		w.addBlocks(imgs)
	}
}

type htmlInline struct {
	bold, italic, underline, strike, code bool
	href                                  string
}

func (w *htmlWalker) collectInline(n *xhtml.Node, st htmlInline, depth int, imgs *[]Block) []Run {
	var runs []Run
	if n == nil || depth > 64 {
		return runs
	}
	for c := n.FirstChild; c != nil; c = c.NextSibling {
		runs = append(runs, w.collectNode(c, st, depth, imgs)...)
	}
	return runs
}

func (w *htmlWalker) collectNode(c *xhtml.Node, st htmlInline, depth int, imgs *[]Block) []Run {
	var runs []Run
	switch c.Type {
	case xhtml.TextNode:
		if v := collapseWS(c.Data); v != "" {
			runs = append(runs, Run{Text: v, Bold: st.bold, Italic: st.italic, Underline: st.underline, Strike: st.strike, Code: st.code, Href: st.href})
		}
	case xhtml.ElementNode:
		tag := strings.ToLower(c.Data)
		if htmlOmittedTags[tag] {
			w.omittedActive++
			return runs
		}
		next := st
		switch tag {
		case "strong", "b":
			next.bold = true
		case "em", "i":
			next.italic = true
		case "u", "ins":
			next.underline = true
		case "del", "s":
			next.strike = true
		case "code", "kbd", "samp":
			next.code = true
		case "a":
			next.href = sanitizeHref(htmlAttr(c, "href"))
		case "br":
			runs = append(runs, Run{Text: "\n"})
			return runs
		case "img":
			src := htmlAttr(c, "src")
			alt := strings.TrimSpace(htmlAttr(c, "alt"))
			resolved, dec := resolveLocalAsset(w.docDir, src)
			if dec == assetAllowed && imgs != nil {
				*imgs = append(*imgs, Block{Type: "image", Src: resolved, Alt: alt})
			} else {
				w.countBlocked(dec)
				if alt != "" {
					runs = append(runs, Run{Text: "[" + alt + "]", Italic: true})
				}
			}
			return runs
		}
		if tag == "pre" {
			if code := strings.TrimRight(strings.TrimPrefix(htmlPreText(c), "\n"), "\n"); code != "" {
				runs = append(runs, Run{Text: lineBreakMark}, Run{Text: code, Code: true}, Run{Text: lineBreakMark})
			}
			return runs
		}
		inner := w.collectInline(c, next, depth+1, imgs)
		switch {
		case htmlBreakTags[tag]:
			runs = append(runs, Run{Text: lineBreakMark})
			runs = append(runs, inner...)
			runs = append(runs, Run{Text: lineBreakMark})
		case tag == "td" || tag == "th":
			runs = append(append(runs, inner...), Run{Text: " "})
		default:
			runs = append(runs, inner...)
		}
	}
	return runs
}

func (w *htmlWalker) countBlocked(dec assetDecision) {
	switch dec {
	case assetBlockedRemote:
		w.remoteImages++
	case assetBlockedEscape:
		w.escapedImages++
	}
}

func (w *htmlWalker) emitStandaloneImg(n *xhtml.Node) {
	src := htmlAttr(n, "src")
	alt := strings.TrimSpace(htmlAttr(n, "alt"))
	resolved, dec := resolveLocalAsset(w.docDir, src)
	if dec == assetAllowed {
		w.addBlock(Block{Type: "image", Src: resolved, Alt: alt})
		return
	}
	w.countBlocked(dec)
	if alt != "" {
		w.addBlock(Block{Type: "paragraph", Runs: []Run{{Text: "[" + alt + "]", Italic: true}}})
	}
}

func (w *htmlWalker) collectList(listNode *xhtml.Node, listDepth, domDepth int, imgs *[]Block) []ListItem {
	if domDepth > 64 {
		return nil
	}
	if listDepth > 8 {
		listDepth = 8
	}
	ordered := strings.EqualFold(listNode.Data, "ol")
	number := 1
	if n, err := strconv.Atoi(strings.TrimSpace(htmlAttr(listNode, "start"))); ordered && err == nil {
		number = n
	}
	var items []ListItem
	addItem := func(runs []Run) {
		item := ListItem{Depth: listDepth, Runs: tidyRuns(runs), Ordered: ordered}
		if ordered {
			item.Number = number
			number++
		}
		items = append(items, item)
	}
	for c := listNode.FirstChild; c != nil; c = c.NextSibling {
		if c.Type != xhtml.ElementNode || !strings.EqualFold(c.Data, "li") {
			continue
		}
		var runs []Run
		numbered := false
		for gc := c.FirstChild; gc != nil; gc = gc.NextSibling {
			if gc.Type == xhtml.ElementNode && (strings.EqualFold(gc.Data, "ul") || strings.EqualFold(gc.Data, "ol")) {
				runs = tidyRuns(runs)
				if strings.TrimSpace(runsPlainText(runs)) != "" {
					addItem(runs)
					numbered = true
					runs = nil
				}
				items = append(items, w.collectList(gc, listDepth+1, domDepth+1, imgs)...)
				continue
			}
			runs = append(runs, w.collectNode(gc, htmlInline{}, domDepth+1, imgs)...)
		}
		runs = tidyRuns(runs)
		if strings.TrimSpace(runsPlainText(runs)) != "" {
			if numbered {
				// Text after a nested list continues the same <li>.
				items = append(items, ListItem{Depth: listDepth, Runs: tidyRuns(runs)})
			} else {
				addItem(runs)
			}
		}
	}
	return items
}

func (w *htmlWalker) emitTable(tbl *xhtml.Node, depth int) {
	var headers []string
	var rows [][]string
	var visit func(*xhtml.Node, int)
	visit = func(n *xhtml.Node, d int) {
		if n == nil || d > 64 {
			return
		}
		if n.Type == xhtml.ElementNode && strings.EqualFold(n.Data, "tr") {
			var cells []string
			allTH := true
			for cell := n.FirstChild; cell != nil; cell = cell.NextSibling {
				if cell.Type != xhtml.ElementNode {
					continue
				}
				ct := strings.ToLower(cell.Data)
				if ct != "td" && ct != "th" {
					continue
				}
				if ct != "th" {
					allTH = false
				}
				if len(cells) < maxTableCols {
					cells = append(cells, strings.TrimSpace(collapseWS(htmlExtractText(cell))))
				}
			}
			if len(cells) > 0 {
				if len(headers) == 0 && allTH {
					headers = cells
				} else {
					rows = append(rows, cells)
				}
			}
			return
		}
		for c := n.FirstChild; c != nil; c = c.NextSibling {
			visit(c, d+1)
		}
	}
	visit(tbl, depth)
	if len(headers) > 0 || len(rows) > 0 {
		w.addBlock(Block{Type: "table", Headers: headers, Rows: rows})
	}
}

func htmlAttr(n *xhtml.Node, key string) string {
	for _, a := range n.Attr {
		if strings.EqualFold(a.Key, key) {
			return a.Val
		}
	}
	return ""
}

func htmlCodeLang(pre *xhtml.Node) string {
	for _, cls := range strings.Fields(htmlAttr(pre, "class")) {
		if strings.HasPrefix(cls, "language-") {
			return strings.TrimPrefix(cls, "language-")
		}
	}
	for c := pre.FirstChild; c != nil; c = c.NextSibling {
		if c.Type == xhtml.ElementNode && strings.EqualFold(c.Data, "code") {
			for _, cls := range strings.Fields(htmlAttr(c, "class")) {
				if strings.HasPrefix(cls, "language-") {
					return strings.TrimPrefix(cls, "language-")
				}
			}
		}
	}
	return ""
}

func htmlPreText(n *xhtml.Node) string {
	var sb strings.Builder
	var walk func(*xhtml.Node)
	walk = func(cur *xhtml.Node) {
		if cur.Type == xhtml.TextNode {
			sb.WriteString(cur.Data)
		}
		for c := cur.FirstChild; c != nil; c = c.NextSibling {
			walk(c)
		}
	}
	walk(n)
	return sb.String()
}

func htmlExtractText(n *xhtml.Node) string {
	var sb strings.Builder
	var walk func(*xhtml.Node)
	walk = func(cur *xhtml.Node) {
		if cur.Type == xhtml.ElementNode && htmlOmittedTags[strings.ToLower(cur.Data)] {
			return
		}
		if cur.Type == xhtml.TextNode {
			sb.WriteString(cur.Data)
		}
		for c := cur.FirstChild; c != nil; c = c.NextSibling {
			walk(c)
		}
	}
	walk(n)
	return sb.String()
}

func isHTMLSpace(r rune) bool {
	return r == ' ' || r == '\t' || r == '\n' || r == '\r' || r == '\f'
}

// collapseWS folds HTML white space, which excludes the non-breaking space.
func collapseWS(s string) string {
	if s == "" {
		return ""
	}
	fields := strings.FieldsFunc(s, isHTMLSpace)
	if len(fields) == 0 {
		return " "
	}
	out := strings.Join(fields, " ")
	if isHTMLSpace(rune(s[0])) {
		out = " " + out
	}
	if isHTMLSpace(rune(s[len(s)-1])) {
		out += " "
	}
	return out
}

func tidyRuns(runs []Run) []Run {
	out := runs[:0]
	atBreak := true
	for _, r := range runs {
		if r.Text == lineBreakMark {
			if len(out) == 0 || strings.HasSuffix(out[len(out)-1].Text, "\n") {
				continue
			}
			r = Run{Text: "\n"}
		}
		// Code keeps its indentation.
		if atBreak && !r.Code {
			r.Text = strings.TrimLeft(r.Text, " ")
		}
		if r.Text == "" {
			continue
		}
		atBreak = strings.HasSuffix(r.Text, " ") || strings.HasSuffix(r.Text, "\n")
		out = append(out, r)
	}
	for len(out) > 0 {
		last := &out[len(out)-1]
		last.Text = strings.TrimRight(last.Text, " \n")
		if last.Text != "" {
			break
		}
		out = out[:len(out)-1]
	}
	return out
}
