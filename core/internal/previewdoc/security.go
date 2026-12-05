package previewdoc

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"unicode"
)

const (
	maxDocBytes      = 2 << 20  // 2 MiB para Markdown/HTML/RTF
	maxBlocks        = 5000     // tope de bloques por documento
	maxTableCols     = 256      // tope de columnas por tabla
	defaultTableRows = 500      // filas por ventana
	maxTableRows     = 2000     // tope por ventana
	maxZipFileBytes  = 64 << 20 // 64 MiB archivo comprimido
	maxZipUncomp     = 64 << 20 // 64 MiB presupuesto descomprimido
	maxZipEntry      = 16 << 20 // 16 MiB por miembro XML
	maxZipEntries    = 4096
	maxEmbeddedImgs  = 32
	maxImageBytes    = 8 << 20
)

func openRegular(p string) (*os.File, os.FileInfo, error) {
	f, err := os.OpenFile(p, os.O_RDONLY|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, nil, err
	}
	info, err := f.Stat()
	switch {
	case err != nil:
	case info.IsDir():
		err = errors.New("path is a directory")
	case !info.Mode().IsRegular():
		err = errors.New("path is not a regular file")
	default:
		return f, info, nil
	}
	f.Close()
	return nil, nil, err
}

func readBounded(p string, limit int) ([]byte, int64, bool, error) {
	f, info, err := openRegular(p)
	if err != nil {
		return nil, 0, false, err
	}
	defer f.Close()
	if limit <= 0 {
		limit = maxDocBytes
	}
	buf := make([]byte, limit+1)
	n, err := io.ReadFull(f, buf)
	if err != nil && !errors.Is(err, io.EOF) && !errors.Is(err, io.ErrUnexpectedEOF) {
		return nil, 0, false, err
	}
	if n > limit {
		return buf[:limit], info.Size(), true, nil
	}
	return buf[:n], info.Size(), false, nil
}

func sanitizeHref(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" {
		return ""
	}
	if strings.HasPrefix(s, "#") {
		return s
	}
	u, err := url.Parse(s)
	if err != nil {
		return ""
	}
	switch strings.ToLower(u.Scheme) {
	case "http", "https", "mailto":
		return u.String()
	default:
		return ""
	}
}

type assetDecision int

const (
	assetAllowed assetDecision = iota
	assetBlockedRemote
	assetBlockedEscape
	assetMissing
)

func resolveLocalAsset(docDir, ref string) (string, assetDecision) {
	s := strings.TrimSpace(ref)
	if s == "" {
		return "", assetMissing
	}
	if strings.HasPrefix(s, "//") {
		return "", assetBlockedRemote
	}
	if u, err := url.Parse(s); err == nil && u.Scheme != "" {
		switch strings.ToLower(u.Scheme) {
		case "http", "https", "ftp", "data":
			return "", assetBlockedRemote
		default:
			return "", assetBlockedEscape
		}
	}
	if unescaped, err := url.PathUnescape(s); err == nil {
		s = unescaped
	}
	if idx := strings.IndexAny(s, "?#"); idx >= 0 {
		s = s[:idx]
	}
	if filepath.IsAbs(s) {
		return "", assetBlockedEscape
	}
	rootReal, err := filepath.EvalSymlinks(docDir)
	if err != nil {
		return "", assetMissing
	}
	targetReal, err := filepath.EvalSymlinks(filepath.Join(rootReal, filepath.Clean(s)))
	if err != nil {
		return "", assetMissing
	}
	rel, err := filepath.Rel(rootReal, targetReal)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(os.PathSeparator)) || filepath.IsAbs(rel) {
		return "", assetBlockedEscape
	}
	info, err := os.Stat(targetReal)
	if err != nil || !info.Mode().IsRegular() {
		return "", assetMissing
	}
	return targetReal, assetAllowed
}

func uniqueSlug(seen map[string]int, text string) string {
	var b strings.Builder
	prevDash := false
	for _, r := range strings.ToLower(strings.TrimSpace(text)) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
			prevDash = false
		} else if !prevDash && b.Len() > 0 {
			b.WriteByte('-')
			prevDash = true
		}
	}
	base := strings.Trim(b.String(), "-")
	if base == "" {
		base = "section"
	}
	count := seen[base]
	seen[base] = count + 1
	if count == 0 {
		return base
	}
	return base + "-" + strconv.Itoa(count+1)
}

type safeZip struct {
	file            *os.File
	entries         map[string]*zip.File
	fileSize        int64
	budgetRemaining int64
}

func openSafeZip(p string, budget int64) (*safeZip, error) {
	if budget <= 0 {
		budget = maxZipUncomp
	}
	f, info, err := openRegular(p)
	if err != nil {
		return nil, err
	}
	if info.Size() > maxZipFileBytes {
		f.Close()
		return nil, fmt.Errorf("archive exceeds size limit (%d bytes)", maxZipFileBytes)
	}
	zr, err := zip.NewReader(f, info.Size())
	if err != nil {
		f.Close()
		return nil, fmt.Errorf("invalid zip archive: %w", err)
	}
	if len(zr.File) > maxZipEntries {
		f.Close()
		return nil, fmt.Errorf("archive has too many entries (%d)", len(zr.File))
	}
	idx := make(map[string]*zip.File, len(zr.File))
	for _, zf := range zr.File {
		if clean := normalizeZipPath(zf.Name); clean != "" {
			idx[clean] = zf
		}
	}
	return &safeZip{
		file:            f,
		entries:         idx,
		fileSize:        info.Size(),
		budgetRemaining: budget,
	}, nil
}

func (z *safeZip) Close() error {
	if z.file == nil {
		return nil
	}
	err := z.file.Close()
	z.file = nil
	return err
}

func (z *safeZip) ReadEntry(name string, limit int64) ([]byte, error) {
	zf, ok := z.entries[normalizeZipPath(name)]
	if !ok {
		return nil, os.ErrNotExist
	}
	if limit <= 0 || limit > maxZipEntry {
		limit = maxZipEntry
	}
	if limit > z.budgetRemaining {
		limit = z.budgetRemaining
	}
	if limit <= 0 {
		return nil, errors.New("zip decompression budget exhausted")
	}
	rc, err := zf.Open()
	if err != nil {
		return nil, err
	}
	defer rc.Close()
	data, err := io.ReadAll(io.LimitReader(rc, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, fmt.Errorf("zip entry %q exceeds decompression limit", name)
	}
	z.budgetRemaining -= int64(len(data))
	return data, nil
}

func (z *safeZip) ReadXML(name string) ([]byte, error) {
	data, err := z.ReadEntry(name, maxZipEntry)
	if err != nil {
		return nil, err
	}
	if err := rejectXMLDTD(data); err != nil {
		return nil, fmt.Errorf("%s: %w", name, err)
	}
	return data, nil
}

func rejectXMLDTD(data []byte) error {
	upper := bytes.ToUpper(data)
	if bytes.Contains(upper, []byte("<!DOCTYPE")) || bytes.Contains(upper, []byte("<!ENTITY")) {
		return errors.New("XML DTD/ENTITY declarations are rejected")
	}
	return nil
}

func newSafeXMLDecoder(data []byte) (*xml.Decoder, error) {
	if err := rejectXMLDTD(data); err != nil {
		return nil, err
	}
	dec := xml.NewDecoder(bytes.NewReader(data))
	dec.Strict = false
	dec.Entity = map[string]string{}
	return dec, nil
}

func extractEmbeddedImage(docPath, innerName string, data []byte) (string, error) {
	if len(data) == 0 || len(data) > maxImageBytes {
		return "", errors.New("image empty or too large")
	}
	ext := strings.ToLower(path.Ext(innerName))
	switch ext {
	case ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".svg":
	default:
		return "", fmt.Errorf("unsupported image extension %q", ext)
	}
	dir := filepath.Join(os.TempDir(), "dfiles-preview-assets", shortHash(docPath))
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	outPath := filepath.Join(dir, shortHash(innerName+":"+strconv.Itoa(len(data)))+ext)
	if info, err := os.Stat(outPath); err == nil && info.Size() == int64(len(data)) {
		return outPath, nil
	}
	if err := os.WriteFile(outPath, data, 0o600); err != nil {
		return "", err
	}
	return outPath, nil
}

func normalizeZipPath(p string) string {
	p = strings.ReplaceAll(p, "\\", "/")
	p = path.Clean("/" + p)
	p = strings.TrimPrefix(p, "/")
	if p == "" || p == "." || strings.HasPrefix(p, "..") {
		return ""
	}
	return p
}

func resolveZipRel(baseMember, target string) string {
	target = strings.ReplaceAll(strings.TrimSpace(target), "\\", "/")
	if strings.HasPrefix(target, "/") {
		return normalizeZipPath(target)
	}
	dir := path.Dir(normalizeZipPath(baseMember))
	if dir == "." {
		return normalizeZipPath(target)
	}
	return normalizeZipPath(path.Join(dir, target))
}

func shortHash(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:8])
}

func runsPlainText(runs []Run) string {
	var sb strings.Builder
	for _, r := range runs {
		sb.WriteString(r.Text)
	}
	return sb.String()
}

func isFiniteNumber(s string) bool {
	v, err := strconv.ParseFloat(strings.TrimSpace(s), 64)
	if err != nil {
		return false
	}
	return v == v && (v-v) == 0
}
