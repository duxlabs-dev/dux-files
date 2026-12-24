package netmount

import (
	"os"
	"path/filepath"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/duxlabs-dev/dux-files/core/internal/dbustest"
	"github.com/duxlabs-dev/dux-go/files"
	"github.com/godbus/dbus/v5"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

type fakeTracker struct {
	mu     sync.Mutex
	mounts []wireMount
	calls  []string
	// nil answers "already mounted"
	mount func(uri string, source wireSource) *dbus.Error
}

func (f *fakeTracker) ListMountableInfo() ([]Mountable, *dbus.Error) { return mountables, nil }

func (f *fakeTracker) ListMounts() ([]wireMount, *dbus.Error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Clone(f.mounts), nil
}

func (f *fakeTracker) LookupMount(spec wireSpec) (wireMount, *dbus.Error) {
	wanted := decodeSpec(spec)
	for _, mount := range f.mounts {
		if decodeSpec(mount.Spec).Items["type"] == wanted.Items["type"] {
			return mount, nil
		}
	}
	return wireMount{}, &dbus.Error{Name: unmappedGIOError + "16", Body: []any{"The specified location is not mounted"}}
}

func (f *fakeTracker) MountLocation(spec wireSpec, source wireSource) *dbus.Error {
	uri := URIOf(decodeSpec(spec), mountables)
	f.mu.Lock()
	f.calls = append(f.calls, uri)
	mount := f.mount
	f.mu.Unlock()
	if mount != nil {
		return mount(uri, source)
	}
	return &dbus.Error{Name: unmappedGIOError + "17", Body: []any{"Location is already mounted"}}
}

func (f *fakeTracker) onMount(mount func(string, wireSource) *dbus.Error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.mount = mount
}

func (f *fakeTracker) called() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Clone(f.calls)
}

type fakeBrowseMount struct {
	conn    *dbus.Conn
	entries [][]wireAttribute
}

func (f *fakeBrowseMount) Enumerate(sender dbus.Sender, path []byte, objPath string, attributes string, flags uint32, uri string) *dbus.Error {
	go func() {
		listener := f.conn.Object(string(sender), dbus.ObjectPath(objPath))
		_ = listener.Call(EnumeratorIface+".GotInfo", 0, f.entries).Err
		_ = listener.Call(EnumeratorIface+".Done", 0).Err
	}()
	return nil
}

func gvfsEntry(name, comment, target string, fileType uint32) []wireAttribute {
	return []wireAttribute{
		{Name: "standard::name", Value: dbus.MakeVariant(byteStringOf(name))},
		{Name: "standard::display-name", Value: dbus.MakeVariant(name)},
		{Name: "standard::type", Value: dbus.MakeVariant(fileType)},
		{Name: "standard::target-uri", Value: dbus.MakeVariant(target)},
		{Name: "smb::comment", Value: dbus.MakeVariant(comment)},
	}
}

func trackedService(t *testing.T, tracker *fakeTracker) *Service {
	t.Helper()
	address, _ := trackedBus(t, tracker)

	svc := NewService(nil, t.TempDir())
	conn, err := dbus.Connect(address, dbus.WithIncomingInterceptor(svc.intercept))
	require.NoError(t, err)
	t.Cleanup(func() { _ = conn.Close() })
	svc.conn = conn
	svc.mountables = mountables
	return svc
}

type snapshots chan Snapshot

func (p snapshots) Publish(_ string, data any) {
	if snapshot, ok := data.(Snapshot); ok {
		p <- snapshot
	}
}

func (p snapshots) next(t *testing.T) Snapshot {
	t.Helper()
	select {
	case snapshot := <-p:
		return snapshot
	case <-time.After(5 * time.Second):
		t.Fatal("no mounts snapshot published")
		return Snapshot{}
	}
}

func trackedBus(t *testing.T, tracker *fakeTracker) (string, *dbus.Conn) {
	t.Helper()
	address := dbustest.Bus(t)
	return address, ownTracker(t, address, tracker)
}

func ownTracker(t *testing.T, address string, tracker *fakeTracker) *dbus.Conn {
	t.Helper()
	daemon := dbustest.Connect(t, address)
	require.NoError(t, daemon.Export(tracker, TrackerPath, TrackerIface))
	for i, mount := range tracker.mounts {
		if mount.UserVisible {
			continue
		}
		tracker.mounts[i].DBusID = daemon.Names()[0]
		browse := &fakeBrowseMount{conn: daemon, entries: [][]wireAttribute{
			gvfsEntry("media", "Music and video", "smb://example/media", gioFileTypeMountable),
			gvfsEntry("Back up", "", "smb://wrong-host/Back%20up", gioFileTypeMountable),
			gvfsEntry("WORKGROUP", "", "smb://WORKGROUP/", 5),
		}}
		require.NoError(t, daemon.Export(browse, mount.ObjectPath, MountIface))
	}
	reply, err := daemon.RequestName(VfsBus, dbus.NameFlagDoNotQueue)
	require.NoError(t, err)
	require.Equal(t, dbus.RequestNameReplyPrimaryOwner, reply)
	return daemon
}

func gvfsMount(uri string, visible bool) wireMount {
	mount := fuselessMount(uri, visible)
	if visible {
		mount.FuseMountpoint = byteStringOf("/run/user/1000/gvfs/ftp:host=example")
	}
	return mount
}

func fuselessMount(uri string, visible bool) wireMount {
	spec, err := ParseURI(uri, mountables)
	if err != nil {
		panic(err)
	}
	return wireMount{
		DBusID:      ":1.9",
		ObjectPath:  "/org/gtk/vfs/mount/1",
		DisplayName: "probe",
		StableName:  "ftp:host=example",
		Icon:        ". GThemedIcon folder-remote folder",
		UserVisible: visible,
		Spec:        encodeSpec(spec),
	}
}

func TestConnectReusesAMountGvfsAlreadyHolds(t *testing.T) {
	tracker := &fakeTracker{mounts: []wireMount{gvfsMount("ftp://example/", true)}}
	svc := trackedService(t, tracker)

	connected, err := svc.Connect("ftp://example/pub", "", false)
	require.NoError(t, err)
	assert.Equal(t, "ftp:host=example", connected.Mount.ID)
	assert.Equal(t, "/run/user/1000/gvfs/ftp:host=example/pub", connected.Location)
}

func TestConnectReturnsTheCustomName(t *testing.T) {
	tracker := &fakeTracker{mounts: []wireMount{gvfsMount("ftp://example/", true)}}
	svc := trackedService(t, tracker)
	svc.reload(svc.conn)
	_, err := svc.Rename("ftp://example/", "NAS")
	require.NoError(t, err)

	connected, err := svc.Connect("ftp://example/pub", "", false)
	require.NoError(t, err)
	assert.Equal(t, "NAS", connected.Mount.Name)
}

func TestConnectListsTheSharesOfABareSMBServer(t *testing.T) {
	tracker := &fakeTracker{mounts: []wireMount{gvfsMount("smb://example/", false)}}
	svc := trackedService(t, tracker)

	connected, err := svc.Connect("smb://example", "", false)
	require.NoError(t, err)
	assert.Nil(t, connected.Mount)
	assert.Equal(t, "smb://example/", connected.Server)
	assert.Equal(t, []Share{
		{Name: "Back up", URI: "smb://example/Back%20up"},
		{Name: "media", URI: "smb://example/media", Comment: "Music and video"},
	}, connected.Shares)
}

func TestDaemonRestartDropsStaleMountsAndReloads(t *testing.T) {
	address, daemon := trackedBus(t, &fakeTracker{mounts: []wireMount{fuselessMount("ftp://example/", true)}})
	published := make(snapshots, 8)
	svc := NewService(published, t.TempDir())
	conn, err := dbus.Connect(address, dbus.WithIncomingInterceptor(svc.intercept))
	require.NoError(t, err)
	svc.run(conn)
	t.Cleanup(svc.Close)

	before := svc.Snapshot()
	require.True(t, before.Available)
	require.Len(t, before.Mounts, 1)
	assert.Empty(t, before.Mounts[0].Path)

	require.NoError(t, daemon.Close())
	gone := published.next(t)
	assert.False(t, gone.Available)
	assert.Equal(t, "gvfs is not running", gone.Reason)
	assert.Empty(t, gone.Mounts)
	assert.Empty(t, gone.Schemes)

	ownTracker(t, address, &fakeTracker{mounts: []wireMount{gvfsMount("ftp://example/", true)}})
	back := published.next(t)
	assert.True(t, back.Available)
	require.Len(t, back.Mounts, 1)
	assert.Equal(t, "/run/user/1000/gvfs/ftp:host=example", back.Mounts[0].Path)

	connected, err := svc.Connect("ftp://example/pub", "", false)
	require.NoError(t, err)
	assert.Equal(t, "/run/user/1000/gvfs/ftp:host=example/pub", connected.Location)
}

type fakeNetworkManager struct {
	t           *testing.T
	conn        *dbus.Conn
	state       uint32
	noAutoStart chan bool
}

func (f *fakeNetworkManager) Get(msg dbus.Message, _, _ string) (dbus.Variant, *dbus.Error) {
	f.emit(nmPath, f.state)
	f.noAutoStart <- msg.Flags&dbus.FlagNoAutoStart != 0
	return dbus.MakeVariant(f.state), nil
}

func (f *fakeNetworkManager) emit(path dbus.ObjectPath, state uint32) {
	assert.NoError(f.t, f.conn.Emit(path, nmStateChanged, state))
}

// A change that arrives during the first read must not be swallowed by it.
func TestNetworkWatchCallsUpWhenTheStateRisesIntoAConnectedState(t *testing.T) {
	address := dbustest.Bus(t)
	nm := &fakeNetworkManager{t: t, conn: dbustest.Connect(t, address), state: 70, noAutoStart: make(chan bool, 1)}
	require.NoError(t, nm.conn.Export(nm, nmPath, "org.freedesktop.DBus.Properties"))
	_, err := nm.conn.RequestName(nmName, dbus.NameFlagDoNotQueue)
	require.NoError(t, err)
	conn, err := dbus.Connect(address)
	require.NoError(t, err)
	ups := make(chan struct{}, 8)
	t.Cleanup(watchNetwork(conn, func() { ups <- struct{}{} }, func() {}).Stop)
	calls := func() (count int) {
		for {
			select {
			case <-ups:
				count++
			case <-time.After(200 * time.Millisecond):
				return count
			}
		}
	}

	require.True(t, <-nm.noAutoStart)
	assert.Equal(t, 1, calls(), "connected while the state was read")
	for i, step := range []struct {
		state uint32
		ups   int
	}{{70, 0}, {20, 0}, {40, 0}, {50, 1}, {70, 1}, {70, 0}} {
		nm.emit(nmPath, step.state)
		assert.Equal(t, step.ups, calls(), "step %d: state %d", i, step.state)
	}
}

type events struct {
	asks    chan Ask
	recents chan RecentServers
}

func (e events) Publish(_ string, data any) {
	switch event := data.(type) {
	case Ask:
		e.asks <- event
	case RecentServers:
		e.recents <- event
	}
}

// recent skips to the first published list that matches.
func (e events) recent(t *testing.T, match func(RecentServers) bool) RecentServers {
	t.Helper()
	deadline := time.After(5 * time.Second)
	for {
		select {
		case recent := <-e.recents:
			if match(recent) {
				return recent
			}
		case <-deadline:
			t.Fatal("no matching recent event")
		}
	}
}

type autoFixture struct {
	svc     *Service
	tracker *fakeTracker
	daemon  *dbus.Conn
	events  events
}

func autoService(t *testing.T, autoconnect ...string) autoFixture {
	t.Helper()
	bin := t.TempDir()
	getent := "#!/bin/sh\n[ \"$3\" = missing.invalid ] && exit 13\nexit 0\n"
	require.NoError(t, os.WriteFile(filepath.Join(bin, "getent"), []byte(getent), 0o700))
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))

	tracker := &fakeTracker{}
	address, daemon := trackedBus(t, tracker)
	published := events{asks: make(chan Ask, 8), recents: make(chan RecentServers, 64)}
	svc := NewService(published, t.TempDir())
	system := dbustest.Bus(t)
	svc.connectSystem = func() (*dbus.Conn, error) { return dbus.Connect(system) }
	conn, err := dbus.Connect(address, dbus.WithIncomingInterceptor(svc.intercept))
	require.NoError(t, err)
	svc.run(conn)
	t.Cleanup(svc.Close)

	for _, uri := range autoconnect {
		require.NoError(t, svc.servers.setAutoconnect(Server{URI: uri}, true))
	}
	return autoFixture{svc: svc, tracker: tracker, daemon: daemon, events: published}
}

func (f autoFixture) add(uri string) {
	mount := gvfsMount(uri, true)
	mount.DBusID = f.daemon.Names()[0]
	f.tracker.mu.Lock()
	defer f.tracker.mu.Unlock()
	f.tracker.mounts = append(f.tracker.mounts, mount)
}

// asking mounts a share once the caller's operation hands over a password.
func (f autoFixture) asking(uri string, source wireSource) *dbus.Error {
	var handled, aborted, anonymous bool
	var password, user, domain string
	var save uint32
	err := f.daemon.Object(source.DBusID, source.Path).
		Call(OpIface+".AskPassword", 0, "Enter password", "ana", "", uint32(needPassword|savingAllowed)).
		Store(&handled, &aborted, &password, &user, &domain, &anonymous, &save)
	if err != nil || aborted {
		return &dbus.Error{Name: unmappedGIOError + "30", Body: []any{"Password dialog cancelled"}}
	}
	f.add(uri)
	return nil
}

func (f autoFixture) reconnect(t *testing.T, uri string, answer Answer) error {
	t.Helper()
	done := make(chan error, 1)
	go func() {
		_, err := f.svc.Reconnect(uri)
		done <- err
	}()
	f.events.recent(t, func(recent RecentServers) bool {
		return slices.ContainsFunc(recent.Failures, func(failure Failure) bool { return failure.URI == uri && failure.Connecting })
	})
	select {
	case ask := <-f.events.asks:
		require.NoError(t, f.svc.Answer(ask.ID, answer))
	case <-time.After(5 * time.Second):
		t.Fatal("reconnect never asked")
	}
	return <-done
}

func TestAutoconnectFailuresAreListedUntilTheShareConnects(t *testing.T) {
	const nas, gone = "smb://ana@nas/media", "smb://ana@missing.invalid/media"
	f := autoService(t, gone, nas)
	f.tracker.onMount(f.asking)

	f.svc.runAutoconnect()

	failed := f.events.recent(t, func(recent RecentServers) bool { return len(recent.Failures) == 2 })
	assert.Equal(t, []Failure{{URI: nas, Reason: reasonPassword}, {URI: gone, Reason: reasonUnreachable}}, failed.Failures)
	assert.Empty(t, f.events.asks, "an automatic attempt never asks")

	err := f.reconnect(t, nas, Answer{Abort: true})
	assert.Equal(t, CodeCanceled, files.CodeOf(err))
	assert.Equal(t, failed.Failures, f.svc.Recent().Failures, "a cancelled reconnect keeps the reason")

	off := false
	require.NoError(t, f.reconnect(t, nas, Answer{Password: "x", Autoconnect: &off}))
	assert.Equal(t, []Failure{{URI: gone, Reason: reasonUnreachable}}, f.svc.Recent().Failures)
	kept := f.svc.hasAutoconnect(nas)
	assert.False(t, kept, "switched off in the dialog")

	for len(f.events.recents) > 0 {
		<-f.events.recents
	}
	f.add(gone)
	f.svc.reload(f.svc.connection())
	f.svc.publishMounts()
	f.events.recent(t, func(recent RecentServers) bool { return len(recent.Failures) == 0 })

	const picked = "smb://ana@nas/photos"
	done, on := make(chan error, 1), true
	go func() {
		_, err := f.svc.Connect(picked, "", false)
		done <- err
	}()
	require.NoError(t, f.svc.Answer((<-f.events.asks).ID, Answer{Password: "x", Autoconnect: &on}))
	require.NoError(t, <-done)
	kept = f.svc.hasAutoconnect(picked)
	assert.True(t, kept, "switched on in the Sign in dialog")
}

func TestANetworkChangeDuringAFailingAttemptTriesAgain(t *testing.T) {
	const uri = "ftp://nas/"
	f := autoService(t, uri)
	release := make(chan struct{})
	f.tracker.onMount(func(string, wireSource) *dbus.Error {
		<-release
		return &dbus.Error{Name: unmappedGIOError + "38", Body: []any{"Network is unreachable"}}
	})

	f.svc.runAutoconnect()
	require.Eventually(t, func() bool { return len(f.tracker.called()) == 1 }, 5*time.Second, 10*time.Millisecond)
	f.svc.attempt(uri)
	close(release)

	assert.Eventually(t, func() bool { return len(f.tracker.called()) == 2 }, 5*time.Second, 10*time.Millisecond)
}

func TestARefusedPasswordIsSentAgainOnlyAfterTheConnectionWasLost(t *testing.T) {
	const nas, gone = "ftp://ana@nas/", "ftp://ana@missing.invalid/"
	f := autoService(t, nas, gone)
	f.tracker.onMount(f.asking)
	system := dbustest.Bus(t)
	f.svc.connectSystem = func() (*dbus.Conn, error) { return dbus.Connect(system) }
	nm := &fakeNetworkManager{t: t, conn: dbustest.Connect(t, system)}
	_, err := nm.conn.RequestName(nmName, dbus.NameFlagDoNotQueue)
	require.NoError(t, err)
	f.svc.syncWatch()
	tries := func(uri string) (count int) {
		for _, called := range f.tracker.called() {
			if called == uri {
				count++
			}
		}
		return count
	}
	settled := func(recent RecentServers) bool {
		return len(recent.Failures) == 2 && !recent.Failures[0].Connecting && !recent.Failures[1].Connecting
	}

	nm.emit(nmPath, 70)
	f.events.recent(t, settled)

	nm.emit(nmPath, 40)
	nm.emit(nmPath, 70)
	assert.Eventually(t, func() bool { return tries(gone) == 2 }, 5*time.Second, 10*time.Millisecond, "unreachable is retried")
	f.events.recent(t, settled)
	assert.Equal(t, 1, tries(nas), "a blip keeps the refused password back")

	for _, state := range []uint32{20, 40, 70} {
		nm.emit(nmPath, state)
	}
	assert.Eventually(t, func() bool { return tries(nas) == 2 }, 5*time.Second, 10*time.Millisecond, "a new network gets one try")
}

func TestAShareKeepsAutoconnectWhenThePasswordCannotBeSaved(t *testing.T) {
	const uri = "ftp://ana@nas/"
	f := autoService(t, uri)
	f.tracker.onMount(func(uri string, source wireSource) *dbus.Error {
		asked := f.daemon.Object(source.DBusID, source.Path).
			Call(OpIface+".AskPassword", 0, "Enter password", "ana", "", uint32(needPassword))
		if asked.Err != nil {
			return dbus.MakeFailedError(asked.Err)
		}
		f.add(uri)
		return nil
	})

	signIn := func(connect func() error) {
		t.Helper()
		done := make(chan error, 1)
		go func() { done <- connect() }()
		select {
		case ask := <-f.events.asks:
			require.NoError(t, f.svc.Answer(ask.ID, Answer{Password: "x"}))
		case <-time.After(5 * time.Second):
			t.Fatal("never asked")
		}
		require.NoError(t, <-done)
	}

	signIn(func() error {
		_, err := f.svc.Reconnect(uri)
		return err
	})
	assert.True(t, f.svc.hasAutoconnect(uri), "after Reconnect")

	f.tracker.mu.Lock()
	f.tracker.mounts = nil
	f.tracker.mu.Unlock()
	f.svc.reload(f.svc.connection())

	signIn(func() error {
		_, err := f.svc.Connect(uri, "", false)
		return err
	})
	assert.True(t, f.svc.hasAutoconnect(uri), "after Connect")
}

type fakeUnmount func()

func (f fakeUnmount) Unmount(string, dbus.ObjectPath, uint32) *dbus.Error {
	f()
	return nil
}

func TestAShareDisconnectedByHandStaysOffUntilConnectedByHand(t *testing.T) {
	const uri = "ftp://nas/"
	f := autoService(t, uri)
	f.tracker.onMount(func(uri string, _ wireSource) *dbus.Error {
		f.add(uri)
		return nil
	})
	drop := fakeUnmount(func() {
		f.tracker.mu.Lock()
		defer f.tracker.mu.Unlock()
		f.tracker.mounts = nil
	})
	require.NoError(t, f.daemon.Export(drop, "/org/gtk/vfs/mount/1", MountIface))

	_, err := f.svc.Connect(uri, "", false)
	require.NoError(t, err)
	require.NoError(t, f.svc.Disconnect(uri))
	f.svc.runAutoconnect()
	time.Sleep(200 * time.Millisecond)
	assert.Len(t, f.tracker.called(), 1, "paused")

	_, err = f.svc.Connect(uri, "", false)
	require.NoError(t, err)
	drop()
	f.svc.reload(f.svc.connection())
	f.svc.runAutoconnect()
	assert.Eventually(t, func() bool { return len(f.tracker.called()) == 3 }, 5*time.Second, 10*time.Millisecond)
}

func TestTheNetworkIsWatchedOnlyWhileAShareHasAutoconnect(t *testing.T) {
	f := autoService(t)
	system := dbustest.Bus(t)
	var opened []*dbus.Conn
	f.svc.connectSystem = func() (*dbus.Conn, error) {
		conn, err := dbus.Connect(system)
		opened = append(opened, conn)
		return conn, err
	}
	f.add("ftp://one/")
	f.svc.reload(f.svc.connection())
	f.svc.mounts = append(f.svc.mounts, Mount{ID: "two", URI: "ftp://two/", Kind: KindNetwork})

	f.svc.startAutoconnect()
	assert.Empty(t, opened)

	require.NoError(t, f.svc.SetAutoconnect("ftp://one/", true))
	require.NoError(t, f.svc.SetAutoconnect("ftp://two/", true))
	require.Len(t, opened, 1)

	nm := &fakeNetworkManager{t: t, conn: dbustest.Connect(t, system)}
	_, err := nm.conn.RequestName(nmName, dbus.NameFlagDoNotQueue)
	require.NoError(t, err)
	f.svc.mu.Lock()
	f.svc.mounts = f.svc.mounts[:1]
	f.svc.mu.Unlock()
	nm.emit(nmPath, 70)
	assert.Eventually(t, func() bool { return slices.Equal(f.tracker.called(), []string{"ftp://two/"}) }, 5*time.Second, 10*time.Millisecond,
		"the network coming up connects what isn't mounted")

	require.NoError(t, f.svc.SetAutoconnect("ftp://one/", false))
	assert.True(t, opened[0].Connected())
	require.NoError(t, f.svc.SetAutoconnect("ftp://two/", false))
	assert.False(t, opened[0].Connected())
}

func TestOnlyWantedSharesAreTriedOnceAndCloseEndsTheAttempt(t *testing.T) {
	const uri = "ftp://slow/"
	f := autoService(t, uri, "ftp://paused/")
	require.NoError(t, f.svc.servers.remember(Server{URI: "ftp://plain/"}))
	f.svc.pause("ftp://paused/")
	release := make(chan struct{})
	t.Cleanup(func() { close(release) })
	f.tracker.onMount(func(string, wireSource) *dbus.Error {
		<-release
		return nil
	})

	f.svc.startAutoconnect()
	require.Eventually(t, func() bool { return len(f.tracker.called()) > 0 }, 5*time.Second, 10*time.Millisecond)
	f.svc.runAutoconnect()
	time.Sleep(200 * time.Millisecond)
	assert.Equal(t, []string{uri}, f.tracker.called())

	f.svc.Close()
	assert.Eventually(t, func() bool {
		f.svc.autoMu.Lock()
		defer f.svc.autoMu.Unlock()
		return len(f.svc.busy) == 0
	}, time.Second, 10*time.Millisecond)
	assert.Empty(t, f.svc.Recent().Failures)
}
