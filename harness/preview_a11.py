#!/usr/bin/env python3
"""A11 preview (HOST, v2.0): render de hoorn-iconen op een donkere achtergrond op 4x zoom
zodat de vorm op 1 blik te beoordelen is (vergelijkt v2.0-gevuld vs v1.5.1-streep).

Shots: harness/shots-a11/preview-*.png
Gebruik:  python3 harness/preview_a11.py
"""
import os, sys
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
MZD = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
IMG_V20 = os.path.join(ROOT, "overlay-src", "common", "oemplusb2", "images")
IMG_V151 = os.path.join(MZD, "ui-oemplus-inject-v1.5.1", "overlay-src", "common", "oemplusb2", "images")
OUT = os.path.join(HERE, "shots-a11")
os.makedirs(OUT, exist_ok=True)

NAMES = ["B2CallIcon_Active.png", "B2CallIcon_Inactive.png",
         "B2CallBtn2_Answer_En.png", "B2CallBtn2_Reject_En.png",
         "B2UmpPhHangup_En.png", "B2UmpPhAddCall_En.png"]

BG = (28, 29, 30, 255)   # ~ B2 paneel #1c1d1e
Z = 4


def board(srcdir, label):
    tiles = []
    for n in NAMES:
        im = Image.open(os.path.join(srcdir, n)).convert("RGBA")
        tile = Image.new("RGBA", (im.width * Z + 8, im.height * Z + 8), BG)
        tile.alpha_composite(im.resize((im.width * Z, im.height * Z), Image.LANCZOS), (4, 4))
        tiles.append((n, tile))
    w = max(t.width for _, t in tiles)
    h = sum(t.height for _, t in tiles) + 8 * len(tiles)
    b = Image.new("RGBA", (w + 260, h), (18, 19, 20, 255))
    from PIL import ImageDraw
    d = ImageDraw.Draw(b)
    y = 0
    for n, t in tiles:
        b.alpha_composite(t, (0, y))
        d.text((t.width + 12, y + 8), "%s  %s" % (label, n), fill=(240, 240, 240, 255))
        d.text((t.width + 12, y + 24), "%dx%d" % Image.open(os.path.join(srcdir, n)).size, fill=(160, 160, 160, 255))
        y += t.height + 8
    return b


b20 = board(IMG_V20, "v2.0")
b20.save(os.path.join(OUT, "preview-v2.0.png"))
b151 = board(IMG_V151, "v1.5.1")
b151.save(os.path.join(OUT, "preview-v1.5.1.png"))
combo = Image.new("RGBA", (max(b20.width, b151.width), b20.height + b151.height + 30), (10, 10, 11, 255))
combo.alpha_composite(b20, (0, 0))
combo.alpha_composite(b151, (0, b20.height + 30))
from PIL import ImageDraw
ImageDraw.Draw(combo).text((8, b20.height + 8), "ONDER: v1.5.1 (oude streep)", fill=(255, 200, 60, 255))
combo.save(os.path.join(OUT, "preview-vergelijk.png"))
print("shots -> %s" % OUT)
for f in sorted(os.listdir(OUT)):
    print("  " + f)
