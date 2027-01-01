package previewdoc

// Options selects the requested sheet, slide, or table row window.
type Options struct {
	Sheet  int
	Page   int
	Offset int
	Limit  int
}

// Warning reports truncation or content blocked for safety or privacy. The UI
// translates Code and Count; Message is an English fallback.
type Warning struct {
	Code    string `json:"code"`
	Count   int    `json:"count,omitempty"`
	Message string `json:"message"`
}

// OutlineItem represents a navigable heading, sheet, or slide.
type OutlineItem struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Level  int    `json:"level,omitempty"`
	Target int    `json:"target"`
}

// Run is an inline styled text span.
type Run struct {
	Text      string `json:"text"`
	Bold      bool   `json:"bold,omitempty"`
	Italic    bool   `json:"italic,omitempty"`
	Underline bool   `json:"underline,omitempty"`
	Strike    bool   `json:"strike,omitempty"`
	Code      bool   `json:"code,omitempty"`
	Href      string `json:"href,omitempty"`
}

// ListItem represents a list row with optional GFM task state. Nested lists
// are flattened with Depth, so each item carries its own list's numbering.
type ListItem struct {
	Checked *bool `json:"checked,omitempty"`
	Depth   int   `json:"depth,omitempty"`
	Ordered bool  `json:"ordered,omitempty"`
	Number  int   `json:"number,omitempty"`
	Runs    []Run `json:"runs"`
}

// Block is a renderable document or slide unit.
type Block struct {
	Type     string     `json:"type"`
	ID       string     `json:"id,omitempty"`
	Level    int        `json:"level,omitempty"`
	Runs     []Run      `json:"runs,omitempty"`
	Language string     `json:"language,omitempty"`
	Text     string     `json:"text,omitempty"`
	Ordered  bool       `json:"ordered,omitempty"`
	Items    []ListItem `json:"items,omitempty"`
	Headers  []string   `json:"headers,omitempty"`
	Rows     [][]string `json:"rows,omitempty"`
	Src      string     `json:"src,omitempty"`
	Alt      string     `json:"alt,omitempty"`
	Page     int        `json:"page,omitempty"`
}

// SheetInfo describes a sheet in a workbook or delimited file. Name is empty
// when the file has none.
type SheetInfo struct {
	Index   int    `json:"index"`
	Name    string `json:"name"`
	Rows    int    `json:"rows"`
	Columns int    `json:"columns"`
}

// ColumnInfo describes a table column header and numeric hint. Name is empty
// when the file has none; the UI labels it by Index.
type ColumnInfo struct {
	Index   int    `json:"index"`
	Name    string `json:"name"`
	Numeric bool   `json:"numeric"`
}

// TableData holds a paginated, optionally multi-sheet table preview.
type TableData struct {
	Sheets      []SheetInfo  `json:"sheets,omitempty"`
	ActiveSheet int          `json:"activeSheet"`
	Delimiter   string       `json:"delimiter,omitempty"`
	Columns     []ColumnInfo `json:"columns"`
	Rows        [][]string   `json:"rows"`
	RowOffset   int          `json:"rowOffset"`
	TotalRows   int          `json:"totalRows"`
	HasMore     bool         `json:"hasMore"`
	// ScanCapped means TotalRows stopped at a read limit, not at the end.
	ScanCapped bool `json:"scanCapped,omitempty"`
}

// Slide holds the blocks and speaker notes for a single slide. Title is empty
// when the slide has none.
type Slide struct {
	Index  int     `json:"index"`
	Title  string  `json:"title"`
	Blocks []Block `json:"blocks,omitempty"`
	Notes  string  `json:"notes,omitempty"`
}

// SlidesData holds a slide-by-slide presentation preview.
type SlidesData struct {
	Count   int     `json:"count"`
	Current int     `json:"current"`
	Items   []Slide `json:"items"`
}

// Result is the IPC response payload for files.previewRich.
type Result struct {
	Kind         string        `json:"kind"`
	Title        string        `json:"title,omitempty"`
	Size         int64         `json:"size"`
	Truncated    bool          `json:"truncated,omitempty"`
	SourceToggle bool          `json:"sourceToggle,omitempty"`
	Warnings     []Warning     `json:"warnings,omitempty"`
	Outline      []OutlineItem `json:"outline,omitempty"`
	Blocks       []Block       `json:"blocks,omitempty"`
	Table        *TableData    `json:"table,omitempty"`
	Slides       *SlidesData   `json:"slides,omitempty"`
}
