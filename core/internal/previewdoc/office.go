package previewdoc

import (
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"strconv"
	"strings"
	"unicode/utf16"
	"unicode/utf8"

	"golang.org/x/text/encoding"
	"golang.org/x/text/encoding/charmap"
)

type relEntry struct {
	ID, Type, Target, TargetMode string
}

func parseRels(sz *safeZip, relsPath string) map[string]relEntry {
	out := make(map[string]relEntry)
	data, err := sz.ReadXML(relsPath)
	if err != nil {
		return out
	}
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return out
	}
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if !ok || se.Name.Local != "Relationship" {
			continue
		}
		e := relEntry{
			ID:         xmlAttr(se, "Id"),
			Type:       xmlAttr(se, "Type"),
			Target:     xmlAttr(se, "Target"),
			TargetMode: xmlAttr(se, "TargetMode"),
		}
		if e.ID != "" {
			out[e.ID] = e
		}
	}
	return out
}

func xmlAttr(se xml.StartElement, local string) string {
	for _, a := range se.Attr {
		if a.Name.Local == local {
			return a.Value
		}
	}
	return ""
}

func xmlRelID(se xml.StartElement) string {
	var fallback string
	for _, a := range se.Attr {
		if a.Name.Local != "id" {
			continue
		}
		if strings.Contains(a.Name.Space, "relationships") {
			return a.Value
		}
		if fallback == "" {
			fallback = a.Value
		}
	}
	return fallback
}

func xmlAttrBoolDefaultTrue(se xml.StartElement, local string) bool {
	for _, a := range se.Attr {
		if a.Name.Local == local {
			v := strings.ToLower(strings.TrimSpace(a.Value))
			return v != "0" && v != "false" && v != "none"
		}
	}
	return true
}

func truncationWarnings(inputTruncated, blocksCapped bool) []Warning {
	var warnings []Warning
	if inputTruncated {
		warnings = append(warnings, Warning{Code: "input_truncated", Message: "Document truncated for preview."})
	}
	if blocksCapped {
		warnings = append(warnings, Warning{Code: "blocks_capped", Message: "Block limit reached."})
	}
	return warnings
}

func skipElement(dec *xml.Decoder) error {
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			if err == io.EOF {
				return nil
			}
			return err
		}
		switch tok.(type) {
		case xml.StartElement:
			depth++
		case xml.EndElement:
			depth--
		}
	}
	return nil
}

// --- DOCX ---

type docxStyle struct {
	name         string
	headingLevel int
	isQuote      bool
	numID        string
	numLevel     int
}

func inspectDOCX(ctx context.Context, path string) (Result, error) {
	sz, err := openSafeZip(path, maxZipUncomp)
	if err != nil {
		return Result{}, err
	}
	defer sz.Close()
	docXML, err := sz.ReadXML("word/document.xml")
	if err != nil {
		return Result{}, fmt.Errorf("missing word/document.xml: %w", err)
	}
	styles := parseDocxStyles(sz)
	rels := parseRels(sz, "word/_rels/document.xml.rels")

	p := &docxParser{sz: sz, docPath: path, styles: styles, rels: rels, numbering: parseDocxNumbering(sz), slugs: map[string]int{}, pageNum: 1}
	if err := p.parse(ctx, docXML); err != nil {
		return Result{}, err
	}
	p.flushList()

	return Result{
		Kind:      "document",
		Size:      sz.fileSize,
		Truncated: p.capped,
		Warnings:  truncationWarnings(false, p.capped),
		Outline:   p.outline,
		Blocks:    p.blocks,
	}, nil
}

func parseDocxStyles(sz *safeZip) map[string]docxStyle {
	out := map[string]docxStyle{}
	data, err := sz.ReadXML("word/styles.xml")
	if err != nil {
		return out
	}
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return out
	}
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if !ok || se.Name.Local != "style" {
			continue
		}
		id := xmlAttr(se, "styleId")
		st := docxStyle{}
		depth := 1
		for depth > 0 {
			t, err := dec.Token()
			if err != nil {
				break
			}
			switch v := t.(type) {
			case xml.StartElement:
				depth++
				switch v.Name.Local {
				case "name":
					st.name = xmlAttr(v, "val")
				case "outlineLvl":
					if n, err := strconv.Atoi(xmlAttr(v, "val")); err == nil && n >= 0 && n <= 5 {
						st.headingLevel = n + 1
					}
				case "numId":
					st.numID = xmlAttr(v, "val")
				case "ilvl":
					if n, err := strconv.Atoi(xmlAttr(v, "val")); err == nil && n >= 0 {
						st.numLevel = n
					}
				}
			case xml.EndElement:
				depth--
			}
		}
		if st.headingLevel == 0 {
			st.headingLevel = inferHeadingLevel(id, st.name)
		}
		low := strings.ToLower(id + " " + st.name)
		if strings.Contains(low, "quote") || strings.Contains(low, "cita") {
			st.isQuote = true
		}
		if id != "" {
			out[id] = st
		}
	}
	return out
}

func inferHeadingLevel(id, name string) int {
	for _, s := range []string{name, id} {
		l := strings.ToLower(strings.TrimSpace(s))
		switch l {
		case "title", "título", "titulo":
			return 1
		case "subtitle", "subtítulo", "subtitulo":
			return 2
		}
		for _, pref := range []string{"heading ", "heading", "título ", "titulo ", "ttulo"} {
			if strings.HasPrefix(l, pref) {
				if n, err := strconv.Atoi(strings.TrimSpace(strings.TrimPrefix(l, pref))); err == nil && n >= 1 && n <= 6 {
					return n
				}
			}
		}
	}
	return 0
}

type docxParser struct {
	sz            *safeZip
	docPath       string
	styles        map[string]docxStyle
	rels          map[string]relEntry
	numbering     *docxNumbering
	slugs         map[string]int
	blocks        []Block
	outline       []OutlineItem
	pendingList   []ListItem
	capped        bool
	pageNum       int
	extractedImgs int
}

func (p *docxParser) addBlock(b Block) bool {
	if len(p.blocks) >= maxBlocks {
		p.capped = true
		return false
	}
	p.blocks = append(p.blocks, b)
	return true
}

func (p *docxParser) flushList() {
	if len(p.pendingList) == 0 {
		return
	}
	items := p.pendingList
	p.pendingList = nil
	p.addBlock(Block{Type: "list", Ordered: items[0].Ordered, Items: items})
}

func (p *docxParser) parse(ctx context.Context, data []byte) error {
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return err
	}
	inBody := false
	for !p.capped {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		tok, err := dec.Token()
		if err != nil {
			if err == io.EOF {
				return nil
			}
			return err
		}
		switch se := tok.(type) {
		case xml.StartElement:
			switch se.Name.Local {
			case "body":
				inBody = true
			case "p":
				if inBody {
					p.parseParagraph(dec)
				}
			case "tbl":
				if inBody {
					p.flushList()
					p.parseTable(dec)
				}
			}
		case xml.EndElement:
			if se.Name.Local == "body" {
				inBody = false
			}
		}
	}
	return nil
}

func (p *docxParser) parseParagraph(dec *xml.Decoder) {
	var (
		styleID            string
		numID              string
		listDepth          = -1
		pbBefore, pbInside bool
		runs               []Run
		imgs               []Block
		hrefStack          []string
	)
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "pStyle":
				styleID = xmlAttr(v, "val")
			case "numId":
				numID = xmlAttr(v, "val")
			case "ilvl":
				if n, err := strconv.Atoi(xmlAttr(v, "val")); err == nil && n >= 0 {
					listDepth = n
				}
			case "pageBreakBefore":
				if xmlAttrBoolDefaultTrue(v, "val") {
					pbBefore = true
				}
			case "hyperlink":
				href := ""
				if rel, ok := p.rels[xmlRelID(v)]; ok {
					href = sanitizeHref(rel.Target)
				}
				hrefStack = append(hrefStack, href)
			case "r":
				curHref := ""
				if len(hrefStack) > 0 {
					curHref = hrefStack[len(hrefStack)-1]
				}
				run, pb, boxed, img := p.parseRun(dec, curHref)
				depth--
				if pb {
					pbInside = true
				}
				if run.Text != "" {
					if boxed {
						if len(runs) > 0 && !strings.HasSuffix(runs[len(runs)-1].Text, "\n") {
							runs = append(runs, Run{Text: "\n"})
						}
						run.Text += "\n"
					}
					runs = append(runs, run)
				}
				if img != nil {
					imgs = append(imgs, *img)
				}
			}
		case xml.EndElement:
			if v.Name.Local == "hyperlink" && len(hrefStack) > 0 {
				hrefStack = hrefStack[:len(hrefStack)-1]
			}
			depth--
		}
	}
	if pbBefore {
		p.flushList()
		p.pageNum++
		p.addBlock(Block{Type: "page_break", Page: p.pageNum})
	}
	if n := len(runs) - 1; n >= 0 {
		runs[n].Text = strings.TrimRight(runs[n].Text, "\n")
	}
	txt := strings.TrimSpace(runsPlainText(runs))
	st := p.styles[styleID]
	if numID == "" {
		numID = st.numID
	}
	if listDepth < 0 {
		listDepth = st.numLevel
	}
	// numId 0 takes a paragraph out of the list its style puts it in.
	isList := numID != "" && numID != "0"
	lvl := st.headingLevel
	if lvl == 0 && styleID != "" {
		lvl = inferHeadingLevel(styleID, "")
	}
	switch {
	case lvl > 0 && txt != "":
		p.flushList()
		id := uniqueSlug(p.slugs, txt)
		idx := len(p.blocks)
		if p.addBlock(Block{Type: "heading", ID: id, Level: lvl, Runs: runs}) {
			p.outline = append(p.outline, OutlineItem{ID: id, Title: txt, Level: lvl, Target: idx})
		}
	case isList:
		listDepth = min(listDepth, 8)
		// Word numbers empty paragraphs too.
		number, ordered := p.numbering.next(numID, listDepth)
		if txt != "" {
			p.pendingList = append(p.pendingList, ListItem{Depth: listDepth, Runs: runs, Ordered: ordered, Number: number})
		}
	case st.isQuote && txt != "":
		p.flushList()
		p.addBlock(Block{Type: "blockquote", Runs: runs})
	case txt != "":
		p.flushList()
		p.addBlock(Block{Type: "paragraph", Runs: runs})
	}
	for _, img := range imgs {
		p.flushList()
		p.addBlock(img)
	}
	if pbInside {
		p.flushList()
		p.pageNum++
		p.addBlock(Block{Type: "page_break", Page: p.pageNum})
	}
}

func (p *docxParser) parseRun(dec *xml.Decoder, href string) (run Run, pageBreak, boxed bool, image *Block) {
	var bold, italic, underline, strike, pb, inT bool
	var sb strings.Builder
	var img *Block
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			// Only w:r/w:rPr styles this run, not runs inside a text box.
			runProp := depth == 3
			switch v.Name.Local {
			case "Fallback":
				// The VML copy of a text box already read under mc:Choice.
				_ = skipElement(dec)
				depth--
			case "b":
				if runProp {
					bold = xmlAttrBoolDefaultTrue(v, "val")
				}
			case "i":
				if runProp {
					italic = xmlAttrBoolDefaultTrue(v, "val")
				}
			case "u":
				if runProp {
					underline = xmlAttrBoolDefaultTrue(v, "val")
				}
			case "strike", "dstrike":
				if runProp {
					strike = xmlAttrBoolDefaultTrue(v, "val")
				}
			case "t":
				inT = true
			case "tab":
				sb.WriteByte('\t')
			case "br":
				if strings.EqualFold(xmlAttr(v, "type"), "page") {
					pb = true
				} else {
					sb.WriteByte('\n')
				}
			case "blip":
				if rid := xmlAttr(v, "embed"); rid != "" && img == nil {
					img = p.extractImgRel(rid)
				}
			case "imagedata":
				if rid := xmlAttr(v, "id"); rid != "" && img == nil {
					img = p.extractImgRel(rid)
				}
			}
		case xml.CharData:
			if inT {
				sb.Write(v)
			}
		case xml.EndElement:
			switch v.Name.Local {
			case "t":
				inT = false
			case "p":
				// A paragraph of a text box anchored in this run.
				boxed = true
				if sb.Len() > 0 {
					sb.WriteByte('\n')
				}
			}
			depth--
		}
	}
	text := sb.String()
	if boxed {
		text = strings.TrimRight(text, "\n")
	}
	return Run{Text: text, Bold: bold, Italic: italic, Underline: underline, Strike: strike, Href: href}, pb, boxed, img
}

func (p *docxParser) extractImgRel(rid string) *Block {
	if p.extractedImgs >= maxEmbeddedImgs {
		return nil
	}
	rel, ok := p.rels[rid]
	if !ok || strings.EqualFold(rel.TargetMode, "External") {
		return nil
	}
	member := resolveZipRel("word/document.xml", rel.Target)
	data, err := p.sz.ReadImage(member)
	if err != nil {
		return nil
	}
	outPath, err := extractEmbeddedImage(p.docPath, member, data)
	if err != nil {
		return nil
	}
	p.extractedImgs++
	return &Block{Type: "image", Src: outPath, Alt: member}
}

func (p *docxParser) parseTable(dec *xml.Decoder) {
	var all [][]string
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			if v.Name.Local == "tr" {
				var row []string
				rDepth := 1
				for rDepth > 0 {
					rt, err := dec.Token()
					if err != nil {
						break
					}
					switch rv := rt.(type) {
					case xml.StartElement:
						rDepth++
						if rv.Name.Local == "tc" {
							cell := parseDocxCell(dec)
							rDepth--
							if len(row) < maxTableCols {
								row = append(row, cell)
							}
						}
					case xml.EndElement:
						rDepth--
					}
				}
				depth--
				if len(row) > 0 {
					all = append(all, row)
				}
			}
		case xml.EndElement:
			depth--
		}
	}
	if len(all) == 0 {
		return
	}
	blk := Block{Type: "table", Headers: all[0]}
	if len(all) > 1 {
		blk.Rows = all[1:]
	}
	p.addBlock(blk)
}

func parseDocxCell(dec *xml.Decoder) string {
	var parts []string
	var cur strings.Builder
	inT, depth := false, 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "t":
				inT = true
			case "br":
				cur.WriteByte('\n')
			}
		case xml.CharData:
			if inT {
				cur.Write(v)
			}
		case xml.EndElement:
			switch v.Name.Local {
			case "t":
				inT = false
			case "p":
				if s := strings.TrimSpace(cur.String()); s != "" {
					parts = append(parts, s)
				}
				cur.Reset()
			}
			depth--
		}
	}
	if s := strings.TrimSpace(cur.String()); s != "" {
		parts = append(parts, s)
	}
	return strings.Join(parts, "\n")
}

// --- ODT / OTT ---

func inspectODT(ctx context.Context, path string) (Result, error) {
	sz, err := openSafeZip(path, maxZipUncomp)
	if err != nil {
		return Result{}, err
	}
	defer sz.Close()
	data, err := sz.ReadXML("content.xml")
	if err != nil {
		return Result{}, fmt.Errorf("missing content.xml: %w", err)
	}
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return Result{}, err
	}
	var (
		blocks  []Block
		outline []OutlineItem
		slugs   = map[string]int{}
		imgs    int
		capped  bool
		inText  bool
	)
	add := func(b Block) bool {
		if len(blocks) >= maxBlocks {
			capped = true
			return false
		}
		blocks = append(blocks, b)
		return true
	}
	addHeading := func(se xml.StartElement) {
		lvl, _ := strconv.Atoi(xmlAttr(se, "outline-level"))
		if lvl < 1 || lvl > 6 {
			lvl = 1
		}
		runs, im := collectODTInline(dec, sz, path, &imgs)
		title := strings.TrimSpace(runsPlainText(runs))
		if title != "" {
			id := uniqueSlug(slugs, title)
			idx := len(blocks)
			if add(Block{Type: "heading", ID: id, Level: lvl, Runs: runs}) {
				outline = append(outline, OutlineItem{ID: id, Title: title, Level: lvl, Target: idx})
			}
		}
		for _, b := range im {
			add(b)
		}
	}
	lists := &odtListReader{
		dec: dec, styles: parseODTListStyles(sz, data), last: map[string]int{},
		inline:  func() ([]Run, []Block) { return collectODTInline(dec, sz, path, &imgs) },
		heading: addHeading,
		add:     add,
	}
	for !capped {
		if ctx.Err() != nil {
			return Result{}, ctx.Err()
		}
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch se := tok.(type) {
		case xml.StartElement:
			switch se.Name.Local {
			case "text":
				if strings.Contains(se.Name.Space, "office") || se.Name.Space == "" {
					inText = true
				}
			case "h":
				if inText {
					addHeading(se)
				}
			case "p":
				if inText {
					runs, im := collectODTInline(dec, sz, path, &imgs)
					if strings.TrimSpace(runsPlainText(runs)) != "" {
						add(Block{Type: "paragraph", Runs: runs})
					}
					for _, b := range im {
						add(b)
					}
				}
			case "list":
				if inText {
					lists.read(se, "", 0)
					lists.flush()
				}
			case "tracked-changes":
				// Deleted text, kept for the change history.
				_ = skipElement(dec)
			case "table":
				if inText {
					if tbl := parseODTTable(dec); tbl != nil {
						add(*tbl)
					}
				}
			}
		case xml.EndElement:
			if se.Name.Local == "text" && strings.Contains(se.Name.Space, "office") {
				inText = false
			}
		}
	}
	return Result{Kind: "document", Size: sz.fileSize, Truncated: capped, Warnings: truncationWarnings(false, capped), Outline: outline, Blocks: blocks}, nil
}

func collectODTInline(dec *xml.Decoder, sz *safeZip, docPath string, imgCount *int) ([]Run, []Block) {
	var runs []Run
	var imgs []Block
	var hrefStack []string
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "s":
				n, _ := strconv.Atoi(xmlAttr(v, "c"))
				if n <= 0 {
					n = 1
				} else if n > 64 {
					n = 64
				}
				runs = append(runs, Run{Text: strings.Repeat(" ", n)})
			case "tab":
				runs = append(runs, Run{Text: "\t"})
			case "line-break":
				runs = append(runs, Run{Text: "\n"})
			case "note", "annotation":
				_ = skipElement(dec)
				depth--
			case "a":
				hrefStack = append(hrefStack, sanitizeHref(xmlAttr(v, "href")))
			case "image":
				if *imgCount < maxEmbeddedImgs {
					if href := xmlAttr(v, "href"); href != "" && !strings.Contains(href, "://") {
						if d, err := sz.ReadImage(href); err == nil {
							if out, err := extractEmbeddedImage(docPath, href, d); err == nil {
								*imgCount++
								imgs = append(imgs, Block{Type: "image", Src: out, Alt: href})
							}
						}
					}
				}
			}
		case xml.CharData:
			if s := string(v); s != "" {
				href := ""
				if len(hrefStack) > 0 {
					href = hrefStack[len(hrefStack)-1]
				}
				runs = append(runs, Run{Text: s, Href: href})
			}
		case xml.EndElement:
			if v.Name.Local == "a" && len(hrefStack) > 0 {
				hrefStack = hrefStack[:len(hrefStack)-1]
			}
			depth--
		}
	}
	return runs, imgs
}

func parseODTTable(dec *xml.Decoder) *Block {
	var all [][]string
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			if v.Name.Local == "table-row" {
				row, _, err := parseODSRow(dec)
				if err != nil {
					break
				}
				depth--
				if len(row) > 0 {
					all = append(all, row)
				}
			}
		case xml.EndElement:
			depth--
		}
	}
	if len(all) == 0 {
		return nil
	}
	blk := &Block{Type: "table", Headers: all[0]}
	if len(all) > 1 {
		blk.Rows = all[1:]
	}
	return blk
}

// --- RTF ---

var rtfSkip = map[string]bool{
	"fonttbl": true, "colortbl": true, "stylesheet": true, "info": true,
	"pict": true, "object": true, "header": true, "headerl": true,
	"headerr": true, "headerf": true, "footer": true, "footerl": true,
	"footerr": true, "footerf": true, "footnote": true, "xe": true,
	"tc": true, "rxe": true, "listtable": true, "generator": true,
}

var rtfSymbols = map[string]rune{
	"lquote": 0x2018, "rquote": 0x2019, "ldblquote": 0x201C, "rdblquote": 0x201D,
	"endash": 0x2013, "emdash": 0x2014, "bullet": 0x2022, "emspace": 0x2003, "enspace": 0x2002,
}

func inspectRTF(path string) (Result, error) {
	raw, fileSize, truncated, err := readBounded(path, maxDocBytes)
	if err != nil {
		return Result{}, err
	}
	if !strings.HasPrefix(strings.TrimSpace(string(raw)), "{\\rtf") {
		return Result{}, errors.New("invalid RTF header")
	}
	type st struct {
		b, i, u, s, skip bool
		fonts            bool
		uc, font         int
	}
	const noFont = -1
	stack := []st{{uc: 1, font: noFont}}
	cur := func() *st { return &stack[len(stack)-1] }
	var blocks []Block
	var curRuns []Run
	var buf strings.Builder
	pageNum, skipChars := 1, 0
	var pendingHi rune
	capped := false
	// Bytes of one \'xx stretch: East Asian code pages take two per character.
	var codeBytes []byte
	var docEnc encoding.Encoding = charmap.Windows1252
	byteEnc := docEnc
	fontEnc := map[int]encoding.Encoding{}
	tableFont, defaultFont := 0, 0
	curEnc := func() encoding.Encoding {
		font := cur().font
		if font == noFont {
			font = defaultFont
		}
		if enc := fontEnc[font]; enc != nil {
			return enc
		}
		return docEnc
	}
	flushPending := func() {
		if len(codeBytes) > 0 {
			if text, err := byteEnc.NewDecoder().Bytes(codeBytes); err == nil {
				buf.Write(text)
			}
			codeBytes = codeBytes[:0]
		}
		if pendingHi != 0 {
			buf.WriteRune(utf8.RuneError)
			pendingHi = 0
		}
	}
	flushRun := func() {
		flushPending()
		if buf.Len() == 0 {
			return
		}
		c := cur()
		curRuns = append(curRuns, Run{Text: buf.String(), Bold: c.b, Italic: c.i, Underline: c.u, Strike: c.s})
		buf.Reset()
	}
	flushPara := func() {
		flushRun()
		if len(curRuns) > 0 && strings.TrimSpace(runsPlainText(curRuns)) != "" {
			if len(blocks) < maxBlocks {
				blocks = append(blocks, Block{Type: "paragraph", Runs: curRuns})
			} else {
				capped = true
			}
		}
		curRuns = nil
	}
	for i := 0; i < len(raw) && !capped; i++ {
		ch := raw[i]
		switch ch {
		case '{':
			flushRun()
			stack = append(stack, *cur())
		case '}':
			flushRun()
			if len(stack) > 1 {
				stack = stack[:len(stack)-1]
			}
		case '\r', '\n':
		case '\\':
			if i+1 >= len(raw) {
				break
			}
			nx := raw[i+1]
			switch nx {
			case '\n', '\r':
				// Same as \par; TextEdit ends every paragraph this way.
				i++
				if !cur().skip {
					flushPara()
				}
			case '\\', '{', '}':
				i++
				if !cur().skip {
					if skipChars > 0 {
						skipChars--
					} else {
						flushPending()
						buf.WriteByte(nx)
					}
				}
			case '~', '_':
				i++
				if !cur().skip {
					if skipChars > 0 {
						skipChars--
					} else {
						flushPending()
						buf.WriteRune(map[byte]rune{'~': 0x00A0, '_': 0x2011}[nx])
					}
				}
			case '*':
				i++
				cur().skip = true
			case '\'':
				if i+3 < len(raw) {
					hexStr := string(raw[i+2 : i+4])
					i += 3
					if v, err := strconv.ParseUint(hexStr, 16, 8); err == nil && !cur().skip {
						if skipChars > 0 {
							skipChars--
						} else {
							if enc := curEnc(); pendingHi != 0 || enc != byteEnc {
								flushPending()
								byteEnc = enc
							}
							codeBytes = append(codeBytes, byte(v))
						}
					}
				} else {
					i++
				}
			default:
				if (nx >= 'a' && nx <= 'z') || (nx >= 'A' && nx <= 'Z') {
					j := i + 1
					for j < len(raw) && ((raw[j] >= 'a' && raw[j] <= 'z') || (raw[j] >= 'A' && raw[j] <= 'Z')) {
						j++
					}
					word := string(raw[i+1 : j])
					hasP, param := false, 0
					if j < len(raw) && (raw[j] == '-' || (raw[j] >= '0' && raw[j] <= '9')) {
						k := j
						if raw[k] == '-' {
							k++
						}
						for k < len(raw) && raw[k] >= '0' && raw[k] <= '9' {
							k++
						}
						if v, err := strconv.Atoi(string(raw[j:k])); err == nil {
							hasP, param = true, v
						}
						j = k
					}
					if j < len(raw) && raw[j] == ' ' {
						j++
					}
					i = j - 1
					if rtfSkip[word] {
						cur().skip = true
						cur().fonts = word == "fonttbl"
						continue
					}
					if cur().fonts {
						switch word {
						case "f":
							tableFont = param
						case "fcharset":
							if enc := codePages[rtfCharsets[param]]; enc != nil {
								fontEnc[tableFont] = enc
							}
						}
						continue
					}
					if cur().skip {
						continue
					}
					if r, ok := rtfSymbols[word]; ok {
						if skipChars > 0 {
							skipChars--
							continue
						}
						flushPending()
						buf.WriteRune(r)
						continue
					}
					switch word {
					case "ansicpg":
						if enc := codePages[param]; enc != nil {
							docEnc = enc
						}
					case "mac":
						docEnc = charmap.Macintosh
					case "pc":
						docEnc = charmap.CodePage437
					case "pca":
						docEnc = charmap.CodePage850
					case "deff":
						defaultFont = param
					case "f":
						flushPending()
						cur().font = param
					case "par":
						flushPara()
					case "page":
						flushPara()
						pageNum++
						if len(blocks) < maxBlocks {
							blocks = append(blocks, Block{Type: "page_break", Page: pageNum})
						} else {
							capped = true
						}
					case "line":
						flushPending()
						buf.WriteByte('\n')
					case "tab", "cell":
						flushPending()
						buf.WriteByte('\t')
					case "row":
						flushPara()
					case "b":
						flushRun()
						cur().b = !hasP || param != 0
					case "i":
						flushRun()
						cur().i = !hasP || param != 0
					case "ul":
						flushRun()
						cur().u = !hasP || param != 0
					case "ulnone":
						flushRun()
						cur().u = false
					case "strike":
						flushRun()
						cur().s = !hasP || param != 0
					case "plain":
						flushRun()
						cur().b, cur().i, cur().u, cur().s = false, false, false, false
						cur().font = noFont
					case "uc":
						if hasP && param >= 0 {
							cur().uc = param
						}
					case "u":
						if hasP {
							cp := param
							if cp < 0 {
								cp += 65536
							}
							switch {
							case cp >= 0xD800 && cp <= 0xDBFF:
								flushPending()
								pendingHi = rune(cp)
							case cp >= 0xDC00 && cp <= 0xDFFF:
								if pendingHi != 0 {
									buf.WriteRune(utf16.DecodeRune(pendingHi, rune(cp)))
									pendingHi = 0
								} else {
									flushPending()
									buf.WriteRune(utf8.RuneError)
								}
							default:
								flushPending()
								buf.WriteRune(rune(cp))
							}
							skipChars = cur().uc
						}
					}
				} else {
					i++
				}
			}
		default:
			if !cur().skip {
				if skipChars > 0 {
					skipChars--
				} else {
					flushPending()
					buf.WriteByte(ch)
				}
			}
		}
	}
	flushPara()
	return Result{Kind: "document", Size: fileSize, Truncated: truncated || capped, Warnings: truncationWarnings(truncated, capped), Blocks: blocks}, nil
}

// --- PPTX & ODP ---

const maxSlides = 500

func inspectPPTX(ctx context.Context, path string, opts Options) (Result, error) {
	sz, err := openSafeZip(path, maxZipUncomp)
	if err != nil {
		return Result{}, err
	}
	defer sz.Close()
	presXML, err := sz.ReadXML("ppt/presentation.xml")
	if err != nil {
		return Result{}, fmt.Errorf("missing ppt/presentation.xml: %w", err)
	}
	rels := parseRels(sz, "ppt/_rels/presentation.xml.rels")
	dec, err := newSafeXMLDecoder(presXML)
	if err != nil {
		return Result{}, err
	}
	var targets []string
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if !ok || se.Name.Local != "sldId" {
			continue
		}
		if rel, ok := rels[xmlRelID(se)]; ok && rel.Target != "" {
			targets = append(targets, resolveZipRel("ppt/presentation.xml", rel.Target))
		}
	}
	if len(targets) == 0 {
		return Result{}, errors.New("presentation has no slides")
	}
	capped := false
	if len(targets) > maxSlides {
		targets = targets[:maxSlides]
		capped = true
	}
	slides := make([]Slide, 0, len(targets))
	outline := make([]OutlineItem, 0, len(targets))
	imgCount := 0
	for i, target := range targets {
		if ctx.Err() != nil {
			return Result{}, ctx.Err()
		}
		sXML, err := sz.ReadXML(target)
		if err != nil {
			capped = true
			continue
		}
		sRels := parseRels(sz, slideRelsPath(target))
		title, blocks := parsePPTXSlide(sXML, sz, path, target, sRels, &imgCount)
		notes := parsePPTXNotes(sz, target, sRels)
		slides = append(slides, Slide{Index: i, Title: title, Blocks: blocks, Notes: notes})
		outline = append(outline, OutlineItem{ID: fmt.Sprintf("slide-%d", i+1), Title: title, Level: 1, Target: i})
	}
	cur := opts.Page
	if cur < 0 || cur >= len(slides) {
		cur = 0
	}
	return Result{
		Kind:      "slides",
		Size:      sz.fileSize,
		Truncated: capped,
		Outline:   outline,
		Slides:    &SlidesData{Count: len(slides), Current: cur, Items: slides},
	}, nil
}

func slideRelsPath(member string) string {
	idx := strings.LastIndex(member, "/")
	if idx < 0 {
		return "_rels/" + member + ".rels"
	}
	return member[:idx+1] + "_rels/" + member[idx+1:] + ".rels"
}

func parsePPTXSlide(data []byte, sz *safeZip, docPath, member string, rels map[string]relEntry, imgCount *int) (string, []Block) {
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return "", nil
	}
	var title, fallback string
	var blocks []Block
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if !ok {
			continue
		}
		switch se.Name.Local {
		case "sp":
			isTitle, paras := parsePPTXShape(dec)
			for _, runs := range paras {
				txt := strings.TrimSpace(runsPlainText(runs))
				if txt == "" {
					continue
				}
				if isTitle && title == "" {
					title = txt
					blocks = append(blocks, Block{Type: "heading", Level: 1, Runs: runs})
				} else {
					if fallback == "" {
						fallback = txt
					}
					blocks = append(blocks, Block{Type: "paragraph", Runs: runs})
				}
			}
		case "tbl":
			if tbl := parseDrawingTable(dec); tbl != nil {
				blocks = append(blocks, *tbl)
			}
		case "blip":
			if *imgCount < maxSlideImgs {
				if rid := xmlAttr(se, "embed"); rid != "" {
					if rel, ok := rels[rid]; ok && !strings.EqualFold(rel.TargetMode, "External") {
						im := resolveZipRel(member, rel.Target)
						if d, err := sz.ReadImage(im); err == nil {
							if out, err := extractEmbeddedImage(docPath, im, d); err == nil {
								*imgCount++
								blocks = append(blocks, Block{Type: "image", Src: out, Alt: im})
							}
						}
					}
				}
			}
		}
	}
	// Shapes come in stacking order, so the title may follow other text.
	if title == "" {
		title = fallback
	}
	return title, blocks
}

func parsePPTXShape(dec *xml.Decoder) (bool, [][]Run) {
	var isTitle, isSldN bool
	var paras [][]Run
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "ph":
				switch strings.ToLower(xmlAttr(v, "type")) {
				case "title", "ctrtitle":
					isTitle = true
				case "sldnum":
					isSldN = true
				}
			case "p":
				if runs := parseDrawingPara(dec); len(runs) > 0 {
					paras = append(paras, runs)
				}
				depth--
			}
		case xml.EndElement:
			depth--
		}
	}
	if isSldN {
		return false, nil
	}
	return isTitle, paras
}

func parseDrawingPara(dec *xml.Decoder) []Run {
	var runs []Run
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "r":
				r := parseDrawingRun(dec)
				depth--
				if r.Text != "" {
					runs = append(runs, r)
				}
			case "br":
				runs = append(runs, Run{Text: "\n"})
			}
		case xml.EndElement:
			depth--
		}
	}
	return runs
}

func parseDrawingRun(dec *xml.Decoder) Run {
	var b, i, u, s, inT bool
	var sb strings.Builder
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "rPr":
				if xmlAttr(v, "b") == "1" {
					b = true
				}
				if xmlAttr(v, "i") == "1" {
					i = true
				}
				if uv := xmlAttr(v, "u"); uv != "" && uv != "none" {
					u = true
				}
				if sv := xmlAttr(v, "strike"); sv != "" && sv != "noStrike" {
					s = true
				}
			case "t":
				inT = true
			}
		case xml.CharData:
			if inT {
				sb.Write(v)
			}
		case xml.EndElement:
			if v.Name.Local == "t" {
				inT = false
			}
			depth--
		}
	}
	return Run{Text: sb.String(), Bold: b, Italic: i, Underline: u, Strike: s}
}

func parseDrawingTable(dec *xml.Decoder) *Block {
	var all [][]string
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			if v.Name.Local == "tr" {
				var row []string
				rDepth := 1
				for rDepth > 0 {
					rt, err := dec.Token()
					if err != nil {
						break
					}
					switch rv := rt.(type) {
					case xml.StartElement:
						rDepth++
						if rv.Name.Local == "tc" {
							var parts []string
							cDepth := 1
							for cDepth > 0 {
								ct, err := dec.Token()
								if err != nil {
									break
								}
								switch cv := ct.(type) {
								case xml.StartElement:
									cDepth++
									if cv.Name.Local == "p" {
										runs := parseDrawingPara(dec)
										cDepth--
										if txt := strings.TrimSpace(runsPlainText(runs)); txt != "" {
											parts = append(parts, txt)
										}
									}
								case xml.EndElement:
									cDepth--
								}
							}
							rDepth--
							if len(row) < maxTableCols {
								row = append(row, strings.Join(parts, "\n"))
							}
						}
					case xml.EndElement:
						rDepth--
					}
				}
				depth--
				if len(row) > 0 {
					all = append(all, row)
				}
			}
		case xml.EndElement:
			depth--
		}
	}
	if len(all) == 0 {
		return nil
	}
	blk := &Block{Type: "table", Headers: all[0]}
	if len(all) > 1 {
		blk.Rows = all[1:]
	}
	return blk
}

func parsePPTXNotes(sz *safeZip, member string, rels map[string]relEntry) string {
	for _, rel := range rels {
		if !strings.HasSuffix(rel.Type, "/notesSlide") {
			continue
		}
		data, err := sz.ReadXML(resolveZipRel(member, rel.Target))
		if err != nil {
			return ""
		}
		dec, err := newSafeXMLDecoder(data)
		if err != nil {
			return ""
		}
		var lines []string
		for {
			tok, err := dec.Token()
			if err != nil {
				break
			}
			se, ok := tok.(xml.StartElement)
			if !ok || se.Name.Local != "sp" {
				continue
			}
			_, paras := parsePPTXShape(dec)
			for _, runs := range paras {
				if s := strings.TrimSpace(runsPlainText(runs)); s != "" {
					lines = append(lines, s)
				}
			}
		}
		return strings.Join(lines, "\n")
	}
	return ""
}

func inspectODP(ctx context.Context, path string, opts Options) (Result, error) {
	sz, err := openSafeZip(path, maxZipUncomp)
	if err != nil {
		return Result{}, err
	}
	defer sz.Close()
	data, err := sz.ReadXML("content.xml")
	if err != nil {
		return Result{}, fmt.Errorf("missing content.xml: %w", err)
	}
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return Result{}, err
	}
	var slides []Slide
	var outline []OutlineItem
	imgCount := 0
	capped := false
	for {
		if ctx.Err() != nil {
			return Result{}, ctx.Err()
		}
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if !ok || se.Name.Local != "page" {
			continue
		}
		if len(slides) >= maxSlides {
			capped = true
			break
		}
		sl := parseODPPage(dec, len(slides), xmlAttr(se, "name"), sz, path, &imgCount)
		slides = append(slides, sl)
		outline = append(outline, OutlineItem{ID: fmt.Sprintf("slide-%d", sl.Index+1), Title: sl.Title, Level: 1, Target: sl.Index})
	}
	if len(slides) == 0 {
		return Result{}, errors.New("ODP presentation has no slides")
	}
	cur := opts.Page
	if cur < 0 || cur >= len(slides) {
		cur = 0
	}
	return Result{
		Kind:      "slides",
		Size:      sz.fileSize,
		Truncated: capped,
		Outline:   outline,
		Slides:    &SlidesData{Count: len(slides), Current: cur, Items: slides},
	}, nil
}

func parseODPPage(dec *xml.Decoder, idx int, pageName string, sz *safeZip, docPath string, imgCount *int) Slide {
	var title, fallback string
	var blocks []Block
	var notes []string
	inNotes, isTitleFrm := false, false
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "notes":
				inNotes = true
			case "frame":
				isTitleFrm = strings.EqualFold(xmlAttr(v, "class"), "title")
			case "p":
				txt := strings.TrimSpace(collectSimpleText(dec))
				depth--
				if txt == "" {
					continue
				}
				if inNotes {
					notes = append(notes, txt)
				} else if isTitleFrm && title == "" {
					title = txt
					blocks = append(blocks, Block{Type: "heading", Level: 1, Runs: []Run{{Text: txt}}})
				} else {
					if fallback == "" {
						fallback = txt
					}
					blocks = append(blocks, Block{Type: "paragraph", Runs: []Run{{Text: txt}}})
				}
			case "image":
				if !inNotes && *imgCount < maxSlideImgs {
					if href := xmlAttr(v, "href"); href != "" && !strings.Contains(href, "://") {
						if d, err := sz.ReadImage(href); err == nil {
							if out, err := extractEmbeddedImage(docPath, href, d); err == nil {
								*imgCount++
								blocks = append(blocks, Block{Type: "image", Src: out, Alt: href})
							}
						}
					}
				}
			}
		case xml.EndElement:
			switch v.Name.Local {
			case "notes":
				inNotes = false
			case "frame":
				isTitleFrm = false
			}
			depth--
		}
	}
	if title == "" {
		title = fallback
	}
	if title == "" {
		title = pageName
	}
	return Slide{Index: idx, Title: title, Blocks: blocks, Notes: strings.Join(notes, "\n")}
}

func collectSimpleText(dec *xml.Decoder) string {
	var sb strings.Builder
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "line-break":
				sb.WriteByte('\n')
			case "tab":
				sb.WriteByte('\t')
			}
		case xml.CharData:
			sb.Write(v)
		case xml.EndElement:
			depth--
		}
	}
	return sb.String()
}
