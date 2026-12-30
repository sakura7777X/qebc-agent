pub mod draw;
pub mod screens;
pub mod theme;
pub mod widgets;

use eframe::egui::{Rect, pos2, vec2};

pub const WINDOW: [f32; 2] = [460.0, 348.0];

pub struct Layout {
    pub window: Rect,
    pub bar: Rect,
    pub body: Rect,
    /// 底部状态行的中线。
    pub foot: f32,
}

impl Layout {
    pub fn new(window: Rect) -> Self {
        let o = window.min;
        Self {
            window,
            bar: Rect::from_min_size(o, vec2(window.width(), 48.0)),
            body: Rect::from_min_max(
                o + vec2(20.0, 50.0),
                pos2(window.right() - 20.0, o.y + 302.0),
            ),
            foot: o.y + 325.0,
        }
    }
}
