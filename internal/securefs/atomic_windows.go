package securefs

import (
	"errors"
	"golang.org/x/sys/windows"
	"os"
	"path/filepath"
	"strings"
	"unsafe"
)

// Use extended absolute paths for Unicode/long-path Win32 file operations.
func nativePath(path string) (*uint16, error) {
	abs, e := filepath.Abs(path)
	if e != nil {
		return nil, e
	}
	if !strings.HasPrefix(abs, `\\?\`) {
		if strings.HasPrefix(abs, `\\`) {
			abs = `\\?\UNC\` + strings.TrimPrefix(abs, `\\`)
		} else {
			abs = `\\?\` + abs
		}
	}
	return windows.UTF16PtrFromString(abs)
}

// unsafe.Sizeof is used only for a documented Win32 structure size, not memory access.
func security() (*windows.SecurityAttributes, error) {
	u, e := windows.GetCurrentProcessToken().GetTokenUser()
	if e != nil {
		return nil, e
	}
	sd, e := windows.SecurityDescriptorFromString("D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;" + u.User.Sid.String() + ")")
	if e != nil {
		return nil, e
	}
	return &windows.SecurityAttributes{Length: uint32(unsafe.Sizeof(windows.SecurityAttributes{})), SecurityDescriptor: sd}, nil
}

// Refuse filesystems which cannot persist the requested access control.
func verifyPrivateHandle(h windows.Handle) error {
	var flags uint32
	if e := windows.GetVolumeInformationByHandle(h, nil, 0, nil, nil, &flags, nil, 0); e != nil {
		return e
	}
	if flags&windows.FILE_PERSISTENT_ACLS == 0 {
		return ErrPermissions
	}
	sd, e := windows.GetSecurityInfo(h, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION)
	if e != nil {
		return e
	}
	acl, _, e := sd.DACL()
	if e != nil || acl == nil {
		return ErrPermissions
	}
	control, _, e := sd.Control()
	if e != nil {
		return e
	}
	if control&windows.SE_DACL_PROTECTED == 0 {
		// Explicitly reapply the protected creator/SYSTEM DACL before writing any
		// secret data. Some providers do not preserve protection on initial creation.
		requested, e := security()
		if e != nil {
			return e
		}
		acl, _, e := requested.SecurityDescriptor.DACL()
		if e != nil || acl == nil {
			return ErrPermissions
		}
		if e = windows.SetSecurityInfo(h, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION, nil, nil, acl, nil); e != nil {
			return e
		}
		sd, e = windows.GetSecurityInfo(h, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION)
		if e != nil {
			return e
		}
		control, _, e = sd.Control()
		if e != nil || control&windows.SE_DACL_PROTECTED == 0 {
			return ErrPermissions
		}
	}
	return nil
}
func mkdirPrivate(path string) error {
	a, e := security()
	if e != nil {
		return e
	}
	p, e := nativePath(path)
	if e != nil {
		return e
	}
	if e = windows.CreateDirectory(p, a); e != nil {
		return e
	}
	h, e := windows.CreateFile(p, windows.READ_CONTROL|windows.WRITE_DAC, windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE|windows.FILE_SHARE_DELETE, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_BACKUP_SEMANTICS|windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if e == nil {
		e = verifyPrivateHandle(h)
		windows.CloseHandle(h)
	}
	if e != nil {
		_ = os.Remove(path)
	}
	return e
}
func atomicPlatform(path string, replace bool, op func(*os.File) error) error {
	if replace {
		return errors.New("Windows output replacement is disabled.")
	}
	parent := filepath.Dir(path)
	st, e := os.Lstat(parent)
	if e != nil {
		return e
	}
	if !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
		return ErrPermissions
	}
	name, e := Name()
	if e != nil {
		return e
	}
	name = filepath.Join(parent, ".qenc-tmp-"+name)
	a, e := security()
	if e != nil {
		return e
	}
	p, e := nativePath(name)
	if e != nil {
		return e
	}
	h, e := windows.CreateFile(p, windows.GENERIC_READ|windows.GENERIC_WRITE|windows.WRITE_DAC, 0, a, windows.CREATE_NEW, windows.FILE_ATTRIBUTE_NORMAL, 0)
	if e != nil {
		return e
	}
	if e = verifyPrivateHandle(h); e != nil {
		windows.CloseHandle(h)
		_ = os.Remove(name)
		return e
	}
	f := os.NewFile(uintptr(h), name)
	defer func() { f.Close(); _ = os.Remove(name) }()
	if e = op(f); e != nil {
		return e
	}
	if e = f.Sync(); e != nil {
		return e
	}
	if e = f.Close(); e != nil {
		return e
	}
	target, e := nativePath(path)
	if e != nil {
		return e
	}
	e = windows.MoveFileEx(p, target, windows.MOVEFILE_WRITE_THROUGH)
	if errors.Is(e, windows.ERROR_ALREADY_EXISTS) || errors.Is(e, windows.ERROR_FILE_EXISTS) {
		return ErrExists
	}
	return e
}

func openRead(path string) (*os.File, error) { return os.Open(path) }
