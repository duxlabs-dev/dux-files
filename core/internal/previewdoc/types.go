package previewdoc

// Options controla la vista solicitada al inspeccionar un documento rico, tabla o presentación.
type Options struct {
	Sheet  int // índice de hoja base 0 (.xlsx / .ods)
	Page   int // índice de diapositiva base 0 (.pptx / .odp)
	Offset int // fila inicial para paginación de tablas
	Limit  int // máximo de filas por página de tabla
}

// Warning comunica truncados o elementos bloqueados por privacidad/seguridad.
type Warning struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

// OutlineItem representa una sección, hoja o diapositiva navegable.
type OutlineItem struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Level  int    `json:"level,omitempty"`
	Target int    `json:"target"` // índice de bloque, hoja o diapositiva
}

// Run es un fragmento de texto inline con formato semántico.
type Run struct {
	Text      string `json:"text"`
	Bold      bool   `json:"bold,omitempty"`
	Italic    bool   `json:"italic,omitempty"`
	Underline bool   `json:"underline,omitempty"`
	Strike    bool   `json:"strike,omitempty"`
	Code      bool   `json:"code,omitempty"`
	Href      string `json:"href,omitempty"`
}

// ListItem representa una fila de lista con soporte de checkboxes GFM.
type ListItem struct {
	Checked *bool `json:"checked,omitempty"`
	Depth   int   `json:"depth,omitempty"`
	Runs    []Run `json:"runs"`
}

// Block es una unidad renderizable dentro de un documento o diapositiva.
type Block struct {
	Type     string     `json:"type"` // heading | paragraph | code | list | blockquote | table | image | page_break | thematic_break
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

// SheetInfo describe una hoja dentro de un libro (.xlsx, .ods) o tabla CSV.
type SheetInfo struct {
	Index   int    `json:"index"`
	Name    string `json:"name"`
	Rows    int    `json:"rows"`
	Columns int    `json:"columns"`
}

// ColumnInfo describe una columna para cabeceras y ordenación.
type ColumnInfo struct {
	Index   int    `json:"index"`
	Name    string `json:"name"`
	Numeric bool   `json:"numeric"`
}

// TableData representa una tabla paginada y opcionalmente multi-hoja.
type TableData struct {
	Sheets      []SheetInfo  `json:"sheets,omitempty"`
	ActiveSheet int          `json:"activeSheet"`
	Delimiter   string       `json:"delimiter,omitempty"`
	Columns     []ColumnInfo `json:"columns"`
	Rows        [][]string   `json:"rows"`
	RowOffset   int          `json:"rowOffset"`
	TotalRows   int          `json:"totalRows"`
	HasMore     bool         `json:"hasMore"`
}

// Slide representa una diapositiva con sus bloques y notas del orador.
type Slide struct {
	Index  int     `json:"index"`
	Title  string  `json:"title"`
	Blocks []Block `json:"blocks,omitempty"`
	Notes  string  `json:"notes,omitempty"`
}

// SlidesData representa una presentación navegable diapositiva por diapositiva.
type SlidesData struct {
	Count   int     `json:"count"`
	Current int     `json:"current"`
	Items   []Slide `json:"items"`
}

// Result es la respuesta IPC de files.previewRich.
type Result struct {
	Kind         string        `json:"kind"` // document | table | slides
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
