//go:build darwin

package securefs

import (
	"errors"
	"os"
	"path/filepath"

	"golang.org/x/sys/unix"
)

// openDirectory rejects symbolic links in every path component. Opening the
// selected directory in one call also works with macOS sandbox extensions,
// which do not grant permission to open each ancestor for reading.
func openDirectory(path string) (int, error) {
	abs, err := filepath.Abs(path)
	if err != nil {
		return -1, err
	}
	return unix.Open(abs, unix.O_RDONLY|unix.O_DIRECTORY|unix.O_CLOEXEC|unix.O_NOFOLLOW_ANY, 0)
}

func validBase(base string) bool {
	return base != "" && base != "." && base != ".." && filepath.Base(base) == base
}

func atomicPlatform(path string, replace bool, op func(*os.File) error) error {
	// Replacing existing data is never needed by this project.
	if replace {
		return ErrPermissions
	}
	base := filepath.Base(path)
	if !validBase(base) {
		return ErrPermissions
	}
	fd, err := openDirectory(filepath.Dir(path))
	if err != nil {
		return err
	}
	defer unix.Close(fd)
	random, err := Name()
	if err != nil {
		return err
	}
	temp := ".qenc-tmp-" + random
	n, err := unix.Openat(fd, temp, unix.O_RDWR|unix.O_CREAT|unix.O_EXCL|unix.O_CLOEXEC|unix.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	f := os.NewFile(uintptr(n), temp)
	defer func() { _ = f.Close(); _ = unix.Unlinkat(fd, temp, 0) }()
	if err = op(f); err != nil {
		return err
	}
	if err = f.Sync(); err != nil {
		return err
	}
	if err = f.Close(); err != nil {
		return err
	}
	// RENAME_EXCL makes the existing-target check atomic. Never fall back to
	// a replacement rename if the filesystem or provider does not support it.
	err = unix.RenameatxNp(fd, temp, fd, base, unix.RENAME_EXCL)
	if errors.Is(err, unix.EEXIST) || errors.Is(err, unix.ENOTEMPTY) {
		return ErrExists
	}
	if err != nil {
		return err
	}
	_ = unix.Fsync(fd)
	return nil
}

func mkdirPrivate(path string) error {
	base := filepath.Base(path)
	if !validBase(base) {
		return ErrPermissions
	}
	fd, err := openDirectory(filepath.Dir(path))
	if err != nil {
		return err
	}
	defer unix.Close(fd)
	return unix.Mkdirat(fd, base, 0700)
}

func openRead(path string) (*os.File, error) {
	base := filepath.Base(path)
	if !validBase(base) {
		return nil, ErrPermissions
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	// A sandbox extension for a user-selected file need not permit opening its
	// parent directory. Reject symlinks throughout the path in the same open.
	n, err := unix.Open(abs, unix.O_RDONLY|unix.O_CLOEXEC|unix.O_NONBLOCK|unix.O_NOFOLLOW_ANY, 0)
	if err != nil {
		return nil, err
	}
	return os.NewFile(uintptr(n), base), nil
}
