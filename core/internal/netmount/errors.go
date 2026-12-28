package netmount

import (
	"context"
	"errors"
	"slices"
	"strconv"
	"strings"

	"github.com/duxlabs-dev/dux-files/core/internal/wire"

	"github.com/duxlabs-dev/dux-files/core/internal/dbusutil"
	"github.com/duxlabs-dev/dux-go/files"
	"github.com/godbus/dbus/v5"
)

const CodeCanceled files.Code = "ECANCELED"

const (
	reasonPassword    = "password"
	reasonUnreachable = "unreachable"
	reasonOther       = "other"
)

type Failure struct {
	URI        string `json:"uri"`
	Reason     string `json:"reason"`
	Message    string `json:"message,omitempty"`
	Connecting bool   `json:"connecting,omitempty"`

	networkLost bool
}

// GIO has no registered D-Bus domain, so gvfs ships GIOErrorEnum as this unmapped name.
const unmappedGIOError = "org.gtk.GDBus.UnmappedGError.Quark._g_2dio_2derror_2dquark.Code"

const (
	gioPermissionDenied = 14
	gioNotMounted       = 16
	gioAlreadyMounted   = 17
	gioCancelled        = 19
	gioBusy             = 26
	// gvfs answers a prompt the user cancelled with this one
	gioFailedHandled = 30

	gioTimedOut           = 24
	gioHostNotFound       = 28
	gioHostUnreachable    = 37
	gioNetworkUnreachable = 38
	gioConnectionRefused  = 39
)

// gvfs often reports these with no error code; the texts only match in an English locale.
var unreachableTexts = []string{
	"timed out",
	"no route to host",
	"network is unreachable",
	"connection refused",
	"name or service not known",
	"host is down",
	"connection failed",
}

func failureFor(err error, askedPassword bool) Failure {
	message := err.Error()
	if call, ok := err.(dbus.Error); ok {
		message = dbusutil.ErrorMessage(call)
	}
	switch {
	case askedPassword:
		return Failure{Reason: reasonPassword}
	case unreachable(err, message):
		return Failure{Reason: reasonUnreachable}
	}
	return Failure{Reason: reasonOther, Message: message}
}

func unreachable(err error, message string) bool {
	if errors.Is(err, context.DeadlineExceeded) {
		return true
	}
	code, _ := gioCode(err)
	switch code {
	case gioTimedOut, gioHostNotFound, gioHostUnreachable, gioNetworkUnreachable, gioConnectionRefused:
		return true
	}
	lower := strings.ToLower(message)
	return slices.ContainsFunc(unreachableTexts, func(text string) bool {
		return strings.Contains(lower, text)
	})
}

func wrapDBus(err error) error {
	if call, ok := err.(dbus.Error); ok && call.Name == "org.freedesktop.DBus.Error.ServiceUnknown" {
		return wire.Fail(files.CodeNotSupported, "gvfs is not running")
	}
	return dbusutil.WrapDBus(err, codeFor)
}

func codeFor(call dbus.Error, text string) files.Code {
	code, ok := gioCode(call)
	if !ok {
		return codeForText(call.Name, text)
	}
	switch code {
	case gioPermissionDenied:
		return files.CodeAccess
	case gioCancelled, gioFailedHandled:
		return CodeCanceled
	case gioNotMounted:
		return files.CodeInvalid
	case gioBusy:
		return files.CodeBusy
	}
	return files.CodeIO
}

func codeForText(name, text string) files.Code {
	switch {
	case strings.Contains(name, "PermissionDenied"), strings.Contains(text, "Permission denied"):
		return files.CodeAccess
	case strings.Contains(text, "cancelled"):
		return CodeCanceled
	case strings.Contains(text, "not mounted"):
		return files.CodeInvalid
	case strings.Contains(text, "busy"):
		return files.CodeBusy
	}
	return files.CodeIO
}

func gioCode(err error) (int, bool) {
	call, ok := err.(dbus.Error)
	if !ok {
		return 0, false
	}
	digits, ok := strings.CutPrefix(call.Name, unmappedGIOError)
	if !ok {
		return 0, false
	}
	code, parseErr := strconv.Atoi(digits)
	return code, parseErr == nil
}

func alreadyMounted(err error) bool {
	code, ok := gioCode(err)
	return ok && code == gioAlreadyMounted
}
