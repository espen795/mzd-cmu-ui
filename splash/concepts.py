#!/usr/bin/env python3
"""Splash-concepten K1 en K3 (ronde 3, 2026-12-04) voor de Mazda Connect CMU, 800x480 @ 24 fps.

K1 "Koplampen aan": het echte chroomembleem (ref/plate.png = frame 1 fabrieks-TranLogo) zoomt uit
    en blijkt op de grille van een Mazda3 (BP) in fijne B2-lijnen te zitten (car_bp.py). De
    DRL-signatuur gaat aan met een lichtveeg; de bundel van de rechterkoplamp zakt weg in de
    gloed van de B2-homeachtergrond. Eindframe = HomeBg.png exact.
K3 "Kodo light lines" (FINAL, chosen 2026-12-04): reflectielijnen strijken door het chroom; het
    chroom versnelt met de lijnen mee (uniforme verschuiving + bewegingsonscherpte, geen per-rij
    remap) en lost op in de lijnen; die komen samen in een rode horizonlijn die samentrekt tot een
    vonk en dooft in de gloed van HomeBg. Eindframe = kale HomeBg.png exact (past onder elk
    startscherm). --ivf schrijft voor K3 out/TranLogo.ivf / out/ExitLogo.ivf.

Gebruik (vanuit workspace):
  timeout 900 nice tools/rawenv/bin/python projects/mazda-mzd/splash/concepts.py \
      --concept 1 --kind boot [--preview] [--ivf] [--still 2.5]
  ... --sheets   (storyboard + eindframe-vergelijking, na het renderen van boot en shutdown)
Boot = 120 frames, uitzet = 71 frames (gelijk aan de fabrieksbestanden). Frames: frames/K<n>-<kind>/
(niet in git). --ivf hergebruikt render.encode_ivf (VP8, tijdbasis 1/90000, header-fix) en schrijft
out/K<n>-TranLogo.ivf / out/K<n>-ExitLogo.ivf.
"""
import argparse
import math
import os
import shutil
import subprocess
import sys

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import render as R  # noqa: E402  (Frame, easing, encode, encode_ivf; laadt ook cairo)
import car_bp as CAR  # noqa: E402
import geom as G  # noqa: E402
from render import cairo, clamp, lin, smooth, ease_out, ease_io, blur, poly  # noqa: E402

W, H, FPS = 800, 480, 24
B2 = os.path.join(HERE, "..", "ui-oemplus-inject-v2.0", "overlay", "apps", "system", "controls",
                  "MainMenu", "images", "b2")
SHOT_B2 = os.path.join(HERE, "..", "logs", "shots-2026-12-03", "b2-aa-ok.png")
FONT = R.FONT

LINE = np.array([0xF2, 0xF3, 0xF5], np.float32) / 255
RED = np.array([0xC8, 0x10, 0x2E], np.float32) / 255
LAMP = np.array([226, 236, 255], np.float32) / 255
STREAK = np.array([150, 185, 255], np.float32) / 255
SILVER = np.array([214, 222, 234], np.float32) / 255

EMB_PLATE = (399.5, 236.5)        # emblem center in the stock plate.png
EMB_PLATE_W = 231.0               # breedte embleem (bbox x 284-515)


def ease_in(t, a, b):
    x = lin(t, a, b)
    return x ** 3


def lerp(a, b, k):
    return a + (b - a) * k


# ---------------------------------------------------------------- gedeelde bronnen
class Res:
    def __init__(self, plate_path=None):
        pp = plate_path or os.path.join(STOCK, "splash/plate.png")   # frame 1 of YOUR OWN TranLogo.ivf (see docs/SPLASH.md)
        self.plate = cv2.imread(pp)[..., ::-1].astype(np.float32) / 255
        assert self.plate.shape == (H, W, 3), f"beginbeeld moet 800x480 zijn: {pp}"
        a = cv2.imread(os.path.join(STOCK, "splash/logo_alpha.png"), 0).astype(np.float32) / 255  # mask from trace_logo.py
        self.alpha = np.clip(blur(a, 0.7), 0, 1)
        self.lum = self.plate.mean(2)
        self.chrome = self.plate * self.alpha[..., None]
        # B2-home-achtergrond precies zoals de GUI hem tekent: #030405 + HomeBg.png
        hb = np.array(Image.open(os.path.join(B2, "HomeBg.png")).convert("RGB"), np.float32) / 255
        self.hb = hb
        # Divider (1x400, CSS 1x364 op 372,76) en RuleTop (352x1 op 420,166), RGBA
        self.div_a = np.zeros((H, W), np.float32)
        self.div_c = np.zeros((H, W, 3), np.float32)
        d = np.array(Image.open(os.path.join(B2, "Divider.png")).convert("RGBA"), np.float32) / 255
        self.div_a[76:440, 372] = d[:364, 0, 3]
        self.div_c[76:440, 372] = d[:364, 0, :3]
        self.rule_a = np.zeros((H, W), np.float32)
        self.rule_c = np.zeros((H, W, 3), np.float32)
        r = np.array(Image.open(os.path.join(B2, "RuleTop.png")).convert("RGBA"), np.float32) / 255
        self.rule_a[166, 420:772] = r[0, :, 3]
        self.rule_c[166, 420:772] = r[0, :, :3]
        self.e3 = self.with_structure(self.hb, 1.0, 1.0)
        self.yy, self.xx = np.mgrid[0:H, 0:W].astype(np.float32)

    def with_structure(self, img, div_mask, rule_mask):
        a = self.div_a * div_mask
        img = img * (1 - a[..., None]) + self.div_c * a[..., None]
        a = self.rule_a * rule_mask
        return img * (1 - a[..., None]) + self.rule_c * a[..., None]

    def chrome_at(self, scale, center, src=None):
        """Chroom (premult RGB) + alpha geschaald rond het embleem en verplaatst naar center."""
        src = self.chrome if src is None else src
        a = self.alpha
        if scale < 0.999:
            sg = 0.5 * (1 / scale - 1)
            src = blur(src, sg)
            a = blur(a, sg)
        M = np.float32([[scale, 0, center[0] - scale * EMB_PLATE[0]],
                        [0, scale, center[1] - scale * EMB_PLATE[1]]])
        c = cv2.warpAffine(src, M, (W, H), flags=cv2.INTER_LINEAR, borderValue=0)
        al = cv2.warpAffine(a, M, (W, H), flags=cv2.INTER_LINEAR, borderValue=0)
        return c, al


def plate_base(X, chrome, bgk):
    """chrome = bgk = 1 geeft exact het fabrieksframe."""
    a = X.alpha[..., None]
    return X.plate * (a * chrome + (1 - a) * bgk)


def new_layer():
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, W, H)
    c = cairo.Context(s)
    c.set_line_join(cairo.LINE_JOIN_ROUND)
    c.set_line_cap(cairo.LINE_CAP_ROUND)
    return s, c


def unpack(s):
    return R.Frame.unpack(s)


def stroke_poly(c, P, closed=False):
    if P is None or len(P) < 2:
        return
    poly(c, [tuple(p) for p in P], close=closed)
    c.stroke()


def add(img, mask, color, gain=1.0):
    if gain > 0:
        img += mask[..., None] * color * gain


# ================================================================= K1: koplampen aan
Z0 = EMB_PLATE_W / CAR.EMBLEM_W       # camera-zoom waarbij het embleem even groot is als in de plaat
Z1 = 1.30                              # eindzoom: auto ~530 px breed
C1 = (400.0, 268.0)                    # eindpositie embleem op het scherm
LW = dict(main=1.3, detail=1.0, faint=0.9)
LA = dict(main=0.74, detail=0.44, faint=0.24)


class Car:
    def __init__(self, X):
        self.X = X
        self.paths = CAR.paths()
        self.lamps = CAR.lamp_polys()
        self.grille = CAR.grille_poly()
        drl = [p for s, p in self.paths if s["name"] == "drl"][0]
        self.drl = drl                          # [links, rechts], van binnen naar buiten
        self.lens = [p for s, p in self.paths if s["name"] == "lens"][0]

    @staticmethod
    def cam(P, z, C):
        P = np.asarray(P, float)
        return np.stack([C[0] + z * (P[:, 0] - CAR.EMBLEM[0]), C[1] + z * (P[:, 1] - CAR.EMBLEM[1])], 1)

    def lines(self, img, z, C, reveal, alpha=1.0, glow=0.22, skip=("drl",), sheen=None):
        """reveal(stroke) -> 0..1 (deel van de lijn getekend). Schrijft lijnen 'over' img."""
        if alpha <= 0:
            return img
        s, c = new_layer()
        for st, polys in self.paths:
            if st["name"] in skip:
                continue
            fr = reveal(st)
            if fr <= 0:
                continue
            a = LA[st["w"]]
            c.set_line_width(LW[st["w"]])
            if st["kind"] == "ground":
                x0, x1 = self.cam([(110, 0)], z, C)[0][0], self.cam([(690, 0)], z, C)[0][0]
                g = cairo.LinearGradient(x0, 0, x1, 0)
                for o, aa in ((0, 0), (0.3, a), (0.7, a), (1, 0)):
                    g.add_color_stop_rgba(o, *LINE, aa)
                c.set_source(g)
            else:
                c.set_source_rgba(*LINE, a)
            for P in polys:
                Q = self.cam(P, z, C)
                if fr < 1:
                    tot = G.arclen(Q)[-1]
                    Q = G.sub_path(Q, 0, tot * fr)
                stroke_poly(c, Q, st["closed"])
        # grille-gaas: heel fijn ruitpatroon binnen de grille
        gf = reveal(dict(name="mesh", order=0.12, w="faint"))
        if gf > 0:
            c.save()
            poly(c, [tuple(p) for p in self.cam(self.grille, z, C)])
            c.clip()
            c.set_line_width(0.8)
            c.set_source_rgba(*LINE, 0.085 * gf)
            gy0, gy1 = self.cam([(0, 236), (0, 324)], z, C)[:, 1]
            sp = 7.5 * z
            n = int((W + 2 * (gy1 - gy0)) / sp) + 4
            x00 = C[0] - (n // 2) * sp
            for i in range(n):
                x = x00 + i * sp
                c.move_to(x, gy0); c.line_to(x + 0.55 * (gy1 - gy0), gy1)
                c.move_to(x, gy0); c.line_to(x - 0.55 * (gy1 - gy0), gy1)
            c.stroke()
            c.restore()
        col, a = unpack(s)
        col, a = col * alpha, a * alpha
        img = col + img * (1 - a[..., None])
        if glow > 0:
            img += blur(col, 2.2) * glow
        if sheen is not None and sheen[1] > 0:   # lichtveeg over de lijnen (x-positie, sterkte)
            band = np.exp(-((self.X.xx - sheen[0]) / 55.0) ** 2)[..., None]
            img += (col * 1.4 + blur(col, 3.0) * 1.2) * band * sheen[1]
        return img

    def lamp_light(self, img, z, C, side, sweep, on, bloom=1.0, streak=1.0, level=1.0):
        """Licht van een koplamp (0 = links, 1 = rechts). sweep 0..1 = DRL van binnen naar buiten
        (negatief = uitdoven van buiten naar binnen), on = lens/vulling."""
        if (sweep == 0 and on <= 0) or level <= 0:
            return img
        s, c = new_layer()
        Q = self.cam(self.drl[side], z, C)
        tot = G.arclen(Q)[-1]
        head = None
        if sweep > 0:
            seg = G.sub_path(Q, 0, tot * sweep)
            if sweep < 1:
                head = G.point_at(Q, tot * sweep)
        elif sweep < 0:   # uitdoven: het licht trekt zich terug van buiten naar binnen
            seg = G.sub_path(Q, 0, tot * (1 + sweep))
        else:
            seg = None
        c.set_source_rgb(1, 1, 1)
        c.set_line_width(2.1)
        if seg is not None and len(seg) > 1:
            stroke_poly(c, seg)
        _, m_drl = unpack(s)
        s, c = new_layer()
        if on > 0:
            c.set_source_rgb(1, 1, 1)
            c.set_line_width(1.8)
            stroke_poly(c, self.cam(self.lens[side], z, C), True)
        _, m_ring = unpack(s)
        s, c = new_layer()
        if on > 0:
            poly(c, [tuple(p) for p in self.cam(self.lamps[side], z, C)])
            c.set_source_rgb(1, 1, 1); c.fill()
        _, m_fill = unpack(s)
        m = m_drl + m_ring * on
        if head is not None:
            m += np.exp(-((self.X.xx - head[0]) ** 2 + (self.X.yy - head[1]) ** 2) / 6.0) * 1.6
        core = np.clip(m, 0, 1.6) * level
        m_fill = m_fill * level
        add(img, core, LAMP, 1.0)
        add(img, blur(core, 2.0), LAMP, 0.9)
        add(img, blur(core, 7.0), LAMP, 1.1 * bloom)
        add(img, blur(core, 24.0), LAMP, 1.2 * bloom)
        add(img, blur(m_fill, 3.0), LAMP, 0.20 * on)
        if streak > 0:   # anamorfe lichtstreep (horizontaal)
            k = cv2.GaussianBlur(core, (0, 0), sigmaX=70, sigmaY=0.9)
            add(img, k, STREAK, 3.2 * streak * on)
        return img


def glow_blob(X, cx, cy, sx, sy, color, gain):
    if gain <= 0:
        return 0
    g = np.exp(-(((X.xx - cx) / sx) ** 2 + ((X.yy - cy) / sy) ** 2))
    return g[..., None] * color * gain


def k1_boot(X, K, t, T):
    if t <= 0.30:
        return X.plate.copy()
    # achtergrond: vignet+reflectie weg, B2-home-achtergrond erin
    bgk = 1 - smooth(t, 0.30, 1.15)
    hbk = smooth(t, 0.55, 1.45)
    e = ease_io(t, 0.50, 2.35)
    z = math.exp(lerp(math.log(Z0), math.log(Z1), e))
    C = (lerp(EMB_PLATE[0], C1[0], e), lerp(EMB_PLATE[1], C1[1], e))
    img = X.hb * hbk + plate_base(X, 0.0, bgk)

    def reveal(st):
        ts = 0.85 + st["order"] * 1.25
        return ease_out(t, ts, ts + 0.75)
    car_out = 1 - smooth(t, 3.35, 4.05)
    sh = (lerp(80, 720, lin(t, 2.42, 2.95)), math.sin(math.pi * lin(t, 2.42, 2.95)) * 0.9)
    img = K.lines(img, z, C, reveal, alpha=car_out, sheen=sh)
    # embleem: echt chroom, geschaald (schaal = z/Z0); licht op in de lamp-flits
    ch, al = X.chrome_at(z / Z0, C)
    emb = 1 - smooth(t, 3.30, 3.95)
    img = ch * emb + img * (1 - al[..., None] * emb)
    flash = math.exp(-((t - 2.92) / 0.10) ** 2)
    if flash > 0.01:
        img += ch * 0.6 * flash * emb
    # koplampen: lichtveeg langs de DRL (binnen -> buiten), dan lens + vulling + bloom
    for side, t0 in ((0, 2.45), (1, 2.53)):
        sweep = ease_io(t, t0, t0 + 0.42)
        on = smooth(t, t0 + 0.30, t0 + 0.50)
        off = smooth(t, 3.30, 3.80) if side == 0 else smooth(t, 3.55, 4.10)
        img = K.lamp_light(img, z, C, side, sweep, on, bloom=1.0, streak=1 + 0.6 * flash,
                           level=1 - off)
    # bundel van de rechterlamp -> gloed van HomeBg (650, 185)
    lc = K.cam([(CAR.LENS_C[0], CAR.LENS_C[1])], Z1, C1)[0]
    lc = (2 * CAR.CX - CAR.LENS_C[0], CAR.LENS_C[1])
    lc = K.cam([lc], Z1, C1)[0]
    m = smooth(t, 3.15, 4.55)
    a = math.sin(math.pi * clamp((t - 3.05) / 1.6)) ** 1.5
    img += glow_blob(X, lerp(lc[0], 650, m), lerp(lc[1], 185, m), lerp(30, 230, m), lerp(18, 170, m),
                     LAMP * 0.6 + np.array([0.02, 0.03, 0.06], np.float32), 0.42 * a)
    img += glow_blob(X, lc[0], lc[1], 90, 34, LAMP, 0.25 * on * (1 - smooth(t, 3.3, 4.0)))
    # laatste 0,35 s: exact HomeBg
    k = smooth(t, 4.30, 4.62)
    return img * (1 - k) + X.hb * k


def k1_shutdown(X, K, t, T):
    if t <= 0.0:
        return X.hb.copy()
    hbk = 1 - smooth(t, 1.35, 2.55)
    zi = smooth(t, 0.0, 2.9)
    z = Z1 * lerp(1.0, 0.94, zi)        # camera wijkt licht terug terwijl de auto dooft
    C = (C1[0], lerp(C1[1], 262, zi))
    img = X.hb * hbk

    def reveal(st):
        ts = 0.05 + st["order"] * 0.40
        return ease_out(t, ts, ts + 0.40)
    fade = 1 - smooth(t, 1.55, 2.45)
    img = K.lines(img, z, C, reveal, alpha=fade)
    ch, al = X.chrome_at(z / Z0, C)
    emb = smooth(t, 0.10, 0.45) * (1 - smooth(t, 2.05, 2.70))
    img = ch * emb + img * (1 - al[..., None] * emb)
    # koplampen aan (snel), even branden, dan uit: DRL trekt zich terug van buiten naar binnen
    for side in (0, 1):
        on = smooth(t, 0.15, 0.45)
        if t < 1.15:
            sweep = ease_out(t, 0.12, 0.40)
        else:
            sweep = -ease_io(t, 1.15 + 0.06 * side, 1.55 + 0.06 * side)
            if sweep <= -0.999:
                sweep = 0
        off = smooth(t, 1.15, 1.50)
        after = (1 - smooth(t, 1.40, 1.85))
        img = K.lamp_light(img, z, C, side, sweep, on, bloom=1.0, streak=1.0,
                           level=(1 - off) + 0.25 * off * after)
    # HomeBg-gloed trekt samen in de rechterlamp (spiegel van de opstart)
    lc = K.cam([(2 * CAR.CX - CAR.LENS_C[0], CAR.LENS_C[1])], z, C)[0]
    m = 1 - ease_io(t, 0.0, 0.55)
    a = math.sin(math.pi * clamp(t / 1.1)) ** 1.5
    img += glow_blob(X, lerp(lc[0], 650, m), lerp(lc[1], 185, m), lerp(30, 230, m), lerp(18, 170, m),
                     LAMP * 0.6, 0.30 * a)
    return img


# ================================================================= K3: Kodo-lichtlijnen
HY = 240.0          # horizon (door het embleem)
DX = 372.0          # B2-scheidingslijn

# per lijn: basis-y, S-amplitude, S-middelpunt, S-breedte, bolling over het embleem, start, snelheid
KODO = [
    dict(b=140, a=-48, xc=250, w=190, bu=-30, t0=0.55, v=820, lw=1.0, soft=0.0),
    dict(b=176, a=40, xc=520, w=160, bu=-46, t0=0.78, v=760, lw=2.6, soft=5.0),
    dict(b=208, a=-30, xc=330, w=140, bu=-38, t0=0.62, v=880, lw=1.1, soft=0.0),
    dict(b=246, a=34, xc=470, w=170, bu=-14, t0=0.95, v=800, lw=1.3, soft=0.0),
    dict(b=272, a=-40, xc=380, w=150, bu=36, t0=0.70, v=840, lw=3.2, soft=7.0),
    dict(b=304, a=46, xc=300, w=190, bu=40, t0=1.02, v=760, lw=1.0, soft=0.0),
    dict(b=342, a=-44, xc=560, w=220, bu=26, t0=0.86, v=900, lw=1.2, soft=0.0),
]
XS = np.arange(-60, W + 61, 4, dtype=np.float32)


def kodo_y(L, k, phase=0.0):
    y = (L["b"] + L["a"] * np.tanh((XS - L["xc"] - 40 * phase) / L["w"])
         + L["bu"] * np.exp(-((XS - 400) / 170.0) ** 2))
    return (1 - k) * y + k * HY


def kodo_render(X, lines, color_k=0.0, extra=None):
    """lines: lijst (ys, intensiteit(x)-array, breedte). Geeft (rgb-bijdrage, totale masker)."""
    s, c = new_layer()
    msum = np.zeros((H, W), np.float32)
    rgb_core = np.zeros((H, W, 3), np.float32)
    col = lerp(SILVER, RED, color_k)
    for ln in lines:
        ys, inten, lw = ln[:3]
        soft = ln[3] if len(ln) > 3 else 0.0
        if inten.max() <= 0.003:
            continue
        s, c = new_layer()
        c.set_source_rgb(1, 1, 1)
        c.set_line_width(lw)
        poly(c, list(zip(XS.tolist(), ys.tolist())), close=False)
        c.stroke()
        _, m = unpack(s)
        if soft > 0.3:     # brede, zachte reflectieband
            m = blur(m, soft) * (0.55 + 0.1 * soft)
        prof = np.interp(np.arange(W, dtype=np.float32), XS, inten)
        m = m * prof[None, :]
        msum += m
    hot = lerp(np.array([1, 1, 1], np.float32), np.array([1.0, 0.78, 0.80], np.float32), color_k)
    rgb_core = msum[..., None] * (hot * 0.85 + col * 0.15)
    out = rgb_core.copy()
    out += blur(msum, 1.6)[..., None] * col * 1.0
    out += blur(msum, 6.0)[..., None] * col * (1.0 + 0.9 * color_k)
    out += blur(msum, 22.0)[..., None] * col * (0.9 + 1.0 * color_k)
    return out, msum


def comet(xh, floor, tail=260.0, front=14.0):
    d = xh - XS
    i = np.where(d >= 0, floor + (1 - floor) * np.exp(-d / tail), np.exp(-(d / front) ** 2))
    return np.clip(i, 0, 1.2).astype(np.float32)


def edge_fade(xa=-60.0, xb=W + 60.0, soft=40.0):
    return np.clip((XS - xa) / soft, 0, 1) * np.clip((xb - XS) / soft, 0, 1)


def smear(img, L):
    """Eenzijdige horizontale veeg naar rechts (chroom wordt door de lijnen meegenomen)."""
    L = int(L)
    if L < 2:
        return img
    w = np.exp(-np.arange(L, dtype=np.float32) / (L / 3.0))
    w /= w.sum()
    k = np.zeros((1, 2 * L - 1), np.float32)
    k[0, :L] = w[::-1]        # gewicht op x - j  (anchor in het midden)
    return cv2.filter2D(img, -1, k, anchor=(L - 1, 0), borderType=cv2.BORDER_CONSTANT)


GX, GY = 640.0, 172.0   # gloed van HomeBg.png (helderste punt ~631,164; zacht, blauwgrijs)
GLOW = np.array([0.30, 0.36, 0.46], np.float32)


def line_mask(ks, phase):
    """Geometrisch masker van de Kodo-lijnen (constante sterkte), voor het oplossen van het chroom."""
    s, c = new_layer()
    c.set_source_rgb(1, 1, 1)
    c.set_line_width(1.6)
    for L, k in zip(KODO, ks):
        poly(c, list(zip(XS.tolist(), kodo_y(L, k, phase).tolist())), close=False)
        c.stroke()
    _, m = unpack(s)
    return np.clip(blur(m, 2.2) * 3.2, 0, 1)


def motion_trail(img, L):
    """Bewegingsonscherpte voor een object dat naar rechts beweegt: staart naar links,
    gladde (exponentiele) kern, scherpe kop. Geen per-rij verschuiving -> geen spookbeelden."""
    L = int(L)
    if L < 2:
        return img
    j = np.arange(L, dtype=np.float32)
    w = np.exp(-j / (L / 3.5))
    w /= w.sum()
    k = np.zeros((1, 2 * L - 1), np.float32)
    k[0, L - 1:] = w          # out(x) = sum w_j * src(x + j)
    return cv2.filter2D(img, -1, k, anchor=(L - 1, 0), borderType=cv2.BORDER_CONSTANT)


def chrome_dissolve(X, t, ks):
    """Chroom versnelt met de lijnen mee naar rechts, wordt uitgerekt tot horizontale strepen en lost
    op in de lijnen. Geeft (premult rgb, alpha)."""
    if t < 1.40:
        return X.chrome, X.alpha
    pos = lambda tt: 560.0 * ease_in(tt, 1.40, 2.55)
    D = pos(t)
    v = D - pos(t - 1.0 / FPS)                       # px per frame
    sq = 1 - 0.45 * smooth(t, 1.55, 2.45)            # verticaal afplatten naar de horizon
    M = np.float32([[1, 0, D], [0, sq, HY - sq * HY]])
    ch = cv2.warpAffine(X.chrome, M, (W, H), flags=cv2.INTER_LINEAR, borderValue=0)
    al = cv2.warpAffine(X.alpha, M, (W, H), flags=cv2.INTER_LINEAR, borderValue=0)
    Lb = min(1 + 6.0 * v, 460)                        # ruime "sluitertijd": strak uitgerekte strepen
    if Lb > 2:
        ch = motion_trail(ch, Lb)
        al = motion_trail(al, Lb)
        # energie blijft, maar de strepen zelf mogen iets helderder (chroom-glans)
        g = 1 + 0.35 * clamp(Lb / 60)
        ch = ch * g
    # oplossen in de lijnen: buiten de lijnen dooft het chroom eerst
    m = smooth(t, 1.80, 2.30)
    if m > 0:
        lm = line_mask(ks, t)
        keep = (1 - m) + m * lm
        ch, al = ch * keep[..., None], al * keep
    fade = 1 - smooth(t, 2.20, 2.70)
    return ch * fade, np.clip(al * fade, 0, 1)


def spark(X, x, y, a, col_k=0.0):
    """Rode vonk met anamorfe streep; col_k 0 = B2-rood, 1 = gloedtint."""
    if a <= 0.002:
        return 0
    col = lerp(RED, GLOW, col_k)
    hot = lerp(np.array([1, 0.85, 0.85], np.float32), GLOW * 1.6, col_k)
    out = glow_blob(X, x, y, 4.5, 4.5, hot, 1.2 * a)
    out = out + glow_blob(X, x, y, 15, 13, col, 1.3 * a)
    out = out + glow_blob(X, x, y, 70, 46, col, 0.40 * a)
    out = out + glow_blob(X, x, y, 160, 3.2, col, 0.55 * a)       # anamorfe streep
    return out


def k3_boot(X, t, T):
    if t <= 0.30:
        return X.plate.copy()
    bgk = 1 - smooth(t, 0.30, 1.30)
    img = plate_base(X, 0.0, bgk)
    lines, ks = [], []
    for i, L in enumerate(KODO):
        st = abs(i - 3) * 0.07
        k = ease_io(t, 2.20 + st, 3.15 + st)
        ks.append(k)
        xh = -80 + L["v"] * (t - L["t0"])
        mod = 0.55 + 0.45 * np.sin(XS / 120.0 + i * 1.7 + t * 1.3)
        inten = (comet(xh, 0.30) * lerp(mod, 1.0, 0.3) * (1 - k) + k * 1.0) * lerp(1.0, 0.24, k)
        if t < L["t0"]:
            inten = inten * 0
        lines.append((kodo_y(L, k, phase=t), inten, lerp(L["lw"], 1.3, k), L["soft"] * (1 - k)))
    red = smooth(t, 2.55, 3.25)
    # horizon trekt samen naar de gloed van HomeBg (x = 640), links reist verder dan rechts
    ce = ease_in(t, 3.35, 4.00)
    if ce > 0:
        xa, xb = lerp(-60, GX, ce), lerp(W + 60, GX, ce)
        ef = edge_fade(xa, xb, soft=lerp(40, 8, ce))
        lines = [(ln[0], ln[1] * ef * (1 + 1.2 * ce)) + tuple(ln[2:]) for ln in lines]
    ldim = 1 - smooth(t, 3.88, 4.08)
    lines = [(ln[0], ln[1] * ldim) + tuple(ln[2:]) for ln in lines]
    light, msum = kodo_render(X, lines, red)
    # chroom: glans van passerende lijnen, dan meegenomen en opgelost in de lijnen
    ch, al = chrome_dissolve(X, t, ks)
    img = ch + img * (1 - al[..., None])
    q = smooth(t, 1.35, 2.20)
    spec = blur(msum, 4.0) * X.alpha * np.clip(X.lum * 1.8, 0, 1) ** 1.3
    img += spec[..., None] * 1.6 * (1 - q)
    img += light
    # vonk op het samentrekpunt: stijgt naar de gloed, verkleurt naar de gloedtint en dooft erin
    a = math.sin(math.pi * clamp((t - 3.78) / 0.40)) if t < 3.98 else 1.0
    a *= 1 - smooth(t, 4.05, 4.55)
    u = ease_io(t, 3.95, 4.50)
    img += spark(X, GX, lerp(HY, GY, u), a * lerp(1.0, 0.55, u), col_k=smooth(t, 4.00, 4.45))
    # HomeBg komt op vanuit de gloed (eerst rond de vonk, dan overal)
    hbk = smooth(t, 3.55, 4.45)
    loc = np.exp(-(((X.xx - GX) / 260.0) ** 2 + ((X.yy - GY) / 200.0) ** 2))
    hm = np.clip(hbk * (0.55 + 0.45 * loc) + smooth(t, 4.25, 4.55), 0, 1)
    img = img + X.hb * hm[..., None]
    k = smooth(t, 4.45, 4.70)
    return img * (1 - k) + X.hb * k


def k3_shutdown(X, t, T):
    if t <= 0.0:
        return X.hb.copy()
    # HomeBg dooft (rand eerst), gloed trekt samen in een rode vonk die zakt naar de horizon
    e = smooth(t, 0.04, 0.60)
    loc = np.exp(-(((X.xx - GX) / 260.0) ** 2 + ((X.yy - GY) / 200.0) ** 2))
    hm = np.clip(1 - e * (1.6 - 0.9 * loc), 0, 1) * (1 - smooth(t, 0.50, 0.80))
    img = X.hb * hm[..., None]
    u = 1 - ease_io(t, 0.05, 0.50)
    a = smooth(t, 0.05, 0.35) * (1 - smooth(t, 0.55, 0.80))
    img += spark(X, GX, lerp(HY, GY, u), a * lerp(1.0, 0.55, u), col_k=1 - smooth(t, 0.10, 0.40))
    # horizon groeit uit de vonk (0,45-0,90), splitst in Kodo-lijnen (0,85-1,50),
    # die zich terugtrekken naar links (1,40-2,60), gestaffeld
    ge = ease_out(t, 0.42, 0.90)
    lines = []
    for i, L in enumerate(KODO):
        st = abs(i - 3) * 0.06
        k = 1 - ease_io(t, 0.85 + st, 1.50 + st)
        ef = edge_fade(lerp(GX, -60, ge), lerp(GX, W + 60, ge), soft=lerp(8, 40, ge)) if ge < 1 else 1.0
        r0 = 1.40 + i * 0.11
        xh = lerp(W + 80, -120, ease_in(t, r0, r0 + 0.95))
        mod = 0.55 + 0.45 * np.sin(XS / 120.0 + i * 1.7 - t * 1.3)
        inten = (comet(xh, 0.30, tail=200) * lerp(mod, 1.0, 0.3) * (1 - k) + k * 1.0) * lerp(1.0, 0.24, k)
        inten = inten * ef * (1 if t > 0.42 else 0)
        lines.append((kodo_y(L, k, phase=1.4 - t), inten, lerp(L["lw"], 1.3, k), L["soft"] * (1 - k)))
    red = 1 - smooth(t, 0.95, 1.55)
    light, _ = kodo_render(X, lines, red)
    img += light * (1 - smooth(t, 2.35, 2.85))
    return img


# ================================================================= uitvoer
# ================================================================= K3-opstartlus (LoopK3.ivf)
# splashplayer -l herhaalt het HELE bestand; er is geen "intro eenmalig". Daarom een lang bestand:
# houdbeeld (de echte fabriekslus newLoopLogo, spinner draait door) + K3-intro tot HomeBg met B2-spinner,
# daarna N identieke cycli van 4 s (naadloos; elk moment is een zachte overgang naar de UI).
# 30 fps zoals newLoopLogo.ivf (60 fr = 2 s), zodat de wissel van speler niet in tempo verspringt.
LOOP_FPS = 30
LOOP_HOLD = 0.40                 # s fabrieksbeeld voor de K3-intro begint
LOOP_SHIFT = LOOP_HOLD - 0.30    # k3_boot houdt zelf al 0,30 s het fabrieksframe vast
LOOP_CYC_S = 4.0
LOOP_NCYC = 10                   # totaal ~44,8 s: langer dan het langst gemeten zichtbare venster
STOCK = os.environ.get("MZD_STOCK", os.path.join(HERE, "..", "stock"))
NLL = os.path.join(STOCK, "v74/jci/resources/newLoopLogo.ivf")   # from YOUR OWN CMU dump
NLL_F0 = os.path.join(STOCK, "splash/newLoopLogo-f0.png")   # decoded frame 0 of your own newLoopLogo.ivf
# cycluslijn: een zachte Kodo-lijn die als komeet onder de gloed door strijkt
CYC_LINE = dict(b=226, a=-22, xc=430, w=260, bu=-26, t0=0.0, v=0, lw=1.1, soft=0.0)
SPIN = (400.0, 426.0, 12.0)      # B2-spinner: plek van de fabrieksspinner (onder het embleem), straal
SPIN_TPS = 1.0                   # omwentelingen per s (4 per cyclus -> periodiek)


def loop_geom():
    intro_n = int(round((4.70 + LOOP_SHIFT) * LOOP_FPS)) + 1     # laatste introframe = cyclusbegin
    cyc_n = int(round(LOOP_CYC_S * LOOP_FPS))
    return intro_n, cyc_n, intro_n - 1


def load_factory(path=NLL):
    """Alle frames van de fabriekslus (RGB float), voor het houdbeeld en de achtergrond van de intro."""
    tmp = os.path.join(HERE, "work", "nll-dec")
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    subprocess.run(["ffmpeg", "-loglevel", "error", "-i", path, os.path.join(tmp, "n_%03d.png")], check=True)
    fs = sorted(os.listdir(tmp))
    return [cv2.imread(os.path.join(tmp, f))[..., ::-1].astype(np.float32) / 255 for f in fs]


def b2_spinner(X, t_rel, a):
    """Fijne B2-spinner: vage ring + komeetboog (zilver) met een klein rood kopje. Hoek 0 op t_rel = 0."""
    if a <= 0.002:
        return 0
    cx, cy, r = SPIN
    s, c = new_layer()
    c.set_line_width(1.2)
    c.set_source_rgba(1, 1, 1, 0.13)
    c.arc(cx, cy, r, 0, 2 * math.pi)
    c.stroke()
    head = -math.pi / 2 + 2 * math.pi * SPIN_TPS * t_rel
    n, span = 28, math.radians(150)
    c.set_line_width(1.5)
    for k in range(n):                       # staart: aflopende dekking
        a0 = head - span * (k + 1) / n
        a1 = head - span * k / n
        c.set_source_rgba(1, 1, 1, 0.80 * (1 - k / n) ** 1.6)
        c.arc(cx, cy, r, a0, a1)
        c.stroke()
    _, m = unpack(s)
    out = m[..., None] * LINE + blur(m, 3.0)[..., None] * SILVER * 0.35
    hx, hy = cx + r * math.cos(head), cy + r * math.sin(head)
    out = out + glow_blob(X, hx, hy, 1.4, 1.4, np.array([1, 0.75, 0.78], np.float32), 0.55)
    out = out + glow_blob(X, hx, hy, 4.0, 4.0, RED, 0.45)
    return out * a


def k3_cycle(X, p):
    """p in [0,1): fase in de cyclus, periodiek. p = 0: HomeBg + spinner (hoek 0)."""
    img = X.hb.copy()
    loc = np.exp(-(((X.xx - GX) / 260.0) ** 2 + ((X.yy - GY) / 190.0) ** 2))
    br = math.sin(math.pi * p) ** 2           # ademende gloed (multiplicatief), 0 op p = 0
    img = img * (1 + 0.16 * br * loc)[..., None]
    u = clamp((p - 0.08) / 0.78)              # zachte lichtlijn, nul aan beide randen
    env = math.sin(math.pi * u) ** 2
    if env > 0.002:
        xh = lerp(-120, W + 260, ease_io(u, 0, 1))
        mod = 0.65 + 0.35 * np.sin(XS / 140.0 + 6.2832 * p)
        inten = comet(xh, 0.0, tail=300, front=40) * mod * env * 0.42
        ys = kodo_y(CYC_LINE, 0.0, phase=0.0) + 6 * math.sin(2 * math.pi * p)
        light, _ = kodo_render(X, [(ys, inten.astype(np.float32), 1.1, 0.0)], color_k=0.12)
        img += light * (0.45 + 0.55 * loc)[..., None]
    return img + b2_spinner(X, p * LOOP_CYC_S, 1.0)


def loop_frame(X, fac, i):
    """Frame i van LoopK3. fac = frames van de fabriekslus (achtergrond van houdbeeld en intro)."""
    intro_n, cyc_n, c0 = loop_geom()
    if i < int(round(LOOP_HOLD * LOOP_FPS)):
        return fac[i % len(fac)].copy()                          # exact de fabriekslus
    if i < c0:
        X.plate = fac[i % len(fac)]                              # spinner/glans lopen door tot ze vervagen
        X.chrome = X.plate * X.alpha[..., None]
        X.lum = X.plate.mean(2)
        t = i / LOOP_FPS - LOOP_SHIFT
        img = k3_boot(X, t, 5.0)
        # B2-spinner komt op terwijl HomeBg verschijnt; hoek loopt al mee zodat hij op c0 op 0 staat
        return img + b2_spinner(X, (i - c0) / LOOP_FPS, smooth(t, 4.05, 4.70))
    return k3_cycle(X, ((i - c0) % cyc_n) / cyc_n)


def render_loop(a):
    global FPS
    FPS = LOOP_FPS                                               # chrome_dissolve rekent per frame
    X = Res(a.start or NLL_F0)
    fac = load_factory(a.factory)
    print(f"fabriekslus: {len(fac)} frames; frame 0 vs beginbeeld gem "
          f"{np.abs(fac[0] - X.plate).mean() * 255:.2f}/255; beginbeeld vs ref/plate.png gem "
          f"{np.abs(X.plate - cv2.imread(os.path.join(STOCK, 'splash/plate.png'))[..., ::-1] / 255.0).mean() * 255:.2f}/255")
    intro_n, cyc_n, c0 = loop_geom()
    fdir = os.path.join(HERE, "frames", "K3-loop")
    shutil.rmtree(fdir, ignore_errors=True)
    os.makedirs(fdir)
    total = c0 + LOOP_NCYC * cyc_n              # bestand eindigt vlak voor een cyclusbegin
    for i in range(c0 + cyc_n):
        cv2.imwrite(os.path.join(fdir, f"f_{i:04d}.png"), to_bgr(loop_frame(X, fac, i)),
                    [cv2.IMWRITE_PNG_COMPRESSION, 3])
    for i in range(c0 + cyc_n, total):          # cycli hergebruiken (hardlinks)
        os.link(os.path.join(fdir, f"f_{c0 + (i - c0) % cyc_n:04d}.png"), os.path.join(fdir, f"f_{i:04d}.png"))
    rd = lambda k: cv2.imread(os.path.join(fdir, f"f_{k:04d}.png")).astype(np.float32)
    f0, fl = rd(c0), rd(c0 + cyc_n - 1)
    steps = [np.abs(rd(c0 + k + 1) - rd(c0 + k)).mean() for k in range(cyc_n - 1)]
    wrap = np.abs(rd(c0) - rd(c0 + cyc_n - 1)).mean()
    print(f"{total} frames ({total / LOOP_FPS:.2f} s @ {LOOP_FPS} fps) -> {fdir}; intro {intro_n} fr, "
          f"cyclus {cyc_n} fr x {LOOP_NCYC}")
    print(f"naad cyclus (laatste -> eerste) gem {wrap:.3f}; stap binnen cyclus gem {np.mean(steps):.3f} "
          f"max {max(steps):.3f}; intro-eind -> cyclusbegin {np.abs(rd(c0) - rd(c0 - 1)).mean():.3f}; "
          f"cyclusbegin vs HomeBg gem {np.abs(f0 - to_bgr(X.hb).astype(np.float32)).mean():.3f} (spinner); "
          f"frame 0 vs fabrieksframe 0 max {np.abs(rd(0) - to_bgr(fac[0]).astype(np.float32)).max():.0f}")
    return fdir, total


SB_LOOP = [(0.0, "factory loop (newLoopLogo f0)"), (0.40, "end of hold frame"), (1.00, "light lines through the chrome"),
           (2.00, "chroom rekt uit, lost op"), (2.80, "lijnen buigen naar horizon"), (3.40, "rode horizonlijn"),
           (4.00, "vonk op x 640"), (4.40, "vonk dooft, B2-spinner op"), (4.80, "HomeBg + spinner = cyclusbegin"),
           (5.40, "gloed begint te ademen"), (6.20, "lijn onder de gloed"), (6.80, "gloed op zijn helderst"),
           (7.60, "lijn vervaagt rechts"), (8.40, "gloed zakt terug"), (8.77, "laatste cyclusframe, naad 0,01")]


def storyboard_loop():
    tw, th, pad, lab, cols = 384, 230, 14, 30, 5
    intro_n, cyc_n, c0 = loop_geom()
    rows = math.ceil(len(SB_LOOP) / cols)
    title_h = 64
    Wd = cols * tw + (cols + 1) * pad
    sheet = Image.new("RGB", (Wd, title_h + rows * (th + lab + pad) + pad), (10, 11, 13))
    d = ImageDraw.Draw(sheet)
    d.text((pad, 14), "K3  Opstartlus LoopK3.ivf", font=font(30), fill=(242, 243, 245))
    d.text((Wd - pad - 660, 24), f"intro {intro_n} fr + {LOOP_NCYC} x cyclus {cyc_n} fr  -  {LOOP_FPS} fps  -  800x480",
           font=font(18), fill=(154, 161, 170))
    d.line([(pad, title_h - 6), (pad + 60, title_h - 6)], fill=(200, 16, 46), width=3)
    for n, (t, txt) in enumerate(SB_LOOP):
        r, c = divmod(n, cols)
        x, y = pad + c * (tw + pad), title_h + r * (th + lab + pad)
        i = min(int(round(t * LOOP_FPS)), c0 + cyc_n - 1)
        im = Image.open(os.path.join(HERE, "frames", "K3-loop", f"f_{i:04d}.png")).convert("RGB")
        boost = i >= c0           # cyclusbeelden zijn zeer donker/subtiel: 2,5x opgehelderd
        if boost:
            im = Image.fromarray(np.clip(np.asarray(im, np.float32) * 2.5, 0, 255).astype(np.uint8))
        sheet.paste(im.resize((tw, th), Image.LANCZOS), (x, y))
        d.rectangle([x, y, x + tw - 1, y + th - 1], outline=(40, 43, 48))
        d.text((x, y + th + 5), f"{'CYCLUS' if boost else 'INTRO'} {t:4.2f} s".replace(".", ","), font=font(15),
               fill=(200, 16, 46) if boost else (154, 161, 170))
        d.text((x + 128, y + th + 5), txt, font=font(15), fill=(220, 222, 226))
    d.text((Wd - pad - 330, title_h + rows * (th + lab + pad) - 8), "cyclusbeelden x2,5 opgehelderd",
           font=font(13), fill=(120, 126, 134))
    out = os.path.join(HERE, "stills", "sb-loop.jpg")
    sheet.save(out, quality=90)
    return out


def encode_loop_ivf(fdir):
    """VP8/IVF zoals newLoopLogo.ivf: tijdbasis 1/30 (header rate 30, scale 1), echte framecount, unused 0."""
    out = os.path.join(HERE, "out", "LoopK3.ivf")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(LOOP_FPS),
                    "-i", os.path.join(fdir, "f_%04d.png"), "-pix_fmt", "yuv420p", "-c:v", "libvpx",
                    "-crf", "12", "-b:v", "400k", "-g", str(loop_geom()[1]), "-an", "-f", "ivf", out], check=True)
    n = len(os.listdir(fdir))
    with open(out, "r+b") as f:
        hdr = bytearray(f.read(32))
        hdr[16:24] = (LOOP_FPS).to_bytes(4, "little") + (1).to_bytes(4, "little")
        hdr[24:32] = n.to_bytes(4, "little") + bytes(4)
        f.seek(0)
        f.write(hdr)
    return out


def to_bgr(img):
    return (np.clip(img, 0, 1)[..., ::-1] * 255 + 0.5).astype(np.uint8)


def make_renderer(concept, kind):
    X = Res()
    K = Car(X) if concept == 1 else None
    T = (120 if kind == "boot" else 71) / FPS
    fn = {(1, "boot"): lambda t: k1_boot(X, K, t, T), (1, "shutdown"): lambda t: k1_shutdown(X, K, t, T),
          (3, "boot"): lambda t: k3_boot(X, t, T), (3, "shutdown"): lambda t: k3_shutdown(X, t, T)}
    return X, fn[(concept, kind)]


def font(size):
    try:
        return ImageFont.truetype(FONT, size)
    except OSError:
        return ImageFont.truetype("DejaVuSans.ttf", size)


SB_KEYS = {
    1: dict(boot=[(0.0, "fabrieksframe (= LoopLogo)"), (0.75, "vignet weg, B2-achtergrond op"),
                  (1.25, "camera trekt terug: grille"), (1.75, "auto tekent zich in lijnen"),
                  (2.30, "BP-front compleet"), (2.65, "lichtveeg langs de DRL"),
                  (2.95, "koplampen aan"), (3.50, "bundel rechts zwelt aan"),
                  (4.00, "gloed schuift naar B2-gloed"), (4.96, "eind = HomeBg")],
            shutdown=[(0.0, "start = HomeBg"), (0.50, "auto + lampen aan"),
                      (1.40, "lampen gaan uit"), (2.10, "auto dooft"), (2.96, "zwart")]),
    3: dict(boot=[(0.0, "fabrieksframe (= LoopLogo)"), (0.90, "eerste lichtlijn door het chroom"),
                  (1.50, "lijnen strijken over het chroom"), (1.92, "chroom versnelt mee, rekt uit"),
                  (2.12, "lost op in de lijnen"), (2.70, "lijnen buigen naar de horizon"),
                  (3.30, "rode horizonlijn"), (3.90, "samentrekken in een vonk"),
                  (4.25, "vonk dooft in de B2-gloed"), (4.96, "eind = kale HomeBg")],
            shutdown=[(0.0, "start = kale HomeBg"), (0.40, "gloed trekt samen in vonk"),
                      (0.75, "horizon groeit uit de vonk"), (1.50, "splitst in lichtlijnen"),
                      (2.96, "zwart")]),
}


def frame_at(concept, kind, t):
    p = os.path.join(HERE, "frames", f"K{concept}-{kind}", f"f_{min(int(round(t * FPS)), (120 if kind == 'boot' else 71) - 1):04d}.png")
    return Image.open(p).convert("RGB")


def storyboard(concept):
    tw, th, pad, lab = 384, 230, 14, 30
    items = [("OPSTART", "boot", t, s) for t, s in SB_KEYS[concept]["boot"]] + \
            [("UITZET", "shutdown", t, s) for t, s in SB_KEYS[concept]["shutdown"]]
    cols = 5
    rows = math.ceil(len(items) / cols)
    title_h = 64
    Wd = cols * tw + (cols + 1) * pad
    Hd = title_h + rows * (th + lab + pad) + pad
    sheet = Image.new("RGB", (Wd, Hd), (10, 11, 13))
    d = ImageDraw.Draw(sheet)
    name = {1: "K1  Koplampen aan, de UI in", 3: "K3  Kodo-lichtlijnen (definitief)"}[concept]
    d.text((pad, 14), name, font=font(30), fill=(242, 243, 245))
    d.text((Wd - pad - 520, 24), "TranLogo 120 fr / ExitLogo 71 fr  -  24 fps  -  800x480",
           font=font(18), fill=(154, 161, 170))
    d.line([(pad, title_h - 6), (pad + 60, title_h - 6)], fill=(200, 16, 46), width=3)
    for n, (grp, kind, t, txt) in enumerate(items):
        r, c = divmod(n, cols)
        x = pad + c * (tw + pad)
        y = title_h + r * (th + lab + pad)
        im = frame_at(concept, kind, t).resize((tw, th), Image.LANCZOS)
        sheet.paste(im, (x, y))
        d.rectangle([x, y, x + tw - 1, y + th - 1], outline=(40, 43, 48))
        col = (200, 16, 46) if grp == "UITZET" else (154, 161, 170)
        d.text((x, y + th + 5), f"{grp} {t:4.2f} s".replace(".", ","), font=font(15), fill=col)
        d.text((x + 128, y + th + 5), txt, font=font(15), fill=(220, 222, 226))
    out = os.path.join(HERE, "stills", f"sb-{concept}.jpg")
    sheet.save(out, quality=90)
    return out


def compare(concept):
    last = frame_at(concept, "boot", 4.96)
    shot = Image.open(SHOT_B2).convert("RGB")
    pad, lab = 16, 44
    sheet = Image.new("RGB", (800 * 2 + pad * 3, 480 + lab + pad * 2 + 40), (10, 11, 13))
    d = ImageDraw.Draw(sheet)
    sheet.paste(last, (pad, lab + pad))
    sheet.paste(shot, (800 + 2 * pad, lab + pad))
    d.text((pad, 14), f"K{concept}: laatste frame TranLogo (119)", font=font(22), fill=(242, 243, 245))
    d.text((800 + 2 * pad, 14), "echte B2-home (screenshot 2026-12-03)", font=font(22), fill=(242, 243, 245))
    a = np.asarray(last, np.float32)
    b = np.asarray(Image.open(os.path.join(B2, "HomeBg.png")).convert("RGB"), np.float32)
    note = (f"verschil met HomeBg.png: gem. {np.abs(a - b).mean():.2f}/255"
            + "  (exact; past onder elk startscherm: Home, radio, AA, nav)")
    d.text((pad, lab + pad + 480 + 10), note, font=font(17), fill=(154, 161, 170))
    out = os.path.join(HERE, "stills", f"eind-vs-b2-{concept}.jpg")
    sheet.save(out, quality=92)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--concept", type=int, choices=[1, 3], default=1)
    ap.add_argument("--kind", choices=["boot", "shutdown"], default="boot")
    ap.add_argument("--still", type=float, nargs="*", default=None, help="losse frames op t (s) -> work/k/")
    ap.add_argument("--preview", action="store_true")
    ap.add_argument("--ivf", action="store_true", help="VP8/IVF naar out/K<n>-TranLogo.ivf / -ExitLogo.ivf")
    ap.add_argument("--gif-width", type=int, default=400)
    ap.add_argument("--gif-fps", type=int, default=12)
    ap.add_argument("--sheets", action="store_true", help="storyboard + eindframe-vergelijking")
    ap.add_argument("--loop", action="store_true", help="K3-opstartlus -> frames/K3-loop/ (+ --ivf: out/LoopK3.ivf)")
    ap.add_argument("--start", default=None, help="beginbeeld voor --loop (standaard newLoopLogo-f0.png)")
    ap.add_argument("--factory", default=NLL, help="fabriekslus voor houdbeeld/intro-achtergrond (newLoopLogo.ivf)")
    a = ap.parse_args()
    if a.loop:
        if a.still:
            global FPS
            FPS = LOOP_FPS
            X = Res(a.start or NLL_F0)
            fac = load_factory(a.factory)
            os.makedirs(os.path.join(HERE, "work", "k"), exist_ok=True)
            for t in a.still:
                p = os.path.join(HERE, "work", "k", f"K3-loop-{t:.2f}.png")
                cv2.imwrite(p, to_bgr(loop_frame(X, fac, int(round(t * LOOP_FPS))))); print(p)
            return
        fdir, total = render_loop(a)
        print(storyboard_loop())
        if a.preview:
            os.makedirs(os.path.join(HERE, "preview"), exist_ok=True)
            mp4 = os.path.join(HERE, "preview", "K3-loop.mp4")
            subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(LOOP_FPS),
                            "-i", os.path.join(fdir, "f_%04d.png"), "-t", "15", "-c:v", "libx264",
                            "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
                            mp4], check=True)
            print(mp4, os.path.getsize(mp4) // 1024, "KB")
        if a.ivf:
            p = encode_loop_ivf(fdir)
            print(p, os.path.getsize(p) // 1024, "KB")
        return
    if a.sheets:
        print(storyboard(a.concept)); print(compare(a.concept))
        return
    X, fn = make_renderer(a.concept, a.kind)
    if a.still:
        os.makedirs(os.path.join(HERE, "work", "k"), exist_ok=True)
        for t in a.still:
            p = os.path.join(HERE, "work", "k", f"K{a.concept}-{a.kind}-{t:.2f}.png")
            cv2.imwrite(p, to_bgr(fn(t))); print(p)
        return
    n = 120 if a.kind == "boot" else 71
    name = f"K{a.concept}-{a.kind}"
    fdir = os.path.join(HERE, "frames", name)
    shutil.rmtree(fdir, ignore_errors=True)
    os.makedirs(fdir)
    for i in range(n):
        if a.kind == "boot" and i == 0:
            img = to_bgr(X.plate)                         # exact het fabrieksframe
        elif a.kind == "boot" and i == n - 1:
            img = to_bgr(X.hb)                            # exact wat B2 tekent (kale HomeBg)
        elif a.kind == "shutdown" and i == n - 1:
            img = np.zeros((H, W, 3), np.uint8)
        else:
            img = to_bgr(fn(i / FPS))
        cv2.imwrite(os.path.join(fdir, f"f_{i:04d}.png"), img, [cv2.IMWRITE_PNG_COMPRESSION, 3])
    print(f"{n} frames -> {fdir}")
    if a.preview:
        for p in R.encode(fdir, name, FPS, a.gif_fps, a.gif_width):
            print(p, os.path.getsize(p) // 1024, "KB")
    if a.ivf:
        # K3 is definitief (2026-12-04): schrijft out/TranLogo.ivf / out/ExitLogo.ivf; K1 met prefix
        base = "TranLogo.ivf" if a.kind == "boot" else "ExitLogo.ivf"
        p = R.encode_ivf(fdir, a.kind, FPS, out_name=base if a.concept == 3 else f"K{a.concept}-" + base)
        print(p, os.path.getsize(p) // 1024, "KB")


if __name__ == "__main__":
    main()
