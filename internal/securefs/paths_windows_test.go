package securefs

import (
	"golang.org/x/sys/windows"
	"strings"
	"testing"
)

func TestNativeWindowsPaths(t *testing.T) {
	for _, path := range []string{`C:\恢复 目录\file.zip`, `\\server\share\恢复\file.zip`, `relative file.zip`, `\\?\C:\already-extended.zip`} {
		p, e := nativePath(path)
		if e != nil {
			t.Fatal(e)
		}
		s := windows.UTF16PtrToString(p)
		if !strings.HasPrefix(s, `\\?\`) {
			t.Fatal("not extended absolute path")
		}
	}
	if _, e := nativePath("bad\x00path"); e == nil {
		t.Fatal("NUL accepted")
	}
}
