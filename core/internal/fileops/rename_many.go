package fileops

import (
	"context"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"syscall"

	"github.com/duxlabs-dev/dux-files/core/internal/pathutil"
	"github.com/duxlabs-dev/dux-files/core/internal/wire"
	"github.com/duxlabs-dev/dux-go/files"
)

const (
	clashTaken     = "taken"
	clashDuplicate = "duplicate"
)

func renamePairs(sources, names []string) ([]pair, error) {
	if len(sources) == 0 || len(sources) != len(names) {
		return nil, wire.Invalid("files.op.renameMany requires absolute paths and one name for each")
	}

	renamed := make(map[string]bool, len(sources))
	taken := make(map[string]bool, len(sources))
	pairs := make([]pair, 0, len(sources))
	for i, src := range sources {
		dst := filepath.Join(filepath.Dir(src), names[i])
		switch {
		case !pathutil.ValidName(names[i]):
			return nil, wire.Invalid("not a file name: " + names[i])
		case renamed[src]:
			return nil, wire.Invalid("listed twice: " + src)
		case taken[dst]:
			return nil, wire.Invalid("more than one item would be named " + names[i])
		}
		renamed[src] = true
		taken[dst] = true
		if src != dst {
			pairs = append(pairs, pair{src: src, dst: dst})
		}
	}
	for _, src := range sources {
		if holder := renamedAncestor(src, renamed); holder != "" {
			return nil, wire.Invalid("cannot rename " + src + " together with " + holder)
		}
	}
	return pairs, nil
}

func renamedAncestor(path string, renamed map[string]bool) string {
	for dir := filepath.Dir(path); dir != filepath.Dir(dir); dir = filepath.Dir(dir) {
		if renamed[dir] {
			return dir
		}
	}
	return ""
}

func (r *runner) renameMany() error {
	pairs := r.job.spec.pairs
	r.setTotals(len(pairs), 0, false)
	holders := renameHolders(pairs)
	if err := r.checkRenames(pairs, renameClashes(pairs, holders)); err != nil {
		return err
	}

	ordered, cycles := renameOrder(pairs, holders)
	if err := eachSource(r, ordered, func(p pair) error { return r.renameFrom(p.src, p) }); err != nil {
		return err
	}
	return eachSource(r, cycles, r.renameCycle)
}

func (r *runner) checkRenames(pairs []pair, clashes map[string]string) error {
	for i, p := range pairs {
		if i < len(r.job.spec.guards) && !r.job.spec.guards[i].matches(p.src) {
			return errors.New("changed since the operation it would replay: " + p.src)
		}
		if _, err := os.Lstat(p.src); errors.Is(err, fs.ErrNotExist) {
			return err
		}
		switch clashes[p.dst] {
		case clashTaken:
			return nameTaken(filepath.Base(p.dst))
		case clashDuplicate:
			return wire.Fail(files.CodeExists, "more than one item would be named %s", filepath.Base(p.dst))
		}
	}
	return nil
}

func nameTaken(name string) error {
	return wire.Fail(files.CodeExists, "a file named %s already exists", name)
}

func renameHolders(pairs []pair) map[string]string {
	renamed := make(map[string]bool, len(pairs))
	folded := make(map[string][]string, len(pairs))
	for _, p := range pairs {
		renamed[p.src] = true
		key := strings.ToLower(p.src)
		folded[key] = append(folded[key], p.src)
	}

	holders := make(map[string]string, len(pairs))
	for _, p := range pairs {
		if renamed[p.dst] {
			holders[p.dst] = p.dst
			continue
		}
		for _, src := range folded[strings.ToLower(p.dst)] {
			if sameEntry(src, p.dst) {
				holders[p.dst] = src
				break
			}
		}
	}
	return holders
}

func renameClashes(pairs []pair, holders map[string]string) map[string]string {
	clashes := map[string]string{}
	folded := make(map[string][]pair, len(pairs))
	for _, p := range pairs {
		key := strings.ToLower(p.dst)
		folded[key] = append(folded[key], p)
		if _, held := holders[p.dst]; held {
			continue
		}
		if _, err := os.Lstat(p.dst); err == nil {
			clashes[p.dst] = clashTaken
		}
	}
	for _, alike := range folded {
		if len(alike) < 2 || !slices.ContainsFunc(alike, func(p pair) bool { return foldsCase(p.src) }) {
			continue
		}
		for _, p := range alike {
			clashes[p.dst] = clashDuplicate
		}
	}
	return clashes
}

func foldsCase(path string) bool {
	dir, name := filepath.Split(path)
	for _, variant := range []string{strings.ToUpper(name), strings.ToLower(name)} {
		if variant != name && sameEntry(path, dir+variant) {
			return true
		}
	}
	return false
}

func onlyCaseDiffers(p pair) bool {
	return strings.EqualFold(p.src, p.dst) && sameEntry(p.src, p.dst)
}

func sameEntry(path, variant string) bool {
	info, err := os.Lstat(path)
	if err != nil {
		return false
	}
	other, err := os.Lstat(variant)
	if err != nil || !os.SameFile(info, other) {
		return false
	}
	stat, ok := info.Sys().(*syscall.Stat_t)
	if info.IsDir() || !ok || stat.Nlink < 2 {
		return true
	}
	return !listed(variant)
}

func listed(path string) bool {
	dir, err := os.Open(filepath.Dir(path))
	if err != nil {
		return false
	}
	defer dir.Close()
	names, _ := dir.Readdirnames(-1)
	return slices.Contains(names, filepath.Base(path))
}

func renameOrder(pairs []pair, holders map[string]string) (ordered []pair, cycles [][]pair) {
	place := func(p pair) string {
		if holder, held := holders[p.dst]; held {
			return holder
		}
		return p.dst
	}
	pending := make(map[string]pair, len(pairs))
	for _, p := range pairs {
		pending[place(p)] = p
	}

	follow := func(first pair) []pair {
		var chain []pair
		for p, ok := first, true; ok; p, ok = pending[p.src] {
			delete(pending, place(p))
			chain = append(chain, p)
		}
		return chain
	}
	for _, p := range pairs {
		if _, held := holders[p.dst]; !held {
			ordered = append(ordered, follow(p)...)
		}
	}
	for _, p := range pairs {
		if _, left := pending[place(p)]; left {
			cycles = append(cycles, follow(p))
		}
	}
	return ordered, cycles
}

func (r *runner) renameFrom(from string, p pair) error {
	if err := r.retry(p.src, func(fs FS) error { return fs.Rename(from, p.dst, true) }); err != nil {
		return err
	}
	r.remember(KindRenameMany, p.dst, p.src)
	r.noteCreated(p.dst, false)
	r.advance(p.dst, 1, 0)
	return nil
}

func (r *runner) renameCycle(cycle []pair) error {
	first := cycle[0]
	parked := r.tempPath(first.dst)
	parkedBy := local
	if err := r.retry(first.src, func(fs FS) error {
		parkedBy = fs
		return fs.Rename(first.src, parked, true)
	}); err != nil {
		return err
	}

	err := r.closeCycle(parked, cycle)
	if err == nil {
		return nil
	}
	if stranded := r.unpark(parkedBy, parked, first.src); stranded != nil {
		return stranded
	}
	return err
}

func (r *runner) closeCycle(parked string, cycle []pair) error {
	for _, p := range cycle[1:] {
		if r.job.closed() {
			return context.Canceled
		}
		if err := r.renameFrom(p.src, p); err != nil {
			return err
		}
	}
	if r.job.closed() {
		return context.Canceled
	}
	return r.renameFrom(parked, cycle[0])
}

func (r *runner) unpark(through FS, parked, home string) error {
	stem, ext := splitName(filepath.Base(home))
	landed := home
	err := through.Rename(parked, landed, true)
	for i := 2; errors.Is(err, fs.ErrExist); i++ {
		tail := " " + strconv.Itoa(i) + ext
		landed = filepath.Join(filepath.Dir(home), truncateName(stem, max(0, pathutil.MaxNameBytes-len(tail)))+tail)
		err = through.Rename(parked, landed, true)
	}

	switch {
	case errors.Is(err, fs.ErrNotExist):
		return err
	case err != nil:
		r.remember(KindRenameMany, parked, home)
		return err
	case landed != home:
		r.remember(KindRenameMany, landed, home)
	}
	return nil
}
