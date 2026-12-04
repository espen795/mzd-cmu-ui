#!/usr/bin/env python3
"""A1/A2 harnas (v1.5.1): rendert Dialog3-style popups + incoming call (Style04) in
headless Chromium OVER een fel gestreepte achtergrond en meet hoeveel er doorschijnt.

Schermen:
  dlg-std   : .Dialog3Ctrl (800x416) met B2DialogBg.png + titel + tekst + knoppenrij
  dlg-fs    : .Dialog3CtrlFs (800x480) met B2DialogBgFs.png (bovenste 64 px = statusbalk-zone)
  call      : .Dialog3Ctrl met Style04 (avatar/naam/nummer) + knoppenrij Answer/Reject

Meting per shot: in het contentvlak (midden 50 %) van de popup:
  - std van luminantie: bij 0 % doorschijnen is het vlak effen (#1c1d1e) -> std ~ 0;
    streep-doorschijn geeft periodieke variatie -> std duidelijk > 0.
  - max |pixel - paneelkleur| in RGB.
Vergelijking: IMAGESET=v15 (oude, alpha-10 PNG's uit ui-oemplus-inject-v1.5) vs
IMAGESET=v151 (nieuwe dekkende PNG's). Shots in harness/shots-a1a2/.

Gebruik:  python3 harness/run_a1a2.py            (headless chrome via hlib.chrome_path)
          IMAGESET=v15 python3 harness/run_a1a2.py
Output:   harness/shots-a1a2/*.png + harness/RESULTS-A1A2.json ; exit 1 als v151 doorschijn > drempel.
"""
import os, sys, json, glob
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
MZD = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
B2H = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib")
sys.path.insert(0, B2H)
from hlib import chrome_path  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

IMAGESET = os.environ.get("IMAGESET", "v151")
if IMAGESET == "v15":
    IMGDIR = os.path.join(MZD, "ui-oemplus-inject-v1.5", "overlay", "common", "oemplusb2", "images")
else:
    IMGDIR = os.path.join(ROOT, "overlay", "common", "oemplusb2", "images")

SHOTS = os.path.join(HERE, "shots-a1a2")
os.makedirs(SHOTS, exist_ok=True)
PANEL = (0x1C, 0x1D, 0x1E)   # v1.5.1 M1/m5: ontwerpkleur paneel #1c1d1e (p2_dialog3.py)
DREMPEL_STD = 6.0     # luminantie-std in contentvlak mag niet hoger zijn
DREMPEL_MAXDEV = 24   # max kanaaldeviatie van paneelkleur

STRIPES = "repeating-linear-gradient(45deg, #ff0000 0 12px, #00ff00 12px 24px, #0000ff 24px 36px, #ffff00 36px 48px)"

PAGE = """<!doctype html><html><head><meta charset="utf-8"><style>
html,body{margin:0;padding:0;width:800px;height:480px;overflow:hidden;background:%s}
.stage{position:relative;width:800px;height:480px}
.Dialog3Ctrl{position:absolute;top:0;left:0;width:800px;height:416px;
  background-image:url('IMG/B2DialogBg.png');background-position:center;background-repeat:no-repeat;}
.Dialog3CtrlFs{position:absolute;top:0;left:0;width:800px;height:480px;
  background-image:url('IMG/B2DialogBgFs.png');background-position:center;background-repeat:no-repeat;}
.titel{position:absolute;top:20px;left:70px;width:660px;height:50px;color:#f2f3f5;
  font:40px/50px sans-serif;text-align:center}
.tekst{position:absolute;top:110px;left:79px;width:642px;height:200px;color:#d9dde2;
  font:28px/42px sans-serif;text-align:center}
.knoppen{position:absolute;top:318px;left:69px;width:662px;height:80px}
.knop{display:inline-block;width:330px;height:80px;margin-right:2px;color:#fff;
  font:28px/80px sans-serif;text-align:center;background:#223;border-radius:40px}
/* Style04 incoming call (OEM-geometrie: container top102 left79 646x213; Text1 left167 479x43,
   Text2 left167 top47 479x40; Image1 146x146; avatar als ::before per v1.5.1-CSS) */
.Style04{position:absolute;top:102px;left:79px;width:646px;height:213px}
.Style04::before{content:"";position:absolute;top:0;left:0;width:146px;height:146px;
  background-image:url('IMG/B2CallAvatar146.png');background-repeat:no-repeat}
.Style04 .t1{position:absolute;top:0;left:167px;width:479px;height:43px;color:#f6f7f9;
  font:bold 40px/38px sans-serif;text-align:left;white-space:nowrap;overflow:hidden}
.Style04 .t2{position:absolute;top:47px;left:167px;width:479px;height:40px;color:#c4c9d0;
  font:28px/34px sans-serif;text-align:left;white-space:nowrap;overflow:hidden}
.sb{position:absolute;top:0;left:0;width:800px;height:64px;color:#fff;font:24px/64px sans-serif;
  text-align:center} /* simuleert statusbalk boven Fs-dialog */
</style></head><body><div class="stage" id="stage"></div>
<script>
var set = %s;
var s = document.getElementById('stage');
if (set === 'dlg-std') s.innerHTML = '<div class="Dialog3Ctrl"><div class="titel">Muziekdatabase wordt bijgewerkt</div><div class="tekst">Even geduld&hellip;<br>Voortgang 42%%</div><div class="knoppen"><div class="knop">Annuleren</div></div></div>';
if (set === 'dlg-fs')  s.innerHTML = '<div class="Dialog3CtrlFs"><div class="sb">08:49 &nbsp; bluetooth</div><div class="titel" style="top:84px">Versie-informatie</div><div class="tekst" style="top:174px">Softwareversie 74.00.545<br>Build 2026-11-01</div></div>';
if (set === 'call')    s.innerHTML = '<div class="Dialog3Ctrl"><div class="Style04"><div class="t1">Test Caller</div><div class="t2">+31 6 00000000&middot; Mobile</div></div><div class="knoppen"><div class="knop" style="background:#2e7d32">Opnemen</div><div class="knop" style="background:#c62828">Weigeren</div></div></div>';
</script></body></html>"""


def luminantie(rgb):
    return 0.2126 * rgb[..., 0] + 0.7152 * rgb[..., 1] + 0.0722 * rgb[..., 2]


def meet(png_path, content_box):
    """content_box = (x0,y0,x1,y1) in shot-coordinaten van het popup-contentvlak."""
    a = np.array(Image.open(png_path).convert("RGB")).astype(int)
    x0, y0, x1, y1 = content_box
    crop = a[y0:y1, x0:x1]
    lum = luminantie(crop)
    dev = np.abs(crop - np.array(PANEL)).max(axis=2)
    return {
        "lum_std": round(float(lum.std()), 2),
        "max_dev_van_paneel": int(dev.max()),
        "pct_dev_gt24": round(float((dev > DREMPEL_MAXDEV).mean() * 100), 2),
    }


def main():
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chrome_path())
        page = browser.new_page(viewport={"width": 800, "height": 480})
        import base64
        def dataurl(nm):
            with open(os.path.join(IMGDIR, nm), "rb") as f:
                return "data:image/png;base64," + base64.b64encode(f.read()).decode()
        IMGURL = {nm: dataurl(nm) for nm in ["B2DialogBg.png", "B2DialogBgFs.png", "B2CallAvatar146.png"]}
        results = {}
        for name, box in [
            ("dlg-std", (250, 200, 550, 300)),    # puur contentvlak dialog (x 250-550, y 200-300: leeg paneel)
            ("dlg-fs", (250, 250, 550, 360)),     # puur contentvlak Fs onder titel
            ("call", (320, 200, 700, 300)),       # Style04 rechts van avatar, onder nummer (leeg paneel)
        ]:
            h = PAGE % (STRIPES, json.dumps(name))
            for nm, u in IMGURL.items():
                h = h.replace("IMG/" + nm, u)
            page.set_content(h)
            page.wait_for_timeout(400)
            shot = os.path.join(SHOTS, "%s-%s.png" % (name, IMAGESET))
            page.screenshot(path=shot)
            results[name] = {"shot": os.path.relpath(shot, HERE), **meet(shot, box)}
            print(name, results[name])
        browser.close()
    out = os.path.join(HERE, "RESULTS-A1A2-%s.json" % IMAGESET)
    json.dump({"imageset": IMAGESET, "imgdir": IMGDIR, "drempels": {"lum_std": DREMPEL_STD, "max_dev": DREMPEL_MAXDEV}, "resultaten": results}, open(out, "w"), indent=1)
    print("JSON:", out)
    if IMAGESET == "v151":
        ok = all(r["lum_std"] <= DREMPEL_STD and r["max_dev_van_paneel"] <= DREMPEL_MAXDEV for r in results.values())
        print("A1A2-RESULT v1.5.1:", "OK (0% doorschijn)" if ok else "FAIL")
        sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
