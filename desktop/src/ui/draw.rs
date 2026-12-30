//! 标志和线条图标，全部用代码画。

use std::f32::consts::{FRAC_PI_2, PI, TAU};

use eframe::egui::{Color32, Painter, Pos2, Rect, Shape, Stroke, pos2, vec2};

/// 圆环上的一段，两端切口平行（和图标一致）。角度以三点钟为 0，顺时针。
#[allow(clippy::too_many_arguments)]
fn segment(
    p: &Painter,
    c: Pos2,
    r: f32,
    w: f32,
    a0: f32,
    a1: f32,
    cut0: f32,
    cut1: f32,
    color: Color32,
) {
    let (ro, ri) = (r + w / 2.0, r - w / 2.0);
    let at = |radius: f32, a: f32| c + vec2(a.cos(), a.sin()) * radius;
    let steps = ((a1 - a0) * ro / 1.2).ceil().max(8.0) as usize;
    // 切口是一条等宽的缝，所以内外圈让出的角度不同。
    let outer = (a0 + (cut0 / ro).asin(), a1 - (cut1 / ro).asin());
    let inner = (a0 + (cut0 / ri).asin(), a1 - (cut1 / ri).asin());
    let mut mesh = eframe::egui::Mesh::default();
    let feather = 0.5 / p.ctx().pixels_per_point();
    let clear = Color32::TRANSPARENT;
    for i in 0..=steps {
        let t = i as f32 / steps as f32;
        let (o, n) = (
            outer.0 + (outer.1 - outer.0) * t,
            inner.0 + (inner.1 - inner.0) * t,
        );
        mesh.colored_vertex(at(ro + feather, o), clear);
        mesh.colored_vertex(at(ro - feather, o), color);
        mesh.colored_vertex(at(ri + feather, n), color);
        mesh.colored_vertex(at(ri - feather, n), clear);
        if i > 0 {
            let b = (i * 4) as u32;
            for k in 0..3 {
                mesh.add_triangle(b - 4 + k, b - 3 + k, b + k);
                mesh.add_triangle(b - 3 + k, b + k, b + 1 + k);
            }
        }
    }
    p.add(Shape::mesh(mesh));
    // 两个切口的边缘再描一条细线，避免锯齿。
    let edge = Stroke::new(feather * 1.4, color);
    p.line_segment([at(ro - feather, outer.0), at(ri + feather, inner.0)], edge);
    p.line_segment([at(ro - feather, outer.1), at(ri + feather, inner.1)], edge);
}

/// QENC 的标志：三段圆环是三把私钥，两段实、一段虚，意思是任意两把就能打开。
pub fn mark(p: &Painter, c: Pos2, size: f32, solid: Color32, dim: Color32) {
    let r = size * 0.40;
    let w = size * 0.16;
    let gap = size * 0.046;
    let c = c - vec2(size, size) * 0.03;
    let (a, b, d) = (PI / 4.0, PI * 11.0 / 12.0, PI * 19.0 / 12.0);
    let tail = w / 2.0 + gap;
    segment(p, c, r, w, a, b, tail, gap / 2.0, solid);
    segment(p, c, r, w, b, d, gap / 2.0, gap / 2.0, solid);
    segment(p, c, r, w, d, a + TAU, gap / 2.0, tail, dim);
    let u = vec2(a.cos(), a.sin());
    let n = vec2(-u.y, u.x) * w / 2.0;
    let (s, e) = (c + u * r * 0.52, c + u * (r + w * 0.92));
    p.add(Shape::convex_polygon(
        vec![s + n, e + n, e - n, s - n],
        solid,
        Stroke::NONE,
    ));
}

/// 进度环。
pub fn ring(p: &Painter, c: Pos2, r: f32, w: f32, t: f32, track: Color32, color: Color32) {
    p.circle_stroke(c, r, Stroke::new(w, track));
    let sweep = TAU * t.clamp(0.0, 1.0);
    if sweep < 0.01 {
        return;
    }
    let n = (sweep * r / 1.5).ceil().max(2.0) as usize;
    let at = |i: usize| {
        let a = -FRAC_PI_2 + sweep * i as f32 / n as f32;
        c + vec2(a.cos(), a.sin()) * r
    };
    p.add(Shape::line(
        (0..=n).map(at).collect(),
        Stroke::new(w, color),
    ));
    p.circle_filled(at(0), w / 2.0, color);
    p.circle_filled(at(n), w / 2.0, color);
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Icon {
    Key,
    Gear,
    Minimize,
    Close,
    Back,
    Check,
    Alert,
}

pub fn icon(p: &Painter, icon: Icon, c: Pos2, size: f32, width: f32, color: Color32) {
    let s = Stroke::new(width, color);
    let at = |x: f32, y: f32| c + vec2(x, y) * size;
    let line = |pts: Vec<Pos2>| {
        p.add(Shape::line(pts, s));
    };
    match icon {
        Icon::Key => {
            p.circle_stroke(at(-0.22, 0.22), size * 0.24, s);
            line(vec![at(-0.05, 0.05), at(0.44, -0.44)]);
            line(vec![at(0.17, -0.17), at(0.32, -0.02)]);
            line(vec![at(0.32, -0.32), at(0.47, -0.17)]);
        }
        Icon::Gear => {
            // 两条滑杆，比齿轮更清楚，小尺寸也不糊。
            for (y, x) in [(-0.22, 0.16), (0.22, -0.16)] {
                line(vec![at(-0.46, y), at(x - 0.13, y)]);
                line(vec![at(x + 0.13, y), at(0.46, y)]);
                p.circle_stroke(at(x, y), size * 0.13, s);
            }
        }
        Icon::Minimize => line(vec![at(-0.4, 0.0), at(0.4, 0.0)]),
        Icon::Close => {
            line(vec![at(-0.36, -0.36), at(0.36, 0.36)]);
            line(vec![at(-0.36, 0.36), at(0.36, -0.36)]);
        }
        Icon::Back => line(vec![at(0.16, -0.36), at(-0.2, 0.0), at(0.16, 0.36)]),
        Icon::Check => line(vec![at(-0.34, 0.02), at(-0.1, 0.26), at(0.36, -0.24)]),
        Icon::Alert => {
            line(vec![at(0.0, -0.36), at(0.0, 0.1)]);
            p.circle_filled(at(0.0, 0.34), width * 0.8, color);
        }
    }
}

/// 完成或出错时的圆形徽标。
pub fn badge(p: &Painter, c: Pos2, r: f32, i: Icon, fill: Color32, ink: Color32) {
    p.circle_filled(c, r, fill);
    icon(p, i, c, r * 1.0, 2.0, ink);
}

pub fn center_rect(c: Pos2, w: f32, h: f32) -> Rect {
    Rect::from_center_size(pos2(c.x, c.y), vec2(w, h))
}
