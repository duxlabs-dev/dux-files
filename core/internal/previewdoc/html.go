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
	doc, err := xhtml.Parse(bytes.NewReader(raw))
	if err != nil {
		return Result{}, err
	}

	w := &htmlWalker{
		docDir: filepath.Dir(path),
		slugs:  make(map[string]int),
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
	capped        bool
}

func (w *htmlWalker) addBlock(b Block) bool {
	if len(w.blocks) >= maxBlocks {
		w.capped = true
		return false
	}
	b.Runs = tidyRuns(b.Runs)
	w.blocks = append(w.blocks, b)
	return true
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
			runs := w.collectInline(n, htmlInline{}, depth+1, nil)
			title := strings.TrimSpace(runsPlainText(runs))
			if title != "" {
				id := uniqueSlug(w.slugs, title)
				idx := len(w.blocks)
				if w.addBlock(Block{Type: "heading", ID: id, Level: lvl, Runs: runs}) {
					w.outline = append(w.outline, OutlineItem{ID: id, Title: title, Level: lvl, Target: idx})
				}
			}
			return
		case "p":
			var imgs []Block
			runs := w.collectInline(n, htmlInline{}, depth+1, &imgs)
			if strings.TrimSpace(runsPlainText(runs)) != "" {
				w.addBlock(Block{Type: "paragraph", Runs: runs})
			}
			for _, img := range imgs {
				w.addBlock(img)
			}
			return
		case "pre":
			code := strings.TrimRight(htmlPreText(n), "\n")
			if code != "" {
				w.addBlock(Block{Type: "code", Language: htmlCodeLang(n), Text: code})
			}
			return
		case "blockquote":
			runs := w.collectInline(n, htmlInline{}, depth+1, nil)
			if strings.TrimSpace(runsPlainText(runs)) != "" {
				w.addBlock(Block{Type: "blockquote", Runs: runs})
			}
			return
		case "ul", "ol":
			items := w.collectList(n, 0, depth+1)
			if len(items) > 0 {
				w.addBlock(Block{Type: "list", Ordered: tag == "ol", Items: items})
			}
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
		if strings.TrimSpace(runsPlainText(runs)) != "" {
			w.addBlock(Block{Type: "paragraph", Runs: runs})
		}
		for _, img := range imgs {
			w.addBlock(img)
		}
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
				if dec == assetBlockedRemote {
					w.remoteImages++
				}
				if alt != "" {
					runs = append(runs, Run{Text: "[" + alt + "]", Italic: true})
				}
			}
			return runs
		}
		runs = append(runs, w.collectInline(c, next, depth+1, imgs)...)
	}
	return runs
}

func (w *htmlWalker) emitStandaloneImg(n *xhtml.Node) {
	src := htmlAttr(n, "src")
	alt := strings.TrimSpace(htmlAttr(n, "alt"))
	resolved, dec := resolveLocalAsset(w.docDir, src)
	if dec == assetAllowed {
		w.addBlock(Block{Type: "image", Src: resolved, Alt: alt})
		return
	}
	if dec == assetBlockedRemote {
		w.remoteImages++
	}
	if alt != "" {
		w.addBlock(Block{Type: "paragraph", Runs: []Run{{Text: "[" + alt + "]", Italic: true}}})
	}
}

func (w *htmlWalker) collectList(listNode *xhtml.Node, listDepth, domDepth int) []ListItem {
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
				if strings.TrimSpace(runsPlainText(runs)) != "" {
					addItem(runs)
					numbered = true
					runs = nil
				}
				items = append(items, w.collectList(gc, listDepth+1, domDepth+1)...)
				continue
			}
			runs = append(runs, w.collectNode(gc, htmlInline{}, domDepth+1, nil)...)
		}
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

func collapseWS(s string) string {
	fields := strings.Fields(s)
	if len(fields) == 0 {
		if s == "" {
			return ""
		}
		return " "
	}
	out := strings.Join(fields, " ")
	if strings.HasPrefix(s, " ") || strings.HasPrefix(s, "\t") || strings.HasPrefix(s, "\n") {
		out = " " + out
	}
	if strings.HasSuffix(s, " ") || strings.HasSuffix(s, "\t") || strings.HasSuffix(s, "\n") {
		out = out + " "
	}
	return out
}

func tidyRuns(runs []Run) []Run {
	out := runs[:0]
	atBreak := true
	for _, r := range runs {
		if atBreak {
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
		last.Text = strings.TrimRight(last.Text, " ")
		if last.Text != "" {
			break
		}
		out = out[:len(out)-1]
	}
	return out
}
