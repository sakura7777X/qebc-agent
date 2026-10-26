package threshold

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"

	"filippo.io/age"
	"qenc.local/public/internal/securefs"
)

type Progress func(done, total int64)
type countingReader struct {
	r        io.Reader
	n, total int64
	progress Progress
}

func (r *countingReader) Read(b []byte) (int, error) {
	n, e := r.r.Read(b)
	r.n += int64(n)
	if r.progress != nil {
		r.progress(r.n, r.total)
	}
	return n, e
}
func copyStream(ctx context.Context, dst io.Writer, src io.Reader, dec bool) error {
	b := make([]byte, 256*1024)
	defer clear(b)
	emptyReads := 0
	for {
		if e := ctx.Err(); e != nil {
			return e
		}
		n, re := src.Read(b)
		if n > 0 {
			emptyReads = 0
			if e := ctx.Err(); e != nil {
				return e
			}
			wn, e := dst.Write(b[:n])
			clear(b[:n])
			if e != nil {
				return e
			}
			if wn != n {
				return io.ErrShortWrite
			}
		}
		if re == io.EOF {
			return nil
		}
		if re != nil {
			if dec {
				return ErrDecrypt
			}
			return re
		}
		if n == 0 {
			emptyReads++
			if emptyReads >= 100 {
				return io.ErrNoProgress
			}
		}
	}
}

// Read only a bounded age header, then replay it to the upstream parser.
func boundedHeader(in io.Reader) (io.Reader, error) {
	br := bufio.NewReaderSize(in, 4096)
	header := make([]byte, 0, 4096)
	for {
		line, e := br.ReadSlice('\n')
		if len(header)+len(line) > MaxHeader {
			return nil, ErrFormat
		}
		header = append(header, line...)
		if e == nil && bytes.HasPrefix(line, []byte("--- ")) {
			return io.MultiReader(bytes.NewReader(header), br), nil
		}
		if e != nil && e != bufio.ErrBufferFull {
			return nil, ErrFormat
		}
	}
}
func openInput(path string) (*os.File, int64, error) {
	f, e := securefs.OpenRegular(path)
	if e != nil {
		return nil, 0, e
	}
	st, e := f.Stat()
	if e != nil {
		f.Close()
		return nil, 0, e
	}
	if !st.Mode().IsRegular() {
		f.Close()
		return nil, 0, errors.New("Input must be a regular file.")
	}
	return f, st.Size(), nil
}
func EncryptFile(ctx context.Context, source, target string, pub *PublicSet, progress Progress) error {
	if pub == nil {
		return ErrKey
	}
	f, size, e := openInput(source)
	if e != nil {
		return e
	}
	defer f.Close()
	return securefs.AtomicWrite(target, false, func(out *os.File) error {
		if e := ctx.Err(); e != nil {
			return e
		}
		w, e := age.Encrypt(out, pub)
		if e != nil {
			return e
		}
		r := &countingReader{r: f, total: size, progress: progress}
		if e = copyStream(ctx, w, r, false); e != nil {
			return e
		}
		if e = ctx.Err(); e != nil {
			return e
		}
		return w.Close()
	})
}
func DecryptFile(ctx context.Context, source, target string, keys []*age.HybridIdentity, progress Progress) error {
	id, e := NewIdentity(keys)
	if e != nil {
		return ErrDecrypt
	}
	f, size, e := openInput(source)
	if e != nil {
		return e
	}
	defer f.Close()
	count := &countingReader{r: f, total: size, progress: progress}
	bounded, e := boundedHeader(count)
	if e != nil {
		return ErrFormat
	}
	r, e := age.Decrypt(bounded, id)
	if e != nil {
		return ErrDecrypt
	}
	return securefs.AtomicWrite(target, false, func(out *os.File) error {
		if e := copyStream(ctx, out, r, true); e != nil {
			return e
		}
		return ctx.Err()
	})
}
func DecryptedName(source string) string {
	n := filepath.Base(source)
	if strings.HasSuffix(n, ".qage") && len(n) > 5 {
		return strings.TrimSuffix(n, ".qage")
	}
	return n + ".decrypted"
}
func GenerateFiles(ctx context.Context, parent string) (string, error) {
	if e := ctx.Err(); e != nil {
		return "", e
	}
	pub, keys, e := Generate()
	if e != nil {
		return "", e
	}
	dir, e := securefs.NewPrivateDir(parent, "QENC-keys-")
	if e != nil {
		return "", e
	}
	complete := false
	defer func() {
		if !complete {
			_ = os.RemoveAll(dir)
		}
	}()
	write := func(name string, b []byte) error {
		return securefs.AtomicWrite(filepath.Join(dir, name), false, func(f *os.File) error {
			if e := ctx.Err(); e != nil {
				return e
			}
			_, e := f.Write(b)
			return e
		})
	}
	for _, key := range keys {
		b := []byte(key.String() + "\n")
		e = write(Fingerprint(key.Recipient())+".qkey", b)
		clear(b)
		if e != nil {
			return "", e
		}
	}
	if e = write("public.qpub", pub.Encode()); e != nil {
		return "", e
	}
	if e = ctx.Err(); e != nil {
		return "", e
	}
	complete = true
	return dir, nil
}
