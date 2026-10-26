// Package threshold implements a 2-of-3 recipient extension using official age operations.
package threshold

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"sort"
	"strings"

	"filippo.io/age"
)

var ErrKey = errors.New("Invalid key file.")
var ErrDecrypt = errors.New("Decryption failed.")
var ErrFormat = errors.New("Invalid encrypted file.")

const MaxPublic = 16384
const MaxPrivate = 4096

type PublicSet struct {
	recipients [3]*age.HybridRecipient
	ids        [3]string
}

func Fingerprint(r *age.HybridRecipient) string {
	h := sha256.Sum256([]byte("QENC23/KEYID/v1" + r.String()))
	return hex.EncodeToString(h[:])
}
func newSet(rs []*age.HybridRecipient) (*PublicSet, error) {
	if len(rs) != 3 {
		return nil, ErrKey
	}
	sort.Slice(rs, func(i, j int) bool { return Fingerprint(rs[i]) < Fingerprint(rs[j]) })
	p := &PublicSet{}
	for i, r := range rs {
		p.recipients[i] = r
		p.ids[i] = Fingerprint(r)
		if i > 0 && p.ids[i] == p.ids[i-1] {
			return nil, ErrKey
		}
	}
	return p, nil
}
func Generate() (*PublicSet, []*age.HybridIdentity, error) {
	ids := make([]*age.HybridIdentity, 0, 3)
	rs := make([]*age.HybridRecipient, 0, 3)
	for range 3 {
		i, e := age.GenerateHybridIdentity()
		if e != nil {
			return nil, nil, e
		}
		ids = append(ids, i)
		rs = append(rs, i.Recipient())
	}
	p, e := newSet(rs)
	return p, ids, e
}
func (p *PublicSet) Fingerprint() string {
	h := sha256.New()
	h.Write([]byte("QENC23/KEYSET/v1"))
	for _, id := range p.ids {
		b, _ := hex.DecodeString(id)
		h.Write(b)
	}
	return hex.EncodeToString(h.Sum(nil))
}
func (p *PublicSet) Encode() []byte {
	var b strings.Builder
	b.WriteString("QENCPUB1\n")
	for _, r := range p.recipients {
		b.WriteString(r.String())
		b.WriteByte('\n')
	}
	return []byte(b.String())
}
func ParsePublic(b []byte) (*PublicSet, error) {
	if len(b) > MaxPublic || bytes.Contains(b, []byte{0}) {
		return nil, ErrKey
	}
	s := strings.ReplaceAll(string(b), "\r\n", "\n")
	s = strings.TrimSuffix(s, "\n")
	ls := strings.Split(s, "\n")
	if len(ls) != 4 || ls[0] != "QENCPUB1" {
		return nil, ErrKey
	}
	rs := make([]*age.HybridRecipient, 0, 3)
	for _, l := range ls[1:] {
		r, e := age.ParseHybridRecipient(l)
		if e != nil || r.String() != l {
			return nil, ErrKey
		}
		rs = append(rs, r)
	}
	return newSet(rs)
}
func ParsePrivate(b []byte) (*age.HybridIdentity, error) {
	if len(b) > MaxPrivate {
		return nil, ErrKey
	}
	s := string(b)
	if strings.HasSuffix(s, "\n") {
		s = strings.TrimSuffix(strings.TrimSuffix(s, "\n"), "\r")
	}
	i, e := age.ParseHybridIdentity(s)
	if e != nil || i.String() != s {
		return nil, ErrKey
	}
	return i, nil
}
func ReadBounded(r io.Reader, n int) ([]byte, error) {
	b, e := io.ReadAll(io.LimitReader(r, int64(n)+1))
	if e != nil {
		return nil, e
	}
	if len(b) > n {
		return nil, ErrKey
	}
	return b, nil
}
func RandomName() (string, error) {
	var b [24]byte
	if _, e := rand.Read(b[:]); e != nil {
		return "", e
	}
	return hex.EncodeToString(b[:]), nil
}
