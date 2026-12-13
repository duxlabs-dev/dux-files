package selection

import (
	"strings"
	"sync"
)

// Store keeps the paths the UI last reported as selected. The UI reports
// only the active pane's selection, so no window state is kept here.
type Store struct {
	mu    sync.Mutex
	paths []string
}

// Set replaces the stored selection with a defensive copy of paths.
func (s *Store) Set(paths []string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.paths = append([]string(nil), paths...)
}

// Paths returns a defensive copy of the stored selection. It is never nil: an
// empty selection comes back as an empty slice so it encodes as [].
func (s *Store) Paths() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.paths) == 0 {
		return []string{}
	}
	return append([]string(nil), s.paths...)
}

// Service exposes the UI's current selection over IPC.
type Service struct {
	store *Store
}

func NewService() *Service { return &Service{store: &Store{}} }

func Handles(method string) bool { return strings.HasPrefix(method, "selection.") }
