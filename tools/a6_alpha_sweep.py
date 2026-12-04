#!/usr/bin/env python3
"""A6 (v1.5.1): sweep alle B2-overlay-PNG's op alpha-dekking in het contentvlak.

Doel (VERBETERPLAN A6): vind alle achtergronden die als background-image op een
container in de B2Sub-*.css staan maar < 90 % dekking hebben in het contentvlak
(zoals B2DialogBg.png v1.5: alpha 10/255 -> doorzichtige popups).

Methode per PNG (m2/m3, v1.5.1 review):
  - contentvlak = midden 50 % (x 25-75 %, y 25-75 %)
  - dekking = % pixels met alpha >= 230 (>= 90 %) EN additionally alpha_mean + % >= 200
    (gevulde dekking: een "frosted card" van alpha 204/224 is GEEN fout als er een dekkende
    laag onder zit -- alleen alpha_mean/>=200 laat dat zien, >=230 mist het)
  - scope = HELE overlay (m3): common/oemplusb2/images/*.png EN
    apps/system/controls/MainMenu/images/b2/*.png
  - judgement: bestandsnaam bevat 'Bg'/'Card'/'Frame'/'Field' OF wordt in een
    B2Sub-*.css als background-image op een container-selector gebruikt
    -> "ACHTERGROND" (doorschijn = fout); anders "icoon/knop" (transparant OK).

Output: tabel + JSON (tools/a6-sweep-v1.5.1.json), exit 1 als een ACHTERGROND < 90 %.
Gebruik: tools/rawenv/bin/python tools/a6_alpha_sweep.py
"""
import os, re, sys, json, glob
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
IMGDIRS = [os.path.join(ROOT, "overlay", "common", "oemplusb2", "images"),
           os.path.join(ROOT, "overlay", "apps", "system", "controls", "MainMenu", "images", "b2")]  # m3: hele overlay
CSS = os.path.join(ROOT, "overlay", "common", "oemplusb2", "css")
DEK_GRENS = 0.90  # 90 % dekking (alpha >= 230) vereist in contentvlak


def css_background_names():
    """Set van PNG-namen die in B2Sub-*.css als background-image voorkomen EN
    waarbij de selector geen knop/state/icoon is (heuristiek: selector bevat
    geen _En/_Ds/_Focus/_Hit/_down/_held/Green/Red/Key/Dial/Ump/Btn/Tab/Arrow)."""
    names = set()
    container_sel = re.compile(r"(Bg|Card|Frame|Field|Panel|Container|Ctrl|Tmplt|Screen|List|Sub)\b", re.I)
    skip = re.compile(r"(_En|_Ds|_Focus|_Hit|_down|_held|Green|Red|Key|Dial|Ump|Btn|Tab|Arrow|Caret|Tick|Plus|Minus|Dot|Rule|Sep|Thumb|Track|Fill|Knob|Check|Radio|Toggle|Indeterminate|Glow|Icn|Icon|Avatar|Tree|Tpms|Percent|Bar)", re.I)
    for css in glob.glob(os.path.join(CSS, "B2Sub-*.css")):
        txt = open(css, encoding="utf-8", errors="replace").read()
        for m in re.finditer(r"([^{}]+)\{([^{}]*)\}", txt):
            sel, body = m.group(1), m.group(2)
            for u in re.finditer(r"url\(\.\./images/([A-Za-z0-9_]+\.png)\)", body):
                nm = u.group(1)
                sels = [s.strip() for s in sel.split(",")]
                if any(container_sel.search(s) and not skip.search(s) for s in sels):
                    names.add(nm)
    return names


def analyse(path, bg_names):
    im = Image.open(path).convert("RGBA")
    a = np.array(im)
    h, w, _ = a.shape
    al = a[..., 3]
    if h >= 8 and w >= 8:
        y0, y1 = h // 4, 3 * h // 4
        x0, x1 = w // 4, 3 * w // 4
        mid = al[y0:y1, x0:x1]
    else:
        mid = al  # kleine PNG (lijn/icoon): val terug op het hele vlak
    dekking = float((mid >= 230).mean())
    name = os.path.basename(path)
    is_bg = ("bg" in name.lower()) or (name in bg_names)
    return {
        "file": name, "dir": os.path.basename(os.path.dirname(path)), "size": [w, h],
        "content_dekking_pct": round(dekking * 100, 1),          # alpha >= 230
        "content_pct_ge200": round(float((mid >= 200).mean()) * 100, 1),  # m2: gevulde dekking
        "content_alpha_mean": round(float(mid.mean()), 1),
        "category": "ACHTERGROND" if is_bg else "icoon/knop",
        "flag": bool(is_bg and dekking < DEK_GRENS),
    }


def main():
    bg_names = css_background_names()
    rows = []
    for imgdir in IMGDIRS:  # m3: hele overlay (common/oemplusb2/images + MainMenu/images/b2)
        for p in sorted(glob.glob(os.path.join(imgdir, "*.png"))):
            rows.append(analyse(p, bg_names))
    flags = [r for r in rows if r["flag"]]
    rows.sort(key=lambda r: (not r["flag"], r["content_dekking_pct"]))
    print("%-28s %5s %9s %8s %7s %6s %6s  %s" % ("bestand", "dir", "maat", "dek%", ">=200%", "aMean", "cat", "flag"))
    for r in rows:
        if r["flag"] or r["category"] == "ACHTERGROND":
            print("%-28s %5s %4dx%-4d %7.1f %7.1f %6.1f  %-9s %s" % (
                r["file"], r["dir"], r["size"][0], r["size"][1], r["content_dekking_pct"],
                r["content_pct_ge200"], r["content_alpha_mean"], r["category"], "<90% DEKKING!" if r["flag"] else "ok"))
    out_json = os.path.join(HERE, "a6-sweep-v1.5.1.json")
    json.dump({"grens_pct": DEK_GRENS * 100, "resultaten": rows, "flags": [r["file"] for r in flags]},
              open(out_json, "w"), indent=1)
    print("\nTotaal %d PNG's, %d achtergronden, %d met <90%% dekking: %s" % (
        len(rows), sum(1 for r in rows if r["category"] == "ACHTERGROND"), len(flags),
        [r["file"] for r in flags] or "geen"))
    print("JSON:", out_json)
    sys.exit(1 if flags else 0)


if __name__ == "__main__":
    main()
