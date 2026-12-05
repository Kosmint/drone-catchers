"""Chapter 2 (Near Space) sky art, in the approved flat low-poly demo look (#338).

Same drawing rules as art/demo_sky.py (flat faceted shapes, light from the upper right, rendered
at 4x and downsampled):
  moon_big.png      a large faceted Moon with cratered facets (Moon Approach)
  rock_N.png        6 faceted asteroid sprites (Asteroid Belt)
  satellite_N.png   2 satellite sprites (Low Orbit): body + solar wings
  station.png       a small space station (Low Orbit): modules, truss, panels
  dustglow.png      a soft warm dust band (Asteroid Belt)
  preview_<zone>.png  a mock composition per zone, to judge the look before Studio
The Earth below Low Orbit reuses demo_sky's earth tiles (drawn larger in game).

Usage: python art/ch2_sky.py   -> art/out/ch2/*.png + meta.json
"""
import json
import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

import demo_sky as base

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out", "ch2")
os.makedirs(OUT, exist_ok=True)
SS = base.SS
hexc = base.hexc

LIGHT = np.array([0.55, 0.62, 0.56])  # upper right, toward the viewer
LIGHT /= np.linalg.norm(LIGHT)


def finish(img, name):
    w, h = img.size
    img = img.resize((w // SS, h // SS), Image.LANCZOS)
    img.save(os.path.join(OUT, name))
    return img


def facet_shade(col, nrm, lo=0.62, hi=1.08):
    k = lo + (hi - lo) * max(0.0, float(nrm @ LIGHT))
    return tuple(int(max(0, min(255, c * k))) for c in col) + (255,)


def blend(col, to, a):
    return tuple(int(c + (t - c) * a) for c, t in zip(col[:3], to)) + (255,)


def sphere_facets(d, cx, cy, r, rings, segs, colour_for, rnd, jitter=0.0, night=None):
    """A faceted disc: a lat/lon grid on the front hemisphere, each triangle flat-shaded."""
    pts = {}
    for i in range(rings + 1):
        la = -90 + 180 * i / rings
        for j in range(segs + 1):
            lo = -90 + 180 * j / segs
            if 0 < i < rings and 0 < j < segs:
                la_j = la + rnd.uniform(-jitter, jitter)
                lo_j = lo + rnd.uniform(-jitter, jitter)
            else:
                la_j, lo_j = la, lo
            pts[(i, j)] = (lo_j, la_j)

    def proj(lo, la):
        a, b = math.radians(lo), math.radians(la)
        n = np.array([math.cos(b) * math.sin(a), math.sin(b), math.cos(b) * math.cos(a)])
        return (cx + n[0] * r) * SS, (cy - n[1] * r) * SS, n

    for i in range(rings):
        for j in range(segs):
            a, b, c, e = pts[(i, j)], pts[(i, j + 1)], pts[(i + 1, j + 1)], pts[(i + 1, j)]
            for tri in ((a, b, c), (a, c, e)):
                p = [proj(*q) for q in tri]
                nrm = sum(q[2] for q in p) / 3
                lo = sum(q[0] for q in tri) / 3
                la = sum(q[1] for q in tri) / 3
                fill = facet_shade(colour_for(lo, la, rnd), nrm)
                if night is not None:
                    fill = blend(fill, NIGHT_TINT, night(nrm))
                d.polygon([(q[0], q[1]) for q in p], fill=fill)
    return proj


# --------------------------------------------------------------------------- Moon Approach
MOON_BASE = [hexc("#d9d4e6"), hexc("#cfc9de"), hexc("#e2ddec")]
NIGHT_TINT = (26, 22, 58)
MOON_SUN = np.array([0.80, 0.45, 0.40])  # the terminator's sun: upper right, more from the side
MOON_SUN /= np.linalg.norm(MOON_SUN)


def moon_night(nrm):
    # how far into the night side a facet is, in flat steps (#404): a faceted terminator
    lam = float(np.asarray(nrm) @ MOON_SUN) / max(1e-6, float(np.linalg.norm(nrm)))
    return 0.80 if lam < -0.18 else 0.60 if lam < 0.0 else 0.32 if lam < 0.16 else 0.0
MOON_MARE = hexc("#a9a3c2")
MOON_MARIA = [(-30, 20, 26), (18, 32, 18), (10, -18, 22), (-42, -26, 12)]  # (lon, lat, radius deg)
MOON_CRATERS = [(-55, 48, 9), (40, -44, 11), (55, 10, 7), (-12, -52, 8), (28, 58, 6), (-62, -8, 7), (2, 6, 5)]


def render_moon_big():
    r = 470.0
    W = H = 1000
    cx, cy = W / 2, H / 2
    img = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    rnd = random.Random(31)

    def colour(lo, la, rnd):
        for (mlo, mla, mr) in MOON_MARIA:
            if (lo - mlo) ** 2 + (la - mla) ** 2 < mr * mr:
                return MOON_MARE
        return MOON_BASE[rnd.randrange(3)]

    proj = sphere_facets(d, cx, cy, r, 26, 26, colour, rnd, jitter=2.2, night=moon_night)
    # craters (#404): the hand-placed ones plus a seeded scatter of small and mid craters, so the
    # surface reads as cratered at a glance. None closer than their size to another one.
    crater_rnd = random.Random(404)
    craters = list(MOON_CRATERS)
    tries = 0
    while len(craters) < 34 and tries < 4000:
        tries += 1
        lo = crater_rnd.uniform(-74, 74)
        la = crater_rnd.uniform(-72, 72)
        cr = crater_rnd.choice([2.6, 3.2, 3.8, 4.5, 5.5, 7.0])
        if all((lo - o) ** 2 + (la - a) ** 2 > (cr + oc + 2.5) ** 2 for (o, a, oc) in craters):
            craters.append((lo, la, cr))
    # craters: a shallow bowl. The floor is a little darker than the surface; the inner wall
    # facing away from the light (upper right) is in shadow, the one facing it (lower left) is lit.
    for (lo, la, cr) in craters:
        dark = moon_night(proj(lo, la)[2])
        ring = []
        for k in range(12):
            ang = k / 12 * 2 * math.pi
            x, y, _ = proj(lo + math.cos(ang) * cr, la + math.sin(ang) * cr * 0.9)
            ring.append((x, y))
        cxp = sum(p[0] for p in ring) / 12
        cyp = sum(p[1] for p in ring) / 12
        d.polygon(ring, fill=blend(hexc("#c2bcd6"), NIGHT_TINT, dark))
        # shadowed upper-right inner wall: the ring points with angle in (-pi/2 .. pi/6) (screen y down)
        for k in range(12):
            a0, a1 = ring[k], ring[(k + 1) % 12]
            ang = (k + 0.5) / 12 * 2 * math.pi
            inner0 = (cxp + (a0[0] - cxp) * 0.62, cyp + (a0[1] - cyp) * 0.62)
            inner1 = (cxp + (a1[0] - cxp) * 0.62, cyp + (a1[1] - cyp) * 0.62)
            sx, sy = math.cos(ang), -math.sin(ang)  # screen direction of this wall segment
            facing = sx * 0.66 + sy * -0.75  # toward the upper right
            col = hexc("#9d97b8") if facing > 0.2 else (hexc("#e6e2f0") if facing < -0.35 else hexc("#c2bcd6"))
            d.polygon([a0, a1, inner1, inner0], fill=blend(col, NIGHT_TINT, dark))
    # the night side is drawn per facet above (moon_night); here only the rim light
    yy, xx = np.mgrid[0:H * SS:SS, 0:W * SS:SS].astype(np.float32)
    nx = (xx / SS - cx) / r
    ny = (cy - yy / SS) / r
    rr = nx * nx + ny * ny
    inside = rr <= 1
    nz = np.sqrt(np.clip(1 - rr, 0, 1))
    sun = MOON_SUN
    lam = nx * sun[0] + ny * sun[1] + nz * sun[2]
    # rim light: a thin bright edge on the sunlit limb
    rim = np.clip((np.sqrt(rr) - 0.955) / 0.045, 0, 1) * np.clip((lam - 0.05) / 0.35, 0, 1) * inside
    rl = np.zeros((H, W, 4), np.uint8)
    rl[..., :3] = (248, 246, 255)
    rl[..., 3] = (np.minimum(rim, 1.0) * 200).astype(np.uint8)
    rim_img = Image.fromarray(rl, "RGBA").resize(img.size, Image.BILINEAR)
    img = Image.alpha_composite(img, rim_img)
    # clip to the disc
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).ellipse([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS], fill=255)
    img.putalpha(Image.fromarray(np.minimum(np.array(img.getchannel("A")), np.array(mask))))
    out = finish(img, "moon_big.png")
    return {"file": "moon_big.png", "px": list(out.size), "radiusPx": r}


# --------------------------------------------------------------------------- Asteroid Belt
ROCK_COLS = [hexc("#b9a593"), hexc("#a99a8c"), hexc("#c4b19c"), hexc("#9f948c"), hexc("#b5a08a")]


def render_rock(rnd, name, size=256):
    W = H = size
    cx, cy = W / 2, H / 2
    img = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    n = rnd.randint(8, 11)
    stretch = rnd.uniform(0.62, 0.9)
    tilt = rnd.uniform(0, math.pi)
    outline = []
    for k in range(n):
        ang = k / n * 2 * math.pi + rnd.uniform(-0.18, 0.18)
        rr = W * 0.42 * rnd.uniform(0.78, 1.0)
        x, y = math.cos(ang) * rr, math.sin(ang) * rr * stretch
        outline.append((x * math.cos(tilt) - y * math.sin(tilt), x * math.sin(tilt) + y * math.cos(tilt)))
    # an inner ring (pulled toward a raised point off-centre toward the light) splits each slice
    # into a rim facet and a top facet, so the rock reads as a faceted lump
    peak = (W * 0.07, -H * 0.07)
    inner = [(peak[0] + (x - peak[0]) * 0.55 + rnd.uniform(-4, 4), peak[1] + (y - peak[1]) * 0.55 + rnd.uniform(-4, 4)) for x, y in outline]
    col = ROCK_COLS[rnd.randrange(len(ROCK_COLS))]

    def tri(p0, p1, p2, tilt_out):
        mx, my = (p0[0] + p1[0] + p2[0]) / 3, (p0[1] + p1[1] + p2[1]) / 3
        out = np.array([mx - peak[0], -(my - peak[1]), 0.0])
        out /= max(1e-6, np.linalg.norm(out))
        nrm = out * tilt_out + np.array([0, 0, 1.0 - tilt_out * 0.5])
        nrm /= np.linalg.norm(nrm)
        jit = tuple(int(c * rnd.uniform(0.96, 1.04)) for c in col)
        d.polygon([((cx + p[0]) * SS, (cy + p[1]) * SS) for p in (p0, p1, p2)], fill=facet_shade(jit, nrm, 0.55, 1.1))

    for k in range(n):
        o0, o1 = outline[k], outline[(k + 1) % n]
        i0, i1 = inner[k], inner[(k + 1) % n]
        tri(o0, o1, i1, 0.85)
        tri(o0, i1, i0, 0.85)
        tri(peak, i0, i1, 0.35)
    out = finish(img, name)
    return {"file": name, "px": list(out.size)}


def render_dustglow():
    W, H = 1024, 256
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    dy = (yy - H / 2) / (H / 2)
    dx = (xx - W / 2) / (W / 2)
    a = np.exp(-(dy ** 2) * 3.2) * np.clip(1 - np.abs(dx) ** 4, 0, 1) * 0.55
    img = np.zeros((H, W, 4), np.uint8)
    img[..., 0], img[..., 1], img[..., 2] = 255, 196, 140
    img[..., 3] = (a * 255).astype(np.uint8)
    im = Image.fromarray(img, "RGBA")
    im.save(os.path.join(OUT, "dustglow.png"))
    return {"file": "dustglow.png", "px": [W, H]}


# --------------------------------------------------------------------------- Low Orbit
PANEL = hexc("#3d5fa8")
PANEL_LINE = hexc("#9fc2f0")
HULL = [hexc("#e8e6ee"), hexc("#c9c6d4")]
GOLD = hexc("#e0b25a")


def panel(d, x0, y0, x1, y1, cols=4):
    d.polygon([(x0 * SS, y0 * SS), (x1 * SS, y0 * SS), (x1 * SS, y1 * SS), (x0 * SS, y1 * SS)], fill=PANEL + (255,))
    # one lit diagonal half (flat facet look)
    d.polygon([(x0 * SS, y0 * SS), (x1 * SS, y0 * SS), (x1 * SS, y1 * SS)], fill=tuple(min(255, int(c * 1.12)) for c in PANEL) + (255,))
    for k in range(1, cols):
        x = x0 + (x1 - x0) * k / cols
        d.line([(x * SS, y0 * SS), (x * SS, y1 * SS)], fill=PANEL_LINE + (255,), width=2 * SS)
    d.line([(x0 * SS, (y0 + y1) / 2 * SS), (x1 * SS, (y0 + y1) / 2 * SS)], fill=PANEL_LINE + (255,), width=2 * SS)


def box(d, x0, y0, x1, y1, top_col, side_col):
    d.polygon([(x0 * SS, y0 * SS), (x1 * SS, y0 * SS), (x1 * SS, y1 * SS), (x0 * SS, y1 * SS)], fill=side_col + (255,))
    d.polygon([(x0 * SS, y0 * SS), (x1 * SS, y0 * SS), ((x1 - (x1 - x0) * 0.15) * SS, (y0 + (y1 - y0) * 0.35) * SS), ((x0 + (x1 - x0) * 0.15) * SS, (y0 + (y1 - y0) * 0.35) * SS)], fill=top_col + (255,))


def render_satellite(kind, name):
    W, H = 512, 256
    img = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx, cy = W / 2, H / 2
    if kind == 0:
        # boxy comms satellite: gold body, two long wings, a dish
        d.line([((cx - 200) * SS, cy * SS), ((cx + 200) * SS, cy * SS)], fill=HULL[1] + (255,), width=4 * SS)
        panel(d, cx - 230, cy - 34, cx - 70, cy + 34, 5)
        panel(d, cx + 70, cy - 34, cx + 230, cy + 34, 5)
        box(d, cx - 46, cy - 52, cx + 46, cy + 52, tuple(min(255, int(c * 1.1)) for c in GOLD), GOLD)
        d.ellipse([(cx - 22) * SS, (cy - 96) * SS, (cx + 30) * SS, (cy - 56) * SS], fill=HULL[0] + (255,))
        d.line([((cx + 4) * SS, (cy - 56) * SS), ((cx + 4) * SS, (cy - 76) * SS)], fill=HULL[1] + (255,), width=3 * SS)
    else:
        # small science satellite: white cylinder body, angled wings
        d.line([((cx - 170) * SS, cy * SS), ((cx + 170) * SS, cy * SS)], fill=HULL[1] + (255,), width=4 * SS)
        panel(d, cx - 190, cy - 26, cx - 60, cy + 26, 4)
        panel(d, cx + 60, cy - 26, cx + 190, cy + 26, 4)
        box(d, cx - 40, cy - 40, cx + 40, cy + 40, HULL[0], HULL[1])
        d.ellipse([(cx - 14) * SS, (cy - 14) * SS, (cx + 14) * SS, (cy + 14) * SS], fill=hexc("#6fd6ff") + (255,))
    out = finish(img, name)
    return {"file": name, "px": list(out.size)}


def render_station():
    W, H = 1024, 512
    img = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx, cy = W / 2, H / 2
    # main truss
    d.rectangle([(cx - 420) * SS, (cy - 8) * SS, (cx + 420) * SS, (cy + 8) * SS], fill=HULL[1] + (255,))
    for k in range(-20, 21):
        x = cx + k * 21
        d.line([(x * SS, (cy - 8) * SS), ((x + 21) * SS, (cy + 8) * SS)], fill=hexc("#a9a6b8") + (255,), width=2 * SS)
    # four solar wings (two per side)
    for sx in (-1, 1):
        for off in (300, 380):
            x0 = cx + sx * off - 34
            panel(d, x0, cy - 150, x0 + 68, cy - 14, 2)
            panel(d, x0, cy + 14, x0 + 68, cy + 150, 2)
    # central modules (cylinders seen side-on), a node and a cupola
    box(d, cx - 170, cy - 34, cx - 40, cy + 34, HULL[0], HULL[1])
    box(d, cx + 40, cy - 30, cx + 180, cy + 30, HULL[0], HULL[1])
    box(d, cx - 40, cy - 44, cx + 40, cy + 44, tuple(min(255, int(c * 1.1)) for c in GOLD), GOLD)
    box(d, cx - 22, cy - 120, cx + 22, cy - 44, HULL[0], HULL[1])
    d.ellipse([(cx - 14) * SS, (cy - 136) * SS, (cx + 14) * SS, (cy - 108) * SS], fill=hexc("#6fd6ff") + (255,))
    # radiators (white fins)
    for x in (cx - 120, cx + 110):
        d.polygon([(x * SS, (cy + 34) * SS), ((x + 40) * SS, (cy + 34) * SS), ((x + 30) * SS, (cy + 110) * SS), ((x - 10) * SS, (cy + 110) * SS)], fill=hexc("#f2f2f6") + (255,))
    out = finish(img, "station.png")
    return {"file": "station.png", "px": list(out.size)}


# --------------------------------------------------------------------------- previews
def stars(img, rnd, n=160):
    d = ImageDraw.Draw(img)
    W, H = img.size
    for _ in range(n):
        x, y = rnd.uniform(0, W), rnd.uniform(0, H)
        r = rnd.choice((0.8, 1.0, 1.3, 1.8))
        a = rnd.randint(120, 255)
        d.ellipse([x - r, y - r, x + r, y + r], fill=(235, 240, 255, a))


def gradient(W, H, top, bot):
    t = np.linspace(0, 1, H)[:, None]
    rgb = np.array(top)[None, None, :] * (1 - t[..., None]) + np.array(bot)[None, None, :] * t[..., None]
    rgb = np.repeat(rgb, W, axis=1)
    a = np.full((H, W, 1), 255)
    return Image.fromarray(np.concatenate([rgb, a], axis=2).astype(np.uint8), "RGBA")


def paste_scaled(dst, path, cx, cy, w, alpha=1.0, tint=None):
    im = Image.open(os.path.join(OUT, path)).convert("RGBA")
    h = int(im.height * w / im.width)
    im = im.resize((int(w), h), Image.LANCZOS)
    if tint is not None or alpha < 1:
        arr = np.array(im).astype(np.float32)
        if tint is not None:
            arr[..., :3] = arr[..., :3] * np.array(tint)[None, None, :] / 255
        arr[..., 3] *= alpha
        im = Image.fromarray(arr.clip(0, 255).astype(np.uint8), "RGBA")
    dst.alpha_composite(im, (int(cx - w / 2), int(cy - h / 2)))


def previews(meta):
    W, H = 1240, 620
    rnd = random.Random(5)
    # Low Orbit: black-navy sky, the Earth's limb filling the bottom, a far station and satellites
    lo = gradient(W, H, (6, 8, 22), (22, 34, 78))
    stars(lo, rnd)
    earth = Image.open(os.path.join(base.OUT, "earth_preview.png")).convert("RGBA")
    ew = int(W * 1.9)
    eh = int(earth.height * ew / earth.width)
    earth = earth.resize((ew, eh), Image.LANCZOS)
    lo.alpha_composite(earth, (int(W / 2 - ew / 2), int(H * 0.5)))
    paste_scaled(lo, "station.png", W * 0.7, H * 0.22, 300, 0.92, (200, 205, 230))
    paste_scaled(lo, "satellite_1.png", W * 0.2, H * 0.3, 130)
    paste_scaled(lo, "satellite_2.png", W * 0.42, H * 0.12, 80, 0.85)
    lo.save(os.path.join(OUT, "preview_LowOrbit.png"))
    # Moon Approach: deep violet-black, the Moon huge on the right, dust specks
    mo = gradient(W, H, (8, 6, 24), (34, 26, 66))
    stars(mo, rnd, 220)
    paste_scaled(mo, "moon_big.png", W * 0.78, H * 0.62, 820)
    d = ImageDraw.Draw(mo)
    for _ in range(60):
        x, y = rnd.uniform(0, W), rnd.uniform(0, H)
        d.ellipse([x - 1.2, y - 1.2, x + 1.2, y + 1.2], fill=(220, 210, 240, 140))
    mo.save(os.path.join(OUT, "preview_MoonApproach.png"))
    # Asteroid Belt: dark with a warm dust band, rocks at three depths
    ab = gradient(W, H, (10, 8, 20), (46, 30, 40))
    stars(ab, rnd, 140)
    paste_scaled(ab, "dustglow.png", W * 0.5, H * 0.55, W * 1.3, 0.9)
    for k in range(14):
        depth = rnd.choice((0.35, 0.6, 1.0))
        size = 60 + 160 * depth * rnd.uniform(0.6, 1.0)
        tint = tuple(int(255 * (0.55 + 0.45 * depth)) for _ in range(3))
        paste_scaled(ab, f"rock_{rnd.randint(1, 6)}.png", rnd.uniform(0, W), rnd.uniform(H * 0.15, H * 0.95), size, 1.0, tint)
    ab.save(os.path.join(OUT, "preview_AsteroidBelt.png"))


def main():
    meta = {}
    meta["moonBig"] = render_moon_big()
    rnd = random.Random(19)
    meta["rocks"] = [render_rock(rnd, f"rock_{i + 1}.png") for i in range(6)]
    meta["satellites"] = [render_satellite(0, "satellite_1.png"), render_satellite(1, "satellite_2.png")]
    meta["station"] = render_station()
    meta["dustglow"] = render_dustglow()
    with open(os.path.join(OUT, "meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    previews(meta)
    print(json.dumps(meta, indent=1))


if __name__ == "__main__":
    main()
