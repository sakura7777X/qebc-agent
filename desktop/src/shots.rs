//! 依次画出每个界面并截图到 QENC_SHOTS 指定的文件夹。只在 shots 功能开启时编译。

use std::path::PathBuf;

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use eframe::egui::{Context, ScreenshotCallback, ViewportCommand};

use crate::app::{App, Need, Page, Pending, Screen, Working};
use crate::core::{Error, KeySet};
use crate::jobs::{Failed, Job, Kind, Made, Report};
use crate::keys::PrivateKey;

#[derive(Default)]
pub struct Shots {
    index: usize,
    wait: u32,
    asked: bool,
    saved: Arc<AtomicBool>,
}

const NAMES: [&str; 18] = [
    "01-first",
    "02-home",
    "03-drag-encrypt",
    "04-drag-decrypt",
    "05-working",
    "06-done",
    "07-done-many",
    "08-need-private",
    "09-need-public",
    "10-confirm-folder",
    "11-partial",
    "12-failed",
    "13-keys",
    "14-keys-partial",
    "15-settings",
    "16-generated",
    "17-new-keys",
    "18-toast",
];

fn set() -> KeySet {
    let id = |c: &str| format!("{c}{}{c}", "0".repeat(56));
    KeySet {
        fingerprint: format!("7c1e{}a94f", "0".repeat(56)),
        ids: [id("2b7d"), id("81c0"), id("e5f3")],
    }
}

fn job(name: &str, kind: Kind) -> Job {
    Job {
        kind,
        source: PathBuf::from(name),
        inside: None,
        set: Some(set()),
    }
}

fn setup(app: &mut App, n: usize) {
    let me = std::env::current_exe().unwrap();
    app.page = None;
    app.toast = None;
    app.hovered.clear();
    app.keys.public = (n != 0 && n != 8).then(|| (me.clone(), set()));
    app.keys.private = set()
        .ids
        .into_iter()
        .take(if n == 0 || n == 8 {
            0
        } else if n == 13 {
            1
        } else {
            3
        })
        .map(|id| PrivateKey {
            id,
            path: me.clone(),
        })
        .collect();
    let dir = PathBuf::from(if cfg!(windows) {
        r"D:\工具\QENC"
    } else {
        "/home/me/工具/QENC"
    });
    app.root.path = dir.clone();
    app.root.fallback = false;
    let pending = |name: &str, kind| Pending {
        jobs: vec![job(name, kind)],
        skipped: 0,
        confirm: false,
    };
    let made = |name: &str| Made {
        path: dir.join(name),
        bytes: 734_003_200,
    };
    let bad = |name: &str, error| Failed {
        name: name.into(),
        error,
    };
    app.screen = match n {
        2 => {
            app.hovered = vec!["合同扫描件.pdf".into()];
            app.hover_kind = "松开就加密";
            Screen::Home
        }
        3 => {
            app.hovered = vec!["备份 2026-12.zip.qage".into()];
            app.hover_kind = "松开就解密";
            Screen::Home
        }
        4 => Screen::Working(Working {
            index: 3,
            total: 5,
            name: "旅行视频 第三天.mp4".into(),
            kind: Kind::Encrypt,
            generating: false,
            canceling: false,
        }),
        5 => Screen::Done(Report {
            kind: Some(Kind::Encrypt),
            made: vec![made("合同扫描件.pdf.qage")],
            ..Default::default()
        }),
        6 => Screen::Done(Report {
            kind: Some(Kind::Decrypt),
            made: vec![made("a"), made("b"), made("c")],
            ..Default::default()
        }),
        7 => Screen::Need(
            pending("备份 2026-12.zip.qage", Kind::Decrypt),
            Need::Private {
                set: set(),
                have: [true, false, false],
            },
        ),
        8 => Screen::Need(pending("合同扫描件.pdf", Kind::Encrypt), Need::Public),
        9 => Screen::Confirm(Pending {
            jobs: vec![job("a", Kind::Encrypt); 26],
            skipped: 3,
            confirm: false,
        }),
        10 => Screen::Done(Report {
            kind: Some(Kind::Decrypt),
            made: vec![made("a"), made("b")],
            failed: vec![
                bad(
                    "照片合集 2025 年夏天在海边拍的那些.zip.qage",
                    Error::Decrypt,
                ),
                bad("账本.xlsx.qage", Error::Busy),
            ],
            ..Default::default()
        }),
        11 => Screen::Done(Report {
            kind: Some(Kind::Decrypt),
            failed: vec![bad("备份 2026-12.zip.qage", Error::Decrypt)],
            ..Default::default()
        }),
        15 => Screen::Generated(dir.join("QENC-keys-1")),
        16 => Screen::ConfirmNewKeys,
        _ => Screen::Home,
    };
    app.page = match n {
        12 | 13 => Some(Page::Keys),
        14 => Some(Page::Settings),
        _ => None,
    };
    if n == 17 {
        app.say("记住了 2 把私钥");
    }
}

pub fn step(app: &mut App, ctx: &Context) {
    let Some(dir) = std::env::var_os("QENC_SHOTS").map(PathBuf::from) else {
        return;
    };
    ctx.request_repaint();
    let (index, wait, asked) = {
        let s = app.shots();
        (s.index, s.wait, s.asked)
    };
    if index >= NAMES.len() {
        ctx.send_viewport_cmd(ViewportCommand::Close);
        return;
    }
    if app.shots().saved.load(Ordering::SeqCst) {
        *app.shots() = Shots {
            index: index + 1,
            ..Default::default()
        };
        return;
    }
    setup_if(app, index, wait);
    app.shots().wait += 1;
    if wait > 25 && !asked {
        app.shots().asked = true;
        let saved = app.shots().saved.clone();
        let path = dir.join(format!("{}.png", NAMES[index]));
        ctx.send_viewport_cmd(ViewportCommand::Screenshot(ScreenshotCallback::new(
            move |image| {
                let rgba: Vec<u8> = image.pixels().iter().flat_map(|c| c.to_array()).collect();
                image::RgbaImage::from_raw(image.width() as u32, image.height() as u32, rgba)
                    .unwrap()
                    .save(path)
                    .unwrap();
                saved.store(true, Ordering::SeqCst);
            },
        )));
    }
}

fn setup_if(app: &mut App, index: usize, wait: u32) {
    if wait == 0 {
        setup(app, index);
    }
}
