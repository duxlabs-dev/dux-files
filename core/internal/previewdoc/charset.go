package previewdoc

import (
	"bytes"
	"io"
	"unicode/utf8"

	"golang.org/x/net/html/charset"
	"golang.org/x/text/encoding"
	"golang.org/x/text/encoding/charmap"
	"golang.org/x/text/encoding/japanese"
	"golang.org/x/text/encoding/korean"
	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/encoding/traditionalchinese"
	"golang.org/x/text/encoding/unicode"
	"golang.org/x/text/transform"
)

// utf16FromBOM returns nil when head does not start with a UTF-16 byte order mark.
func utf16FromBOM(head []byte) encoding.Encoding {
	if bytes.HasPrefix(head, []byte{0xFF, 0xFE}) || bytes.HasPrefix(head, []byte{0xFE, 0xFF}) {
		return unicode.UTF16(unicode.LittleEndian, unicode.UseBOM)
	}
	return nil
}

// decodeHTML returns raw as UTF-8. Valid UTF-8 wins over a wrong meta tag.
func decodeHTML(raw []byte) []byte {
	enc := utf16FromBOM(raw)
	if enc == nil {
		if validUTF8Prefix(raw) {
			return bytes.TrimPrefix(raw, []byte("\uFEFF"))
		}
		enc, _, _ = charset.DetermineEncoding(raw, "")
	}
	out, err := enc.NewDecoder().Bytes(raw)
	if err != nil {
		return raw
	}
	return out
}

// validUTF8Prefix accepts a sequence cut short at the end of b.
func validUTF8Prefix(b []byte) bool {
	for i := 0; i < utf8.UTFMax && i <= len(b); i++ {
		tail := b[len(b)-i:]
		if utf8.Valid(b[:len(b)-i]) && (i == 0 || (utf8.RuneStart(tail[0]) && !utf8.FullRune(tail))) {
			return true
		}
	}
	return false
}

// delimitedDecoder picks the decoder for a CSV: nil for UTF-8, UTF-16 by its
// byte order mark, and Windows-1252 for the rest, as Excel's plain CSV export
// names no code page. It reads up to limit bytes and rewinds.
func delimitedDecoder(f io.ReadSeeker, limit int64) (transform.Transformer, error) {
	defer func() { _, _ = f.Seek(0, io.SeekStart) }()
	r := io.LimitReader(f, limit)
	buf := make([]byte, 64*1024)
	carry := 0
	for first := true; ; first = false {
		n, err := io.ReadFull(r, buf[carry:])
		if err != nil && err != io.EOF && err != io.ErrUnexpectedEOF {
			return nil, err
		}
		chunk := buf[:carry+n]
		if first {
			if enc := utf16FromBOM(chunk); enc != nil {
				return enc.NewDecoder(), nil
			}
		}
		if !validUTF8Prefix(chunk) {
			return charmap.Windows1252.NewDecoder(), nil
		}
		if err != nil {
			return nil, nil
		}
		end := len(chunk)
		for end > 0 && !utf8.Valid(chunk[:end]) {
			end--
		}
		carry = copy(buf, chunk[end:])
	}
}

var codePages = map[int]encoding.Encoding{
	437: charmap.CodePage437, 850: charmap.CodePage850, 852: charmap.CodePage852,
	855: charmap.CodePage855, 866: charmap.CodePage866, 874: charmap.Windows874,
	932: japanese.ShiftJIS, 936: simplifiedchinese.GBK, 949: korean.EUCKR, 950: traditionalchinese.Big5,
	1250: charmap.Windows1250, 1251: charmap.Windows1251, 1252: charmap.Windows1252,
	1253: charmap.Windows1253, 1254: charmap.Windows1254, 1255: charmap.Windows1255,
	1256: charmap.Windows1256, 1257: charmap.Windows1257, 1258: charmap.Windows1258,
	10000: charmap.Macintosh, 10007: charmap.MacintoshCyrillic, 65001: unicode.UTF8,
}

// rtfCharsets maps \fcharset to a code page. 0 and 1 mean the document's own.
var rtfCharsets = map[int]int{
	77: 10000, 128: 932, 129: 949, 134: 936, 136: 950, 161: 1253, 162: 1254,
	163: 1258, 177: 1255, 178: 1256, 186: 1257, 204: 1251, 222: 874, 238: 1250,
	254: 437, 255: 850,
}
