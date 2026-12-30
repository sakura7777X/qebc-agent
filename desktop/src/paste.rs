//! 剪贴板 → 文件路径。支持在资源管理器里复制的文件，也支持复制的路径文字。

use std::path::PathBuf;

pub fn read_clipboard() -> Vec<PathBuf> {
    let Ok(mut board) = arboard::Clipboard::new() else {
        return Vec::new();
    };
    if let Ok(files) = board.get().file_list()
        && !files.is_empty()
    {
        return files;
    }
    board.get_text().map(|t| parse(&t)).unwrap_or_default()
}

/// 一行一个路径，只保留真实存在的。
pub fn parse(text: &str) -> Vec<PathBuf> {
    text.lines()
        .filter_map(clean)
        .map(PathBuf::from)
        .filter(|p| p.is_absolute() && p.exists())
        .collect()
}

/// 去掉空白和引号，还原 file:// 地址。「复制为路径」得到的文字带双引号。
fn clean(line: &str) -> Option<String> {
    let mut s = line
        .trim()
        .trim_matches(['\u{feff}', '\u{202a}', '\u{202c}']);
    for (open, close) in [('"', '"'), ('\'', '\''), ('“', '”')] {
        if let Some(inner) = s.strip_prefix(open).and_then(|s| s.strip_suffix(close)) {
            s = inner.trim();
            break;
        }
    }
    if let Some(rest) = s.strip_prefix("file://") {
        let path = percent_decode(rest)?;
        // Windows 的地址是 file:///C:/…
        let path = match path.strip_prefix('/') {
            Some(p) if p.as_bytes().get(1) == Some(&b':') => p.replace('/', "\\"),
            _ => path,
        };
        return Some(path);
    }
    (!s.is_empty()).then(|| s.to_owned())
}

fn percent_decode(s: &str) -> Option<String> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%'
            && let Some(v) = s
                .get(i + 1..i + 3)
                .and_then(|h| u8::from_str_radix(h, 16).ok())
        {
            out.push(v);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_copied_paths() {
        for (raw, want) in [
            (r#" "C:\a b\c.txt" "#, r"C:\a b\c.txt"),
            ("\u{202a}C:\\x.bin\u{202c}", r"C:\x.bin"),
            ("file:///C:/%E6%96%87/a%20b.txt", r"C:\文\a b.txt"),
            ("file:///home/u/100%25", "/home/u/100%"),
            ("'/tmp/x'", "/tmp/x"),
        ] {
            assert_eq!(clean(raw).as_deref(), Some(want));
        }
        assert_eq!(clean("  "), None);
    }

    #[test]
    fn keeps_only_existing_absolute_paths() {
        let d = tempfile::tempdir().unwrap();
        let f = d.path().join("资料 1.txt");
        std::fs::write(&f, b"x").unwrap();
        let text = format!(
            "\"{}\"\r\n{}\r\nhello\n",
            f.display(),
            d.path().join("no").display()
        );
        assert_eq!(parse(&text), vec![f]);
    }
}
