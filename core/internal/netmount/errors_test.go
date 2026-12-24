package netmount

import (
	"context"
	"errors"
	"testing"

	"github.com/duxlabs-dev/dux-go/files"
	"github.com/godbus/dbus/v5"
	"github.com/stretchr/testify/assert"
)

func TestWrapDBusMapsTheGIOCodeNotTheLocalisedText(t *testing.T) {
	cases := []struct {
		name string
		text string
		code files.Code
	}{
		{unmappedGIOError + "14", "Zugriff verweigert", files.CodeAccess},
		{unmappedGIOError + "19", "Vorgang abgebrochen", CodeCanceled},
		{unmappedGIOError + "26", "Datei ist belegt", files.CodeBusy},
		{unmappedGIOError + "0", "Failed to mount Windows share: Connection refused", files.CodeIO},
		{"org.freedesktop.DBus.Error.Failed", "Device is busy", files.CodeBusy},
	}
	for _, tc := range cases {
		err := wrapDBus(dbus.Error{Name: tc.name, Body: []any{tc.text}})
		assert.Equal(t, tc.code, files.CodeOf(err), tc.name)
		assert.EqualError(t, errors.Unwrap(err), tc.text)
	}
}

func TestFailureForNamesTheReason(t *testing.T) {
	gio := func(code, text string) error { return dbus.Error{Name: unmappedGIOError + code, Body: []any{text}} }
	cases := []struct {
		name          string
		err           error
		askedPassword bool
		want          Failure
	}{
		{"asked for a password", gio("14", "Password dialog cancelled"), true, Failure{Reason: reasonPassword}},
		{"host not found", gio("28", "Kein Host"), false, Failure{Reason: reasonUnreachable}},
		{"text only", gio("0", "Failed to mount Windows share: No route to host"), false, Failure{Reason: reasonUnreachable}},
		{"sftp", gio("0", "Connection failed"), false, Failure{Reason: reasonUnreachable}},
		{"deadline", context.DeadlineExceeded, false, Failure{Reason: reasonUnreachable}},
		{"denied", gio("14", "Permission denied"), false, Failure{Reason: reasonOther, Message: "Permission denied"}},
	}
	for _, tc := range cases {
		assert.Equal(t, tc.want, failureFor(tc.err, tc.askedPassword), tc.name)
	}
}
