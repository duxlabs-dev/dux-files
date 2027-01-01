package previewdoc

import (
	"archive/zip"
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func writeZip(t *testing.T, name string, entries map[string][]byte) string {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for k, v := range entries {
		w, err := zw.Create(k)
		require.NoError(t, err)
		_, err = w.Write(v)
		require.NoError(t, err)
	}
	require.NoError(t, zw.Close())
	out := filepath.Join(t.TempDir(), name)
	require.NoError(t, os.WriteFile(out, buf.Bytes(), 0o644))
	return out
}

func TestMarkdownPrivacyAndBlocks(t *testing.T) {
	dir := t.TempDir()
	localImg := filepath.Join(dir, "pic.png")
	require.NoError(t, os.WriteFile(localImg, []byte("png"), 0o644))

	md := "# Heading\n\n**Bold** and [link](https://example.org) and [bad](javascript:alert(1)).\n\n" +
		"![Local](pic.png)\n![Remote](https://evil.invalid/a.png)\n<img src=\"https://evil.invalid/b.png\" alt=\"raw\">\n\n" +
		"| A | B |\n| --- | --- |\n| 1 | 2 |\n\n- [x] Done\n- [ ] Todo\n"
	p := filepath.Join(dir, "doc.md")
	require.NoError(t, os.WriteFile(p, []byte(md), 0o644))

	res, err := Inspect(context.Background(), p, "text/markdown", Options{})
	require.NoError(t, err)
	assert.Equal(t, "document", res.Kind)
	assert.True(t, res.SourceToggle)
	require.Len(t, res.Outline, 1)
	assert.Equal(t, "Heading", res.Outline[0].Title)

	var sawLocal, sawTable, sawTask bool
	for _, b := range res.Blocks {
		if b.Type == "image" {
			assert.Equal(t, localImg, b.Src)
			sawLocal = true
		}
		if b.Type == "table" {
			sawTable = true
		}
		if b.Type == "list" && len(b.Items) == 2 && b.Items[0].Checked != nil && *b.Items[0].Checked {
			sawTask = true
		}
		for _, r := range b.Runs {
			assert.NotContains(t, r.Href, "javascript:")
		}
	}
	assert.True(t, sawLocal)
	assert.True(t, sawTable)
	assert.True(t, sawTask)
	require.NotEmpty(t, res.Warnings)
	assert.Equal(t, "remote_image_blocked", res.Warnings[0].Code)
}

func TestHTMLStripsScripts(t *testing.T) {
	p := filepath.Join(t.TempDir(), "index.html")
	raw := `<html><head><title>Safe</title></head><body><script>evil()</script><h1>Title</h1><p>Hello</p></body></html>`
	require.NoError(t, os.WriteFile(p, []byte(raw), 0o644))

	res, err := Inspect(context.Background(), p, "text/html", Options{})
	require.NoError(t, err)
	assert.Equal(t, "Safe", res.Title)
	require.Len(t, res.Outline, 1)
	for _, b := range res.Blocks {
		assert.NotContains(t, b.Text, "evil")
	}
}

func TestCSVAndXLSXMultiSheet(t *testing.T) {
	csvPath := filepath.Join(t.TempDir(), "data.csv")
	require.NoError(t, os.WriteFile(csvPath, []byte("name;score\nAna;9.5\nLuis;8\n"), 0o644))
	csvRes, err := Inspect(context.Background(), csvPath, "text/csv", Options{})
	require.NoError(t, err)
	assert.Equal(t, "table", csvRes.Kind)
	assert.True(t, csvRes.Table.Columns[1].Numeric)

	xlsxPath := writeZip(t, "book.xlsx", map[string][]byte{
		"xl/workbook.xml":            []byte(`<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="S1" sheetId="1" r:id="rId1"/><sheet name="S2" sheetId="2" r:id="rId2"/></sheets></workbook>`),
		"xl/_rels/workbook.xml.rels": []byte(`<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>`),
		"xl/worksheets/sheet1.xml":   []byte(`<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>One</t></is></c></row></sheetData></worksheet>`),
		"xl/worksheets/sheet2.xml":   []byte(`<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Item</t></is></c><c r="B1" t="inlineStr"><is><t>Qty</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t>Tea</t></is></c><c r="B2"><v>7</v></c></row></sheetData></worksheet>`),
	})
	xlsxRes, err := Inspect(context.Background(), xlsxPath, "", Options{Sheet: 1})
	require.NoError(t, err)
	assert.Len(t, xlsxRes.Table.Sheets, 2)
	assert.Equal(t, 1, xlsxRes.Table.ActiveSheet)
	assert.Equal(t, "Tea", xlsxRes.Table.Rows[0][0])
	assert.True(t, xlsxRes.Table.Columns[1].Numeric)
}

func TestPPTXSlidesAndDOCXSecurity(t *testing.T) {
	pptx := writeZip(t, "deck.pptx", map[string][]byte{
		"ppt/presentation.xml":             []byte(`<?xml version="1.0"?><p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>`),
		"ppt/_rels/presentation.xml.rels":  []byte(`<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="slides/slide1.xml"/></Relationships>`),
		"ppt/slides/_rels/slide1.xml.rels": []byte(`<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdN" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/></Relationships>`),
		"ppt/slides/slide1.xml":            []byte(`<?xml version="1.0"?><p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="ctrTitle"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Hello Slides</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>`),
		"ppt/notesSlides/notesSlide1.xml":  []byte(`<?xml version="1.0"?><p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="body"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Speaker note</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>`),
	})
	res, err := Inspect(context.Background(), pptx, "", Options{})
	require.NoError(t, err)
	assert.Equal(t, "slides", res.Kind)
	require.Equal(t, 1, res.Slides.Count)
	assert.Equal(t, "Hello Slides", res.Slides.Items[0].Title)
	assert.Contains(t, res.Slides.Items[0].Notes, "Speaker note")

	xxe := writeZip(t, "bad.docx", map[string][]byte{
		"word/document.xml": []byte(`<?xml version="1.0"?><!DOCTYPE foo [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><w:document>&xxe;</w:document>`),
	})
	_, err = Inspect(context.Background(), xxe, "", Options{})
	require.Error(t, err)
	assert.True(t, strings.Contains(err.Error(), "DTD"))
}

func TestXLSXOverflowingColumnRefDoesNotPanic(t *testing.T) {
	xlsxPath := writeZip(t, "wide.xlsx", map[string][]byte{
		"xl/workbook.xml":            []byte(`<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="S1" sheetId="1" r:id="rId1"/></sheets></workbook>`),
		"xl/_rels/workbook.xml.rels": []byte(`<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>`),
		"xl/worksheets/sheet1.xml":   []byte(`<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>ok</t></is></c><c r="ZZZZZZZZZZZZZZZZZZZZ1" t="inlineStr"><is><t>far</t></is></c></row></sheetData></worksheet>`),
	})
	res, err := Inspect(context.Background(), xlsxPath, "", Options{})
	require.NoError(t, err)
	require.Len(t, res.Table.Columns, 1)
	assert.Equal(t, "ok", res.Table.Columns[0].Name)
}

func TestColIndexFromRefClampsHugeRefs(t *testing.T) {
	idx, ok := colIndexFromRef("ZZZZZZZZZZZZZZZZZZZZ1")
	assert.True(t, ok)
	assert.GreaterOrEqual(t, idx, maxTableCols)
	idx, ok = colIndexFromRef("C7")
	assert.True(t, ok)
	assert.Equal(t, 2, idx)
}

func TestHTMLKeepsTextOutsideBlockTags(t *testing.T) {
	p := filepath.Join(t.TempDir(), "loose.html")
	raw := `<html><body>Intro <b>bold</b><br>second line<div>in div <a href="https://example.com">link</a></div><span>in span</span><p>para</p>tail</body></html>`
	require.NoError(t, os.WriteFile(p, []byte(raw), 0o644))

	res, err := Inspect(context.Background(), p, "text/html", Options{})
	require.NoError(t, err)
	var texts []string
	for _, b := range res.Blocks {
		texts = append(texts, strings.TrimSpace(runsPlainText(b.Runs)))
	}
	assert.Equal(t, []string{"Intro bold\nsecond line", "in div link", "in span", "para", "tail"}, texts)
}

func TestDOCXLastRenderedPageBreakIsIgnored(t *testing.T) {
	const w = `xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"`
	doc := `<?xml version="1.0"?><w:document ` + w + `><w:body>` +
		`<w:p><w:r><w:t>one</w:t></w:r></w:p>` +
		`<w:p><w:r><w:br w:type="page"/></w:r><w:r><w:lastRenderedPageBreak/><w:t>two</w:t></w:r></w:p>` +
		`</w:body></w:document>`
	p := writeZip(t, "pages.docx", map[string][]byte{"word/document.xml": []byte(doc)})
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	breaks := 0
	for _, b := range res.Blocks {
		if b.Type == "page_break" {
			breaks++
		}
	}
	assert.Equal(t, 1, breaks)
}

func TestExtractEmbeddedImageUsesPrivateContentKeyedDir(t *testing.T) {
	cache := t.TempDir()
	t.Setenv("XDG_CACHE_HOME", cache)

	a, err := extractEmbeddedImage("/docs/a.docx", "media/img.png", []byte("one"))
	require.NoError(t, err)
	b, err := extractEmbeddedImage("/docs/b.docx", "media/img.png", []byte("one"))
	require.NoError(t, err)
	c, err := extractEmbeddedImage("/docs/a.docx", "media/img.png", []byte("two"))
	require.NoError(t, err)
	assert.Equal(t, a, b)
	assert.NotEqual(t, a, c)
	assert.Equal(t, filepath.Join(cache, "dfiles", "preview-assets"), filepath.Dir(a))
}

func TestExtractEmbeddedImageRejectsSharedCacheDir(t *testing.T) {
	cache := t.TempDir()
	t.Setenv("XDG_CACHE_HOME", cache)
	dir := filepath.Join(cache, "dfiles", "preview-assets")
	require.NoError(t, os.MkdirAll(dir, 0o755))
	require.NoError(t, os.Chmod(dir, 0o755))

	_, err := extractEmbeddedImage("/docs/a.docx", "media/img.png", []byte("one"))
	assert.Error(t, err)
}

func TestPruneAssetDirDropsExpiredThenOldestOverCap(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	write := func(name string, size int, age time.Duration) {
		p := filepath.Join(dir, name)
		require.NoError(t, os.WriteFile(p, make([]byte, size), 0o600))
		require.NoError(t, os.Chtimes(p, now.Add(-age), now.Add(-age)))
	}
	write("expired.png", 10, 48*time.Hour)
	write("old.png", 40, 3*time.Hour)
	write("mid.png", 40, 2*time.Hour)
	write("new.png", 40, time.Hour)
	write(".tmp-123", 40, 0)

	pruneAssetDir(dir, now.Add(-24*time.Hour), 100)

	var left []string
	entries, err := os.ReadDir(dir)
	require.NoError(t, err)
	for _, e := range entries {
		left = append(left, e.Name())
	}
	assert.ElementsMatch(t, []string{".tmp-123", "mid.png", "new.png"}, left)
}

func TestMarkdownInlineEdgeCases(t *testing.T) {
	p := filepath.Join(t.TempDir(), "readme.md")
	md := "Call my_snake_case_func and **bold** *it* \\*lit\\* &amp; `a_b`.\n\n" +
		"[![build](https://img.shields.io/b.svg)](https://ci.example.org)\n"
	require.NoError(t, os.WriteFile(p, []byte(md), 0o644))

	res, err := Inspect(context.Background(), p, "text/markdown", Options{})
	require.NoError(t, err)
	require.Len(t, res.Blocks, 2)
	assert.Equal(t, "Call my_snake_case_func and bold it *lit* & a_b.", runsPlainText(res.Blocks[0].Runs))
	var bold, italic, code bool
	for _, r := range res.Blocks[0].Runs {
		bold = bold || (r.Bold && r.Text == "bold")
		italic = italic || (r.Italic && r.Text == "it")
		code = code || (r.Code && r.Text == "a_b")
		assert.False(t, r.Italic && strings.Contains(r.Text, "snake"))
	}
	assert.True(t, bold)
	assert.True(t, italic)
	assert.True(t, code)
	require.Len(t, res.Blocks[1].Runs, 1)
	assert.Equal(t, "[build]", res.Blocks[1].Runs[0].Text)
	assert.Equal(t, "https://ci.example.org", res.Blocks[1].Runs[0].Href)
}

func TestHTMLKeepsSpaceBetweenInlineElements(t *testing.T) {
	p := filepath.Join(t.TempDir(), "ws.html")
	raw := "<p>\n  <b>Hello</b> <i>world</i>\n</p><ul><li><b>Item</b> one</li></ul>"
	require.NoError(t, os.WriteFile(p, []byte(raw), 0o644))

	res, err := Inspect(context.Background(), p, "text/html", Options{})
	require.NoError(t, err)
	require.Len(t, res.Blocks, 2)
	assert.Equal(t, "Hello world", runsPlainText(res.Blocks[0].Runs))
	require.Len(t, res.Blocks[1].Items, 1)
	assert.Equal(t, "Item one", runsPlainText(res.Blocks[1].Items[0].Runs))
	assert.True(t, res.Blocks[1].Items[0].Runs[0].Bold)
}

func TestCSVQuotedHeaderWithBOM(t *testing.T) {
	p := filepath.Join(t.TempDir(), "bom.csv")
	require.NoError(t, os.WriteFile(p, []byte("\uFEFF\"Name\",\"Age\"\n\"Ana\",\"30\"\n"), 0o644))

	res, err := Inspect(context.Background(), p, "text/csv", Options{})
	require.NoError(t, err)
	assert.Equal(t, "Name", res.Table.Columns[0].Name)
	assert.Equal(t, [][]string{{"Ana", "30"}}, res.Table.Rows)
}

func TestTableHasMoreEndsAtScanCap(t *testing.T) {
	var sb strings.Builder
	sb.WriteString("n\n")
	for i := 0; i < maxScanRows+10; i++ {
		sb.WriteString("1\n")
	}
	p := filepath.Join(t.TempDir(), "big.csv")
	require.NoError(t, os.WriteFile(p, []byte(sb.String()), 0o644))

	res, err := Inspect(context.Background(), p, "text/csv", Options{Offset: maxScanRows - 5, Limit: 100})
	require.NoError(t, err)
	assert.Len(t, res.Table.Rows, 5)
	assert.False(t, res.Table.HasMore)
	assert.True(t, res.Truncated)

	res, err = Inspect(context.Background(), p, "text/csv", Options{Offset: 0, Limit: 100})
	require.NoError(t, err)
	assert.True(t, res.Table.HasMore)
}

func TestXLSXSheetAndSharedStringsOverEntryLimit(t *testing.T) {
	pad := "<!--" + strings.Repeat("x", maxZipEntry+1024) + "-->"
	xlsxPath := writeZip(t, "big.xlsx", map[string][]byte{
		"xl/workbook.xml":            []byte(`<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="S1" sheetId="1" r:id="rId1"/></sheets></workbook>`),
		"xl/_rels/workbook.xml.rels": []byte(`<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>`),
		"xl/sharedStrings.xml":       []byte(`<?xml version="1.0"?><sst>` + pad + `<si><t>Head</t></si><si><t>Value</t></si></sst>`),
		"xl/worksheets/sheet1.xml":   []byte(`<?xml version="1.0"?><worksheet>` + pad + `<sheetData><row r="1"><c r="A1" t="s"><v>0</v></c></row><row r="2"><c r="A2" t="s"><v>1</v></c></row></sheetData></worksheet>`),
	})
	res, err := Inspect(context.Background(), xlsxPath, "", Options{})
	require.NoError(t, err)
	assert.Equal(t, "Head", res.Table.Columns[0].Name)
	assert.Equal(t, [][]string{{"Value"}}, res.Table.Rows)
}

func TestStreamXMLRejectsDTD(t *testing.T) {
	p := writeZip(t, "dtd.zip", map[string][]byte{
		"a.xml": []byte(`<?xml version="1.0"?><!DOCTYPE a [<!ENTITY x "y">]><a>&x;</a>`),
	})
	sz, err := openSafeZip(p, 0)
	require.NoError(t, err)
	defer sz.Close()
	dec, file, err := sz.StreamXML("a.xml")
	require.NoError(t, err)
	defer file.Close()
	for {
		_, err = dec.Token()
		if err != nil {
			break
		}
	}
	require.Error(t, err)
	assert.Contains(t, err.Error(), "DTD")
}

func TestODSListsEverySheetAndFallsBackToFirst(t *testing.T) {
	content := `<?xml version="1.0"?><office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:spreadsheet>` +
		`<table:table table:name="First"><table:table-row><table:table-cell><text:p>H</text:p></table:table-cell></table:table-row><table:table-row><table:table-cell><text:p>a</text:p></table:table-cell></table:table-row></table:table>` +
		`<table:table table:name="Second"><table:table-row><table:table-cell><text:p>H2</text:p></table:table-cell></table:table-row><table:table-row><table:table-cell><text:p>b</text:p></table:table-cell></table:table-row></table:table>` +
		`</office:spreadsheet></office:body></office:document-content>`
	p := writeZip(t, "book.ods", map[string][]byte{"content.xml": []byte(content)})

	res, err := Inspect(context.Background(), p, "", Options{Sheet: 0})
	require.NoError(t, err)
	require.Len(t, res.Table.Sheets, 2)
	assert.Equal(t, "Second", res.Table.Sheets[1].Name)
	assert.Equal(t, [][]string{{"a"}}, res.Table.Rows)

	res, err = Inspect(context.Background(), p, "", Options{Sheet: 1})
	require.NoError(t, err)
	assert.Equal(t, [][]string{{"b"}}, res.Table.Rows)

	res, err = Inspect(context.Background(), p, "", Options{Sheet: 7})
	require.NoError(t, err)
	assert.Equal(t, 0, res.Table.ActiveSheet)
	assert.Equal(t, [][]string{{"a"}}, res.Table.Rows)
}

func TestImagesDoNotUseTheXMLBudget(t *testing.T) {
	p := writeZip(t, "deck.zip", map[string][]byte{
		"media/a.png": bytes.Repeat([]byte{1}, 4096),
		"slide.xml":   []byte(`<a/>`),
	})
	sz, err := openSafeZip(p, 1024)
	require.NoError(t, err)
	defer sz.Close()
	_, err = sz.ReadImage("media/a.png")
	require.NoError(t, err)
	_, err = sz.ReadXML("slide.xml")
	require.NoError(t, err)
}

func TestRTFBackslashNewlineAndTables(t *testing.T) {
	p := filepath.Join(t.TempDir(), "t.rtf")
	src := "{\\rtf1\\ansi Hello\\\nWorld\\\r\nAgain\\par\n" +
		"\\trowd Name\\cell Age\\cell\\row Bob\\cell 42\\cell\\row}"
	require.NoError(t, os.WriteFile(p, []byte(src), 0o644))
	res, err := Inspect(context.Background(), p, "application/rtf", Options{})
	require.NoError(t, err)
	var texts []string
	for _, b := range res.Blocks {
		texts = append(texts, strings.TrimSpace(runsPlainText(b.Runs)))
	}
	assert.Equal(t, []string{"Hello", "World", "Again", "Name\tAge", "Bob\t42"}, texts)
}

func TestDOCXTextBoxNotDuplicated(t *testing.T) {
	const ns = `xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" ` +
		`xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" ` +
		`xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" ` +
		`xmlns:v="urn:schemas-microsoft-com:vml"`
	box := `<w:txbxContent><w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Total</w:t></w:r></w:p></w:txbxContent>`
	doc := `<?xml version="1.0"?><w:document ` + ns + `><w:body><w:p>` +
		`<w:r><w:t xml:space="preserve">Sum: </w:t></w:r>` +
		`<w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><wps:txbx>` + box +
		`</wps:txbx></w:drawing></mc:Choice><mc:Fallback><w:pict><v:textbox>` + box +
		`</v:textbox></w:pict></mc:Fallback></mc:AlternateContent></w:r>` +
		`</w:p></w:body></w:document>`
	p := writeZip(t, "box.docx", map[string][]byte{"word/document.xml": []byte(doc)})
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	require.Len(t, res.Blocks, 1)
	assert.Equal(t, "Sum: \nTotal", runsPlainText(res.Blocks[0].Runs))
	for _, r := range res.Blocks[0].Runs {
		assert.False(t, r.Bold, "text box formatting leaked into %q", r.Text)
	}
}

func TestODTSkipsNotesAndAnnotations(t *testing.T) {
	const ns = `xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" ` +
		`xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" ` +
		`xmlns:dc="http://purl.org/dc/elements/1.1/"`
	content := `<?xml version="1.0"?><office:document-content ` + ns + `><office:body><office:text>` +
		`<text:p>See source.<text:note text:note-class="footnote"><text:note-citation>1</text:note-citation>` +
		`<text:note-body><text:p>Smith 2020</text:p></text:note-body></text:note></text:p>` +
		`<text:p>Body<office:annotation><dc:creator>John</dc:creator><dc:date>2024-05-01T10:22:00</dc:date>` +
		`<text:p>comment text</text:p></office:annotation> text</text:p>` +
		`</office:text></office:body></office:document-content>`
	p := writeZip(t, "notes.odt", map[string][]byte{"content.xml": []byte(content)})
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	var texts []string
	for _, b := range res.Blocks {
		texts = append(texts, runsPlainText(b.Runs))
	}
	assert.Equal(t, []string{"See source.", "Body text"}, texts)
}

func warningCodes(ws []Warning) []string {
	var codes []string
	for _, w := range ws {
		codes = append(codes, w.Code)
	}
	return codes
}

func TestRTFTruncationIsReported(t *testing.T) {
	p := filepath.Join(t.TempDir(), "big.rtf")
	body := strings.Repeat("word ", maxDocBytes/5+10)
	require.NoError(t, os.WriteFile(p, []byte("{\\rtf1\\ansi "+body+"}"), 0o644))
	res, err := Inspect(context.Background(), p, "application/rtf", Options{})
	require.NoError(t, err)
	assert.True(t, res.Truncated)
	assert.Equal(t, []string{"input_truncated"}, warningCodes(res.Warnings))
}

func TestODTBlockCapIsReported(t *testing.T) {
	const ns = `xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" ` +
		`xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"`
	content := `<?xml version="1.0"?><office:document-content ` + ns + `><office:body><office:text>` +
		strings.Repeat(`<text:p>line</text:p>`, maxBlocks+1) +
		`</office:text></office:body></office:document-content>`
	p := writeZip(t, "long.odt", map[string][]byte{"content.xml": []byte(content)})
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	assert.True(t, res.Truncated)
	assert.Equal(t, []string{"blocks_capped"}, warningCodes(res.Warnings))
}

func TestODSCellsSkipAnnotations(t *testing.T) {
	content := `<?xml version="1.0"?><office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><office:body><office:spreadsheet>` +
		`<table:table table:name="S"><table:table-row><table:table-cell><text:p>H</text:p></table:table-cell></table:table-row>` +
		`<table:table-row><table:table-cell><office:annotation><dc:creator>John</dc:creator><dc:date>2024-05-01T10:22:00</dc:date>` +
		`<text:p>check this</text:p></office:annotation><text:p>42</text:p></table:table-cell></table:table-row></table:table>` +
		`</office:spreadsheet></office:body></office:document-content>`
	p := writeZip(t, "notes.ods", map[string][]byte{"content.xml": []byte(content)})
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	assert.Equal(t, [][]string{{"42"}}, res.Table.Rows)
}

func TestXLSXSkipsPhoneticRuns(t *testing.T) {
	const ns = `xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"`
	entries := map[string][]byte{
		"xl/workbook.xml": []byte(`<?xml version="1.0"?><workbook ` + ns +
			` xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">` +
			`<sheets><sheet name="S" sheetId="1" r:id="rId1"/></sheets></workbook>`),
		"xl/_rels/workbook.xml.rels": []byte(`<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">` +
			`<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>`),
		"xl/sharedStrings.xml": []byte(`<?xml version="1.0"?><sst ` + ns + `><si><t>都市</t></si>` +
			`<si><t>東京</t><rPh sb="0" eb="2"><t>トウキョウ</t></rPh><phoneticPr fontId="1"/></si></sst>`),
		"xl/worksheets/sheet1.xml": []byte(`<?xml version="1.0"?><worksheet ` + ns + `><sheetData>` +
			`<row r="1"><c r="A1" t="s"><v>0</v></c></row>` +
			`<row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2" t="inlineStr"><is><t>大阪</t><rPh sb="0" eb="2"><t>オオサカ</t></rPh></is></c></row>` +
			`</sheetData></worksheet>`),
	}
	p := writeZip(t, "jp.xlsx", entries)
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	require.Len(t, res.Table.Rows, 1)
	assert.Equal(t, "東京", res.Table.Rows[0][0])
	assert.Equal(t, "大阪", res.Table.Rows[0][1])
}

func TestCSVStrayQuoteIsBounded(t *testing.T) {
	p := filepath.Join(t.TempDir(), "songs.tsv")
	var sb strings.Builder
	sb.WriteString("artist\tsong\n\"Weird Al\" Yankovic\tEat It\n")
	line := strings.Repeat("x", 1023) + "\n"
	for sb.Len() < maxCSVScanBytes+64*1024 {
		sb.WriteString(line)
	}
	require.NoError(t, os.WriteFile(p, []byte(sb.String()), 0o644))
	res, err := Inspect(context.Background(), p, "text/tab-separated-values", Options{})
	require.NoError(t, err)
	assert.True(t, res.Truncated)
	for _, row := range res.Table.Rows {
		for _, cell := range row {
			assert.LessOrEqual(t, len(cell), maxCellBytes+len("…"))
		}
	}
}

func TestNestedListItemsCarryTheirOwnNumbering(t *testing.T) {
	dir := t.TempDir()
	md := filepath.Join(dir, "l.md")
	require.NoError(t, os.WriteFile(md, []byte("3. a\n   - x\n   - y\n4. b\n"), 0o644))
	res, err := Inspect(context.Background(), md, "text/markdown", Options{})
	require.NoError(t, err)
	require.Len(t, res.Blocks, 1)
	type it struct {
		ordered bool
		number  int
		depth   int
	}
	var got []it
	for _, i := range res.Blocks[0].Items {
		got = append(got, it{i.Ordered, i.Number, i.Depth})
	}
	assert.Equal(t, []it{{true, 3, 0}, {false, 0, 1}, {false, 0, 1}, {true, 4, 0}}, got)

	html := filepath.Join(dir, "l.html")
	require.NoError(t, os.WriteFile(html, []byte(`<ol><li>a<ul><li>x</li><li>y</li></ul></li><li>b</li></ol>`), 0o644))
	res, err = Inspect(context.Background(), html, "text/html", Options{})
	require.NoError(t, err)
	require.Len(t, res.Blocks, 1)
	got = nil
	for _, i := range res.Blocks[0].Items {
		got = append(got, it{i.Ordered, i.Number, i.Depth})
	}
	assert.Equal(t, []it{{true, 1, 0}, {false, 0, 1}, {false, 0, 1}, {true, 2, 0}}, got)
}

func TestWarningsCarryCount(t *testing.T) {
	p := filepath.Join(t.TempDir(), "r.md")
	require.NoError(t, os.WriteFile(p, []byte("![a](https://x/a.png) ![b](https://x/b.png)\n"), 0o644))
	res, err := Inspect(context.Background(), p, "text/markdown", Options{})
	require.NoError(t, err)
	require.NotEmpty(t, res.Warnings)
	assert.Equal(t, "remote_image_blocked", res.Warnings[0].Code)
	assert.Equal(t, 2, res.Warnings[0].Count)
}

func TestXLSXClipsCellsHeadersAndCapsPageBytes(t *testing.T) {
	const ns = `xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"`
	big := strings.Repeat("a", maxCellBytes*4)
	var cells strings.Builder
	for c := 0; c < maxTableCols; c++ {
		cells.WriteString(`<c t="s"><v>0</v></c>`)
	}
	var rowsXML strings.Builder
	for r := 1; r <= 12; r++ {
		rowsXML.WriteString(`<row>`)
		rowsXML.WriteString(cells.String())
		rowsXML.WriteString(`</row>`)
	}
	entries := map[string][]byte{
		"xl/workbook.xml": []byte(`<?xml version="1.0"?><workbook ` + ns +
			` xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">` +
			`<sheets><sheet name="Big" sheetId="1" r:id="rId1"/></sheets></workbook>`),
		"xl/_rels/workbook.xml.rels": []byte(`<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">` +
			`<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>`),
		"xl/sharedStrings.xml":     []byte(`<?xml version="1.0"?><sst ` + ns + `><si><t>` + big + `</t></si></sst>`),
		"xl/worksheets/sheet1.xml": []byte(`<?xml version="1.0"?><worksheet ` + ns + `><sheetData>` + rowsXML.String() + `</sheetData></worksheet>`),
	}
	p := writeZip(t, "bomb.xlsx", entries)
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	require.NotNil(t, res.Table)
	assert.True(t, res.Truncated)
	assert.True(t, res.Table.HasMore)
	assert.Equal(t, 11, res.Table.TotalRows)
	assert.Greater(t, len(res.Table.Rows), 0)
	assert.Less(t, len(res.Table.Rows), 11)
	for _, col := range res.Table.Columns {
		assert.LessOrEqual(t, len(col.Name), maxCellBytes+len("…"))
	}
	totalBytes := 0
	for _, row := range res.Table.Rows {
		for _, cell := range row {
			assert.LessOrEqual(t, len(cell), maxCellBytes+len("…"))
			totalBytes += len(cell)
		}
	}
	assert.LessOrEqual(t, totalBytes, maxTablePageBytes)

	next, err := Inspect(context.Background(), p, "", Options{Offset: len(res.Table.Rows)})
	require.NoError(t, err)
	assert.Equal(t, len(res.Table.Rows), next.Table.RowOffset)
	assert.NotEmpty(t, next.Table.Rows)
}

func TestODSClipsCellsHeadersAndCapsPageBytes(t *testing.T) {
	big := strings.Repeat("b", maxCellBytes*4)
	content := `<?xml version="1.0"?><office:document-content ` +
		`xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" ` +
		`xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" ` +
		`xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:spreadsheet>` +
		`<table:table table:name="Big">` +
		`<table:table-row table:number-rows-repeated="12"><table:table-cell table:number-columns-repeated="256"><text:p>` + big + `</text:p></table:table-cell></table:table-row>` +
		`</table:table></office:spreadsheet></office:body></office:document-content>`
	p := writeZip(t, "bomb.ods", map[string][]byte{"content.xml": []byte(content)})
	res, err := Inspect(context.Background(), p, "", Options{})
	require.NoError(t, err)
	require.NotNil(t, res.Table)
	assert.True(t, res.Truncated)
	assert.True(t, res.Table.HasMore)
	assert.Equal(t, 11, res.Table.TotalRows)
	assert.Greater(t, len(res.Table.Rows), 0)
	assert.Less(t, len(res.Table.Rows), 11)
	for _, col := range res.Table.Columns {
		assert.LessOrEqual(t, len(col.Name), maxCellBytes+len("…"))
	}
	totalBytes := 0
	for _, row := range res.Table.Rows {
		for _, cell := range row {
			assert.LessOrEqual(t, len(cell), maxCellBytes+len("…"))
			totalBytes += len(cell)
		}
	}
	assert.LessOrEqual(t, totalBytes, maxTablePageBytes)
}

func TestODSZipBudgetSetsScanCappedAndPropagatesErrors(t *testing.T) {
	const ns = `xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" ` +
		`xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" ` +
		`xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"`
	row := `<table:table-row><table:table-cell><text:p>value-0123456789</text:p></table:table-cell></table:table-row>`
	content := `<?xml version="1.0"?><office:document-content ` + ns + `><office:body><office:spreadsheet>` +
		`<table:table table:name="First">` + strings.Repeat(row, 40) + `</table:table>` +
		`<table:table table:name="Second">` + row + `</table:table>` +
		`</office:spreadsheet></office:body></office:document-content>`
	p := writeZip(t, "budget.ods", map[string][]byte{"content.xml": []byte(content)})

	sz, err := openSafeZip(p, 1024)
	require.NoError(t, err)
	defer sz.Close()
	names, _, _, _, _, _, scanCapped, err := streamODS(context.Background(), sz, 0, 0, 500)
	require.NoError(t, err)
	assert.True(t, scanCapped)
	assert.Equal(t, []string{"First"}, names)

	szSkip, err := openSafeZip(p, 1024)
	require.NoError(t, err)
	defer szSkip.Close()
	_, _, _, _, _, _, skipCapped, err := streamODS(context.Background(), szSkip, 1, 0, 500)
	require.NoError(t, err)
	assert.True(t, skipCapped)

	dtd := `<?xml version="1.0"?><!DOCTYPE foo [<!ENTITY x "y">]><office:document-content ` + ns + `><office:body><office:spreadsheet>` +
		`<table:table table:name="First">` + row + `</table:table></office:spreadsheet></office:body></office:document-content>`
	pDTD := writeZip(t, "dtd.ods", map[string][]byte{"content.xml": []byte(dtd)})
	_, err = Inspect(context.Background(), pDTD, "", Options{})
	assert.Error(t, err)
}

func TestRTFSurrogatePairsAndLoneSurrogates(t *testing.T) {
	p := filepath.Join(t.TempDir(), "emoji.rtf")
	rtf := `{\rtf1\ansi Hi \u-10179?\u-8704? and \u-10179?x and \u-8704? {\u-10179?} end}`
	require.NoError(t, os.WriteFile(p, []byte(rtf), 0o644))
	res, err := Inspect(context.Background(), p, "application/rtf", Options{})
	require.NoError(t, err)
	require.Len(t, res.Blocks, 1)
	assert.Equal(t, "Hi 😀 and \uFFFDx and \uFFFD \uFFFD end", runsPlainText(res.Blocks[0].Runs))
}
