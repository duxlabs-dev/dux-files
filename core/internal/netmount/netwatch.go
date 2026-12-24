package netmount

import (
	"context"
	"time"

	"github.com/duxlabs-dev/dux-go/log"
	"github.com/godbus/dbus/v5"
)

const (
	nmName         = "org.freedesktop.NetworkManager"
	nmIface        = nmName
	nmPath         = dbus.ObjectPath("/org/freedesktop/NetworkManager")
	nmStateChanged = nmIface + ".StateChanged"
	// NM_STATE_CONNECTING: anything below has no connection, not even one being set up
	nmConnecting = uint32(40)
	// NM_STATE_CONNECTED_LOCAL: a server on the LAN is reachable without internet access
	nmConnectedLocal = uint32(50)
	nmCallTimeout    = 2 * time.Second
)

type netWatch struct {
	conn *dbus.Conn
	done chan struct{}
}

// watchNetwork takes over conn. It calls up each time NetworkManager reports a better connected state
// and lost when it reports that there is no connection.
func watchNetwork(conn *dbus.Conn, up, lost func()) *netWatch {
	w := &netWatch{conn: conn, done: make(chan struct{})}
	signals := make(chan *dbus.Signal, 16)
	conn.Signal(signals)

	ctx, cancel := context.WithTimeout(context.Background(), nmCallTimeout)
	defer cancel()
	err := conn.AddMatchSignalContext(ctx,
		dbus.WithMatchSender(nmName),
		dbus.WithMatchObjectPath(nmPath),
		dbus.WithMatchInterface(nmIface),
		dbus.WithMatchMember("StateChanged"),
	)
	if err != nil {
		log.Debugf("network: NetworkManager signals unavailable: %v", err)
		close(w.done)
		return w
	}
	go w.follow(signals, up, lost)
	return w
}

// Stop waits for a running callback, so neither may call it.
func (w *netWatch) Stop() {
	_ = w.conn.Close()
	<-w.done
}

func (w *netWatch) follow(signals <-chan *dbus.Signal, up, lost func()) {
	defer close(w.done)

	var last uint32
	changed := false
	handle := func(sig *dbus.Signal) {
		state, ok := nmState(sig)
		if !ok {
			return
		}
		switch {
		case state < nmConnecting:
			lost()
		case state >= nmConnectedLocal && state > last:
			up()
		}
		last, changed = state, true
	}

	current := w.state()
	// a change that arrived during the read still counts, so it is handled before the read state applies
	for len(signals) > 0 {
		handle(<-signals)
	}
	if !changed {
		last = current
	}
	for sig := range signals {
		handle(sig)
	}
}

func (w *netWatch) state() uint32 {
	ctx, cancel := context.WithTimeout(context.Background(), nmCallTimeout)
	defer cancel()

	var value dbus.Variant
	err := w.conn.Object(nmName, nmPath).
		CallWithContext(ctx, "org.freedesktop.DBus.Properties.Get", dbus.FlagNoAutoStart, nmIface, "State").
		Store(&value)
	if err != nil {
		log.Debugf("network: NetworkManager state unavailable: %v", err)
		return 0
	}
	state, _ := value.Value().(uint32)
	return state
}

func nmState(sig *dbus.Signal) (uint32, bool) {
	if sig == nil || sig.Path != nmPath || sig.Name != nmStateChanged || len(sig.Body) != 1 {
		return 0, false
	}
	state, ok := sig.Body[0].(uint32)
	return state, ok
}
