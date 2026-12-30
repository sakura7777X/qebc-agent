#!/usr/bin/env python3
"""Draw the QENC icon with code (Pillow) and write every platform's files.

The mark is a letter Q whose ring is three equal arcs, one per private key.
Two arcs are solid and one is dimmed: any two of the three keys open a file.
"""
from math import cos, pi, sin
from pathlib import Path
import json

from PIL import Image, ImageChops, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
INK = (0x11, 0x11, 0x11)
SOLID = (255, 255, 255)
DIM = (0x6E, 0x6E, 0x6E)
SS = 4  # supersampling


def superellipse(size, n=5.0, inset=0.0):
    """Continuous-corner square, like the one Apple and modern Windows use."""
    c = size / 2
    r = c - inset
    pts = []
    for i in range(2000):
        t = 2 * pi * i / 2000
        x, y = cos(t), sin(t)
        pts.append((c + r * abs(x) ** (2 / n) * (1 if x >= 0 else -1),
                    c + r * abs(y) ** (2 / n) * (1 if y >= 0 else -1)))
    return pts


def bar(cx, cy, angle, width, r0, r1):
    """Straight bar along a ray from the centre, as a polygon."""
    ux, uy = cos(angle * pi / 180), sin(angle * pi / 180)
    nx, ny = -uy * width / 2, ux * width / 2
    return [(cx + ux * r0 + nx, cy + uy * r0 + ny), (cx + ux * r1 + nx, cy + uy * r1 + ny),
            (cx + ux * r1 - nx, cy + uy * r1 - ny), (cx + ux * r0 - nx, cy + uy * r0 - ny)]


def mark(img, cx, cy, r, w, gap, solid=SOLID, dim=DIM):
    """Ring of three arcs with parallel cuts; the tail of the Q fills one cut."""
    outer, inner = r + w / 2, r - w / 2
    ring = Image.new("L", img.size, 0)
    d = ImageDraw.Draw(ring)
    d.ellipse((cx - outer, cy - outer, cx + outer, cy + outer), fill=255)
    d.ellipse((cx - inner, cy - inner, cx + inner, cy + inner), fill=0)
    far = outer * 2
    d.polygon(bar(cx, cy, 45, w + 2 * gap, 0, far), fill=0)
    for angle in (165, 285):
        d.polygon(bar(cx, cy, angle, gap, 0, far), fill=0)
    img.paste(solid, (0, 0), ring)
    # the arc between 285 and 45 degrees is the dimmed one
    wedge = Image.new("L", img.size, 0)
    ImageDraw.Draw(wedge).pieslice((cx - far, cy - far, cx + far, cy + far), 285, 405, fill=255)
    img.paste(dim, (0, 0), ImageChops.multiply(ring, wedge))
    ImageDraw.Draw(img).polygon(bar(cx, cy, 45, w, r * 0.52, outer + w * 0.42), fill=solid)


def icon(size, plate="squircle", inset=0.0, weight=0.105, gap=0.03):
    s = size * SS
    mode_bg = INK + (255,) if plate == "full" else (0, 0, 0, 0)
    img = Image.new("RGBA", (s, s), mode_bg)
    d = ImageDraw.Draw(img)
    if plate == "squircle":
        d.polygon(superellipse(s, inset=inset * s), fill=INK + (255,))
    body = s * (1 - 2 * inset)
    shift = body * 0.014  # optical centring: the tail pulls to the lower right
    mark(img, s / 2 - shift, s / 2 - shift, body * 0.262, body * weight, body * gap)
    return img.resize((size, size), Image.LANCZOS)


def small(size):
    """Tiny sizes need a heavier line to stay readable."""
    weight, gap = {16: (0.13, 0.05), 20: (0.125, 0.046), 24: (0.12, 0.042), 32: (0.112, 0.036)}.get(size, (0.105, 0.03))
    return icon(size, weight=weight, gap=gap)


def save_ico(path):
    sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    images = [small(n) for n in sizes]
    images[-1].save(path, format="ICO", sizes=[(n, n) for n in sizes], append_images=images[:-1])


def main():
    desktop = ROOT / "desktop/assets"
    desktop.mkdir(parents=True, exist_ok=True)
    icon(256).save(desktop / "icon.png")
    save_ico(desktop / "icon.ico")

    out = ROOT / "apple/Assets.xcassets"
    app = out / "AppIcon.appiconset"
    app.mkdir(parents=True, exist_ok=True)
    icon(1024, plate="full").convert("RGB").save(app / "ios-1024.png")
    entries = [{"filename": "ios-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]
    for pt in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = pt * scale
            name = f"mac-{px}.png"
            weight, gap = (0.125, 0.045) if px <= 32 else (0.105, 0.03)
            icon(px, inset=0.0977, weight=weight, gap=gap).save(app / name)
            entries.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{pt}x{pt}"})
    info = {"author": "xcode", "version": 1}
    (app / "Contents.json").write_text(json.dumps({"images": entries, "info": info}, indent=2) + "\n")
    (out / "Contents.json").write_text(json.dumps({"info": info}, indent=2) + "\n")
    icon(1024).save(ROOT / "design/icon.png")


if __name__ == "__main__":
    main()
