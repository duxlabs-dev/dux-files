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
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode"
)

const (
	assetMaxAge     = 24 * time.Hour
	assetMaxBytes   = 128 << 20
	assetPruneEvery = 10 * time.Minute
	assetPruneAfter = 16 << 20
)

var (
	assetPruneMu   sync.Mutex
	assetLastPrune time.Time
	assetWritten   int64
)

const (
	maxDocBytes       = 2 << 20
	maxBlocks         = 5000
	maxTableCols      = 256
	defaultTableRows  = 500
	maxTableRows      = 2000
	maxZipFileBytes   = 64 << 20
	maxZipUncomp      = 64 << 20
	maxZipEntry       = 16 << 20
	maxZipImageBytes  = 64 << 20
	maxZipEntries     = 4096
	maxEmbeddedImgs   = 32
	maxSlideImgs      = 200
	maxImageBytes     = 8 << 20
	maxCSVScanBytes   = 16 << 20
	maxCellBytes      = 4096
	maxTablePageBytes = 4 << 20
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

// uniqueSlug follows GitHub's heading anchors, so the links of a README table
// of contents find their heading.
func uniqueSlug(seen map[string]int, text string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(strings.TrimSpace(text)) {
		switch {
		case unicode.IsLetter(r), unicode.IsDigit(r), unicode.IsMark(r), r == '-', r == '_':
			b.WriteRune(r)
		case unicode.IsSpace(r):
			b.WriteByte('-')
		}
	}
	base := b.String()
	if base == "" {
		base = "section"
	}
	return claimSlug(seen, base)
}

func claimSlug(seen map[string]int, base string) string {
	slug := base
	for n := seen[base]; ; n++ {
		if n > 0 {
			slug = base + "-" + strconv.Itoa(n)
		}
		if _, taken := seen[slug]; !taken {
			seen[base] = n + 1
			if slug != base {
				seen[slug] = 1
			}
			return slug
		}
	}
}

var errZipBudget = errors.New("zip decompression budget exhausted")

type safeZip struct {
	file            *os.File
	entries         map[string]*zip.File
	fileSize        int64
	budgetRemaining int64
	imageRemaining  int64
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
		imageRemaining:  maxZipImageBytes,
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
	return z.readEntry(name, limit, &z.budgetRemaining)
}

func (z *safeZip) ReadImage(name string) ([]byte, error) {
	return z.readEntry(name, maxImageBytes, &z.imageRemaining)
}

func (z *safeZip) readEntry(name string, limit int64, budget *int64) ([]byte, error) {
	zf, ok := z.entries[normalizeZipPath(name)]
	if !ok {
		return nil, os.ErrNotExist
	}
	if limit <= 0 || limit > maxZipEntry {
		limit = maxZipEntry
	}
	if limit > *budget {
		limit = *budget
	}
	if limit <= 0 {
		return nil, errZipBudget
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
	*budget -= int64(len(data))
	return data, nil
}

func (z *safeZip) StreamXML(name string) (*xml.Decoder, io.Closer, error) {
	zf, ok := z.entries[normalizeZipPath(name)]
	if !ok {
		return nil, nil, os.ErrNotExist
	}
	rc, err := zf.Open()
	if err != nil {
		return nil, nil, err
	}
	dec := xml.NewDecoder(&dtdGuardReader{r: &budgetReader{r: rc, remaining: &z.budgetRemaining}})
	dec.Strict = false
	dec.Entity = map[string]string{}
	return dec, rc, nil
}

type budgetReader struct {
	r         io.Reader
	remaining *int64
}

func (b *budgetReader) Read(p []byte) (int, error) {
	if *b.remaining <= 0 {
		return 0, errZipBudget
	}
	if int64(len(p)) > *b.remaining {
		p = p[:*b.remaining]
	}
	n, err := b.r.Read(p)
	*b.remaining -= int64(n)
	return n, err
}

type dtdGuardReader struct {
	r    io.Reader
	tail []byte
}

func (g *dtdGuardReader) Read(p []byte) (int, error) {
	n, err := g.r.Read(p)
	if n == 0 {
		return n, err
	}
	window := append(g.tail, p[:n]...)
	if rejectXMLDTD(window) != nil {
		return 0, errors.New("XML DTD/ENTITY declarations are rejected")
	}
	keep := len("<!DOCTYPE") - 1
	if len(window) < keep {
		keep = len(window)
	}
	g.tail = append(g.tail[:0], window[len(window)-keep:]...)
	return n, err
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
	dir, err := assetCacheDir()
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(data)
	outPath := filepath.Join(dir, hex.EncodeToString(sum[:16])+ext)
	if info, err := os.Lstat(outPath); err == nil && info.Mode().IsRegular() && info.Size() == int64(len(data)) {
		now := time.Now()
		_ = os.Chtimes(outPath, now, now)
		return outPath, nil
	}
	tmp, err := os.CreateTemp(dir, ".tmp-*")
	if err != nil {
		return "", err
	}
	_, werr := tmp.Write(data)
	cerr := tmp.Close()
	if err := errors.Join(werr, cerr); err != nil {
		_ = os.Remove(tmp.Name())
		return "", err
	}
	if err := os.Rename(tmp.Name(), outPath); err != nil {
		_ = os.Remove(tmp.Name())
		return "", err
	}
	pruneAssetCache(dir, len(data))
	return outPath, nil
}

func assetCacheDir() (string, error) {
	cache, err := os.UserCacheDir()
	if err != nil {
		return "", err
	}
	base := filepath.Join(cache, "dfiles")
	if err := os.MkdirAll(base, 0o700); err != nil {
		return "", err
	}
	dir := filepath.Join(base, "preview-assets")
	if err := os.Mkdir(dir, 0o700); err != nil && !errors.Is(err, os.ErrExist) {
		return "", err
	}
	info, err := os.Lstat(dir)
	if err != nil {
		return "", err
	}
	st, ok := info.Sys().(*syscall.Stat_t)
	switch {
	case !info.IsDir():
		return "", errors.New("asset cache is not a directory")
	case !ok || int(st.Uid) != os.Getuid():
		return "", errors.New("asset cache is owned by another user")
	case info.Mode().Perm()&0o077 != 0:
		return "", errors.New("asset cache is accessible by others")
	}
	return dir, nil
}

func pruneAssetCache(dir string, written int) {
	assetPruneMu.Lock()
	defer assetPruneMu.Unlock()
	assetWritten += int64(written)
	if time.Since(assetLastPrune) < assetPruneEvery && assetWritten < assetPruneAfter {
		return
	}
	assetLastPrune = time.Now()
	assetWritten = 0
	pruneAssetDir(dir, assetLastPrune.Add(-assetMaxAge), assetMaxBytes)
}

func pruneAssetDir(dir string, cutoff time.Time, maxBytes int64) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	type asset struct {
		path string
		mod  time.Time
		size int64
	}
	kept := make([]asset, 0, len(entries))
	for _, e := range entries {
		info, err := e.Info()
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		p := filepath.Join(dir, e.Name())
		if info.ModTime().Before(cutoff) {
			_ = os.Remove(p)
			continue
		}
		if strings.HasPrefix(e.Name(), ".tmp-") {
			continue
		}
		kept = append(kept, asset{p, info.ModTime(), info.Size()})
	}
	sort.Slice(kept, func(i, j int) bool { return kept[i].mod.After(kept[j].mod) })
	var total int64
	for _, a := range kept {
		total += a.size
		if total > maxBytes {
			_ = os.Remove(a.path)
		}
	}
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
