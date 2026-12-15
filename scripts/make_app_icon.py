#!/usr/bin/env python3
"""Gera Assets.xcassets (AppIcon 1024 + AccentColor) e um preview de 120 px.

Uso: python3 scripts/make_app_icon.py
"""
import json
import os

from PIL import Image, ImageDraw, ImageFilter

SUPERSAMPLE = 2048
FINAL = 1024


def hex_rgb(value):
    value = value.lstrip("#")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def radial_bg(size, inner, outer):
    img = Image.new("RGB", (size, size), outer)
    draw = ImageDraw.Draw(img)
    c = size / 2
    maxd = int((2 ** 0.5) * size / 2)
    for r in range(maxd, 0, -2):
        t = min(1.0, (r / maxd) ** 1.2)
        draw.ellipse([c - r, c - r, c + r, c + r], fill=lerp(inner, outer, t))
    return img.convert("RGBA")


def rounded_bar(draw, x0, y0, x1, y1, radius, fill):
    draw.rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=fill)


def build(size):
    inner = hex_rgb("121C3D")
    outer = hex_rgb("04060E")
    gold_a = hex_rgb("FFD877")
    gold_b = hex_rgb("DE9F33")

    canvas = radial_bg(size, inner, outer)
    cx = cy = size / 2

    # glow do anel
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    ring_r = size * 0.37
    ring_w = size * 0.055
    gd.ellipse([cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r],
               outline=gold_a + (200,), width=int(ring_w))
    glow = glow.filter(ImageFilter.GaussianBlur(size * 0.03))
    canvas.alpha_composite(glow)

    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)

    # anel
    d.ellipse([cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r],
              outline=gold_b + (255,), width=int(ring_w))
    d.ellipse([cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r],
              outline=gold_a + (255,), width=int(ring_w * 0.45))

    # barras do H
    bar_w = size * 0.062
    bar_h = size * 0.36
    left_x = cx - size * 0.115
    right_x = cx + size * 0.115
    rounded_bar(d, left_x - bar_w / 2, cy - bar_h / 2, left_x + bar_w / 2, cy + bar_h / 2,
                bar_w * 0.42, gold_a + (255,))
    rounded_bar(d, right_x - bar_w / 2, cy - bar_h / 2, right_x + bar_w / 2, cy + bar_h / 2,
                bar_w * 0.42, gold_a + (255,))
    rounded_bar(d, cx - size * 0.115, cy - bar_w * 0.5, cx + size * 0.115, cy + bar_w * 0.5,
                bar_w * 0.28, gold_b + (255,))

    # asas: tres tracos de cada lado, de fora para dentro, comprimento decrescente
    feather_w = size * 0.030
    for i, (dy, half_len) in enumerate(((-0.095, 0.235), (0.0, 0.205), (0.095, 0.165))):
        y = cy + size * dy
        x_out = cx + size * (0.405 - i * 0.012)
        x_in = x_out - size * half_len
        rounded_bar(d, x_in, y - feather_w / 2, x_out, y + feather_w / 2,
                    feather_w * 0.5, gold_b + (235,))
        x_out_r = cx - size * (0.405 - i * 0.012)
        x_in_r = x_out_r + size * half_len
        rounded_bar(d, x_out_r, y - feather_w / 2, x_in_r, y + feather_w / 2,
                    feather_w * 0.5, gold_b + (235,))

    canvas.alpha_composite(layer)
    return canvas.convert("RGB").resize((FINAL, FINAL), Image.LANCZOS)


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    assets = os.path.join(root, "Assets", "Assets.xcassets")
    iconset = os.path.join(assets, "AppIcon.appiconset")
    os.makedirs(iconset, exist_ok=True)

    icon = build(SUPERSAMPLE)
    path = os.path.join(iconset, "AppIcon-1024.png")
    icon.save(path, "PNG", optimize=True)

    with open(os.path.join(iconset, "Contents.json"), "w", encoding="utf-8") as fh:
        json.dump({
            "images": [{"filename": "AppIcon-1024.png", "idiom": "universal",
                        "platform": "ios", "size": "1024x1024"}],
            "info": {"author": "xcode", "version": 1},
        }, fh, indent=2)

    accent = os.path.join(assets, "AccentColor.colorset")
    os.makedirs(accent, exist_ok=True)
    with open(os.path.join(accent, "Contents.json"), "w", encoding="utf-8") as fh:
        json.dump({
            "colors": [{
                "idiom": "universal",
                "color": {"color-space": "srgb",
                          "components": {"red": "0.950", "green": "0.760",
                                         "blue": "0.340", "alpha": "1.000"}},
            }],
            "info": {"author": "xcode", "version": 1},
        }, fh, indent=2)

    with open(os.path.join(assets, "Contents.json"), "w", encoding="utf-8") as fh:
        json.dump({"info": {"author": "xcode", "version": 1}}, fh, indent=2)

    docs = os.path.join(root, "docs")
    os.makedirs(docs, exist_ok=True)
    preview = icon.resize((120, 120), Image.LANCZOS)
    preview_path = os.path.join(docs, "icon-120.png")
    preview.save(preview_path, "PNG")

    print("ícone:", path, os.path.getsize(path), "bytes")
    print("preview:", preview_path)


if __name__ == "__main__":
    main()
