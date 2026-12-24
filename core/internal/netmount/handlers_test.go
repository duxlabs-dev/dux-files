package netmount

import (
	"strings"
	"testing"

	"github.com/duxlabs-dev/dux-files/core/internal/dbustest"
	"github.com/duxlabs-dev/dux-files/core/internal/ipctest"

	"github.com/duxlabs-dev/dux-go/ipc"
	"github.com/godbus/dbus/v5"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func call(t *testing.T, svc *Service, req ipc.Request) map[string]any {
	t.Helper()
	return ipctest.Call(t, func(w *ipc.ConnWriter) { svc.Handle(w, req) })
}

func mountedService(t *testing.T) *Service {
	t.Helper()
	svc := NewService(nil, t.TempDir())
	svc.available = true
	svc.reason = ""
	svc.mountables = mountables
	svc.mounts = []Mount{{ID: "ftp:host=example", Name: "probe on example", URI: "ftp://example/", Path: "/run/user/1000/gvfs/ftp:host=example", Scheme: "ftp", Kind: KindNetwork}}
	return svc
}

func TestHandleMountsListsWhatGvfsHolds(t *testing.T) {
	out := call(t, mountedService(t), ipc.Request{ID: 1, Method: "network.mounts"})

	result := out["result"].(map[string]any)
	assert.Equal(t, true, result["available"])
	assert.Equal(t, []any{"sftp", "smb", "ftp", "dav", "davs"}, result["schemes"])
	mounts := result["mounts"].([]any)
	require.Len(t, mounts, 1)
	assert.Equal(t, "ftp://example/", mounts[0].(map[string]any)["uri"])
}

func TestHandleMountsExplainsAMissingGvfs(t *testing.T) {
	svc := NewService(nil, t.TempDir())
	out := call(t, svc, ipc.Request{ID: 2, Method: "network.mounts"})

	result := out["result"].(map[string]any)
	assert.Equal(t, false, result["available"])
	assert.Equal(t, "gvfs is not running", result["reason"])
	assert.Equal(t, []any{}, result["schemes"])
}

func TestHandleConnectNeedsAUri(t *testing.T) {
	out := call(t, mountedService(t), ipc.Request{ID: 3, Method: "network.connect"})
	assert.Equal(t, "EINVAL", out["code"])
}

func TestHandleConnectReportsAMissingDaemon(t *testing.T) {
	out := call(t, mountedService(t), ipc.Request{ID: 4, Method: "network.connect", Params: map[string]any{"uri": "sftp://host/"}})
	assert.Equal(t, "NOTSUPPORTED", out["code"])
	assert.Contains(t, out["error"], "gvfs is not running")
}

func TestHandleDisconnectRejectsUnknownMounts(t *testing.T) {
	svc := mountedService(t)
	svc.conn = nil

	out := call(t, svc, ipc.Request{ID: 5, Method: "network.disconnect", Params: map[string]any{"id": "sftp://nope/"}})
	assert.Equal(t, "ENOENT", out["code"])

	out = call(t, svc, ipc.Request{ID: 6, Method: "network.disconnect"})
	assert.Equal(t, "EINVAL", out["code"])
}

func TestHandleAnswerRejectsStaleQuestions(t *testing.T) {
	out := call(t, mountedService(t), ipc.Request{ID: 7, Method: "network.answer", Params: map[string]any{"id": "/dev/duxlabs/files/mountop/1/1"}})
	assert.Equal(t, "EINVAL", out["code"])
}

func TestHandleRecentRoundTripsThroughTheStore(t *testing.T) {
	svc := mountedService(t)
	svc.servers.remember(Server{URI: "sftp://one/"})

	out := call(t, svc, ipc.Request{ID: 8, Method: "network.recent"})
	assert.Len(t, out["result"].(map[string]any)["servers"], 1)

	out = call(t, svc, ipc.Request{ID: 9, Method: "network.forget", Params: map[string]any{"uri": "sftp://one/"}})
	assert.Empty(t, out["result"].(map[string]any)["servers"])
}

func TestHandleAutoconnectRefusesBadRequests(t *testing.T) {
	svc := mountedService(t)
	svc.kernel = []Mount{{ID: "kernel:/mnt/nas", Path: "/mnt/nas", Kind: KindNetwork, Kernel: true}}
	// a question is waiting, so an answer that gets through is accepted
	op := svc.newOp("ftp://example/")
	op.pending["/op/1"] = make(chan Answer, 1)
	svc.ops["/op"] = op

	for name, tc := range map[string]struct {
		method string
		params map[string]any
		code   string
	}{
		"no id":              {"network.autoconnect", map[string]any{"enabled": true}, "EINVAL"},
		"no enabled":         {"network.autoconnect", map[string]any{"id": "ftp://example/"}, "EINVAL"},
		"enabled not a bool": {"network.autoconnect", map[string]any{"id": "ftp://example/", "enabled": "maybe"}, "EINVAL"},
		"unknown mount":      {"network.autoconnect", map[string]any{"id": "ftp://other/", "enabled": true}, "ENOENT"},
		"kernel mount":       {"network.autoconnect", map[string]any{"id": "kernel:/mnt/nas", "enabled": true}, "NOTSUPPORTED"},
		"no uri":             {"network.reconnect", nil, "EINVAL"},
		"not autoconnecting": {"network.reconnect", map[string]any{"uri": "ftp://example/"}, "ENOENT"},
		"connect wrong type": {"network.connect", map[string]any{"uri": "ftp://example/", "autoconnect": 1.0}, "EINVAL"},
		"answer wrong type":  {"network.answer", map[string]any{"id": "/op/1", "autoconnect": []any{false}}, "EINVAL"},
	} {
		out := call(t, svc, ipc.Request{ID: 11, Method: tc.method, Params: tc.params})
		assert.Equal(t, tc.code, out["code"], name)
	}
	assert.NoFileExists(t, svc.servers.path)
}

func TestHandleAutoconnectRoundTripsThroughTheStore(t *testing.T) {
	svc := mountedService(t)
	system := dbustest.Bus(t)
	svc.connectSystem = func() (*dbus.Conn, error) { return dbus.Connect(system) }
	t.Cleanup(svc.Close)

	saved := func() any {
		out := call(t, svc, ipc.Request{ID: 12, Method: "network.recent"})
		result := out["result"].(map[string]any)
		assert.Equal(t, []any{}, result["failures"])
		require.Len(t, result["servers"], 1)
		return result["servers"].([]any)[0].(map[string]any)["autoconnect"]
	}

	// `dfiles ipc` sends strings
	out := call(t, svc, ipc.Request{ID: 13, Method: "network.autoconnect", Params: map[string]any{"id": "ftp:host=example", "enabled": "true"}})
	assert.Equal(t, map[string]any{"id": "ftp:host=example", "autoconnect": true}, out["result"])
	assert.Equal(t, true, saved())

	svc.mounts = nil
	out = call(t, svc, ipc.Request{ID: 14, Method: "network.autoconnect", Params: map[string]any{"id": "ftp://example/", "enabled": false}})
	assert.Equal(t, map[string]any{"id": "ftp://example/", "autoconnect": false}, out["result"])
	assert.Nil(t, saved())
}

// `dfiles ipc` sends every value as a string
func TestHandleAnswerReadsNumbersAndBoolsFromStrings(t *testing.T) {
	svc := mountedService(t)
	op := svc.newOp("ftp://example/")
	svc.ops["/op"] = op

	for name, tc := range map[string]struct {
		params map[string]any
		want   Answer
		code   string
	}{
		"choice string no":       {params: map[string]any{"choice": "1"}, want: Answer{Choice: choiceNo}},
		"choice string yes":      {params: map[string]any{"choice": "0"}, want: Answer{}},
		"choice number":          {params: map[string]any{"choice": 1.0}, want: Answer{Choice: choiceNo}},
		"choice number yes":      {params: map[string]any{"choice": 0.0}, want: Answer{}},
		"choice missing":         {params: map[string]any{"password": "x"}, want: Answer{Password: "x", Choice: choiceNo}},
		"choice garbage":         {params: map[string]any{"choice": "no"}, code: "EINVAL"},
		"choice empty":           {params: map[string]any{"choice": ""}, code: "EINVAL"},
		"choice negative string": {params: map[string]any{"choice": "-1"}, code: "EINVAL"},
		"choice negative number": {params: map[string]any{"choice": -1.0}, code: "EINVAL"},
		"choice fraction":        {params: map[string]any{"choice": 0.5}, code: "EINVAL"},
		"choice wrong type":      {params: map[string]any{"choice": []any{"1"}}, code: "EINVAL"},
		"save string":            {params: map[string]any{"save": "2"}, want: Answer{Save: savePermanently, Choice: choiceNo}},
		"save garbage":           {params: map[string]any{"save": "always"}, code: "EINVAL"},
		"abort string":           {params: map[string]any{"abort": "true"}, want: Answer{Abort: true, Choice: choiceNo}},
		"abort string false":     {params: map[string]any{"abort": "false", "choice": "0"}, want: Answer{}},
		"abort garbage":          {params: map[string]any{"abort": "yes", "choice": "0"}, code: "EINVAL"},
	} {
		reply := make(chan Answer, 1)
		op.pending["/op/1"] = reply
		tc.params["id"] = "/op/1"

		out := call(t, svc, ipc.Request{ID: 15, Method: "network.answer", Params: tc.params})

		if tc.code != "" {
			assert.Equal(t, tc.code, out["code"], name)
			assert.Empty(t, reply, name)
			continue
		}
		require.Len(t, reply, 1, name)
		assert.Equal(t, tc.want, <-reply, name)
	}
}

func rename(t *testing.T, svc *Service, params map[string]any) map[string]any {
	t.Helper()
	return call(t, svc, ipc.Request{ID: 11, Method: "network.rename", Params: params})
}

func recentName(t *testing.T, svc *Service) any {
	t.Helper()
	out := call(t, svc, ipc.Request{ID: 13, Method: "network.recent"})
	servers := out["result"].(map[string]any)["servers"].([]any)
	require.Len(t, servers, 1)
	return servers[0].(map[string]any)["customName"]
}

func TestHandleRenameNamesAShareUntilItIsReset(t *testing.T) {
	published := make(snapshots, 8)
	svc := mountedService(t)
	svc.bus = published
	named := func() {
		out := rename(t, svc, map[string]any{"id": "ftp:host=example", "name": "NAS"})
		assert.Equal(t, map[string]any{"id": "ftp:host=example", "name": "NAS"}, out["result"])
		assert.Equal(t, "NAS", published.next(t).Mounts[0].Name)
		assert.Equal(t, "NAS", recentName(t, svc))
	}

	for _, reset := range []string{"", "probe on example"} {
		named()
		out := rename(t, svc, map[string]any{"id": "ftp:host=example", "name": reset})
		assert.Equal(t, "probe on example", out["result"].(map[string]any)["name"])
		assert.Equal(t, "probe on example", published.next(t).Mounts[0].Name)
		assert.Nil(t, recentName(t, svc))
	}

	named()
	call(t, svc, ipc.Request{ID: 14, Method: "network.forget", Params: map[string]any{"uri": "ftp://example/"}})
	assert.Equal(t, "probe on example", published.next(t).Mounts[0].Name)
}

func TestHandleRenameChecksWhatItWrites(t *testing.T) {
	svc := mountedService(t)
	svc.mounts = append(svc.mounts, Mount{ID: "mtp:host=phone", URI: "mtp://phone/", Kind: KindDevice})
	svc.kernel = []Mount{{ID: "kernel:/mnt/nas", Path: "/mnt/nas", Kind: KindNetwork, Kernel: true}}

	for name, tc := range map[string]struct {
		id   string
		name any
		code string
	}{
		"no id":         {"", "NAS", "EINVAL"},
		"unknown mount": {"ftp:host=other", "NAS", "ENOENT"},
		"kernel mount":  {"kernel:/mnt/nas", "NAS", "NOTSUPPORTED"},
		"device":        {"mtp:host=phone", "NAS", "NOTSUPPORTED"},
		"newline":       {"ftp:host=example", "NAS\ndata", "EINVAL"},
		"too long":      {"ftp:host=example", strings.Repeat("a", 256), "EINVAL"},
		"not a string":  {"ftp:host=example", []any{"NAS"}, "EINVAL"},
	} {
		out := rename(t, svc, map[string]any{"id": tc.id, "name": tc.name})
		assert.Equal(t, tc.code, out["code"], name)
	}
	assert.NoFileExists(t, svc.servers.path)

	rename(t, svc, map[string]any{"id": "ftp:host=example", "name": "  NAS  "})
	assert.Equal(t, "NAS", recentName(t, svc))
}

func TestHandleMountPortableNeedsBothIdentifiers(t *testing.T) {
	out := call(t, mountedService(t), ipc.Request{ID: 10, Method: "network.mountPortable", Params: map[string]any{"id": "volume"}})
	assert.Equal(t, "EINVAL", out["code"])
}

func TestConnectReusesAMountThatCoversTheAddress(t *testing.T) {
	svc := mountedService(t)

	for _, uri := range []string{"ftp://example/", "ftp://example/pub/music"} {
		spec, err := ParseURI(uri, svc.mountableList())
		require.NoError(t, err)
		mount, found := svc.mountedAt(spec)
		require.True(t, found, uri)
		assert.Equal(t, "ftp:host=example", mount.ID)
	}

	spec, err := ParseURI("ftp://example.org/", svc.mountableList())
	require.NoError(t, err)
	_, found := svc.mountedAt(spec)
	assert.False(t, found)
}
