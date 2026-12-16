package selection

import (
	"path/filepath"

	"github.com/duxlabs-dev/dux-files/core/internal/wire"
	"github.com/duxlabs-dev/dux-go/ipc"
)

func (s *Service) Handle(w *ipc.ConnWriter, req ipc.Request) {
	switch req.Method {
	case "selection.set":
		s.handleSet(w, req)
	case "selection.get":
		w.Respond(req.ID, map[string]any{"paths": s.store.Paths()})
	default:
		w.RespondError(req.ID, "unknown selection method: "+req.Method)
	}
}

func (s *Service) handleSet(w *ipc.ConnWriter, req ipc.Request) {
	paths, err := selectionPaths(req.Params)
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	s.store.Set(paths)
	w.Respond(req.ID, map[string]any{"ok": true})
}

// selectionPaths reads the "paths" parameter: absent or null means an empty
// selection, a single string is accepted like the other handlers, any other
// shape is rejected, and every path must be absolute.
func selectionPaths(p map[string]any) ([]string, error) {
	raw, present := p["paths"]
	if !present || raw == nil {
		return []string{}, nil
	}
	switch value := raw.(type) {
	case string:
		if !filepath.IsAbs(value) {
			return nil, wire.Invalid("selection.set requires absolute paths")
		}
		return []string{value}, nil
	case []any:
		paths := make([]string, 0, len(value))
		for _, item := range value {
			path, ok := item.(string)
			if !ok {
				return nil, wire.Invalid("selection.set requires a list of paths")
			}
			if !filepath.IsAbs(path) {
				return nil, wire.Invalid("selection.set requires absolute paths")
			}
			paths = append(paths, path)
		}
		return paths, nil
	default:
		return nil, wire.Invalid("selection.set requires a list of paths")
	}
}
