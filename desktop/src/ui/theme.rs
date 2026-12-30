//! 颜色、字体。白底黑字，唯一的彩色是出错时的红。

use std::fs::File;
use std::path::PathBuf;
use std::sync::Arc;

use eframe::egui::{
    self, Color32, FontData, FontDefinitions, FontFamily, FontId, Stroke, ThemePreference,
};

pub const BG: Color32 = Color32::WHITE;
pub const SURFACE: Color32 = Color32::from_rgb(0xFA, 0xFA, 0xFA);
pub const SURFACE_2: Color32 = Color32::from_rgb(0xF4, 0xF4, 0xF5);
pub const LINE: Color32 = Color32::from_rgb(0xEA, 0xEA, 0xEC);
pub const LINE_2: Color32 = Color32::from_rgb(0xD6, 0xD6, 0xDA);
pub const INK: Color32 = Color32::from_rgb(0x11, 0x11, 0x11);
pub const INK_2: Color32 = Color32::from_rgb(0x5C, 0x5C, 0x62);
pub const INK_3: Color32 = Color32::from_rgb(0x85, 0x85, 0x8C);
pub const FAINT: Color32 = Color32::from_rgb(0xC9, 0xC9, 0xCE);
pub const RED: Color32 = Color32::from_rgb(0xD1, 0x34, 0x2C);
pub const RED_BG: Color32 = Color32::from_rgb(0xFD, 0xEE, 0xED);

/// 悬停和切换动画的时长（秒）。
pub const ANIM: f32 = 0.14;

pub fn font(size: f32) -> FontId {
    FontId::new(size, FontFamily::Proportional)
}

pub fn bold(size: f32) -> FontId {
    FontId::new(size, FontFamily::Name("bold".into()))
}

pub fn mono(size: f32) -> FontId {
    FontId::new(size, FontFamily::Monospace)
}

struct Face {
    regular: Vec<(PathBuf, u32)>,
    bold: Vec<(PathBuf, u32)>,
    mono: Vec<(PathBuf, u32)>,
}

fn faces() -> Face {
    if cfg!(windows) {
        let dir = std::env::var_os("WINDIR")
            .map_or_else(|| PathBuf::from(r"C:\Windows"), PathBuf::from)
            .join("Fonts");
        let list = |names: &[&str]| names.iter().map(|n| (dir.join(n), 0)).collect();
        Face {
            regular: list(&["msyh.ttc", "Deng.ttf", "simhei.ttf", "simsun.ttc"]),
            bold: list(&["msyhbd.ttc", "Dengb.ttf"]),
            mono: list(&["consola.ttf"]),
        }
    } else {
        let noto = "/usr/share/fonts/opentype/noto";
        Face {
            regular: vec![(format!("{noto}/NotoSansCJK-Regular.ttc").into(), 2)],
            bold: vec![(format!("{noto}/NotoSansCJK-Bold.ttc").into(), 2)],
            mono: vec![],
        }
    }
}

/// 中文字体有几十 MB。用内存映射，只有真正用到的部分才占内存。
fn load(list: Vec<(PathBuf, u32)>) -> Option<FontData> {
    list.into_iter().find_map(|(path, index)| {
        let file = File::open(path).ok()?;
        // SAFETY: 只读映射系统字体，运行期间不会有人改写它。
        let map = unsafe { memmap2::Mmap::map(&file) }.ok()?;
        Some(FontData::from_blob(Arc::new(map), index))
    })
}

pub fn install(ctx: &egui::Context) {
    let face = faces();
    let mut fonts = FontDefinitions::default();
    let builtin = fonts.families[&FontFamily::Proportional].clone();
    let mut chain = Vec::new();
    if let Some(f) = load(face.regular) {
        fonts.font_data.insert("cjk".into(), Arc::new(f));
        chain.push("cjk".to_owned());
    }
    chain.extend(builtin);
    let mut heavy = chain.clone();
    if let Some(f) = load(face.bold) {
        fonts.font_data.insert("cjk-bold".into(), Arc::new(f));
        heavy.insert(0, "cjk-bold".into());
    }
    let mono = fonts.families.get_mut(&FontFamily::Monospace).unwrap();
    mono.extend(chain.iter().take(1).cloned());
    if let Some(f) = load(face.mono) {
        mono.insert(0, "mono".into());
        fonts.font_data.insert("mono".into(), Arc::new(f));
    }
    fonts.families.insert(FontFamily::Proportional, chain);
    fonts
        .families
        .insert(FontFamily::Name("bold".into()), heavy);
    ctx.set_fonts(fonts);

    ctx.set_theme(ThemePreference::Light);
    ctx.all_styles_mut(|style| {
        let mut v = egui::Visuals::light();
        v.panel_fill = BG;
        v.window_fill = BG;
        v.selection.bg_fill = INK;
        v.selection.stroke = Stroke::new(1.0, BG);
        style.visuals = v;
        style.interaction.selectable_labels = false;
    });
}
