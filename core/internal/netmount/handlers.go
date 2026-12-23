package netmount

import (
	"math"
	"strconv"

	"github.com/duxlabs-dev/dux-files/core/internal/wire"
	"github.com/duxlabs-dev/dux-go/files"
	"github.com/duxlabs-dev/dux-go/ipc"
	"github.com/duxlabs-dev/dux-go/ipc/params"
)

func Handles(method string) bool {
	switch method {
	case "network.mounts", "network.mount", "network.connect", "network.disconnect", "network.answer",
		"network.recent", "network.forget", "network.mountPortable", "network.autoconnect", "network.reconnect",
		"network.rename":
		return true
	}
	return false
}

func (s *Service) Handle(w *ipc.ConnWriter, req ipc.Request) {
	switch req.Method {
	case "network.mounts":
		s.refreshKernel()
		snapshot := s.Snapshot()
		w.Respond(req.ID, map[string]any{
			"available": snapshot.Available,
			"reason":    snapshot.Reason,
			"schemes":   snapshot.Schemes,
			"mounts":    snapshot.Mounts,
			"portables": s.Portables(),
		})
	case "network.mount":
		s.handleMount(w, req)
	case "network.connect":
		s.handleConnect(w, req)
	case "network.disconnect":
		s.handleDisconnect(w, req)
	case "network.answer":
		s.handleAnswer(w, req)
	case "network.recent":
		w.Respond(req.ID, s.Recent())
	case "network.forget":
		s.Forget(params.StringOpt(req.Params, "uri", ""))
		w.Respond(req.ID, s.Recent())
	case "network.mountPortable":
		s.handleMountPortable(w, req)
	case "network.autoconnect":
		s.handleAutoconnect(w, req)
	case "network.reconnect":
		s.handleReconnect(w, req)
	case "network.rename":
		s.handleRename(w, req)
	default:
		wire.RespondError(w, req.ID, wire.Fail(files.CodeNotSupported, "unknown network method: %s", req.Method))
	}
}

func (s *Service) handleMount(w *ipc.ConnWriter, req ipc.Request) {
	id := params.StringOpt(req.Params, "id", "")
	if id == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.mount requires an id"))
		return
	}
	mount, err := s.Mount(id)
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, map[string]any{"id": mount.ID, "mounted": true, "path": mount.Path})
}

func (s *Service) handleConnect(w *ipc.ConnWriter, req ipc.Request) {
	uri := params.StringOpt(req.Params, "uri", "")
	if uri == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.connect requires a uri"))
		return
	}
	autoconnect, err := optBool(req, "autoconnect")
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	connected, err := s.Connect(uri, params.StringOpt(req.Params, "password", ""), autoconnect != nil && *autoconnect)
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, connected)
}

func (s *Service) handleDisconnect(w *ipc.ConnWriter, req ipc.Request) {
	id := params.StringOpt(req.Params, "id", "")
	if id == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.disconnect requires an id"))
		return
	}
	if err := s.Disconnect(id); err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, map[string]any{"id": id, "mounted": false})
}

func (s *Service) handleAutoconnect(w *ipc.ConnWriter, req ipc.Request) {
	id := params.StringOpt(req.Params, "id", "")
	if id == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.autoconnect requires an id"))
		return
	}
	enabled, err := optBool(req, "enabled")
	switch {
	case err != nil:
		wire.RespondError(w, req.ID, err)
		return
	case enabled == nil:
		wire.RespondError(w, req.ID, wire.Invalid("network.autoconnect requires enabled"))
		return
	}
	if err := s.SetAutoconnect(id, *enabled); err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, map[string]any{"id": id, "autoconnect": *enabled})
}

func (s *Service) handleReconnect(w *ipc.ConnWriter, req ipc.Request) {
	uri := params.StringOpt(req.Params, "uri", "")
	if uri == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.reconnect requires a uri"))
		return
	}
	mount, err := s.Reconnect(uri)
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, map[string]any{"uri": uri, "mount": mount})
}

// nil means not given. `dfiles ipc` sends booleans as strings.
func optBool(req ipc.Request, key string) (*bool, error) {
	switch value := req.Params[key].(type) {
	case nil:
		return nil, nil
	case bool:
		return &value, nil
	case string:
		if parsed, err := strconv.ParseBool(value); err == nil {
			return &parsed, nil
		}
	}
	return nil, wire.Invalid(req.Method + " requires " + key + " to be true or false")
}

// `dfiles ipc` sends numbers as strings.
func optUint(req ipc.Request, key string, fallback uint32) (uint32, error) {
	switch value := req.Params[key].(type) {
	case nil:
		return fallback, nil
	case float64:
		if value >= 0 && value <= math.MaxUint32 && value == math.Trunc(value) {
			return uint32(value), nil
		}
	case string:
		if parsed, err := strconv.ParseUint(value, 10, 32); err == nil {
			return uint32(parsed), nil
		}
	}
	return 0, wire.Invalid(req.Method + " requires " + key + " to be a whole number")
}

func (s *Service) handleRename(w *ipc.ConnWriter, req ipc.Request) {
	id := params.StringOpt(req.Params, "id", "")
	if id == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.rename requires an id"))
		return
	}
	// A name of another type must not read as empty, which resets the name.
	if _, ok := req.Params["name"].(string); !ok && req.Params["name"] != nil {
		wire.RespondError(w, req.ID, wire.Invalid("network.rename requires the name to be a string"))
		return
	}
	mount, err := s.Rename(id, params.StringOpt(req.Params, "name", ""))
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, map[string]any{"id": mount.ID, "name": mount.Name})
}

func (s *Service) handleAnswer(w *ipc.ConnWriter, req ipc.Request) {
	id := params.StringOpt(req.Params, "id", "")
	if id == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.answer requires an id"))
		return
	}

	autoconnect, err := optBool(req, "autoconnect")
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	abort, err := optBool(req, "abort")
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	save, err := optUint(req, "save", 0)
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	// 0 accepts a certificate question, so a missing choice must not mean 0
	choice, err := optUint(req, "choice", choiceNo)
	if err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}

	answer := Answer{
		Abort:     abort != nil && *abort,
		Password:  params.StringOpt(req.Params, "password", ""),
		User:      params.StringOpt(req.Params, "user", ""),
		Domain:    params.StringOpt(req.Params, "domain", ""),
		Anonymous: params.BoolLoose(req.Params, "anonymous"),
		Save:      save,
		Choice:    choice,

		Autoconnect: autoconnect,
	}
	if err := s.Answer(id, answer); err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, map[string]any{"id": id, "answered": true})
}

func (s *Service) handleMountPortable(w *ipc.ConnWriter, req ipc.Request) {
	monitor := params.StringOpt(req.Params, "monitor", "")
	id := params.StringOpt(req.Params, "id", "")
	if monitor == "" || id == "" {
		wire.RespondError(w, req.ID, wire.Invalid("network.mountPortable requires a monitor and an id"))
		return
	}
	if err := s.MountPortable(monitor, id); err != nil {
		wire.RespondError(w, req.ID, err)
		return
	}
	w.Respond(req.ID, map[string]any{"id": id, "mounted": true})
}
