package previewdoc

import (
	"bufio"
	"context"
	stdcsv "encoding/csv"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"path/filepath"
	"strconv"
	"strings"
	"unicode/utf8"

	"golang.org/x/text/transform"
)

const (
	maxScanRows      = 50000
	maxSharedStrings = 200000
)

func inspectCSV(ctx context.Context, path string, opts Options) (Result, error) {
	f, info, err := openRegular(path)
	if err != nil {
		return Result{}, err
	}
	defer f.Close()

	legacy, err := delimitedDecoder(f, maxCSVScanBytes)
	if err != nil {
		return Result{}, err
	}
	// A stray quote or a file with no newlines is buffered as one record.
	limited := &io.LimitedReader{R: f, N: maxCSVScanBytes}
	byteCapped := func() bool { return limited.N <= 0 && info.Size() > maxCSVScanBytes }
	var text io.Reader = limited
	if legacy != nil {
		text = transform.NewReader(limited, legacy)
	}
	br := bufio.NewReaderSize(text, 32*1024)
	if bom, _ := br.Peek(3); string(bom) == "\uFEFF" {
		_, _ = br.Discard(3)
	}
	delim := detectCSVDelim(path, br)
	r := stdcsv.NewReader(br)
	r.Comma = delim
	r.FieldsPerRecord = -1
	r.LazyQuotes = true

	headerRow, err := r.Read()
	if err != nil && byteCapped() && len(headerRow) > 0 {
		err = nil
	}
	if err != nil {
		if errors.Is(err, io.EOF) {
			return Result{
				Kind:         "table",
				Size:         info.Size(),
				SourceToggle: true,
				Table:        &TableData{Delimiter: string(delim), Columns: []ColumnInfo{}, Rows: [][]string{}},
			}, nil
		}
		return Result{}, err
	}
	colCapped := false
	if len(headerRow) > maxTableCols {
		headerRow = headerRow[:maxTableCols]
		colCapped = true
	}

	cols := make([]ColumnInfo, len(headerRow))
	numHits := make([]int, len(headerRow))
	nonEmpty := make([]int, len(headerRow))
	for i, h := range headerRow {
		cols[i] = ColumnInfo{Index: i, Name: strings.TrimSpace(clipCell(h))}
	}

	rowOffset, rowLimit := normalizeTableWindow(opts)
	var rows [][]string
	var totalRows, pageBytes int
	var hasMore, pageFull, scanCapped bool

	for {
		if ctx.Err() != nil {
			return Result{}, ctx.Err()
		}
		rec, err := r.Read()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			if byteCapped() {
				scanCapped = true
				break
			}
			return Result{}, err
		}
		if len(rec) > len(cols) && len(cols) < maxTableCols {
			target := len(rec)
			if target > maxTableCols {
				target = maxTableCols
				colCapped = true
			}
			for i := len(cols); i < target; i++ {
				cols = append(cols, ColumnInfo{Index: i})
				numHits = append(numHits, 0)
				nonEmpty = append(nonEmpty, 0)
			}
		}
		if len(rec) > maxTableCols {
			rec = rec[:maxTableCols]
			colCapped = true
		}
		if totalRows < 64 {
			for i, v := range rec {
				if strings.TrimSpace(v) == "" {
					continue
				}
				nonEmpty[i]++
				if isFiniteNumber(v) {
					numHits[i]++
				}
			}
		}
		if totalRows >= rowOffset && !pageFull && len(rows) < rowLimit {
			norm := make([]string, len(cols))
			for i, v := range rec {
				norm[i] = clipCell(v)
			}
			appendTableRow(&rows, &pageBytes, &pageFull, &hasMore, totalRows, rowOffset, rowLimit, norm)
		} else if totalRows >= rowOffset {
			hasMore = true
		}
		totalRows++
		if totalRows >= maxScanRows {
			scanCapped = true
			break
		}
	}
	if byteCapped() {
		scanCapped = true
	}
	finalizeTable(cols, rows, numHits, nonEmpty)
	name := strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
	return Result{
		Kind:         "table",
		Size:         info.Size(),
		Truncated:    hasMore || colCapped || scanCapped,
		SourceToggle: true,
		Outline:      []OutlineItem{{ID: "sheet-0", Title: name, Target: 0}},
		Table: &TableData{
			Sheets:      []SheetInfo{{Index: 0, Name: name, Rows: totalRows, Columns: len(cols)}},
			ActiveSheet: 0,
			Delimiter:   string(delim),
			Columns:     cols,
			Rows:        rows,
			RowOffset:   rowOffset,
			TotalRows:   totalRows,
			HasMore:     hasMore,
			ScanCapped:  scanCapped,
		},
	}, nil
}

// clipCell bounds a cell to maxCellBytes without splitting a UTF-8 sequence.
func clipCell(v string) string {
	if len(v) <= maxCellBytes {
		return v
	}
	cut := maxCellBytes
	for cut > 0 && !utf8.RuneStart(v[cut]) {
		cut--
	}
	return v[:cut] + "…"
}

func rowByteSize(vals []string) int {
	n := 0
	for _, v := range vals {
		n += len(v)
	}
	return n
}

func appendTableRow(rows *[][]string, pageBytes *int, pageFull *bool, hasMore *bool, totalRows, rowOffset, rowLimit int, norm []string) {
	if totalRows < rowOffset {
		return
	}
	if *pageFull || len(*rows) >= rowLimit {
		*hasMore = true
		return
	}
	rb := rowByteSize(norm)
	if len(*rows) > 0 && *pageBytes+rb > maxTablePageBytes {
		*pageFull = true
		*hasMore = true
		return
	}
	*rows = append(*rows, norm)
	*pageBytes += rb
}

func detectCSVDelim(p string, br *bufio.Reader) rune {
	if strings.EqualFold(filepath.Ext(p), ".tsv") {
		return '\t'
	}
	peek, _ := br.Peek(4096)
	line := string(peek)
	if nl := strings.IndexByte(line, '\n'); nl >= 0 {
		line = line[:nl]
	}
	counts := map[rune]int{',': 0, ';': 0, '\t': 0}
	inQ := false
	for _, r := range line {
		if r == '"' {
			inQ = !inQ
			continue
		}
		if !inQ {
			if _, ok := counts[r]; ok {
				counts[r]++
			}
		}
	}
	best := ','
	bestN := counts[',']
	for _, c := range []rune{'\t', ';'} {
		if counts[c] > bestN {
			best = c
			bestN = counts[c]
		}
	}
	return best
}

func inspectXLSX(ctx context.Context, p string, opts Options) (Result, error) {
	sz, err := openSafeZip(p, maxZipUncomp)
	if err != nil {
		return Result{}, err
	}
	defer sz.Close()

	wbXML, err := sz.ReadXML("xl/workbook.xml")
	if err != nil {
		return Result{}, fmt.Errorf("missing xl/workbook.xml: %w", err)
	}
	rels := parseRels(sz, "xl/_rels/workbook.xml.rels")
	dec, err := newSafeXMLDecoder(wbXML)
	if err != nil {
		return Result{}, err
	}
	type sheetDef struct{ name, target string }
	var defs []sheetDef
	var date1904 bool
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if ok && se.Name.Local == "workbookPr" {
			v := xmlAttr(se, "date1904")
			date1904 = v == "1" || strings.EqualFold(v, "true")
		}
		if !ok || se.Name.Local != "sheet" {
			continue
		}
		if rel, ok := rels[xmlRelID(se)]; ok && rel.Target != "" {
			defs = append(defs, sheetDef{name: xmlAttr(se, "name"), target: resolveZipRel("xl/workbook.xml", rel.Target)})
		}
	}
	if len(defs) == 0 {
		return Result{}, errors.New("workbook has no sheets")
	}

	active := opts.Sheet
	if active < 0 || active >= len(defs) {
		active = 0
	}
	cells := &xlsxCells{shared: parseXLSXSharedStrings(sz), formats: parseXLSXFormats(sz), date1904: date1904}
	sheetDec, sheetFile, err := sz.StreamXML(defs[active].target)
	if err != nil {
		return Result{}, err
	}
	defer sheetFile.Close()

	rowOffset, rowLimit := normalizeTableWindow(opts)
	cols, rows, totalRows, hasMore, colCapped, scanCapped, err := parseXLSXSheet(ctx, sheetDec, cells, rowOffset, rowLimit)
	if err != nil {
		return Result{}, err
	}

	sheets := make([]SheetInfo, len(defs))
	outline := make([]OutlineItem, len(defs))
	for i, d := range defs {
		si := SheetInfo{Index: i, Name: d.name}
		if i == active {
			si.Rows = totalRows
			si.Columns = len(cols)
		}
		sheets[i] = si
		outline[i] = OutlineItem{ID: fmt.Sprintf("sheet-%d", i), Title: d.name, Target: i}
	}

	return Result{
		Kind:      "table",
		Size:      sz.fileSize,
		Truncated: hasMore || colCapped || scanCapped,
		Outline:   outline,
		Table: &TableData{
			Sheets:      sheets,
			ActiveSheet: active,
			Columns:     cols,
			Rows:        rows,
			RowOffset:   rowOffset,
			TotalRows:   totalRows,
			HasMore:     hasMore,
			ScanCapped:  scanCapped,
		},
	}, nil
}

func parseXLSXSharedStrings(sz *safeZip) []string {
	dec, file, err := sz.StreamXML("xl/sharedStrings.xml")
	if err != nil {
		return nil
	}
	defer file.Close()
	var out []string
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		se, ok := tok.(xml.StartElement)
		if !ok || se.Name.Local != "si" {
			continue
		}
		if len(out) >= maxSharedStrings {
			break
		}
		var sb strings.Builder
		depth, inT := 1, false
		for depth > 0 {
			t, err := dec.Token()
			if err != nil {
				break
			}
			switch v := t.(type) {
			case xml.StartElement:
				if v.Name.Local == "rPh" {
					// Phonetic guide for IME-typed text, not cell content.
					_ = skipElement(dec)
					continue
				}
				depth++
				if v.Name.Local == "t" {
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
		out = append(out, clipCell(sb.String()))
	}
	return out
}

func parseXLSXSheet(ctx context.Context, dec *xml.Decoder, cells *xlsxCells, rowOffset, rowLimit int) (
	cols []ColumnInfo, rows [][]string, totalRows int, hasMore, colCapped, scanCapped bool, err error,
) {
	var headerSet, pageFull bool
	var pageBytes int
	var numHits, nonEmpty []int
	ensureCols := func(n int) {
		if n > maxTableCols {
			n = maxTableCols
			colCapped = true
		}
		for len(cols) < n {
			idx := len(cols)
			cols = append(cols, ColumnInfo{Index: idx})
			numHits = append(numHits, 0)
			nonEmpty = append(nonEmpty, 0)
		}
	}
	for {
		if ctx.Err() != nil {
			return nil, nil, 0, false, false, false, ctx.Err()
		}
		tok, err := dec.Token()
		if errors.Is(err, io.EOF) {
			break
		}
		if errors.Is(err, errZipBudget) {
			scanCapped = true
			break
		}
		if err != nil {
			return nil, nil, 0, false, false, false, err
		}
		se, ok := tok.(xml.StartElement)
		if !ok || se.Name.Local != "row" {
			continue
		}
		vals, nCols, rCap, rowErr := parseXLSXRow(dec, cells)
		if errors.Is(rowErr, errZipBudget) {
			scanCapped = true
			break
		}
		if rowErr != nil {
			return nil, nil, 0, false, false, false, rowErr
		}
		if rCap {
			colCapped = true
		}
		if nCols == 0 {
			continue
		}
		ensureCols(nCols)
		if !headerSet {
			headerSet = true
			for i := 0; i < len(vals) && i < len(cols); i++ {
				if lbl := strings.TrimSpace(clipCell(vals[i])); lbl != "" {
					cols[i].Name = lbl
				}
			}
			continue
		}
		if totalRows < 64 {
			for i := 0; i < len(vals) && i < len(cols); i++ {
				if strings.TrimSpace(vals[i]) == "" {
					continue
				}
				nonEmpty[i]++
				if isFiniteNumber(vals[i]) {
					numHits[i]++
				}
			}
		}
		if totalRows >= rowOffset && !pageFull && len(rows) < rowLimit {
			norm := make([]string, len(cols))
			copy(norm, vals)
			appendTableRow(&rows, &pageBytes, &pageFull, &hasMore, totalRows, rowOffset, rowLimit, norm)
		} else if totalRows >= rowOffset {
			hasMore = true
		}
		totalRows++
		if totalRows >= maxScanRows {
			scanCapped = true
			break
		}
	}
	finalizeTable(cols, rows, numHits, nonEmpty)
	return cols, rows, totalRows, hasMore, colCapped, scanCapped, nil
}

func parseXLSXRow(dec *xml.Decoder, cells *xlsxCells) ([]string, int, bool, error) {
	var vals []string
	var capped bool
	nextCol, depth := 0, 1
	for depth > 0 {
		tok, err := dec.Token()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, 0, false, err
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			if v.Name.Local == "c" {
				colIdx := nextCol
				if parsed, ok := colIndexFromRef(xmlAttr(v, "r")); ok {
					colIdx = parsed
				}
				nextCol = colIdx + 1
				rawVal, cellErr := parseXLSXCell(dec, xmlAttr(v, "t"), xmlAttr(v, "s"), cells)
				if cellErr != nil {
					return nil, 0, false, cellErr
				}
				val := clipCell(rawVal)
				depth--
				if colIdx < 0 {
					continue
				}
				if colIdx >= maxTableCols {
					capped = true
					continue
				}
				if colIdx >= len(vals) {
					g := make([]string, colIdx+1)
					copy(g, vals)
					vals = g
				}
				vals[colIdx] = val
			}
		case xml.EndElement:
			depth--
		}
	}
	for len(vals) > 0 && vals[len(vals)-1] == "" {
		vals = vals[:len(vals)-1]
	}
	return vals, len(vals), capped, nil
}

func parseXLSXCell(dec *xml.Decoder, cellType, style string, cells *xlsxCells) (string, error) {
	var valBuf, inlBuf strings.Builder
	inV, inT, depth := false, false, 1
	for depth > 0 {
		tok, err := dec.Token()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return "", err
		}
		switch v := tok.(type) {
		case xml.StartElement:
			if v.Name.Local == "rPh" {
				if err := skipElement(dec); err != nil {
					return "", err
				}
				continue
			}
			depth++
			switch v.Name.Local {
			case "v":
				inV = true
			case "t":
				inT = true
			}
		case xml.CharData:
			if inV {
				valBuf.Write(v)
			} else if inT {
				inlBuf.Write(v)
			}
		case xml.EndElement:
			switch v.Name.Local {
			case "v":
				inV = false
			case "t":
				inT = false
			}
			depth--
		}
	}
	switch cellType {
	case "inlineStr":
		return inlBuf.String(), nil
	case "s":
		if idx, err := strconv.Atoi(strings.TrimSpace(valBuf.String())); err == nil && idx >= 0 && idx < len(cells.shared) {
			return cells.shared[idx], nil
		}
		return "", nil
	case "b":
		if strings.TrimSpace(valBuf.String()) == "1" {
			return "TRUE", nil
		}
		return "FALSE", nil
	case "", "n":
		return cells.number(valBuf.String(), style), nil
	default:
		return valBuf.String(), nil
	}
}

func colIndexFromRef(ref string) (int, bool) {
	col, seen := 0, false
	for i := 0; i < len(ref); i++ {
		c := ref[i]
		if c >= 'A' && c <= 'Z' {
			col = col*26 + int(c-'A'+1)
			seen = true
		} else if c >= 'a' && c <= 'z' {
			col = col*26 + int(c-'a'+1)
			seen = true
		} else {
			break
		}
		if col > maxTableCols {
			col = maxTableCols + 1
		}
	}
	return col - 1, seen
}

func inspectODS(ctx context.Context, p string, opts Options) (Result, error) {
	sz, err := openSafeZip(p, maxZipUncomp)
	if err != nil {
		return Result{}, err
	}
	defer sz.Close()
	active := max(opts.Sheet, 0)
	rowOffset, rowLimit := normalizeTableWindow(opts)
	names, cols, rows, totalRows, hasMore, colCapped, scanCapped, err := streamODS(ctx, sz, active, rowOffset, rowLimit)
	if err == nil && !scanCapped && active >= len(names) && len(names) > 0 {
		active = 0
		names, cols, rows, totalRows, hasMore, colCapped, scanCapped, err = streamODS(ctx, sz, active, rowOffset, rowLimit)
	}
	if err != nil {
		return Result{}, err
	}
	if len(names) == 0 {
		return Result{}, errors.New("ODS contains no sheets")
	}
	sheets := make([]SheetInfo, len(names))
	outline := make([]OutlineItem, len(names))
	for i, name := range names {
		si := SheetInfo{Index: i, Name: name}
		if i == active {
			si.Rows = totalRows
			si.Columns = len(cols)
		}
		sheets[i] = si
		outline[i] = OutlineItem{ID: fmt.Sprintf("sheet-%d", i), Title: name, Target: i}
	}
	return Result{
		Kind:      "table",
		Size:      sz.fileSize,
		Truncated: hasMore || colCapped || scanCapped,
		Outline:   outline,
		Table: &TableData{
			Sheets:      sheets,
			ActiveSheet: active,
			Columns:     cols,
			Rows:        rows,
			RowOffset:   rowOffset,
			TotalRows:   totalRows,
			HasMore:     hasMore,
			ScanCapped:  scanCapped,
		},
	}, nil
}

func streamODS(ctx context.Context, sz *safeZip, targetIdx, rowOffset, rowLimit int) (
	names []string, cols []ColumnInfo, rows [][]string, totalRows int, hasMore, colCapped, scanCapped bool, err error,
) {
	dec, file, err := sz.StreamXML("content.xml")
	if err != nil {
		return nil, nil, nil, 0, false, false, false, fmt.Errorf("missing content.xml: %w", err)
	}
	defer file.Close()
	for {
		if ctx.Err() != nil {
			return nil, nil, nil, 0, false, false, false, ctx.Err()
		}
		tok, tokErr := dec.Token()
		if errors.Is(tokErr, io.EOF) {
			break
		}
		if errors.Is(tokErr, errZipBudget) {
			scanCapped = true
			break
		}
		if tokErr != nil {
			return nil, nil, nil, 0, false, false, false, tokErr
		}
		se, ok := tok.(xml.StartElement)
		if !ok || se.Name.Local != "table" {
			continue
		}
		names = append(names, xmlAttr(se, "name"))
		if len(names)-1 != targetIdx {
			if skipErr := skipElement(dec); skipErr != nil {
				if errors.Is(skipErr, errZipBudget) {
					scanCapped = true
					break
				}
				return nil, nil, nil, 0, false, false, false, skipErr
			}
			continue
		}
		var tableCapped bool
		cols, rows, totalRows, hasMore, colCapped, tableCapped, err = parseODSTable(ctx, dec, rowOffset, rowLimit)
		if err != nil {
			return nil, nil, nil, 0, false, false, false, err
		}
		if tableCapped {
			scanCapped = true
		}
	}
	return names, cols, rows, totalRows, hasMore, colCapped, scanCapped, nil
}

func parseODSTable(ctx context.Context, dec *xml.Decoder, rowOffset, rowLimit int) (
	cols []ColumnInfo, rows [][]string, totalRows int, hasMore, colCapped, scanCapped bool, err error,
) {
	var headerSet, pageFull bool
	var pageBytes int
	var numHits, nonEmpty []int
	ensureCols := func(n int) {
		if n > maxTableCols {
			n = maxTableCols
			colCapped = true
		}
		for len(cols) < n {
			idx := len(cols)
			cols = append(cols, ColumnInfo{Index: idx})
			numHits = append(numHits, 0)
			nonEmpty = append(nonEmpty, 0)
		}
	}
	depth := 1
	for depth > 0 && !scanCapped {
		if ctx.Err() != nil {
			return nil, nil, 0, false, false, false, ctx.Err()
		}
		tok, tokErr := dec.Token()
		if errors.Is(tokErr, io.EOF) {
			break
		}
		if errors.Is(tokErr, errZipBudget) {
			scanCapped = true
			break
		}
		if tokErr != nil {
			return nil, nil, 0, false, false, false, tokErr
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			if v.Name.Local == "table-row" {
				rep, _ := strconv.Atoi(xmlAttr(v, "number-rows-repeated"))
				if rep <= 0 {
					rep = 1
				}
				vals, rCap, rowErr := parseODSRow(dec)
				if errors.Is(rowErr, errZipBudget) {
					scanCapped = true
					break
				}
				if rowErr != nil {
					return nil, nil, 0, false, false, false, rowErr
				}
				depth--
				if rCap {
					colCapped = true
				}
				if len(vals) == 0 {
					continue
				}
				if rep > 256 {
					rep = 256
				}
				ensureCols(len(vals))
				for r := 0; r < rep; r++ {
					if !headerSet {
						headerSet = true
						for i := 0; i < len(vals) && i < len(cols); i++ {
							if lbl := strings.TrimSpace(clipCell(vals[i])); lbl != "" {
								cols[i].Name = lbl
							}
						}
						continue
					}
					if totalRows < 64 {
						for i := 0; i < len(vals) && i < len(cols); i++ {
							if strings.TrimSpace(vals[i]) == "" {
								continue
							}
							nonEmpty[i]++
							if isFiniteNumber(vals[i]) {
								numHits[i]++
							}
						}
					}
					if totalRows >= rowOffset && !pageFull && len(rows) < rowLimit {
						norm := make([]string, len(cols))
						copy(norm, vals)
						appendTableRow(&rows, &pageBytes, &pageFull, &hasMore, totalRows, rowOffset, rowLimit, norm)
					} else if totalRows >= rowOffset {
						hasMore = true
					}
					totalRows++
					if totalRows >= maxScanRows {
						scanCapped = true
						break
					}
				}
			}
		case xml.EndElement:
			depth--
		}
	}
	for depth > 0 {
		tok, tokErr := dec.Token()
		if errors.Is(tokErr, io.EOF) {
			break
		}
		if errors.Is(tokErr, errZipBudget) {
			scanCapped = true
			break
		}
		if tokErr != nil {
			return nil, nil, 0, false, false, false, tokErr
		}
		switch tok.(type) {
		case xml.StartElement:
			depth++
		case xml.EndElement:
			depth--
		}
	}
	finalizeTable(cols, rows, numHits, nonEmpty)
	return cols, rows, totalRows, hasMore, colCapped, scanCapped, nil
}

func parseODSRow(dec *xml.Decoder) ([]string, bool, error) {
	var vals []string
	var capped bool
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, false, err
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			if v.Name.Local == "table-cell" || v.Name.Local == "covered-table-cell" {
				rep, _ := strconv.Atoi(xmlAttr(v, "number-columns-repeated"))
				if rep <= 0 {
					rep = 1
				}
				rawTxt, cellErr := parseODSCell(dec)
				if cellErr != nil {
					return nil, false, cellErr
				}
				txt := clipCell(rawTxt)
				depth--
				if txt == "" && rep > maxTableCols {
					continue
				}
				for i := 0; i < rep; i++ {
					if len(vals) >= maxTableCols {
						capped = true
						break
					}
					vals = append(vals, txt)
				}
			}
		case xml.EndElement:
			depth--
		}
	}
	for len(vals) > 0 && vals[len(vals)-1] == "" {
		vals = vals[:len(vals)-1]
	}
	return vals, capped, nil
}

func parseODSCell(dec *xml.Decoder) (string, error) {
	var parts []string
	var cur strings.Builder
	depth := 1
	for depth > 0 {
		tok, err := dec.Token()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return "", err
		}
		switch v := tok.(type) {
		case xml.StartElement:
			switch v.Name.Local {
			case "annotation", "note":
				if err := skipElement(dec); err != nil {
					return "", err
				}
			default:
				depth++
			}
		case xml.CharData:
			cur.Write(v)
		case xml.EndElement:
			if v.Name.Local == "p" {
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
	return strings.Join(parts, "\n"), nil
}

func normalizeTableWindow(opts Options) (int, int) {
	off := opts.Offset
	if off < 0 {
		off = 0
	}
	lim := opts.Limit
	if lim <= 0 {
		lim = defaultTableRows
	}
	if lim > maxTableRows {
		lim = maxTableRows
	}
	return off, lim
}

func finalizeTable(cols []ColumnInfo, rows [][]string, numHits, nonEmpty []int) {
	for i := range cols {
		if i < len(nonEmpty) && nonEmpty[i] > 0 && numHits[i] == nonEmpty[i] {
			cols[i].Numeric = true
		}
	}
	for i := range rows {
		if len(rows[i]) < len(cols) {
			p := make([]string, len(cols))
			copy(p, rows[i])
			rows[i] = p
		}
	}
}
