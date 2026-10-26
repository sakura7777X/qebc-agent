package threshold

import (
	"bytes"
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"testing"
)

type emptyOnce struct{ done bool }

func (r *emptyOnce) Read([]byte) (int, error) {
	if !r.done {
		r.done = true
		return 0, nil
	}
	return 0, io.EOF
}
func TestLegalEmptyRead(t *testing.T) {
	if e := copyStream(context.Background(), io.Discard, &emptyOnce{}, true); e != nil {
		t.Fatal(e)
	}
}
func TestCancelDuringStreaming(t *testing.T) {
	p, k := mustSet(t)
	d := t.TempDir()
	src := filepath.Join(d, "source")
	_ = os.WriteFile(src, bytes.Repeat([]byte{123}, 1<<20), 0600)
	enc := src + ".qage"
	ctx, cancel := context.WithCancel(context.Background())
	e := EncryptFile(ctx, src, enc, p, func(int64, int64) { cancel() })
	if !errors.Is(e, context.Canceled) {
		t.Fatal(e)
	}
	if _, e = os.Lstat(enc); !os.IsNotExist(e) {
		t.Fatal("canceled encryption published")
	}
	if e = EncryptFile(context.Background(), src, enc, p, nil); e != nil {
		t.Fatal(e)
	}
	ctx, cancel = context.WithCancel(context.Background())
	out := filepath.Join(d, "plain")
	e = DecryptFile(ctx, enc, out, k, func(done, total int64) {
		if done > 65536 {
			cancel()
		}
	})
	if !errors.Is(e, context.Canceled) {
		t.Fatal(e)
	}
	entries, _ := os.ReadDir(d)
	if len(entries) != 2 {
		t.Fatal("canceled decryption remains")
	}
}
