// Package bridge is the small, platform-neutral API used by the desktop and
// Apple applications. Cryptography and file format handling stay in threshold.
package bridge

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"strings"
	"sync"

	"filippo.io/age"
	"qenc.local/public/internal/securefs"
	"qenc.local/public/internal/threshold"
)

// Task is a cancellable sequence of operations; one call may run at a time.
type Task struct {
	mu       sync.Mutex
	cancel   context.CancelFunc
	running  bool
	canceled bool
	done     int64
	total    int64
	hook     func(done, total int64) // tests only
}

func NewTask() *Task { return &Task{} }

func (t *Task) Cancel() {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.canceled = true
	if t.cancel != nil {
		t.cancel()
	}
}

// Progress returns the processed and total byte counts of the current call.
func (t *Task) Progress() (done, total int64) {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.done, t.total
}

func (t *Task) begin() (context.Context, func(), error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.running {
		return nil, nil, errors.New("BUSY")
	}
	if t.canceled {
		return nil, nil, errors.New("CANCELED")
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.cancel, t.running, t.done, t.total = cancel, true, 0, 0
	return ctx, func() {
		cancel()
		t.mu.Lock()
		t.cancel, t.running = nil, false
		t.mu.Unlock()
	}, nil
}

func (t *Task) update(done, total int64) {
	t.mu.Lock()
	t.done, t.total = done, total
	t.mu.Unlock()
	if t.hook != nil {
		t.hook(done, total)
	}
}

// publicError never embeds paths, private keys, plaintext, or underlying errors.
func publicError(err error) error {
	if err == nil {
		return nil
	}
	code := "IO_ERROR"
	switch {
	case errors.Is(err, context.Canceled):
		code = "CANCELED"
	case errors.Is(err, securefs.ErrExists), errors.Is(err, os.ErrExist):
		code = "DESTINATION_EXISTS"
	case errors.Is(err, threshold.ErrKey):
		code = "INVALID_KEY"
	case errors.Is(err, threshold.ErrDecrypt), errors.Is(err, threshold.ErrFormat):
		code = "DECRYPTION_FAILED"
	case errors.Is(err, securefs.ErrPermissions):
		code = "UNSAFE_PATH"
	default:
		if c := platformCode(err); c != "" {
			code = c
		} else if errors.Is(err, os.ErrNotExist) {
			code = "NOT_FOUND"
		} else if errors.Is(err, os.ErrPermission) {
			code = "ACCESS_DENIED"
		}
	}
	return errors.New(code)
}

func loadPublic(path string) (*threshold.PublicSet, error) {
	b, err := securefs.ReadFile(path, threshold.MaxPublic)
	if err != nil {
		return nil, err
	}
	return threshold.ParsePublic(b)
}

func loadPrivate(path string) (*age.HybridIdentity, error) {
	b, err := securefs.ReadFile(path, threshold.MaxPrivate)
	if err != nil {
		return nil, err
	}
	key, err := threshold.ParsePrivate(b)
	clear(b)
	return key, err
}

// PublicFingerprint returns the key set fingerprint of a .qpub file.
func PublicFingerprint(path string) (string, error) {
	p, err := loadPublic(path)
	if err != nil {
		return "", publicError(err)
	}
	return p.Fingerprint(), nil
}

// PublicKeyIDs returns the three public key IDs of a .qpub file, in slot order.
func PublicKeyIDs(path string) ([]string, error) {
	b, err := securefs.ReadFile(path, threshold.MaxPublic)
	if err != nil {
		return nil, publicError(err)
	}
	p, err := threshold.ParsePublic(b)
	if err != nil {
		return nil, publicError(err)
	}
	ids := make([]string, 0, 3)
	for _, line := range strings.Split(strings.TrimSuffix(string(p.Encode()), "\n"), "\n")[1:] {
		r, err := age.ParseHybridRecipient(line)
		if err != nil {
			return nil, publicError(threshold.ErrKey)
		}
		ids = append(ids, threshold.Fingerprint(r))
	}
	return ids, nil
}

// PrivateKeyID returns the PUBLIC key ID which belongs to a .qkey file.
func PrivateKeyID(path string) (string, error) {
	key, err := loadPrivate(path)
	if err != nil {
		return "", publicError(err)
	}
	return threshold.Fingerprint(key.Recipient()), nil
}

func validID(s string) bool {
	b, err := hex.DecodeString(s)
	return err == nil && len(b) == sha256.Size && hex.EncodeToString(b) == s
}

func setFingerprint(ids []string) string {
	h := sha256.New()
	h.Write([]byte("QENC23/KEYSET/v1"))
	for _, id := range ids {
		b, _ := hex.DecodeString(id)
		h.Write(b)
	}
	return hex.EncodeToString(h.Sum(nil))
}

// CipherKeyIDs reads the public key IDs named by the first record of an
// encrypted file. Nothing is authenticated here: the result only helps an
// application suggest matching key files. Decryption still checks everything.
func CipherKeyIDs(path string) (fingerprint string, ids []string, err error) {
	f, err := securefs.OpenRegular(path)
	if err != nil {
		return "", nil, publicError(err)
	}
	defer f.Close()
	r := bufio.NewReaderSize(io.LimitReader(f, 1024), 1024)
	magic, err := r.ReadString('\n')
	if err != nil || magic != "age-encryption.org/v1\n" {
		return "", nil, publicError(threshold.ErrFormat)
	}
	line, err := r.ReadString('\n')
	if err != nil {
		return "", nil, publicError(threshold.ErrFormat)
	}
	fields := strings.Split(strings.TrimSuffix(line, "\n"), " ")
	if len(fields) != 7 || fields[0] != "->" || fields[1] != threshold.StanzaType || fields[6] != "0" {
		return "", nil, publicError(threshold.ErrFormat)
	}
	ids = fields[3:6]
	if !validID(ids[0]) || !validID(ids[1]) || !validID(ids[2]) || ids[0] >= ids[1] || ids[1] >= ids[2] {
		return "", nil, publicError(threshold.ErrFormat)
	}
	return setFingerprint(ids), ids, nil
}

// CreateWorkspace creates a private, unpredictable directory within an
// application-owned temporary directory. The caller removes it afterwards.
func CreateWorkspace(parent string) (string, error) {
	dir, err := securefs.NewPrivateDir(parent, "qenc-work-")
	return dir, publicError(err)
}

// MakeDirectories creates missing output directories with private permissions.
func MakeDirectories(path string) error {
	return publicError(securefs.MakeDirectories(path))
}

func (t *Task) GenerateKeys(parent string) (string, error) {
	ctx, done, err := t.begin()
	if err != nil {
		return "", err
	}
	defer done()
	path, err := threshold.GenerateFiles(ctx, parent)
	return path, publicError(err)
}

func (t *Task) EncryptFile(source, target, publicPath string) error {
	ctx, done, err := t.begin()
	if err != nil {
		return err
	}
	defer done()
	pub, err := loadPublic(publicPath)
	if err != nil {
		return publicError(err)
	}
	return publicError(threshold.EncryptFile(ctx, source, target, pub, t.update))
}

func (t *Task) DecryptFile(source, target, keyA, keyB, keyC string) error {
	ctx, done, err := t.begin()
	if err != nil {
		return err
	}
	defer done()
	paths := []string{keyA, keyB}
	if keyC != "" {
		paths = append(paths, keyC)
	}
	keys := make([]*age.HybridIdentity, 0, len(paths))
	for _, path := range paths {
		key, err := loadPrivate(path)
		if err != nil {
			return publicError(err)
		}
		keys = append(keys, key)
	}
	return publicError(threshold.DecryptFile(ctx, source, target, keys, t.update))
}

// PublishFile copies an already authenticated result to a coordinated external
// directory using a same-directory temporary file and exclusive atomic rename.
func (t *Task) PublishFile(source, target string) error {
	ctx, done, err := t.begin()
	if err != nil {
		return err
	}
	defer done()
	in, err := securefs.OpenRegular(source)
	if err != nil {
		return publicError(err)
	}
	defer in.Close()
	info, err := in.Stat()
	if err != nil {
		return publicError(err)
	}
	err = securefs.AtomicWrite(target, false, func(out *os.File) error {
		buf := make([]byte, 256*1024)
		defer clear(buf)
		var count int64
		for {
			if e := ctx.Err(); e != nil {
				return e
			}
			n, re := in.Read(buf)
			if n > 0 {
				written, e := out.Write(buf[:n])
				clear(buf[:n])
				if e != nil {
					return e
				}
				if written != n {
					return io.ErrShortWrite
				}
				count += int64(n)
				t.update(count, info.Size())
			}
			if re == io.EOF {
				return ctx.Err()
			}
			if re != nil {
				return re
			}
			if n == 0 {
				return io.ErrNoProgress
			}
		}
	})
	return publicError(err)
}
