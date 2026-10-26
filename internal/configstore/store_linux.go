//go:build linux

package configstore

import (
	"context"
	"errors"
	"golang.org/x/sys/unix"
	"io"
	"os"
	"path/filepath"
	"qenc.local/public/internal/securefs"
	"qenc.local/public/internal/threshold"
	"time"
)

var ErrConfig = errors.New("Public key configuration is missing, invalid, or unsafe.")
var ErrDifferent = errors.New("A different public key set is already configured. Use init --replace explicitly.")

func DefaultDir() (string, error) {
	base := os.Getenv("XDG_CONFIG_HOME")
	if base != "" {
		if !filepath.IsAbs(base) {
			return "", ErrConfig
		}
	} else {
		h, e := os.UserHomeDir()
		if e != nil {
			return "", ErrConfig
		}
		base = filepath.Join(h, ".config")
	}
	return filepath.Join(base, "qenc"), nil
}
func directory(ctx context.Context, path string, create bool) (int, error) {
	fd, e := securefs.OpenDirectory(path, create)
	if e != nil {
		return -1, ErrConfig
	}
	fail := func() (int, error) { unix.Close(fd); return -1, ErrConfig }
	var st unix.Stat_t
	if unix.Fstat(fd, &st) != nil || st.Uid != uint32(os.Geteuid()) || st.Mode&0777 != 0700 {
		return fail()
	}
	for {
		if err := ctx.Err(); err != nil {
			unix.Close(fd)
			return -1, err
		}
		e = unix.Flock(fd, unix.LOCK_EX|unix.LOCK_NB)
		if e == nil {
			return fd, nil
		}
		if !errors.Is(e, unix.EWOULDBLOCK) {
			return fail()
		}
		select {
		case <-ctx.Done():
			unix.Close(fd)
			return -1, ctx.Err()
		case <-time.After(20 * time.Millisecond):
		}
	}
}
func read(fd int) (*threshold.PublicSet, error) {
	n, e := unix.Openat(fd, "public.qpub", unix.O_RDONLY|unix.O_NOFOLLOW|unix.O_CLOEXEC|unix.O_NONBLOCK, 0)
	if e != nil {
		return nil, e
	}
	f := os.NewFile(uintptr(n), "public.qpub")
	defer f.Close()
	var st unix.Stat_t
	if unix.Fstat(n, &st) != nil || st.Uid != uint32(os.Geteuid()) || st.Mode&unix.S_IFMT != unix.S_IFREG || st.Mode&0777 != 0600 || st.Nlink != 1 {
		return nil, ErrConfig
	}
	b, e := io.ReadAll(io.LimitReader(f, threshold.MaxPublic+1))
	if e != nil {
		return nil, ErrConfig
	}
	p, e := threshold.ParsePublic(b)
	if e != nil {
		return nil, ErrConfig
	}
	return p, nil
}
func Load(ctx context.Context, path string) (*threshold.PublicSet, error) {
	fd, e := directory(ctx, path, false)
	if e != nil {
		return nil, e
	}
	defer unix.Close(fd)
	p, e := read(fd)
	if e != nil {
		return nil, ErrConfig
	}
	return p, nil
}
func Import(ctx context.Context, path, source string, replace bool) (*threshold.PublicSet, error) {
	b, e := securefs.ReadFile(source, threshold.MaxPublic)
	if e != nil {
		return nil, ErrConfig
	}
	p, e := threshold.ParsePublic(b)
	if e != nil {
		return nil, ErrConfig
	}
	fd, e := directory(ctx, path, true)
	if e != nil {
		return nil, e
	}
	defer unix.Close(fd)
	old, e := read(fd)
	if e == nil {
		if old.Fingerprint() == p.Fingerprint() {
			return old, nil
		}
		if !replace {
			return nil, ErrDifferent
		}
	} else if !errors.Is(e, unix.ENOENT) {
		return nil, ErrConfig
	}
	e = securefs.AtomicAt(fd, "public.qpub", replace, func(f *os.File) error { _, e := f.Write(p.Encode()); return e })
	if e != nil {
		return nil, e
	}
	return p, nil
}
