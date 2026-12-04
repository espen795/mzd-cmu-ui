#!/usr/bin/env python3
"""make_bord_v15.py (HOST, review v1.5) -- BORD-V15.png uit de ECHTE-TIJD shots van run_v15_review.py
(echte mzd-live replay 24-11, echte WebSocket, 800x480, geen virtual-time). 3 kolommen, label onder elke shot."""
import os
from PIL import Image, ImageDraw, ImageFont
HERE = os.path.dirname(os.path.abspath(__file__))
S = os.path.join(HERE, "shots")
TILES = [
    ("rev-01-applicaties.png", "Applicaties: 'Rit & rijstijl' direct onder Brandstofverbruik"),
    ("rev-06-start-vorige-rit.png", "Openen bij nieuwe rit < 0,5 km -> Vorige rit (cijfer + tip)"),
    ("rev-p0-deze-rit.png", "Rijdend: GEEN rustscherm, opent op Deze rit (rit.km/cijfer/soepel hele rit)"),
    ("rev-p1-schakelen.png", "Schakelen (hele rit) + laatste 2 min apart"),
    ("rev-p2-optrekken.png", "Optrekken & remmen (rit.hard_*, recent apart)"),
    ("rev-p3-vorige.png", "Vorige rit: vorige_rit.cijfer + tip (5 regels)"),
    ("rev-p4-deelcijfers.png", "Deelcijfers: vorige_rit.deelcijfers (API-volgorde)"),
    ("rev-p5-trend.png", "Trend: vorige_rit.trend"),
    ("rev-p6-uitleg.png", "Uitleg: transport + leeftijd data"),
    ("rev-03-home-regel.png", "Home: App-vak 'Rit N km - a/b soepel' (hele rit)"),
    ("rev-04a-eco-ump-dicht.png", "Eco ControlStatus, UMP dicht: rij 3 zichtbaar"),
    ("rev-04-eco-ump-open.png", "Eco, UMP open: rij 3 (banden/iStop) verborgen"),
]
W, H, PAD, LAB = 800, 480, 16, 40
COLS = 3
rows = (len(TILES) + COLS - 1) // COLS
img = Image.new("RGB", (COLS * (W + PAD) + PAD, 70 + rows * (H + LAB + PAD) + PAD), (24, 26, 30))
d = ImageDraw.Draw(img)
try:
    f = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 22)
    fb = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 30)
except OSError:
    f = fb = ImageFont.load_default()
d.text((PAD, 18), "BORD-V15 (review Opus 2026-11-27) - echte tijd, echte mzd-live replay 24-11, echte WebSocket, 800x480", fill=(240, 240, 240), font=fb)
for i, (fn, lab) in enumerate(TILES):
    x = PAD + (i % COLS) * (W + PAD); y = 70 + (i // COLS) * (H + LAB + PAD)
    p = os.path.join(S, fn)
    if os.path.exists(p):
        im = Image.open(p).convert("RGB")
        if im.size != (W, H):
            im = im.resize((W, H))
        img.paste(im, (x, y))
    else:
        d.rectangle([x, y, x + W, y + H], outline=(200, 60, 60), width=3)
        d.text((x + 20, y + 20), "ONTBREEKT: " + fn, fill=(220, 80, 80), font=f)
    d.text((x, y + H + 8), lab, fill=(220, 220, 220), font=f)
out = os.path.join(S, "BORD-V15.png")
img.save(out, optimize=True)
print("BORD:", out, img.size)
