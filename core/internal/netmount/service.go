package netmount

import (
	"cmp"
	"context"
	"errors"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/duxlabs-dev/dux-files/core/internal/wire"

	"github.com/duxlabs-dev/dux-files/core/internal/location"
	"github.com/duxlabs-dev/dux-go/files"
	"github.com/duxlabs-dev/dux-go/log"
	"github.com/godbus/dbus/v5"
)

const (
	Topic            = "network"
	coalesceDelay    = 150 * time.Millisecond
	busIface         = "org.freedesktop.DBus"
	nameOwnerChanged = busIface + ".NameOwnerChanged"
	maxNameBytes     = 255
)

type Publisher interface {
	Publish(topic string, data any)
}

type Service struct {
	bus       Publisher
	servers   *serverStore
	opCounter atomic.Uint32
	stop      chan struct{}
	stopped   sync.Once

	readTables func() (mountinfo, fstab string)
	viewer     viewer
	tableWatch *tableWatch

	// ctx ends the automatic attempts on Close.
	ctx           context.Context
	cancel        context.CancelFunc
	connectSystem func() (*dbus.Conn, error)
	watchMu       sync.Mutex
	netWatch      *netWatch
	publishMu     sync.Mutex
	exportMu      sync.Mutex

	// autoMu is never held across D-Bus or store calls.
	autoMu   sync.Mutex
	busy     map[string]bool
	retry    map[string]bool
	paused   map[string]bool
	failures map[string]Failure

	mu         sync.RWMutex
	conn       *dbus.Conn
	mountables []Mountable
	mounts     []Mount
	kernel     []Mount
	available  bool
	reason     string
	ops        map[dbus.ObjectPath]*mountOp
	listers    map[dbus.ObjectPath]*enumerator
}

type Snapshot struct {
	Kind      string     `json:"kind"`
	Available bool       `json:"available"`
	Reason    string     `json:"reason,omitempty"`
	Schemes   []string   `json:"schemes"`
	Mounts    []Mount    `json:"mounts"`
	Portables []Portable `json:"portables"`
}

func NewService(bus Publisher, configDir string) *Service {
	ctx, cancel := context.WithCancel(context.Background())
	return &Service{
		ctx:           ctx,
		cancel:        cancel,
		connectSystem: func() (*dbus.Conn, error) { return dbus.ConnectSystemBus() },
		busy:          map[string]bool{},
		retry:         map[string]bool{},
		paused:        map[string]bool{},
		failures:      map[string]Failure{},

		bus:     bus,
		servers: newServerStore(configDir),
		stop:    make(chan struct{}),
		reason:  "gvfs is not running",
		ops:     map[dbus.ObjectPath]*mountOp{},
		listers: map[dbus.ObjectPath]*enumerator{},
	}
}

func (s *Service) Start() error {
	s.startKernel()

	conn, err := dbus.ConnectSessionBus(dbus.WithIncomingInterceptor(s.intercept))
	if err != nil {
		s.unavailable("the session bus is unavailable")
		return err
	}

	s.run(conn)
	s.startAutoconnect()
	return nil
}

func (s *Service) run(conn *dbus.Conn) {
	s.mu.Lock()
	s.conn = conn
	s.mu.Unlock()

	s.watch(conn)
	signals := make(chan *dbus.Signal, 16)
	conn.Signal(signals)

	s.reload(conn)
	go s.loop(conn, signals)
}

func (s *Service) watch(conn *dbus.Conn) {
	rules := [][]dbus.MatchOption{
		{dbus.WithMatchInterface(TrackerIface)},
		{dbus.WithMatchInterface(busIface), dbus.WithMatchMember("NameOwnerChanged"), dbus.WithMatchArg(0, VfsBus)},
	}
	for _, monitor := range portableMonitors {
		rules = append(rules, []dbus.MatchOption{dbus.WithMatchInterface(MonitorIface), dbus.WithMatchArg(0, monitor)})
	}
	for _, rule := range rules {
		if err := conn.AddMatchSignal(rule...); err != nil {
			log.Debugf("network: gvfs signals unavailable: %v", err)
		}
	}
}

func (s *Service) Close() {
	s.stopped.Do(func() {
		s.cancel()
		close(s.stop)
		if s.tableWatch != nil {
			s.tableWatch.Stop()
		}
		s.syncWatch()
	})
}

func (s *Service) startKernel() {
	s.viewer = currentViewer()
	s.readTables = readHostTables
	s.refreshKernel()

	watch, err := watchMountTable()
	if err != nil {
		log.Debugf("network: mount table watch unavailable: %v", err)
		return
	}
	s.tableWatch = watch
	go s.followMountTable(watch)
}

func (s *Service) followMountTable(watch *tableWatch) {
	defer watch.release()
	for watch.waitForChange() {
		time.Sleep(coalesceDelay)
		s.syncKernel()
	}
}

func (s *Service) refreshKernel() bool {
	if s.readTables == nil {
		return false
	}
	mountinfo, fstab := s.readTables()
	next := kernelMounts(parseMountinfo(mountinfo), parseFstab(fstab), s.viewer)

	s.mu.Lock()
	defer s.mu.Unlock()
	if slices.Equal(s.kernel, next) {
		return false
	}
	s.kernel = next
	return true
}

func (s *Service) syncKernel() {
	if s.refreshKernel() {
		s.publishMounts()
	}
}

func (s *Service) loop(conn *dbus.Conn, signals chan *dbus.Signal) {
	defer conn.Close()
	var flush <-chan time.Time

	for {
		select {
		case <-s.stop:
			return
		case sig, ok := <-signals:
			if !ok {
				return
			}
			if daemonLost(sig) {
				s.unavailable("gvfs is not running")
				s.publishMounts()
				continue
			}
			if !refreshes(sig.Name) {
				continue
			}
			if flush == nil {
				flush = time.After(coalesceDelay)
			}
		case <-flush:
			flush = nil
			s.reload(s.connection())
			s.publishMounts()
		}
	}
}

func refreshes(signal string) bool {
	switch signal {
	case TrackerIface + ".Mounted", TrackerIface + ".Unmounted", nameOwnerChanged:
		return true
	}
	return strings.HasPrefix(signal, MonitorIface+".Volume")
}

func daemonLost(sig *dbus.Signal) bool {
	if sig.Name != nameOwnerChanged || len(sig.Body) != 3 {
		return false
	}
	owner, _ := sig.Body[2].(string)
	return owner == ""
}

func (s *Service) reload(conn *dbus.Conn) {
	if conn == nil {
		return
	}
	tracker := conn.Object(VfsBus, TrackerPath)

	var mountables []Mountable
	if err := tracker.Call(TrackerIface+".ListMountableInfo", 0).Store(&mountables); err != nil {
		s.unavailable(reasonFor(err))
		log.Debugf("network: ListMountableInfo failed: %v", err)
		return
	}

	var rawMounts []wireMount
	if err := tracker.Call(TrackerIface+".ListMounts", 0).Store(&rawMounts); err != nil {
		s.unavailable(reasonFor(err))
		log.Debugf("network: ListMounts failed: %v", err)
		return
	}

	mounts := make([]Mount, 0, len(rawMounts))
	for _, raw := range rawMounts {
		if !raw.UserVisible {
			continue
		}
		mounts = append(mounts, decodeMount(raw, mountables))
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	s.mountables = mountables
	s.mounts = mounts
	s.available = true
	s.reason = ""
}

func (s *Service) Snapshot() Snapshot {
	names := s.servers.customNames()

	s.mu.RLock()
	defer s.mu.RUnlock()
	mounts := slices.Concat(s.mounts, s.kernel)
	for i := range s.mounts {
		mounts[i] = withCustomName(mounts[i], names)
	}
	return Snapshot{Kind: "mounts", Available: s.available, Reason: s.reason, Schemes: availableSchemes(s.mountables), Mounts: mounts}
}

func withCustomName(mount Mount, names map[string]string) Mount {
	mount.Name = cmp.Or(names[mount.URI], mount.Name)
	return mount
}

type Connected struct {
	Mount    *Mount  `json:"mount,omitempty"`
	Location string  `json:"location,omitempty"`
	Server   string  `json:"server,omitempty"`
	Shares   []Share `json:"shares"`
}

func (s *Service) Connect(uri, password string, autoconnect bool) (Connected, error) {
	conn := s.connection()
	if conn == nil {
		return Connected{}, wire.Fail(files.CodeNotSupported, "gvfs is not running")
	}

	remote := location.SplitPassword(strings.TrimSpace(uri))
	if password == "" {
		password = remote.Password
	}
	spec, err := ParseURI(remote.URI, s.mountableList())
	if err != nil {
		return Connected{}, err
	}
	op := s.newOp(remote.URI)
	op.password = password
	if spec.Type() == "smb-server" {
		return s.browse(conn, op, spec)
	}
	saved := s.savedAutoconnect(URIOf(spec, s.mountableList()))
	start := autoconnect || saved
	op.canAutoconnect, op.autoconnect, op.autoconnectSaved = true, start, saved
	mount, err := s.mount(context.Background(), conn, op, spec)
	if err != nil {
		return Connected{}, mountError(err)
	}
	// the Sign in dialog's choice wins over the request
	choice := op.autoconnectChoice()
	s.connected(mount, choice, autoconnect || choice != start)
	mount = withCustomName(mount, s.servers.customNames())
	return Connected{Mount: &mount, Location: LocationIn(mount, URIOf(spec, s.mountableList()))}, nil
}

// mount hands back D-Bus errors unwrapped, for failureFor.
func (s *Service) mount(ctx context.Context, conn *dbus.Conn, op *mountOp, spec Spec) (Mount, error) {
	if mount, found := s.mountedAt(spec); found {
		return mount, nil
	}
	if err := s.mountLocation(ctx, conn, op, spec); err != nil {
		return Mount{}, err
	}

	s.reload(conn)
	mount, found := s.findBySpec(spec)
	if !found {
		return Mount{}, wire.Fail(files.CodeNotSupported, "%s is mounted but gvfs offers no folder for it", op.uri)
	}
	s.remember(Server{URI: mount.URI, Name: mount.Name, Scheme: mount.Scheme})
	s.publishMounts()
	return mount, nil
}

// gvfsd-smb-browse keeps a server mount hidden and without a FUSE folder, so its shares are read over D-Bus.
func (s *Service) browse(conn *dbus.Conn, op *mountOp, spec Spec) (Connected, error) {
	if err := s.mountLocation(context.Background(), conn, op, spec); err != nil {
		return Connected{}, mountError(err)
	}

	var raw wireMount
	if err := conn.Object(VfsBus, TrackerPath).Call(TrackerIface+".LookupMount", 0, encodeSpec(spec)).Store(&raw); err != nil {
		return Connected{}, wrapDBus(err)
	}
	server := URIOf(spec, s.mountableList())
	shares, err := s.listShares(conn, raw, server)
	if err != nil {
		return Connected{}, err
	}
	s.remember(Server{URI: server, Name: raw.DisplayName, Scheme: SchemeOf(spec, s.mountableList())})
	s.publishRecent()
	return Connected{Server: server, Shares: shares}, nil
}

func (s *Service) mountLocation(ctx context.Context, conn *dbus.Conn, op *mountOp, spec Spec) error {
	if err := op.export(conn); err != nil {
		return &files.Error{Code: files.CodeIO, Err: err}
	}
	s.trackOp(op)
	defer s.releaseOp(op, conn)

	source := wireSource{DBusID: conn.Names()[0], Path: op.path}
	err := conn.Object(VfsBus, TrackerPath).CallWithContext(ctx, TrackerIface+".MountLocation", 0, encodeSpec(spec), source).Store()
	if alreadyMounted(err) {
		return nil
	}
	return err
}

func mountError(err error) error {
	var known *files.Error
	if errors.As(err, &known) {
		return err
	}
	return wrapDBus(err)
}

func (s *Service) remember(server Server) {
	if err := s.servers.remember(server); err != nil {
		log.Warnf("network: saving recent servers: %v", err)
	}
}

func (s *Service) Mount(id string) (Mount, error) {
	mount, found := s.find(id)
	switch {
	case !found:
		return Mount{}, wire.Fail(files.CodeNotFound, "unknown mount: %s", id)
	case mount.Mounted:
		return mount, nil
	}
	if err := mountKernel(mount); err != nil {
		return Mount{}, err
	}

	s.syncKernel()
	current, _ := s.find(mount.ID)
	if !current.Mounted {
		return Mount{}, wire.Fail(files.CodeIO, "%s did not mount", mount.Path)
	}
	return current, nil
}

func (s *Service) unmountKernel(mount Mount) error {
	if !mount.Mounted {
		return nil
	}
	if err := runMountCommand("umount", mount.Path); err != nil {
		return err
	}
	s.syncKernel()
	return nil
}

func (s *Service) Disconnect(id string) error {
	mount, found := s.find(id)
	switch {
	case !found:
		return wire.Fail(files.CodeNotFound, "unknown mount: %s", id)
	case mount.Kernel:
		return s.unmountKernel(mount)
	}

	conn := s.connection()
	if conn == nil {
		return wire.Fail(files.CodeNotSupported, "gvfs is not running")
	}

	op := s.newOp(mount.URI)
	if err := op.export(conn); err != nil {
		return &files.Error{Code: files.CodeIO, Err: err}
	}
	s.trackOp(op)
	defer s.releaseOp(op, conn)

	if err := conn.Object(mount.dbusID, mount.object).Call(MountIface+".Unmount", 0, conn.Names()[0], op.path, uint32(0)).Store(); err != nil {
		return wrapDBus(err)
	}

	s.pause(mount.URI)
	s.reload(conn)
	s.publishMounts()
	return nil
}

func (s *Service) Rename(id, name string) (Mount, error) {
	mount, found := s.find(id)
	switch {
	case !found:
		return Mount{}, wire.Fail(files.CodeNotFound, "unknown mount: %s", id)
	case mount.Kernel:
		return Mount{}, wire.Fail(files.CodeNotSupported, "kernel mounts take their name from /etc/fstab")
	case mount.Kind != KindNetwork:
		return Mount{}, wire.Fail(files.CodeNotSupported, "only network shares can be renamed")
	}

	name, err := cleanName(name)
	if err != nil {
		return Mount{}, err
	}
	if name == mount.Name {
		name = ""
	}
	if err := s.servers.rename(Server{URI: mount.URI, Name: mount.Name, Scheme: mount.Scheme}, name); err != nil {
		return Mount{}, &files.Error{Code: files.CodeIO, Err: err}
	}

	s.publishMounts()
	mount.Name = cmp.Or(name, mount.Name)
	return mount, nil
}

func cleanName(name string) (string, error) {
	name = strings.TrimSpace(name)
	switch {
	case !utf8.ValidString(name):
		return "", wire.Invalid("the name is not valid UTF-8")
	case strings.ContainsFunc(name, unicode.IsControl):
		return "", wire.Invalid("the name cannot contain control characters")
	case len(name) > maxNameBytes:
		return "", wire.Invalid("the name is too long")
	}
	return name, nil
}

func (s *Service) Answer(id string, answer Answer) error {
	path, _, ok := cutLast(id, "/")
	if !ok {
		return wire.Fail(files.CodeInvalid, "unknown question: %s", id)
	}

	s.mu.RLock()
	op := s.ops[dbus.ObjectPath(path)]
	s.mu.RUnlock()

	if op == nil || !op.answer(id, answer) {
		return wire.Fail(files.CodeInvalid, "question %s is no longer waiting", id)
	}
	return nil
}

func (s *Service) Forget(uri string) {
	_, named := s.servers.customNames()[uri]
	if err := s.servers.forget(uri); err != nil {
		log.Warnf("network: saving recent servers: %v", err)
	}
	s.clearState(uri)
	s.syncWatch()
	s.publishRecent()
	if named {
		s.publishMounts()
	}
}

func (s *Service) find(id string) (Mount, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, mount := range slices.Concat(s.mounts, s.kernel) {
		if mount.ID == id || mount.URI == id || mount.Path == id {
			return mount, true
		}
	}
	return Mount{}, false
}

func (s *Service) mountedAt(spec Spec) (Mount, bool) {
	uri := URIOf(spec, s.mountableList())

	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, mount := range s.mounts {
		if covers(mount.URI, uri) {
			return mount, true
		}
	}
	return Mount{}, false
}

func covers(root, uri string) bool {
	rest, ok := strings.CutPrefix(uri, strings.TrimSuffix(root, "/"))
	return ok && (rest == "" || strings.HasPrefix(rest, "/"))
}

func (s *Service) savedAutoconnect(uri string) bool {
	return slices.ContainsFunc(s.servers.autoconnected(), func(server Server) bool { return covers(server.URI, uri) })
}

func (s *Service) findBySpec(spec Spec) (Mount, bool) {
	uri := URIOf(spec, s.mountableList())

	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, mount := range s.mounts {
		if mount.URI == uri {
			return mount, true
		}
	}
	for _, mount := range s.mounts {
		if strings.HasPrefix(uri, mount.URI) {
			return mount, true
		}
	}
	return Mount{}, false
}

func (s *Service) mountableList() []Mountable {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.mountables
}

func (s *Service) connection() *dbus.Conn {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.conn
}

// godbus's Export reads its object map unlocked, and mounts run concurrently.
func (s *Service) export(conn *dbus.Conn, handler any, path dbus.ObjectPath, iface string) error {
	s.exportMu.Lock()
	defer s.exportMu.Unlock()
	return conn.Export(handler, path, iface)
}

func (s *Service) trackOp(op *mountOp) {
	s.mu.Lock()
	s.ops[op.path] = op
	s.mu.Unlock()
}

func (s *Service) releaseOp(op *mountOp, conn *dbus.Conn) {
	s.mu.Lock()
	delete(s.ops, op.path)
	s.mu.Unlock()
	op.release(conn)
}

func (s *Service) unavailable(reason string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.available = false
	s.reason = reason
	s.mounts = nil
	s.mountables = nil
}

func (s *Service) publishMounts() {
	// Portables waits on D-Bus, so the snapshot comes after it: an older one could overwrite a newer publish.
	portables := s.Portables()
	snapshot := s.Snapshot()
	snapshot.Portables = portables
	s.publish(snapshot)
	s.dropMountedFailures()
}

func (s *Service) publish(data any) {
	if s.bus == nil {
		return
	}
	s.bus.Publish(Topic, data)
}

func reasonFor(err error) string {
	if call, ok := err.(dbus.Error); ok && call.Name == "org.freedesktop.DBus.Error.ServiceUnknown" {
		return "gvfs is not installed"
	}
	return "gvfs is not running"
}

func cutLast(value, sep string) (string, string, bool) {
	index := strings.LastIndex(value, sep)
	if index < 0 {
		return value, "", false
	}
	return value[:index], value[index+len(sep):], true
}
