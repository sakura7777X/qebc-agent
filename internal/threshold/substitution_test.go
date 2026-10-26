package threshold

import (
	"bytes"
	"context"
	"filippo.io/age"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type transformingRecipient struct {
	p         *PublicSet
	transform func([]*age.Stanza, []byte) ([]*age.Stanza, error)
}

func (r transformingRecipient) Wrap(key []byte) ([]*age.Stanza, error) {
	st, e := r.p.Wrap(key)
	if e != nil {
		return nil, e
	}
	return r.transform(st, key)
}
func encryptRecipient(t *testing.T, r age.Recipient) []byte {
	t.Helper()
	var b bytes.Buffer
	w, e := age.Encrypt(&b, r)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = w.Write([]byte("must not be published")); e != nil {
		t.Fatal(e)
	}
	if e = w.Close(); e != nil {
		t.Fatal(e)
	}
	return b.Bytes()
}
func rejectWithoutOutput(t *testing.T, cipher []byte, keys []*age.HybridIdentity) {
	t.Helper()
	d := t.TempDir()
	src := filepath.Join(d, "untrusted.qage")
	_ = os.WriteFile(src, cipher, 0600)
	if e := DecryptFile(context.Background(), src, filepath.Join(d, "plaintext"), keys, nil); e == nil {
		t.Fatal("accepted substitution")
	}
	entries, _ := os.ReadDir(d)
	if len(entries) != 1 {
		t.Fatal("plaintext or temporary output left")
	}
}
func TestAuthenticatedInnerContextMismatch(t *testing.T) {
	p, keys := mustSet(t)
	for _, field := range []string{"file_id", "fingerprint", "pair"} {
		t.Run(field, func(t *testing.T) {
			r := transformingRecipient{p: p, transform: func(st []*age.Stanza, key []byte) ([]*age.Stanza, error) {
				for n, pair := range pairs {
					plain := append(contextBytes(st[n].Args[0], p.ids, n), key...)
					switch field {
					case "file_id":
						plain[14] ^= 1
					case "fingerprint":
						plain[46] ^= 1
					case "pair":
						plain[142] ^= 1
					}
					inner, e := seal(plain, p.recipients[pair[0]])
					clear(plain)
					if e != nil {
						return nil, e
					}
					outer, e := seal(inner, p.recipients[pair[1]])
					if e != nil {
						return nil, e
					}
					st[n].Body = outer
				}
				return st, nil
			}}
			// All three containers and the MAIN header MAC are valid; only authenticated
			// inner context is wrong. Correct private identities must still be rejected.
			rejectWithoutOutput(t, encryptRecipient(t, r), keys)
		})
	}
}
func TestCrossFileBlobSwap(t *testing.T) {
	p, keys := mustSet(t)
	first := captureRecipient{p: p}
	_ = encryptRecipient(t, &first)
	second := &captureRecipient{p: p}
	cipher := encryptRecipient(t, second)
	from := first.st[0].Body
	to := second.st[0].Body
	// Both official age stanza bodies have identical lengths in this frozen suite.
	// Replace only wire Base64 body bytes, preserving file 2's public arguments/MAC.
	oldEncoded := wireBody(to)
	newEncoded := wireBody(from)
	if !bytes.Contains(cipher, oldEncoded) {
		t.Fatal("body not found")
	}
	bad := bytes.Replace(cipher, oldEncoded, newEncoded, 1)
	rejectWithoutOutput(t, bad, keys) // other pairs recover file 2's key, but header MAC fails
	rejectWithoutOutput(t, bad, []*age.HybridIdentity{lookup(keys, p.ids[0]), lookup(keys, p.ids[1])})
}

type captureRecipient struct {
	p  *PublicSet
	st []*age.Stanza
}

func (r *captureRecipient) Wrap(key []byte) ([]*age.Stanza, error) {
	st, e := r.p.Wrap(key)
	r.st = cloneStanzas(st)
	return st, e
}

func TestDeletedBlobFailsWithoutOutput(t *testing.T) {
	p, keys := mustSet(t)
	r := &captureRecipient{p: p}
	cipher := encryptRecipient(t, r)
	for n, stanza := range r.st {
		t.Run(fmt.Sprint(n), func(t *testing.T) {
			line := []byte("-> " + stanza.Type + " " + strings.Join(stanza.Args, " ") + "\n")
			whole := append(line, wireBody(stanza.Body)...)
			if bytes.Count(cipher, whole) != 1 {
				t.Fatal("stanza framing differs")
			}
			bad := bytes.Replace(cipher, whole, nil, 1)
			rejectWithoutOutput(t, bad, keys)
		})
	}
}
