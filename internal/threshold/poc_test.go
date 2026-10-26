package threshold

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"path/filepath"
	"testing"

	"filippo.io/age"
)

// This regression is the minimum protocol proof-of-concept requested by the user.
// It exercises full age containers, never passes ciphertext to Recipient.Wrap.
func TestPoC16ByteKeyAndHeaderMAC(t *testing.T) {
	p, keys := mustSet(t)
	fileKey := bytes.Repeat([]byte{0x5a}, 16) // Public test value, not an operational key.
	wrapped, e := p.Wrap(fileKey)
	if e != nil {
		t.Fatal(e)
	}
	for n, pair := range pairs {
		a, b := lookup(keys, p.ids[pair[0]]), lookup(keys, p.ids[pair[1]])
		inner, e := open(wrapped[n].Body, b)
		if e != nil {
			t.Fatal(e)
		}
		if !bytes.HasPrefix(inner, []byte("age-encryption.org/v1\n")) {
			t.Fatal("inner is not a complete age container")
		}
		plain, e := open(inner, a)
		if e != nil {
			t.Fatal(e)
		}
		ctx := contextBytes(wrapped[n].Args[0], p.ids, n)
		if len(plain) != len(ctx)+16 || !bytes.Equal(plain[len(ctx):], fileKey) {
			t.Fatal("wrong recovered file key")
		}
		t.Logf("pair %d: main file key=%d bytes, complete inner age container=%d bytes, complete outer age container=%d bytes; two keys recover original", n, len(fileKey), len(inner), len(wrapped[n].Body))
		// B alone can expose only the still-encrypted inner container; A alone cannot
		// open the outer container. B cannot open that inner container either.
		if _, e = open(wrapped[n].Body, a); e == nil {
			t.Fatal("inner secret opens outer")
		}
		if _, e = open(inner, b); e == nil {
			t.Fatal("outer secret opens inner")
		}
	}
	content := []byte("never release plaintext when header MAC fails")
	ciphertext := encrypted(t, p, content)
	marker := bytes.Index(ciphertext, []byte("\n--- "))
	if marker < 0 {
		t.Fatal("missing MAC")
	}
	bad := bytes.Clone(ciphertext)
	pos := marker + 5
	if bad[pos] == 'A' {
		bad[pos] = 'B'
	} else {
		bad[pos] = 'A'
	}
	identity, _ := NewIdentity(keys[:2])
	reader, e := age.Decrypt(bytes.NewReader(bad), identity)
	if e == nil || reader != nil {
		t.Fatal("age exposed a payload reader despite invalid MAC")
	}
	dir := t.TempDir()
	source := filepath.Join(dir, "bad.qage")
	target := filepath.Join(dir, "recovered")
	if e = os.WriteFile(source, bad, 0600); e != nil {
		t.Fatal(e)
	}
	if e = DecryptFile(context.Background(), source, target, keys[:2], nil); e == nil {
		t.Fatal("bad MAC accepted")
	}
	entries, e := os.ReadDir(dir)
	if e != nil || len(entries) != 1 {
		t.Fatal("output/temporary plaintext exists after bad header MAC")
	}
	t.Log("header MAC failure: age.Decrypt returns no reader; file API creates no plaintext or temporary output")
	// API input is permanently fixed at 16 bytes; the full containers are data.
	if _, e = p.Wrap(make([]byte, len(wrapped[0].Body))); e == nil {
		t.Fatal("ciphertext accepted as age file key")
	}
	t.Log(fmt.Sprintf("all %d pair wrappers and MAC rejection verified", len(pairs)))
}
