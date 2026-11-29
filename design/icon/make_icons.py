#!/usr/bin/env python3
"""Generates every DockAssist app icon from one drawing: a phone in landscape on a dock, its screen a grid of
control tiles. Run from the repository root:

    python3 design/icon/make_icons.py

Needs cairosvg and Pillow (pip install cairosvg pillow). Writes:
  design/icon/DockAssist.svg                              master artwork (full bleed, 1024 × 1024)
  app/iosApp/DockAssist/Assets.xcassets/AppIcon...         iOS, one 1024 px opaque PNG (iOS masks the corners)
  mac/DockAssist/Assets.xcassets/AppIcon...                macOS, 16–1024 px, rounded body with shadow
  app/androidApp/src/main/res/drawable-v26/ic_launcher_*   adaptive icon layers (vector) incl. themed monochrome
  app/androidApp/src/main/res/mipmap-*/ic_launcher*.png    Android 6–7.1, which predate adaptive icons
"""
import io
import json
import os

import cairosvg
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

# ---- The drawing, in a 1024 × 1024 space -------------------------------------------------------------------------

BG = [("0", "#222C4E"), ("1", "#080B14")]          # top-left → bottom-right, slightly steep
BODY = [("0", "#F5F7FB"), ("1", "#C9D0DD")]        # phone body, top → bottom
STAND = [("0", "#55627F"), ("1", "#36415C")]
SWEEP = [("0", "#7AA2F7"), ("0.55", "#6CD4E0"), ("1", "#7BD88F")]  # the app's blue → cyan → green
SCREEN = "#0C111C"
EMPTY = "#1E2840"

DEVICE = (172, 300, 680, 330, 78)
SCREEN_RECT = (194, 322, 636, 286, 58)
TILE_X, TILE_Y, TILE_W, TILE_H, TILE_R = [220, 371, 522, 673], [348, 475], 131, 107, 24
EMPTY_TILES = {(0, 2), (1, 1)}                     # (row, column): the gaps give the grid its rhythm
STAND_PATH = "M330 600 L694 600 L748 700 Q756 716 738 716 L286 716 Q268 716 276 700 Z"
# The glyph is drawn around y = 506 and enlarged 16 % about it, landing centred on the canvas.
GLYPH_SCALE, GLYPH_PIVOT_Y = 1.16, 506


def rr_path(x, y, w, h, r):
    return (f"M{x + r},{y} H{x + w - r} A{r},{r} 0 0 1 {x + w},{y + r} V{y + h - r} "
            f"A{r},{r} 0 0 1 {x + w - r},{y + h} H{x + r} A{r},{r} 0 0 1 {x},{y + h - r} V{y + r} "
            f"A{r},{r} 0 0 1 {x + r},{y} Z")


def tiles():
    for j, y in enumerate(TILE_Y):
        for i, x in enumerate(TILE_X):
            yield (j, i) in EMPTY_TILES, (x, y, TILE_W, TILE_H, TILE_R)


# ---- SVG (iOS, macOS, legacy Android PNGs) ----------------------------------------------------------------------

def svg_gradient(gid, stops, x1, y1, x2, y2):
    s = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in stops)
    return (f'<linearGradient id="{gid}" gradientUnits="userSpaceOnUse" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}">'
            f'{s}</linearGradient>')


def glyph_svg(scale=GLYPH_SCALE):
    parts = [f'<path d="{STAND_PATH}" fill="url(#stand)"/>',
             f'<path d="{rr_path(*DEVICE)}" fill="url(#body)"/>',
             f'<path d="{rr_path(*SCREEN_RECT)}" fill="{SCREEN}"/>']
    parts += [f'<path d="{rr_path(*t)}" fill="{EMPTY if empty else "url(#sweep)"}"/>' for empty, t in tiles()]
    return (f'<g transform="translate(512 512) scale({scale}) translate(-512 -{GLYPH_PIVOT_Y})">'
            + "".join(parts) + "</g>")


def master_svg(scale=GLYPH_SCALE):
    defs = (svg_gradient("bg", BG, 0, 0, 614, 1024) + svg_gradient("body", BODY, 512, 300, 512, 630)
            + svg_gradient("stand", STAND, 512, 600, 512, 716) + svg_gradient("sweep", SWEEP, 220, 348, 804, 582))
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            f'<defs>{defs}</defs><rect width="1024" height="1024" fill="url(#bg)"/>{glyph_svg(scale)}</svg>')


def render(svg, size):
    png = cairosvg.svg2png(bytestring=svg.encode(), output_width=size, output_height=size)
    return Image.open(io.BytesIO(png)).convert("RGBA")


def rounded_mask(size, inset, radius):
    m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(m).rounded_rectangle((inset, inset, size - 1 - inset, size - 1 - inset), radius, fill=255)
    return m


def mac_icon(art):
    """Apple's macOS grid: an 824 px rounded body inside 1024, with a soft shadow below it."""
    size, body, radius = 1024, 824, 185
    inset = (size - body) // 2
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    shadow = Image.new("L", (size, size), 0)
    ImageDraw.Draw(shadow).rounded_rectangle((inset, inset + 12, inset + body, inset + body + 12), radius, fill=110)
    out.putalpha(shadow.filter(ImageFilter.GaussianBlur(14)))
    face = art.resize((body, body), Image.LANCZOS)
    mask = rounded_mask(body, 0, radius)
    out.paste(face, (inset, inset), mask)
    return out


# ---- Android vector drawables -------------------------------------------------------------------------------------

def vd_gradient(stops, x1, y1, x2, y2):
    items = "".join(f'<item android:offset="{o}" android:color="{c.replace("#", "#FF")}"/>' for o, c in stops)
    return (f'<aapt:attr name="android:fillColor"><gradient android:type="linear" android:startX="{x1}" '
            f'android:startY="{y1}" android:endX="{x2}" android:endY="{y2}">{items}</gradient></aapt:attr>')


def vd_path(d, fill=None, gradient=None, fill_type=None):
    ft = f' android:fillType="{fill_type}"' if fill_type else ""
    if gradient:
        return f'<path android:pathData="{d}"{ft}>{gradient}</path>'
    return f'<path android:pathData="{d}" android:fillColor="{fill}"{ft}/>'


def vector(body, size_dp=108):
    return ('<?xml version="1.0" encoding="utf-8"?>\n'
            '<!-- Generated by design/icon/make_icons.py; edit that script, not this file. -->\n'
            f'<vector xmlns:android="http://schemas.android.com/apk/res/android" '
            f'xmlns:aapt="http://schemas.android.com/aapt" android:width="{size_dp}dp" android:height="{size_dp}dp" '
            f'android:viewportWidth="1024" android:viewportHeight="1024">{body}</vector>\n')


# The adaptive foreground keeps the glyph inside the 66 dp safe circle of the 108 dp layer: the glyph's diagonal
# (789 × 483 units on the full-bleed icon) is 925 units, so it is shrunk to 66 / 108 × 1024 / 925 = 0.677.
ADAPTIVE_SCALE = 0.677


def glyph_group(inner):
    return (f'<group android:pivotX="512" android:pivotY="512" android:scaleX="{ADAPTIVE_SCALE}" '
            f'android:scaleY="{ADAPTIVE_SCALE}"><group android:pivotX="512" android:pivotY="{GLYPH_PIVOT_Y}" '
            f'android:scaleX="{GLYPH_SCALE}" android:scaleY="{GLYPH_SCALE}" '
            f'android:translateY="{512 - GLYPH_PIVOT_Y}">{inner}</group></group>')


def android_foreground():
    inner = [vd_path(STAND_PATH, gradient=vd_gradient(STAND, 512, 600, 512, 716)),
             vd_path(rr_path(*DEVICE), gradient=vd_gradient(BODY, 512, 300, 512, 630)),
             vd_path(rr_path(*SCREEN_RECT), fill=SCREEN)]
    sweep = vd_gradient(SWEEP, 220, 348, 804, 582)
    inner += [vd_path(rr_path(*t), fill=EMPTY) if empty else vd_path(rr_path(*t), gradient=sweep)
              for empty, t in tiles()]
    return vector(glyph_group("".join(inner)))


def android_background():
    return vector(vd_path("M0,0 H1024 V1024 H0 Z", gradient=vd_gradient(BG, 0, 0, 614, 1024)))


def android_monochrome():
    """Themed icons (Android 13+) use only the alpha: the phone's frame, the lit tiles and the stand."""
    frame = rr_path(*DEVICE) + " " + rr_path(*SCREEN_RECT)
    inner = [vd_path(STAND_PATH, fill="#FFFFFFFF"), vd_path(frame, fill="#FFFFFFFF", fill_type="evenOdd")]
    inner += [vd_path(rr_path(*t), fill="#FFFFFFFF") for empty, t in tiles() if not empty]
    return vector(glyph_group("".join(inner)))


ADAPTIVE = ('<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@drawable/ic_launcher_background" />\n'
            '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
            '    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />\n'
            '</adaptive-icon>\n')


# ---- Write everything ---------------------------------------------------------------------------------------------

def write(path, data):
    path = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    mode = "wb" if isinstance(data, bytes) else "w"
    with open(path, mode) as f:
        f.write(data)


def save_png(img, path):
    buf = io.BytesIO()
    img.save(buf, "PNG", optimize=True)
    write(path, buf.getvalue())


def main():
    svg = master_svg()
    write("design/icon/DockAssist.svg", svg)
    art = render(svg, 1024)

    # iOS: one opaque 1024 px image; Xcode makes the other sizes and iOS rounds the corners.
    ios = "app/iosApp/DockAssist/Assets.xcassets"
    write(f"{ios}/Contents.json", json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    save_png(art.convert("RGB"), f"{ios}/AppIcon.appiconset/AppIcon-1024.png")
    write(f"{ios}/AppIcon.appiconset/Contents.json", json.dumps({
        "images": [{"filename": "AppIcon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
        "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    # macOS: the full set of sizes.
    mac = "mac/DockAssist/Assets.xcassets"
    write(f"{mac}/Contents.json", json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    big = mac_icon(art)
    images = []
    for pt in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = pt * scale
            name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
            save_png(big.resize((px, px), Image.LANCZOS), f"{mac}/AppIcon.appiconset/{name}")
            images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{pt}x{pt}"})
    write(f"{mac}/AppIcon.appiconset/Contents.json",
          json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    # Android 8+: adaptive icon from vectors, including the monochrome layer for themed icons.
    res = "app/androidApp/src/main/res"
    write(f"{res}/drawable-v26/ic_launcher_foreground.xml", android_foreground())
    write(f"{res}/drawable-v26/ic_launcher_background.xml", android_background())
    write(f"{res}/drawable-v26/ic_launcher_monochrome.xml", android_monochrome())
    write(f"{res}/mipmap-anydpi-v26/ic_launcher.xml", ADAPTIVE)
    write(f"{res}/mipmap-anydpi-v26/ic_launcher_round.xml", ADAPTIVE)

    # Android 6–7.1: PNGs, a rounded square and a circle (with a smaller glyph, so it clears the curve).
    round_art = render(master_svg(scale=1.0), 1024)
    for density, px in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        big_px = px * 8
        a = art.resize((big_px, big_px), Image.LANCZOS)
        square = Image.new("RGBA", (big_px, big_px), (0, 0, 0, 0))
        square.paste(a, (0, 0), rounded_mask(big_px, big_px // 24, big_px * 0.2))
        save_png(square.resize((px, px), Image.LANCZOS), f"{res}/mipmap-{density}/ic_launcher.png")
        circle = Image.new("RGBA", (big_px, big_px), (0, 0, 0, 0))
        cm = Image.new("L", (big_px, big_px), 0)
        ImageDraw.Draw(cm).ellipse((big_px // 24, big_px // 24, big_px - 1 - big_px // 24, big_px - 1 - big_px // 24),
                                   fill=255)
        circle.paste(round_art.resize((big_px, big_px), Image.LANCZOS), (0, 0), cm)
        save_png(circle.resize((px, px), Image.LANCZOS), f"{res}/mipmap-{density}/ic_launcher_round.png")
    print("icons written")


if __name__ == "__main__":
    main()
