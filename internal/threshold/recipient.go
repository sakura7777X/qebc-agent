package threshold

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"io"
	"strconv"

	"filippo.io/age"
)

const StanzaType = "qenc-2of3-v1"
const MaxWrap = 16384
const MaxHeader = 65536

var pairs = [3][2]int{{0, 1}, {0, 2}, {1, 2}}

func contextBytes(fileID string, ids [3]string, pair int) []byte {
	b := []byte("QENC23/WRAP/v1")
	v, _ := hex.DecodeString(fileID)
	b = append(b, v...)
	for _, id := range ids {
		v, _ = hex.DecodeString(id)
		b = append(b, v...)
	}
	return append(b, byte(pair))
}
func seal(b []byte, r *age.HybridRecipient) ([]byte, error) {
	var out bytes.Buffer
	w, e := age.Encrypt(&out, r)
	if e != nil {
		return nil, e
	}
	if _, e = w.Write(b); e != nil {
		return nil, e
	}
	if e = w.Close(); e != nil {
		return nil, e
	}
	if out.Len() > MaxWrap {
		return nil, ErrFormat
	}
	return out.Bytes(), nil
}
func open(b []byte, i *age.HybridIdentity) ([]byte, error) {
	if len(b) > MaxWrap {
		return nil, ErrFormat
	}
	r, e := age.Decrypt(bytes.NewReader(b), i)
	if e != nil {
		return nil, ErrDecrypt
	}
	v, e := io.ReadAll(io.LimitReader(r, MaxWrap+1))
	if e != nil || len(v) > MaxWrap {
		clear(v)
		return nil, ErrDecrypt
	}
	return v, nil
}

// The unique label prevents this recipient being mixed with any alternative path.
func (p *PublicSet) WrapWithLabels(key []byte) ([]*age.Stanza, []string, error) {
	st, e := p.Wrap(key)
	if e != nil {
		return nil, nil, e
	}
	label, e := RandomName()
	if e != nil {
		return nil, nil, e
	}
	return st, []string{"qenc-exclusive-" + label}, nil
}
func (p *PublicSet) Wrap(key []byte) ([]*age.Stanza, error) {
	if len(key) != 16 {
		return nil, ErrFormat
	}
	var f [32]byte
	if _, e := rand.Read(f[:]); e != nil {
		return nil, e
	}
	fileID := hex.EncodeToString(f[:])
	out := make([]*age.Stanza, 0, 3)
	for n, pair := range pairs {
		plain := append(contextBytes(fileID, p.ids, n), key...)
		inner, e := seal(plain, p.recipients[pair[0]])
		clear(plain)
		if e != nil {
			return nil, e
		}
		outer, e := seal(inner, p.recipients[pair[1]])
		clear(inner)
		if e != nil {
			return nil, e
		}
		out = append(out, &age.Stanza{Type: StanzaType, Args: []string{fileID, p.ids[0], p.ids[1], p.ids[2], strconv.Itoa(n)}, Body: outer})
	}
	return out, nil
}

type Identity struct {
	keys map[string]*age.HybridIdentity
}

func NewIdentity(keys []*age.HybridIdentity) (*Identity, error) {
	if len(keys) < 2 || len(keys) > 3 {
		return nil, ErrDecrypt
	}
	i := &Identity{keys: make(map[string]*age.HybridIdentity)}
	for _, k := range keys {
		if k == nil {
			return nil, ErrDecrypt
		}
		id := Fingerprint(k.Recipient())
		if i.keys[id] != nil {
			return nil, ErrDecrypt
		}
		i.keys[id] = k
	}
	return i, nil
}
func canonicalID(s string) bool {
	v, e := hex.DecodeString(s)
	return e == nil && len(v) == 32 && hex.EncodeToString(v) == s
}
func validate(st []*age.Stanza) (string, [3]string, error) {
	var ids [3]string
	if len(st) != 3 {
		return "", ids, ErrFormat
	}
	fileID := ""
	for n, s := range st {
		if s == nil || s.Type != StanzaType || len(s.Args) != 5 || s.Args[4] != strconv.Itoa(n) || len(s.Body) == 0 || len(s.Body) > MaxWrap {
			return "", ids, ErrFormat
		}
		for _, v := range s.Args[:4] {
			if !canonicalID(v) {
				return "", ids, ErrFormat
			}
		}
		if n == 0 {
			fileID = s.Args[0]
			copy(ids[:], s.Args[1:4])
			if !(ids[0] < ids[1] && ids[1] < ids[2]) {
				return "", ids, ErrFormat
			}
		}
		if s.Args[0] != fileID || s.Args[1] != ids[0] || s.Args[2] != ids[1] || s.Args[3] != ids[2] {
			return "", ids, ErrFormat
		}
	}
	return fileID, ids, nil
}
func (i *Identity) Unwrap(st []*age.Stanza) ([]byte, error) {
	fileID, ids, e := validate(st)
	if e != nil {
		return nil, e
	}
	for n, pair := range pairs {
		a, b := i.keys[ids[pair[0]]], i.keys[ids[pair[1]]]
		if a == nil || b == nil {
			continue
		}
		inner, e := open(st[n].Body, b)
		if e != nil {
			continue
		}
		plain, e := open(inner, a)
		clear(inner)
		if e != nil {
			continue
		}
		ctx := contextBytes(fileID, ids, n)
		if len(plain) == len(ctx)+16 && bytes.Equal(plain[:len(ctx)], ctx) {
			key := bytes.Clone(plain[len(ctx):])
			clear(plain)
			return key, nil
		}
		clear(plain)
	}
	return nil, fmt.Errorf("%w: %w", age.ErrIncorrectIdentity, ErrDecrypt)
}
