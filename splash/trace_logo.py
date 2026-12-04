#!/usr/bin/env python3
"""Haal het echte Mazda-embleem uit de fabrieksvideo en meet het silhouet.

Source: TranLogo.ivf from YOUR OWN CMU dump (frame 1 = frontal chrome logo, pixel-identical
aan het laatste frame van LoopLogo.ivf, dus naadloze aansluiting firmware -> splash).

Uitvoer (in splash/ref/):
  plate.png        frame 1 ongewijzigd (800x480) = beginbeeld van de animatie
  logo_alpha.png   masker van het chroomembleem (ring + vleugel, zonder reflectie)
  trace.json       gemeten geometrie in schermpixels: ring buiten/binnen/midden,
                   vleugel-boven- en onderrand (bezier-fit, gespiegeld), contourpunten
En stills/check-overlay.png: nieuwe lijn over het echte logo.

Gebruik: tools/rawenv/bin/python -I projects/mazda-mzd/splash/trace_logo.py
"""
import json
import os
import subprocess
import sys
import tempfile

import cv2
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(os.environ.get("MZD_STOCK", os.path.join(HERE, "..", "stock")), "v74/jci/resources/ TranLogo.ivf")
SRC = os.path.join(os.environ.get("MZD_STOCK", os.path.join(HERE, "..", "stock")), "v74/jci/resources", "TranLogo.ivf")
REF = os.path.join(os.environ.get("MZD_STOCK", os.path.join(HERE, "..", "stock")), "splash")   # outputs go here (never committed)
CX = 399.5          # symmetrie-as (midden bbox 284..515)
CY = 236.0          # polair middelpunt voor de ringfit
THR = 12            # drempel boven geschatte achtergrond
REFL_Y = 345        # alles hieronder = reflectie


def frame1(name):
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "f.png")
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", os.path.join(SRC, name),
                        "-frames:v", "1", p], check=True)
        return cv2.imread(p)


def bg_model(g):
    rough = (cv2.GaussianBlur(g, (0, 0), 1.2) > 58).astype(np.uint8)
    rough[REFL_Y - 5:] = 0
    rough = cv2.dilate(rough, np.ones((9, 9), np.uint8))
    bg = cv2.inpaint(g.astype(np.uint8), rough * 255, 15, cv2.INPAINT_TELEA).astype(np.float32)
    return cv2.GaussianBlur(bg, (0, 0), 8), rough


def contours(mask):
    cs, h = cv2.findContours(mask, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE)
    cs = [c[:, 0, :].astype(float) for c in cs if cv2.contourArea(c) > 50]
    cs.sort(key=len, reverse=True)
    outer = cs[0]
    holes = sorted(cs[1:], key=lambda c: c[:, 1].min())
    return outer, holes[0], holes[1]


# ---------------------------------------------------------------- ring: even Fourier-reeks in polaire hoek
def polar(pts):
    dx, dy = pts[:, 0] - CX, pts[:, 1] - CY
    phi = np.abs(np.arctan2(dx, -dy))       # 0 = boven, pi = onder; |.| = spiegelsymmetrie
    return phi, np.hypot(dx, dy)


def fit_r(pts, K=9, iters=6):
    phi, r = polar(pts)
    A = np.stack([np.cos(k * phi) for k in range(K)], 1)
    w = np.ones_like(r)
    for _ in range(iters):           # IRLS (Huber-achtig) tegen uitschieters
        c, *_ = np.linalg.lstsq(A * w[:, None], r * w, rcond=None)
        res = r - A @ c
        s = 1.4826 * np.median(np.abs(res)) + 1e-6
        w = 1 / np.maximum(1, np.abs(res) / (1.5 * s))
    return c, res


def curve_r(c, n=720):
    t = np.linspace(0, 2 * np.pi, n, endpoint=False)          # start boven, met de klok mee
    phi = np.where(t <= np.pi, t, 2 * np.pi - t)
    r = sum(ck * np.cos(k * phi) for k, ck in enumerate(c))
    return np.stack([CX + r * np.sin(t), CY - r * np.cos(t)], 1)


# ---------------------------------------------------------------- vleugel: cubic bezier-fit, vaste eindpunten
def bez(p0, p1, p2, p3, n=80):
    t = np.linspace(0, 1, n)[:, None]
    return (1 - t) ** 3 * p0 + 3 * (1 - t) ** 2 * t * p1 + 3 * (1 - t) * t * t * p2 + t ** 3 * p3


def fit_bez(pts, p0, p3, iters=8):
    pts = np.asarray(pts, float)
    d = np.sqrt((np.diff(pts, axis=0) ** 2).sum(1))
    t = np.concatenate([[0], np.cumsum(d)]); t /= t[-1]
    for _ in range(iters):
        b1, b2 = 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t * t
        rhs = pts - ((1 - t) ** 3)[:, None] * p0 - (t ** 3)[:, None] * p3
        A = np.stack([b1, b2], 1)
        sol, *_ = np.linalg.lstsq(A, rhs, rcond=None)
        p1, p2 = sol
        dense = bez(p0, p1, p2, p3, 400)
        tt = np.linspace(0, 1, 400)
        idx = np.argmin(((pts[:, None, :] - dense[None]) ** 2).sum(2), 1)
        t = tt[idx]
    dense = bez(p0, p1, p2, p3, 400)
    err = np.sqrt(((pts[:, None, :] - dense[None]) ** 2).sum(2).min(1))
    return np.array([p0, p1, p2, p3]), err


def intersect(poly_a, poly_b):
    """Eerste snijpunt (benadering: dichtstbijzijnd puntpaar) van twee polylines."""
    D = ((poly_a[:, None, :] - poly_b[None]) ** 2).sum(2)
    i, j = np.unravel_index(np.argmin(D), D.shape)
    return poly_a[i], i, j


def mirror(p):
    p = np.array(p, float).copy()
    p[..., 0] = 2 * CX - p[..., 0]
    return p


def sym(pts):
    """Linker- en gespiegelde rechterhelft samen (embleem is symmetrisch)."""
    L = pts[pts[:, 0] <= CX]
    R = mirror(pts[pts[:, 0] > CX])
    return np.vstack([L, R])


def main():
    os.makedirs(REF, exist_ok=True)
    plate = frame1("TranLogo.ivf")
    g = cv2.cvtColor(plate, cv2.COLOR_BGR2GRAY).astype(np.float32)
    bg, rough = bg_model(g)
    d = cv2.GaussianBlur(g, (0, 0), 0.8) - bg
    m = (d > THR).astype(np.uint8)
    m[REFL_Y:] = 0
    m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, np.ones((3, 3), np.uint8))
    n, lab, st, _ = cv2.connectedComponentsWithStats(m)
    m = (lab == 1 + np.argmax(st[1:, 4])).astype(np.uint8)
    outer, upper, lower = contours(m)

    # --- ring buiten: buitencontour, zonder de twee donkere deuken onderin
    o = sym(outer)
    c_out, _ = fit_r(o)
    # --- ring binnen: bovenste gat = ringbinnenkant boven de vleugeltop;
    #     onderste gat = ringbinnenkant zijkant/onder (vleugelonderrand en onderpunt weg)
    u = sym(upper)
    u_ring = u[(u[:, 1] < 186) | (u[:, 0] < 323)]
    u_ring = u_ring[u_ring[:, 1] < 0.0 + np.interp(u_ring[:, 0], [320, 400], [192, 236]) - 3]
    lo = sym(lower)
    lo_ring = lo[((lo[:, 1] > 262) & (np.abs(lo[:, 0] - CX) > 25)) | (lo[:, 1] > 300) | (lo[:, 0] < 311)]
    c_in, res_in = fit_r(np.vstack([u_ring, lo_ring]))
    ring_out, ring_in = curve_r(c_out), curve_r(c_in)
    c_mid = (c_out + c_in) / 2
    ring_mid = curve_r(c_mid)

    # --- vleugel bovenrand (dal-lijn van de M) en onderrand, linkerhelft; gemeten punten
    # bovenrand = onderkant bovenste gat tussen ringbinnenkant en midden-V (met dunne rugrand)
    top_pts = u[(u[:, 0] >= 323) & (u[:, 1] >= np.interp(u[:, 0], [320, 400], [186, 226]))]
    top_pts = top_pts[top_pts[:, 0] <= CX]
    # spike bij x 374..390 (donkere vouw) weg: houd per x de laagste y
    tp = []
    for x in np.unique(np.round(top_pts[:, 0])):
        s = top_pts[np.abs(top_pts[:, 0] - x) < 0.5]
        tp.append((x, s[:, 1].max()))
    tp = np.array(tp)
    # onderrand: uit verticale profielen (helder vlak + zwakke onderrand), zie ONTWERP.md
    bot_meas = np.array([(312, 213), (320, 220), (332, 224), (344, 227), (360, 231), (376, 236),
                         (384, 241), (392, 252), (397, 264), (399.5, 272)], float)
    apex = np.array([CX, 236.0])        # top van de V (bovenrand komt samen)
    tipb = np.array([CX, 272.0])        # onderpunt vleugel

    # verleng boven- en onderrand naar de ringmiddellijn
    ytop = np.polyfit(tp[:, 0], tp[:, 1], 2)
    xs = np.linspace(290, CX, 600)
    top_line = np.stack([xs, np.polyval(ytop, xs)], 1)
    left_ring = ring_mid[(ring_mid[:, 0] < CX - 60) & (ring_mid[:, 1] < CY + 20)]
    T0, *_ = intersect(top_line, left_ring)
    ybot = np.polyfit(bot_meas[:4, 0], bot_meas[:4, 1], 1)
    xb = np.linspace(285, 330, 400)
    B0, *_ = intersect(np.stack([xb, np.polyval(ybot, xb)], 1), left_ring)

    top_bz, top_err = fit_bez(np.vstack([T0, tp[tp[:, 0] > T0[0]], apex]), T0, apex)
    bot_bz, bot_err = fit_bez(np.vstack([B0, bot_meas, tipb]), B0, tipb)

    # ringstuk tussen T0 en B0 (hoort bij de vleugel-omtrek)
    _, _, iT = intersect(T0[None], ring_mid)
    _, _, iB = intersect(B0[None], ring_mid)

    cv2.imwrite(os.path.join(REF, "plate.png"), plate)  # REF = stock/splash/
    cv2.imwrite(os.path.join(REF, "logo_alpha.png"), m * 255)

    out = dict(
        source="TranLogo.ivf frame 1 (gui-dump 2026-11-01), 800x480",
        center=[CX, CY],
        ring_fourier=dict(outer=c_out.tolist(), inner=c_in.tolist(), mid=c_mid.tolist()),
        ring_mid_start="boven midden, met de klok mee, 720 punten",
        wing_top_bezier_left=top_bz.tolist(),
        wing_bottom_bezier_left=bot_bz.tolist(),
        ring_idx_T0=int(iT), ring_idx_B0=int(iB),
        fit_error_px=dict(top_max=float(top_err.max()), top_mean=float(top_err.mean()),
                          bottom_max=float(bot_err.max()), bottom_mean=float(bot_err.mean()),
                          ring_inner_mad=float(np.median(np.abs(res_in)))),
        contour_outer=outer[::2].round(1).tolist(),
        contour_hole_upper=upper[::2].round(1).tolist(),
        contour_hole_lower=lower[::2].round(1).tolist(),
    )
    with open(os.path.join(REF, "trace.json"), "w") as f:
        json.dump(out, f)
    print("fit:", json.dumps(out["fit_error_px"]))
    check_overlay(plate)
    print("T0", T0.round(1), "B0", B0.round(1), "ring top/bot mid y",
          ring_mid[0].round(1), ring_mid[360].round(1))


def check_overlay(plate):
    """stills/check-overlay.png: links het echte logo met de nieuwe lijn erover (rood),
    plus de gemeten contour (groen, dun); rechts de nieuwe platte lijn alleen."""
    sys.path.insert(0, HERE)
    import geom as G
    R = G.RealLogo()
    S, x0, y0, x1, y1 = 4, 270, 125, 530, 345
    def P(p):
        return np.round((np.asarray(p) - [x0, y0]) * S * 16).astype(np.int32)
    base = cv2.resize(plate[y0:y1, x0:x1], None, fx=S, fy=S, interpolation=cv2.INTER_CUBIC)
    a = base.copy()
    for cc in R.contours():
        cv2.polylines(a, [P(cc)], True, (90, 200, 90), 1, cv2.LINE_AA, 4)
    for pts in (R.ring(), R.wing()):
        cv2.polylines(a, [P(pts)], False, (46, 16, 200), 3, cv2.LINE_AA, 4)
    b = np.zeros_like(base)
    for pts in (R.ring(), R.wing()):
        cv2.polylines(b, [P(pts)], False, (245, 243, 242), int(round(2.8 * S)), cv2.LINE_AA, 4)
    gap = np.zeros((base.shape[0], 16, 3), np.uint8)
    img = np.hstack([a, gap, b])
    bar = np.zeros((44, img.shape[1], 3), np.uint8)
    cv2.putText(bar, "echt embleem (TranLogo.ivf fr.1) + nieuwe lijn (rood) + gemeten contour (groen)",
                (10, 29), cv2.FONT_HERSHEY_SIMPLEX, 0.7, (220, 220, 220), 1, cv2.LINE_AA)
    cv2.putText(bar, "nieuw: platte monoline", (base.shape[1] + 30, 29), cv2.FONT_HERSHEY_SIMPLEX, 0.7,
                (220, 220, 220), 1, cv2.LINE_AA)
    os.makedirs(os.path.join(HERE, "stills"), exist_ok=True)
    out = os.path.join(HERE, "stills", "check-overlay.png")
    cv2.imwrite(out, np.vstack([bar, img]))
    print(out)


if __name__ == "__main__":
    main()
