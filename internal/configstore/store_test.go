//go:build linux

package configstore

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"qenc.local/public/internal/threshold"
	"sync"
	"testing"
)

func keyFile(t *testing.T, root, name string) string {
	t.Helper()
	p, _, e := threshold.Generate()
	if e != nil {
		t.Fatal(e)
	}
	path := filepath.Join(root, name)
	if e = os.WriteFile(path, p.Encode(), 0600); e != nil {
		t.Fatal(e)
	}
	return path
}
func TestImportLoadReplace(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "config")
	source := keyFile(t, root, "first")
	other := keyFile(t, root, "second")
	ctx := context.Background()
	if _, e := Load(ctx, path); e == nil {
		t.Fatal("missing accepted")
	}
	p, e := Import(ctx, path, source, false)
	if e != nil {
		t.Fatal(e)
	}
	for _, entry := range []struct {
		p    string
		mode os.FileMode
	}{{path, 0700}, {filepath.Join(path, "public.qpub"), 0600}} {
		st, e := os.Stat(entry.p)
		if e != nil || st.Mode().Perm() != entry.mode {
			t.Fatal("wrong mode", e)
		}
	}
	again, e := Import(ctx, path, source, false)
	if e != nil || again.Fingerprint() != p.Fingerprint() {
		t.Fatal("repeat import")
	}
	if _, e = Import(ctx, path, other, false); !errors.Is(e, ErrDifferent) {
		t.Fatal(e)
	}
	loaded, e := Load(ctx, path)
	if e != nil || loaded.Fingerprint() != p.Fingerprint() {
		t.Fatal("wrong cached key")
	}
	replaced, e := Import(ctx, path, other, true)
	if e != nil || replaced.Fingerprint() == p.Fingerprint() {
		t.Fatal("replace failed")
	}
}
func TestUnsafeConfig(t *testing.T) {
	for _, kind := range []string{"directory_symlink", "file_symlink", "directory_mode", "file_mode", "file_hardlink", "corrupt", "directory_owner", "file_owner", "fifo"} {
		t.Run(kind, func(t *testing.T) {
			root := t.TempDir()
			path := filepath.Join(root, "config")
			source := keyFile(t, root, "public")
			ctx := context.Background()
			if _, e := Import(ctx, path, source, false); e != nil {
				t.Fatal(e)
			}
			file := filepath.Join(path, "public.qpub")
			switch kind {
			case "directory_symlink":
				if e := os.Rename(path, path+"-real"); e != nil {
					t.Fatal(e)
				}
				if e := os.Symlink(path+"-real", path); e != nil {
					t.Fatal(e)
				}
			case "file_symlink":
				_ = os.Remove(file)
				if e := os.Symlink(source, file); e != nil {
					t.Fatal(e)
				}
			case "directory_mode":
				_ = os.Chmod(path, 0755)
			case "file_mode":
				_ = os.Chmod(file, 0644)
			case "file_hardlink":
				if e := os.Link(file, filepath.Join(root, "link")); e != nil {
					t.Fatal(e)
				}
			case "corrupt":
				_ = os.WriteFile(file, []byte("garbage"), 0600)
			case "directory_owner", "file_owner":
				if os.Geteuid() != 0 {
					t.Skip("owner mutation requires root; checked in validation container")
				}
				p := path
				if kind == "file_owner" {
					p = file
				}
				if e := os.Chown(p, 65534, 65534); e != nil {
					t.Fatal(e)
				}
			case "fifo":
				_ = os.Remove(file)
				if e := makeFIFO(file); e != nil {
					t.Fatal(e)
				}
			}
			if _, e := Load(ctx, path); e == nil {
				t.Fatal("unsafe configuration accepted")
			}
		})
	}
}
func TestConcurrentImport(t *testing.T) {
	root := t.TempDir()
	source := keyFile(t, root, "public")
	path := filepath.Join(root, "cache")
	var wg sync.WaitGroup
	errs := make(chan error, 12)
	for range 12 {
		wg.Add(1)
		go func() { defer wg.Done(); _, e := Import(context.Background(), path, source, false); errs <- e }()
	}
	wg.Wait()
	close(errs)
	for e := range errs {
		if e != nil {
			t.Fatal(e)
		}
	}
	entries, _ := os.ReadDir(path)
	if len(entries) != 1 {
		t.Fatal("concurrency residue")
	}
}
func TestConfigCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	root := t.TempDir()
	_, e := Load(ctx, filepath.Join(root, "missing"))
	if e == nil {
		t.Fatal("missing accepted")
	}
}
func TestDefaultDirectory(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	p, e := DefaultDir()
	if e != nil || filepath.Base(p) != "qenc" {
		t.Fatal(e)
	}
	t.Setenv("XDG_CONFIG_HOME", "relative")
	if _, e = DefaultDir(); e == nil {
		t.Fatal("relative XDG allowed")
	}
}
