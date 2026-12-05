package previewdoc

import (
	"archive/zip"
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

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
