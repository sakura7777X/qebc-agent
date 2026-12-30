//! 自绘控件：按钮、链接、开关、分段选择。

use eframe::egui::{
    Align2, Color32, CornerRadius, CursorIcon, FontId, Id, Pos2, Rect, Response, Role, Sense,
    Stroke, StrokeKind, Ui, WidgetInfo, pos2, vec2,
};

use super::draw::{self, Icon};
use super::theme::{self, ANIM};

pub fn width(ui: &Ui, text: &str, font: FontId) -> f32 {
    ui.painter()
        .layout_no_wrap(text.to_owned(), font, Color32::BLACK)
        .size()
        .x
}

/// 只画字。按钮这类控件自己有名字，用这个。
fn paint(ui: &Ui, pos: Pos2, align: Align2, text: &str, font: FontId, color: Color32) -> Rect {
    ui.painter().text(pos, align, text, font, color)
}

/// 画一行字，读屏软件也能读到。
pub fn text(ui: &Ui, pos: Pos2, align: Align2, text: &str, font: FontId, color: Color32) -> Rect {
    let rect = paint(ui, pos, align, text, font, color);
    let id = Id::unique(("text", pos.x.to_bits(), pos.y.to_bits(), text));
    ui.interact(rect, id, Sense::hover())
        .widget_info(|| WidgetInfo::labeled(Role::Label, true, text));
    rect
}

/// 太长时省略中间，保留开头和扩展名。
pub fn fit(ui: &Ui, s: &str, font: FontId, max: f32) -> String {
    if width(ui, s, font.clone()) <= max {
        return s.to_owned();
    }
    let chars: Vec<char> = s.chars().collect();
    let make = |keep: usize| {
        let tail = keep * 2 / 5;
        let head: String = chars[..keep - tail].iter().collect();
        let tail: String = chars[chars.len() - tail..].iter().collect();
        format!("{head}…{tail}")
    };
    let (mut lo, mut hi) = (1, chars.len());
    while lo + 1 < hi {
        let mid = (lo + hi) / 2;
        if width(ui, &make(mid), font.clone()) <= max {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    make(lo)
}

/// 可点击区域，附带悬停动画和给读屏软件用的名字。
pub fn click(ui: &Ui, rect: Rect, id: Id, label: &str) -> (Response, f32) {
    let r = ui
        .interact(rect, id, Sense::click())
        .on_hover_cursor(CursorIcon::PointingHand);
    r.widget_info(|| WidgetInfo::labeled(Role::Button, true, label));
    let t = ui
        .ctx()
        .animate_bool_with_time(id, r.hovered() || r.has_focus(), ANIM);
    (r, t)
}

pub fn icon_button(ui: &Ui, center: Pos2, icon: Icon, label: &str) -> bool {
    let rect = draw::center_rect(center, 32.0, 28.0);
    let (r, t) = click(ui, rect, Id::unique(("icon", icon)), label);
    let (bg, fg) = if icon == Icon::Close {
        (theme::RED_BG, theme::RED)
    } else {
        (theme::SURFACE_2, theme::INK)
    };
    if t > 0.0 {
        ui.painter()
            .rect_filled(rect, CornerRadius::same(7), theme::BG.lerp_to_gamma(bg, t));
    }
    let size = match icon {
        Icon::Key | Icon::Gear => 15.0,
        _ => 13.0,
    };
    draw::icon(
        ui.painter(),
        icon,
        center,
        size,
        1.3,
        theme::INK_2.lerp_to_gamma(fg, t),
    );
    r.clicked()
}

pub const BUTTON: f32 = 36.0;

pub fn button_width(ui: &Ui, label: &str) -> f32 {
    (width(ui, label, theme::font(13.5)) + 40.0).max(108.0)
}

pub fn button(ui: &Ui, rect: Rect, label: &str, primary: bool) -> bool {
    let (r, t) = click(ui, rect, Id::unique(("button", label)), label);
    let down = r.is_pointer_button_down_on();
    let (fill, line, ink) = if primary {
        let c = if down {
            Color32::BLACK
        } else {
            theme::INK.lerp_to_gamma(Color32::from_gray(0x33), t)
        };
        (c, c, Color32::WHITE)
    } else {
        (
            theme::BG.lerp_to_gamma(theme::SURFACE_2, if down { 1.0 } else { t * 0.8 }),
            theme::LINE_2,
            theme::INK,
        )
    };
    ui.painter().rect(
        rect,
        CornerRadius::same(10),
        fill,
        Stroke::new(1.0, line),
        StrokeKind::Inside,
    );
    paint(
        ui,
        rect.center(),
        Align2::CENTER_CENTER,
        label,
        theme::font(13.5),
        ink,
    );
    r.clicked()
}

/// 居中排一行按钮，第一个是主按钮。返回被点的下标。
pub fn buttons(ui: &Ui, cx: f32, top: f32, labels: &[&str]) -> Option<usize> {
    let widths: Vec<f32> = labels.iter().map(|l| button_width(ui, l)).collect();
    let total = widths.iter().sum::<f32>() + 10.0 * (labels.len() - 1) as f32;
    let mut x = cx - total / 2.0;
    let mut hit = None;
    for (i, (label, w)) in labels.iter().zip(widths).enumerate() {
        let rect = Rect::from_min_size(pos2(x, top), vec2(w, BUTTON));
        if button(ui, rect, label, i == 0) {
            hit = Some(i);
        }
        x += w + 10.0;
    }
    hit
}

pub fn link(ui: &Ui, pos: Pos2, align: Align2, label: &str, size: f32, color: Color32) -> bool {
    let rect = align.anchor_size(pos, vec2(width(ui, label, theme::font(size)), size * 1.4));
    let (r, t) = click(
        ui,
        rect.expand2(vec2(6.0, 5.0)),
        Id::unique(("link", label)),
        label,
    );
    paint(
        ui,
        rect.center(),
        Align2::CENTER_CENTER,
        label,
        theme::font(size),
        color.lerp_to_gamma(theme::INK, t),
    );
    r.clicked()
}

pub fn toggle(ui: &Ui, right: f32, cy: f32, label: &str, on: &mut bool) -> bool {
    let rect = Rect::from_min_size(pos2(right - 38.0, cy - 11.0), vec2(38.0, 22.0));
    let id = Id::unique(("toggle", label));
    let r = ui
        .interact(rect, id, Sense::click())
        .on_hover_cursor(CursorIcon::PointingHand);
    let clicked = r.clicked();
    if clicked {
        *on = !*on;
    }
    let state = *on;
    r.widget_info(|| WidgetInfo::selected(Role::CheckBox, true, state, label));
    let t = ui.ctx().animate_bool_with_time(id, *on, ANIM);
    ui.painter().rect_filled(
        rect,
        CornerRadius::same(11),
        theme::LINE_2.lerp_to_gamma(theme::INK, t),
    );
    ui.painter()
        .circle_filled(pos2(rect.left() + 11.0 + 16.0 * t, cy), 8.5, Color32::WHITE);
    clicked
}

/// 右对齐的分段选择，选中的一格会滑动。
pub fn segmented(ui: &Ui, right: f32, cy: f32, current: usize, items: &[&str]) -> Option<usize> {
    let widths: Vec<f32> = items
        .iter()
        .map(|s| width(ui, s, theme::font(12.5)) + 22.0)
        .collect();
    let total = widths.iter().sum::<f32>() + 4.0;
    let outer = Rect::from_min_size(pos2(right - total, cy - 15.0), vec2(total, 30.0));
    ui.painter()
        .rect_filled(outer, CornerRadius::same(9), theme::SURFACE_2);
    let left = |i: usize| outer.left() + 2.0 + widths[..i].iter().sum::<f32>();
    let x = ui
        .ctx()
        .animate_value_with_time(Id::unique("seg-x"), left(current) - right, ANIM)
        + right;
    let w = ui
        .ctx()
        .animate_value_with_time(Id::unique("seg-w"), widths[current], ANIM);
    ui.painter().rect(
        Rect::from_min_size(pos2(x, outer.top() + 2.0), vec2(w, 26.0)),
        CornerRadius::same(7),
        theme::BG,
        Stroke::new(1.0, theme::LINE),
        StrokeKind::Inside,
    );
    let mut hit = None;
    for (i, item) in items.iter().enumerate() {
        let rect = Rect::from_min_size(pos2(left(i), outer.top() + 2.0), vec2(widths[i], 26.0));
        let (r, t) = click(ui, rect, Id::unique(("seg", i)), item);
        if r.clicked() {
            hit = Some(i);
        }
        let color = if i == current {
            theme::INK
        } else {
            theme::INK_3.lerp_to_gamma(theme::INK, t)
        };
        paint(
            ui,
            rect.center(),
            Align2::CENTER_CENTER,
            item,
            theme::font(12.5),
            color,
        );
    }
    hit
}

pub fn card(ui: &Ui, rect: Rect, fill: Color32, line: Stroke) {
    ui.painter()
        .rect(rect, CornerRadius::same(14), fill, line, StrokeKind::Inside);
}

/// 单独一个次要按钮。
pub fn buttons_plain(ui: &Ui, cx: f32, top: f32, label: &str) -> bool {
    let w = button_width(ui, label);
    let rect = Rect::from_min_size(pos2(cx - w / 2.0, top), vec2(w, BUTTON));
    button(ui, rect, label, false)
}
