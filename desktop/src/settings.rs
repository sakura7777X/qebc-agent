//! 设置的保存与读取。只记位置和偏好，从不保存私钥内容。

use std::fs;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::platform;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Output {
    /// 程序所在的文件夹。
    #[default]
    App,
    /// 源文件所在的文件夹。
    Source,
    Folder(PathBuf),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub output: Output,
    pub open_when_done: bool,
    pub remember_keys: bool,
    /// 私钥文件的位置。
    pub private_keys: Vec<PathBuf>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            output: Output::App,
            open_when_done: false,
            remember_keys: true,
            private_keys: Vec::new(),
        }
    }
}

fn file(dir: &Path) -> PathBuf {
    dir.join("settings.json")
}

pub fn load(dir: &Path) -> Settings {
    fs::read(file(dir))
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default()
}

pub fn save(dir: &Path, settings: &Settings) -> bool {
    let write = || -> std::io::Result<()> {
        fs::create_dir_all(dir)?;
        let tmp = dir.join("settings.json.tmp");
        fs::write(&tmp, serde_json::to_vec_pretty(settings)?)?;
        fs::rename(tmp, file(dir))
    };
    write().is_ok()
}

/// 「程序旁边」实际指向哪里；不能写时改用「文档\QENC」。
pub struct Root {
    pub path: PathBuf,
    pub fallback: bool,
}

pub fn app_root(program: PathBuf, fallback: PathBuf) -> Root {
    if platform::can_store(&program) {
        return Root {
            path: program,
            fallback: false,
        };
    }
    Root {
        path: fallback,
        fallback: true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_and_survives_damage() {
        let d = tempfile::tempdir().unwrap();
        assert_eq!(load(d.path()), Settings::default());
        let s = Settings {
            output: Output::Folder("/x/资料".into()),
            open_when_done: true,
            remember_keys: false,
            private_keys: vec!["/k/1.qkey".into()],
        };
        assert!(save(d.path(), &s));
        assert_eq!(load(d.path()), s);
        fs::write(file(d.path()), b"{ broken").unwrap();
        assert_eq!(load(d.path()), Settings::default());
    }

    #[test]
    fn falls_back_when_program_folder_is_missing() {
        let r = app_root("/definitely/not/here".into(), "/home/u/QENC".into());
        assert!(r.fallback && r.path == Path::new("/home/u/QENC"));
    }
}
