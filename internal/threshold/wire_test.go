package threshold

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"filippo.io/age"
	"fmt"
	"os"
	"testing"
)

func wireBody(raw []byte) []byte {
	s := base64.RawStdEncoding.EncodeToString(raw)
	var out bytes.Buffer
	for len(s) >= 64 {
		out.WriteString(s[:64])
		out.WriteByte('\n')
		s = s[64:]
	}
	out.WriteString(s)
	out.WriteByte('\n')
	return out.Bytes()
}
func TestDocumentedBodyEncoding(t *testing.T) {
	p, _ := mustSet(t)
	r := &captureRecipient{p: p}
	cipher := encryptRecipient(t, r)
	for _, s := range r.st {
		if !bytes.Contains(cipher, wireBody(s.Body)) {
			t.Fatal("documented Base64/line framing differs")
		}
		n := len(s.Body)
		chars := 4*(n/3) + []int{0, 2, 3}[n%3]
		if got := len(wireBody(s.Body)); got != chars+chars/64+1 {
			t.Fatal("wire size formula differs")
		}
	}
}
func TestPublishedVectorInMemory(t *testing.T) {
	read := func(n string) []byte {
		b, e := os.ReadFile("testdata/" + n)
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	keys := make([]*age.HybridIdentity, 3)
	for n, name := range []string{"A.txt", "B.txt", "C.txt"} {
		k, e := ParsePrivate(read(name))
		if e != nil {
			t.Fatal(e)
		}
		keys[n] = k
	}
	for _, pair := range pairs {
		got, e := decrypted(read("reference.qage"), []*age.HybridIdentity{keys[pair[0]], keys[pair[1]]})
		if e != nil || !bytes.Equal(got, read("plaintext.bin")) {
			t.Fatal("cross-platform in-memory vector", e)
		}
	}
}

func FuzzStanzaContext(f *testing.F) {
	st := make([]*age.Stanza, 3)
	for n := range st {
		st[n] = &age.Stanza{Type: StanzaType, Args: []string{fmt.Sprintf("%064x", 0), fmt.Sprintf("%064x", 1), fmt.Sprintf("%064x", 2), fmt.Sprintf("%064x", 3), fmt.Sprint(n)}, Body: []byte{1}}
	}
	valid, e := json.Marshal(st)
	if e != nil {
		f.Fatal(e)
	}
	f.Add(valid)
	f.Add([]byte("[]"))
	f.Fuzz(func(t *testing.T, b []byte) {
		if len(b) > MaxHeader {
			return
		}
		var st []*age.Stanza
		if json.Unmarshal(b, &st) != nil {
			return
		}
		_, _, _ = validate(st)
	})
}

type bodyOnlyRecipient struct{ body []byte }

func (r bodyOnlyRecipient) Wrap([]byte) ([]*age.Stanza, error) {
	return []*age.Stanza{{Type: "test", Body: r.body}}, nil
}
func TestBase64BoundaryRules(t *testing.T) {
	for _, n := range []int{0, 1, 2, 3, 47, 48, 49, 95, 96, 97, MaxWrap} {
		t.Run(fmt.Sprint(n), func(t *testing.T) {
			body := bytes.Repeat([]byte{0xfa}, n)
			cipher := encryptRecipient(t, bodyOnlyRecipient{body: body})
			want := append([]byte("-> test\n"), wireBody(body)...)
			if !bytes.Contains(cipher, want) {
				t.Fatal("age Base64 boundary differs from spec")
			}
		})
	}
}
func TestPublishedFingerprint(t *testing.T) {
	b, e := os.ReadFile("testdata/public.qpub")
	if e != nil {
		t.Fatal(e)
	}
	expected, e := os.ReadFile("testdata/fingerprint.txt")
	if e != nil {
		t.Fatal(e)
	}
	p, e := ParsePublic(b)
	if e != nil || p.Fingerprint()+"\n" != string(expected) {
		t.Fatal("published keyset fingerprint mismatch", e)
	}
	if !bytes.Equal(p.Encode(), b) {
		t.Fatal("canonical public encoding mismatch")
	}
}
