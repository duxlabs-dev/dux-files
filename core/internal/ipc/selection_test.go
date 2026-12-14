package ipc

import (
	"testing"

	"github.com/duxlabs-dev/dux-files/core/internal/selection"
	"github.com/stretchr/testify/assert"
)

func TestSelectionRoutesThroughTheService(t *testing.T) {
	deps := Deps{Selection: selection.NewService()}

	out := routeAndRead(t, Request{ID: 1, Method: "selection.set", Params: map[string]any{"paths": []any{"/a"}}}, deps)
	assert.Equal(t, map[string]any{"ok": true}, out["result"])

	out = routeAndRead(t, Request{ID: 2, Method: "selection.get"}, deps)
	assert.Equal(t, map[string]any{"paths": []any{"/a"}}, out["result"])
}

func TestSelectionUnavailableWithoutAService(t *testing.T) {
	out := routeAndRead(t, Request{ID: 1, Method: "selection.get"}, Deps{})
	assert.Contains(t, out["error"], "selection unavailable")
}
