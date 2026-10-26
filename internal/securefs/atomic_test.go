package securefs

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestAtomicFailureCleanup(t *testing.T) {
	d := t.TempDir()
	target := filepath.Join(d, "output")
	failure := errors.New("simulated write failure")
	e := AtomicWrite(target, false, func(f *os.File) error {
		if _, e := f.Write([]byte("authenticated but incomplete plaintext")); e != nil {
			return e
		}
		return failure
	})
	if !errors.Is(e, failure) {
		t.Fatal(e)
	}
	entries, _ := os.ReadDir(d)
	if len(entries) != 0 {
		t.Fatal("partial output remains")
	}
}
func TestRacingDestinationNotOverwritten(t *testing.T) {
	d := t.TempDir()
	target := filepath.Join(d, "output")
	e := AtomicWrite(target, false, func(f *os.File) error {
		if _, e := f.Write([]byte("new")); e != nil {
			return e
		}
		return os.WriteFile(target, []byte("existing"), 0600)
	})
	if !errors.Is(e, ErrExists) {
		t.Fatal(e)
	}
	b, _ := os.ReadFile(target)
	if string(b) != "existing" {
		t.Fatal("overwritten")
	}
	entries, _ := os.ReadDir(d)
	if len(entries) != 1 {
		t.Fatal("temporary remains")
	}
}
func TestAtomicDirectoryTarget(t *testing.T) {
	d := t.TempDir()
	if e := AtomicWrite(d, false, func(*os.File) error { return nil }); !errors.Is(e, ErrExists) {
		t.Fatal(e)
	}
}
