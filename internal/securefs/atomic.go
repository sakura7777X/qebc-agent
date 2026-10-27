package securefs

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
)

var ErrExists = errors.New("Destination already exists.")
var ErrPermissions = errors.New("Unsafe file permissions or symbolic link.")

func Name() (string, error) {
	var b [24]byte
	_, e := rand.Read(b[:])
	return hex.EncodeToString(b[:]), e
}
func AtomicWrite(path string, replace bool, operation func(*os.File) error) error {
	if !replace {
		if _, e := os.Lstat(path); e == nil {
			return ErrExists
		} else if !os.IsNotExist(e) {
			return e
		}
	}
	return atomicPlatform(path, replace, operation)
}
func ReadFile(path string, limit int) ([]byte, error) {
	f, e := OpenRegular(path)
	if e != nil {
		return nil, e
	}
	defer f.Close()
	st, e := f.Stat()
	if e != nil {
		return nil, e
	}
	if !st.Mode().IsRegular() {
		return nil, ErrPermissions
	}
	b, e := io.ReadAll(io.LimitReader(f, int64(limit)+1))
	if len(b) > limit {
		return nil, errors.New("File too large.")
	}
	return b, e
}
func NewPrivateDir(parent, prefix string) (string, error) {
	name, e := Name()
	if e != nil {
		return "", e
	}
	path := filepath.Join(parent, prefix+name)
	if e = mkdirPrivate(path); e != nil {
		return "", e
	}
	return path, nil
}

// MakeDirectories creates missing output directories with private permissions.
// Existing directories keep their permissions; symbolic links are rejected.
// AtomicWrite separately validates the destination when publishing each file.
func MakeDirectories(path string) error {
	abs, e := filepath.Abs(path)
	if e != nil {
		return e
	}
	parent := filepath.Dir(abs)
	if parent != abs {
		if e = MakeDirectories(parent); e != nil {
			return e
		}
	}
	st, e := os.Lstat(abs)
	if os.IsNotExist(e) {
		if e = mkdirPrivate(abs); e != nil && !os.IsExist(e) {
			return e
		}
		st, e = os.Lstat(abs)
	}
	if e != nil {
		return e
	}
	if !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
		return ErrPermissions
	}
	return nil
}

// OpenRegular opens without FIFO blocking on Linux, then validates the descriptor.
func OpenRegular(path string) (*os.File, error) {
	f, e := openRead(path)
	if e != nil {
		return nil, e
	}
	st, e := f.Stat()
	if e != nil {
		f.Close()
		return nil, e
	}
	if !st.Mode().IsRegular() {
		f.Close()
		return nil, ErrPermissions
	}
	return f, nil
}
