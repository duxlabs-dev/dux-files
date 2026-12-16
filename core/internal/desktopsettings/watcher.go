// Package desktopsettings follows the desktop portal settings the UI mirrors.
package desktopsettings

import (
	"os"
	"sync"

	"github.com/duxlabs-dev/dux-go/log"
	"github.com/godbus/dbus/v5"

	"github.com/duxlabs-dev/dux-files/core/internal/icontheme"
)

const (
	ColorSchemeTopic = "colorScheme"
	IconThemeTopic   = "iconTheme"

	portalDest     = "org.freedesktop.portal.Desktop"
	portalPath     = "/org/freedesktop/portal/desktop"
	settingsIface  = "org.freedesktop.portal.Settings"
	appearanceNS   = "org.freedesktop.appearance"
	colorSchemeKey = "color-scheme"
	interfaceNS    = "org.gnome.desktop.interface"
	iconThemeKey   = "icon-theme"
)

type Publisher func(topic string, data any)

type ColorScheme struct {
	Available   bool   `json:"available"`
	ColorScheme uint32 `json:"colorScheme"`
}

type IconTheme struct {
	Theme string `json:"theme"`
}

type Watcher struct {
	publish Publisher
	conn    *dbus.Conn

	mu        sync.RWMutex
	available bool
	scheme    uint32
	iconTheme string
}

func New(publish Publisher) *Watcher {
	return &Watcher{publish: publish}
}

func (w *Watcher) ColorScheme() ColorScheme {
	w.mu.RLock()
	defer w.mu.RUnlock()
	return ColorScheme{Available: w.available, ColorScheme: w.scheme}
}

// IconTheme names the theme the portal reports, or the one the desktop's settings files name without it.
func (w *Watcher) IconTheme() IconTheme {
	w.mu.RLock()
	theme := w.iconTheme
	w.mu.RUnlock()
	if theme != "" {
		return IconTheme{Theme: theme}
	}
	home, _ := os.UserHomeDir()
	return IconTheme{Theme: icontheme.Theme(home)}
}

func (w *Watcher) Start() error {
	conn, err := dbus.ConnectSessionBus()
	if err != nil {
		return err
	}

	settings := conn.Object(portalDest, portalPath)
	scheme, schemeErr := readOne(settings, appearanceNS, colorSchemeKey)
	theme, themeErr := readOne(settings, interfaceNS, iconThemeKey)
	if schemeErr != nil && themeErr != nil {
		conn.Close()
		return schemeErr
	}

	w.mu.Lock()
	if value, ok := asUint32(scheme); ok && schemeErr == nil {
		w.available = true
		w.scheme = value
	}
	if value, ok := asString(theme); ok && themeErr == nil {
		w.iconTheme = value
	}
	w.mu.Unlock()

	if err := conn.AddMatchSignal(
		dbus.WithMatchInterface(settingsIface),
		dbus.WithMatchMember("SettingChanged"),
	); err != nil {
		conn.Close()
		return err
	}

	signals := make(chan *dbus.Signal, 16)
	conn.Signal(signals)
	w.conn = conn
	go w.loop(signals)
	return nil
}

func (w *Watcher) Close() {
	if w.conn == nil {
		return
	}
	w.conn.Close()
	w.conn = nil
}

func readOne(settings dbus.BusObject, namespace, key string) (dbus.Variant, error) {
	var variant dbus.Variant
	err := settings.Call(settingsIface+".ReadOne", 0, namespace, key).Store(&variant)
	return variant, err
}

func (w *Watcher) loop(signals chan *dbus.Signal) {
	for sig := range signals {
		if sig.Name != settingsIface+".SettingChanged" || len(sig.Body) < 3 {
			continue
		}

		namespace, _ := sig.Body[0].(string)
		key, _ := sig.Body[1].(string)
		variant, ok := sig.Body[2].(dbus.Variant)
		if !ok {
			continue
		}

		switch {
		case namespace == appearanceNS && key == colorSchemeKey:
			w.colorSchemeChanged(variant)
		case namespace == interfaceNS && key == iconThemeKey:
			w.iconThemeChanged(variant)
		}
	}
	log.Debug("desktop settings signal channel closed")
}

func (w *Watcher) colorSchemeChanged(variant dbus.Variant) {
	scheme, ok := asUint32(variant)
	if !ok {
		return
	}

	w.mu.Lock()
	changed := !w.available || w.scheme != scheme
	w.available = true
	w.scheme = scheme
	w.mu.Unlock()

	if changed && w.publish != nil {
		w.publish(ColorSchemeTopic, w.ColorScheme())
	}
}

func (w *Watcher) iconThemeChanged(variant dbus.Variant) {
	theme, ok := asString(variant)
	if !ok {
		return
	}

	w.mu.Lock()
	changed := w.iconTheme != theme
	w.iconTheme = theme
	w.mu.Unlock()

	if changed && w.publish != nil {
		w.publish(IconThemeTopic, w.IconTheme())
	}
}

func asUint32(v dbus.Variant) (uint32, bool) {
	switch val := v.Value().(type) {
	case uint32:
		return val, true
	case dbus.Variant:
		return asUint32(val)
	}
	return 0, false
}

func asString(v dbus.Variant) (string, bool) {
	switch val := v.Value().(type) {
	case string:
		return val, true
	case dbus.Variant:
		return asString(val)
	}
	return "", false
}
