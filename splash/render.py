#!/usr/bin/env python3
"""Splash-renderer (opstart/uitzet) voor de Mazda Connect CMU, 800x480, 24 fps.

Gebruik (vanuit workspace):
  nice timeout 900 tools/rawenv/bin/python projects/mazda-mzd/splash/render.py \
      --variant A --kind boot [--frames 120] [--preview] [--ivf]

Variant A (chosen, v2) starts on the real pixels of the factory emblem (splash/plate.png from
TranLogo.ivf, zie trace_logo.py) en tekent daarna de platte lijn die uit dat silhouet is gemeten.
Master = PNG-sequentie in splash/frames/<variant>-<kind>/ (niet in git).
Preview = splash/preview/<variant>-<kind>.mp4 (h264) + .gif.  --ivf = splash/out/TranLogo.ivf /
ExitLogo.ivf (VP8, IVF, 800x480, 24 fps, geen audio).
B (licht-sweep) en C (morph) zijn de afgevallen v1-alternatieven met het zelfgetekende logo.
"""
import argparse
import math
import os
import shutil
import subprocess
import sys

try:
    import cairo
except ImportError:  # venv tools/rawenv heeft geen pycairo; Debian python3-cairo bijladen
    sys.path.append("/usr/lib/python3/dist-packages")
    import cairo
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import geom as G  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
FONT = os.path.join(HERE, "..", "ui-oemplus-inject-v2.0", "harness", "root-inject",
                    "_harness_fonts", "Tipperary.ttf")


# ---------------------------------------------------------------- easing / tijd
def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def lin(t, a, b):
    return clamp((t - a) / (b - a)) if b > a else float(t >= a)


def smooth(t, a, b):
    x = lin(t, a, b)
    return x * x * (3 - 2 * x)


def ease_out(t, a, b):
    x = lin(t, a, b)
    return 1 - (1 - x) ** 3


def ease_io(t, a, b):
    x = lin(t, a, b)
    return 4 * x ** 3 if x < 0.5 else 1 - (-2 * x + 2) ** 3 / 2


def rgb(c):
    return tuple(v / 255.0 for v in c)


# ---------------------------------------------------------------- compositing
class Frame:
    def __init__(self, L):
        self.L = L
        self.img = np.zeros((L.h, L.w, 3), np.float32)

    def layer(self):
        s = cairo.ImageSurface(cairo.FORMAT_ARGB32, self.L.w, self.L.h)
        c = cairo.Context(s)
        c.set_line_join(cairo.LINE_JOIN_ROUND)
        c.set_line_cap(cairo.LINE_CAP_ROUND)
        return s, c

    @staticmethod
    def unpack(s):
        s.flush()
        a = np.ndarray((s.get_height(), s.get_stride() // 4, 4), np.uint8, s.get_data())[:, :s.get_width()]
        a = a.astype(np.float32) / 255.0
        return a[..., 2::-1].copy(), a[..., 3].copy()   # premult RGB, alpha

    def over(self, s, opacity=1.0, mask=None):
        if opacity <= 0:
            return
        col, a = self.unpack(s)
        k = opacity if mask is None else opacity * mask
        if mask is not None:
            col = col * mask[..., None]
            a = a * mask
        self.img = col * opacity + self.img * (1 - a[..., None] * opacity)

    def add(self, mask, color, gain=1.0):
        if gain <= 0:
            return
        self.img += mask[..., None] * np.array(rgb(color), np.float32) * gain

    def out(self, master=1.0):
        im = np.clip(self.img * master, 0, 1)
        return (im[..., ::-1] * 255 + 0.5).astype(np.uint8)   # BGR voor cv2


def blur(m, sigma):
    return cv2.GaussianBlur(m, (0, 0), sigma)


def poly(c, pts, close=True):
    c.move_to(*pts[0])
    for p in pts[1:]:
        c.line_to(*p)
    if close:
        c.close_path()


# ---------------------------------------------------------------- logo's
def chrome_grad(y0, y1, phase=0.0):
    g = cairo.LinearGradient(0, y0, 0, y1)
    stops = [(0.00, "FFFFFF"), (0.16, "D3D7DD"), (0.40, "6A717B"), (0.49, "1C2026"),
             (0.53, "E2E5E9"), (0.68, "A3AAB3"), (0.86, "555B64"), (1.00, "C9CED5")]
    for o, h in stops:
        o = clamp(o + phase)
        g.add_color_stop_rgb(o, *(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)))
    return g


def shapes_px(L, zoom=1.0):
    return dict(
        ring_o=L.px(G.ellipse(G.RING_RX, G.RING_RY), zoom),
        ring_i=L.px(G.ellipse(G.RING_IN_RX, G.RING_IN_RY), zoom),
        wing=L.px(G.wing_outline(), zoom),
    )


def draw_chrome(c, L, zoom=1.0, sweep=None):
    S = shapes_px(L, zoom)
    r = L.r * zoom
    top, bot = L.cy - G.RING_RY * r, L.cy + G.RING_RY * r
    c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD)
    # "extrusie": donkere onderlaag een paar px omlaag
    c.save()
    c.translate(0, 4 * L.s * zoom)
    for a, *b in (("ring_o", "ring_i"), ("wing",)):
        [poly(c, S[x]) for x in (a, *b)]
        c.set_source_rgb(0.08, 0.09, 0.11); c.fill()
    c.restore()
    # chroomvlakken
    poly(c, S["ring_o"]); poly(c, S["ring_i"])
    c.set_source(chrome_grad(top, bot)); c.fill()
    wt, wb = L.cy - 0.30 * r, L.cy + 0.62 * r
    poly(c, S["wing"])
    c.set_source(chrome_grad(wt, wb, phase=-0.05)); c.fill()
    # bevel: lichte rand boven, donkere onder
    bev = cairo.LinearGradient(0, top, 0, bot)
    bev.add_color_stop_rgba(0, 1, 1, 1, 0.95)
    bev.add_color_stop_rgba(0.5, 1, 1, 1, 0.25)
    bev.add_color_stop_rgba(1, 0.05, 0.05, 0.07, 0.9)
    c.set_line_width(1.6 * L.s * zoom)
    for k in S:
        poly(c, S[k]); c.set_source(bev); c.stroke()
    # spiegelende glans (diagonale band), alleen binnen het chroom
    if sweep is not None:
        c.save()
        poly(c, S["ring_o"]); poly(c, S["ring_i"]); poly(c, S["wing"])
        c.clip()
        x = L.cx + (sweep * 2.8 - 1.4) * r
        g = cairo.LinearGradient(x - 0.35 * r, L.cy - r, x + 0.35 * r, L.cy + r)
        g.add_color_stop_rgba(0.0, 1, 1, 1, 0)
        g.add_color_stop_rgba(0.5, 1, 1, 1, 0.85)
        g.add_color_stop_rgba(1.0, 1, 1, 1, 0)
        c.set_source(g); c.paint()
        c.restore()


def flat_paths(L, zoom=1.0):
    """Nieuw logo: monoline. Ring start bovenaan, vleugel start in de piek."""
    mid_rx = (G.RING_RX + G.RING_IN_RX) / 2
    mid_ry = (G.RING_RY + G.RING_IN_RY) / 2
    return dict(
        ring=L.px(G.ellipse(mid_rx, mid_ry, n=720), zoom),
        wing=L.px(G.wing_outline(), zoom),
    )


def flat_lw(L):
    return 3.4 * L.s


def draw_flat(c, L, frac=1.0, color=G.LINE, zoom=1.0, lw=None, heads=None, retract=False):
    """Teken de platte lijn-M. frac = 0..1 voortgang vanaf het startpunt naar beide kanten.
    retract=True: lijn trekt zich juist terug naar het startpunt (uitzetten)."""
    P = flat_paths(L, zoom)
    c.set_line_width(lw or flat_lw(L))
    c.set_source_rgb(*rgb(color))
    for k, pts in P.items():
        tot = G.arclen(pts)[-1]
        half = tot / 2 * frac
        segs = [G.sub_path(pts, 0, half), G.sub_path(pts, tot - half, tot)]
        for s in segs:
            if s is not None and len(s) > 1:
                poly(c, s, close=False); c.stroke()
        if heads is not None and 0 < frac < 1:
            heads.append(G.point_at(pts, half))
            heads.append(G.point_at(pts, tot - half))


def wordmark(L, alpha, tracking=14.0, size=26):
    """Woordmerk als alpha-masker (PIL, Tipperary uit de B2-harness)."""
    m = np.zeros((L.h, L.w), np.float32)
    if alpha <= 0:
        return m
    try:
        f = ImageFont.truetype(FONT, int(size * L.s))
    except OSError:
        f = ImageFont.truetype("DejaVuSans.ttf", int(size * L.s))
    txt = "MAZDA"
    widths = [f.getlength(ch) for ch in txt]
    tr = tracking * L.s
    total = sum(widths) + tr * (len(txt) - 1)
    img = Image.new("L", (L.w, L.h), 0)
    d = ImageDraw.Draw(img)
    x = L.w / 2 - total / 2
    for ch, w in zip(txt, widths):
        d.text((x, L.word_y), ch, font=f, fill=255, anchor="lm")
        x += w + tr
    return np.asarray(img, np.float32) / 255.0 * alpha


def accent_dot(L, alpha, r=3.2):
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, L.w, L.h)
    c = cairo.Context(s)
    c.arc(L.w / 2, L.word_y + 30 * L.s, r * L.s, 0, 2 * math.pi)
    c.set_source_rgb(*rgb(G.RED)); c.fill()
    return s, alpha


def bg_glow(L, gain):
    yy, xx = np.mgrid[0:L.h, 0:L.w].astype(np.float32)
    d = np.sqrt(((xx - L.cx) / (L.w * 0.55)) ** 2 + ((yy - L.cy) / (L.h * 0.6)) ** 2)
    return np.clip(1 - d, 0, 1) ** 1.6 * gain


_BG = {}


def background(F, gain):
    key = (F.L.w, F.L.h)
    if key not in _BG:
        _BG[key] = bg_glow(F.L, 1.0)
    F.add(_BG[key], G.BG_GLOW, gain * 1.6)


def heads_layer(F, heads, gain=1.0):
    if not heads or gain <= 0:
        return
    s, c = F.layer()
    for (x, y) in heads:
        c.arc(x, y, 2.6 * F.L.s, 0, 2 * math.pi)
        c.set_source_rgb(1, 1, 1); c.fill()
    _, a = Frame.unpack(s)
    F.add(blur(a, 9 * F.L.s), G.RED, 9.0 * gain)
    F.add(blur(a, 3 * F.L.s), (255, 120, 110), 2.5 * gain)
    F.add(a, (255, 255, 255), gain)


def edges_mask(F, zoom):
    s, c = F.layer()
    c.set_line_width(1.4 * F.L.s)
    c.set_source_rgb(1, 1, 1)
    for pts in shapes_px(F.L, zoom).values():
        poly(c, pts); c.stroke()
    return Frame.unpack(s)[1]


def finish_brand(F, t, a0, a1):
    """Woordmerk + rode accentstip in beeld schuiven."""
    wa = smooth(t, a0, a1)
    if wa > 0:
        F.add(wordmark(F.L, wa, tracking=14 + 16 * (1 - ease_out(t, a0, a1 + 0.3))), G.GREY, 1.0)
    da = smooth(t, a1 - 0.1, a1 + 0.2)
    if da > 0:
        s, a = accent_dot(F.L, da)
        F.over(s, da)


# ---------------------------------------------------------------- variant A (v2: echt embleem)
class Real:
    """Het echte fabrieksembleem: plaat (frame 1 van TranLogo.ivf), masker en gemeten lijnen."""

    def __init__(self, L):
        if L.s != 1.0:
            sys.exit("variant A v2 werkt op ware grootte (800x480), --scale niet gebruiken")
        self.L = L
        self.R = G.RealLogo()
        STOCK = os.environ.get("MZD_STOCK", os.path.join(HERE, "..", "stock"))
        self.plate = cv2.imread(os.path.join(STOCK, "splash/plate.png"))[..., ::-1].astype(np.float32) / 255
        a = cv2.imread(os.path.join(STOCK, "splash/logo_alpha.png"), 0).astype(np.float32) / 255
        self.alpha = np.clip(blur(a, 0.7), 0, 1)
        self.lum = self.plate.mean(2)
        self.paths = dict(ring=self.R.ring(), wing=self.R.wing())
        # "blauwdruk" = de gefitte randen van het echte embleem: ring buiten + binnen en de
        # vier vleugelranden (de ruwe drempelcontour is te rafelig door de donkere vouwen)
        s, c = Frame(L).layer()
        c.set_line_width(1.3)
        c.set_source_rgb(1, 1, 1)
        for pts in (self.R.ring("outer"), self.R.ring("inner")):
            poly(c, pts); c.stroke()
        for pts in self.R.wing_edges():
            poly(c, pts, close=False); c.stroke()
        self.edge = Frame.unpack(s)[1]
        self.edge_glow = blur(self.edge, 6)


def plate_layer(F, X, chrome, bgk, sweep=None):
    """Echte pixels: chroom (masker) en fabrieksachtergrond+reflectie apart te dimmen.
    chrome = bgk = 1 geeft exact het fabrieksframe."""
    if chrome <= 0 and bgk <= 0:
        return
    a = X.alpha[..., None]
    F.img += X.plate * (a * chrome + (1 - a) * bgk)
    if sweep is not None and chrome > 0:
        L = F.L
        yy, xx = np.mgrid[0:L.h, 0:L.w].astype(np.float32)
        x = X.R.cx + (sweep * 2.6 - 1.3) * 130
        band = np.exp(-(((xx - x) + (yy - X.R.cy) * 0.55) / 20.0) ** 2)
        F.add(band * X.alpha * np.clip(X.lum * 1.6, 0, 1) ** 1.5, (255, 255, 255), 0.85 * chrome)


def draw_lines(c, P, frac=1.0, color=G.LINE, lw=2.8, heads=None):
    c.set_line_width(lw)
    c.set_source_rgb(*rgb(color))
    for pts in P.values():
        tot = G.arclen(pts)[-1]
        half = tot / 2 * frac
        for s in (G.sub_path(pts, 0, half), G.sub_path(pts, tot - half, tot)):
            if s is not None and len(s) > 1:
                poly(c, s, close=False); c.stroke()
        if heads is not None and 0 < frac < 1:
            heads.append(G.point_at(pts, half))
            heads.append(G.point_at(pts, tot - half))


def var_a_boot(F, t, T, X):
    k = T / 5.0
    L = F.L
    master = 1 - smooth(t, 4.55 * k, 4.93 * k)
    # 0..0,40 s: exact het fabrieksframe (sluit naadloos aan op LoopLogo/TranLogo)
    bgk = 1 - smooth(t, 0.55 * k, 1.6 * k)                 # vignet + reflectie weg
    ck = 1 - smooth(t, 1.5 * k, 2.25 * k)                   # chroom valt weg
    background(F, smooth(t, 0.8 * k, 1.8 * k))
    sw = lin(t, 0.4 * k, 1.35 * k)
    plate_layer(F, X, ck, bgk, sweep=sw if 0 < sw < 1 else None)
    # randen gloeien op, zakken terug tot blauwdruk, verdwijnen onder de nieuwe lijn
    e = smooth(t, 1.3 * k, 1.75 * k) * (1 - 0.75 * smooth(t, 2.05 * k, 2.5 * k)) * (1 - smooth(t, 3.2 * k, 3.7 * k))
    if e > 0:
        F.add(X.edge, G.LINE, e)
        F.add(X.edge_glow, (255, 255, 255), 2.2 * e * (1 - smooth(t, 2.0 * k, 2.4 * k)))
    p = ease_io(t, 2.25 * k, 3.45 * k)
    heads = []
    if p > 0:
        s, c = F.layer()
        draw_lines(c, X.paths, frac=p, heads=heads)
        F.over(s, 1.0)
    heads_layer(F, heads)
    fl = math.exp(-((t - 3.47 * k) / (0.12 * k)) ** 2)
    if fl > 0.01:
        s, c = F.layer(); draw_lines(c, X.paths); m = Frame.unpack(s)[1]
        F.add(blur(m, 10), (255, 255, 255), 1.3 * fl)
    finish_brand(F, t, 3.4 * k, 3.95 * k)
    return master


def var_a_shutdown(F, t, T, X):
    k = T / 2.96
    L = F.L
    master = smooth(t, 0.0, 0.25 * k) * (1 - smooth(t, 2.3 * k, 2.88 * k))
    ck = smooth(t, 1.25 * k, 1.85 * k)                      # echt chroom keert terug
    bgk = smooth(t, 1.35 * k, 2.0 * k)                      # met fabrieksvignet en reflectie
    background(F, 1 - smooth(t, 1.3 * k, 1.9 * k))
    sw = lin(t, 1.75 * k, 2.35 * k)
    plate_layer(F, X, ck, bgk, sweep=sw if 0 < sw < 1 else None)
    wa = 1 - smooth(t, 0.3 * k, 0.6 * k)
    if wa > 0:
        F.add(wordmark(L, wa, tracking=14 + 12 * smooth(t, 0.3 * k, 0.6 * k)), G.GREY, 1.0)
        s, a = accent_dot(L, wa); F.over(s, wa)
    # blauwdruk van het echte embleem komt terug terwijl de lijn zich terugtrekt
    e = smooth(t, 0.5 * k, 1.0 * k) * (1 - smooth(t, 1.7 * k, 2.1 * k))
    eg = math.exp(-((t - 1.45 * k) / (0.18 * k)) ** 2)
    if e > 0:
        F.add(X.edge, G.LINE, 0.25 * e + 0.75 * eg)
        F.add(X.edge_glow, (255, 255, 255), 2.0 * eg)
    p = 1 - ease_io(t, 0.45 * k, 1.35 * k)
    heads = []
    if p > 0:
        s, c = F.layer()
        draw_lines(c, X.paths, frac=p, heads=heads)
        F.over(s, 1.0)
        heads_layer(F, heads)
    else:
        fade = 1 - smooth(t, 1.35 * k, 1.65 * k)
        heads_layer(F, [tuple(X.paths["ring"][0]), tuple(X.paths["wing"][0])], fade)
    return master


# ---------------------------------------------------------------- variant B
class Particles:
    def __init__(self, L, n=1100, seed=7):
        rng = np.random.default_rng(seed)
        s = cairo.ImageSurface(cairo.FORMAT_ARGB32, L.w, L.h)
        c = cairo.Context(s); c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD)
        draw_chrome(c, L)
        a = Frame.unpack(s)[1]
        ys, xs = np.nonzero(a > 0.5)
        idx = rng.choice(len(xs), n, replace=False)
        self.x0, self.y0 = xs[idx].astype(float), ys[idx].astype(float)
        self.vx = rng.uniform(30, 170, n) * L.s
        self.vy = rng.uniform(-70, 25, n) * L.s
        self.life = rng.uniform(0.45, 1.1, n)
        self.size = rng.uniform(0.7, 1.8, n) * L.s
        self.red = rng.random(n) < 0.35


def bar_x(L, u, Y):
    xb = L.cx + (u * 2.6 - 1.3) * L.r
    return xb + (Y - L.cy) * 0.28


def var_b_boot(F, t, T, P):
    k = T / 4.5
    L = F.L
    master = 1 - smooth(t, 4.05 * k, 4.48 * k)
    background(F, smooth(t, 0.2 * k, 1.2 * k))
    zoom = 0.94 + 0.06 * ease_out(t, 0.35 * k, 1.6 * k)
    ca = smooth(t, 0.35 * k, 1.3 * k)
    u = ease_io(t, 1.6 * k, 3.0 * k)
    yy, xx = np.mgrid[0:L.h, 0:L.w].astype(np.float32)
    bx = bar_x(L, u, yy)
    soft = 5 * L.s
    right = np.clip((xx - bx) / soft + 0.5, 0, 1)
    sc, c = F.layer(); draw_chrome(c, L, zoom)
    ch_a = Frame.unpack(sc)[1]
    if u < 1:
        F.over(sc, ca, mask=right if u > 0 else None)
    if u > 0:
        sf, c = F.layer(); draw_flat(c, L)
        F.over(sf, 1.0, mask=1 - right)
        if u < 1:
            band = np.exp(-((xx - bx) / (7 * L.s)) ** 2)
            shape = np.clip(blur(ch_a, 4 * L.s) * 1.6, 0, 1)
            F.add(band * shape, (255, 255, 255), 2.0)
            F.add(blur(band * shape, 8 * L.s), G.RED, 2.5)
    # deeltjes
    if 0 < t < 3.9 * k:
        # geboortetijd = moment waarop de balk het deeltje passeert
        us = np.linspace(0, 1, 400)
        born_u = np.interp(P.x0 - (P.y0 - L.cy) * 0.28, L.cx + (us * 2.6 - 1.3) * L.r, us)
        # inverse van ease_io via opzoektabel
        ts = np.linspace(1.6 * k, 3.0 * k, 400)
        eu = np.array([ease_io(x, 1.6 * k, 3.0 * k) for x in ts])
        born = np.interp(born_u, eu, ts)
        age = t - born
        alive = (age > 0) & (age < P.life)
        if alive.any():
            s, c = F.layer()
            for i in np.nonzero(alive)[0]:
                a = 1 - age[i] / P.life[i]
                x = P.x0[i] + P.vx[i] * age[i]
                y = P.y0[i] + P.vy[i] * age[i] + 30 * L.s * age[i] ** 2
                if P.red[i]:
                    c.set_source_rgba(*rgb((255, 70, 80)), a)
                else:
                    c.set_source_rgba(1, 1, 1, a)
                c.arc(x, y, P.size[i], 0, 2 * math.pi); c.fill()
            col, a = Frame.unpack(s)
            F.img += col + blur(col, 3 * L.s) * 1.5
    finish_brand(F, t, 3.1 * k, 3.6 * k)
    return master


# ---------------------------------------------------------------- variant C
class Morph:
    def __init__(self, L):
        s = cairo.ImageSurface(cairo.FORMAT_ARGB32, L.w, L.h)
        c = cairo.Context(s); c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD)
        S = shapes_px(L)
        for a, *b in (("ring_o", "ring_i"), ("wing",)):
            [poly(c, S[x]) for x in (a, *b)]
        c.set_source_rgb(1, 1, 1); c.fill()
        self.alpha = Frame.unpack(s)[1]
        self.dist = cv2.distanceTransform((self.alpha > 0.5).astype(np.uint8), cv2.DIST_L2, 5)
        self.dmax = float(self.dist.max())


def var_c_boot(F, t, T, M):
    k = T / 4.5
    L = F.L
    master = 1 - smooth(t, 4.05 * k, 4.48 * k)
    background(F, smooth(t, 0.2 * k, 1.2 * k))
    zoom = 0.94 + 0.06 * ease_out(t, 0.35 * k, 1.5 * k)
    ca = smooth(t, 0.35 * k, 1.3 * k)
    flat = smooth(t, 1.5 * k, 2.2 * k)
    er = ease_io(t, 2.15 * k, 3.15 * k)
    if flat < 1:
        s, c = F.layer()
        sw = lin(t, 0.85 * k, 1.75 * k)
        draw_chrome(c, L, zoom, sweep=sw if 0 < sw < 1 else None)
        F.over(s, ca * (1 - flat))
    if flat > 0:
        lw = 1.7 * L.s
        w = M.dmax + 2 - (M.dmax + 2 - lw) * er
        a = M.alpha * np.clip(w - M.dist + 1.0, 0, 1)
        # kleur: van lichtgrijs vlak naar B2-lijnwit
        col = np.array(rgb((0xC4, 0xC9, 0xD0))) * (1 - er) + np.array(rgb(G.LINE)) * er
        F.img = F.img * (1 - a[..., None] * flat) + a[..., None] * col * flat
        if 0 < er < 1:
            rim = M.alpha * np.exp(-((M.dist - w) / (1.6 * L.s)) ** 2) * (M.dist > lw + 0.5)
            F.add(rim, (255, 255, 255), 1.2)
            F.add(blur(rim, 5 * L.s), G.RED, 2.2)
    finish_brand(F, t, 3.2 * k, 3.7 * k)
    return master


# ---------------------------------------------------------------- uitvoer
def encode(frames_dir, name, fps, gif_fps, gif_w):
    os.makedirs(os.path.join(HERE, "preview"), exist_ok=True)
    mp4 = os.path.join(HERE, "preview", name + ".mp4")
    gif = os.path.join(HERE, "preview", name + ".gif")
    src = os.path.join(frames_dir, "f_%04d.png")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(fps), "-i", src,
                    "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p",
                    "-movflags", "+faststart", mp4], check=True)
    vf = (f"fps={gif_fps},scale={gif_w}:-1:flags=lanczos,split[a][b];"
          "[a]palettegen=max_colors=96:stats_mode=full[p];[b][p]paletteuse=dither=sierra2_4a")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(fps), "-i", src,
                    "-vf", vf, "-loop", "0", gif], check=True)
    return mp4, gif


def encode_ivf(frames_dir, kind, fps, out_name=None, vopts=None):
    os.makedirs(os.path.join(HERE, "out"), exist_ok=True)
    out = os.path.join(HERE, "out", out_name or ("TranLogo.ivf" if kind == "boot" else "ExitLogo.ivf"))
    vopts = vopts or ["-b:v", "1500k"]
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(fps),
                    "-i", os.path.join(frames_dir, "f_%04d.png"), "-pix_fmt", "yuv420p",
                    "-c:v", "libvpx", *vopts, "-an",
                    # tijdbasis zoals de fabrieksbestanden: 1/90000, pts in stappen van 3750 (24 fps)
                    "-bsf:v", "setts=time_base=1/90000", "-f", "ivf", out], check=True)
    # IVF-header bytes 24..31 gelijk aan het origineel: nframes = 0, 'unused' = 00 00 00 80
    # (ffmpeg schrijft hier een lengte; de fabrieksbestanden niet, splashplayer telt zelf)
    with open(out, "r+b") as f:
        f.seek(24)
        f.write(bytes([0, 0, 0, 0, 0, 0, 0, 0x80]))
    return out


def export_svgs():
    """New flat logo (from the real silhouette) as SVG. The old logo is the factory plate stock/splash/plate.png."""
    L = G.Layout()
    out = os.path.join(HERE, "svg")
    os.makedirs(out, exist_ok=True)
    R = G.RealLogo()
    s = cairo.SVGSurface(os.path.join(out, "logo-nieuw-plat.svg"), L.w, L.h)
    c = cairo.Context(s)
    c.set_source_rgb(0, 0, 0); c.paint()
    c.set_line_join(cairo.LINE_JOIN_ROUND); c.set_line_cap(cairo.LINE_CAP_ROUND)
    draw_lines(c, dict(ring=R.ring(), wing=R.wing()))
    s.finish()
    print("svg ->", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--variant", choices="ABC", default="A")
    ap.add_argument("--kind", choices=["boot", "shutdown"], default="boot")
    ap.add_argument("--frames", type=int, default=None,
                    help="aantal frames (A: 120 boot / 71 shutdown = gelijk aan de fabrieksvideo's)")
    ap.add_argument("--duration", type=float, default=None, help="s, alleen B/C (standaard 4.5)")
    ap.add_argument("--fps", type=int, default=24)
    ap.add_argument("--ivf", action="store_true", help="ook VP8/IVF-encode naar splash/out/")
    ap.add_argument("--scale", type=float, default=1.0, help="<1 voor snelle proef")
    ap.add_argument("--preview", action="store_true", help="ook MP4 + GIF maken")
    ap.add_argument("--gif-fps", type=int, default=15)
    ap.add_argument("--gif-width", type=int, default=480)
    ap.add_argument("--still", type=float, default=None, help="alleen 1 frame op t=... s naar /tmp")
    ap.add_argument("--svg", action="store_true", help="exporteer bron-SVG's van beide logo's")
    a = ap.parse_args()

    if a.svg:
        export_svgs()
        return
    if a.variant != "A" and a.kind == "shutdown":
        sys.exit("uitzetten is alleen voor de gekozen variant A uitgewerkt")
    if a.variant == "A":
        n = a.frames or (120 if a.kind == "boot" else 71)
        T = n / a.fps
    else:
        T = a.duration or 4.5
        n = int(round(T * a.fps))
    L = G.Layout(scale=a.scale)
    extra = None
    if a.variant == "A":
        extra = Real(L)
    elif a.variant == "B":
        extra = Particles(L)
    elif a.variant == "C":
        extra = Morph(L)

    def render(t):
        F = Frame(L)
        if a.variant == "A":
            m = var_a_boot(F, t, T, extra) if a.kind == "boot" else var_a_shutdown(F, t, T, extra)
        elif a.variant == "B":
            m = var_b_boot(F, t, T, extra)
        else:
            m = var_c_boot(F, t, T, extra)
        return F.out(m)

    if a.still is not None:
        os.makedirs(os.path.join(HERE, "stills"), exist_ok=True)
        p = os.path.join(HERE, "stills", f"{a.variant}-{a.kind}-{a.still:.2f}.png")
        cv2.imwrite(p, render(a.still)); print(p)
        return

    name = f"{a.variant}-{a.kind}"
    fdir = os.path.join(HERE, "frames", name)
    shutil.rmtree(fdir, ignore_errors=True)
    os.makedirs(fdir)
    for i in range(n):
        img = render(i / a.fps)
        # laatste frame altijd zwart; eerste ook, behalve bij A-boot (dat begint op het fabrieksframe)
        if i == n - 1 or (i == 0 and not (a.variant == "A" and a.kind == "boot")):
            img[:] = 0
        cv2.imwrite(os.path.join(fdir, f"f_{i:04d}.png"), img, [cv2.IMWRITE_PNG_COMPRESSION, 3])
    print(f"{n} frames -> {fdir}")
    if a.preview:
        for p in encode(fdir, name, a.fps, a.gif_fps, a.gif_width):
            print(p, os.path.getsize(p) // 1024, "KB")
    if a.ivf and a.variant == "A":
        p = encode_ivf(fdir, a.kind, a.fps)
        print(p, os.path.getsize(p) // 1024, "KB")


if __name__ == "__main__":
    main()
