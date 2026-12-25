package ipc

import (
	"context"
	"image"
	"image/gif"
	"image/jpeg"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestPreviewReturnsTextHead(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "notes.txt")
	require.NoError(t, os.WriteFile(path, []byte("one\ntwo\nthree"), 0o644))

	out := routeAndRead(t, Request{ID: 1, Method: "files.preview", Params: map[string]any{"path": path}}, Deps{})
	result := out["result"].(map[string]any)
	assert.Equal(t, "one\ntwo\nthree", result["text"])
	assert.Equal(t, false, result["binary"])
	assert.Equal(t, false, result["truncated"])
	assert.EqualValues(t, 3, result["lines"])
	assert.EqualValues(t, 13, result["size"])
}

func TestPreviewFlagsBinary(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "blob.bin")
	require.NoError(t, os.WriteFile(path, []byte{0x89, 'P', 'N', 'G', 0, 1, 2}, 0o644))

	out := routeAndRead(t, Request{ID: 2, Method: "files.preview", Params: map[string]any{"path": path}}, Deps{})
	result := out["result"].(map[string]any)
	assert.Equal(t, true, result["binary"])
	assert.Equal(t, "", result["text"])
}

func TestPreviewTruncatesOnRuneBoundary(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "long.txt")
	content := strings.Repeat("é", 100)
	require.NoError(t, os.WriteFile(path, []byte(content), 0o644))

	out := routeAndRead(t, Request{ID: 3, Method: "files.preview", Params: map[string]any{"path": path, "maxBytes": 11}}, Deps{})
	result := out["result"].(map[string]any)
	assert.Equal(t, true, result["truncated"])
	assert.Equal(t, strings.Repeat("é", 5), result["text"])
	assert.EqualValues(t, 200, result["size"])
}

func TestPreviewWholeReadsPastTheHeadLimit(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "long.log")
	content := strings.Repeat("0123456789abcde\n", previewMaxBytes/16+10)
	require.NoError(t, os.WriteFile(path, []byte(content), 0o644))

	out := routeAndRead(t, Request{ID: 5, Method: "files.preview", Params: map[string]any{"path": path, "whole": true}}, Deps{})
	result := out["result"].(map[string]any)
	assert.Equal(t, content, result["text"])
	assert.Equal(t, false, result["truncated"])

	huge := filepath.Join(dir, "huge.log")
	require.NoError(t, os.WriteFile(huge, []byte(strings.Repeat("x", previewWholeBytes+5)), 0o644))
	out = routeAndRead(t, Request{ID: 6, Method: "files.preview", Params: map[string]any{"path": huge, "whole": true}}, Deps{})
	result = out["result"].(map[string]any)
	assert.Equal(t, true, result["truncated"])
	assert.Len(t, result["text"], previewWholeBytes)
}

func TestPreviewRejectsDirectoriesAndRelativePaths(t *testing.T) {
	dir := t.TempDir()

	out := routeAndRead(t, Request{ID: 4, Method: "files.preview", Params: map[string]any{"path": dir}}, Deps{})
	assert.Contains(t, out["error"], "directory")

	out = routeAndRead(t, Request{ID: 5, Method: "files.preview", Params: map[string]any{"path": "notes.txt"}}, Deps{})
	assert.Contains(t, out["error"], "absolute")
}

func TestImageSizeReadsTheHeader(t *testing.T) {
	dir := t.TempDir()
	canvas := image.NewRGBA(image.Rect(0, 0, 640, 360))
	encoders := map[string]func(*os.File) error{
		"png":  func(f *os.File) error { return png.Encode(f, canvas) },
		"jpeg": func(f *os.File) error { return jpeg.Encode(f, canvas, nil) },
		"gif":  func(f *os.File) error { return gif.Encode(f, canvas, nil) },
	}
	id := 10
	for format, encode := range encoders {
		path := filepath.Join(dir, "shot."+format)
		file, err := os.Create(path)
		require.NoError(t, err)
		require.NoError(t, encode(file))
		require.NoError(t, file.Close())

		id++
		out := routeAndRead(t, Request{ID: id, Method: "files.imageSize", Params: map[string]any{"path": path}}, Deps{})
		result, ok := out["result"].(map[string]any)
		require.True(t, ok, format)
		assert.EqualValues(t, 640, result["width"], format)
		assert.EqualValues(t, 360, result["height"], format)
		assert.Equal(t, format, result["format"])
	}
}

func TestImageSizeRejectsWhatIsNotAnImage(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "notes.txt")
	require.NoError(t, os.WriteFile(path, []byte("plain text"), 0o644))

	out := routeAndRead(t, Request{ID: 20, Method: "files.imageSize", Params: map[string]any{"path": path}}, Deps{})
	assert.Contains(t, out["error"], "unknown format")

	out = routeAndRead(t, Request{ID: 21, Method: "files.imageSize", Params: map[string]any{"path": dir}}, Deps{})
	assert.NotEmpty(t, out["error"])

	out = routeAndRead(t, Request{ID: 22, Method: "files.imageSize", Params: map[string]any{"path": "shot.png"}}, Deps{})
	assert.Contains(t, out["error"], "absolute")
}

func TestPreviewRefusesFifosWithoutBlocking(t *testing.T) {
	path := filepath.Join(t.TempDir(), "stream.log")
	require.NoError(t, syscall.Mkfifo(path, 0o600))

	out := routeAndRead(t, Request{ID: 30, Method: "files.preview", Params: map[string]any{"path": path}}, Deps{})
	assert.Contains(t, out["error"], "regular file")

	out = routeAndRead(t, Request{ID: 31, Method: "files.imageSize", Params: map[string]any{"path": path}}, Deps{})
	assert.Contains(t, out["error"], "regular file")
}

func TestPreviewPagedAndRichIPC(t *testing.T) {
	dir := t.TempDir()
	var sb strings.Builder
	for i := 0; i < 600; i++ {
		sb.WriteString("line content\n")
	}
	txtPath := filepath.Join(dir, "big.txt")
	require.NoError(t, os.WriteFile(txtPath, []byte(sb.String()), 0o644))

	out := routeAndRead(t, Request{ID: 40, Method: "files.preview", Params: map[string]any{"path": txtPath, "lineOffset": 500, "lineLimit": 50}}, Deps{})
	res := out["result"].(map[string]any)
	assert.EqualValues(t, 50, res["lines"])
	assert.EqualValues(t, 500, res["lineOffset"])
	assert.EqualValues(t, 600, res["totalLines"])
	assert.Equal(t, true, res["hasMore"])

	mdPath := filepath.Join(dir, "note.md")
	require.NoError(t, os.WriteFile(mdPath, []byte("# Intro\n\nHello **world**\n"), 0o644))
	richOut := routeAndRead(t, Request{ID: 41, Method: "files.previewRich", Params: map[string]any{"path": mdPath, "mime": "text/markdown"}}, Deps{})
	rich := richOut["result"].(map[string]any)
	assert.Equal(t, "document", rich["kind"])
	assert.Equal(t, true, rich["sourceToggle"])
}

func TestPreviewPageHugeSingleLineIsBounded(t *testing.T) {
	path := filepath.Join(t.TempDir(), "min.js")
	require.NoError(t, os.WriteFile(path, []byte(strings.Repeat("x", previewMaxScanBytes+4096)), 0o644))

	res, err := readPreviewPage(context.Background(), path, 0, 10, 1024)
	require.NoError(t, err)
	assert.Len(t, res.Text, 1024)
	assert.Equal(t, 1, res.Lines)
	assert.True(t, res.LineCut)
	assert.False(t, res.HasMore)

	require.NoError(t, os.WriteFile(path, []byte(strings.Repeat("x", 4096)+"\nlast\n"), 0o644))
	res, err = readPreviewPage(context.Background(), path, 0, 10, 1024)
	require.NoError(t, err)
	assert.True(t, res.LineCut)
	assert.True(t, res.HasMore)
}

func TestPreviewPageNoMoreAfterScanLineCap(t *testing.T) {
	path := filepath.Join(t.TempDir(), "long.log")
	require.NoError(t, os.WriteFile(path, []byte(strings.Repeat("\n", previewMaxScanLines+50)), 0o644))

	res, err := readPreviewPage(context.Background(), path, previewMaxScanLines, 10, 1024)
	require.NoError(t, err)
	assert.Equal(t, 0, res.Lines)
	assert.False(t, res.HasMore)

	res, err = readPreviewPage(context.Background(), path, previewMaxScanLines-5, 10, 1024)
	require.NoError(t, err)
	assert.Equal(t, 5, res.Lines)
	assert.False(t, res.HasMore)
}

func TestPreviewPageReportsScanCap(t *testing.T) {
	dir := t.TempDir()
	capped := filepath.Join(dir, "long.log")
	require.NoError(t, os.WriteFile(capped, []byte(strings.Repeat("\n", previewMaxScanLines+50)), 0o644))
	res, err := readPreviewPage(context.Background(), capped, 0, 10, 1024)
	require.NoError(t, err)
	assert.True(t, res.ScanCapped)
	assert.Equal(t, previewMaxScanLines, res.TotalLines)

	exact := filepath.Join(dir, "exact.log")
	require.NoError(t, os.WriteFile(exact, []byte(strings.Repeat("\n", previewMaxScanLines)), 0o644))
	res, err = readPreviewPage(context.Background(), exact, 0, 10, 1024)
	require.NoError(t, err)
	assert.False(t, res.ScanCapped)

	small := filepath.Join(dir, "small.log")
	require.NoError(t, os.WriteFile(small, []byte("a\nb\n"), 0o644))
	res, err = readPreviewPage(context.Background(), small, 0, 10, 1024)
	require.NoError(t, err)
	assert.False(t, res.ScanCapped)
}
