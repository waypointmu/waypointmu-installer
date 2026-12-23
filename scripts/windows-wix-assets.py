#!/usr/bin/env python3
"""Generates the installer's theme images from the client's own artwork (theme/art/appicon.png, a copy of
waypointmu-client/build/appicon.png) in the client palette (waypointmu-ui-common src/styles/app.css).
No new artwork is drawn: the icon is the client's, the rest is the panel gradient and the accent line.

    scripts/windows-wix-assets.py            # rewrites packages/windows-wix/theme/images/*.png
"""
import os
import sys
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
THEME = os.path.join(HERE, "..", "packages", "windows-wix", "theme")
ART = os.path.join(THEME, "art", "appicon.png")
OUT = os.path.join(THEME, "images")

BG = (0x14, 0x16, 0x1A)        # --bg
PANEL = (0x1B, 0x1E, 0x23)     # --ui-panel
PANEL_ALT = (0x22, 0x26, 0x2C) # --ui-panel-alt
BORDER = (0x2D, 0x32, 0x39)    # --ui-border
ACCENT = (0x4C, 0x8D, 0xFF)    # --ui-accent

SIDE_W, SIDE_H = 200, 500      # the left panel of the 660x500 window (thm.xml)


def gradient(w, h, top, bottom):
    img = Image.new("RGB", (w, h))
    px = img.load()
    for y in range(h):
        t = y / max(h - 1, 1)
        c = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        for x in range(w):
            px[x, y] = c
    return img


def main():
    os.makedirs(OUT, exist_ok=True)
    icon = Image.open(ART).convert("RGBA")
    # the artwork has transparent margin around the rounded square: crop to its bounds
    icon = icon.crop(icon.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox())

    # logo.png: the small mark beside the page title
    icon.resize((56, 56), Image.LANCZOS).save(os.path.join(OUT, "logo.png"))

    # side.png: left panel, panel gradient, the icon, an accent line on the inner edge
    side = gradient(SIDE_W, SIDE_H, PANEL, BG).convert("RGBA")
    big = icon.resize((128, 128), Image.LANCZOS)
    side.alpha_composite(big, ((SIDE_W - 128) // 2, 56))
    d = ImageDraw.Draw(side)
    d.rectangle([SIDE_W - 2, 0, SIDE_W - 1, SIDE_H], fill=BORDER + (255,))
    d.rectangle([SIDE_W - 2, 56, SIDE_W - 1, 56 + 128], fill=ACCENT + (255,))
    side.convert("RGB").save(os.path.join(OUT, "side.png"))

    # rule.png: the 1px-high header rule under the page title (accent fading into the border colour)
    rule = Image.new("RGB", (420, 2))
    for x in range(420):
        t = x / 419
        c = tuple(round(ACCENT[i] + (BORDER[i] - ACCENT[i]) * t) for i in range(3))
        rule.putpixel((x, 0), c)
        rule.putpixel((x, 1), c)
    rule.save(os.path.join(OUT, "rule.png"))
    print("wrote", ", ".join(sorted(os.listdir(OUT))))


if __name__ == "__main__":
    sys.exit(main())
