package previewdoc

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf16"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func inspectText(t *testing.T, name, content string) Result {
	t.Helper()
	dir := t.TempDir()
	require.NoError(t, os.WriteFile(filepath.Join(dir, "pic.png"), []byte("png"), 0o644))
	p := filepath.Join(dir, name)
	require.NoError(t, os.WriteFile(p, []byte(content), 0o644))
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	return res
}

func inspectZip(t *testing.T, name string, entries map[string]string) Result {
	t.Helper()
	t.Setenv("XDG_CACHE_HOME", t.TempDir())
	raw := make(map[string][]byte, len(entries))
	for k, v := range entries {
		raw[k] = []byte(v)
	}
	res, err := Inspect(context.Background(), writeZip(t, name, raw), "", Options{})
	require.NoError(t, err)
	return res
}

// outlineOf renders blocks as "type:text" lines to compare order and content.
func outlineOf(blocks []Block) []string {
	var out []string
	for _, b := range blocks {
		switch b.Type {
		case "list":
			for _, it := range b.Items {
				mark := "-"
				if it.Ordered {
					mark = "#" + string(rune('0'+it.Number))
				}
				out = append(out, strings.Repeat(" ", it.Depth)+mark+" "+runsPlainText(it.Runs))
			}
		case "code":
			out = append(out, "code:"+b.Text)
		case "table":
			out = append(out, "table:"+strings.Join(b.Headers, "|"))
		case "image":
			out = append(out, "image")
		default:
			out = append(out, b.Type+":"+runsPlainText(b.Runs))
		}
	}
	return out
}

func TestMarkdownFrontMatter(t *testing.T) {
	res := inspectText(t, "a.md", "---\r\ntitle: Notes\r\ntags:\r\n  - a\r\n---\r\n# Hi\r\n")
	assert.Equal(t, []string{"heading:Hi"}, outlineOf(res.Blocks))

	for _, keep := range []string{"---\n\nJust text\n\n---\n", "---\ntitle: never closed\n"} {
		res = inspectText(t, "a.md", keep)
		assert.Equal(t, "thematic_break", res.Blocks[0].Type, keep)
		assert.Greater(t, len(res.Blocks), 1, keep)
	}
}

func TestMarkdownHTMLBlocks(t *testing.T) {
	res := inspectText(t, "a.md", "Intro\n\n<h1 align=\"center\">Project</h1>\n\n<p align=\"center\">Tagline <img src=\"pic.png\"></p>\n\n"+
		"<table><tr><th>A</th></tr><tr><td>1</td></tr></table>\n\n<!-- note -->\n\n<div><script>x()</script></div>\n\n## Project\n")
	assert.Equal(t, []string{"paragraph:Intro", "heading:Project", "paragraph:Tagline", "image", "table:A", "heading:Project"}, outlineOf(res.Blocks))
	require.Len(t, res.Outline, 2)
	assert.Equal(t, 1, res.Outline[0].Target)
	assert.Equal(t, "project", res.Outline[0].ID)
	assert.Equal(t, "project-1", res.Outline[1].ID)
	assert.Equal(t, []string{"unsafe_content_omitted"}, warningCodes(res.Warnings))
}

func TestMarkdownListItemContent(t *testing.T) {
	res := inspectText(t, "a.md", "1. Install it:\n\n   ```\n   npm install\n   ```\n\n   then run\n2. Go\n\n   > Back up\n\n   | T |\n   | --- |\n   | 1 |\n")
	assert.Equal(t, []string{"#1 Install it:\nnpm install\nthen run", "#2 Go\nBack up", "table:T"}, outlineOf(res.Blocks))
}

func TestSlugsMatchGitHubAnchors(t *testing.T) {
	seen := map[string]int{}
	assert.Equal(t, "whats-new-in-v20", uniqueSlug(seen, "What's new in v2.0?"))
	assert.Equal(t, "a", uniqueSlug(seen, "A"))
	assert.Equal(t, "a-1", uniqueSlug(seen, "a"))
	assert.Equal(t, "a-1-1", uniqueSlug(seen, "A 1"))
	assert.Equal(t, "a-2", uniqueSlug(seen, "a"))
}

func TestHTMLFlattenedBlocksKeepLinesCodeAndImages(t *testing.T) {
	res := inspectText(t, "a.html", "<h1 id=\"top\"><img src=\"pic.png\"></h1><h2 id=\"setup\">Set up</h2>"+
		"<ol><li><p>One</p>\n<pre>  a\n    b\n</pre><img src=\"pic.png\"></li><li>Two</li></ol><blockquote><p>x</p><p>y</p></blockquote>")
	assert.Equal(t, []string{"image", "heading:Set up", "#1 One\n  a\n    b", "#2 Two", "image", "blockquote:x\ny"}, outlineOf(res.Blocks))
	assert.Equal(t, "setup", res.Outline[0].ID)
}

func TestHTMLKeepsNonBreakingSpace(t *testing.T) {
	res := inspectText(t, "a.html", "<p>Hello&nbsp;<b>world</b></p>")
	assert.Equal(t, "Hello\u00a0world", runsPlainText(res.Blocks[0].Runs))
}

func TestLegacyEncodings(t *testing.T) {
	text := func(r Result) string { return runsPlainText(r.Blocks[0].Runs) }
	assert.Equal(t, "café", text(inspectText(t, "a.html", "<meta charset=\"iso-8859-1\"><p>caf\xe9</p>")))
	assert.Equal(t, "При", text(inspectText(t, "a.html", "<meta charset=\"windows-1251\"><p>\xcf\xf0\xe8</p>")))
	assert.Equal(t, "café", text(inspectText(t, "a.html", "<meta charset=\"iso-8859-1\"><p>café</p>")), "valid UTF-8 wins over the meta tag")
	assert.Equal(t, "é", text(inspectText(t, "a.html", "<!--"+strings.Repeat("x", 4096)+"--><p>é</p>")))

	assert.Equal(t, "Müller", inspectText(t, "a.csv", "n\nM\xfcller\n").Table.Rows[0][0])
	assert.Equal(t, "Müller", inspectText(t, "a.csv", "n\nMüller\n").Table.Rows[0][0])
	late := inspectText(t, "a.csv", "n\n"+strings.Repeat("é\n", 40000)+"\xfc\n")
	assert.Equal(t, "Ã©", late.Table.Rows[0][0], "the whole file decides the encoding")
	long := inspectText(t, "a.csv", "nn\n"+strings.Repeat("é\n", 60000))
	assert.Equal(t, "é", long.Table.Rows[0][0], "a rune split between reads is not an error")

	wide := []byte{0xFF, 0xFE}
	for _, u := range utf16.Encode([]rune("n;m\nñ;1\n")) {
		wide = append(wide, byte(u), byte(u>>8))
	}
	assert.Equal(t, []string{"ñ", "1"}, inspectText(t, "a.csv", string(wide)).Table.Rows[0])
}

func TestRTFSymbolsAndCodePages(t *testing.T) {
	text := func(body string) string { return runsPlainText(inspectText(t, "a.rtf", body).Blocks[0].Runs) }
	assert.Equal(t, "don’t “Hi” — ok a\u00a0b", text(`{\rtf1 don\rquote t \ldblquote Hi\rdblquote  \emdash  ok a\~b}`))
	assert.Equal(t, "При", text(`{\rtf1\ansi\ansicpg1251 \'cf\'f0\'e8}`))
	assert.Equal(t, "é При é", text(`{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0\fcharset0 Arial;}{\f1\fcharset204 Arial;}}\'e9 {\f1 \'cf\'f0\'e8} \'e9}`))
	assert.Equal(t, "あい", text(`{\rtf1\ansi\ansicpg932 \'82\'a0\'82\'a2}`))
	assert.Equal(t, "€", text(`{\rtf1\ansi \'80}`))
}

const wNS = `xmlns:w="w" xmlns:mc="mc"`

func docxBody(body string) string {
	return `<w:document ` + wNS + `><w:body>` + body + `</w:body></w:document>`
}

func listPara(numID, level, text string) string {
	return `<w:p><w:pPr><w:numPr><w:ilvl w:val="` + level + `"/><w:numId w:val="` + numID + `"/></w:numPr></w:pPr><w:r><w:t>` + text + `</w:t></w:r></w:p>`
}

func TestDOCXNumberedLists(t *testing.T) {
	res := inspectZip(t, "a.docx", map[string]string{
		"word/document.xml": docxBody(listPara("1", "0", "one") + listPara("1", "1", "sub") + listPara("1", "0", "two") +
			`<w:p><w:r><w:t>break</w:t></w:r></w:p>` + listPara("1", "0", "three") + listPara("3", "0", "restart") + listPara("2", "0", "dot") +
			`<w:p><w:pPr><w:pStyle w:val="ListNumber"/></w:pPr><w:r><w:t>styled</w:t></w:r></w:p>` +
			`<w:p><w:pPr><w:pStyle w:val="ListNumber"/><w:numPr><w:numId w:val="0"/></w:numPr></w:pPr><w:r><w:t>plain</w:t></w:r></w:p>`),
		"word/styles.xml": `<w:styles ` + wNS + `><w:style w:styleId="ListNumber"><w:name w:val="List Number"/><w:pPr><w:numPr><w:numId w:val="4"/></w:numPr></w:pPr></w:style></w:styles>`,
		"word/numbering.xml": `<w:numbering ` + wNS + `>` +
			`<w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/></w:lvl><w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/></w:lvl></w:abstractNum>` +
			`<w:abstractNum w:abstractNumId="1"><w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/></w:lvl></w:abstractNum>` +
			`<w:abstractNum w:abstractNumId="2"><w:lvl w:ilvl="0"><w:start w:val="5"/><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>` +
			`<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num><w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>` +
			`<w:num w:numId="3"><w:abstractNumId w:val="0"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>` +
			`<w:num w:numId="4"><w:abstractNumId w:val="2"/></w:num></w:numbering>`,
	})
	assert.Equal(t, []string{"#1 one", " #1 sub", "#2 two", "paragraph:break", "#3 three", "#1 restart", "- dot", "#5 styled", "paragraph:plain"}, outlineOf(res.Blocks))
}

func TestDOCXTextBoxParagraphs(t *testing.T) {
	res := inspectZip(t, "a.docx", map[string]string{"word/document.xml": docxBody(
		`<w:p><w:r><w:txbxContent><w:p><w:r><w:t>Annual Report</w:t></w:r></w:p><w:p><w:r><w:t>2026</w:t></w:r></w:p></w:txbxContent></w:r><w:r><w:t>Body</w:t></w:r></w:p>`)})
	assert.Equal(t, []string{"paragraph:Annual Report\n2026\nBody"}, outlineOf(res.Blocks))
}

func TestODTListsAndTrackedChanges(t *testing.T) {
	res := inspectZip(t, "a.odt", map[string]string{
		"Pictures/a.png": "png",
		"content.xml": `<office:document-content xmlns:office="urn:office" xmlns:text="urn:text" xmlns:style="urn:style" xmlns:draw="urn:draw" xmlns:xlink="urn:xlink">` +
			`<office:automatic-styles><text:list-style style:name="L1"><text:list-level-style-number text:level="1" style:num-format="1"/><text:list-level-style-bullet text:level="2"/></text:list-style></office:automatic-styles>` +
			`<office:body><office:text><text:tracked-changes><text:changed-region><text:deletion><text:p>DELETED</text:p></text:deletion></text:changed-region></text:tracked-changes>` +
			`<text:p>kept</text:p><text:list text:style-name="L1"><text:list-item><text:p>one<draw:image xlink:href="Pictures/a.png"/></text:p></text:list-item>` +
			`<text:list-item><text:h text:outline-level="2">Head</text:h></text:list-item>` +
			`<text:list-item><text:p>three</text:p><text:p>more</text:p><text:list><text:list-item><text:p>sub</text:p></text:list-item></text:list></text:list-item></text:list>` +
			`<text:list text:style-name="L1" text:continue-numbering="true"><text:list-item><text:p>four</text:p></text:list-item></text:list>` +
			`<text:list text:style-name="L1"><text:list-item><text:p>again</text:p></text:list-item></text:list></office:text></office:body></office:document-content>`,
	})
	assert.Equal(t, []string{"paragraph:kept", "#1 one", "image", "heading:Head", "#3 three\nmore", " - sub", "#4 four", "#1 again"}, outlineOf(res.Blocks))
	require.Len(t, res.Outline, 1)
	assert.Equal(t, 3, res.Outline[0].Target)
}

func TestSlideTitleComesFromItsPlaceholder(t *testing.T) {
	sld := `<p:sld xmlns:p="p" xmlns:a="a"><p:sp><p:txBody><a:p><a:r><a:t>Box</a:t></a:r></a:p></p:txBody></p:sp>%TITLE%</p:sld>`
	real := `<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Real</a:t></a:r></a:p></p:txBody></p:sp>`
	title, blocks := parsePPTXSlide([]byte(strings.Replace(sld, "%TITLE%", real, 1)), nil, "", "", nil, new(int))
	assert.Equal(t, "Real", title)
	assert.Equal(t, []string{"paragraph:Box", "heading:Real"}, outlineOf(blocks))
	title, _ = parsePPTXSlide([]byte(strings.Replace(sld, "%TITLE%", "", 1)), nil, "", "", nil, new(int))
	assert.Equal(t, "Box", title)

	res := inspectZip(t, "a.odp", map[string]string{"content.xml": `<d xmlns:draw="draw" xmlns:text="text" xmlns:presentation="pres"><draw:page draw:name="page1">` +
		`<draw:frame><text:p>Box</text:p></draw:frame><draw:frame presentation:class="title"><text:p>Real</text:p></draw:frame></draw:page></d>`})
	assert.Equal(t, "Real", res.Slides.Items[0].Title)
}

func TestXLSXDatesAndDecimals(t *testing.T) {
	book := func(pr string) map[string]string {
		return map[string]string{
			"xl/workbook.xml":            `<workbook xmlns:r="r">` + pr + `<sheets><sheet name="S" sheetId="1" r:id="rId1"/></sheets></workbook>`,
			"xl/_rels/workbook.xml.rels": `<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>`,
			"xl/styles.xml": `<styleSheet><numFmts><numFmt numFmtId="164" formatCode="[$-409]d\-mmm\-yy h:mm;@"/></numFmts>` +
				`<cellStyleXfs><xf numFmtId="14"/></cellStyleXfs><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="164"/><xf numFmtId="20"/></cellXfs></styleSheet>`,
			"xl/worksheets/sheet1.xml": `<worksheet><sheetData><row r="1"><c r="A1" t="str"><v>d</v></c></row>` +
				`<row r="2"><c r="A2" s="1"><v>45292</v></c><c r="B2" s="2"><v>45292.5</v></c><c r="C2" s="3"><v>0.75</v></c><c r="D2" s="0"><v>1.1000000000000001</v></c><c r="E2"><v>45292</v></c><c r="F2" t="str"><v>007</v></c></row></sheetData></worksheet>`,
		}
	}
	res := inspectZip(t, "a.xlsx", book(""))
	assert.Equal(t, []string{"2024-01-01", "2024-01-01 12:00:00", "18:00:00", "1.1", "45292", "007"}, res.Table.Rows[0])
	assert.False(t, res.Table.Columns[0].Numeric)
	assert.True(t, res.Table.Columns[3].Numeric)
	res = inspectZip(t, "a.xlsx", book(`<workbookPr date1904="1"/>`))
	assert.Equal(t, "2028-01-02", res.Table.Rows[0][0])
}

func TestExcelNumberFormats(t *testing.T) {
	for code, want := range map[string]cellFormat{
		"General": formatPlain, "0.00": formatPlain, `#,##0.00 "USD";[Red]-0.00`: formatPlain, "0.00E+00": formatPlain,
		`0 "days"`: formatPlain, "yyyy-mm-dd": formatDate, "mmm": formatDate, "h:mm AM/PM": formatTime, "mm:ss": formatTime,
		"[h]:mm": formatElapsed, "[$-F800]dddd, mmmm dd, yyyy": formatDate, "m/d/yy h:mm": formatDateTime,
	} {
		assert.Equal(t, want, classifyFormatCode(code), code)
	}
	cells := &xlsxCells{formats: []cellFormat{formatDate, formatElapsed}}
	for raw, want := range map[string]string{"1": "1900-01-01", "59": "1900-02-28", "60": "1900-02-29", "61": "1900-03-01", "-1": "-1", "0": "0"} {
		assert.Equal(t, want, cells.number(raw, "0"), raw)
	}
	assert.Equal(t, "36:00:00", cells.number("1.5", "1"))
	for raw, want := range map[string]string{"0.28999999999999998": "0.29", "1E-3": "0.001", "1234567890123": "1234567890123", "1E+30": "1e+30", "x": "x"} {
		assert.Equal(t, want, cells.number(raw, ""), raw)
	}
}

func TestTableReportsScanCap(t *testing.T) {
	res := inspectText(t, "a.csv", "n\n"+strings.Repeat("1\n", maxScanRows+10))
	assert.True(t, res.Table.ScanCapped)
	res = inspectText(t, "a.csv", "n\n"+strings.Repeat("1\n", 1000))
	assert.True(t, res.Truncated)
	assert.False(t, res.Table.ScanCapped)
}
