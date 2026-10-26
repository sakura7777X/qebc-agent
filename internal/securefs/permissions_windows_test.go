package securefs

import (
	"golang.org/x/sys/windows"
	"os"
	"path/filepath"
	"testing"
)

func TestWindowsPrivateACL(t *testing.T) {
	path := filepath.Join(t.TempDir(), "acl-probe")
	p, e := windows.UTF16PtrFromString(path)
	if e != nil {
		t.Fatal(e)
	}
	sa, e := security()
	if e != nil {
		t.Fatal(e)
	}
	h, e := windows.CreateFile(p, windows.GENERIC_READ|windows.GENERIC_WRITE|windows.WRITE_DAC, 0, sa, windows.CREATE_NEW, windows.FILE_ATTRIBUTE_NORMAL, 0)
	if e != nil {
		t.Fatal(e)
	}
	defer windows.CloseHandle(h)
	defer os.Remove(path)
	var flags uint32
	e = windows.GetVolumeInformationByHandle(h, nil, 0, nil, nil, &flags, nil, 0)
	t.Logf("Volume flags=0x%x error=%v", flags, e)
	sd, e := windows.GetSecurityInfo(h, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION)
	if e != nil {
		t.Fatal(e)
	}
	control, _, e := sd.Control()
	t.Logf("ACL control=0x%x error=%v", control, e)
	acl, defaulted, e := sd.DACL()
	t.Logf("DACL present=%v defaulted=%v error=%v", acl != nil, defaulted, e)
	if e = verifyPrivateHandle(h); e != nil {
		t.Fatal(e)
	}
}
