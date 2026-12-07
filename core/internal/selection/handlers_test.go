package selection

import (
	"testing"

	"github.com/duxlabs-dev/dux-files/core/internal/ipctest"
	"github.com/duxlabs-dev/dux-go/files"
	"github.com/duxlabs-dev/dux-go/ipc"
	"github.com/stretchr/testify/assert"
)

func call(t *testing.T, svc *Service, method string, params map[string]any) map[string]any {
	t.Helper()
	return ipctest.Call(t, func(w *ipc.ConnWriter) {
		svc.Handle(w, ipc.Request{ID: 1, Method: method, Params: params})
	})
}

func TestGetStartsEmpty(t *testing.T) {
	out := call(t, NewService(), "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{}}, out["result"])
}

func TestSetThenGet(t *testing.T) {
	svc := NewService()
	out := call(t, svc, "selection.set", map[string]any{"paths": []any{"/home/me/a.txt"}})
	assert.Equal(t, map[string]any{"ok": true}, out["result"])

	out = call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/home/me/a.txt"}}, out["result"])
}

func TestSetReplacesThePreviousSelection(t *testing.T) {
	svc := NewService()
	call(t, svc, "selection.set", map[string]any{"paths": []any{"/a"}})
	call(t, svc, "selection.set", map[string]any{"paths": []any{"/b", "/c"}})

	out := call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/b", "/c"}}, out["result"])
}

func TestSetWithoutPathsClearsTheSelection(t *testing.T) {
	svc := NewService()
	call(t, svc, "selection.set", map[string]any{"paths": []any{"/a"}})

	for _, params := range []map[string]any{
		nil,
		{"paths": nil},
		{},
	} {
		out := call(t, svc, "selection.set", params)
		assert.Equal(t, map[string]any{"ok": true}, out["result"])

		out = call(t, svc, "selection.get", nil)
		assert.Equal(t, map[string]any{"paths": []any{}}, out["result"])
	}
}

func TestSetAcceptsASinglePath(t *testing.T) {
	svc := NewService()
	out := call(t, svc, "selection.set", map[string]any{"paths": "/a"})
	assert.Equal(t, map[string]any{"ok": true}, out["result"])

	out = call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/a"}}, out["result"])
}

func TestSetRejectsInvalidPaths(t *testing.T) {
	out := call(t, NewService(), "selection.set", map[string]any{"paths": 42})
	assert.Contains(t, out["error"], "selection.set requires a list of paths")
	assert.Equal(t, string(files.CodeInvalid), out["code"])

	out = call(t, NewService(), "selection.set", map[string]any{"paths": []any{"/a", 42}})
	assert.Contains(t, out["error"], "selection.set requires a list of paths")
}

func TestSetRejectsRelativePath(t *testing.T) {
	svc := NewService()
	call(t, svc, "selection.set", map[string]any{"paths": []any{"/old"}})

	out := call(t, svc, "selection.set", map[string]any{"paths": []any{"relative/file.txt"}})
	assert.Contains(t, out["error"], "selection.set requires absolute paths")
	assert.Equal(t, string(files.CodeInvalid), out["code"])

	out = call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/old"}}, out["result"], "a rejected set must keep the previous selection")
}

func TestSetRejectsEmptyPath(t *testing.T) {
	svc := NewService()
	call(t, svc, "selection.set", map[string]any{"paths": []any{"/old"}})

	out := call(t, svc, "selection.set", map[string]any{"paths": []any{""}})
	assert.Contains(t, out["error"], "selection.set requires absolute paths")

	out = call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/old"}}, out["result"])
}

func TestSetRejectsRelativeSinglePath(t *testing.T) {
	svc := NewService()
	call(t, svc, "selection.set", map[string]any{"paths": []any{"/old"}})

	out := call(t, svc, "selection.set", map[string]any{"paths": "relative"})
	assert.Contains(t, out["error"], "selection.set requires absolute paths")

	out = call(t, svc, "selection.set", map[string]any{"paths": ""})
	assert.Contains(t, out["error"], "selection.set requires absolute paths")

	out = call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/old"}}, out["result"])
}

func TestSetRejectsMixedAbsoluteAndRelative(t *testing.T) {
	svc := NewService()
	call(t, svc, "selection.set", map[string]any{"paths": []any{"/old"}})

	out := call(t, svc, "selection.set", map[string]any{"paths": []any{"/a", "relative"}})
	assert.Contains(t, out["error"], "selection.set requires absolute paths")

	out = call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/old"}}, out["result"], "a rejected mix must not be partially stored")
}

func TestSetStoresValidAbsolutePaths(t *testing.T) {
	svc := NewService()
	out := call(t, svc, "selection.set", map[string]any{"paths": []any{"/home/me/a.txt", "/home/me/b.txt"}})
	assert.Equal(t, map[string]any{"ok": true}, out["result"])

	out = call(t, svc, "selection.get", nil)
	assert.Equal(t, map[string]any{"paths": []any{"/home/me/a.txt", "/home/me/b.txt"}}, out["result"])
}

func TestUnknownSelectionMethod(t *testing.T) {
	out := call(t, NewService(), "selection.nope", nil)
	assert.Contains(t, out["error"], "unknown selection method: selection.nope")
}
