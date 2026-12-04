"""Logo-geometrie voor de splash.

v1 (bovenste deel): eigen gestileerde tekening, alleen nog gebruikt door de afgevallen varianten B/C.
v2 (RealLogo): measured from the real factory emblem, see trace_logo.py and stock/splash/trace.json.

Alles in genormaliseerde eenheden: ovaal-ring met rx = 1.0. `to_px()` zet om naar
schermpixels. Oud = 3D-chroom vleugel-M in ovaal (gevuld). Nieuw = platte lijn-variant
van hetzelfde silhouet (monoline, B2-stijl).
"""
import numpy as np

# --- palet (B2-UI, zie ONTWERP.md) ---
BG = (0x00, 0x00, 0x00)
BG_GLOW = (0x16, 0x18, 0x1C)
LINE = (0xF2, 0xF3, 0xF5)      # B2 primaire tekst
GREY = (0x9A, 0xA1, 0xAA)      # B2 secundaire tekst
DIM = (0x4D, 0x52, 0x5A)       # B2 scheidingslijn
RED = (0xC8, 0x10, 0x2E)       # B2 accent (Mazda-rood)

# ring
RING_RX, RING_RY = 1.00, 0.78
RING_IN_RX, RING_IN_RY = 0.885, 0.675   # binnenrand chroomband


def cubic(p0, p1, p2, p3, n=60):
    t = np.linspace(0.0, 1.0, n)[:, None]
    p0, p1, p2, p3 = map(np.asarray, (p0, p1, p2, p3))
    return ((1 - t) ** 3) * p0 + 3 * ((1 - t) ** 2) * t * p1 + 3 * (1 - t) * t * t * p2 + t ** 3 * p3


def _mirror(pts):
    m = np.array(pts, dtype=float).copy()
    m[:, 0] *= -1
    return m


# Vleugel-M (meeuwvleugel): punt onderin, twee bladen die naar de ring uitwaaieren;
# de bovenrand (tip -> dal -> piek -> dal -> tip) vormt de "M".
BOTTOM = (0.0, 0.665)
TIP = (-0.785, -0.345)
VALLEY = (-0.15, 0.235)
PEAK = (0.0, 0.075)


def wing_outline():
    """Gesloten silhouet (start in PEAK, eerst naar links)."""
    a = cubic(PEAK, (-0.025, 0.15), (-0.07, 0.235), VALLEY)             # piek -> dal L
    b = cubic(VALLEY, (-0.34, 0.235), (-0.60, -0.04), TIP)             # dal -> vleugeltip L
    c = cubic(TIP, (-0.76, 0.12), (-0.34, 0.56), BOTTOM)               # tip -> onderpunt (buitenrand)
    left = np.vstack([a, b[1:], c[1:]])
    right = _mirror(left[::-1])                                         # onderpunt -> tip R -> dal R -> piek
    return np.vstack([left, right[1:]])


def ellipse(rx, ry, n=360, start=-np.pi / 2, sign=1):
    t = start + sign * np.linspace(0, 2 * np.pi, n)
    return np.stack([rx * np.cos(t), ry * np.sin(t)], axis=1)


class Layout:
    """Plaatsing op 800x480."""

    def __init__(self, w=800, h=480, scale=1.0):
        self.w, self.h = int(w * scale), int(h * scale)
        self.s = scale
        self.cx, self.cy = self.w / 2, 205 * scale
        self.r = 150 * scale            # px per genormaliseerde eenheid
        self.word_y = 392 * scale       # baseline-midden woordmerk

    def px(self, pts, zoom=1.0):
        pts = np.asarray(pts, dtype=float)
        return np.stack([self.cx + pts[:, 0] * self.r * zoom, self.cy + pts[:, 1] * self.r * zoom], axis=1)


# ---------------------------------------------------------------- echt embleem (v2)
class RealLogo:
    """Geometry measured from the real factory emblem (stock/splash/trace.json, see trace_logo.py).
    Alle coördinaten in schermpixels (800x480), dezelfde plek als in TranLogo.ivf."""

    def __init__(self, path=None):
        import json
        import os
        path = path or os.path.join(os.path.dirname(os.path.abspath(__file__)), "ref", "trace.json")
        with open(path) as f:
            self.d = json.load(f)
        self.cx, self.cy = self.d["center"]

    def ring(self, which="mid", n=720):
        c = self.d["ring_fourier"][which]
        t = np.linspace(0, 2 * np.pi, n, endpoint=False)
        phi = np.where(t <= np.pi, t, 2 * np.pi - t)
        r = sum(ck * np.cos(k * phi) for k, ck in enumerate(c))
        pts = np.stack([self.cx + r * np.sin(t), self.cy - r * np.cos(t)], 1)
        return np.vstack([pts, pts[:1]])           # gesloten, start/eind boven midden

    def _mir(self, p):
        p = np.array(p, float).copy()
        p[..., 0] = 2 * self.cx - p[..., 0]
        return p

    def wing(self, n=90):
        """Gesloten vleugelomtrek, start in de V-top (midden boven), eerst naar links:
        V-top -> bovenrand L -> (langs ring) -> onderrand L -> onderpunt -> onderrand R
        -> (langs ring) -> bovenrand R -> V-top."""
        top = cubic(*self.d["wing_top_bezier_left"], n=n)          # T0 -> V-top
        bot = cubic(*self.d["wing_bottom_bezier_left"], n=n)       # B0 -> onderpunt
        ring = self.ring()
        iT, iB = self.d["ring_idx_T0"], self.d["ring_idx_B0"]
        # ringindex loopt met de klok mee vanaf boven: links = hoge indices; T0 boven B0 => iT > iB
        seg = ring[iB:iT + 1][::-1]                                   # T0 -> B0 langs de ring
        left = np.vstack([top[::-1], seg[1:], bot[1:]])               # V-top -> ... -> onderpunt
        right = self._mir(left[::-1])                                 # onderpunt -> ... -> V-top
        return np.vstack([left, right[1:]])

    def wing_edges(self, n=90):
        """Alleen de vleugelranden (zonder ringstuk), voor de overlay-check."""
        top = cubic(*self.d["wing_top_bezier_left"], n=n)
        bot = cubic(*self.d["wing_bottom_bezier_left"], n=n)
        return [top, bot, self._mir(top), self._mir(bot)]

    def contours(self):
        return [np.array(self.d[k]) for k in ("contour_outer", "contour_hole_upper", "contour_hole_lower")]


def arclen(pts):
    d = np.sqrt((np.diff(pts, axis=0) ** 2).sum(1))
    return np.concatenate([[0.0], np.cumsum(d)])


def sub_path(pts, l0, l1):
    """Deel van een polyline tussen booglengte l0..l1 (px)."""
    L = arclen(pts)
    l0, l1 = max(0.0, l0), min(L[-1], l1)
    if l1 <= l0:
        return None
    keep = (L > l0) & (L < l1)
    p0 = np.array([np.interp(l0, L, pts[:, 0]), np.interp(l0, L, pts[:, 1])])
    p1 = np.array([np.interp(l1, L, pts[:, 0]), np.interp(l1, L, pts[:, 1])])
    return np.vstack([p0, pts[keep], p1])


def point_at(pts, l):
    L = arclen(pts)
    return np.interp(l, L, pts[:, 0]), np.interp(l, L, pts[:, 1])
