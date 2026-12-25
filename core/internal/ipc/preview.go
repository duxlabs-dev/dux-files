package ipc

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"image"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"os"
	"path/filepath"
	"syscall"
	"unicode/utf8"

	"github.com/duxlabs-dev/dux-files/core/internal/previewdoc"
	"github.com/duxlabs-dev/dux-files/core/internal/wire"

	"github.com/duxlabs-dev/dux-go/ipc/params"
	_ "golang.org/x/image/bmp"
	_ "golang.org/x/image/tiff"
	_ "golang.org/x/image/webp"
)

const (
	previewDefaultBytes = 16 * 1024
	previewMaxBytes     = 256 * 1024
	previewWholeBytes   = 2 * 1024 * 1024
	previewDefaultLines = 500
	previewMaxLines     = 2000
	previewMaxScanLines = 200000
	previewMaxScanBytes = 16 * 1024 * 1024
	imageHeaderBytes    = 4 << 20
)

type previewResult struct {
	Text       string `json:"text"`
	Binary     bool   `json:"binary"`
	Truncated  bool   `json:"truncated"`
	Size       int64  `json:"size"`
	Lines      int    `json:"lines"`
	LineOffset int    `json:"lineOffset,omitempty"`
	TotalLines int    `json:"totalLines,omitempty"`
	HasMore    bool   `json:"hasMore,omitempty"`
	// ScanCapped means TotalLines stopped at the scan cap, not at the end.
	ScanCapped bool `json:"scanCapped,omitempty"`
	// LineCut means a line longer than the page was shown only in part.
	LineCut bool `json:"lineCut,omitempty"`
}

type imageSizeResult struct {
	Width  int    `json:"width"`
	Height int    `json:"height"`
	Format string `json:"format"`
}

func HandlePreview(ctx context.Context, w *ConnWriter, req Request) {
	path := params.StringOpt(req.Params, "path", "")
	if !filepath.IsAbs(path) {
		wire.RespondError(w, req.ID, wire.Invalid("path is not an absolute path"))
		return
	}
	lineOffset := params.IntOpt(req.Params, "lineOffset", -1)
	lineLimit := params.IntOpt(req.Params, "lineLimit", 0)
	if lineOffset >= 0 || lineLimit > 0 {
		if lineOffset < 0 {
			lineOffset = 0
		}
		if lineLimit <= 0 {
			lineLimit = previewDefaultLines
		}
		if lineLimit > previewMaxLines {
			lineLimit = previewMaxLines
		}
		limit := params.IntOpt(req.Params, "maxBytes", previewMaxBytes)
		if limit <= 0 || limit > previewMaxBytes {
			limit = previewMaxBytes
		}
		result, err := readPreviewPage(ctx, path, lineOffset, lineLimit, limit)
		if err != nil {
			w.RespondError(req.ID, err.Error())
			return
		}
		w.Respond(req.ID, result)
		return
	}
	limit := params.IntOpt(req.Params, "maxBytes", 0)
	switch {
	case params.BoolLoose(req.Params, "whole"):
		limit = previewWholeBytes
	case limit <= 0:
		limit = previewDefaultBytes
	case limit > previewMaxBytes:
		limit = previewMaxBytes
	}
	result, err := readPreview(path, limit)
	if err != nil {
		w.RespondError(req.ID, err.Error())
		return
	}
	w.Respond(req.ID, result)
}

func HandlePreviewRich(ctx context.Context, w *ConnWriter, req Request) {
	path := params.StringOpt(req.Params, "path", "")
	if !filepath.IsAbs(path) {
		wire.RespondError(w, req.ID, wire.Invalid("path is not an absolute path"))
		return
	}
	mime := params.StringOpt(req.Params, "mime", "")
	opts := previewdoc.Options{
		Sheet:  params.IntOpt(req.Params, "sheet", 0),
		Page:   params.IntOpt(req.Params, "page", 0),
		Offset: params.IntOpt(req.Params, "offset", 0),
		Limit:  params.IntOpt(req.Params, "limit", 0),
	}
	result, err := previewdoc.Inspect(ctx, path, mime, opts)
	if err != nil {
		w.RespondError(req.ID, err.Error())
		return
	}
	w.Respond(req.ID, result)
}

func HandleImageSize(_ context.Context, w *ConnWriter, req Request) {
	path := params.StringOpt(req.Params, "path", "")
	if !filepath.IsAbs(path) {
		wire.RespondError(w, req.ID, wire.Invalid("path is not an absolute path"))
		return
	}
	result, err := readImageSize(path)
	if err != nil {
		w.RespondError(req.ID, err.Error())
		return
	}
	w.Respond(req.ID, result)
}

func openRegular(path string) (*os.File, os.FileInfo, error) {
	file, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, nil, err
	}
	info, err := file.Stat()
	switch {
	case err != nil:
	case info.IsDir():
		err = errors.New("path is a directory")
	case !info.Mode().IsRegular():
		err = errors.New("path is not a regular file")
	default:
		return file, info, nil
	}
	file.Close()
	return nil, nil, err
}

func readImageSize(path string) (imageSizeResult, error) {
	file, _, err := openRegular(path)
	if err != nil {
		return imageSizeResult{}, err
	}
	defer file.Close()

	config, format, err := image.DecodeConfig(bufio.NewReader(io.LimitReader(file, imageHeaderBytes)))
	if err != nil {
		return imageSizeResult{}, err
	}
	return imageSizeResult{Width: config.Width, Height: config.Height, Format: format}, nil
}

func readPreview(path string, limit int) (previewResult, error) {
	file, info, err := openRegular(path)
	if err != nil {
		return previewResult{}, err
	}
	defer file.Close()

	buf := make([]byte, limit+1)
	n, err := io.ReadFull(file, buf)
	if err != nil && !errors.Is(err, io.EOF) && !errors.Is(err, io.ErrUnexpectedEOF) {
		return previewResult{}, err
	}
	data := buf[:n]
	result := previewResult{Size: info.Size(), Truncated: n > limit}
	if result.Truncated {
		data = data[:limit]
	}
	if bytes.IndexByte(data, 0) >= 0 {
		result.Binary = true
		return result, nil
	}
	if result.Truncated {
		data = trimPartialRune(data)
	}
	if !utf8.Valid(data) {
		result.Binary = true
		return result, nil
	}
	result.Text = string(data)
	result.Lines = bytes.Count(data, []byte{'\n'})
	if len(data) > 0 && data[len(data)-1] != '\n' {
		result.Lines++
	}
	return result, nil
}

func trimPartialRune(data []byte) []byte {
	for cut := 0; cut < utf8.UTFMax && cut < len(data); cut++ {
		if utf8.Valid(data[len(data)-1-cut:]) {
			return data
		}
		if utf8.RuneStart(data[len(data)-1-cut]) {
			return data[:len(data)-1-cut]
		}
	}
	return data
}

func readPreviewLine(reader *bufio.Reader, keep bool, keepMax int) ([]byte, int, error) {
	var line []byte
	total := 0
	for {
		frag, err := reader.ReadSlice('\n')
		total += len(frag)
		if keep && len(line) < keepMax {
			room := keepMax - len(line)
			if len(frag) < room {
				room = len(frag)
			}
			line = append(line, frag[:room]...)
		}
		if errors.Is(err, bufio.ErrBufferFull) {
			if total >= previewMaxScanBytes {
				return line, total, nil
			}
			continue
		}
		return line, total, err
	}
}

func readPreviewPage(ctx context.Context, path string, lineOffset, lineLimit, maxBytes int) (previewResult, error) {
	file, info, err := openRegular(path)
	if err != nil {
		return previewResult{}, err
	}
	defer file.Close()

	sniff := make([]byte, 8*1024)
	sn, err := io.ReadFull(file, sniff)
	if err != nil && !errors.Is(err, io.EOF) && !errors.Is(err, io.ErrUnexpectedEOF) {
		return previewResult{}, err
	}
	sniff = trimPartialRune(sniff[:sn])
	if bytes.IndexByte(sniff, 0) >= 0 || !utf8.Valid(sniff) {
		return previewResult{Size: info.Size(), Binary: true}, nil
	}
	if _, err := file.Seek(0, io.SeekStart); err != nil {
		return previewResult{}, err
	}

	reader := bufio.NewReaderSize(file, 32*1024)
	var (
		totalLines int
		lineCount  int
		scanned    int
		buf        bytes.Buffer
		pageCapped bool
		hasMore    bool
		scanCapped bool
		lineCut    bool
	)
	for {
		if ctx.Err() != nil {
			return previewResult{}, ctx.Err()
		}
		idx := totalLines
		inPage := idx >= lineOffset && lineCount < lineLimit && !pageCapped
		line, n, readErr := readPreviewLine(reader, inPage, maxBytes+1)
		if n == 0 && errors.Is(readErr, io.EOF) {
			break
		}
		if readErr != nil && !errors.Is(readErr, io.EOF) {
			return previewResult{}, readErr
		}
		scanned += n
		totalLines++

		switch {
		case inPage && buf.Len()+len(line) > maxBytes && lineCount > 0:
			pageCapped = true
			hasMore = true
		case inPage:
			if len(line) > maxBytes {
				line = trimPartialRune(line[:maxBytes])
				pageCapped = true
				lineCut = true
			}
			buf.Write(line)
			lineCount++
		case idx >= lineOffset:
			hasMore = true
		}

		if errors.Is(readErr, io.EOF) {
			break
		}
		if totalLines >= previewMaxScanLines || scanned >= previewMaxScanBytes {
			if _, err := reader.Peek(1); err == nil {
				scanCapped = true
			}
			break
		}
	}

	return previewResult{
		Text:       buf.String(),
		Size:       info.Size(),
		Lines:      lineCount,
		LineOffset: lineOffset,
		TotalLines: totalLines,
		Truncated:  hasMore || pageCapped || lineOffset > 0,
		HasMore:    hasMore,
		ScanCapped: scanCapped,
		LineCut:    lineCut,
	}, nil
}
