//! 记住当前公钥和私钥文件的位置，并为密文找到配套的私钥。

use std::fs;
use std::path::{Path, PathBuf};

use crate::core::{self, KeySet};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PrivateKey {
    pub id: String,
    pub path: PathBuf,
}

#[derive(Default)]
pub struct Keys {
    /// 加密用的公钥。公钥不是秘密，留一份副本，原文件挪走也不影响。
    pub public: Option<(PathBuf, KeySet)>,
    pub private: Vec<PrivateKey>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeyKind {
    Public,
    Private,
}

/// 按开头的内容认密钥文件，不依赖扩展名。
pub fn key_kind(path: &Path) -> Option<KeyKind> {
    use std::io::Read;
    let meta = fs::metadata(path).ok()?;
    if !meta.is_file() || meta.len() > 16384 {
        return None;
    }
    let mut head = [0u8; 21];
    let n = fs::File::open(path).ok()?.read(&mut head).ok()?;
    let head = &head[..n];
    if head.starts_with(b"QENCPUB1") {
        Some(KeyKind::Public)
    } else if head.starts_with(b"AGE-SECRET-KEY-PQ-1") {
        Some(KeyKind::Private)
    } else {
        // 扩展名对但内容不对，也当密钥处理，好给出明确的提示。
        match path.extension()?.to_str()?.to_ascii_lowercase().as_str() {
            "qpub" => Some(KeyKind::Public),
            "qkey" => Some(KeyKind::Private),
            _ => None,
        }
    }
}

impl Keys {
    pub fn load(config: &Path, private: &[PathBuf]) -> Self {
        let mut keys = Self::default();
        let copy = config.join("public.qpub");
        if let Ok(set) = core::public_info(&copy) {
            keys.public = Some((copy, set));
        }
        for path in private {
            let _ = keys.add_private(path);
        }
        keys
    }

    pub fn set_public(&mut self, config: &Path, path: &Path) -> core::Result<()> {
        let set = core::public_info(path)?;
        let copy = config.join("public.qpub");
        let saved = fs::create_dir_all(config).is_ok()
            && (path == copy || {
                let tmp = config.join("public.qpub.tmp");
                fs::copy(path, &tmp).is_ok() && fs::rename(&tmp, &copy).is_ok()
            })
            && core::public_info(&copy).as_ref() == Ok(&set);
        // 存不了副本就直接用原文件，这次照样能加密。
        self.public = Some((if saved { copy } else { path.to_path_buf() }, set));
        Ok(())
    }

    pub fn forget_public(&mut self, config: &Path) {
        self.public = None;
        let _ = fs::remove_file(config.join("public.qpub"));
    }

    /// 返回这把私钥的编号。
    pub fn add_private(&mut self, path: &Path) -> core::Result<String> {
        let id = core::private_id(path)?;
        match self.private.iter_mut().find(|k| k.id == id) {
            Some(k) => k.path = path.to_path_buf(),
            None => self.private.push(PrivateKey {
                id: id.clone(),
                path: path.to_path_buf(),
            }),
        }
        Ok(id)
    }

    /// 为一组密钥找到能用的私钥。除了记住的，还会看看 `near` 和其中的密钥文件夹。
    pub fn find(&mut self, ids: &[String; 3], near: &[PathBuf]) -> Vec<PathBuf> {
        let mut found = Vec::new();
        for id in ids {
            let known = self
                .private
                .iter()
                .find(|k| k.id == *id && k.path.is_file())
                .map(|k| k.path.clone());
            let path = known.or_else(|| {
                let name = format!("{id}.qkey");
                key_dirs(near)
                    .into_iter()
                    .map(|d| d.join(&name))
                    .find(|p| core::private_id(p).as_ref() == Ok(id))
            });
            if let Some(path) = path {
                let _ = self.add_private(&path);
                found.push(path);
            }
        }
        found
    }

    /// 第一次使用时，如果程序旁边正好只有一组密钥，直接用它。
    pub fn discover(&mut self, config: &Path, near: &[PathBuf]) {
        if self.public.is_some() {
            return;
        }
        let mut sets: Vec<(PathBuf, KeySet)> = Vec::new();
        for dir in key_dirs(near) {
            let path = dir.join("public.qpub");
            if let Ok(set) = core::public_info(&path)
                && !sets.iter().any(|(_, s)| *s == set)
            {
                sets.push((path, set));
            }
        }
        if let [(path, set)] = sets.as_slice() {
            let ids = set.ids.clone();
            let _ = self.set_public(config, path);
            self.find(&ids, near);
        }
    }

    pub fn have(&self, id: &str) -> bool {
        self.private.iter().any(|k| k.id == id && k.path.is_file())
    }
}

/// 给定的文件夹，加上里面由本程序生成的 QENC-keys-* 文件夹。
fn key_dirs(near: &[PathBuf]) -> Vec<PathBuf> {
    let mut dirs: Vec<PathBuf> = Vec::new();
    for dir in near {
        if dirs.contains(dir) {
            continue;
        }
        dirs.push(dir.clone());
        let Ok(entries) = fs::read_dir(dir) else {
            continue;
        };
        let mut inner: Vec<PathBuf> = entries
            .flatten()
            .filter(|e| e.file_name().to_string_lossy().starts_with("QENC-keys-"))
            .map(|e| e.path())
            .filter(|p| p.is_dir())
            .collect();
        inner.sort();
        dirs.extend(inner);
    }
    dirs
}

/// 指纹太长，界面上只显示头尾。
pub fn short(fingerprint: &str) -> String {
    if fingerprint.len() < 12 {
        return fingerprint.to_owned();
    }
    format!(
        "{}…{}",
        &fingerprint[..4],
        &fingerprint[fingerprint.len() - 4..]
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::Task;

    pub fn fixture(name: &str) -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../internal/threshold/testdata")
            .join(name)
    }

    #[test]
    fn recognises_keys_by_content() {
        assert_eq!(key_kind(&fixture("A.txt")), Some(KeyKind::Private));
        assert_eq!(key_kind(&fixture("public.qpub")), Some(KeyKind::Public));
        assert_eq!(key_kind(&fixture("reference.qage")), None);
        assert_eq!(key_kind(&fixture("fingerprint.txt")), None);
    }

    #[test]
    fn copies_public_key_and_finds_generated_keys_nearby() {
        let config = tempfile::tempdir().unwrap();
        let near = tempfile::tempdir().unwrap();
        let near = vec![near.path().canonicalize().unwrap()];
        let made = Task::new().generate(&near[0]).unwrap();

        let mut keys = Keys::load(config.path(), &[]);
        assert!(keys.public.is_none());
        keys.discover(config.path(), &near);
        let set = keys.public.clone().unwrap().1;
        assert!(set.ids.iter().all(|id| keys.have(id)));

        // 重新启动后公钥来自副本；私钥被挪走就算没有。
        let remembered: Vec<PathBuf> = keys.private.iter().map(|k| k.path.clone()).collect();
        fs::remove_file(made.join(format!("{}.qkey", set.ids[0]))).unwrap();
        fs::remove_file(made.join("public.qpub")).unwrap();
        let mut again = Keys::load(config.path(), &remembered);
        assert_eq!(again.public.clone().unwrap().1, set);
        assert!(!again.have(&set.ids[0]) && again.have(&set.ids[1]));
        assert_eq!(again.find(&set.ids, &[]).len(), 2);
    }

    #[test]
    fn two_sets_nearby_are_never_guessed() {
        let config = tempfile::tempdir().unwrap();
        let near = tempfile::tempdir().unwrap();
        let near = vec![near.path().canonicalize().unwrap()];
        Task::new().generate(&near[0]).unwrap();
        Task::new().generate(&near[0]).unwrap();
        let mut keys = Keys::default();
        keys.discover(config.path(), &near);
        assert!(keys.public.is_none());
    }

    #[test]
    fn rejects_damaged_keys() {
        let d = tempfile::tempdir().unwrap();
        let bad = d.path().join("x.qkey");
        fs::write(&bad, b"nope").unwrap();
        assert_eq!(key_kind(&bad), Some(KeyKind::Private));
        assert_eq!(
            Keys::default().add_private(&bad),
            Err(core::Error::InvalidKey)
        );
    }
}
