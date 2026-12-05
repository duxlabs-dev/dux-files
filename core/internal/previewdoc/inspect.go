package previewdoc

import (
	"context"
	"fmt"
	"path/filepath"
	"strings"
)

// Inspect dispatches a document, table, or presentation preview by extension or MIME type.
func Inspect(ctx context.Context, path, mime string, opts Options) (Result, error) {
	ext := strings.ToLower(filepath.Ext(path))
	mime = strings.ToLower(strings.TrimSpace(mime))

	switch {
	case ext == ".md" || ext == ".markdown" || ext == ".mdown" || ext == ".mkd" || ext == ".mkdn" || ext == ".mdwn" ||
		mime == "text/markdown" || mime == "text/x-markdown":
		return inspectMarkdown(path)

	case ext == ".html" || ext == ".htm" || ext == ".xhtml" ||
		mime == "text/html" || mime == "application/xhtml+xml":
		return inspectHTML(path)

	case ext == ".csv" || ext == ".tsv" ||
		mime == "text/csv" || mime == "text/tab-separated-values":
		return inspectCSV(ctx, path, opts)

	case ext == ".xlsx" || ext == ".xlsm" ||
		mime == "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" ||
		mime == "application/vnd.ms-excel.sheet.macroenabled.12":
		return inspectXLSX(ctx, path, opts)

	case ext == ".ods" || mime == "application/vnd.oasis.opendocument.spreadsheet":
		return inspectODS(ctx, path, opts)

	case ext == ".docx" || mime == "application/vnd.openxmlformats-officedocument.wordprocessingml.document":
		return inspectDOCX(ctx, path)

	case ext == ".odt" || ext == ".ott" ||
		mime == "application/vnd.oasis.opendocument.text" ||
		mime == "application/vnd.oasis.opendocument.text-template":
		return inspectODT(ctx, path)

	case ext == ".rtf" || mime == "application/rtf" || mime == "text/rtf":
		return inspectRTF(path)

	case ext == ".pptx" || mime == "application/vnd.openxmlformats-officedocument.presentationml.presentation":
		return inspectPPTX(ctx, path, opts)

	case ext == ".odp" || mime == "application/vnd.oasis.opendocument.presentation":
		return inspectODP(ctx, path, opts)

	default:
		return Result{}, fmt.Errorf("unsupported rich preview format %q", ext)
	}
}
