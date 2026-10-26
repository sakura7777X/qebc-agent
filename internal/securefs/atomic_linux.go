package securefs

import (
	"errors"
	"golang.org/x/sys/unix"
	"os"
	"path/filepath"
	"strings"
)

// OpenDirectory walks directory descriptors without following symlinks.
func OpenDirectory(path string, create bool) (int, error) {
	abs, e := filepath.Abs(path)
	if e != nil {
		return -1, e
	}
	fd, e := unix.Open("/", unix.O_RDONLY|unix.O_DIRECTORY|unix.O_CLOEXEC, 0)
	if e != nil {
		return -1, e
	}
	for _, part := range strings.Split(strings.TrimPrefix(abs, "/"), "/") {
		if part == "" {
			continue
		}
		next, err := unix.Openat(fd, part, unix.O_RDONLY|unix.O_DIRECTORY|unix.O_CLOEXEC|unix.O_NOFOLLOW, 0)
		if errors.Is(err, unix.ENOENT) && create {
			err = unix.Mkdirat(fd, part, 0700)
			if err == nil || errors.Is(err, unix.EEXIST) {
				next, err = unix.Openat(fd, part, unix.O_RDONLY|unix.O_DIRECTORY|unix.O_CLOEXEC|unix.O_NOFOLLOW, 0)
			}
		}
		unix.Close(fd)
		if err != nil {
			return -1, err
		}
		fd = next
	}
	return fd, nil
}
func AtomicAt(fd int, base string, replace bool, op func(*os.File) error) error {
	if base == "" || base == "." || base == ".." || filepath.Base(base) != base {
		return ErrPermissions
	}
	name, e := Name()
	if e != nil {
		return e
	}
	name = ".qenc-tmp-" + name
	n, e := unix.Openat(fd, name, unix.O_RDWR|unix.O_CREAT|unix.O_EXCL|unix.O_CLOEXEC|unix.O_NOFOLLOW, 0600)
	if e != nil {
		return e
	}
	f := os.NewFile(uintptr(n), name)
	defer func() { f.Close(); _ = unix.Unlinkat(fd, name, 0) }()
	if e = op(f); e != nil {
		return e
	}
	if e = f.Sync(); e != nil {
		return e
	}
	if e = f.Close(); e != nil {
		return e
	}
	if replace {
		e = unix.Renameat(fd, name, fd, base)
	} else {
		e = unix.Renameat2(fd, name, fd, base, unix.RENAME_NOREPLACE)
	}
	if errors.Is(e, unix.EEXIST) {
		return ErrExists
	}
	if e != nil {
		return e
	}
	// Publication already succeeded. Directory fsync is best effort on filesystems
	// that reject it; file content was fsynced before publication.
	_ = unix.Fsync(fd)
	return nil
}
func atomicPlatform(path string, replace bool, op func(*os.File) error) error {
	fd, e := OpenDirectory(filepath.Dir(path), false)
	if e != nil {
		return e
	}
	defer unix.Close(fd)
	return AtomicAt(fd, filepath.Base(path), replace, op)
}
func mkdirPrivate(path string) error {
	fd, e := OpenDirectory(filepath.Dir(path), false)
	if e != nil {
		return e
	}
	defer unix.Close(fd)
	return unix.Mkdirat(fd, filepath.Base(path), 0700)
}

func openRead(path string) (*os.File, error) {
	fd, e := unix.Open(path, unix.O_RDONLY|unix.O_CLOEXEC|unix.O_NONBLOCK, 0)
	if e != nil {
		return nil, e
	}
	return os.NewFile(uintptr(fd), path), nil
}
