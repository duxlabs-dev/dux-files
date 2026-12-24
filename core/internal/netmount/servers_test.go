package netmount

import (
	"path/filepath"
	"strconv"
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestServersKeepTheMostRecentFirst(t *testing.T) {
	dir := t.TempDir()
	store := newServerStore(dir)

	store.remember(Server{URI: "sftp://one/"})
	store.remember(Server{URI: "sftp://two/"})

	list := store.list()
	require.Len(t, list, 2)
	assert.Equal(t, "sftp://two/", list[0].URI)
	assert.Greater(t, list[0].LastUsed, int64(0))
}

func TestServersDeduplicateOnReconnect(t *testing.T) {
	store := newServerStore(t.TempDir())
	store.remember(Server{URI: "sftp://one/"})
	store.remember(Server{URI: "sftp://two/"})
	store.remember(Server{URI: "sftp://one/", Name: "One"})

	list := store.list()
	require.Len(t, list, 2)
	assert.Equal(t, "sftp://one/", list[0].URI)
	assert.Equal(t, "One", list[0].Name)
}

func TestServersAreCapped(t *testing.T) {
	store := newServerStore(t.TempDir())
	for i := 0; i < recentServers+5; i++ {
		store.remember(Server{URI: "sftp://host" + time.Duration(i).String() + "/"})
	}
	assert.Len(t, store.list(), recentServers)
}

func TestServersSurviveARestart(t *testing.T) {
	dir := t.TempDir()
	newServerStore(dir).remember(Server{URI: "smb://server/share", Scheme: "smb"})

	reloaded := newServerStore(dir).list()
	require.Len(t, reloaded, 1)
	assert.Equal(t, "smb", reloaded[0].Scheme)
	assert.FileExists(t, filepath.Join(dir, "servers.json"))
}

func TestServersForgetDropsOne(t *testing.T) {
	store := newServerStore(t.TempDir())
	store.remember(Server{URI: "sftp://one/"})
	store.remember(Server{URI: "sftp://two/"})
	store.forget("sftp://one/")

	list := store.list()
	require.Len(t, list, 1)
	assert.Equal(t, "sftp://two/", list[0].URI)
}

func TestServersKeepAutoconnectOnReconnect(t *testing.T) {
	store := newServerStore(t.TempDir())
	require.NoError(t, store.setAutoconnect(Server{URI: "smb://nas/data", Name: "data on nas"}, true))
	require.NoError(t, store.remember(Server{URI: "smb://nas/data", Name: "data on nas.local"}))

	list := store.list()
	require.Len(t, list, 1)
	assert.True(t, list[0].Autoconnect)
	assert.Equal(t, "data on nas.local", list[0].Name)
}

func TestServersNeverDropAnAutoconnectOne(t *testing.T) {
	store := newServerStore(t.TempDir())
	require.NoError(t, store.setAutoconnect(Server{URI: "smb://nas/data"}, true))
	for i := range recentServers + 5 {
		require.NoError(t, store.remember(Server{URI: "sftp://host" + strconv.Itoa(i) + "/"}))
	}

	assert.Len(t, store.list(), recentServers)
	require.Len(t, store.autoconnected(), 1)
	assert.Equal(t, "smb://nas/data", store.autoconnected()[0].URI)
}

func TestServersSetAutoconnect(t *testing.T) {
	dir := t.TempDir()
	store := newServerStore(dir)
	require.NoError(t, store.setAutoconnect(Server{URI: "smb://nas/data"}, false))
	assert.NoFileExists(t, filepath.Join(dir, "servers.json"))

	require.NoError(t, store.remember(Server{URI: "sftp://one/"}))
	require.NoError(t, store.setAutoconnect(Server{URI: "smb://nas/data", Scheme: "smb"}, true))
	added := store.list()
	require.Len(t, added, 2)
	assert.Equal(t, "smb://nas/data", added[0].URI)
	assert.Equal(t, "smb", added[0].Scheme)
	assert.Greater(t, added[0].LastUsed, int64(0))

	require.NoError(t, store.setAutoconnect(Server{URI: "smb://nas/data"}, false))
	assert.Empty(t, newServerStore(dir).autoconnected())
}

func TestServersKeepTheCustomNameOnReconnect(t *testing.T) {
	store := newServerStore(t.TempDir())
	require.NoError(t, store.rename(Server{URI: "smb://nas/data", Name: "data on nas"}, "NAS data"))
	require.NoError(t, store.remember(Server{URI: "smb://nas/data", Name: "data on nas.local"}))

	list := store.list()
	require.Len(t, list, 1)
	assert.Equal(t, "NAS data", list[0].CustomName)
	assert.Equal(t, "data on nas.local", list[0].Name)
}

func TestServersNeverDropARenamedOne(t *testing.T) {
	store := newServerStore(t.TempDir())
	require.NoError(t, store.rename(Server{URI: "smb://nas/data"}, "NAS data"))
	for i := range recentServers + 5 {
		require.NoError(t, store.remember(Server{URI: "sftp://host" + strconv.Itoa(i) + "/"}))
	}

	list := store.list()
	require.Len(t, list, recentServers)
	assert.Equal(t, "sftp://host16/", list[0].URI)
	assert.Equal(t, "sftp://host6/", list[recentServers-2].URI)
	assert.Equal(t, map[string]string{"smb://nas/data": "NAS data"}, store.customNames())
}

func TestServersRenameWithoutAnEntry(t *testing.T) {
	dir := t.TempDir()
	store := newServerStore(dir)
	require.NoError(t, store.rename(Server{URI: "smb://nas/data"}, ""))
	assert.NoFileExists(t, filepath.Join(dir, "servers.json"))

	require.NoError(t, store.remember(Server{URI: "sftp://one/"}))
	require.NoError(t, store.rename(Server{URI: "smb://nas/data", Scheme: "smb"}, "NAS data"))

	list := newServerStore(dir).list()
	require.Len(t, list, 2)
	assert.Equal(t, "smb://nas/data", list[0].URI)
	assert.Equal(t, "NAS data", list[0].CustomName)
	assert.Equal(t, "smb", list[0].Scheme)
	assert.Greater(t, list[0].LastUsed, int64(0))
}

func TestServersClearingTheNameKeepsThePlace(t *testing.T) {
	dir := t.TempDir()
	store := newServerStore(dir)
	var ticks int64
	store.now = func() time.Time { ticks++; return time.UnixMilli(ticks) }
	require.NoError(t, store.rename(Server{URI: "smb://nas/data"}, "NAS data"))
	require.NoError(t, store.remember(Server{URI: "sftp://one/"}))
	before := store.list()

	require.NoError(t, store.rename(Server{URI: "smb://nas/data"}, ""))

	before[1].CustomName = ""
	assert.Equal(t, before, newServerStore(dir).list())
	assert.Empty(t, store.customNames())
}
