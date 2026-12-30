//go:build unix

package bridge

import "golang.org/x/sys/unix"

var diskFull error = unix.ENOSPC
