package previewdoc

import (
	"fmt"
	"path/filepath"
	"regexp"
	"strings"
)

var (
	mdRawImgRe  = regexp.MustCompile(`(?i)<img\b[^>]*>`)
	mdSrcAttrRe = regexp.MustCompile(`(?i)\bsrc\s*=\s*["']([^"']+)["']`)
	mdAltAttrRe = regexp.MustCompile(`(?i)\balt\s*=\s*["']([^"']*)["']`)
	mdOrdListRe = regexp.MustCompile(`^\s*\d+[.)]\s+(.*)$`)
	mdBulListRe = regexp.MustCompile(`^(\s*)[-*+]\s+(.*)$`)
	mdTableSep  = regexp.MustCompile(`^\s*\|?(\s*:?-{3,}:?\s*\|)+\s*:?-{3,}:?\s*\|?\s*$`)
)

func inspectMarkdown(path string) (Result, error) {
	raw, fileSize, truncated, err := readBounded(path, maxDocBytes)
	if err != nil {
		return Result{}, err
	}
	src := strings.ReplaceAll(string(raw), "\r\n", "\n")
	lines := strings.Split(src, "\n")

	p := &mdParser{
		docDir: filepath.Dir(path),
		slugs:  make(map[string]int),
	}
	p.parse(lines)

	var warnings []Warning
	if truncated {
		warnings = append(warnings, Warning{Code: "input_truncated", Message: "Document truncated for preview."})
	}
	if p.remoteImgs > 0 {
		warnings = append(warnings, Warning{
			Code:    "remote_image_blocked",
			Message: fmt.Sprintf("Blocked %d remote image(s) to avoid network requests.", p.remoteImgs),
		})
	}
	if p.escapedImgs > 0 {
		warnings = append(warnings, Warning{
			Code:    "asset_escape_blocked",
			Message: fmt.Sprintf("Skipped %d image path(s) outside the document folder.", p.escapedImgs),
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

type mdParser struct {
	docDir      string
	slugs       map[string]int
	blocks      []Block
	outline     []OutlineItem
	remoteImgs  int
	escapedImgs int
	capped      bool
}

func (p *mdParser) addBlock(b Block) bool {
	if len(p.blocks) >= maxBlocks {
		p.capped = true
		return false
	}
	p.blocks = append(p.blocks, b)
	return true
}

func (p *mdParser) parse(lines []string) {
	n := len(lines)
	for i := 0; i < n && !p.capped; {
		line := lines[i]
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			i++
			continue
		}

		// Fenced code block (``` or ~~~)
		if strings.HasPrefix(trimmed, "```") || strings.HasPrefix(trimmed, "~~~") {
			fence := trimmed[:3]
			lang := strings.ToLower(strings.TrimSpace(strings.TrimPrefix(trimmed, fence)))
			var body []string
			i++
			for i < n && !strings.HasPrefix(strings.TrimSpace(lines[i]), fence) {
				body = append(body, lines[i])
				i++
			}
			if i < n {
				i++
			}
			p.addBlock(Block{Type: "code", Language: lang, Text: strings.Join(body, "\n")})
			continue
		}

		// Thematic break (---, ***, ___)
		if isThematicBreak(trimmed) {
			p.addBlock(Block{Type: "thematic_break"})
			i++
			continue
		}

		// ATX heading (# .. ######)
		if lvl, text, ok := parseATXHeading(trimmed); ok {
			runs, imgs := p.parseInline(text)
			title := strings.TrimSpace(runsPlainText(runs))
			id := uniqueSlug(p.slugs, title)
			idx := len(p.blocks)
			if p.addBlock(Block{Type: "heading", ID: id, Level: lvl, Runs: runs}) {
				p.outline = append(p.outline, OutlineItem{ID: id, Title: title, Level: lvl, Target: idx})
			}
			for _, img := range imgs {
				p.addBlock(img)
			}
			i++
			continue
		}

		// GFM Table (header row + separator row)
		if strings.Contains(line, "|") && i+1 < n && mdTableSep.MatchString(lines[i+1]) {
			headers := splitTableRow(line)
			i += 2
			var rows [][]string
			for i < n && strings.Contains(lines[i], "|") && strings.TrimSpace(lines[i]) != "" {
				rows = append(rows, splitTableRow(lines[i]))
				i++
			}
			p.addBlock(Block{Type: "table", Headers: headers, Rows: rows})
			continue
		}

		// Blockquote (> ...)
		if strings.HasPrefix(trimmed, ">") {
			var qLines []string
			for i < n && strings.HasPrefix(strings.TrimSpace(lines[i]), ">") {
				q := strings.TrimSpace(lines[i])
				q = strings.TrimPrefix(q, ">")
				qLines = append(qLines, strings.TrimSpace(q))
				i++
			}
			runs, _ := p.parseInline(strings.Join(qLines, "\n"))
			p.addBlock(Block{Type: "blockquote", Runs: runs})
			continue
		}

		// Lists (unordered / tasklist / ordered)
		if mdBulListRe.MatchString(line) || mdOrdListRe.MatchString(line) {
			ordered := mdOrdListRe.MatchString(line) && !mdBulListRe.MatchString(line)
			var items []ListItem
			for i < n {
				cur := lines[i]
				if m := mdBulListRe.FindStringSubmatch(cur); len(m) == 3 {
					depth := len(m[1]) / 2
					if depth > 8 {
						depth = 8
					}
					itemText := m[2]
					var checked *bool
					if strings.HasPrefix(itemText, "[x] ") || strings.HasPrefix(itemText, "[X] ") {
						v := true
						checked = &v
						itemText = itemText[4:]
					} else if strings.HasPrefix(itemText, "[ ] ") {
						v := false
						checked = &v
						itemText = itemText[4:]
					}
					runs, _ := p.parseInline(itemText)
					items = append(items, ListItem{Checked: checked, Depth: depth, Runs: runs})
					i++
					continue
				}
				if m := mdOrdListRe.FindStringSubmatch(cur); len(m) == 2 {
					runs, _ := p.parseInline(m[1])
					items = append(items, ListItem{Runs: runs})
					i++
					continue
				}
				break
			}
			if len(items) > 0 {
				p.addBlock(Block{Type: "list", Ordered: ordered, Items: items})
			}
			continue
		}

		// Paragraph (until blank line or block start)
		var para []string
		for i < n {
			cur := lines[i]
			ct := strings.TrimSpace(cur)
			if ct == "" || strings.HasPrefix(ct, "```") || strings.HasPrefix(ct, "~~~") ||
				strings.HasPrefix(ct, ">") || isThematicBreak(ct) ||
				mdBulListRe.MatchString(cur) || mdOrdListRe.MatchString(cur) {
				break
			}
			if _, _, ok := parseATXHeading(ct); ok {
				break
			}
			if strings.Contains(cur, "|") && i+1 < n && mdTableSep.MatchString(lines[i+1]) {
				break
			}
			para = append(para, ct)
			i++
		}
		if len(para) > 0 {
			runs, imgs := p.parseInline(strings.Join(para, " "))
			if strings.TrimSpace(runsPlainText(runs)) != "" {
				p.addBlock(Block{Type: "paragraph", Runs: runs})
			}
			for _, img := range imgs {
				p.addBlock(img)
			}
		}
	}
}

func (p *mdParser) parseInline(s string) ([]Run, []Block) {
	var (
		runs []Run
		imgs []Block
		buf  strings.Builder
	)
	flush := func() {
		if buf.Len() > 0 {
			runs = append(runs, Run{Text: buf.String()})
			buf.Reset()
		}
	}

	// Rewrite raw HTML <img> tags so remote URLs go through the same local-only check.
	s = mdRawImgRe.ReplaceAllStringFunc(s, func(tag string) string {
		src := ""
		alt := ""
		if m := mdSrcAttrRe.FindStringSubmatch(tag); len(m) > 1 {
			src = m[1]
		}
		if m := mdAltAttrRe.FindStringSubmatch(tag); len(m) > 1 {
			alt = m[1]
		}
		return "![" + alt + "](" + src + ")"
	})

	n := len(s)
	for i := 0; i < n; {
		// Escaped char
		if s[i] == '\\' && i+1 < n {
			buf.WriteByte(s[i+1])
			i += 2
			continue
		}
		// Inline code `...`
		if s[i] == '`' {
			if end := strings.IndexByte(s[i+1:], '`'); end >= 0 {
				flush()
				runs = append(runs, Run{Text: s[i+1 : i+1+end], Code: true})
				i += end + 2
				continue
			}
		}
		// Image ![alt](dest)
		if s[i] == '!' && i+1 < n && s[i+1] == '[' {
			if closeBr := strings.IndexByte(s[i+2:], ']'); closeBr >= 0 {
				after := i + 2 + closeBr + 1
				if after < n && s[after] == '(' {
					if closePar := strings.IndexByte(s[after+1:], ')'); closePar >= 0 {
						alt := s[i+2 : i+2+closeBr]
						dest := strings.TrimSpace(s[after+1 : after+1+closePar])
						if sp := strings.IndexByte(dest, ' '); sp >= 0 {
							dest = dest[:sp]
						}
						flush()
						p.handleImage(dest, alt, &runs, &imgs)
						i = after + 1 + closePar + 1
						continue
					}
				}
			}
		}
		// Link [text](dest)
		if s[i] == '[' {
			if closeBr := strings.IndexByte(s[i+1:], ']'); closeBr >= 0 {
				after := i + 1 + closeBr + 1
				if after < n && s[after] == '(' {
					if closePar := strings.IndexByte(s[after+1:], ')'); closePar >= 0 {
						label := s[i+1 : i+1+closeBr]
						dest := strings.TrimSpace(s[after+1 : after+1+closePar])
						flush()
						runs = append(runs, Run{Text: label, Href: sanitizeHref(dest)})
						i = after + 1 + closePar + 1
						continue
					}
				}
			}
		}
		// Bold **...** or __...__
		if i+1 < n && ((s[i] == '*' && s[i+1] == '*') || (s[i] == '_' && s[i+1] == '_')) {
			delim := s[i : i+2]
			if end := strings.Index(s[i+2:], delim); end > 0 {
				flush()
				runs = append(runs, Run{Text: s[i+2 : i+2+end], Bold: true})
				i += end + 4
				continue
			}
		}
		// Strikethrough ~~...~~
		if i+1 < n && s[i] == '~' && s[i+1] == '~' {
			if end := strings.Index(s[i+2:], "~~"); end > 0 {
				flush()
				runs = append(runs, Run{Text: s[i+2 : i+2+end], Strike: true})
				i += end + 4
				continue
			}
		}
		// Italic *...* or _..._
		if s[i] == '*' || s[i] == '_' {
			delim := s[i]
			if end := strings.IndexByte(s[i+1:], delim); end > 0 {
				flush()
				runs = append(runs, Run{Text: s[i+1 : i+1+end], Italic: true})
				i += end + 2
				continue
			}
		}
		buf.WriteByte(s[i])
		i++
	}
	flush()
	return runs, imgs
}

func (p *mdParser) handleImage(dest, alt string, runs *[]Run, imgs *[]Block) {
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
	*runs = append(*runs, Run{Text: "[" + label + "]", Italic: true})
}

func parseATXHeading(trimmed string) (int, string, bool) {
	lvl := 0
	for lvl < len(trimmed) && lvl < 6 && trimmed[lvl] == '#' {
		lvl++
	}
	if lvl == 0 || lvl >= len(trimmed) || trimmed[lvl] != ' ' {
		return 0, "", false
	}
	text := strings.TrimSpace(strings.TrimRight(trimmed[lvl+1:], "# "))
	return lvl, text, text != ""
}

func isThematicBreak(s string) bool {
	if len(s) < 3 {
		return false
	}
	ch := s[0]
	if ch != '-' && ch != '*' && ch != '_' {
		return false
	}
	count := 0
	for i := 0; i < len(s); i++ {
		if s[i] == ch {
			count++
		} else if s[i] != ' ' && s[i] != '\t' {
			return false
		}
	}
	return count >= 3
}

func splitTableRow(line string) []string {
	s := strings.TrimSpace(line)
	s = strings.TrimPrefix(s, "|")
	s = strings.TrimSuffix(s, "|")
	parts := strings.Split(s, "|")
	out := make([]string, 0, len(parts))
	for _, part := range parts {
		if len(out) >= maxTableCols {
			break
		}
		out = append(out, strings.TrimSpace(part))
	}
	return out
}
