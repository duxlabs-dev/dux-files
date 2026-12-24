package netmount

import (
	"context"
	"errors"
	"maps"
	"net/netip"
	"net/url"
	"os/exec"
	"slices"
	"time"

	"github.com/duxlabs-dev/dux-files/core/internal/sandbox"
	"github.com/duxlabs-dev/dux-files/core/internal/wire"

	"github.com/duxlabs-dev/dux-go/files"
	"github.com/duxlabs-dev/dux-go/log"
)

const resolveTimeout = 5 * time.Second

var unattendedTimeout = 45 * time.Second

type RecentServers struct {
	Kind     string    `json:"kind,omitempty"`
	Servers  []Server  `json:"servers"`
	Failures []Failure `json:"failures"`
}

func (s *Service) Recent() RecentServers {
	recent := RecentServers{Servers: append([]Server{}, s.servers.list()...), Failures: []Failure{}}
	for _, server := range recent.Servers {
		if !server.Autoconnect || s.isMounted(server.URI) {
			continue
		}
		s.autoMu.Lock()
		failure, failed := s.failures[server.URI]
		s.autoMu.Unlock()
		if failed {
			recent.Failures = append(recent.Failures, failure)
		}
	}
	return recent
}

func (s *Service) publishRecent() {
	// an older list must not arrive after a newer one
	s.publishMu.Lock()
	defer s.publishMu.Unlock()

	recent := s.Recent()
	recent.Kind = "recent"
	s.publish(recent)
}

func (s *Service) SetAutoconnect(id string, enabled bool) error {
	mount, found := s.find(id)
	server := Server{URI: mount.URI, Name: mount.Name, Scheme: mount.Scheme}
	switch {
	case found && (mount.Kernel || mount.Kind != KindNetwork):
		return wire.Fail(files.CodeNotSupported, "only network shares can connect automatically")
	case found:
	case !enabled && slices.ContainsFunc(s.servers.list(), func(saved Server) bool { return saved.URI == id }):
		server = Server{URI: id}
	default:
		return wire.Fail(files.CodeNotFound, "unknown mount: %s", id)
	}

	if err := s.servers.setAutoconnect(server, enabled); err != nil {
		return &files.Error{Code: files.CodeIO, Err: err}
	}
	s.clearState(server.URI)
	s.syncWatch()
	s.publishRecent()
	return nil
}

func (s *Service) Reconnect(uri string) (Mount, error) {
	if !s.hasAutoconnect(uri) {
		return Mount{}, wire.Fail(files.CodeNotFound, "no autoconnect share: %s", uri)
	}
	conn := s.connection()
	if conn == nil {
		return Mount{}, wire.Fail(files.CodeNotSupported, "gvfs is not running")
	}
	if !s.claim(uri, false) {
		return Mount{}, wire.Fail(files.CodeBusy, "already connecting")
	}
	failed := true
	var failure *Failure
	defer func() { s.release(uri, failed, failure) }()

	op := s.newOp(uri)
	op.canAutoconnect, op.autoconnect, op.autoconnectSaved = true, true, true

	var mount Mount
	spec, err := ParseURI(uri, s.mountableList())
	if err == nil {
		mount, err = s.mount(context.Background(), conn, op, spec)
	}
	if err == nil {
		choice := op.autoconnectChoice()
		s.connected(mount, choice, !choice)
		failed = false
		return withCustomName(mount, s.servers.customNames()), nil
	}

	wrapped := mountError(err)
	if files.CodeOf(wrapped) != CodeCanceled {
		failure = s.failureToList(uri, err, false)
	}
	return Mount{}, wrapped
}

// connected follows a mount the user asked for; store says whether choice has to be saved.
func (s *Service) connected(mount Mount, choice, store bool) {
	s.clearState(mount.URI)
	if store {
		if err := s.servers.setAutoconnect(Server{URI: mount.URI, Name: mount.Name, Scheme: mount.Scheme}, choice); err != nil {
			log.Warnf("network: saving autoconnect: %v", err)
		}
	}
	s.syncWatch()
	s.publishRecent()
}

func (s *Service) startAutoconnect() {
	if len(s.servers.autoconnected()) == 0 {
		return
	}
	go func() {
		s.syncWatch()
		s.runAutoconnect()
	}()
}

// syncWatch keeps the NetworkManager watch running only while a share has autoconnect.
func (s *Service) syncWatch() {
	s.watchMu.Lock()
	defer s.watchMu.Unlock()

	wanted := s.ctx.Err() == nil && len(s.servers.autoconnected()) > 0
	switch {
	case wanted && s.netWatch == nil:
		conn, err := s.connectSystem()
		if err != nil {
			log.Debugf("network: the system bus is unavailable: %v", err)
			return
		}
		s.netWatch = watchNetwork(conn, s.runAutoconnect, s.networkLost)
	case !wanted && s.netWatch != nil:
		s.netWatch.Stop()
		s.netWatch = nil
	}
}

// Stopping the watch waits for this and networkLost, so neither may take watchMu.
func (s *Service) runAutoconnect() {
	for _, server := range s.servers.autoconnected() {
		if s.due(server.URI) {
			go s.attempt(server.URI)
		}
	}
}

func (s *Service) networkLost() {
	s.autoMu.Lock()
	defer s.autoMu.Unlock()
	for uri, failure := range s.failures {
		failure.networkLost = true
		s.failures[uri] = failure
	}
}

// due reports whether an automatic attempt for uri is wanted right now.
func (s *Service) due(uri string) bool {
	s.autoMu.Lock()
	failure := s.failures[uri]
	// repeating a refused password can lock the account, so it waits for the connection to be lost
	held := s.paused[uri] || failure.Reason == reasonPassword && !failure.networkLost
	s.autoMu.Unlock()
	return !held && s.hasAutoconnect(uri) && s.Snapshot().Available && !s.isMounted(uri)
}

func (s *Service) attempt(uri string) {
	if s.ctx.Err() != nil || !s.claim(uri, true) {
		return
	}
	failed := true
	var failure *Failure
	defer func() { s.release(uri, failed, failure) }()

	conn := s.connection()
	op := s.newOp(uri)
	op.unattended = true
	spec, err := ParseURI(uri, s.mountableList())
	if err == nil {
		ctx, cancel := context.WithTimeout(s.ctx, unattendedTimeout)
		defer cancel()
		err = s.mountLocation(ctx, conn, op, spec)
	}
	if err != nil {
		failure = s.failureToList(uri, err, op.askedPassword())
		return
	}

	failed = false
	s.reload(conn)
	s.publishMounts()
}

// claim reserves uri for one connect and shows its failure as connecting.
// An automatic caller that finds it taken is remembered for release.
func (s *Service) claim(uri string, automatic bool) bool {
	s.autoMu.Lock()
	if s.busy[uri] {
		if automatic {
			s.retry[uri] = true
		}
		s.autoMu.Unlock()
		return false
	}
	s.busy[uri] = true
	failure, failed := s.failures[uri]
	if failed {
		failure.Connecting = true
		s.failures[uri] = failure
	}
	s.autoMu.Unlock()

	if failed {
		s.publishRecent()
	}
	return true
}

// release ends a claim and lists its failure in one step, so a listed share can be claimed again.
// A network change that arrived during a failed connect gets its own attempt.
func (s *Service) release(uri string, failed bool, failure *Failure) {
	s.autoMu.Lock()
	retry := s.retry[uri]
	delete(s.retry, uri)
	delete(s.busy, uri)
	previous := s.failures[uri]
	changed := failure != nil || previous.Connecting
	switch {
	case failure != nil:
		s.failures[uri] = *failure
	case previous.Connecting:
		previous.Connecting = false
		s.failures[uri] = previous
	}
	s.autoMu.Unlock()

	if changed {
		s.publishRecent()
	}
	if failed && retry && s.due(uri) {
		go s.attempt(uri)
	}
}

func (s *Service) pause(uri string) {
	s.autoMu.Lock()
	defer s.autoMu.Unlock()
	s.paused[uri] = true
}

func (s *Service) clearState(uri string) {
	s.autoMu.Lock()
	defer s.autoMu.Unlock()
	delete(s.failures, uri)
	delete(s.paused, uri)
}

func (s *Service) dropFailure(uri string) bool {
	s.autoMu.Lock()
	defer s.autoMu.Unlock()
	_, failed := s.failures[uri]
	delete(s.failures, uri)
	return failed
}

// Another app can mount a failed share, and gvfs's signal is all that says so.
func (s *Service) dropMountedFailures() {
	s.autoMu.Lock()
	failed := slices.Collect(maps.Keys(s.failures))
	s.autoMu.Unlock()

	dropped := false
	for _, uri := range failed {
		if s.isMounted(uri) && s.dropFailure(uri) {
			dropped = true
		}
	}
	if dropped {
		s.publishRecent()
	}
}

// failureToList returns nil for a share that shouldn't be listed as failed.
func (s *Service) failureToList(uri string, err error, askedPassword bool) *Failure {
	failure := failureFor(err, askedPassword)
	// gvfsd-smb asks for a password before it looks the host up
	if failure.Reason != reasonUnreachable && unresolvable(s.ctx, uri) {
		failure = Failure{Reason: reasonUnreachable}
	}
	failure.URI = uri

	if !s.hasAutoconnect(uri) || s.ctx.Err() != nil || s.isMounted(uri) {
		return nil
	}
	return &failure
}

func (s *Service) hasAutoconnect(uri string) bool {
	return slices.ContainsFunc(s.servers.autoconnected(), func(server Server) bool { return server.URI == uri })
}

func (s *Service) isMounted(uri string) bool {
	spec, err := ParseURI(uri, s.mountableList())
	if err != nil {
		return false
	}
	_, mounted := s.mountedAt(spec)
	return mounted
}

// getent goes through NSS, so .local names resolve; Go's resolver skips mDNS without cgo.
func unresolvable(ctx context.Context, uri string) bool {
	// a sandbox without network can't resolve what the host's gvfs can
	if sandbox.Current().Sandboxed {
		return false
	}
	parsed, err := url.Parse(uri)
	if err != nil || parsed.Hostname() == "" {
		return false
	}
	// ssh resolves Host aliases from ~/.ssh/config itself, which NSS doesn't know
	if parsed.Scheme == "sftp" || parsed.Scheme == "ssh" {
		return false
	}
	host := parsed.Hostname()
	if _, err := netip.ParseAddr(host); err == nil {
		return false
	}

	ctx, cancel := context.WithTimeout(ctx, resolveTimeout)
	defer cancel()
	var exit *exec.ExitError
	err = exec.CommandContext(ctx, "getent", "ahosts", "--", host).Run()
	// glibc exits 2 or 13 for a host it can't find, and an mDNS miss can outlast the timeout;
	// 1 is a usage error and says nothing about the host
	return errors.As(err, &exit) && exit.ExitCode() != 1
}
