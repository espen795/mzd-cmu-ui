"""Mazda3 (BP, 2019+) frontaanzicht als lijntekening, voor splash-concept K1.

Eigen tekening; proporties afgelezen van de frontale Mazda3-afbeelding in het eco-scherm
(a screenshot of the stock eco screen). Coordinates are those of that screenshot
(800x480), embleem op (400, 258), breedte ~34 px. Alleen de linkerhelft is getekend; strokes
met mirror=True worden gespiegeld om x = 400, zodat elke lijn vanaf het midden naar buiten
"getekend" kan worden.

Gewicht: main = contour, detail = binnenlijnen, faint = suggestie (vouwen, grond).
order (0..1) = volgorde van intekenen (van het embleem naar buiten).
"""
import numpy as np

EMBLEM = (400.0, 258.0)
EMBLEM_W = 34.0          # breedte van het embleem in deze coordinaten
CX = 400.0


def S(name, pts, w="main", closed=False, mirror=True, order=0.5, kind="line"):
    return dict(name=name, pts=[tuple(map(float, p)) for p in pts], w=w, closed=closed,
                mirror=mirror, order=order, kind=kind)


STROKES = [
    # grille: bovenlijn loopt door in de koplamp-bovenrand (BP-signatuur), dan de zijkant omlaag
    S("grille", [(400, 238), (362, 239), (328, 241), (304, 245), (292, 251), (289, 263),
                 (292, 280), (301, 297), (315, 311), (343, 320), (400, 322)], order=0.00),
    S("grille_in", [(400, 244), (360, 245), (330, 247), (306, 251), (298, 258), (297, 268),
                    (301, 284), (309, 298), (322, 308), (348, 315), (400, 317)], w="faint", order=0.05),
    # koplamp (gesloten), lens-ring, DRL-strip
    S("lamp", [(296, 251), (275, 242), (248, 232), (222, 224), (201, 219), (198, 230),
               (202, 244), (212, 254), (232, 260), (258, 260), (283, 257), (296, 251)],
      closed=False, order=0.18),
    S("lens", [], w="detail", order=0.28, kind="lens"),
    S("drl", [(293, 251), (272, 243), (246, 234), (222, 227), (205, 223), (202, 233), (206, 245)],
      w="faint", order=0.30, kind="drl"),
    # motorkap-vouwen en spatbord
    S("hood_crease", [(334, 153), (316, 174), (296, 200), (276, 224), (266, 236)], w="faint", order=0.40),
    S("fender", [(236, 156), (222, 176), (210, 198), (201, 218)], w="detail", order=0.45),
    # zijkant en onderkant bumper
    S("side", [(201, 219), (197, 240), (195, 270), (196, 305), (199, 335), (206, 356),
               (232, 366), (275, 371), (335, 373), (400, 374)], order=0.35),
    S("intake", [(400, 347), (338, 346), (296, 341), (272, 330), (250, 318)], w="detail", order=0.30),
    S("garnish", [(207, 280), (219, 301), (238, 320), (258, 334), (276, 342)], w="faint", order=0.38),
    S("lower_lip", [(400, 362), (330, 361), (280, 358)], w="faint", order=0.36),
    # voorruit, dak + A-stijl, spiegel
    S("windshield", [(400, 80), (342, 81), (307, 85), (287, 104), (267, 129), (252, 150),
                     (300, 149), (400, 148)], w="detail", order=0.60),
    S("roof", [(400, 66), (352, 67), (316, 71), (293, 79), (277, 95), (262, 117), (248, 140),
               (238, 155)], order=0.62),
    S("mirror", [(242, 146), (226, 135), (208, 134), (197, 141), (196, 152), (209, 159),
                 (232, 157), (242, 150)], order=0.70),
    # banden en grondlijn
    S("tyre", [(199, 352), (199, 391), (229, 394), (233, 368)], w="detail", order=0.75),
    S("ground", [(400, 397), (300, 397), (200, 397), (110, 397)], w="faint", order=0.80, kind="ground"),
]

LENS_C = (233.0, 243.0)
LENS_R = (12.0, 9.5)


def catmull(pts, closed=False, n=10):
    P = np.asarray(pts, float)
    if len(P) < 3:
        return P
    if closed:
        P = np.vstack([P[-1], P, P[0], P[1]])
    else:
        P = np.vstack([2 * P[0] - P[1], P, 2 * P[-1] - P[-2]])
    out = []
    for i in range(1, len(P) - 2):
        p0, p1, p2, p3 = P[i - 1], P[i], P[i + 1], P[i + 2]
        t = np.linspace(0, 1, n, endpoint=False)[:, None]
        out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t ** 2
                          + (-p0 + 3 * p1 - 3 * p2 + p3) * t ** 3))
    out.append(P[-2][None])
    return np.vstack(out)


def lens_pts(c=LENS_C, r=LENS_R, n=64, start=0.0):
    a = start + np.linspace(0, 2 * np.pi, n)
    return np.stack([c[0] + r[0] * np.cos(a), c[1] + r[1] * np.sin(a)], 1)


def mirror_pts(P):
    Q = np.asarray(P, float).copy()
    Q[:, 0] = 2 * CX - Q[:, 0]
    return Q


def paths():
    """Lijst (stroke, [dichte polylines in ref-coordinaten]) - links en gespiegeld rechts."""
    res = []
    for s in STROKES:
        if s["kind"] == "lens":
            L = lens_pts(start=np.pi)
        else:
            L = catmull(s["pts"], s["closed"])
        polys = [L]
        if s["mirror"]:
            polys.append(mirror_pts(L))
        res.append((s, polys))
    return res


def lamp_polys():
    """Gesloten koplamp-vormen (links, rechts) in ref-coordinaten, voor de lichtvulling."""
    L = catmull([s for s in STROKES if s["name"] == "lamp"][0]["pts"], closed=False)
    return [L, mirror_pts(L)]


def grille_poly():
    g = catmull([s for s in STROKES if s["name"] == "grille_in"][0]["pts"])
    return np.vstack([g, mirror_pts(g)[::-1]])
