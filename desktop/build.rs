//! 链接 Go 编写的加密核心，并给 Windows 程序嵌入图标、版本和清单。

use std::path::PathBuf;

fn main() {
    let windows = std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows");
    let root = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("..");
    let dir = root
        .join("build")
        .join(if windows { "windows" } else { "linux" });
    let lib = dir.join("libqenc.a");
    println!("cargo:rerun-if-changed={}", lib.display());
    println!("cargo:rerun-if-changed=assets/icon.ico");
    println!("cargo:rerun-if-changed=qenc.manifest");
    assert!(lib.exists(), "缺少加密核心，请先运行 scripts/build-core.sh");
    println!("cargo:rustc-link-search=native={}", dir.display());
    println!("cargo:rustc-link-lib=static=qenc");

    if windows {
        let mut res = winresource::WindowsResource::new();
        res.set_icon("assets/icon.ico")
            .set_manifest_file("qenc.manifest")
            .set("ProductName", "QENC")
            .set("FileDescription", "QENC 文件加密与解密")
            .set("OriginalFilename", "QENC.exe")
            .set("LegalCopyright", "MIT License");
        res.compile().expect("无法嵌入图标和版本信息");
    }
}
