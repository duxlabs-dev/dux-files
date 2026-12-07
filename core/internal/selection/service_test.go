package selection

import (
	"testing"

	"github.com/stretchr/testify/assert"
)

func TestStoreStartsEmpty(t *testing.T) {
	assert.Equal(t, []string{}, (&Store{}).Paths())
}

func TestStoreSetReplaces(t *testing.T) {
	store := &Store{}
	store.Set([]string{"/a", "/b"})
	assert.Equal(t, []string{"/a", "/b"}, store.Paths())

	store.Set([]string{"/c"})
	assert.Equal(t, []string{"/c"}, store.Paths())
}

func TestStoreCopiesDefensively(t *testing.T) {
	store := &Store{}
	in := []string{"/a"}
	store.Set(in)
	in[0] = "/changed"
	assert.Equal(t, []string{"/a"}, store.Paths(), "Set must copy its argument")

	got := store.Paths()
	got[0] = "/changed"
	assert.Equal(t, []string{"/a"}, store.Paths(), "Paths must return a copy")
}

func TestStoreSetEmptyIsNotNil(t *testing.T) {
	store := &Store{}
	store.Set([]string{"/a"})
	store.Set(nil)
	assert.Equal(t, []string{}, store.Paths())
}
