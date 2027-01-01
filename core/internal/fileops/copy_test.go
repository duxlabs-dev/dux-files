package fileops

import (
	"io"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/duxlabs-dev/dux-files/core/internal/testfs"

	"github.com/stretchr/testify/require"
)

func TestReadDirByNameKeepsEntriesItCannotStat(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root bypasses permission bits")
	}
	dir := t.TempDir()
	testfs.Write(t, filepath.Join(dir, "b.sock"), "")
	testfs.Write(t, filepath.Join(dir, "a.txt"), "")
	require.NoError(t, os.Chmod(dir, 0o444))
	t.Cleanup(func() { _ = os.Chmod(dir, 0o755) })

	entries, err := readDirByName(dir)
	require.NoError(t, err)
	require.Len(t, entries, 2)
	require.Equal(t, "a.txt", entries[0].Name())
	require.Equal(t, "b.sock", entries[1].Name())
	require.False(t, entries[1].Type().IsRegular(), "an entry of unknown type must not join a batched copy")
	_, err = entries[1].Info()
	require.ErrorIs(t, err, os.ErrPermission)
}

func TestCopyPreservesModeAndTime(t *testing.T) {
	root := t.TempDir()
	src := testfs.Write(t, filepath.Join(root, "src", "note.txt"), "hello")
	require.NoError(t, os.Chmod(src, 0o640))
	stamp := time.Now().Add(-48 * time.Hour).Truncate(time.Second)
	require.NoError(t, os.Chtimes(src, stamp, stamp))
	dest := filepath.Join(root, "dest")
	require.NoError(t, os.Mkdir(dest, 0o755))

	manager, bus := newHarness(t)
	view := run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})

	require.Equal(t, StateDone, view.State)
	require.Equal(t, "hello", testfs.Read(t, filepath.Join(dest, "note.txt")))
	require.Equal(t, "hello", testfs.Read(t, src))

	info, err := os.Lstat(filepath.Join(dest, "note.txt"))
	require.NoError(t, err)
	require.Equal(t, os.FileMode(0o640), info.Mode().Perm())
	require.Equal(t, stamp.Unix(), info.ModTime().Unix())
	require.Empty(t, tempsIn(t, dest))
}

func TestCopyTreeKeepsSymlinksAsLinks(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	testfs.Write(t, filepath.Join(src, "inner", "a.txt"), "a")
	require.NoError(t, os.Symlink("inner/a.txt", filepath.Join(src, "link")))
	require.NoError(t, os.Symlink("/nowhere", filepath.Join(src, "broken")))
	dest := filepath.Join(root, "dest")
	require.NoError(t, os.Mkdir(dest, 0o755))

	manager, bus := newHarness(t)
	view := run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})
	require.Equal(t, StateDone, view.State)

	target, err := os.Readlink(filepath.Join(dest, "src", "link"))
	require.NoError(t, err)
	require.Equal(t, "inner/a.txt", target)

	broken, err := os.Lstat(filepath.Join(dest, "src", "broken"))
	require.NoError(t, err)
	require.NotZero(t, broken.Mode()&os.ModeSymlink)
	require.Equal(t, "a", testfs.Read(t, filepath.Join(dest, "src", "inner", "a.txt")))
}

func TestMoveSameDeviceRenames(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	testfs.Write(t, filepath.Join(src, "deep", "a.txt"), "a")
	dest := filepath.Join(root, "dest")
	require.NoError(t, os.Mkdir(dest, 0o755))

	manager, bus := newHarness(t)
	view := run(t, manager, bus, spec{kind: KindMove, sources: []string{src}, dest: dest})

	require.Equal(t, StateDone, view.State)
	require.Equal(t, "a", testfs.Read(t, filepath.Join(dest, "src", "deep", "a.txt")))
	_, err := os.Lstat(src)
	require.True(t, os.IsNotExist(err))
	require.Zero(t, view.Progress.BytesTotal)
}

func TestMoveCrossDeviceCopiesAndRemoves(t *testing.T) {
	root := t.TempDir()
	dest := otherDevice(t, root)
	src := filepath.Join(root, "src")
	testfs.Write(t, filepath.Join(src, "a.txt"), "a")
	testfs.Write(t, filepath.Join(src, "sub", "b.txt"), "bb")

	manager, bus := newHarness(t)
	view := run(t, manager, bus, spec{kind: KindMove, sources: []string{src}, dest: dest})

	require.Equal(t, StateDone, view.State)
	require.Equal(t, "a", testfs.Read(t, filepath.Join(dest, "src", "a.txt")))
	require.Equal(t, "bb", testfs.Read(t, filepath.Join(dest, "src", "sub", "b.txt")))
	_, err := os.Lstat(src)
	require.True(t, os.IsNotExist(err))
	require.Equal(t, int64(3), view.Progress.BytesTotal)
	require.Empty(t, tempsIn(t, filepath.Join(dest, "src")))
}

func TestConflictReplaceKeepBothSkip(t *testing.T) {
	cases := []struct {
		action Action
		body   string
		extra  string
	}{
		{ActionReplace, "new", ""},
		{ActionSkip, "old", ""},
		{ActionKeepBoth, "old", "a (copy).txt"},
	}

	for _, tc := range cases {
		t.Run(string(tc.action), func(t *testing.T) {
			root := t.TempDir()
			src := testfs.Write(t, filepath.Join(root, "src", "a.txt"), "new")
			dest := filepath.Join(root, "dest")
			testfs.Write(t, filepath.Join(dest, "a.txt"), "old")

			manager, bus := newHarness(t)
			bus.onConflict = func(c Conflict) Answer { return Answer{ID: c.ID, Action: tc.action} }
			view := run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})

			require.Equal(t, StateDone, view.State)
			require.Equal(t, tc.body, testfs.Read(t, filepath.Join(dest, "a.txt")))
			if tc.extra == "" {
				require.Empty(t, tempsIn(t, dest))
				return
			}
			require.Equal(t, "new", testfs.Read(t, filepath.Join(dest, tc.extra)))
		})
	}
}

func TestConflictMergeKeepsExistingChildren(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src", "shared")
	testfs.Write(t, filepath.Join(src, "new.txt"), "new")
	dest := filepath.Join(root, "dest")
	testfs.Write(t, filepath.Join(dest, "shared", "old.txt"), "old")

	manager, bus := newHarness(t)
	var asked int
	bus.onConflict = func(c Conflict) Answer {
		asked++
		require.Contains(t, c.Actions, ActionMerge)
		return Answer{ID: c.ID, Action: ActionMerge, ApplyToAll: true}
	}
	view := run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})

	require.Equal(t, StateDone, view.State)
	require.Equal(t, 1, asked)
	require.Equal(t, "old", testfs.Read(t, filepath.Join(dest, "shared", "old.txt")))
	require.Equal(t, "new", testfs.Read(t, filepath.Join(dest, "shared", "new.txt")))
}

func TestConflictMergeForTheRestStillAsksAboutFiles(t *testing.T) {
	cases := []struct {
		name        string
		kind        Kind
		otherDevice bool
	}{
		{"copy", KindCopy, false},
		{"move", KindMove, false},
		{"move across devices", KindMove, true},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			src := filepath.Join(root, "src", "shared")
			testfs.Write(t, filepath.Join(src, "plugins", "a.txt"), "new")
			testfs.Write(t, filepath.Join(src, "plugins", "b.txt"), "new")
			dest := filepath.Join(root, "dest")
			if tc.otherDevice {
				dest = otherDevice(t, root)
			}
			plugins := filepath.Join(dest, "shared", "plugins")
			testfs.Write(t, filepath.Join(plugins, "a.txt"), "old")
			testfs.Write(t, filepath.Join(plugins, "b.txt"), "old")
			testfs.Write(t, filepath.Join(plugins, "kept.txt"), "kept")

			manager, bus := newHarness(t)
			var folders, files int
			bus.onConflict = func(c Conflict) Answer {
				if slices.Contains(c.Actions, ActionMerge) {
					folders++
					return Answer{ID: c.ID, Action: ActionMerge, ApplyToAll: true}
				}
				files++
				return Answer{ID: c.ID, Action: ActionReplace, ApplyToAll: true}
			}
			bus.onFailure = func(f Failure) Answer { return Answer{ID: f.ID, Action: ActionCancel} }
			view := run(t, manager, bus, spec{kind: tc.kind, sources: []string{src}, dest: dest})

			require.Equal(t, StateDone, view.State)
			require.Empty(t, bus.kinds("error"))
			require.Equal(t, 1, folders)
			require.Equal(t, 1, files)
			require.Equal(t, "new", testfs.Read(t, filepath.Join(plugins, "a.txt")))
			require.Equal(t, "new", testfs.Read(t, filepath.Join(plugins, "b.txt")))
			require.Equal(t, "kept", testfs.Read(t, filepath.Join(plugins, "kept.txt")))
			require.Empty(t, tempsIn(t, plugins))

			_, err := os.Lstat(src)
			require.Equal(t, tc.kind == KindMove, os.IsNotExist(err))
		})
	}
}

func TestConflictReplaceFilesForTheRestStillAsksAboutFolders(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	testfs.Write(t, filepath.Join(src, "a.txt"), "new")
	testfs.Write(t, filepath.Join(src, "shared", "b.txt"), "new")
	dest := filepath.Join(root, "dest")
	testfs.Write(t, filepath.Join(dest, "a.txt"), "old")
	testfs.Write(t, filepath.Join(dest, "shared", "b.txt"), "old")
	testfs.Write(t, filepath.Join(dest, "shared", "kept.txt"), "kept")

	manager, bus := newHarness(t)
	var folders int
	bus.onConflict = func(c Conflict) Answer {
		if slices.Contains(c.Actions, ActionMerge) {
			folders++
			return Answer{ID: c.ID, Action: ActionMerge}
		}
		return Answer{ID: c.ID, Action: ActionReplace, ApplyToAll: true}
	}
	view := run(t, manager, bus, spec{
		kind:    KindCopy,
		sources: []string{filepath.Join(src, "a.txt"), filepath.Join(src, "shared")},
		dest:    dest,
	})

	require.Equal(t, StateDone, view.State)
	require.Equal(t, 1, folders)
	require.Equal(t, "new", testfs.Read(t, filepath.Join(dest, "a.txt")))
	require.Equal(t, "new", testfs.Read(t, filepath.Join(dest, "shared", "b.txt")))
	require.Equal(t, "kept", testfs.Read(t, filepath.Join(dest, "shared", "kept.txt")))
}

func TestConflictApplyToAllAsksOnce(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	testfs.Write(t, filepath.Join(src, "a.txt"), "new")
	testfs.Write(t, filepath.Join(src, "b.txt"), "new")
	dest := filepath.Join(root, "dest")
	testfs.Write(t, filepath.Join(dest, "a.txt"), "old")
	testfs.Write(t, filepath.Join(dest, "b.txt"), "old")

	manager, bus := newHarness(t)
	var asked int
	bus.onConflict = func(c Conflict) Answer {
		asked++
		return Answer{ID: c.ID, Action: ActionSkip, ApplyToAll: true}
	}
	view := run(t, manager, bus, spec{
		kind:    KindCopy,
		sources: []string{filepath.Join(src, "a.txt"), filepath.Join(src, "b.txt")},
		dest:    dest,
	})

	require.Equal(t, 1, asked)
	require.Equal(t, 2, view.Skipped)
	require.Equal(t, "old", testfs.Read(t, filepath.Join(dest, "b.txt")))
}

func TestErrorPausesAndSkips(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	testfs.Write(t, filepath.Join(src, "a.txt"), "a")
	dest := filepath.Join(root, "dest")
	require.NoError(t, os.Mkdir(dest, 0o755))

	manager, bus := newHarness(t)
	var seen Failure
	bus.onFailure = func(f Failure) Answer {
		seen = f
		return Answer{ID: f.ID, Action: ActionSkip}
	}
	view := run(t, manager, bus, spec{
		kind:    KindCopy,
		sources: []string{filepath.Join(src, "missing.txt"), filepath.Join(src, "a.txt")},
		dest:    dest,
	})

	require.Equal(t, StateDone, view.State)
	require.Equal(t, "ENOENT", seen.Code)
	require.False(t, seen.Escalatable)
	require.Equal(t, 1, view.Skipped)
	require.Equal(t, "a", testfs.Read(t, filepath.Join(dest, "a.txt")))
}

func TestDeniedErrorIsEscalatable(t *testing.T) {
	if os.Getuid() == 0 {
		t.Skip("root ignores mode bits")
	}
	root := t.TempDir()
	src := testfs.Write(t, filepath.Join(root, "a.txt"), "a")
	dest := filepath.Join(root, "locked")
	require.NoError(t, os.Mkdir(dest, 0o500))

	manager, bus := newHarness(t)
	manager.SetElevator(&fakeElevator{})
	var seen Failure
	bus.onFailure = func(f Failure) Answer {
		seen = f
		return Answer{ID: f.ID, Action: ActionCancel}
	}
	run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})

	require.Equal(t, "EACCES", seen.Code)
	require.True(t, seen.Escalatable)
	require.Contains(t, seen.Actions, ActionRetryElevated)
}

func TestCancelMidCopyLeavesNoTempFile(t *testing.T) {
	slowCopies(t)

	root := t.TempDir()
	src := testfs.Write(t, filepath.Join(root, "big.bin"), string(make([]byte, 512<<10)))
	dest := otherDevice(t, root)

	manager, bus := newHarness(t)
	job := manager.enqueue(spec{kind: KindCopy, sources: []string{src}, dest: dest})

	require.Eventually(t, func() bool { return job.view().Progress.BytesDone > 0 }, 10*time.Second, time.Millisecond)
	require.NoError(t, manager.Cancel(job.id))

	view := bus.wait(t, job.id)
	require.True(t, view.Cancelled)
	require.Empty(t, tempsIn(t, dest))
	_, err := os.Lstat(filepath.Join(dest, "big.bin"))
	require.True(t, os.IsNotExist(err))
}

func TestCancelledCrossDeviceMoveReportsTheSplit(t *testing.T) {
	slowCopies(t)

	root := t.TempDir()
	src := filepath.Join(root, "src")
	testfs.Write(t, filepath.Join(src, "a.txt"), "a")
	testfs.Write(t, filepath.Join(src, "b.bin"), string(make([]byte, 512<<10)))
	dest := otherDevice(t, root)

	manager, bus := newHarness(t)
	job := manager.enqueue(spec{kind: KindMove, sources: []string{src}, dest: dest})

	require.Eventually(t, func() bool { return job.view().Progress.BytesDone > 1 }, 10*time.Second, time.Millisecond)
	require.NoError(t, manager.Cancel(job.id))
	view := bus.wait(t, job.id)

	require.True(t, view.Cancelled)
	require.Equal(t, "a", testfs.Read(t, filepath.Join(dest, "src", "a.txt")))
	_, err := os.Lstat(filepath.Join(src, "a.txt"))
	require.True(t, os.IsNotExist(err), "moved file stays moved")
	require.FileExists(t, filepath.Join(src, "b.bin"), "unfinished file stays at the source")
	require.Empty(t, tempsIn(t, filepath.Join(dest, "src")))
}

type stalledFS struct {
	FS
	resume, closed chan struct{}
}

func (s stalledFS) Open(string) (io.ReadCloser, error) { return stalledSource(s), nil }

type stalledSource stalledFS

func (s stalledSource) Read([]byte) (int, error) {
	<-s.resume
	return 0, io.ErrUnexpectedEOF
}

func (s stalledSource) Close() error {
	close(s.closed)
	return nil
}

func stallReads(t *testing.T) stalledFS {
	t.Helper()
	real, grace, timeout := local, cancelGrace, stallTimeout
	stalled := stalledFS{FS: real, resume: make(chan struct{}), closed: make(chan struct{})}
	local, cancelGrace, stallTimeout = stalled, 20*time.Millisecond, 20*time.Millisecond
	t.Cleanup(func() { local, cancelGrace, stallTimeout = real, grace, timeout })
	return stalled
}

func replaceOverStalledSource(t *testing.T) (*job, *testBus, string) {
	t.Helper()
	root := t.TempDir()
	src := testfs.Write(t, filepath.Join(root, "big.bin"), "new")
	dest := filepath.Join(root, "dest")
	testfs.Write(t, filepath.Join(dest, "big.bin"), "old")

	manager, bus := newHarness(t)
	bus.onConflict = func(c Conflict) Answer { return Answer{ID: c.ID, Action: ActionReplace} }
	return manager.enqueue(spec{kind: KindCopy, sources: []string{src}, dest: dest}), bus, dest
}

func TestCancelFinishesAJobBlockedInARead(t *testing.T) {
	stalled := stallReads(t)
	job, bus, dest := replaceOverStalledSource(t)

	require.Eventually(t, func() bool { return len(tempsIn(t, dest)) == 1 }, 10*time.Second, time.Millisecond)
	require.NoError(t, job.mgr.Cancel(job.id))

	view := bus.wait(t, job.id)
	require.Equal(t, StateDone, view.State)
	require.True(t, view.Cancelled)
	require.Eventually(t, func() bool { return len(tempsIn(t, dest)) == 0 }, 10*time.Second, time.Millisecond, "the temp file goes while the read is still blocked")

	close(stalled.resume)
	<-stalled.closed
	require.Equal(t, "old", testfs.Read(t, filepath.Join(dest, "big.bin")))
}

func TestStalledReadOnANetworkMountFailsTheJob(t *testing.T) {
	stalled := stallReads(t)
	share, err := filepath.EvalSymlinks(t.TempDir())
	require.NoError(t, err)
	mountTable(t, "98 22 0:55 / "+share+" rw - nfs nas:/export rw\n")

	src := testfs.Write(t, filepath.Join(share, "big.bin"), "new")
	dest := filepath.Join(t.TempDir(), "dest")
	testfs.Write(t, filepath.Join(dest, "big.bin"), "old")

	manager, bus := newHarness(t)
	bus.onConflict = func(c Conflict) Answer { return Answer{ID: c.ID, Action: ActionReplace} }
	view := run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})

	require.Equal(t, StateFailed, view.State)
	require.Equal(t, "ETIMEDOUT", view.Code)
	require.Contains(t, view.Error, src)
	require.False(t, view.Cancelled)
	require.Eventually(t, func() bool { return len(tempsIn(t, dest)) == 0 }, 10*time.Second, time.Millisecond)

	close(stalled.resume)
	<-stalled.closed
	require.Equal(t, "old", testfs.Read(t, filepath.Join(dest, "big.bin")))
}

func TestOnlyNetworkMountsGetADeadline(t *testing.T) {
	root, err := filepath.EvalSymlinks(t.TempDir())
	require.NoError(t, err)
	share := filepath.Join(root, "share")
	testfs.Write(t, filepath.Join(share, "a.txt"), "")
	testfs.Write(t, filepath.Join(root, "local", "a.txt"), "")
	require.NoError(t, os.Symlink(share, filepath.Join(root, "link")))
	mountTable(t, "98 22 0:55 / "+share+" rw - cifs //nas/share rw\n")

	local := filepath.Join(root, "local")
	cases := map[string]struct {
		spec spec
		want bool
	}{
		"local to local":         {spec{sources: []string{filepath.Join(local, "a.txt")}, dest: local}, false},
		"source on the share":    {spec{sources: []string{filepath.Join(share, "a.txt")}, dest: local}, true},
		"the share itself":       {spec{sources: []string{share}, dest: local}, true},
		"dest on the share":      {spec{sources: []string{filepath.Join(local, "a.txt")}, dest: share}, true},
		"through a symlink":      {spec{sources: []string{filepath.Join(root, "link", "a.txt")}, dest: local}, true},
		"dest through a symlink": {spec{sources: []string{filepath.Join(local, "a.txt")}, dest: filepath.Join(root, "link")}, true},
		"replayed pair":          {spec{pairs: []pair{{src: filepath.Join(local, "a.txt"), dst: filepath.Join(share, "b.txt")}}}, true},
	}
	for name, tc := range cases {
		t.Run(name, func(t *testing.T) {
			require.Equal(t, tc.want, tc.spec.onNetwork())
		})
	}
}

func TestUniquePathNaming(t *testing.T) {
	root := t.TempDir()
	testfs.Write(t, filepath.Join(root, "a.txt"), "")
	require.Equal(t, filepath.Join(root, "a (copy).txt"), uniquePath(filepath.Join(root, "a.txt")))

	testfs.Write(t, filepath.Join(root, "a (copy).txt"), "")
	require.Equal(t, filepath.Join(root, "a (copy 2).txt"), uniquePath(filepath.Join(root, "a.txt")))

	testfs.Write(t, filepath.Join(root, ".bashrc"), "")
	require.Equal(t, filepath.Join(root, ".bashrc (copy)"), uniquePath(filepath.Join(root, ".bashrc")))

	testfs.Write(t, filepath.Join(root, "notes"), "")
	require.Equal(t, filepath.Join(root, "notes (copy)"), uniquePath(filepath.Join(root, "notes")))

	testfs.Write(t, filepath.Join(root, "site.tar.gz"), "")
	require.Equal(t, filepath.Join(root, "site (copy).tar.gz"), uniquePath(filepath.Join(root, "site.tar.gz")))
}

func TestTruncateNameKeepsRunesWhole(t *testing.T) {
	require.Equal(t, "abc", truncateName("abc", 64))
	require.Equal(t, "abcd", truncateName("abcdef", 4))
	require.Equal(t, "ab", truncateName("abéé", 3))
	long := strings.Repeat("x", 240) + ".txt"
	require.Less(t, len(filepath.Base((&runner{job: &job{id: "j1"}}).tempPath(long))), 255)
}

func TestTempNameNeverEndsInSpaceOrDot(t *testing.T) {
	r := &runner{job: &job{id: "j1"}}
	for _, name := range []string{
		"A" + strings.Repeat(" ", 119) + ".test",
		"B" + strings.Repeat(".", 100) + "txt",
		"C" + strings.Repeat(" .", 60) + "md",
		strings.Repeat(" ", 100) + "D",
	} {
		base := filepath.Base(r.tempPath(filepath.Join("/media/key", name)))
		require.False(t, strings.HasSuffix(base, " ") || strings.HasSuffix(base, "."), "%q", base)
	}
}

func TestTransferOntoItselfKeepsTheSource(t *testing.T) {
	root := t.TempDir()
	testfs.Write(t, filepath.Join(root, "dir", "inner.txt"), "keep me")
	testfs.Write(t, filepath.Join(root, "a.txt"), "keep me too")
	sources := []string{filepath.Join(root, "dir"), filepath.Join(root, "a.txt")}
	manager, bus := newHarness(t)
	bus.onConflict = func(c Conflict) Answer {
		t.Errorf("asked about %s", c.Target.Path)
		return Answer{ID: c.ID, Action: ActionReplace}
	}

	moved := run(t, manager, bus, spec{kind: KindMove, sources: sources, dest: root})
	require.Equal(t, StateDone, moved.State)
	require.False(t, moved.Undoable)
	require.Equal(t, "keep me", testfs.Read(t, filepath.Join(root, "dir", "inner.txt")))
	require.Equal(t, "keep me too", testfs.Read(t, filepath.Join(root, "a.txt")))

	copied := run(t, manager, bus, spec{kind: KindCopy, sources: sources, dest: root})
	require.Equal(t, StateDone, copied.State)
	require.Equal(t, "keep me", testfs.Read(t, filepath.Join(root, "dir", "inner.txt")))
	require.Equal(t, "keep me", testfs.Read(t, filepath.Join(root, "dir (copy)", "inner.txt")))
	require.Equal(t, "keep me too", testfs.Read(t, filepath.Join(root, "a (copy).txt")))
}

func TestFinishedJobsReportMovedEntries(t *testing.T) {
	root := t.TempDir()
	testfs.Write(t, filepath.Join(root, "photos", "a.jpg"), "a")
	testfs.Write(t, filepath.Join(root, "note.txt"), "n")
	require.NoError(t, os.MkdirAll(filepath.Join(root, "archive"), 0o755))
	manager, bus := newHarness(t)

	renamed := run(t, manager, bus, spec{kind: KindRename, scope: "w1", sources: []string{filepath.Join(root, "photos")}, name: "pictures"})
	require.Equal(t, StateDone, renamed.State)
	require.Equal(t, []Moved{{From: filepath.Join(root, "photos"), To: filepath.Join(root, "pictures")}}, renamed.Moved)

	moved := run(t, manager, bus, spec{kind: KindMove, scope: "w1", sources: []string{filepath.Join(root, "pictures"), filepath.Join(root, "note.txt")}, dest: filepath.Join(root, "archive")})
	require.Equal(t, StateDone, moved.State)
	require.Equal(t, []Moved{
		{From: filepath.Join(root, "pictures"), To: filepath.Join(root, "archive", "pictures")},
		{From: filepath.Join(root, "note.txt"), To: filepath.Join(root, "archive", "note.txt")},
	}, moved.Moved)

	undone := undo(t, manager, bus, "w1")
	require.Equal(t, []Moved{
		{From: filepath.Join(root, "archive", "pictures"), To: filepath.Join(root, "pictures")},
		{From: filepath.Join(root, "archive", "note.txt"), To: filepath.Join(root, "note.txt")},
	}, undone.Moved)

	copied := run(t, manager, bus, spec{kind: KindCopy, scope: "w1", sources: []string{filepath.Join(root, "pictures")}, dest: filepath.Join(root, "archive")})
	require.Equal(t, StateDone, copied.State)
	require.Empty(t, copied.Moved)

	grouped := run(t, manager, bus, spec{kind: KindNewFolderWith, scope: "w1", sources: []string{filepath.Join(root, "pictures"), filepath.Join(root, "note.txt")}, dest: root, name: "Group"})
	require.Equal(t, StateDone, grouped.State)
	require.Equal(t, []Moved{
		{From: filepath.Join(root, "pictures"), To: filepath.Join(root, "Group", "pictures")},
		{From: filepath.Join(root, "note.txt"), To: filepath.Join(root, "Group", "note.txt")},
	}, grouped.Moved)
}

func TestCopyDropsSpecialModeBits(t *testing.T) {
	root := t.TempDir()
	src := testfs.Write(t, filepath.Join(root, "src", "tool"), "#!/bin/sh\n")
	require.NoError(t, os.Chmod(src, 0o750|os.ModeSetuid|os.ModeSetgid|os.ModeSticky))
	dest := filepath.Join(root, "dest")
	require.NoError(t, os.Mkdir(dest, 0o755))

	manager, bus := newHarness(t)
	view := run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})
	require.Equal(t, StateDone, view.State, view.Error)

	info, err := os.Lstat(filepath.Join(dest, "tool"))
	require.NoError(t, err)
	require.Equal(t, os.FileMode(0o750), info.Mode().Perm())
	require.Zero(t, info.Mode()&(os.ModeSetuid|os.ModeSetgid|os.ModeSticky))
}

func TestCopyFolderOfManyFilesKeepsEachOne(t *testing.T) {
	previous := rangeChunk
	rangeChunk = 64 << 10
	t.Cleanup(func() { rangeChunk = previous })

	root := t.TempDir()
	src := filepath.Join(root, "src")
	stamp := time.Now().Add(-48 * time.Hour).Truncate(time.Second)
	bodies := map[string]string{"above-one-range.bin": strings.Repeat("x", 200<<10)}
	for i := range 24 {
		bodies["f"+strconv.Itoa(i)+".bin"] = strings.Repeat(strconv.Itoa(i), 1+i*1000)
	}
	for name, body := range bodies {
		path := testfs.Write(t, filepath.Join(src, name), body)
		require.NoError(t, os.Chmod(path, 0o640))
		require.NoError(t, os.Chtimes(path, stamp, stamp))
	}
	dest := filepath.Join(root, "dest")
	require.NoError(t, os.Mkdir(dest, 0o755))

	manager, bus := newHarness(t)
	view := run(t, manager, bus, spec{kind: KindCopy, sources: []string{src}, dest: dest})

	require.Equal(t, StateDone, view.State)
	require.Equal(t, len(bodies)+1, view.Progress.FilesDone)
	for name, body := range bodies {
		copied := filepath.Join(dest, "src", name)
		require.Equal(t, body, testfs.Read(t, copied), name)
		info, err := os.Lstat(copied)
		require.NoError(t, err)
		require.Equal(t, os.FileMode(0o640), info.Mode().Perm(), name)
		require.Equal(t, stamp.Unix(), info.ModTime().Unix(), name)
	}
	require.Empty(t, tempsIn(t, filepath.Join(dest, "src")))
}
