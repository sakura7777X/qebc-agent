package threshold

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"filippo.io/age"
)

// Exercise freshly exported private files, not just in-memory identities or
// Linux-produced fixed vectors. This runs natively on the Windows CI runner too.
func TestFreshExportedSetsRoundTrip(t *testing.T) {
	ctx := context.Background()
	for set := 0; set < 2; set++ {
		t.Run(string(rune('A'+set)), func(t *testing.T) {
			root := t.TempDir()
			dir, e := GenerateFiles(ctx, root)
			if e != nil {
				t.Fatal(e)
			}
			publicBytes, e := os.ReadFile(filepath.Join(dir, "public.qpub"))
			if e != nil {
				t.Fatal(e)
			}
			p, e := ParsePublic(publicBytes)
			if e != nil {
				t.Fatal(e)
			}
			files, e := filepath.Glob(filepath.Join(dir, "*.qkey"))
			if e != nil || len(files) != 3 {
				t.Fatal("missing exported keys", e)
			}
			keys := make([]*age.HybridIdentity, 3)
			for n, path := range files {
				b, e := os.ReadFile(path)
				if e != nil {
					t.Fatal(e)
				}
				keys[n], e = ParsePrivate(b)
				clear(b)
				if e != nil {
					t.Fatal(e)
				}
				id := Fingerprint(keys[n].Recipient())
				if strings.TrimSuffix(filepath.Base(path), ".qkey") != id {
					t.Fatal("exported identity does not match filename")
				}
				found := false
				for _, expected := range p.ids {
					found = found || id == expected
				}
				if !found {
					t.Fatal("exported identity does not match public bundle")
				}
			}
			plain := bytes.Repeat([]byte("newly exported binary\x00\xff"), 1000)
			source := filepath.Join(root, "测试数据.bin")
			if e = os.WriteFile(source, plain, 0600); e != nil {
				t.Fatal(e)
			}
			cipher := source + ".qage"
			if e = EncryptFile(ctx, source, cipher, p, nil); e != nil {
				t.Fatal(e)
			}
			for n, pair := range pairs {
				target := filepath.Join(root, string(rune('0'+n))+".restored")
				if e = DecryptFile(ctx, cipher, target, []*age.HybridIdentity{keys[pair[0]], keys[pair[1]]}, nil); e != nil {
					t.Fatal(e)
				}
				got, e := os.ReadFile(target)
				if e != nil || !bytes.Equal(got, plain) {
					t.Fatal("exported key roundtrip mismatch", e)
				}
			}
		})
	}
}
