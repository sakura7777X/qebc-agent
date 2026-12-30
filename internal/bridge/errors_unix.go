//go:build unix

package bridge

import (
	"errors"

	"golang.org/x/sys/unix"
)

func platformCode(err error) string {
	switch {
	case errors.Is(err, unix.ENOSPC), errors.Is(err, unix.EDQUOT):
		return "NO_SPACE"
	case errors.Is(err, unix.ELOOP):
		return "UNSAFE_PATH"
	}
	return ""
}
