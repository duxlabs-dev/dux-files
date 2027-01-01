package previewdoc

import (
	"encoding/xml"
	"fmt"
	"math"
	"strconv"
	"strings"
	"time"
)

type cellFormat int

const (
	formatPlain cellFormat = iota
	formatDate
	formatTime
	formatDateTime
	formatElapsed
)

// maxExcelSerial is 9999-12-31, the last day Excel can show.
const maxExcelSerial = 2958465

type xlsxCells struct {
	shared   []string
	formats  []cellFormat
	date1904 bool
}

// parseXLSXFormats returns the format of each cell style index.
func parseXLSXFormats(sz *safeZip) []cellFormat {
	data, err := sz.ReadXML("xl/styles.xml")
	if err != nil {
		return nil
	}
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return nil
	}
	custom := map[int]cellFormat{}
	var out []cellFormat
	inCellXfs := false
	for {
		tok, err := dec.Token()
		if err != nil {
			return out
		}
		switch v := tok.(type) {
		case xml.StartElement:
			switch v.Name.Local {
			case "numFmt":
				if id, err := strconv.Atoi(xmlAttr(v, "numFmtId")); err == nil {
					custom[id] = classifyFormatCode(xmlAttr(v, "formatCode"))
				}
			case "cellXfs":
				inCellXfs = true
			case "xf":
				if !inCellXfs {
					continue
				}
				id, _ := strconv.Atoi(xmlAttr(v, "numFmtId"))
				format, ok := custom[id]
				if !ok {
					format = builtinFormat(id)
				}
				out = append(out, format)
			}
		case xml.EndElement:
			if v.Name.Local == "cellXfs" {
				inCellXfs = false
			}
		}
	}
}

func builtinFormat(id int) cellFormat {
	switch {
	case id >= 14 && id <= 17, id >= 27 && id <= 31, id == 36, id >= 50 && id <= 58:
		return formatDate
	case id >= 18 && id <= 21, id >= 32 && id <= 35, id == 45, id == 47:
		return formatTime
	case id == 22:
		return formatDateTime
	case id == 46:
		return formatElapsed
	}
	return formatPlain
}

// classifyFormatCode reads the first section of a number format, skipping
// literals, colours and locales.
func classifyFormatCode(code string) cellFormat {
	var date, clock, month bool
	code = strings.ToLower(code)
	if code == "general" {
		return formatPlain
	}
	for i := 0; i < len(code) && code[i] != ';'; i++ {
		switch code[i] {
		case '"':
			end := strings.IndexByte(code[i+1:], '"')
			if end < 0 {
				return formatPlain
			}
			i += end + 1
		case '\\', '_', '*':
			i++
		case '[':
			end := strings.IndexByte(code[i:], ']')
			if end < 0 {
				return formatPlain
			}
			if inner := code[i+1 : i+end]; inner != "" && strings.Trim(inner, "hms") == "" {
				return formatElapsed
			}
			i += end
		case 'y', 'd':
			date = true
		case 'h', 's':
			clock = true
		case 'm':
			month = true
		}
	}
	switch {
	case date && clock:
		return formatDateTime
	case clock:
		return formatTime
	case date || month:
		return formatDate
	}
	return formatPlain
}

func (c *xlsxCells) number(raw, style string) string {
	v, err := strconv.ParseFloat(strings.TrimSpace(raw), 64)
	if err != nil || math.IsNaN(v) || math.IsInf(v, 0) {
		return raw
	}
	if idx, err := strconv.Atoi(style); err == nil && idx >= 0 && idx < len(c.formats) {
		if s, ok := formatExcelDate(v, c.formats[idx], c.date1904); ok {
			return s
		}
	}
	// Excel stores 17 significant digits and shows 15.
	rounded, err := strconv.ParseFloat(strconv.FormatFloat(v, 'g', 15, 64), 64)
	if err != nil {
		return raw
	}
	if abs := math.Abs(rounded); abs != 0 && (abs < 1e-9 || abs >= 1e21) {
		return strconv.FormatFloat(rounded, 'g', -1, 64)
	}
	return strconv.FormatFloat(rounded, 'f', -1, 64)
}

func formatExcelDate(v float64, format cellFormat, date1904 bool) (string, bool) {
	if format == formatPlain || v < 0 || v >= maxExcelSerial+1 {
		return "", false
	}
	secs := int64(math.Round(v * 86400))
	day, clock := secs/86400, secs%86400
	h, m, s := clock/3600, clock/60%60, clock%60
	switch format {
	case formatElapsed:
		return fmt.Sprintf("%d:%02d:%02d", secs/3600, m, s), true
	case formatTime:
		return fmt.Sprintf("%02d:%02d:%02d", h, m, s), true
	}
	var date string
	switch {
	case date1904:
		date = time.Date(1904, 1, 1+int(day), 0, 0, 0, 0, time.UTC).Format(time.DateOnly)
	case day == 0:
		return "", false
	case day == 60:
		// Excel counts a 29 February 1900 that never was.
		date = "1900-02-29"
	case day < 60:
		date = time.Date(1899, 12, 31+int(day), 0, 0, 0, 0, time.UTC).Format(time.DateOnly)
	default:
		date = time.Date(1899, 12, 30+int(day), 0, 0, 0, 0, time.UTC).Format(time.DateOnly)
	}
	if format == formatDate {
		return date, true
	}
	return fmt.Sprintf("%s %02d:%02d:%02d", date, h, m, s), true
}
