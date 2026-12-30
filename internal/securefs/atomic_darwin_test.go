//go:build darwin

package securefs

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// These tests compile on Linux but must execute on an Apple system to count.
func TestDarwinNoFollowAndExclusivePublication(t *testing.T) {
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	original := filepath.Join(root, "source")
	if err = os.WriteFile(original, []byte("keep"), 0600); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(root, "link")
	if err = os.Symlink(original, link); err != nil {
		t.Fatal(err)
	}
	if f, e := OpenRegular(link); e == nil {
		f.Close()
		t.Fatal("input symlink accepted")
	}
	dirlink := filepath.Join(root, "dirlink")
	if err = os.Symlink(root, dirlink); err != nil {
		t.Fatal(err)
	}
	if e := AtomicWrite(filepath.Join(dirlink, "out"), false, func(f *os.File) error { _, e := f.WriteString("bad"); return e }); e == nil {
		t.Fatal("parent symlink accepted")
	}
	nested := filepath.Join(root, "nested")
	if err = os.Mkdir(nested, 0700); err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(filepath.Join(nested, "input"), []byte("keep"), 0600); err != nil {
		t.Fatal(err)
	}
	if f, e := OpenRegular(filepath.Join(dirlink, "nested", "input")); e == nil {
		f.Close()
		t.Fatal("input path with intermediate symlink accepted")
	}
	if e := AtomicWrite(filepath.Join(dirlink, "nested", "out"), false, func(f *os.File) error { _, e := f.WriteString("bad"); return e }); e == nil {
		t.Fatal("intermediate symlink accepted")
	}
	if e := AtomicWrite(original, false, func(f *os.File) error { _, e := f.WriteString("bad"); return e }); !errors.Is(e, ErrExists) {
		t.Fatal("existing destination accepted", e)
	}
	b, err := os.ReadFile(original)
	if err != nil || string(b) != "keep" {
		t.Fatal("existing destination changed", err)
	}
	target := filepath.Join(root, "good")
	if e := AtomicWrite(target, false, func(f *os.File) error { _, e := f.WriteString("verified"); return e }); e != nil {
		t.Fatal(e)
	}
	st, err := os.Stat(target)
	if err != nil || st.Mode().Perm() != 0600 {
		t.Fatal("incorrect output permissions", err)
	}
}
