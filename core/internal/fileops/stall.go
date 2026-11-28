package fileops

import (
	"errors"
	"os"
	"path/filepath"
	"slices"
	"time"

	"github.com/duxlabs-dev/dux-files/core/internal/netmount"
	"github.com/duxlabs-dev/dux-files/core/internal/pathutil"

	"github.com/duxlabs-dev/dux-go/files"
)

const codeStalled files.Code = "ETIMEDOUT"

var stallTimeout = 2 * time.Minute

var mountinfo = func() string {
	table, _ := os.ReadFile("/proc/self/mountinfo")
	return string(table)
}

func underAny(path string, mounts []string) bool {
	return slices.ContainsFunc(mounts, func(mount string) bool { return pathutil.Within(path, mount) })
}

func (s spec) onNetwork() bool {
	mounts := netmount.MountedNetworkPaths(mountinfo())
	if len(mounts) == 0 {
		return false
	}

	parents := map[string]string{}
	throughParent := func(path string) string {
		dir := filepath.Dir(path)
		if _, known := parents[dir]; !known {
			parents[dir] = resolved(dir)
		}
		return filepath.Join(parents[dir], filepath.Base(path))
	}

	if underAny(resolved(s.dest), mounts) || underAny(resolved(s.trashDir), mounts) {
		return true
	}
	for _, src := range s.sources {
		if underAny(throughParent(src), mounts) {
			return true
		}
	}
	for _, p := range s.pairs {
		if underAny(throughParent(p.src), mounts) || underAny(throughParent(p.dst), mounts) {
			return true
		}
	}
	return false
}

func resolved(path string) string {
	if target, err := filepath.EvalSymlinks(path); err == nil {
		return target
	}
	return path
}

func settled() {}

func (j *job) deadline(path string) (settle func()) {
	if !j.network.Load() {
		return settled
	}
	timer := time.AfterFunc(stallTimeout, func() { j.stall(path) })
	return func() { timer.Stop() }
}

func (j *job) stall(path string) {
	j.mu.Lock()
	ignored := j.terminal || j.stalledAt != "" || j.ctx.Err() != nil
	if !ignored {
		j.stalledAt = path
	}
	j.mu.Unlock()
	if ignored {
		return
	}
	j.cancel()
}

func (j *job) stallError() error {
	j.mu.Lock()
	path := j.stalledAt
	j.mu.Unlock()
	if path == "" {
		return nil
	}
	return &files.Error{Code: codeStalled, Path: path, Err: errors.New(path + " stopped responding")}
}

func (j *job) holdTemp(path string, through FS) {
	j.mu.Lock()
	defer j.mu.Unlock()
	if j.temps == nil {
		j.temps = map[string]FS{}
	}
	j.temps[path] = through
}

func (j *job) dropTemp(path string) {
	j.mu.Lock()
	defer j.mu.Unlock()
	delete(j.temps, path)
}

func (j *job) discardTemps() {
	j.mu.Lock()
	temps := j.temps
	j.temps = nil
	j.mu.Unlock()
	for path, through := range temps {
		_ = through.Remove(path)
	}
}
