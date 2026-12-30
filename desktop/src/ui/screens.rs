//! 所有界面。坐标以 460 × 348 的窗口为准。

use std::path::{Path, PathBuf};

use eframe::egui::{
    Align2, Color32, CornerRadius, CursorIcon, Id, LayerId, Order, Rect, Sense, Stroke, Ui, pos2,
    vec2,
};

use super::draw::{self, Icon};
use super::widgets::{self as w, text};
use super::{Layout, theme};
use crate::app::{Action, App, Need, Page, Pending, Screen, Working};
use crate::jobs::{Kind, Report};
use crate::keys::{self, key_kind};
use crate::settings::Output;

type Actions = Vec<Action>;

pub fn hover_text(paths: &[PathBuf]) -> &'static str {
    if paths.is_empty() {
        return "";
    }
    let cipher = |p: &Path| {
        p.extension()
            .is_some_and(|e| e.eq_ignore_ascii_case("qage"))
    };
    if paths.iter().any(|p| p.is_dir()) {
        "松开，放入文件夹"
    } else if paths.iter().all(|p| key_kind(p).is_some()) {
        "松开，记住密钥"
    } else if paths.iter().all(|p| cipher(p)) {
        "松开就解密"
    } else if paths.iter().any(|p| cipher(p)) {
        "松开就处理"
    } else {
        "松开就加密"
    }
}

pub fn size(bytes: u64) -> String {
    let mut v = bytes as f64;
    for unit in ["B", "KB", "MB", "GB"] {
        if v < 1024.0 {
            return if unit == "B" || v >= 100.0 {
                format!("{v:.0} {unit}")
            } else {
                format!("{v:.1} {unit}")
            };
        }
        v /= 1024.0;
    }
    format!("{v:.1} TB")
}

pub fn show(ui: &mut Ui, l: &Layout, app: &mut App, out: &mut Actions) {
    ui.painter().rect_filled(l.window, 0.0, theme::BG);
    title_bar(ui, l, app, out);
    let hovering = !app.hovered.is_empty() && !app.busy();
    if hovering {
        drop_hover(ui, l, app);
    } else {
        match app.page {
            Some(Page::Keys) => keys_page(ui, l, app, out),
            Some(Page::Settings) => settings_page(ui, l, app, out),
            None => match &app.screen {
                Screen::Home => home(ui, l, app, out),
                Screen::Need(p, need) => need_keys(ui, l, p, need, out),
                Screen::Confirm(p) => confirm(ui, l, p, out),
                Screen::ConfirmNewKeys => confirm_new(ui, l, out),
                Screen::Working(k) => working(ui, l, app, k, out),
                Screen::Done(r) => done(ui, l, r, out),
                Screen::Generated(dir) => generated(ui, l, dir, out),
                Screen::Failed(title, why) => failed(ui, l, title, why, out),
            },
        }
    }
    if app.page.is_none() {
        footer(ui, l, app, out);
    }
    toast(ui, l, app);
    // 系统不画圆角和边框时（Windows 10），自己描一圈细边。
    ui.painter().rect_stroke(
        l.window,
        CornerRadius::ZERO,
        Stroke::new(1.0, theme::LINE_2),
        eframe::egui::StrokeKind::Inside,
    );
}

fn title_bar(ui: &Ui, l: &Layout, app: &App, out: &mut Actions) {
    let bar = ui.interact(l.bar, Id::unique("bar"), Sense::click_and_drag());
    if bar.drag_started() {
        out.push(Action::Drag);
    }
    let y = l.bar.center().y;
    if app.page.is_some() {
        let rect = Rect::from_min_size(pos2(l.bar.left() + 14.0, y - 14.0), vec2(64.0, 28.0));
        let (r, t) = w::click(ui, rect, Id::unique("back"), "返回");
        if t > 0.0 {
            ui.painter().rect_filled(
                rect,
                CornerRadius::same(7),
                theme::BG.lerp_to_gamma(theme::SURFACE_2, t),
            );
        }
        let color = theme::INK_2.lerp_to_gamma(theme::INK, t);
        draw::icon(
            ui.painter(),
            Icon::Back,
            pos2(rect.left() + 14.0, y),
            11.0,
            1.4,
            color,
        );
        text(
            ui,
            pos2(rect.left() + 25.0, y),
            Align2::LEFT_CENTER,
            "返回",
            theme::font(13.0),
            color,
        );
        if r.clicked() {
            out.push(Action::Back);
        }
        let title = match app.page {
            Some(Page::Keys) => "密钥",
            _ => "设置",
        };
        text(
            ui,
            l.bar.center(),
            Align2::CENTER_CENTER,
            title,
            theme::bold(13.5),
            theme::INK,
        );
    } else {
        draw::mark(
            ui.painter(),
            pos2(l.bar.left() + 30.0, y),
            17.0,
            theme::INK,
            theme::FAINT,
        );
        text(
            ui,
            pos2(l.bar.left() + 45.0, y),
            Align2::LEFT_CENTER,
            "QENC",
            theme::bold(13.5),
            theme::INK,
        );
    }
    let mut x = l.bar.right() - 26.0;
    if w::icon_button(ui, pos2(x, y), Icon::Close, "关闭") {
        out.push(Action::Close);
    }
    x -= 34.0;
    if w::icon_button(ui, pos2(x, y), Icon::Minimize, "最小化") {
        out.push(Action::Minimize);
    }
    if app.page.is_none() && !app.busy() {
        x -= 34.0;
        if w::icon_button(ui, pos2(x, y), Icon::Gear, "设置") {
            out.push(Action::Page(Page::Settings));
        }
        x -= 34.0;
        if w::icon_button(ui, pos2(x, y), Icon::Key, "密钥") {
            out.push(Action::Page(Page::Keys));
        }
    }
}

fn footer(ui: &Ui, l: &Layout, app: &App, out: &mut Actions) {
    let (left, right) = (l.body.left() + 2.0, l.body.right() - 2.0);
    let place = match &app.settings.output {
        Output::App if app.root.fallback => "存到「文档\\QENC」".to_owned(),
        Output::App => "存到程序旁边".to_owned(),
        Output::Source => "存到源文件旁边".to_owned(),
        Output::Folder(d) => {
            let name = d
                .file_name()
                .map_or(d.to_string_lossy(), |n| n.to_string_lossy());
            format!("存到「{}」", w::fit(ui, &name, theme::font(12.0), 130.0))
        }
    };
    let status = match &app.keys.public {
        Some((_, set)) => {
            let n = set.ids.iter().filter(|id| app.keys.have(id)).count();
            for i in 0..3 {
                let c = pos2(left + 3.0 + 9.0 * i as f32, l.foot);
                let color = if i < n { theme::INK } else { theme::LINE_2 };
                ui.painter().circle_filled(c, 2.6, color);
            }
            Some(match n {
                0 => "只能加密，还没有私钥",
                1 => "有公钥和 1 把私钥",
                2 => "有公钥和 2 把私钥",
                _ => "公钥和 3 把私钥都在",
            })
        }
        None if app.keys.private.is_empty() => None,
        None => Some("只有私钥，还没有公钥"),
    };
    let x = if app.keys.public.is_some() {
        left + 32.0
    } else {
        left
    };
    let status = status.unwrap_or("还没有密钥");
    if app.busy() {
        text(
            ui,
            pos2(x, l.foot),
            Align2::LEFT_CENTER,
            status,
            theme::font(12.0),
            theme::INK_3,
        );
        text(
            ui,
            pos2(right, l.foot),
            Align2::RIGHT_CENTER,
            &place,
            theme::font(12.0),
            theme::INK_3,
        );
        return;
    }
    if w::link(
        ui,
        pos2(x, l.foot),
        Align2::LEFT_CENTER,
        status,
        12.0,
        theme::INK_3,
    ) {
        out.push(Action::Page(Page::Keys));
    }
    if w::link(
        ui,
        pos2(right, l.foot),
        Align2::RIGHT_CENTER,
        &place,
        12.0,
        theme::INK_3,
    ) {
        out.push(Action::Page(Page::Settings));
    }
}

/// 居中的几行字。返回下一行的位置。
fn lines(ui: &Ui, cx: f32, mut y: f32, rows: &[(&str, f32, bool, Color32)]) -> f32 {
    for (s, size, bold, color) in rows {
        let font = if *bold {
            theme::bold(*size)
        } else {
            theme::font(*size)
        };
        let h = size * 1.55;
        let s = w::fit(ui, s, font.clone(), 400.0);
        text(
            ui,
            pos2(cx, y + h / 2.0),
            Align2::CENTER_CENTER,
            &s,
            font,
            *color,
        );
        y += h + 3.0;
    }
    y
}

fn drag_amount(ui: &Ui, on: bool) -> f32 {
    ui.ctx()
        .animate_bool_with_time(Id::unique("drag"), on, theme::ANIM)
}

fn drop_zone(ui: &Ui, l: &Layout, hover: f32, drag: f32) {
    w::card(
        ui,
        l.body,
        theme::SURFACE.lerp_to_gamma(theme::SURFACE_2, drag.max(hover * 0.6)),
        Stroke::new(
            1.0 + 0.5 * drag,
            theme::LINE
                .lerp_to_gamma(theme::LINE_2, hover)
                .lerp_to_gamma(theme::INK, drag),
        ),
    );
}

fn home(ui: &Ui, l: &Layout, app: &App, out: &mut Actions) {
    let cx = l.body.center().x;
    let first_time = app.keys.public.is_none() && app.keys.private.is_empty();
    if first_time {
        drop_zone(ui, l, 0.0, drag_amount(ui, false));
        draw::mark(
            ui.painter(),
            pos2(cx, l.body.top() + 54.0),
            44.0,
            theme::INK,
            theme::FAINT,
        );
        lines(
            ui,
            cx,
            l.body.top() + 88.0,
            &[
                ("先准备一组密钥", 17.0, true, theme::INK),
                (
                    "加密用公钥；解密要三把私钥里的任意两把",
                    13.0,
                    false,
                    theme::INK_2,
                ),
            ],
        );
        match w::buttons(ui, cx, l.body.top() + 158.0, &["生成新密钥", "我已经有了"]) {
            Some(0) => out.push(Action::NewKeys),
            Some(_) => out.push(Action::Choose),
            None => {}
        }
        text(
            ui,
            pos2(cx, l.body.top() + 220.0),
            Align2::CENTER_CENTER,
            "已有的密钥文件，直接拖进来也行",
            theme::font(12.0),
            theme::INK_3,
        );
        return;
    }
    let id = Id::unique("drop");
    let r = ui
        .interact(l.body, id, Sense::click())
        .on_hover_cursor(CursorIcon::PointingHand);
    r.widget_info(|| {
        eframe::egui::WidgetInfo::labeled(eframe::egui::Role::Button, true, "选择文件")
    });
    let t = ui
        .ctx()
        .animate_bool_with_time(id, r.hovered(), theme::ANIM);
    drop_zone(ui, l, t, drag_amount(ui, false));
    draw::mark(
        ui.painter(),
        pos2(cx, l.body.top() + 74.0),
        48.0,
        theme::INK,
        theme::FAINT,
    );
    let y = lines(
        ui,
        cx,
        l.body.top() + 114.0,
        &[
            ("把文件拖进来", 18.0, true, theme::INK),
            (
                "普通文件会加密，.qage 文件会解密",
                13.0,
                false,
                theme::INK_2,
            ),
        ],
    );
    // 「点这里选文件 · 粘贴路径 Ctrl+V」，后半段可以单独点。
    let (a, b) = ("点击选择，或", "粘贴路径");
    let hint = "Ctrl+V";
    let f = || theme::font(12.5);
    let (wa, wb, wh) = (
        w::width(ui, a, f()),
        w::width(ui, b, f()),
        w::width(ui, hint, theme::font(11.0)) + 14.0,
    );
    let left = cx - (wa + 6.0 + wb + 8.0 + wh) / 2.0;
    let cy = y + 24.0;
    text(
        ui,
        pos2(left, cy),
        Align2::LEFT_CENTER,
        a,
        f(),
        theme::INK_3,
    );
    let paste = w::link(
        ui,
        pos2(left + wa + 6.0, cy),
        Align2::LEFT_CENTER,
        b,
        12.5,
        theme::INK_2,
    );
    let line = pos2(left + wa + 6.0, cy + 9.5);
    ui.painter().line_segment(
        [line, line + vec2(wb, 0.0)],
        Stroke::new(1.0, theme::LINE_2),
    );
    let chip = Rect::from_min_size(pos2(left + wa + 6.0 + wb + 8.0, cy - 9.5), vec2(wh, 19.0));
    ui.painter().rect(
        chip,
        CornerRadius::same(5),
        theme::BG,
        Stroke::new(1.0, theme::LINE),
        eframe::egui::StrokeKind::Inside,
    );
    text(
        ui,
        chip.center(),
        Align2::CENTER_CENTER,
        hint,
        theme::font(11.0),
        theme::INK_3,
    );
    if paste {
        out.push(Action::Paste);
    } else if r.clicked() {
        out.push(Action::Choose);
    }
}

fn drop_hover(ui: &Ui, l: &Layout, app: &App) {
    let t = drag_amount(ui, true);
    drop_zone(ui, l, 0.0, t);
    let cx = l.body.center().x;
    draw::mark(
        ui.painter(),
        pos2(cx, l.body.top() + 86.0),
        48.0 + 6.0 * t,
        theme::INK,
        theme::FAINT.lerp_to_gamma(theme::INK, t),
    );
    let what = match app.hovered.as_slice() {
        [one] => one
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default(),
        many => format!("{} 个", many.len()),
    };
    lines(
        ui,
        cx,
        l.body.top() + 130.0,
        &[
            (app.hover_kind, 18.0, true, theme::INK),
            (&what, 13.0, false, theme::INK_2),
        ],
    );
}

fn describe(p: &Pending) -> String {
    match p.jobs.as_slice() {
        [one] => one.name(),
        many => format!("{} 等 {} 个文件", many[0].name(), many.len()),
    }
}

/// 三个密钥小格子。
fn slots(ui: &Ui, cx: f32, y: f32, have: [bool; 3]) {
    for (i, on) in have.into_iter().enumerate() {
        let c = pos2(cx + (i as f32 - 1.0) * 52.0, y);
        let rect = draw::center_rect(c, 42.0, 42.0);
        let (fill, line, ink) = if on {
            (theme::INK, theme::INK, Color32::WHITE)
        } else {
            (theme::BG, theme::LINE_2, theme::FAINT)
        };
        w::card(ui, rect, fill, Stroke::new(1.0, line));
        draw::icon(ui.painter(), Icon::Key, c, 17.0, 1.5, ink);
    }
}

fn need_keys(ui: &Ui, l: &Layout, p: &Pending, need: &Need, out: &mut Actions) {
    drop_zone(ui, l, 0.0, drag_amount(ui, false));
    let cx = l.body.center().x;
    let what = describe(p);
    let labels: &[&str] = match need {
        Need::Public => {
            let c = pos2(cx, l.body.top() + 50.0);
            w::card(
                ui,
                draw::center_rect(c, 42.0, 42.0),
                theme::BG,
                Stroke::new(1.0, theme::LINE_2),
            );
            draw::icon(ui.painter(), Icon::Key, c, 17.0, 1.5, theme::FAINT);
            lines(
                ui,
                cx,
                l.body.top() + 86.0,
                &[
                    ("还差一把公钥", 17.0, true, theme::INK),
                    (
                        "把 public.qpub 拖进来，马上接着加密",
                        13.0,
                        false,
                        theme::INK_2,
                    ),
                    (&what, 12.0, false, theme::INK_3),
                ],
            );
            &["选择公钥", "生成新密钥", "取消"]
        }
        Need::Private { set, have } => {
            slots(ui, cx, l.body.top() + 50.0, *have);
            let n = 2 - have.iter().filter(|h| **h).count().min(2);
            let title = format!("还差 {n} 把私钥");
            let hint = format!(
                "把 {} 这组的 .qkey 拖进来，马上接着解密",
                keys::short(&set.fingerprint)
            );
            lines(
                ui,
                cx,
                l.body.top() + 86.0,
                &[
                    (&title, 17.0, true, theme::INK),
                    (&hint, 13.0, false, theme::INK_2),
                    (&what, 12.0, false, theme::INK_3),
                ],
            );
            &["选择私钥", "取消"]
        }
    };
    match w::buttons(ui, cx, l.body.top() + 182.0, labels).map(|i| labels[i]) {
        Some("取消") => out.push(Action::Back),
        Some("生成新密钥") => out.push(Action::NewKeys),
        Some(_) => out.push(Action::Choose),
        None => {}
    }
}

fn confirm(ui: &Ui, l: &Layout, p: &Pending, out: &mut Actions) {
    drop_zone(ui, l, 0.0, drag_amount(ui, false));
    let cx = l.body.center().x;
    let decrypt = p.jobs.iter().all(|j| j.kind == Kind::Decrypt);
    let verb = if decrypt { "解密" } else { "加密" };
    let title = format!("{verb}这 {} 个文件？", p.jobs.len());
    let note = if p.skipped > 0 {
        format!("另有 {} 个已经是 .qage，会跳过", p.skipped)
    } else {
        "原文件不会改动".to_owned()
    };
    lines(
        ui,
        cx,
        l.body.top() + 70.0,
        &[
            (&title, 18.0, true, theme::INK),
            (&note, 13.0, false, theme::INK_2),
        ],
    );
    let go = format!("开始{verb}");
    match w::buttons(ui, cx, l.body.top() + 152.0, &[&go, "取消"]) {
        Some(0) => out.push(Action::Go),
        Some(_) => out.push(Action::Back),
        None => {}
    }
}

fn confirm_new(ui: &Ui, l: &Layout, out: &mut Actions) {
    drop_zone(ui, l, 0.0, drag_amount(ui, false));
    let cx = l.body.center().x;
    lines(
        ui,
        cx,
        l.body.top() + 58.0,
        &[
            ("换一组新密钥？", 18.0, true, theme::INK),
            ("以后加密都用新的这组", 13.0, false, theme::INK_2),
            (
                "以前的文件仍要用旧私钥解，旧私钥请留好",
                13.0,
                false,
                theme::INK_2,
            ),
        ],
    );
    match w::buttons(ui, cx, l.body.top() + 160.0, &["生成新密钥", "取消"]) {
        Some(0) => out.push(Action::MakeKeys),
        Some(_) => out.push(Action::Back),
        None => {}
    }
}

fn working(ui: &Ui, l: &Layout, app: &App, k: &Working, out: &mut Actions) {
    drop_zone(ui, l, 0.0, drag_amount(ui, false));
    let cx = l.body.center().x;
    let (done, total) = app.progress();
    let part = if total == 0 {
        0.0
    } else {
        done as f32 / total as f32
    };
    let t = (k.index as f32 + part) / k.total.max(1) as f32;
    let t = ui
        .ctx()
        .animate_value_with_time(Id::unique("progress"), t, 0.12);
    let c = pos2(cx, l.body.top() + 62.0);
    draw::ring(ui.painter(), c, 34.0, 5.0, t, theme::LINE, theme::INK);
    if k.generating {
        draw::icon(ui.painter(), Icon::Key, c, 20.0, 1.6, theme::INK);
    } else {
        let percent = format!("{:.0}%", (t * 100.0).floor());
        text(
            ui,
            c,
            Align2::CENTER_CENTER,
            &percent,
            theme::bold(14.0),
            theme::INK,
        );
    }
    let title = if k.canceling {
        "正在取消"
    } else if k.generating {
        "正在生成密钥"
    } else if k.kind == Kind::Encrypt {
        "正在加密"
    } else {
        "正在解密"
    };
    let mut detail = String::new();
    if k.total > 1 {
        detail += &format!("第 {} / {} 个", k.index + 1, k.total);
    }
    if total > 0 {
        if !detail.is_empty() {
            detail += "  ·  ";
        }
        detail += &format!("{} / {}", size(done), size(total));
    }
    lines(
        ui,
        cx,
        l.body.top() + 108.0,
        &[
            (title, 17.0, true, theme::INK),
            (&k.name, 13.0, false, theme::INK_2),
            (&detail, 12.0, false, theme::INK_3),
        ],
    );
    if !k.canceling && w::buttons_plain(ui, cx, l.body.top() + 195.0, "取消") {
        out.push(Action::Cancel);
    }
}

fn done(ui: &Ui, l: &Layout, r: &Report, out: &mut Actions) {
    drop_zone(ui, l, 0.0, drag_amount(ui, false));
    let cx = l.body.center().x;
    let top = l.body.top();
    let verb = match r.kind {
        Some(Kind::Encrypt) => "加密",
        Some(Kind::Decrypt) => "解密",
        None => "处理",
    };
    if r.made.is_empty()
        && let [only] = r.failed.as_slice()
    {
        draw::badge(
            ui.painter(),
            pos2(cx, top + 58.0),
            21.0,
            Icon::Alert,
            theme::RED_BG,
            theme::RED,
        );
        let title = format!("没能{verb}");
        lines(
            ui,
            cx,
            top + 94.0,
            &[
                (&title, 17.0, true, theme::INK),
                (only.error.text(), 13.0, false, theme::INK_2),
                (&only.name, 12.0, false, theme::INK_3),
            ],
        );
        if w::buttons(ui, cx, top + 186.0, &["知道了"]).is_some() {
            out.push(Action::Back);
        }
        return;
    }
    let bytes: u64 = r.made.iter().map(|m| m.bytes).sum();
    let place = r
        .made
        .last()
        .and_then(|m| m.path.parent())
        .map(|d| d.display().to_string());
    let place = place.map(|d| {
        if r.moved_to_fallback {
            format!("原位置不能存放，已改存到 {d}")
        } else {
            format!("在 {d}")
        }
    });
    if !r.failed.is_empty() {
        let title = if r.made.is_empty() {
            format!("{} 个都没能{verb}", r.failed.len())
        } else {
            format!("成功 {} 个，{} 个没成功", r.made.len(), r.failed.len())
        };
        lines(ui, cx, top + 24.0, &[(&title, 17.0, true, theme::INK)]);
        let show = if r.failed.len() > 4 {
            3
        } else {
            r.failed.len()
        };
        for (i, f) in r.failed.iter().take(show).enumerate() {
            let y = top + 74.0 + 25.0 * i as f32;
            let why = f.error.text();
            let room = 372.0 - w::width(ui, why, theme::font(12.0)) - 16.0;
            let name = w::fit(ui, &f.name, theme::font(12.5), room);
            text(
                ui,
                pos2(l.body.left() + 24.0, y),
                Align2::LEFT_CENTER,
                &name,
                theme::font(12.5),
                theme::INK,
            );
            text(
                ui,
                pos2(l.body.right() - 24.0, y),
                Align2::RIGHT_CENTER,
                why,
                theme::font(12.0),
                theme::RED,
            );
        }
        if r.failed.len() > show {
            let more = format!("还有 {} 个没成功", r.failed.len() - show);
            let y = top + 74.0 + 25.0 * show as f32;
            text(
                ui,
                pos2(l.body.left() + 24.0, y),
                Align2::LEFT_CENTER,
                &more,
                theme::font(12.0),
                theme::INK_3,
            );
        }
    } else {
        draw::badge(
            ui.painter(),
            pos2(cx, top + 54.0),
            21.0,
            Icon::Check,
            theme::INK,
            Color32::WHITE,
        );
        let title = if r.canceled {
            format!("已取消，之前完成了 {} 个", r.made.len())
        } else {
            format!("{verb}好了")
        };
        let what = match r.made.as_slice() {
            [one] => one
                .path
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default(),
            many => format!("{} 个文件，共 {}", many.len(), size(bytes)),
        };
        lines(
            ui,
            cx,
            top + 88.0,
            &[
                (&title, 17.0, true, theme::INK),
                (&what, 13.0, false, theme::INK_2),
                (place.as_deref().unwrap_or(""), 12.0, false, theme::INK_3),
            ],
        );
    }
    let labels: &[&str] = if r.made.is_empty() {
        &["知道了"]
    } else {
        &["打开位置", "继续"]
    };
    match w::buttons(ui, cx, top + 186.0, labels) {
        Some(0) if !r.made.is_empty() => out.push(Action::Reveal),
        Some(_) => out.push(Action::Back),
        None => {}
    }
}

fn generated(ui: &Ui, l: &Layout, dir: &Path, out: &mut Actions) {
    drop_zone(ui, l, 0.0, drag_amount(ui, false));
    let cx = l.body.center().x;
    let place = format!("在 {}", dir.parent().unwrap_or(dir).display());
    slots(ui, cx, l.body.top() + 50.0, [true; 3]);
    lines(
        ui,
        cx,
        l.body.top() + 86.0,
        &[
            ("新密钥生成好了", 17.0, true, theme::INK),
            (
                "三把私钥请分开备份，丢了两把就再也解不开",
                13.0,
                false,
                theme::INK_2,
            ),
            (&place, 12.0, false, theme::INK_3),
        ],
    );
    match w::buttons(ui, cx, l.body.top() + 184.0, &["打开密钥文件夹", "开始用"]) {
        Some(0) => out.push(Action::Reveal),
        Some(_) => out.push(Action::Back),
        None => {}
    }
}

fn failed(ui: &Ui, l: &Layout, title: &str, why: &str, out: &mut Actions) {
    drop_zone(ui, l, 0.0, drag_amount(ui, false));
    let cx = l.body.center().x;
    draw::badge(
        ui.painter(),
        pos2(cx, l.body.top() + 64.0),
        21.0,
        Icon::Alert,
        theme::RED_BG,
        theme::RED,
    );
    lines(
        ui,
        cx,
        l.body.top() + 100.0,
        &[
            (title, 17.0, true, theme::INK),
            (why, 13.0, false, theme::INK_2),
        ],
    );
    if w::buttons(ui, cx, l.body.top() + 180.0, &["知道了"]).is_some() {
        out.push(Action::Back);
    }
}

fn keys_page(ui: &Ui, l: &Layout, app: &App, out: &mut Actions) {
    let (left, right, cx) = (l.body.left(), l.body.right(), l.body.center().x);
    let top = l.body.top() + 6.0;
    let Some((_, set)) = &app.keys.public else {
        slots(
            ui,
            cx,
            top + 56.0,
            [0, 1, 2].map(|i| i < app.keys.private.len()),
        );
        let (title, note) = if app.keys.private.is_empty() {
            ("还没有密钥", "生成一组新的，或把已有的密钥文件拖进来")
        } else {
            (
                "还没有公钥",
                "有私钥就能解密；要加密，把 public.qpub 拖进来",
            )
        };
        lines(
            ui,
            cx,
            top + 96.0,
            &[
                (title, 17.0, true, theme::INK),
                (note, 13.0, false, theme::INK_2),
            ],
        );
        match w::buttons(ui, cx, top + 172.0, &["生成新密钥", "添加密钥文件"]) {
            Some(0) => out.push(Action::NewKeys),
            Some(_) => out.push(Action::Choose),
            None => {}
        }
        return;
    };
    // 当前这组
    text(
        ui,
        pos2(left + 2.0, top + 12.0),
        Align2::LEFT_CENTER,
        "当前这组",
        theme::font(12.5),
        theme::INK_3,
    );
    let fp = keys::short(&set.fingerprint);
    text(
        ui,
        pos2(left + 62.0, top + 12.0),
        Align2::LEFT_CENTER,
        &fp,
        theme::mono(13.0),
        theme::INK,
    );
    if w::link(
        ui,
        pos2(right - 2.0, top + 12.0),
        Align2::RIGHT_CENTER,
        "复制完整指纹",
        12.5,
        theme::INK_2,
    ) {
        out.push(Action::CopyFingerprint);
    }
    let gap = 10.0;
    let cw = (l.body.width() - 2.0 * gap) / 3.0;
    for (i, id) in set.ids.iter().enumerate() {
        let on = app.keys.have(id);
        let rect = Rect::from_min_size(
            pos2(left + (cw + gap) * i as f32, top + 32.0),
            vec2(cw, 108.0),
        );
        w::card(
            ui,
            rect,
            if on { theme::SURFACE } else { theme::BG },
            Stroke::new(1.0, theme::LINE),
        );
        let c = pos2(rect.left() + 28.0, rect.top() + 28.0);
        let (fill, ink) = if on {
            (theme::INK, Color32::WHITE)
        } else {
            (theme::SURFACE_2, theme::FAINT)
        };
        ui.painter().rect_filled(
            draw::center_rect(c, 30.0, 30.0),
            CornerRadius::same(9),
            fill,
        );
        draw::icon(ui.painter(), Icon::Key, c, 13.0, 1.4, ink);
        let x = rect.left() + 13.0;
        let name = format!("私钥 {}", i + 1);
        let color = if on { theme::INK } else { theme::INK_3 };
        text(
            ui,
            pos2(x, rect.top() + 62.0),
            Align2::LEFT_CENTER,
            &name,
            theme::bold(13.0),
            color,
        );
        let id = keys::short(id);
        text(
            ui,
            pos2(x, rect.top() + 84.0),
            Align2::LEFT_CENTER,
            &id,
            theme::mono(11.5),
            theme::INK_3,
        );
        let (state, color) = if on {
            ("已记住", theme::INK)
        } else {
            ("未添加", theme::INK_3)
        };
        text(
            ui,
            pos2(rect.right() - 13.0, rect.top() + 28.0),
            Align2::RIGHT_CENTER,
            state,
            theme::font(12.0),
            color,
        );
    }
    let others = app
        .keys
        .private
        .iter()
        .filter(|k| !set.ids.contains(&k.id))
        .count();
    let note = if others > 0 {
        format!("任意两把就能解密。另外还记着 {others} 把别组的私钥。")
    } else {
        "任意两把就能解密。把密钥文件拖到窗口里就能添加。".to_owned()
    };
    text(
        ui,
        pos2(left + 2.0, top + 160.0),
        Align2::LEFT_CENTER,
        &note,
        theme::font(12.5),
        theme::INK_2,
    );
    let mut x = left;
    for (i, label) in ["添加密钥文件", "生成新密钥"].into_iter().enumerate() {
        let bw = w::button_width(ui, label);
        let rect = Rect::from_min_size(pos2(x, top + 188.0), vec2(bw, w::BUTTON));
        if w::button(ui, rect, label, i == 0) {
            out.push(if i == 0 {
                Action::Choose
            } else {
                Action::NewKeys
            });
        }
        x += bw + 10.0;
    }
    if w::link(
        ui,
        pos2(right - 2.0, top + 206.0),
        Align2::RIGHT_CENTER,
        "清除记录",
        12.5,
        theme::INK_3,
    ) {
        out.push(Action::ForgetKeys);
    }
    text(
        ui,
        pos2(left + 2.0, l.foot - 6.0),
        Align2::LEFT_CENTER,
        "这里只记住文件在哪，不保存私钥内容。",
        theme::font(12.0),
        theme::INK_3,
    );
}

fn settings_page(ui: &Ui, l: &Layout, app: &mut App, out: &mut Actions) {
    let (left, right) = (l.body.left(), l.body.right());
    let mut y = l.body.top() + 8.0;
    let rule = |y: f32| {
        ui.painter()
            .hline(left..=right, y, Stroke::new(1.0, theme::LINE));
    };
    let label = |y: f32, s: &str, note: &str| {
        text(
            ui,
            pos2(left + 2.0, y - 9.0),
            Align2::LEFT_CENTER,
            s,
            theme::font(13.5),
            theme::INK,
        );
        text(
            ui,
            pos2(left + 2.0, y + 11.0),
            Align2::LEFT_CENTER,
            note,
            theme::font(12.0),
            theme::INK_3,
        );
    };

    text(
        ui,
        pos2(left + 2.0, y + 18.0),
        Align2::LEFT_CENTER,
        "成品存到",
        theme::font(13.5),
        theme::INK,
    );
    let current = match app.settings.output {
        Output::App => 0,
        Output::Source => 1,
        Output::Folder(_) => 2,
    };
    if let Some(i) = w::segmented(
        ui,
        right,
        y + 18.0,
        current,
        &["程序旁边", "源文件旁边", "指定文件夹"],
    ) {
        out.push(Action::SetOutput(i));
    }
    let dir = app.output_dir().map(|d| d.display().to_string());
    match dir {
        Some(d) => {
            let d = w::fit(ui, &d, theme::font(12.0), 400.0);
            if w::link(
                ui,
                pos2(right - 2.0, y + 49.0),
                Align2::RIGHT_CENTER,
                &d,
                12.0,
                theme::INK_3,
            ) {
                out.push(Action::OpenOutput);
            }
        }
        None => {
            text(
                ui,
                pos2(right - 2.0, y + 49.0),
                Align2::RIGHT_CENTER,
                "文件原来在哪，成品就放在哪",
                theme::font(12.0),
                theme::INK_3,
            );
        }
    }
    y += 72.0;
    rule(y);
    y += 31.0;
    label(
        y,
        "完成后打开所在位置",
        "每次做完，自动在资源管理器里选中成品",
    );
    if w::toggle(
        ui,
        right,
        y,
        "完成后打开所在位置",
        &mut app.settings.open_when_done,
    ) {
        out.push(Action::Changed);
    }
    y += 31.0;
    rule(y);
    y += 31.0;
    label(y, "记住私钥位置", "下次不用再选。只记文件在哪，不保存内容");
    if w::toggle(
        ui,
        right,
        y,
        "记住私钥位置",
        &mut app.settings.remember_keys,
    ) {
        out.push(Action::Changed);
    }
    y += 31.0;
    rule(y);
    text(
        ui,
        pos2(left + 2.0, y + 26.0),
        Align2::LEFT_CENTER,
        concat!("版本 ", env!("CARGO_PKG_VERSION")),
        theme::font(12.0),
        theme::INK_3,
    );
    text(
        ui,
        pos2(right - 2.0, y + 26.0),
        Align2::RIGHT_CENTER,
        "不联网。加密格式和旧版一样，旧文件照常能解",
        theme::font(12.0),
        theme::INK_3,
    );
}

fn toast(ui: &Ui, l: &Layout, app: &mut App) {
    const HOLD: f64 = 2.6;
    let Some((message, since)) = &mut app.toast else {
        return;
    };
    let now = ui.input(|i| i.time);
    if *since < 0.0 {
        *since = now;
    }
    let t = now - *since;
    if t > HOLD + 0.2 {
        app.toast = None;
        return;
    }
    let alpha = (t / 0.12).min((HOLD + 0.2 - t) / 0.2).clamp(0.0, 1.0) as f32;
    let mut p = ui
        .ctx()
        .layer_painter(LayerId::new(Order::Foreground, Id::unique("toast")));
    p.set_opacity(alpha);
    let g = p.layout_no_wrap(message.clone(), theme::font(12.5), Color32::WHITE);
    let rect = Rect::from_center_size(
        pos2(
            l.window.center().x,
            l.body.bottom() - 24.0 + 4.0 * (1.0 - alpha),
        ),
        g.size() + vec2(32.0, 16.0),
    );
    p.rect_filled(rect, CornerRadius::same(17), theme::INK);
    p.galley(rect.center() - g.size() / 2.0, g, Color32::WHITE);
    ui.ctx().request_repaint();
}
