package threshold

import (
	"bytes"
	"context"
	"filippo.io/age"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPublishedCrossPlatformVector(t *testing.T) {
	read := func(n string) []byte {
		t.Helper()
		b, e := os.ReadFile(filepath.Join("testdata", n))
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	p, e := ParsePublic(read("public.qpub"))
	if e != nil {
		t.Fatal(e)
	}
	if p.Fingerprint() != strings.TrimSpace(string(read("fingerprint.txt"))) {
		t.Fatal("fingerprint differs")
	}
	keys := make([]*age.HybridIdentity, 3)
	for n, name := range []string{"A.txt", "B.txt", "C.txt"} {
		keys[n], e = ParsePrivate(read(name))
		if e != nil {
			t.Fatal(e)
		}
	}
	for _, pair := range pairs {
		out := filepath.Join(t.TempDir(), "恢复 binary.bin")
		if e = DecryptFile(context.Background(), filepath.Join("testdata", "reference.qage"), out, []*age.HybridIdentity{keys[pair[0]], keys[pair[1]]}, nil); e != nil {
			t.Fatal(e)
		}
		got, e := os.ReadFile(out)
		if e != nil || !bytes.Equal(got, read("plaintext.bin")) {
			t.Fatal("cross platform vector differs")
		}
	}
}
func FuzzEncryptedContainer(f *testing.F) {
	p, keys := mustSet(f)
	valid := encrypted(f, p, []byte("fuzz authenticated payload"))
	f.Add(valid)
	f.Add([]byte("age-encryption.org/v1\n"))
	f.Fuzz(func(t *testing.T, b []byte) {
		if len(b) > 128*1024 {
			return
		}
		_, _ = decrypted(b, keys)
	})
}
