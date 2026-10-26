package securefs

import (
	"golang.org/x/sys/unix"
	"os"
	"path/filepath"
	"testing"
)

func TestRejectFIFOWithoutBlocking(t *testing.T) {
	p := filepath.Join(t.TempDir(), "pipe")
	if e := unix.Mkfifo(p, 0600); e != nil {
		t.Fatal(e)
	}
	if f, e := OpenRegular(p); e == nil {
		f.Close()
		t.Fatal("FIFO accepted")
	}
	if _, e := ReadFile(p, 100); e == nil {
		t.Fatal("FIFO read accepted")
	}
}
func TestRejectDirectoryRead(t *testing.T) {
	if f, e := OpenRegular(t.TempDir()); e == nil {
		f.Close()
		t.Fatal("directory accepted")
	}
	if _, e := OpenRegular(filepath.Join(t.TempDir(), "missing")); !os.IsNotExist(e) {
		t.Fatal(e)
	}
}
