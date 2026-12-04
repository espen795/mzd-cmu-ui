#!/usr/bin/env python3
"""Zes moderne varianten van het Mazda-embleem als stilstaand beeld (800x480) en SVG.

Eigen vectortekening, spiegelsymmetrisch geconstrueerd. Basismaten komen uit het echte embleem
(stock/splash/plate.png, measured in trace_logo.py / stock/splash/trace.json), normalized to a
buitenste ring-halfbreedte van 1,0 met de V-top van de vleugel in (0, 0):
  ring buiten  a = 1,00  boven 0,84  onder 0,85  (squircle, breder dan hoog)
  ring midden  a = 0,895 boven 0,76  onder 0,78
  vleugel      bovenrand vanaf de ring op y = -0,47, onderrand op y = -0,23, onderpunt y = 0,31

Gebruik:  python3 logo_variants.py            -> stills/logo-v1..6.png, svg/logo-v1..6.svg,
                                                  stills/logo-varianten.png
"""
import math
import os

import cairo
import numpy as np
from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont
from shapely.geometry import Polygon

HERE = os.path.dirname(os.path.abspath(__file__))
FONTDIR = os.path.join(HERE, "..", "ui-oemplus-inject-v2.0", "harness", "root-inject", "_harness_fonts")
W, H = 800, 480

WHITE = (0xF2, 0xF3, 0xF5)
GREY = (0x9A, 0xA1, 0xAA)
RED = (0xC8, 0x10, 0x2E)


def rgb(c):
    return tuple(v / 255.0 for v in c)


# --------------------------------------------------------------------- pad-primitieven
# Een pad is een lijst van ops: ("M", p) ("L", p) ("C", p1, p2, p3) ("Z",)

def mirror_pt(p):
    return (-p[0], p[1])


def emit(c, ops):
    for op in ops:
        k = op[0]
        if k == "M":
            c.move_to(*op[1])
        elif k == "L":
            c.line_to(*op[1])
        elif k == "C":
            c.curve_to(*op[1], *op[2], *op[3])
        elif k == "Z":
            c.close_path()


def oval(a, bt, bb, kt=0.63, kb=None, ccw=False):
    """Squircle-ovaal uit 4 cubics (start boven midden, met de klok mee).
    kt/kb = handle-factor boven/onder (0,552 = ellips, hoger = vierkanter)."""
    kb = kt if kb is None else kb
    T, R, B, L = (0, -bt), (a, 0), (0, bb), (-a, 0)
    segs = [
        (T, (kt * a, -bt), (a, -kt * bt), R),
        (R, (a, kb * bb), (kb * a, bb), B),
        (B, (-kb * a, bb), (-a, kb * bb), L),
        (L, (-a, -kt * bt), (-kt * a, -bt), T),
    ]
    if ccw:
        segs = [(s[3], s[2], s[1], s[0]) for s in segs[::-1]]
    ops = [("M", segs[0][0])]
    ops += [("C", s[1], s[2], s[3]) for s in segs]
    ops.append(("Z",))
    return ops


def half_to_sym(left_ops):
    """Linkerhelft (open pad van as naar as, eerst M op de as) -> gesloten symmetrische vorm.
    De linkerhelft loopt van punt P0 (x=0) via links naar Pn (x=0); de rechterhelft
    is het spiegelbeeld in omgekeerde richting."""
    pts = []          # lijst segmenten als (p0, c1, c2, p3) of (p0, p3) voor lijnen
    cur = None
    for op in left_ops:
        if op[0] == "M":
            cur = op[1]
        elif op[0] == "L":
            pts.append((cur, op[1])); cur = op[1]
        elif op[0] == "C":
            pts.append((cur, op[1], op[2], op[3])); cur = op[3]
    ops = [("M", left_ops[0][1])]
    for s in pts:
        ops.append(("L", s[1]) if len(s) == 2 else ("C", s[1], s[2], s[3]))
    for s in pts[::-1]:
        m = [mirror_pt(p) for p in s[::-1]]
        ops.append(("L", m[1]) if len(m) == 2 else ("C", m[1], m[2], m[3]))
    ops.append(("Z",))
    return ops


def sample(ops, n=48):
    """Pad -> lijst polygonen (voor shapely)."""
    polys, cur, start, pts = [], None, None, []
    for op in ops:
        if op[0] == "M":
            if pts:
                polys.append(pts)
            cur = start = np.array(op[1], float); pts = [cur]
        elif op[0] == "L":
            cur = np.array(op[1], float); pts.append(cur)
        elif op[0] == "C":
            p0, p1, p2, p3 = cur, *(np.array(p, float) for p in op[1:])
            t = np.linspace(0, 1, n)[1:, None]
            seg = (1 - t) ** 3 * p0 + 3 * (1 - t) ** 2 * t * p1 + 3 * (1 - t) * t * t * p2 + t ** 3 * p3
            pts.extend(seg); cur = p3
        elif op[0] == "Z":
            pass
    if pts:
        polys.append(pts)
    return [np.array(p) for p in polys]


def poly_ops(coords):
    coords = list(coords)
    ops = [("M", tuple(coords[0]))] + [("L", tuple(p)) for p in coords[1:]] + [("Z",)]
    return ops


def shapely_ops(geom):
    """Shapely (Multi)Polygon -> ops (buitenrand + gaten)."""
    geoms = getattr(geom, "geoms", [geom])
    ops = []
    for g in geoms:
        ops += poly_ops(g.exterior.coords)
        for r in g.interiors:
            ops += poly_ops(r.coords)
    return ops


# --------------------------------------------------------------------- woordmerk (glyph-contouren)
class OpsPen(BasePen):
    def __init__(self, glyphset, sx, ox, oy):
        super().__init__(glyphset)
        self.ops, self.sx, self.ox, self.oy = [], sx, ox, oy

    def _t(self, p):
        return (self.ox + p[0] * self.sx, self.oy - p[1] * self.sx)

    def _moveTo(self, p):
        self.ops.append(("M", self._t(p))); self._cur = p

    def _lineTo(self, p):
        self.ops.append(("L", self._t(p))); self._cur = p

    def _curveToOne(self, p1, p2, p3):
        self.ops.append(("C", self._t(p1), self._t(p2), self._t(p3))); self._cur = p3

    def _qCurveToOne(self, p1, p2):
        p0 = self._cur
        c1 = (p0[0] + 2 / 3 * (p1[0] - p0[0]), p0[1] + 2 / 3 * (p1[1] - p0[1]))
        c2 = (p2[0] + 2 / 3 * (p1[0] - p2[0]), p2[1] + 2 / 3 * (p1[1] - p2[1]))
        self._curveToOne(c1, c2, p2)

    def _closePath(self):
        self.ops.append(("Z",))


_FONTS = {}


def wordmark_ops(text, cx, baseline, cap_px, tracking_em=0.42, face="TipperarySemibold.ttf"):
    """Tekst als contouren, horizontaal gecentreerd op cx; cap_px = hoogte hoofdletters in px."""
    if face not in _FONTS:
        _FONTS[face] = TTFont(os.path.join(FONTDIR, face))
    f = _FONTS[face]
    gs, cmap, hmtx = f.getGlyphSet(), f.getBestCmap(), f["hmtx"]
    cap = getattr(f["OS/2"], "sCapHeight", 0) or 0.7 * f["head"].unitsPerEm
    s = cap_px / cap
    names = [cmap[ord(ch)] for ch in text]
    track = tracking_em * f["head"].unitsPerEm
    adv = [hmtx[n][0] for n in names]
    total = sum(adv) + track * (len(names) - 1)
    x = cx - total * s / 2
    ops = []
    for n, a in zip(names, adv):
        pen = OpsPen(gs, s, x, baseline)
        gs[n].draw(pen)
        ops += pen.ops
        x += (a + track) * s
    return ops


# --------------------------------------------------------------------- embleem-onderdelen (genormaliseerd)
# echte maten (trace.json / 116 px)
RING_OUT = dict(a=1.00, bt=0.84, bb=0.855)
RING_MID = dict(a=0.895, bt=0.765, bb=0.785)
RING_IN = dict(a=0.79, bt=0.69, bb=0.715)


def wing_traced():
    """Linkervleugel volgens de gemeten randen (trace.json), eindigend op de ringmiddellijn."""
    V, T0 = (0.0, 0.0), (-0.738, -0.465)
    B0, P = (-0.853, -0.226), (0.0, 0.310)
    return [("M", V), ("C", (-0.152, -0.123), (-0.456, -0.236), T0),
            ("L", B0),
            ("C", (-0.556, -0.016), (-0.068, -0.143), P)]


def wing_clean(tip_t=(-0.80, -0.50), tip_b=(-0.92, -0.20), extend=0.0):
    """Opgeschoonde vleugel: bovenrand licht S-vormig, onderrand met een slanke punt.
    Bladen worden dikker naar buiten. Punten liggen (net) voorbij de ringmiddellijn."""
    V, P = (0.0, 0.0), (0.0, 0.300)
    return [("M", V),
            ("C", (-0.16, -0.135), (-0.50, -0.255), tip_t),
            ("L", tip_b),
            ("C", (-0.60, -0.02), (-0.10, -0.10), P)]


def ring_ops(spec, ccw=False, k=0.63):
    return oval(spec["a"], spec["bt"], spec["bb"], kt=k, kb=k + 0.02, ccw=ccw)


# --------------------------------------------------------------------- tekenen
class Canvas:
    """Een cairo-context met embleem-transformatie (genormaliseerd -> px)."""

    def __init__(self, c, cx=400.0, cy=198.0, S=126.0):
        self.c, self.cx, self.cy, self.S = c, cx, cy, S

    def tf(self, ops):
        out = []
        for op in ops:
            if op[0] == "Z":
                out.append(op)
            else:
                out.append((op[0],) + tuple((self.cx + p[0] * self.S, self.cy + p[1] * self.S) for p in op[1:]))
        return out

    def fill(self, ops, color, evenodd=False, alpha=1.0):
        c = self.c
        c.new_path(); emit(c, self.tf(ops))
        c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD if evenodd else cairo.FILL_RULE_WINDING)
        c.set_source_rgba(*rgb(color), alpha); c.fill()

    def stroke(self, ops, color, width_px, alpha=1.0, cap=cairo.LINE_CAP_ROUND, join=cairo.LINE_JOIN_ROUND):
        c = self.c
        c.new_path(); emit(c, self.tf(ops))
        c.set_line_width(width_px); c.set_line_cap(cap); c.set_line_join(join)
        c.set_source_rgba(*rgb(color), alpha); c.stroke()

    def clip_to(self, ops):
        c = self.c
        c.save(); c.new_path(); emit(c, self.tf(ops)); c.clip()

    def unclip(self):
        self.c.restore()

    def fill_px(self, ops, color, alpha=1.0):
        c = self.c
        c.new_path(); emit(c, ops)
        c.set_fill_rule(cairo.FILL_RULE_WINDING)
        c.set_source_rgba(*rgb(color), alpha); c.fill()


def brand(K, y=380, dot=True, cap=17, color=GREY, tracking=0.42):
    K.fill_px(wordmark_ops("MAZDA", 400, y, cap, tracking_em=tracking), color)
    if dot:
        c = K.c
        c.new_path(); c.arc(400, y + 26, 3.0, 0, 2 * math.pi)
        c.set_source_rgb(*rgb(RED)); c.fill()


# ---- V1: plat 2D-embleem (constante ringdikte, gevulde vleugel)
def v1(K):
    ring = ring_ops(RING_MID)
    wing = half_to_sym(wing_clean(tip_t=(-0.86, -0.47), tip_b=(-0.95, -0.17)))
    # vleugel eindigt onder de ring; ringdikte constant 0,15
    lw = 0.115
    K.stroke(ring, WHITE, lw * K.S)
    K.clip_to(ring_ops(dict(a=RING_MID["a"] + lw / 2 - 0.004, bt=RING_MID["bt"] + lw / 2 - 0.004,
                            bb=RING_MID["bb"] + lw / 2 - 0.004)))
    K.fill(wing, WHITE)
    K.unclip()
    brand(K)


# ---- V2: gevuld silhouet van het echte embleem (variabele chroomband)
def v2(K):
    band = ring_ops(RING_OUT) + ring_ops(RING_IN, ccw=True)
    K.fill(band, WHITE, evenodd=True)
    wing = half_to_sym(wing_traced())
    # vleugel tot in de band laten lopen: punten iets naar buiten verlengen
    K.fill(wing, WHITE)
    brand(K)


# ---- V3: alleen de vleugel, breed en elegant
def v3(K):
    left = [("M", (0.0, 0.0)),
            ("C", (-0.28, -0.22), (-0.92, -0.30), (-1.46, -0.60)),            # bovenrand, licht S
            ("C", (-1.10, -0.27), (-0.56, -0.06), (-0.22, 0.03)),             # onderrand, dik in het midden
            ("C", (-0.115, 0.058), (-0.025, 0.15), (0.0, 0.31))]               # naar de punt (G1-aansluiting)
    K.fill(half_to_sym(left), WHITE)
    brand(K, y=330, dot=True)


# ---- V4: hairline, dubbele contour (inline)
def v4(K):
    outer = Polygon(sample(ring_ops(RING_OUT))[0])
    inner = Polygon(sample(ring_ops(RING_IN))[0])
    band = outer.difference(inner)
    wing = Polygon(sample(half_to_sym(wing_traced()))[0]).buffer(0)
    shape = band.union(wing.intersection(outer)).buffer(0)
    inset = shape.buffer(-0.038, join_style=2, mitre_limit=3.0).simplify(0.0008)
    lw = 1.6
    K.stroke(shapely_ops(shape.simplify(0.0008)), WHITE, lw)
    K.stroke(shapely_ops(inset), WHITE, lw * 0.85, alpha=0.75)
    brand(K)


# ---- V5: geometrisch-minimaal (echte ellips + facetvleugel, los van de ring)
def v5(K):
    a, b = 0.93, 0.78
    ring = oval(a, b, b, kt=0.5523)
    K.stroke(ring, WHITE, 0.06 * K.S)
    left = [("M", (0.0, 0.0)),
            ("L", (-0.76, -0.40)),
            ("L", (-0.83, -0.22)),
            ("L", (-0.14, 0.095)),
            ("L", (0.0, 0.35))]
    K.fill(half_to_sym(left), WHITE)
    brand(K)


# ---- V6: kalligrafisch (ring met pendikte-verloop, rode punt)
def v6(K):
    outer = oval(1.0, 0.84, 0.855, kt=0.63, kb=0.65)
    inner = oval(0.86, 0.80, 0.815, kt=0.60, kb=0.62, ccw=True)
    K.fill(outer + inner, WHITE, evenodd=True)
    left = [("M", (0.0, 0.0)),
            ("C", (-0.16, -0.135), (-0.50, -0.27), (-0.92, -0.47)),
            ("L", (-0.95, -0.25)),
            ("C", (-0.58, -0.06), (-0.10, -0.08), (0.0, 0.30))]
    K.clip_to(oval(0.86, 0.80, 0.815, kt=0.60, kb=0.62))
    K.fill(half_to_sym(left), RED)
    K.unclip()
    brand(K, dot=False)


VARIANTS = [
    ("v1", "plat 2D", v1),
    ("v2", "silhouet", v2),
    ("v3", "alleen vleugel", v3),
    ("v4", "hairline inline", v4),
    ("v5", "geometrisch", v5),
    ("v6", "kalligrafisch", v6),
]


def render(fn, surface):
    c = cairo.Context(surface)
    c.set_source_rgb(0, 0, 0); c.paint()
    c.set_antialias(cairo.ANTIALIAS_BEST)
    fn(Canvas(c))
    return surface


def main():
    os.makedirs(os.path.join(HERE, "stills"), exist_ok=True)
    os.makedirs(os.path.join(HERE, "svg"), exist_ok=True)
    pngs = []
    for name, label, fn in VARIANTS:
        s = render(fn, cairo.ImageSurface(cairo.FORMAT_RGB24, W, H))
        p = os.path.join(HERE, "stills", f"logo-{name}.png")
        s.write_to_png(p); pngs.append((p, label))
        sv = cairo.SVGSurface(os.path.join(HERE, "svg", f"logo-{name}.svg"), W, H)
        render(fn, sv); sv.finish()
    sheet(pngs)
    print("ok")


def sheet(pngs):
    cw, ch = 480, 288
    pad, head, lab = 16, 150, 30
    SW = 3 * cw + 4 * pad
    SH = head + 2 * (ch + lab) + 3 * pad
    out = Image.new("RGB", (SW, SH), (14, 15, 17))
    d = ImageDraw.Draw(out)
    fbig = ImageFont.truetype(os.path.join(FONTDIR, "TipperarySemibold.ttf"), 24)
    fsm = ImageFont.truetype(os.path.join(FONTDIR, "Tipperary.ttf"), 18)
    # echt embleem klein linksboven
    plate = Image.open(os.path.join(os.environ.get("MZD_STOCK", os.path.join(HERE, "..", "stock")), "splash/plate.png")).crop((264, 118, 536, 352))
    plate = plate.resize((int(272 * 0.52), int(234 * 0.52)), Image.LANCZOS)
    out.paste(plate, (pad, pad))
    d.text((pad + plate.width + 18, pad + 22), "Mazda-embleem: 6 platte varianten (still, 800x480)",
           font=fbig, fill=WHITE)
    d.text((pad + plate.width + 18, pad + 62), "links: het echte embleem (frame 1 van de fabrieks-TranLogo.ivf)",
           font=fsm, fill=GREY)
    for i, (p, label) in enumerate(pngs):
        r, col = divmod(i, 3)
        x = pad + col * (cw + pad)
        y = head + pad + r * (ch + lab + pad)
        im = Image.open(p).resize((cw, ch), Image.LANCZOS)
        out.paste(im, (x, y + lab))
        d.text((x, y + 4), f"{i + 1}", font=fbig, fill=RED)
        d.text((x + 26, y + 8), label, font=fsm, fill=WHITE)
    out.save(os.path.join(HERE, "stills", "logo-varianten.png"))


if __name__ == "__main__":
    main()
