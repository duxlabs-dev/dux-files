package previewdoc

import (
	"bytes"
	"fmt"
	"path/filepath"
	"regexp"
	"strings"

	"github.com/yuin/goldmark"
	"github.com/yuin/goldmark/ast"
	"github.com/yuin/goldmark/extension"
	east "github.com/yuin/goldmark/extension/ast"
	"github.com/yuin/goldmark/text"
	"github.com/yuin/goldmark/util"
	xhtml "golang.org/x/net/html"
)

const maxMarkdownDepth = 64

var (
	mdRawImgRe  = regexp.MustCompile(`(?i)<img\b[^>]*>`)
	mdSrcAttrRe = regexp.MustCompile(`(?i)\bsrc\s*=\s*["']([^"']+)["']`)
	mdAltAttrRe = regexp.MustCompile(`(?i)\balt\s*=\s*["']([^"']*)["']`)
	mdYAMLKeyRe = regexp.MustCompile(`^["']?[\p{L}\p{N}_][^:]*:(\s|$)`)
	mdBrRe      = regexp.MustCompile(`(?i)^<br\s*/?>$`)

	mdEngine = goldmark.New(goldmark.WithExtensions(extension.Table, extension.Strikethrough, extension.TaskList, extension.Linkify))
)

func inspectMarkdown(path string) (Result, error) {
	raw, fileSize, truncated, err := readBounded(path, maxDocBytes)
	if err != nil {
		return Result{}, err
	}
	raw = stripFrontMatter(raw)
	p := &mdParser{
		src:    raw,
		docDir: filepath.Dir(path),
		slugs:  make(map[string]int),
	}
	p.walkBlocks(mdEngine.Parser().Parse(text.NewReader(raw)), 0)

	var warnings []Warning
	if truncated {
		warnings = append(warnings, Warning{Code: "input_truncated", Message: "Document truncated for preview."})
	}
	if p.remoteImgs > 0 {
		warnings = append(warnings, Warning{
			Code:    "remote_image_blocked",
			Count:   p.remoteImgs,
			Message: fmt.Sprintf("Blocked %d remote image(s) to avoid network requests.", p.remoteImgs),
		})
	}
	if p.escapedImgs > 0 {
		warnings = append(warnings, Warning{
			Code:    "asset_escape_blocked",
			Count:   p.escapedImgs,
			Message: fmt.Sprintf("Skipped %d image path(s) outside the document folder.", p.escapedImgs),
		})
	}
	if p.omittedActive > 0 {
		warnings = append(warnings, Warning{
			Code:    "unsafe_content_omitted",
			Count:   p.omittedActive,
			Message: fmt.Sprintf("Omitted %d active or embedded element(s).", p.omittedActive),
		})
	}
	if p.capped {
		warnings = append(warnings, Warning{Code: "blocks_capped", Message: "Block limit reached."})
	}

	return Result{
		Kind:         "document",
		Size:         fileSize,
		Truncated:    truncated || p.capped,
		SourceToggle: true,
		Warnings:     warnings,
		Outline:      p.outline,
		Blocks:       p.blocks,
	}, nil
}

// stripFrontMatter drops the YAML header of Obsidian, Hugo and Jekyll notes.
// A rule at the top of the file is kept: the header has to open with a key.
func stripFrontMatter(raw []byte) []byte {
	raw = bytes.TrimPrefix(raw, []byte("\uFEFF"))
	first, rest, ok := bytes.Cut(raw, []byte("\n"))
	if !ok || string(bytes.TrimRight(first, " \t\r")) != "---" {
		return raw
	}
	keySeen := false
	for len(rest) > 0 {
		var line []byte
		line, rest, _ = bytes.Cut(rest, []byte("\n"))
		line = bytes.TrimRight(line, " \t\r")
		if s := string(line); s == "---" || s == "..." {
			return rest
		}
		if keySeen || len(line) == 0 || line[0] == '#' {
			continue
		}
		if !mdYAMLKeyRe.Match(line) {
			return raw
		}
		keySeen = true
	}
	return raw
}

type mdParser struct {
	src           []byte
	docDir        string
	slugs         map[string]int
	blocks        []Block
	outline       []OutlineItem
	remoteImgs    int
	escapedImgs   int
	omittedActive int
	capped        bool
}

type mdStyle struct {
	bold, italic, strike bool
	href                 string
}

func (p *mdParser) addBlock(b Block) bool {
	if len(p.blocks) >= maxBlocks {
		p.capped = true
		return false
	}
	p.blocks = append(p.blocks, b)
	return true
}

func (p *mdParser) addBlocks(bs []Block) {
	for _, b := range bs {
		p.addBlock(b)
	}
}

func (p *mdParser) walkBlocks(parent ast.Node, depth int) {
	if depth > maxMarkdownDepth {
		return
	}
	for n := parent.FirstChild(); n != nil && !p.capped; n = n.NextSibling() {
		p.walkBlock(n, depth)
	}
}

func (p *mdParser) walkBlock(n ast.Node, depth int) {
	switch v := n.(type) {
	case *ast.Heading:
		runs, imgs := p.inlineRuns(v, depth)
		title := strings.TrimSpace(runsPlainText(runs))
		if title != "" {
			id := uniqueSlug(p.slugs, title)
			idx := len(p.blocks)
			if p.addBlock(Block{Type: "heading", ID: id, Level: v.Level, Runs: runs}) {
				p.outline = append(p.outline, OutlineItem{ID: id, Title: title, Level: v.Level, Target: idx})
			}
		}
		p.addBlocks(imgs)
	case *ast.Paragraph, *ast.TextBlock:
		runs, imgs := p.inlineRuns(v, depth)
		if strings.TrimSpace(runsPlainText(runs)) != "" {
			p.addBlock(Block{Type: "paragraph", Runs: runs})
		}
		p.addBlocks(imgs)
	case *ast.FencedCodeBlock:
		p.addBlock(Block{Type: "code", Language: strings.ToLower(string(v.Language(p.src))), Text: p.linesText(v)})
	case *ast.CodeBlock:
		p.addBlock(Block{Type: "code", Text: p.linesText(v)})
	case *ast.ThematicBreak:
		p.addBlock(Block{Type: "thematic_break"})
	case *ast.Blockquote:
		runs, imgs := p.quoteRuns(v, depth)
		if strings.TrimSpace(runsPlainText(runs)) != "" {
			p.addBlock(Block{Type: "blockquote", Runs: runs})
		}
		p.addBlocks(imgs)
	case *ast.List:
		var imgs []Block
		items := p.listItems(v, 0, depth, &imgs)
		if len(items) > 0 {
			p.addBlock(Block{Type: "list", Ordered: v.IsOrdered(), Items: items})
		}
		p.addBlocks(imgs)
	case *east.Table:
		p.addBlock(p.tableBlock(v, depth))
	case *ast.HTMLBlock:
		blocks, outline := p.htmlBlocks(v)
		for _, item := range outline {
			item.Target += len(p.blocks)
			p.outline = append(p.outline, item)
		}
		p.addBlocks(blocks)
	default:
		p.walkBlocks(n, depth+1)
	}
}

func (p *mdParser) htmlBlocks(v *ast.HTMLBlock) ([]Block, []OutlineItem) {
	raw := p.linesText(v)
	if v.HasClosure() {
		raw += "\n" + string(v.ClosureLine.Value(p.src))
	}
	doc, err := xhtml.Parse(strings.NewReader(raw))
	if err != nil {
		return nil, nil
	}
	w := &htmlWalker{docDir: p.docDir, slugs: p.slugs, limit: maxBlocks - len(p.blocks)}
	w.walk(doc, 0)
	p.remoteImgs += w.remoteImages
	p.escapedImgs += w.escapedImages
	p.omittedActive += w.omittedActive
	p.capped = p.capped || w.capped
	return w.blocks, w.outline
}

func (p *mdParser) linesText(n ast.Node) string {
	var sb strings.Builder
	lines := n.Lines()
	for i := 0; i < lines.Len(); i++ {
		seg := lines.At(i)
		sb.Write(seg.Value(p.src))
	}
	return strings.TrimRight(sb.String(), "\n")
}

func (p *mdParser) quoteRuns(q *ast.Blockquote, depth int) ([]Run, []Block) {
	var runs []Run
	var imgs []Block
	var walk func(ast.Node, int)
	walk = func(parent ast.Node, d int) {
		if d > maxMarkdownDepth {
			return
		}
		for c := parent.FirstChild(); c != nil; c = c.NextSibling() {
			switch v := c.(type) {
			case *ast.HTMLBlock:
				blocks, _ := p.htmlBlocks(v)
				imgs = append(imgs, blocks...)
			case *east.Table:
				imgs = append(imgs, p.tableBlock(v, d))
			case *ast.Paragraph, *ast.TextBlock, *ast.Heading:
				r, im := p.inlineRuns(c, d)
				if len(runs) > 0 && len(r) > 0 {
					runs = append(runs, Run{Text: "\n"})
				}
				runs = append(runs, r...)
				imgs = append(imgs, im...)
			case *ast.FencedCodeBlock, *ast.CodeBlock:
				if len(runs) > 0 {
					runs = append(runs, Run{Text: "\n"})
				}
				runs = append(runs, Run{Text: p.linesText(c), Code: true})
			default:
				walk(c, d+1)
			}
		}
	}
	walk(q, depth+1)
	return runs, imgs
}

func (p *mdParser) listItems(list *ast.List, level, depth int, imgs *[]Block) []ListItem {
	if depth > maxMarkdownDepth {
		return nil
	}
	level = min(level, 8)
	ordered := list.IsOrdered()
	number := list.Start
	if ordered && number <= 0 {
		number = 1
	}
	var items []ListItem
	for li := list.FirstChild(); li != nil; li = li.NextSibling() {
		var runs []Run
		var checked *bool
		var nested []ListItem
		for c := li.FirstChild(); c != nil; c = c.NextSibling() {
			switch v := c.(type) {
			case *ast.List:
				nested = append(nested, p.listItems(v, level+1, depth+1, imgs)...)
			case *ast.Paragraph, *ast.TextBlock, *ast.Heading:
				if box, ok := c.FirstChild().(*east.TaskCheckBox); ok && checked == nil {
					val := box.IsChecked
					checked = &val
				}
				r, im := p.inlineRuns(c, depth+1)
				if len(runs) > 0 && len(r) > 0 {
					runs = append(runs, Run{Text: "\n"})
				}
				runs = append(runs, r...)
				*imgs = append(*imgs, im...)
			case *ast.FencedCodeBlock, *ast.CodeBlock:
				if len(runs) > 0 {
					runs = append(runs, Run{Text: "\n"})
				}
				runs = append(runs, Run{Text: p.linesText(c), Code: true})
			case *ast.Blockquote:
				r, im := p.quoteRuns(v, depth+1)
				if len(runs) > 0 && len(r) > 0 {
					runs = append(runs, Run{Text: "\n"})
				}
				runs = append(runs, r...)
				*imgs = append(*imgs, im...)
			case *east.Table:
				*imgs = append(*imgs, p.tableBlock(v, depth+1))
			case *ast.HTMLBlock:
				blocks, _ := p.htmlBlocks(v)
				*imgs = append(*imgs, blocks...)
			}
		}
		if strings.TrimSpace(runsPlainText(runs)) != "" || checked != nil {
			item := ListItem{Checked: checked, Depth: level, Runs: runs, Ordered: ordered}
			if ordered {
				item.Number = number
				number++
			}
			items = append(items, item)
		}
		items = append(items, nested...)
	}
	return items
}

func (p *mdParser) tableBlock(t *east.Table, depth int) Block {
	var headers []string
	var rows [][]string
	for r := t.FirstChild(); r != nil; r = r.NextSibling() {
		var cells []string
		for c := r.FirstChild(); c != nil && len(cells) < maxTableCols; c = c.NextSibling() {
			runs, _ := p.inlineRuns(c, depth+1)
			cells = append(cells, strings.TrimSpace(runsPlainText(runs)))
		}
		if _, ok := r.(*east.TableHeader); ok {
			headers = cells
			continue
		}
		rows = append(rows, cells)
	}
	return Block{Type: "table", Headers: headers, Rows: rows}
}

func (p *mdParser) inlineRuns(n ast.Node, depth int) ([]Run, []Block) {
	var runs []Run
	var imgs []Block
	p.collectInline(n, mdStyle{}, depth, &runs, &imgs)
	return runs, imgs
}

func (p *mdParser) collectInline(parent ast.Node, st mdStyle, depth int, runs *[]Run, imgs *[]Block) {
	if depth > maxMarkdownDepth {
		return
	}
	for n := parent.FirstChild(); n != nil; n = n.NextSibling() {
		switch v := n.(type) {
		case *ast.Text:
			p.appendText(runs, st, mdUnescape(v.Value(p.src)))
			switch {
			case v.HardLineBreak():
				*runs = append(*runs, Run{Text: "\n"})
			case v.SoftLineBreak():
				p.appendText(runs, st, " ")
			}
		case *ast.String:
			p.appendText(runs, st, string(v.Value))
		case *ast.CodeSpan:
			var sb strings.Builder
			for c := v.FirstChild(); c != nil; c = c.NextSibling() {
				if t, ok := c.(*ast.Text); ok {
					sb.Write(t.Value(p.src))
				}
			}
			*runs = append(*runs, Run{Text: sb.String(), Code: true, Bold: st.bold, Italic: st.italic, Strike: st.strike, Href: st.href})
		case *ast.Emphasis:
			next := st
			switch {
			case v.Level >= 2:
				next.bold = true
			default:
				next.italic = true
			}
			p.collectInline(v, next, depth+1, runs, imgs)
		case *east.Strikethrough:
			next := st
			next.strike = true
			p.collectInline(v, next, depth+1, runs, imgs)
		case *ast.Link:
			next := st
			next.href = sanitizeHref(string(v.Destination))
			p.collectInline(v, next, depth+1, runs, imgs)
		case *ast.AutoLink:
			*runs = append(*runs, Run{Text: string(v.Label(p.src)), Href: sanitizeHref(string(v.URL(p.src)))})
		case *ast.Image:
			var alt []Run
			p.collectInline(v, mdStyle{}, depth+1, &alt, imgs)
			p.handleImage(string(v.Destination), runsPlainText(alt), st, runs, imgs)
		case *ast.RawHTML:
			var sb strings.Builder
			for i := 0; i < v.Segments.Len(); i++ {
				seg := v.Segments.At(i)
				sb.Write(seg.Value(p.src))
			}
			raw := strings.TrimSpace(sb.String())
			if mdBrRe.MatchString(raw) {
				*runs = append(*runs, Run{Text: "\n"})
				continue
			}
			p.rawHTMLImages(raw, runs, imgs)
		case *east.TaskCheckBox:
		default:
			p.collectInline(n, st, depth+1, runs, imgs)
		}
	}
}

func (p *mdParser) appendText(runs *[]Run, st mdStyle, s string) {
	if s == "" {
		return
	}
	if last := len(*runs) - 1; last >= 0 {
		r := &(*runs)[last]
		if !r.Code && r.Bold == st.bold && r.Italic == st.italic && r.Strike == st.strike && r.Href == st.href && r.Text != "\n" {
			r.Text += s
			return
		}
	}
	*runs = append(*runs, Run{Text: s, Bold: st.bold, Italic: st.italic, Strike: st.strike, Href: st.href})
}

func mdUnescape(b []byte) string {
	return string(util.ResolveEntityNames(util.ResolveNumericReferences(util.UnescapePunctuations(b))))
}

func (p *mdParser) rawHTMLImages(raw string, runs *[]Run, imgs *[]Block) {
	for _, tag := range mdRawImgRe.FindAllString(raw, -1) {
		src, alt := "", ""
		if m := mdSrcAttrRe.FindStringSubmatch(tag); len(m) > 1 {
			src = m[1]
		}
		if m := mdAltAttrRe.FindStringSubmatch(tag); len(m) > 1 {
			alt = m[1]
		}
		p.handleImage(src, alt, mdStyle{}, runs, imgs)
	}
}

func (p *mdParser) handleImage(dest, alt string, st mdStyle, runs *[]Run, imgs *[]Block) {
	resolved, dec := resolveLocalAsset(p.docDir, dest)
	switch dec {
	case assetAllowed:
		*imgs = append(*imgs, Block{Type: "image", Src: resolved, Alt: alt})
		return
	case assetBlockedRemote:
		p.remoteImgs++
	case assetBlockedEscape:
		p.escapedImgs++
	}
	label := strings.TrimSpace(alt)
	if label == "" {
		label = "image omitted"
	}
	*runs = append(*runs, Run{Text: "[" + label + "]", Italic: true, Href: st.href})
}
