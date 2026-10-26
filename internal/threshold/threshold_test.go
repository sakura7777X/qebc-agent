package threshold

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"testing"

	"filippo.io/age"
	"qenc.local/public/internal/securefs"
)

func mustSet(t testing.TB) (*PublicSet, []*age.HybridIdentity) {
	t.Helper()
	p, k, e := Generate()
	if e != nil {
		t.Fatal(e)
	}
	return p, k
}
func encrypted(t testing.TB, p *PublicSet, b []byte) []byte {
	t.Helper()
	var out bytes.Buffer
	w, e := age.Encrypt(&out, p)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = w.Write(b); e != nil {
		t.Fatal(e)
	}
	if e = w.Close(); e != nil {
		t.Fatal(e)
	}
	return out.Bytes()
}
func decrypted(b []byte, keys []*age.HybridIdentity) ([]byte, error) {
	id, e := NewIdentity(keys)
	if e != nil {
		return nil, e
	}
	br, e := boundedHeader(bytes.NewReader(b))
	if e != nil {
		return nil, e
	}
	r, e := age.Decrypt(br, id)
	if e != nil {
		return nil, e
	}
	return io.ReadAll(r)
}
func TestThreshold(t *testing.T) {
	p, k := mustSet(t)
	_, foreign := mustSet(t)
	plain := []byte("Threshold binary\x00\xff\n")
	cipher := encrypted(t, p, plain)
	cases := []struct {
		name string
		keys []*age.HybridIdentity
		ok   bool
	}{
		{"AB", k[:2], true}, {"AC", []*age.HybridIdentity{k[0], k[2]}, true}, {"BC", k[1:], true}, {"ABC", k, true}, {"reversed", []*age.HybridIdentity{k[2], k[0]}, true},
		{"zero", nil, false}, {"A", k[:1], false}, {"B", k[1:2], false}, {"C", k[2:], false}, {"duplicate", []*age.HybridIdentity{k[0], k[0]}, false},
		{"foreign", foreign[:2], false}, {"mixed", []*age.HybridIdentity{k[0], foreign[0]}, false}, {"two_correct_extra_foreign", []*age.HybridIdentity{k[0], k[1], foreign[0]}, true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got, e := decrypted(cipher, c.keys)
			if c.ok {
				if e != nil || !bytes.Equal(got, plain) {
					t.Fatalf("roundtrip failed: %v", e)
				}
			} else if e == nil {
				t.Fatal("unexpected decryption")
			}
		})
	}
}
func TestFiles(t *testing.T) {
	p, k := mustSet(t)
	for _, size := range []int{0, 1, 1024, 65535, 65536, 65537, 4*1024*1024 + 1} {
		t.Run(fmt.Sprint(size), func(t *testing.T) {
			d := t.TempDir()
			src := filepath.Join(d, "source")
			dst := src + ".qage"
			out := filepath.Join(d, "result")
			plain := make([]byte, size)
			for i := range plain {
				plain[i] = byte(i * 131)
			}
			if e := os.WriteFile(src, plain, 0600); e != nil {
				t.Fatal(e)
			}
			if e := EncryptFile(context.Background(), src, dst, p, nil); e != nil {
				t.Fatal(e)
			}
			if e := DecryptFile(context.Background(), dst, out, k[:2], nil); e != nil {
				t.Fatal(e)
			}
			got, e := os.ReadFile(out)
			if e != nil || !bytes.Equal(plain, got) {
				t.Fatal("mismatch")
			}
			original, _ := os.ReadFile(src)
			if !bytes.Equal(original, plain) {
				t.Fatal("source modified")
			}
		})
	}
}
func TestKeys(t *testing.T) {
	p, k := mustSet(t)
	b := p.Encode()
	for _, v := range [][]byte{b, bytes.ReplaceAll(b, []byte("\n"), []byte("\r\n")), bytes.TrimSuffix(b, []byte("\n"))} {
		q, e := ParsePublic(v)
		if e != nil || q.Fingerprint() != p.Fingerprint() {
			t.Fatal("public roundtrip")
		}
	}
	bad := [][]byte{append([]byte("\xef\xbb\xbf"), b...), append(bytes.Clone(b), []byte("extra\n")...), []byte("QKEY1\nAA\n"), bytes.Repeat([]byte("x"), MaxPublic+1)}
	for n, v := range bad {
		t.Run(fmt.Sprintf("invalid_public_%d", n), func(t *testing.T) {
			if _, e := ParsePublic(v); e == nil {
				t.Fatal("accepted")
			}
		})
	}
	if _, e := newSet([]*age.HybridRecipient{k[0].Recipient(), k[0].Recipient(), k[1].Recipient()}); e == nil {
		t.Fatal("duplicate")
	}
	for _, i := range k {
		for _, suffix := range []string{"", "\n", "\r\n"} {
			got, e := ParsePrivate([]byte(i.String() + suffix))
			if e != nil || Fingerprint(got.Recipient()) != Fingerprint(i.Recipient()) {
				t.Fatal("private roundtrip")
			}
		}
	}
	for _, s := range []string{"", k[0].String() + "\nextra", " " + k[0].String(), k[0].String() + "\r"} {
		if _, e := ParsePrivate([]byte(s)); e == nil {
			t.Fatal("invalid private accepted")
		}
	}
}
func cloneStanzas(st []*age.Stanza) []*age.Stanza {
	o := make([]*age.Stanza, len(st))
	for n, s := range st {
		o[n] = &age.Stanza{Type: s.Type, Args: append([]string(nil), s.Args...), Body: bytes.Clone(s.Body)}
	}
	return o
}
func TestWrapperValidation(t *testing.T) {
	p, k := mustSet(t)
	fileKey := bytes.Repeat([]byte{7}, 16)
	st, e := p.Wrap(fileKey)
	if e != nil {
		t.Fatal(e)
	}
	id, _ := NewIdentity(k)
	for _, pair := range pairs {
		small, _ := NewIdentity([]*age.HybridIdentity{lookup(k, p.ids[pair[0]]), lookup(k, p.ids[pair[1]])})
		got, e := small.Unwrap(st)
		if e != nil || !bytes.Equal(fileKey, got) {
			t.Fatal("wrapper pair")
		}
	}
	mutations := map[string]func([]*age.Stanza) []*age.Stanza{
		"unknown_type": func(s []*age.Stanza) []*age.Stanza { s[0].Type = "qenc-2of3-v2"; return s },
		"duplicate":    func(s []*age.Stanza) []*age.Stanza { s[1] = s[0]; return s }, "extra": func(s []*age.Stanza) []*age.Stanza { return append(s, s[0]) }, "missing": func(s []*age.Stanza) []*age.Stanza { return s[:2] },
		"order": func(s []*age.Stanza) []*age.Stanza { s[0], s[1] = s[1], s[0]; return s }, "bad_id": func(s []*age.Stanza) []*age.Stanza { s[0].Args[0] = "no"; return s }, "oversized": func(s []*age.Stanza) []*age.Stanza { s[0].Body = make([]byte, MaxWrap+1); return s },
	}
	for n, f := range mutations {
		t.Run(n, func(t *testing.T) {
			if _, e := id.Unwrap(f(cloneStanzas(st))); e == nil {
				t.Fatal("accepted")
			}
		})
	}
	// Even attempting every outer and inner combination with a single secret cannot recover a key.
	for n, key := range k {
		t.Run(fmt.Sprintf("single_secret_raw_attempt_%d", n), func(t *testing.T) {
			for _, s := range st {
				inner, e := open(s.Body, key)
				if e == nil {
					if _, e = open(inner, key); e == nil {
						t.Fatal("single-key bypass")
					}
				}
			}
		})
	}
	// Changing context inside all outer stanza arguments cannot validate the authenticated inner context.
	all := cloneStanzas(st)
	for _, s := range all {
		s.Args[0] = fmt.Sprintf("%064x", 1)
	}
	if _, e := id.Unwrap(all); e == nil {
		t.Fatal("context substitution")
	}
}
func lookup(keys []*age.HybridIdentity, id string) *age.HybridIdentity {
	for _, k := range keys {
		if Fingerprint(k.Recipient()) == id {
			return k
		}
	}
	return nil
}
func TestExclusiveRecipient(t *testing.T) {
	p, k := mustSet(t)
	q, _ := mustSet(t)
	for _, r := range []age.Recipient{k[0].Recipient(), q, p} {
		if _, e := age.Encrypt(io.Discard, p, r); e == nil {
			t.Fatal("alternative recipient accepted")
		}
	}
}
func TestTamperingAndCleanup(t *testing.T) {
	p, k := mustSet(t)
	plain := bytes.Repeat([]byte("0123456789abcdef"), 14000)
	cipher := encrypted(t, p, plain)
	hdr, e := age.ExtractHeader(bytes.NewReader(cipher))
	if e != nil {
		t.Fatal(e)
	}
	offset := len(hdr) + 16
	mutations := map[string]func([]byte) []byte{
		"header": func(b []byte) []byte { b[25] ^= 1; return b }, "wrapper": func(b []byte) []byte { b[500] ^= 1; return b }, "nonce": func(b []byte) []byte { b[len(hdr)] ^= 1; return b },
		"ciphertext": func(b []byte) []byte { b[offset+10] ^= 1; return b }, "tag": func(b []byte) []byte { b[len(b)-1] ^= 1; return b }, "truncate": func(b []byte) []byte { return b[:len(b)-1] }, "missing_final": func(b []byte) []byte { return b[:offset+65552] }, "trailing": func(b []byte) []byte { return append(b, 0) },
		"reorder": func(b []byte) []byte {
			a := bytes.Clone(b[offset : offset+65552])
			copy(b[offset:offset+65552], b[offset+65552:offset+2*65552])
			copy(b[offset+65552:offset+2*65552], a)
			return b
		},
		"delete_chunk": func(b []byte) []byte { return append(b[:offset], b[offset+65552:]...) }, "insert_chunk": func(b []byte) []byte { x := bytes.Clone(b[:offset+65552]); x = append(x, b[offset:]...); return x },
	}
	for name, f := range mutations {
		t.Run(name, func(t *testing.T) {
			d := t.TempDir()
			src := filepath.Join(d, "bad.qage")
			target := filepath.Join(d, "plain")
			bad := f(bytes.Clone(cipher))
			if e := os.WriteFile(src, bad, 0600); e != nil {
				t.Fatal(e)
			}
			if e := DecryptFile(context.Background(), src, target, k, nil); e == nil {
				t.Fatal("tamper accepted")
			}
			entries, _ := os.ReadDir(d)
			if len(entries) != 1 {
				t.Fatal("partial plaintext left")
			}
			got, _ := os.ReadFile(src)
			if !bytes.Equal(got, bad) {
				t.Fatal("source modified")
			}
		})
	}
}
func TestFailurePaths(t *testing.T) {
	p, k := mustSet(t)
	d := t.TempDir()
	src := filepath.Join(d, "data")
	_ = os.WriteFile(src, []byte("unchanged"), 0600)
	dst := src + ".qage"
	if e := EncryptFile(context.Background(), src, src, p, nil); !errors.Is(e, securefs.ErrExists) {
		t.Fatal(e)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if e := EncryptFile(ctx, src, dst, p, nil); !errors.Is(e, context.Canceled) {
		t.Fatal(e)
	}
	if e := EncryptFile(context.Background(), filepath.Join(d, "missing"), dst, p, nil); e == nil {
		t.Fatal("missing source")
	}
	if e := EncryptFile(context.Background(), src, dst, p, nil); e != nil {
		t.Fatal(e)
	}
	if e := DecryptFile(context.Background(), dst, src, k, nil); !errors.Is(e, securefs.ErrExists) {
		t.Fatal(e)
	}
	target := filepath.Join(d, "cancelled")
	if e := DecryptFile(ctx, dst, target, k, nil); !errors.Is(e, context.Canceled) {
		t.Fatal(e)
	}
	entries, _ := os.ReadDir(d)
	if len(entries) != 2 {
		t.Fatal("temporary remains")
	}
}
func TestHeaderLimit(t *testing.T) {
	_, e := boundedHeader(bytes.NewReader(bytes.Repeat([]byte("x"), MaxHeader+1)))
	if e == nil {
		t.Fatal("unbounded header")
	}
}
func TestKeyGenerationFiles(t *testing.T) {
	root := t.TempDir()
	dir, e := GenerateFiles(context.Background(), root)
	if e != nil {
		t.Fatal(e)
	}
	entries, _ := os.ReadDir(dir)
	if len(entries) != 4 {
		t.Fatal("wrong key count")
	}
	for _, f := range entries {
		b, e := os.ReadFile(filepath.Join(dir, f.Name()))
		if e != nil {
			t.Fatal(e)
		}
		if f.Name() == "public.qpub" {
			_, e = ParsePublic(b)
		} else {
			_, e = ParsePrivate(b)
		}
		if e != nil {
			t.Fatal(e)
		}
	}
}
func TestCiphertextRandomized(t *testing.T) {
	p, _ := mustSet(t)
	a, b := encrypted(t, p, []byte("same")), encrypted(t, p, []byte("same"))
	if bytes.Equal(a, b) {
		t.Fatal("no fresh randomness")
	}
}

func FuzzKeyParsing(f *testing.F) {
	f.Add([]byte("QENCPUB1\n"))
	f.Add([]byte("AGE-SECRET-KEY-PQ-1"))
	f.Fuzz(func(t *testing.T, b []byte) {
		if len(b) > MaxPublic+1 {
			return
		}
		_, _ = ParsePublic(b)
		_, _ = ParsePrivate(b)
	})
}
func TestLargeStreaming(t *testing.T) {
	if os.Getenv("QENC_LARGE_TEST") != "1" {
		t.Skip("set QENC_LARGE_TEST=1 for 100 MiB and 1 GiB streaming verification")
	}
	p, k := mustSet(t)
	for _, size := range []int64{100 << 20, 1 << 30} {
		t.Run(fmt.Sprint(size), func(t *testing.T) {
			d := t.TempDir()
			src := filepath.Join(d, "large")
			f, e := os.Create(src)
			if e != nil {
				t.Fatal(e)
			}
			block := make([]byte, 1<<20)
			for i := range block {
				block[i] = byte(i*173 + 17)
			}
			for written := int64(0); written < size; written += int64(len(block)) {
				if _, e = f.Write(block); e != nil {
					t.Fatal(e)
				}
			}
			f.Close()
			enc := src + ".qage"
			out := src + ".out"
			if e = EncryptFile(context.Background(), src, enc, p, nil); e != nil {
				t.Fatal(e)
			}
			if e = DecryptFile(context.Background(), enc, out, k[:2], nil); e != nil {
				t.Fatal(e)
			}
			hash := func(path string) [32]byte {
				f, e := os.Open(path)
				if e != nil {
					t.Fatal(e)
				}
				defer f.Close()
				h := sha256.New()
				if _, e = io.Copy(h, f); e != nil {
					t.Fatal(e)
				}
				return [32]byte(h.Sum(nil))
			}
			if hash(src) != hash(out) {
				t.Fatal("large file mismatch")
			}
		})
	}
}
