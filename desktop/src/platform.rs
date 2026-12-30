//! 和操作系统打交道：程序目录、打开文件夹、窗口外观。

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

pub fn home() -> PathBuf {
    std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" })
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir)
}

/// 放设置和公钥副本的地方，跟着用户走，不会散落在程序旁边。
pub fn config_dir() -> PathBuf {
    if let Some(dir) = std::env::var_os("QENC_CONFIG_DIR") {
        return dir.into();
    }
    match std::env::var_os("APPDATA") {
        Some(dir) if cfg!(windows) => PathBuf::from(dir).join("QENC"),
        _ => home().join(".config").join("qenc-desktop"),
    }
}

pub fn program_dir() -> PathBuf {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(Path::to_path_buf))
        .unwrap_or_else(home)
}

/// 程序目录不能写时的备用位置。
pub fn fallback_dir() -> PathBuf {
    home().join("Documents").join("QENC")
}

/// 真的建一个临时文件再删掉，才算可写。
pub fn is_writable(dir: &Path) -> bool {
    let probe = dir.join(format!(".qenc-write-test-{}", std::process::id()));
    let ok = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&probe)
        .is_ok();
    if ok {
        let _ = fs::remove_file(&probe);
    }
    ok
}

/// 能不能在这里存放只有本人可读的文件。常见的 exFAT/FAT32 U 盘不行。
pub fn keeps_permissions(dir: &Path) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::Storage::FileSystem::{GetVolumeInformationW, GetVolumePathNameW};
        const FILE_PERSISTENT_ACLS: u32 = 8;
        let wide: Vec<u16> = dir.as_os_str().encode_wide().chain([0]).collect();
        let mut root = [0u16; 1024];
        let mut flags = 0u32;
        // SAFETY: 缓冲区长度如实传入，字符串以 0 结尾。
        let ok = unsafe {
            GetVolumePathNameW(wide.as_ptr(), root.as_mut_ptr(), root.len() as u32) != 0
                && GetVolumeInformationW(
                    root.as_ptr(),
                    std::ptr::null_mut(),
                    0,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    &mut flags,
                    std::ptr::null_mut(),
                    0,
                ) != 0
        };
        // 查不到就先放行，写入时核心还会再核实一次。
        !ok || flags & FILE_PERSISTENT_ACLS != 0
    }
    #[cfg(not(windows))]
    {
        let _ = dir;
        true
    }
}

pub fn can_store(dir: &Path) -> bool {
    dir.is_dir() && keeps_permissions(dir) && is_writable(dir)
}

pub fn open_dir(dir: &Path) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let _ = Command::new("explorer")
            .raw_arg(format!("\"{}\"", dir.display()))
            .spawn();
    }
    #[cfg(not(windows))]
    let _ = Command::new("xdg-open").arg(dir).spawn();
}

/// 在资源管理器里选中文件。
pub fn reveal(file: &Path) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let _ = Command::new("explorer")
            .raw_arg(format!("/select,\"{}\"", file.display()))
            .spawn();
    }
    #[cfg(not(windows))]
    if let Some(dir) = file.parent() {
        open_dir(dir);
    }
}

/// 无边框窗口也要有系统的圆角（Windows 11）和阴影。
#[cfg(windows)]
pub fn style_window(cc: &eframe::CreationContext<'_>) {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    use windows_sys::Win32::Graphics::Dwm::{DwmExtendFrameIntoClientArea, DwmSetWindowAttribute};
    use windows_sys::Win32::UI::Controls::MARGINS;
    const CORNER_PREFERENCE: u32 = 33;
    const BORDER_COLOR: u32 = 34;
    let Ok(handle) = cc.window_handle() else {
        return;
    };
    let RawWindowHandle::Win32(h) = handle.as_raw() else {
        return;
    };
    let hwnd = h.hwnd.get() as *mut core::ffi::c_void;
    let round: u32 = 2;
    let border: u32 = 0x00D8_D8D8;
    let margins = MARGINS {
        cxLeftWidth: 1,
        cxRightWidth: 1,
        cyTopHeight: 1,
        cyBottomHeight: 1,
    };
    // SAFETY: hwnd 是刚创建的窗口；旧系统不认识的属性会返回错误，忽略即可。
    unsafe {
        DwmSetWindowAttribute(hwnd, CORNER_PREFERENCE, (&raw const round).cast(), 4);
        DwmSetWindowAttribute(hwnd, BORDER_COLOR, (&raw const border).cast(), 4);
        DwmExtendFrameIntoClientArea(hwnd, &margins);
    }
}

/// Ctrl+V 是否正按着。界面库在剪贴板里只有文件（没有文字）时不会通知我们，所以自己看。
pub fn paste_keys_down() -> bool {
    #[cfg(windows)]
    {
        use windows_sys::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_CONTROL};
        // SAFETY: 只读取按键状态。
        unsafe { GetAsyncKeyState(VK_CONTROL as i32) < 0 && GetAsyncKeyState(b'V' as i32) < 0 }
    }
    #[cfg(not(windows))]
    false
}
