"""The Earth below Low Orbit (Chapter 2, #404): the approved flat low-poly look, one step richer.

Same rules as art/ch2_sky.py (flat facets, sun from the upper right, rendered large and
downsampled), drawn as two layers so the game can turn them at different, very slow speeds:
  earth_base_1..3.png    faceted globe (ocean, shallows, land, peaks), a faceted day/night edge,
                         city lights on the night side, the thin atmosphere line and its glow
  earth_clouds_1..2.png  cloud swirls and streaks with their shadows, same size and place
  preview_earth_<alt>.png  a mock game screen, with the in-game colour correction imitated

The cap is the top of a globe of radius R units seen side-on. Both layers turn around the centre of
the globe (CENTRE_V below the image top), so the round edge stays where it is.

Usage: python art/ch2_earth.py   -> art/out/ch2/*.png + earth_meta.json
"""
import json
import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from ch2_sky import OUT, blend, gradient, hexc, paste_scaled, stars

R = 1200.0  # globe radius in demo units (the old Low Orbit Earth: 2250, a nearly flat line)
CAP = 470.0  # how much of the globe is drawn, from its top down
GLOW = 56.0  # room for the glow above the globe
TILE = 1024  # Roblox image limit
BASE_TILES, CLOUD_TILES = 3, 2
SS = 3

HALF_W = math.sqrt(R * R - (R - CAP) ** 2) + GLOW * 0.8
UNITS_W, UNITS_H = 2 * HALF_W, CAP + GLOW
CX, CY = HALF_W, GLOW + R  # centre of the globe, in units from the image's top left

SUN = np.array([0.88, 0.10, 0.10])  # the light's side: upper right, so the left third is night
SUN /= np.linalg.norm(SUN)

# the zone's colour correction adds a lot of saturation, so the art itself stays muted
DEEP = [hexc("#2f5f8c"), hexc("#336793"), hexc("#386e99")]
SHALLOW = [hexc("#4a8fa6"), hexc("#5299ab")]
LAND = [hexc("#5c8f66"), hexc("#669a6d"), hexc("#54865f"), hexc("#719f6c")]
SAND = [hexc("#b3a47c"), hexc("#a89a76")]
PEAK = [hexc("#93907f"), hexc("#dfe6ec")]
NIGHT = (14, 18, 46)
DUSK = (214, 132, 128)
HAZE = (150, 205, 235)
LIGHT_CORE, LIGHT_GLOW = (255, 226, 168), (236, 168, 92)

# land: (x, y, radius in degrees), x / y = where the blob's middle sits on the disc (-1..1, up = +)
BLOBS = [
    (-0.46, 0.820, 13.0), (-0.60, 0.700, 13.0), (-0.30, 0.690, 9.0),  # night side: the city lights
    (0.36, 0.755, 10.0), (0.50, 0.670, 11.0),  # the big green land, right of the middle
    (0.71, 0.655, 6.0), (0.20, 0.650, 5.0),
    (-0.10, 0.915, 4.4), (0.03, 0.735, 3.6), (0.10, 0.955, 4.6), (0.13, 0.800, 2.4),  # islands
]
SWIRLS = [  # (x, y, radius in degrees, arms, start angle): kept off the middle, where the drone is
    (0.20, 0.885, 5.6, 3, 0.3),
    (-0.135, 0.805, 6.0, 3, 1.4),
    (0.640, 0.745, 5.0, 2, 0.2),
    (0.085, 0.655, 5.4, 2, 2.2),
]
STREAKS = [  # (x0, y0, x1, y1, half-thickness in degrees)
    (0.34, 0.905, 0.52, 0.825, 0.75), (0.40, 0.868, 0.50, 0.822, 0.5),
    (-0.60, 0.760, -0.40, 0.868, 0.8), (-0.55, 0.755, -0.44, 0.815, 0.5),
    (0.34, 0.640, 0.60, 0.700, 0.9), (0.26, 0.700, 0.42, 0.728, 0.6),
    (-0.40, 0.655, -0.18, 0.705, 0.8), (-0.24, 0.935, -0.06, 0.962, 0.6),
    (0.02, 0.860, 0.10, 0.850, 0.45), (0.70, 0.690, 0.775, 0.615, 0.7),
]
PUFFS = [  # loose groups of small clouds: (x, y, spread in degrees, how many)
    (0.33, 0.850, 3.6, 5), (-0.02, 0.890, 3.2, 4), (0.17, 0.735, 3.8, 5), (-0.22, 0.745, 3.4, 4),
    (0.56, 0.755, 3.0, 4), (-0.50, 0.700, 3.6, 4), (0.44, 0.715, 2.6, 3),
]


def on_disc(x, y):
    return np.array([x, y, math.sqrt(max(0.0, 1 - x * x - y * y))])


def unit(v):
    return v / np.linalg.norm(v)


def px(n, ppu, r=R):
    """sphere point -> supersampled image pixel"""
    return ((CX + n[0] * r) * ppu * SS, (CY - n[1] * r) * ppu * SS)


# --------------------------------------------------------------------------- noise + shading
class Noise:
    """Smooth value noise on the sphere: a few seeded cosine waves (no extra libraries)."""

    def __init__(self, seed, freqs):
        rnd = random.Random(seed)
        self.waves = []
        for f in freqs:
            for _ in range(6):
                d = unit(np.array([rnd.gauss(0, 1) for _ in range(3)]))
                self.waves.append((d * f, rnd.uniform(0, 6.283), 1.0 / math.sqrt(f)))
        self.norm = math.sqrt(sum(w[2] ** 2 for w in self.waves) / 2)

    def __call__(self, n):
        return sum(math.cos(float(k @ n) + p) * a for k, p, a in self.waves) / self.norm


COAST = Noise(9, (9.0, 17.0, 31.0))
HILLS = Noise(41, (12.0, 25.0))
BLOB_N = [(on_disc(x, y), math.radians(r)) for x, y, r in BLOBS]


def land_height(n):
    """> 0 = land. Blobs with a noisy edge, so the coasts look natural."""
    best = -1.0
    for c, r in BLOB_N:
        best = max(best, 1 - math.acos(max(-1.0, min(1.0, float(c @ n)))) / r)
    return best + 0.20 * COAST(n)


def night_amount(n):
    """The day/night edge in flat steps, like the Moon's (#404)."""
    lam = float(n @ SUN)
    return 0.90 if lam < -0.16 else 0.80 if lam < -0.07 else 0.58 if lam < 0.01 else 0.28 if lam < 0.09 else 0.0


def facets(freq, seed, jitter):
    """Evenly sized triangles on the sphere (a cut-up icosahedron with shaken corners)."""
    p = (1 + math.sqrt(5)) / 2
    v = [unit(np.array(a, float)) for a in (
        (-1, p, 0), (1, p, 0), (-1, -p, 0), (1, -p, 0), (0, -1, p), (0, 1, p),
        (0, -1, -p), (0, 1, -p), (p, 0, -1), (p, 0, 1), (-p, 0, -1), (-p, 0, 1))]
    faces = ((0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4),
             (11, 10, 2), (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8),
             (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1))
    rnd = random.Random(seed)
    moved = {}

    def corner(q):
        q = unit(q)
        key = tuple(np.round(q, 4))
        if key not in moved:
            moved[key] = unit(q + np.array([rnd.uniform(-jitter, jitter) for _ in range(3)]))
        return moved[key]

    for a, b, c in faces:
        A, B, C = v[a], v[b], v[c]
        for i in range(freq):
            for j in range(freq - i):
                def at(s, t):
                    return corner(A + (B - A) * s / freq + (C - A) * t / freq)
                yield at(i, j), at(i + 1, j), at(i, j + 1)
                if i + j < freq - 1:
                    yield at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)


def in_view(tri):
    m = sum(tri) / 3
    return m[2] > -0.05 and m[1] > (R - CAP) / R - 0.08


# --------------------------------------------------------------------------- base layer
def draw_surface(d, ppu):
    rnd = random.Random(12)
    for tri in facets(26, 5, 0.011):
        if not in_view(tri):
            continue
        m = unit(sum(tri) / 3)
        h = land_height(m)
        if h > 0:
            hill = HILLS(m)
            if h > 0.34 and hill > 1.15:
                col = PEAK[1] if hill > 1.6 else PEAK[0]
            elif hill < -1.25 or h < 0.05 and rnd.random() < 0.4:
                col = SAND[rnd.randrange(2)]
            else:
                col = LAND[rnd.randrange(4)]
        elif h > -0.16:
            col = SHALLOW[rnd.randrange(2)]
        else:
            col = DEEP[rnd.randrange(3)]
        lam = max(0.0, float(m @ SUN))
        k = 0.88 + 0.26 * lam + rnd.uniform(-0.03, 0.03)
        fill = tuple(min(255, c * k) for c in col)
        dark = night_amount(m)
        if 0 < dark < 0.5:
            fill = blend(fill, DUSK, 0.12)  # one warm step where the sun goes down
        fill = blend(fill, NIGHT, dark)
        d.polygon([px(q, ppu) for q in tri], fill=fill)


def city_points():
    """Towns on the night land: small groups along the coasts with a few bright middles."""
    rnd = random.Random(77)
    towns, tries = [], 0
    while len(towns) < 46 and tries < 20000:
        tries += 1
        x, y = rnd.uniform(-0.80, -0.05), rnd.uniform(0.60, 0.97)
        if x * x + y * y > 0.965:
            continue
        n = on_disc(x, y)
        h = land_height(n)
        if night_amount(n) < 0.55 or h < 0.05 or (h > 0.3 and rnd.random() < 0.6):
            continue
        if all(float(n @ o) < math.cos(math.radians(2.1)) for o, _ in towns):
            towns.append((n, rnd.choice((1.0, 0.75, 0.75, 0.55))))
    points = []
    for n, size in towns:
        points.append((n, 4.6 * size, True))
        for _ in range(int(3 + 6 * size)):
            q = unit(n + np.array([rnd.gauss(0, 0.017) for _ in range(3)]))
            if land_height(q) > 0.02 and night_amount(q) >= 0.55:
                points.append((q, rnd.uniform(1.5, 2.7) * size ** 0.5, False))
    # roads: short rows of dots between towns that are close together
    for i, (a, _) in enumerate(towns):
        near = sorted(towns[i + 1:], key=lambda t: -float(a @ t[0]))[:1]
        for b, _ in near:
            if float(a @ b) < math.cos(math.radians(5.5)):
                continue
            for s in (0.25, 0.42, 0.58, 0.75):
                q = unit(a + (b - a) * s)
                if land_height(q) > 0:
                    points.append((q, 1.2, False))
    return points


def draw_cities(size, ppu):
    halo = Image.new("RGBA", size, LIGHT_GLOW + (0,))
    core = Image.new("RGBA", size, LIGHT_CORE + (0,))
    dh, dc = ImageDraw.Draw(halo), ImageDraw.Draw(core)
    k = ppu * SS
    for n, r, town in city_points():
        x, y = px(n, ppu)
        squash = max(0.45, float(n[2]) + 0.15)  # flatter toward the edge, like everything there
        if town:
            hr = r * 3.4
            dh.ellipse([x - hr * k, y - hr * k * squash, x + hr * k, y + hr * k * squash], fill=LIGHT_GLOW + (120,))
        # small six-sided dots: flat shapes like the rest of the art
        dc.polygon([(x + math.cos(a * math.pi / 3) * r * k, y + math.sin(a * math.pi / 3) * r * k * squash) for a in range(6)],
                   fill=LIGHT_CORE + (255 if town else 225,))
    return halo.filter(ImageFilter.GaussianBlur(5 * k)), core


def edge_layers(W, H, ppu):
    """Under the globe: the glow. Over it: the haze inside the edge and the thin bright line."""
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    dx, dy = (xx + 0.5) / ppu - CX, CY - (yy + 0.5) / ppu
    dist = np.sqrt(dx * dx + dy * dy)
    side = (dx * SUN[0] + dy * SUN[1]) / np.maximum(dist, 1)  # sunlight at the edge, -1..1
    day = np.clip((side + 0.22) / 0.55, 0, 1)
    day = day * day * (3 - 2 * day)
    out = dist - R

    def layer(colour_night, colour_day, alpha):
        a = np.zeros((H, W, 4), np.float32)
        for c in range(3):
            a[..., c] = colour_night[c] + (colour_day[c] - colour_night[c]) * day
        a[..., 3] = np.clip(alpha, 0, 1) * 255
        return Image.fromarray(a.astype(np.uint8), "RGBA")

    strength = 0.34 + 0.66 * day
    # two falls: a tight blue shell and a faint wide one (thin, not the old thick fog)
    t = np.clip(out / (GLOW * 0.94), 0, 1)
    glow = np.where(out > -2, (0.62 * np.exp(-np.maximum(out, 0) / 9.0) + 0.26 * (1 - t) ** 2.2) * (1 - t), 0)
    inside = np.where(out <= 0, np.exp(out / 26.0) * 0.50 + np.exp(out / 90.0) * 0.14, 0)
    line = np.clip(1 - np.abs(out + 0.4) / 2.6, 0, 1) ** 0.8
    return (
        layer((58, 88, 170), (104, 190, 245), glow * strength),
        layer((44, 70, 138), HAZE, inside * (0.55 + 0.45 * day)),
        layer((92, 138, 214), (226, 246, 255), line * (0.50 + 0.50 * day)),
    )


def clip_to_globe(img, ppu, inset=0.0):
    mask = Image.new("L", img.size, 0)
    r = (R - inset) * ppu * SS
    cx, cy = CX * ppu * SS, CY * ppu * SS
    ImageDraw.Draw(mask).ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
    img.putalpha(Image.fromarray(np.minimum(np.array(img.getchannel("A")), np.array(mask))))
    return img


def render_base():
    W = TILE * BASE_TILES
    ppu = W / UNITS_W
    H = int(round(UNITS_H * ppu))
    big = Image.new("RGBA", (W * SS, H * SS), NIGHT + (255,))
    draw_surface(ImageDraw.Draw(big), ppu)
    halo, core = draw_cities(big.size, ppu)
    big = Image.alpha_composite(Image.alpha_composite(big, halo), core)
    globe = clip_to_globe(big, ppu).resize((W, H), Image.LANCZOS)
    glow, haze, line = edge_layers(W, H, ppu)
    img = glow
    for over in (globe, haze, line):
        img = Image.alpha_composite(img, over)
    return img


# --------------------------------------------------------------------------- cloud layer
CLOUD_HI, CLOUD_MID, CLOUD_LOW = (230, 237, 243), (212, 224, 234), (178, 198, 216)
CLOUD_ALPHA = 224  # a little see-through: never brighter than the drone and the creatures


def basis(c):
    """Two directions on the sphere at c: to the right and up on the screen."""
    e1 = unit(np.array([c[2], 0.0, -c[0]]))
    return e1, np.cross(c, e1)


def ribbon(path, widths):
    """A tapered strip along a path on the sphere -> (upper edge, middle, lower edge)."""
    up, mid, low = [], [], []
    for i, (n, w) in enumerate(zip(path, widths)):
        a, b = path[max(0, i - 1)], path[min(len(path) - 1, i + 1)]
        side = np.cross(n, b - a)
        side = unit(side) if np.linalg.norm(side) > 1e-9 else np.array([0.0, 1.0, 0.0])
        up.append(unit(n + side * w))
        low.append(unit(n - side * w))
        mid.append(unit(n + side * w * 0.12))
    return up, mid, low


def around(c, rho, phi):
    """The point at angle rho from c, in direction phi (seen from above c)."""
    e1, e2 = basis(c)
    return unit(math.cos(rho) * c + math.sin(rho) * (math.cos(phi) * e1 + math.sin(phi) * e2))


def swirl_shapes(c, radius, arms, start, rnd):
    """A storm: a small thick ring around an open eye, and thin arms trailing off it."""
    shapes = []
    ring = [around(c, radius * 0.27, k / 12 * 2 * math.pi) for k in range(13)]
    shapes.append(ribbon(ring, [radius * 0.145 * (1.0 if 0 < k < 12 else 0.98) for k in range(13)]))
    for arm in range(arms):
        steps = 12
        pts, widths = [], []
        for s in range(steps + 1):
            u = s / steps
            pts.append(around(c, radius * (0.30 + 0.70 * u ** 0.9), start + arm / arms * 2 * math.pi + 2.5 * u))
            widths.append(radius * (0.15 * (1 - u) ** 0.85 + 0.004) * rnd.uniform(0.8, 1.15))
        shapes.append(ribbon(pts, widths))
    return shapes


def streak_shape(a, b, half, rnd, steps=11, wave=0.006):
    pts, widths = [], []
    for s in range(steps + 1):
        u = s / steps
        n = unit(a + (b - a) * u)
        pts.append(unit(n + basis(n)[1] * math.sin(u * 6.5 + a[0] * 9) * wave))
        widths.append(math.radians(half) * math.sin(math.pi * (u * 0.94 + 0.03)) ** 0.75 * rnd.uniform(0.75, 1.2))
    return ribbon(pts, widths)


def cloud_shapes():
    rnd = random.Random(8)
    shapes = []
    for x, y, r, arms, start in SWIRLS:
        shapes += swirl_shapes(on_disc(x, y), math.radians(r), arms, start, rnd)
    for x0, y0, x1, y1, w in STREAKS:
        shapes.append(streak_shape(on_disc(x0, y0), on_disc(x1, y1), w, rnd))
    for x, y, spread, count in PUFFS:
        c = on_disc(x, y)
        for _ in range(count):
            m = around(c, math.radians(spread) * math.sqrt(rnd.random()), rnd.uniform(0, 6.283))
            tilt = rnd.uniform(-0.2, 0.2) - x * 0.5
            # a long flat puff and a shorter one on top of it
            for dy, half, w in ((0.0, rnd.uniform(1.1, 1.9), rnd.uniform(0.42, 0.62)), (0.5, rnd.uniform(0.5, 0.9), 0.42)):
                q = around(m, math.radians(dy), math.pi / 2)
                half = math.radians(half)
                shapes.append(streak_shape(around(q, half, tilt + math.pi), around(q, half, tilt), w, rnd, 5, 0.0))
    return shapes


def render_clouds():
    W = TILE * CLOUD_TILES
    ppu = W / UNITS_W
    H = int(round(UNITS_H * ppu))
    size = (W * SS, H * SS)
    shadow = Image.new("RGBA", size, (10, 22, 56, 0))
    clouds = Image.new("RGBA", size, CLOUD_MID + (0,))
    ds, dc = ImageDraw.Draw(shadow), ImageDraw.Draw(clouds)
    rnd = random.Random(3)
    off = (-7 * ppu * SS, 6 * ppu * SS)  # the sun is on the upper right, so shadows fall lower left
    for up, mid, low in cloud_shapes():
        U, M, L = ([px(n, ppu) for n in edge] for edge in (up, mid, low))
        dark = max(night_amount(n) for n in (mid[len(mid) // 2],))
        ds.polygon([(x + off[0], y + off[1]) for x, y in U + L[::-1]], fill=(10, 22, 56, int(95 * (1 - dark))))
        for i in range(len(M) - 1):
            night = night_amount(mid[i]) * 0.86
            # the strip is cut into facets: the sunlit side near white, the other side blue-grey
            face = (U[i][1] + U[i + 1][1]) - (L[i][1] + L[i + 1][1])
            hi, lo = (CLOUD_HI, CLOUD_LOW) if face < 0 else (CLOUD_LOW, CLOUD_HI)
            for (a, b, p, q), col in (((U[i], U[i + 1], M[i + 1], M[i]), hi), ((M[i], M[i + 1], L[i + 1], L[i]), lo)):
                j = rnd.uniform(0.975, 1.02)
                tone = blend(tuple(min(255, c * j) for c in col), (44, 58, 104), night)
                dc.polygon([a, b, p], fill=tone[:3] + (CLOUD_ALPHA,))
                j *= rnd.uniform(0.965, 1.0)
                tone = blend(tuple(min(255, c * j) for c in col), (44, 58, 104), night)
                dc.polygon([a, p, q], fill=tone[:3] + (CLOUD_ALPHA,))
    img = Image.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(1.5 * ppu * SS)), clouds)
    img = clip_to_globe(img, ppu, 3.0).resize((W, H), Image.LANCZOS)
    # thinner toward the edge, so the atmosphere line stays clean
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    depth = R - np.sqrt(((xx + 0.5) / ppu - CX) ** 2 + (CY - (yy + 0.5) / ppu) ** 2)
    arr = np.array(img).astype(np.float32)
    arr[..., 3] *= np.clip(depth / 26.0, 0, 1)
    return Image.fromarray(arr.astype(np.uint8), "RGBA")


# --------------------------------------------------------------------------- output
def save_tiles(img, stem, tiles):
    names = []
    for k in range(tiles):
        name = f"{stem}_{k + 1}.png"
        img.crop((k * TILE, 0, (k + 1) * TILE, img.height)).save(os.path.join(OUT, name))
        names.append(name)
    return {"files": names, "px": list(img.size)}


def in_game_colours(img):
    """Roughly what the Low Orbit colour correction does (fitted on screenshots, #404)."""
    c = np.array(img.convert("RGB")).astype(np.float32)
    c = (c - 127.5) * 1.1 + 127.5 - 5
    lum = (c @ np.array([0.2126, 0.7152, 0.0722], np.float32))[..., None]
    return Image.fromarray(np.clip(lum + (c - lum) * 1.5, 0, 255).astype(np.uint8))


def preview(base, clouds, alt, name, size=(1531, 685), fill=None, scale=None, roll=(0.0, 0.0)):
    W, H = size
    k = H / 620.0
    scr = gradient(W, H, (6, 8, 22), (22, 34, 78))
    stars(scr, random.Random(5))
    cy = H * (1 - fill) + R * scale * k
    for img, deg in ((base, roll[0]), (clouds, roll[1])):
        w, h = int(UNITS_W * scale * k), int(UNITS_H * scale * k)
        small = img.resize((w, h), Image.LANCZOS)
        full = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        full.paste(small, (int(W / 2 - w / 2), int(cy - CY * scale * k)))
        if deg:
            full = full.rotate(deg, Image.BICUBIC, center=(W / 2, cy))
        scr = Image.alpha_composite(scr, full)
    paste_scaled(scr, "station.png", W * 0.62, H * 0.22, 300 * k, 1.0)
    paste_scaled(scr, "satellite_1.png", W * 0.3, H * 0.34, 130 * k)
    in_game_colours(scr).save(os.path.join(OUT, name))


def main():
    base, clouds = render_base(), render_clouds()
    meta = {
        "base": save_tiles(base, "earth_base", BASE_TILES),
        "clouds": save_tiles(clouds, "earth_clouds", CLOUD_TILES),
        "unitsW": round(UNITS_W, 2), "unitsH": round(UNITS_H, 2), "topU": GLOW, "radius": R,
    }
    with open(os.path.join(OUT, "earth_meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    preview(base, clouds, 165, "preview_earth_165.png", fill=0.36, scale=1.0)
    preview(base, clouds, 32, "preview_earth_000.png", fill=0.60, scale=1.12)
    print(json.dumps(meta, indent=1))


if __name__ == "__main__":
    main()
