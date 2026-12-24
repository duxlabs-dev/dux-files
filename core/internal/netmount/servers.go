package netmount

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"time"

	"github.com/duxlabs-dev/dux-files/core/internal/atomicfile"
)

const recentServers = 12

type Server struct {
	URI         string `json:"uri"`
	Name        string `json:"name,omitempty"`
	CustomName  string `json:"customName,omitempty"`
	Scheme      string `json:"scheme,omitempty"`
	Autoconnect bool   `json:"autoconnect,omitempty"`
	LastUsed    int64  `json:"lastUsedMs"`
}

func (s Server) pinned() bool { return s.CustomName != "" || s.Autoconnect }

type serverStore struct {
	path string
	now  func() time.Time

	mu     sync.Mutex
	loaded bool
	items  []Server
}

func newServerStore(configDir string) *serverStore {
	return &serverStore{path: filepath.Join(configDir, "servers.json"), now: time.Now}
}

func (s *serverStore) list() []Server {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()
	return append([]Server(nil), s.items...)
}

func (s *serverStore) remember(server Server) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()

	if i := s.index(server.URI); i >= 0 {
		server.Autoconnect = s.items[i].Autoconnect
		server.CustomName = s.items[i].CustomName
	}
	server.LastUsed = s.now().UnixMilli()
	others := slices.DeleteFunc(slices.Clone(s.items), func(existing Server) bool { return existing.URI == server.URI })
	s.items = trimRecent(append([]Server{server}, others...))
	return s.save()
}

// server is only added when no entry has its URI.
func (s *serverStore) setAutoconnect(server Server, on bool) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()

	previous := s.items
	switch i := s.index(server.URI); {
	case i >= 0:
		s.items = slices.Clone(previous)
		s.items[i].Autoconnect = on
	case !on:
		return nil
	default:
		server.Autoconnect = true
		server.LastUsed = s.now().UnixMilli()
		s.items = trimRecent(append([]Server{server}, previous...))
	}

	if err := s.save(); err != nil {
		s.items = previous
		return err
	}
	return nil
}

func (s *serverStore) autoconnected() []Server {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()

	var servers []Server
	for _, server := range s.items {
		if server.Autoconnect {
			servers = append(servers, server)
		}
	}
	return servers
}

func (s *serverStore) rename(server Server, name string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()

	previous := s.items
	switch i := s.index(server.URI); {
	case i >= 0:
		s.items = slices.Clone(previous)
		s.items[i].CustomName = name
	case name == "":
		return nil
	default:
		server.CustomName = name
		server.LastUsed = s.now().UnixMilli()
		s.items = trimRecent(append([]Server{server}, previous...))
	}

	if err := s.save(); err != nil {
		s.items = previous
		return err
	}
	return nil
}

func (s *serverStore) customNames() map[string]string {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()

	names := map[string]string{}
	for _, server := range s.items {
		if server.CustomName != "" {
			names[server.URI] = server.CustomName
		}
	}
	return names
}

func (s *serverStore) index(uri string) int {
	return slices.IndexFunc(s.items, func(server Server) bool { return server.URI == uri })
}

// The first and pinned entries always stay; the rest fill what is left of the list, newest first.
func trimRecent(servers []Server) []Server {
	room := recentServers
	for i, server := range servers {
		if i == 0 || server.pinned() {
			room--
		}
	}

	kept := make([]Server, 0, len(servers))
	for i, server := range servers {
		switch {
		case i == 0 || server.pinned():
		case room > 0:
			room--
		default:
			continue
		}
		kept = append(kept, server)
	}
	return kept
}

func (s *serverStore) forget(uri string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()

	kept := make([]Server, 0, len(s.items))
	for _, existing := range s.items {
		if existing.URI == uri {
			continue
		}
		kept = append(kept, existing)
	}
	s.items = kept
	return s.save()
}

func (s *serverStore) load() {
	if s.loaded {
		return
	}
	s.loaded = true

	raw, err := os.ReadFile(s.path)
	if err != nil {
		return
	}
	_ = json.Unmarshal(raw, &s.items)
}

func (s *serverStore) save() error {
	if err := os.MkdirAll(filepath.Dir(s.path), 0o755); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(s.items, "", "  ")
	if err != nil {
		return err
	}
	return atomicfile.WriteFile(s.path, raw, 0o600)
}
