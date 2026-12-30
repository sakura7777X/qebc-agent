package bridge

import (
	"errors"

	"golang.org/x/sys/windows"
)

func platformCode(err error) string {
	switch {
	case errors.Is(err, windows.ERROR_DISK_FULL), errors.Is(err, windows.ERROR_HANDLE_DISK_FULL):
		return "NO_SPACE"
	case errors.Is(err, windows.ERROR_SHARING_VIOLATION), errors.Is(err, windows.ERROR_LOCK_VIOLATION):
		return "FILE_BUSY"
	case errors.Is(err, windows.ERROR_WRITE_PROTECT):
		return "ACCESS_DENIED"
	}
	return ""
}
