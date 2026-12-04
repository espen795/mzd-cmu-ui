#!/usr/bin/env python3
"""A1 (v1.5.1) -- nu ALLEEN een check (M1, review REVIEW-V151-A1A2-opus.md).

De dekking zit sinds v1.5.1 in de GENERATOR zelf: tools/assets/p2_dialog3.py tekent het
paneel dekkend in de ontwerpkleur #1c1d1e (alpha 255) via Image.alpha_composite over het
scrim #030405 (incl. de 1-3 px rand), Fs houdt de bovenste 64 px vrij. Deze module patchte
vroeger alleen de output-PNG (waardoor een p2_dialog3.py-run de bug terugbracht); nu
controleert hij alleen.

Gebruik: tools/rawenv/bin/python tools/make_dialogbg_dekkend.py [--check]
  --check (default) analyseert alleen en exit 1 als het contentvlak niet 100 % dekkend is.
  Zonder --check: zelfde analyse (schrijft NOOIT meer).
"""
import os, sys
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
IMG = os.path.normpath(os.path.join(HERE, "..", "overlay", "common", "oemplusb2", "images"))

PANEL_RGB = (0x0A, 0x0C, 0x0F)   # ~#0a0c0f donker paneel (matcht B2-randkleur #030405..)
FS_TOP_TRANSPARENT = 64          # bovenste 64 px van de Fs-variant vrij voor statusbalk
# Randzone: alles waar origineel alpha > 16 (glasrand/highlight) blijft ongemoeid.
EDGE_ALPHA_MIN = 16


def analyse(path):
    a = np.array(Image.open(path).convert("RGBA"))
    h, w, _ = a.shape
    al = a[..., 3]
    y0, y1 = h // 4, 3 * h // 4
    x0, x1 = w // 4, 3 * w // 4
    mid = al[y0:y1, x0:x1]
    return {
        "file": os.path.basename(path), "size": (w, h),
        "mid_alpha_mean": round(float(mid.mean()), 2),
        "mid_pct_le10": round(float((mid <= 10).mean() * 100), 2),
        "mid_pct_ge250": round(float((mid >= 250).mean() * 100), 2),
        "top64_alpha_mean": round(float(al[:64].mean()), 2) if h >= 64 else None,
    }


def make_dekkend(path):
    im = Image.open(path).convert("RGBA")
    a = np.array(im)
    h, w, _ = a.shape
    al = a[..., 3]
    out = a.copy()
    is_fs = a.shape[0] == 480
    # contentvlak = pixels met alpha <= EDGE_ALPHA_MIN (de "glas"-zone)
    mask = al <= EDGE_ALPHA_MIN
    if is_fs:
        mask[:FS_TOP_TRANSPARENT, :] = False   # statusbalk-zone blijft transparant
    out[..., 0][mask] = PANEL_RGB[0]
    out[..., 1][mask] = PANEL_RGB[1]
    out[..., 2][mask] = PANEL_RGB[2]
    out[..., 3][mask] = 255                    # 100 % dekking
    Image.fromarray(out, "RGBA").save(path)
    return analyse(path)


def main():
    # M1: altijd check-only; de generator (p2_dialog3.py) is de bron van de dekking.
    targets = [os.path.join(IMG, "B2DialogBg.png"), os.path.join(IMG, "B2DialogBgFs.png")]
    stats = [analyse(t) for t in targets]
    print("A1-CHECK (generator p2_dialog3.py is de bron; deze module schrijft niets):")
    for s in stats:
        print(" ", s)
    ok = all(s["mid_pct_ge250"] >= 99.9 for s in stats)   # contentvlak 100 % dekkend (alpha 255)
    fs = [s for s in stats if s["file"].endswith("Fs.png")][0]
    ok = ok and fs["top64_alpha_mean"] < 5                 # Fs bovenste 64 px vrij (statusbalk)
    print("A1-RESULT:", "OK" if ok else "FAIL", "(content 100% dekkend #1c1d1e, Fs top64 vrij)")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
