//! 加密核心的接口。算法和文件格式全部在 Go 代码里，这里只负责调用。

use std::ffi::{CStr, CString, c_char};
use std::path::{Path, PathBuf};

unsafe extern "C" {
    fn qenc_free(s: *mut c_char);
    fn qenc_task_new() -> u64;
    fn qenc_task_free(task: u64);
    fn qenc_task_cancel(task: u64);
    fn qenc_task_progress(task: u64, done: *mut i64, total: *mut i64);
    fn qenc_public_info(path: *const c_char) -> *mut c_char;
    fn qenc_private_info(path: *const c_char) -> *mut c_char;
    fn qenc_cipher_info(path: *const c_char) -> *mut c_char;
    fn qenc_make_dirs(path: *const c_char) -> *mut c_char;
    fn qenc_generate(task: u64, parent: *const c_char) -> *mut c_char;
    fn qenc_encrypt(
        task: u64,
        source: *const c_char,
        target: *const c_char,
        public: *const c_char,
    ) -> *mut c_char;
    fn qenc_decrypt(
        task: u64,
        source: *const c_char,
        target: *const c_char,
        a: *const c_char,
        b: *const c_char,
        c: *const c_char,
    ) -> *mut c_char;
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Canceled,
    Exists,
    NoSpace,
    InvalidKey,
    Decrypt,
    UnsafePath,
    Busy,
    NotFound,
    Access,
    Io,
}

impl Error {
    fn parse(code: &str) -> Self {
        match code {
            "CANCELED" => Self::Canceled,
            "DESTINATION_EXISTS" => Self::Exists,
            "NO_SPACE" => Self::NoSpace,
            "INVALID_KEY" => Self::InvalidKey,
            "DECRYPTION_FAILED" => Self::Decrypt,
            "UNSAFE_PATH" => Self::UnsafePath,
            "FILE_BUSY" => Self::Busy,
            "NOT_FOUND" => Self::NotFound,
            "ACCESS_DENIED" => Self::Access,
            _ => Self::Io,
        }
    }

    pub fn text(self) -> &'static str {
        match self {
            Self::Canceled => "已取消",
            Self::Exists => "同名文件已存在",
            Self::NoSpace => "磁盘空间不够",
            Self::InvalidKey => "密钥文件无效",
            Self::Decrypt => "解不开：文件损坏，或不是 QENC 加密的",
            Self::UnsafePath => "这个位置不支持权限保护，换个文件夹再试",
            Self::Busy => "文件正被别的程序占用",
            Self::NotFound => "找不到文件",
            Self::Access => "没有权限读写",
            Self::Io => "读写失败",
        }
    }
}

pub type Result<T> = std::result::Result<T, Error>;

fn c(path: &Path) -> Result<CString> {
    // Windows 上不成对的代理字符无法转成 UTF-8，这种路径核心也打不开。
    let text = path.to_str().ok_or(Error::Io)?;
    CString::new(text).map_err(|_| Error::Io)
}

fn take(raw: *mut c_char) -> Result<Vec<String>> {
    if raw.is_null() {
        return Err(Error::Io);
    }
    // SAFETY: 核心返回以 0 结尾的字符串，读完后交还给它释放。
    let text = unsafe {
        let text = CStr::from_ptr(raw).to_string_lossy().into_owned();
        qenc_free(raw);
        text
    };
    let mut lines = text.split('\n').map(str::to_owned);
    match lines.next().as_deref() {
        Some("OK") => Ok(lines.collect()),
        Some(code) => Err(Error::parse(code)),
        None => Err(Error::Io),
    }
}

/// 一组密钥：总指纹和三把密钥各自的编号。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KeySet {
    pub fingerprint: String,
    pub ids: [String; 3],
}

fn key_set(mut lines: Vec<String>) -> Result<KeySet> {
    if lines.len() != 4 {
        return Err(Error::Io);
    }
    let ids = lines.split_off(1);
    Ok(KeySet {
        fingerprint: lines.remove(0),
        ids: ids.try_into().map_err(|_| Error::Io)?,
    })
}

pub fn public_info(path: &Path) -> Result<KeySet> {
    let p = c(path)?;
    key_set(take(unsafe { qenc_public_info(p.as_ptr()) })?)
}

/// 密文开头写着它属于哪组密钥（只作提示，解密时核心会完整校验）。
pub fn cipher_info(path: &Path) -> Result<KeySet> {
    let p = c(path)?;
    key_set(take(unsafe { qenc_cipher_info(p.as_ptr()) })?)
}

pub fn private_id(path: &Path) -> Result<String> {
    let p = c(path)?;
    take(unsafe { qenc_private_info(p.as_ptr()) })?
        .pop()
        .ok_or(Error::Io)
}

pub fn make_dirs(path: &Path) -> Result<()> {
    let p = c(path)?;
    take(unsafe { qenc_make_dirs(p.as_ptr()) }).map(|_| ())
}

/// 可取消、可查询进度的操作。
pub struct Task(u64);

impl Task {
    pub fn new() -> Self {
        Self(unsafe { qenc_task_new() })
    }

    pub fn cancel(&self) {
        unsafe { qenc_task_cancel(self.0) }
    }

    pub fn progress(&self) -> (u64, u64) {
        let (mut done, mut total) = (0i64, 0i64);
        unsafe { qenc_task_progress(self.0, &mut done, &mut total) };
        (done.max(0) as u64, total.max(0) as u64)
    }

    pub fn generate(&self, parent: &Path) -> Result<PathBuf> {
        let p = c(parent)?;
        take(unsafe { qenc_generate(self.0, p.as_ptr()) })?
            .pop()
            .map(PathBuf::from)
            .ok_or(Error::Io)
    }

    pub fn encrypt(&self, source: &Path, target: &Path, public: &Path) -> Result<()> {
        let (s, t, p) = (c(source)?, c(target)?, c(public)?);
        take(unsafe { qenc_encrypt(self.0, s.as_ptr(), t.as_ptr(), p.as_ptr()) }).map(|_| ())
    }

    pub fn decrypt(&self, source: &Path, target: &Path, a: &Path, b: &Path) -> Result<()> {
        let (s, t, a, b) = (c(source)?, c(target)?, c(a)?, c(b)?);
        take(unsafe {
            qenc_decrypt(
                self.0,
                s.as_ptr(),
                t.as_ptr(),
                a.as_ptr(),
                b.as_ptr(),
                c"".as_ptr(),
            )
        })
        .map(|_| ())
    }
}

impl Drop for Task {
    fn drop(&mut self) {
        unsafe { qenc_task_free(self.0) }
    }
}
