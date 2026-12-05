"""Rift sky landmarks (#530 part 2): one far layer per rift tier, flat low-poly like the approved
demo (art/demo_sky.py). Each image is horizontally tileable so SkyController can scroll it.

  rift_1.png  Anomaly: broken cubes floating at odd angles (green / magenta, some missing a face)
  rift_2.png  Flicker: thin zig-zag spires with pale yellow tips
  rift_3.png  Static: tall slabs banded with grey "static"
  rift_4.png  Echo: one mountain range repeated three times, each copy offset and fainter
  rift_5.png  Mirage: upside-down dunes and pyramids hanging from the top, wavy reflection
  rift_6.png  Prism: tall faceted crystal prisms at angles with thin rainbow light bands
  rift_7.png  Abyssal: deep-sea trench ridges with soft glowing bioluminescent spots
  rift_8.png  Hollow: outline-only low-poly hills and arches with broken/missing lines
  rift_9.png  Null: sparse white outline fragments (broken squares and lines) near the top

R1-R4 and R6-R8 sit on the bottom of the screen (anchor "bottom"); R5 and R9 hang from the top
(anchor "top"). Colours follow Shared/RiftSkyPalette. Rendered at 4x and downsampled (anti-aliased
edges).

Usage: python art/rift_sky.py   -> art/out/rift/*.png + meta.json
"""
import json
import math
import os
import random

from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out", "rift")
os.makedirs(OUT, exist_ok=True)
SS = 4
W, H = 1024, 400  # final px; tileable horizontally


def canvas():
    return Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))


def finish(img, name):
    img = img.resize((W, H), Image.LANCZOS)
    img.save(os.path.join(OUT, name))
    return name


def shade(c, f):
    return tuple(max(0, min(255, int(v * f))) for v in c[:3])


def wrap_poly(d, pts, fill):
    """Draw a polygon (final-px coords) and its copies one width left / right, so the image tiles."""
    for off in (-W, 0, W):
        q = [((x + off) * SS, y * SS) for x, y in pts]
        if max(p[0] for p in q) < 0 or min(p[0] for p in q) > W * SS:
            continue
        d.polygon(q, fill=fill)


def layer_alpha(img, a):
    """Multiply an RGBA image's alpha by a (0..1)."""
    r, g, b, al = img.split()
    al = al.point(lambda v: int(v * a))
    return Image.merge("RGBA", (r, g, b, al))


def wrap_seg(d, p0, p1, width, fill):
    """Draw a thick flat line segment (final-px coords), horizontally tileable."""
    x0, y0 = p0
    x1, y1 = p1
    dx, dy = x1 - x0, y1 - y0
    length = math.hypot(dx, dy)
    if length < 1e-6:
        return
    nx = -dy / length * (width * 0.5)
    ny = dx / length * (width * 0.5)
    wrap_poly(d, [(x0 + nx, y0 + ny), (x1 + nx, y1 + ny), (x1 - nx, y1 - ny), (x0 - nx, y0 - ny)], fill)


def wrap_disc(d, cx, cy, r, fill, sides=16):
    """Draw a regular polygon approximating a disc (final-px coords), horizontally tileable."""
    pts = [
        (cx + r * math.cos(2 * math.pi * k / sides), cy + r * math.sin(2 * math.pi * k / sides))
        for k in range(sides)
    ]
    wrap_poly(d, pts, fill)


def wrap_polyline(d, pts, width, fill, skip=()):
    """Draw a polyline with optional missing segment indices and rounded joints."""
    skip_set = set(skip)
    r = width * 0.5
    for i in range(len(pts) - 1):
        if i in skip_set:
            continue
        wrap_seg(d, pts[i], pts[i + 1], width, fill)
        wrap_disc(d, pts[i][0], pts[i][1], r, fill, sides=10)
        wrap_disc(d, pts[i + 1][0], pts[i + 1][1], r, fill, sides=10)


# --------------------------------------------------------------------------- R1 Anomaly
def cube(d, cx, cy, s, ang, top, left, right, missing=None):
    # a cube seen from slightly above, turned by ang: hexagon outline split in three faces
    pts = []
    for k in range(6):
        a = ang + k * math.pi / 3
        pts.append((cx + s * math.cos(a), cy + s * math.sin(a) * 0.95))
    c = (cx, cy)
    faces = [
        ([c, pts[3], pts[4], pts[5]], top),
        ([c, pts[1], pts[2], pts[3]], left),
        ([c, pts[5], pts[0], pts[1]], right),
    ]
    for i, (f, col) in enumerate(faces):
        if i == missing:
            # missing face: only its dark inside shows (a hollow corner = "glitched")
            wrap_poly(d, f, (40, 16, 56, 255))
        else:
            wrap_poly(d, f, col + (255,))


def render_anomaly():
    rnd = random.Random(101)
    img = canvas()
    d = ImageDraw.Draw(img)
    green = (96, 232, 128)
    magenta = (224, 48, 176)
    cubes = []
    for i in range(14):
        x = (i + rnd.uniform(-0.3, 0.3)) * W / 14
        y = rnd.uniform(H * 0.35, H * 0.9)
        s = rnd.uniform(18, 46) * (0.6 + 0.6 * (y / H))  # lower = nearer = bigger
        cubes.append((y, x, s))
    cubes.sort()
    for y, x, s in cubes:
        base = green if rnd.random() < 0.55 else magenta
        miss = rnd.choice([None, None, None, 0, 1, 2])
        cube(d, x, y, s, rnd.uniform(0, math.pi / 3), shade(base, 1.15), shade(base, 0.85), shade(base, 0.62), miss)
    # pixel shards: small squares drifting around the cubes
    for _ in range(40):
        x, y = rnd.uniform(0, W), rnd.uniform(H * 0.2, H * 0.95)
        s = rnd.uniform(3, 8)
        col = green if rnd.random() < 0.5 else magenta
        wrap_poly(d, [(x, y), (x + s, y), (x + s, y + s), (x, y + s)], shade(col, rnd.uniform(0.8, 1.2)) + (230,))
    return finish(img, "rift_1.png")


# --------------------------------------------------------------------------- R2 Flicker
def render_flicker():
    # crystal lightning spires: a few bold zig-zag bolts standing on the ground, two-tone faces,
    # a glowing yellow tip (the game pulses the layer gently; nothing flashes)
    rnd = random.Random(202)
    img = canvas()
    d = ImageDraw.Draw(img)
    light, dark = (226, 224, 206), (168, 166, 150)
    tip = (255, 246, 120)
    n = 6
    for i in range(n):
        x = (i + rnd.uniform(-0.15, 0.15)) * W / n + W / n / 2
        h = rnd.uniform(H * 0.55, H * 0.9)
        w = rnd.uniform(26, 38)
        top_y = H - h
        # a bolt: three straight runs with sharp kinks, wide at the base, sharp at the top
        k1, k2 = rnd.uniform(0.3, 0.42), rnd.uniform(0.6, 0.72)
        j = rnd.choice([-1, 1]) * rnd.uniform(26, 40)
        spine = [(x, H, w), (x + j, H - k1 * h, w * 0.75), (x - j * 0.4, H - k2 * h, w * 0.5), (x + j * 0.3, top_y, 0)]
        for a in range(3):
            (x0, y0, w0), (x1, y1, w1) = spine[a], spine[a + 1]
            wrap_poly(d, [(x0 - w0, y0), (x0, y0), (x1, y1), (x1 - w1, y1)], light + (255,))
            wrap_poly(d, [(x0, y0), (x0 + w0, y0), (x1 + w1, y1), (x1, y1)], dark + (255,))
        tx = spine[-1][0]
        r = 14
        # glow first: PIL polygons replace pixels, they don't blend
        wrap_poly(d, [(tx - r * 2, top_y), (tx, top_y - r * 2.6), (tx + r * 2, top_y), (tx, top_y + r * 2)], tip + (70,))
        wrap_poly(d, [(tx - r, top_y), (tx, top_y - r * 1.6), (tx + r, top_y), (tx, top_y + r * 1.2)], tip + (255,))
    # small shards around the base
    for _ in range(18):
        x = rnd.uniform(0, W)
        s = rnd.uniform(8, 18)
        wrap_poly(d, [(x - s, H), (x, H - s * 2.2), (x + s * 0.6, H)], (light if rnd.random() < 0.5 else dark) + (255,))
    wrap_poly(d, [(0, H - 8), (W, H - 8), (W, H), (0, H)], dark + (255,))
    return finish(img, "rift_2.png")

def render_static():
    rnd = random.Random(303)
    img = canvas()
    d = ImageDraw.Draw(img)
    n = 8
    for i in range(n):
        x = (i + rnd.uniform(-0.2, 0.2)) * W / n
        w = rnd.uniform(48, 80)
        h = rnd.uniform(H * 0.4, H * 0.85)
        slant = rnd.uniform(-18, 18)
        y0 = H - h
        side = rnd.uniform(10, 16)
        # front face in horizontal bands of random grey = frozen TV static
        bands = int(h / 9)
        for b in range(bands):
            t0, t1 = b / bands, (b + 1) / bands
            ya = y0 + t0 * h
            yb = y0 + t1 * h
            g = rnd.choice([92, 118, 140, 168, 196, 214])
            sa = slant * (1 - t0)
            sb = slant * (1 - t1)
            top_a = ya + (sa if b == 0 else 0)
            wrap_poly(d, [(x, top_a), (x + w, ya - (sa if b == 0 else 0)), (x + w, yb), (x, yb)], (g, g, g, 255))
        # dark side face for depth
        wrap_poly(d, [(x + w, y0 - slant), (x + w + side, y0 - slant + 6), (x + w + side, H), (x + w, H)], (64, 64, 66, 255))
    return finish(img, "rift_3.png")


# --------------------------------------------------------------------------- R4 Echo
def render_echo():
    # one wide mountain range (demo-like broad peaks) drawn three times: far copies offset up-left,
    # paler and fainter, so the range "echoes"
    rnd = random.Random(404)
    n = 6
    step = W / n
    heights = [rnd.uniform(H * 0.32, H * 0.55) for _ in range(n)]
    peaks = [(i * step, heights[i % n]) for i in range(-1, n + 2)]
    copies = [(-90, -90, 0.28, (170, 215, 255), (130, 180, 240)), (-45, -45, 0.55, (140, 195, 255), (100, 155, 230)), (0, 0, 1.0, (100, 160, 235), (64, 112, 196))]
    out = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
    for ox, oy, a, light, dark in copies:
        img = canvas()
        d = ImageDraw.Draw(img)
        for i in range(len(peaks) - 1):
            (x0, h0), (x1, _) = peaks[i], peaks[i + 1]
            mid = (x0 + x1) / 2
            wrap_poly(d, [(x0 + ox, H), (mid + ox, H - h0 + oy), (mid + ox, H)], light + (255,))
            wrap_poly(d, [(mid + ox, H), (mid + ox, H - h0 + oy), (x1 + ox, H)], dark + (255,))
        out = Image.alpha_composite(out, layer_alpha(img, a))
    return finish(out, "rift_4.png")

def render_mirage():
    # an upside-down desert hanging from the top: a smooth faceted dune band with big pyramids
    # pointing down, and below a cyan "water" line with their faint wavy reflection
    rnd = random.Random(505)
    img = canvas()
    d = ImageDraw.Draw(img)
    # darker, redder sand than the amber Mirage sky so the upside-down desert reads against it
    sand_l, sand_d = (214, 150, 86), (160, 92, 52)
    # dune band: one silhouette with a jagged lower edge (dark), a lighter band inside it
    n = 10
    step = W / n
    edge = []
    for i in range(n):
        edge.append((i * step, rnd.uniform(H * 0.1, H * 0.15)))
        edge.append(((i + 0.5) * step, rnd.uniform(H * 0.16, H * 0.22)))
    edge.append((W, edge[0][1]))
    wrap_poly(d, [(0, 0)] + edge + [(W, 0)], sand_d + (255,))
    wrap_poly(d, [(0, 0)] + [(x, y * 0.62) for x, y in edge] + [(W, 0)], sand_l + (255,))
    pyr = []
    for i in range(3):
        cx = (i + rnd.uniform(0.3, 0.7)) * W / 3
        w = rnd.uniform(70, 100)
        h = w * rnd.uniform(1.1, 1.35)
        top = H * 0.18
        pyr.append((cx, w, h, top))
        wrap_poly(d, [(cx - w, top), (cx, top), (cx, top + h)], (232, 170, 96, 255))
        wrap_poly(d, [(cx, top), (cx + w, top), (cx, top + h)], (150, 84, 48, 255))
    water = H * 0.66
    # reflection: pyramids mirrored below the water line, faint and sliced into wavy strips
    for cx, w, h, top in pyr:
        tipy = top + h
        ry = water + (water - top) * 0.45
        for k in range(6):
            t0, t1 = k / 6, (k + 1) / 6
            y0 = water + (ry - water) * t0
            y1 = water + (ry - water) * t1
            wob = 6 * math.sin(k * 1.7 + cx)
            ww0, ww1 = w * (1 - t0) * 0.6, w * (1 - t1) * 0.6
            wrap_poly(d, [(cx - ww0 + wob, y0), (cx + ww0 + wob, y0), (cx + ww1 - wob, y1), (cx - ww1 - wob, y1)], (232, 170, 96, 150))
    for k in range(4):
        y = water + k * 7
        amp = 2 + k
        strip = [(sx, y + amp * math.sin(sx / W * 2 * math.pi * 8 + k)) for sx in range(0, W + 1, 16)]
        strip += [(sx, y + 3 + amp * math.sin(sx / W * 2 * math.pi * 8 + k)) for sx in range(W, -1, -16)]
        wrap_poly(d, strip, (80, 225, 235, 220 - k * 45))
    return finish(img, "rift_5.png")


# --------------------------------------------------------------------------- R6 Prism
def draw_prism(d, bx, by, length, half_w, tilt, crown_h, base_col, alpha=255):
    """Draw one angled faceted crystal prism (3 shaft shades + 3 crown shades)."""
    ux, uy = math.sin(tilt), -math.cos(tilt)
    px, py = math.cos(tilt), math.sin(tilt)

    def pt(along, across):
        return (bx + ux * along + px * across, by + uy * along + py * across)

    tw = half_w * 0.84
    b_xs = (-half_w, -half_w * 0.28, half_w * 0.34, half_w)
    t_xs = (-tw, -tw * 0.28, tw * 0.34, tw)
    base_pts = [pt(0, a) for a in b_xs]
    top_pts = [pt(length, a) for a in t_xs]
    apex = pt(length + crown_h, half_w * 0.04)

    c_light = tuple(min(255, int(v * 0.65 + 255 * 0.35)) for v in base_col)
    c_mid = shade(base_col, 0.96)
    c_dark = shade(base_col, 0.68)
    c_crown_l = tuple(min(255, int(v * 0.45 + 255 * 0.55)) for v in base_col)
    c_crown_d = shade(base_col, 0.80)

    shaft_cols = (c_light, c_mid, c_dark)
    crown_cols = (c_crown_l, c_light, c_crown_d)
    for k in range(3):
        wrap_poly(d, [base_pts[k], base_pts[k + 1], top_pts[k + 1], top_pts[k]], shaft_cols[k] + (alpha,))
        wrap_poly(d, [top_pts[k], top_pts[k + 1], apex], crown_cols[k] + (alpha,))


def render_prism():
    # tall angled crystal prisms with 3-shade facets and thin refracted rainbow light bands
    rnd = random.Random(606)
    palette = [
        (228, 114, 192),  # rose-magenta (R6 accent)
        (150, 122, 226),  # iris-violet
        (94, 190, 228),   # aqua-sky
        (238, 150, 140),  # peach-coral
        (110, 212, 188),  # prism-mint
        (112, 150, 234),  # pastel-cobalt
    ]
    rainbow = [
        (255, 132, 180),
        (255, 224, 120),
        (124, 238, 192),
        (120, 204, 255),
        (192, 140, 255),
    ]

    # back row: taller, hazier prisms
    back = canvas()
    bd = ImageDraw.Draw(back)
    n_back = 9
    for i in range(n_back):
        bx = (i + rnd.uniform(-0.22, 0.22)) * W / n_back
        length = rnd.uniform(H * 0.44, H * 0.72)
        hw = rnd.uniform(18, 30)
        tilt = rnd.uniform(-0.34, 0.34)
        col = palette[i % len(palette)]
        draw_prism(bd, bx, H + 12, length, hw, tilt, hw * rnd.uniform(1.3, 1.9), col, 255)
    out = layer_alpha(back, 0.65)

    # thin rainbow light bands refracting between prism clusters
    bands = canvas()
    rd = ImageDraw.Draw(bands)
    n_beams = 6
    for i in range(n_beams):
        cx = (i + rnd.uniform(0.15, 0.85)) * W / n_beams
        cy = rnd.uniform(H * 0.32, H * 0.68)
        ang = rnd.choice([-1, 1]) * rnd.uniform(0.45, 0.85)
        span = rnd.uniform(95, 165)
        dx, dy = math.cos(ang) * span * 0.5, math.sin(ang) * span * 0.5
        nx, ny = -math.sin(ang), math.cos(ang)
        strip_w = rnd.uniform(3.2, 4.6)
        for k, rcol in enumerate(rainbow):
            off0 = (k - 2.5) * strip_w
            off1 = (k - 1.5) * strip_w
            q = [
                (cx - dx + nx * off0, cy - dy + ny * off0),
                (cx + dx + nx * off0, cy + dy + ny * off0),
                (cx + dx + nx * off1, cy + dy + ny * off1),
                (cx - dx + nx * off1, cy - dy + ny * off1),
            ]
            wrap_poly(rd, q, rcol + (92,))
    out = Image.alpha_composite(out, bands)

    # front row: bold crystal clusters + leaning side shards
    front = canvas()
    fd = ImageDraw.Draw(front)
    n_front = 7
    for i in range(n_front):
        bx = (i + rnd.uniform(-0.18, 0.18)) * W / n_front + W / n_front * 0.5
        col = palette[(i * 2 + 1) % len(palette)]
        # side shards first so the main spire sits in front
        for side in (-1, 1):
            if rnd.random() < 0.72:
                sh_len = rnd.uniform(H * 0.18, H * 0.42)
                sh_hw = rnd.uniform(11, 19)
                sh_tilt = side * rnd.uniform(0.30, 0.58)
                sh_col = palette[(i + (1 if side > 0 else 3)) % len(palette)]
                draw_prism(fd, bx + side * rnd.uniform(14, 28), H + 10, sh_len, sh_hw, sh_tilt, sh_hw * 1.6, sh_col, 255)
        main_len = rnd.uniform(H * 0.42, H * 0.74)
        main_hw = rnd.uniform(20, 32)
        main_tilt = rnd.uniform(-0.26, 0.26)
        draw_prism(fd, bx, H + 12, main_len, main_hw, main_tilt, main_hw * rnd.uniform(1.4, 2.0), col, 255)

    # low faceted crystal footing along the bottom edge
    n_base = 12
    step = W / n_base
    b_heights = [rnd.uniform(10, 26) for _ in range(n_base)]
    for i in range(n_base):
        x0, x1 = i * step, (i + 1) * step
        mid_x = (x0 + x1) * 0.5
        h0 = b_heights[i % n_base]
        col = palette[i % len(palette)]
        wrap_poly(fd, [(x0, H), (mid_x, H - h0), (mid_x, H)], shade(col, 0.92) + (255,))
        wrap_poly(fd, [(mid_x, H), (mid_x, H - h0), (x1, H)], shade(col, 0.65) + (255,))

    out = Image.alpha_composite(out, front)
    return finish(out, "rift_6.png")


# --------------------------------------------------------------------------- R7 Abyssal
def draw_ridge_layer(d, heights, lit_col, dark_col, fill_col):
    """Draw a periodic faceted trench ridge across W with solid dark fill underneath."""
    n = len(heights)
    step = W / n
    ridge = [(i * step, H - heights[i % n]) for i in range(n + 1)]
    wrap_poly(d, [(0, H)] + ridge + [(W, H)], fill_col + (255,))
    for i in range(n):
        x0, y0 = ridge[i]
        x1, y1 = ridge[i + 1]
        mid_x = (x0 + x1) * 0.5
        peak_y = min(y0, y1) - abs(y1 - y0) * 0.12
        valley_y = max(y0, y1) + 28
        wrap_poly(d, [(x0, y0), (mid_x, peak_y), (mid_x, min(H, valley_y))], lit_col + (255,))
        wrap_poly(d, [(mid_x, peak_y), (x1, y1), (mid_x, min(H, valley_y))], dark_col + (255,))


def render_abyssal():
    # deep-sea trench: layered dark navy ridges with soft bioluminescent spots (not creatures)
    rnd = random.Random(707)
    out = canvas()
    d = ImageDraw.Draw(out)

    # far trench walls: tall craggy walls dipping into a deep central canyon
    far_h = [
        H * 0.74,
        H * 0.62,
        H * 0.36,
        H * 0.22,
        H * 0.26,
        H * 0.44,
        H * 0.68,
        H * 0.78,
    ]
    draw_ridge_layer(d, far_h, (24, 38, 84), (14, 22, 54), (10, 16, 40))

    # mid trench shelves
    mid_h = [
        H * 0.52,
        H * 0.42,
        H * 0.24,
        H * 0.16,
        H * 0.18,
        H * 0.28,
        H * 0.46,
        H * 0.56,
        H * 0.48,
        H * 0.44,
    ]
    draw_ridge_layer(d, mid_h, (15, 25, 58), (8, 14, 34), (6, 10, 26))

    # near trench floor and jagged rock spires
    near_h = [rnd.uniform(H * 0.08, H * 0.26) for _ in range(12)]
    near_h[0] = H * 0.24
    near_h[11] = H * 0.20
    draw_ridge_layer(d, near_h, (10, 17, 38), (4, 7, 18), (3, 5, 14))

    # faint cyan ambient rim strips on a few upper rock faces
    rim = canvas()
    rd = ImageDraw.Draw(rim)
    n_far = len(far_h)
    step_far = W / n_far
    for i in range(n_far):
        if i % 2 == 0:
            x0, y0 = i * step_far, H - far_h[i]
            x1, y1 = (i + 0.5) * step_far, H - far_h[(i + 1) % n_far] * 0.96
            wrap_seg(rd, (x0, y0), (x1, y1), 2.5, (40, 155, 200, 70))
    out = Image.alpha_composite(out, rim)

    # soft glowing bioluminescent spots (anglerfish-like lights, pure orbs, no creatures)
    lure_cols = [
        (40, 220, 255),   # R7 accent cyan
        (110, 228, 255),  # pale ice cyan
        (60, 232, 200),   # deep sea teal
        (85, 180, 255),   # electric blue
    ]
    n_lures = 10
    for i in range(n_lures):
        lx = (i + rnd.uniform(0.22, 0.78)) * W / n_lures
        # follow the trench contour so spots float near ledges and inside the abyss
        trench_idx = int((lx / W) * len(mid_h)) % len(mid_h)
        ridge_y = H - mid_h[trench_idx]
        ly = max(H * 0.26, min(H * 0.86, ridge_y + rnd.uniform(-42, 48)))
        r = rnd.uniform(2.6, 5.2)
        col = lure_cols[i % len(lure_cols)]
        g = canvas()
        gd = ImageDraw.Draw(g)
        wrap_disc(gd, lx, ly, r * 4.8, col + (16,), sides=20)
        wrap_disc(gd, lx, ly, r * 3.3, col + (34,), sides=20)
        wrap_disc(gd, lx, ly, r * 2.1, col + (72,), sides=20)
        wrap_disc(gd, lx, ly, r * 1.25, col + (148,), sides=18)
        wrap_disc(gd, lx, ly, r * 0.65, (232, 252, 255, 240), sides=16)
        out = Image.alpha_composite(out, g)

    return finish(out, "rift_7.png")


# --------------------------------------------------------------------------- R8 Hollow
def arch_pts(cx, base_y, rx, ry, segs=8):
    """Low-poly arch outline from bottom-left pillar up over the curve to bottom-right pillar."""
    pts = [(cx - rx, H), (cx - rx, base_y)]
    for k in range(1, segs):
        ang = math.pi * (1 - k / segs)
        pts.append((cx + rx * math.cos(ang), base_y - ry * math.sin(ang)))
    pts.extend([(cx + rx, base_y), (cx + rx, H)])
    return pts


def render_hollow():
    # outline-only low-poly hills and arches with no fill, and a few broken/missing lines
    rnd = random.Random(808)
    out = canvas()
    d = ImageDraw.Draw(out)

    far_col = (100, 102, 112, 215)  # R8 accent grey
    fg_col = (50, 52, 62, 255)      # crisp charcoal outline against light grey sky

    # far low-poly hill outline (periodic, 2 segments missing)
    n_far = 10
    step_f = W / n_far
    far_y = [rnd.uniform(H * 0.42, H * 0.72) for _ in range(n_far)]
    far_pts = [(i * step_f, far_y[i % n_far]) for i in range(n_far + 1)]
    wrap_polyline(d, far_pts, 4.5, far_col, skip=(2, 7))
    # broken internal ridge fold lines
    for i in (1, 4, 6, 9):
        px, py = far_pts[i]
        dx = rnd.uniform(-18, 18)
        wrap_seg(d, (px, py), (px + dx * 0.45, py + (H - py) * 0.38), 3.2, far_col)
        wrap_seg(d, (px + dx * 0.72, py + (H - py) * 0.62), (px + dx, H), 3.2, far_col)

    # four standing hollow arches (outer + inner outlines, no fill, broken segments)
    n_arches = 4
    arch_skips = [
        ((3,), (1, 6)),
        ((2, 7), (4,)),
        ((5,), (2, 8)),
        ((1, 6), (5,)),
    ]
    for i in range(n_arches):
        cx = (i + rnd.uniform(0.32, 0.68)) * W / n_arches
        rx_out = rnd.uniform(54, 72)
        ry_out = rnd.uniform(86, 128)
        thick = rnd.uniform(20, 26)
        base_y = H - rnd.uniform(42, 72)
        outer = arch_pts(cx, base_y, rx_out, ry_out, segs=8)
        inner = arch_pts(cx, base_y, rx_out - thick, ry_out - thick, segs=8)
        skip_o, skip_i = arch_skips[i]
        wrap_polyline(d, outer, 6.2, fg_col, skip=skip_o)
        wrap_polyline(d, inner, 5.0, fg_col, skip=skip_i)
        # drifted detached segment near one of the breaks
        b_idx = skip_o[0]
        p0, p1 = outer[b_idx], outer[b_idx + 1]
        drift_x, drift_y = rnd.uniform(-10, 10), rnd.uniform(-16, -8)
        wrap_seg(d, (p0[0] + drift_x, p0[1] + drift_y), (p1[0] + drift_x, p1[1] + drift_y), 4.6, far_col)

    # foreground low-poly hills (periodic, 2 segments missing)
    n_fg = 8
    step_g = W / n_fg
    fg_y = [rnd.uniform(H * 0.60, H * 0.86) for _ in range(n_fg)]
    fg_pts = [(i * step_g, fg_y[i % n_fg]) for i in range(n_fg + 1)]
    wrap_polyline(d, fg_pts, 6.0, fg_col, skip=(1, 5))

    # a few small floating broken geometric outlines
    for i in range(5):
        fx = (i + rnd.uniform(0.15, 0.85)) * W / 5
        fy = rnd.uniform(H * 0.16, H * 0.36)
        s = rnd.uniform(12, 22)
        tri = [(fx - s, fy + s * 0.6), (fx, fy - s * 0.8), (fx + s, fy + s * 0.6), (fx - s, fy + s * 0.6)]
        wrap_polyline(d, tri, 4.0, far_col, skip=(i % 3,))

    return finish(out, "rift_8.png")


# --------------------------------------------------------------------------- R9 Null
def render_null():
    # almost empty: sparse white outline fragments (broken squares and lines) near the top.
    # The Null sky runs from white (top) through near-black to black, so every stroke is white with
    # a dark edge: it reads on any part of that gradient.
    rnd = random.Random(909)
    img = canvas()
    d = ImageDraw.Draw(img)
    segs = []  # (p0, p1, width, white alpha)

    # 7 broken square outlines drifting near the top
    n_sq = 7
    for i in range(n_sq):
        cx = (i + rnd.uniform(0.18, 0.82)) * W / n_sq
        cy = rnd.uniform(H * 0.12, H * 0.50)
        s = rnd.uniform(13, 28)
        ang = 0.0 if i % 2 == 0 else rnd.uniform(-0.18, 0.18)
        ca, sa = math.cos(ang), math.sin(ang)
        corners = [
            (cx + (-s * ca - (-s) * sa), cy + (-s * sa + (-s) * ca)),
            (cx + (s * ca - (-s) * sa), cy + (s * sa + (-s) * ca)),
            (cx + (s * ca - s * sa), cy + (s * sa + s * ca)),
            (cx + (-s * ca - s * sa), cy + (-s * sa + s * ca)),
        ]
        alpha = 255 if i % 3 != 2 else 190
        w = rnd.uniform(4.0, 5.0)
        # omit 1 or 2 sides so every square feels broken/incomplete
        missing = {i % 4}
        if i % 2 == 1:
            missing.add((i + 2) % 4)
        for e in range(4):
            if e in missing:
                continue
            p0, p1 = corners[e], corners[(e + 1) % 4]
            # shorten one remaining edge slightly for an extra fracture
            if e == (i + 1) % 4:
                p1 = (p0[0] + (p1[0] - p0[0]) * 0.6, p0[1] + (p1[1] - p0[1]) * 0.6)
            segs.append((p0, p1, w, alpha))

    # 11 sparse line fragments floating near the top
    n_lines = 11
    for i in range(n_lines):
        lx = (i + rnd.uniform(0.15, 0.85)) * W / n_lines
        ly = rnd.uniform(H * 0.08, H * 0.60)
        length = rnd.uniform(20, 50)
        ang = rnd.choice([0.0, 0.0, math.pi * 0.5, rnd.uniform(-0.25, 0.25)])
        dx, dy = math.cos(ang) * length * 0.5, math.sin(ang) * length * 0.5
        alpha = 255 if i % 2 == 0 else 180
        segs.append(((lx - dx, ly - dy), (lx + dx, ly + dy), rnd.uniform(3.5, 4.5), alpha))

    # dark edges first, then the white strokes on top
    for p0, p1, w, alpha in segs:
        wrap_seg(d, p0, p1, w + 4, (8, 8, 12, min(255, alpha)))
    for p0, p1, w, alpha in segs:
        wrap_seg(d, p0, p1, w, (255, 255, 255, alpha))

    return finish(img, "rift_9.png")


def main():
    meta = {
        "w": W,
        "h": H,
        "tiers": [
            {"index": 1, "file": render_anomaly(), "anchor": "bottom"},
            {"index": 2, "file": render_flicker(), "anchor": "bottom"},
            {"index": 3, "file": render_static(), "anchor": "bottom"},
            {"index": 4, "file": render_echo(), "anchor": "bottom"},
            {"index": 5, "file": render_mirage(), "anchor": "top"},
            {"index": 6, "file": render_prism(), "anchor": "bottom"},
            {"index": 7, "file": render_abyssal(), "anchor": "bottom"},
            {"index": 8, "file": render_hollow(), "anchor": "bottom"},
            {"index": 9, "file": render_null(), "anchor": "top"},
        ],
    }
    with open(os.path.join(OUT, "meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    # contact sheet for review: each tier over its palette's mid colour, tiled twice
    mids = [
        (140, 96, 176),
        (160, 160, 160),
        (130, 130, 130),
        (60, 90, 150),
        (180, 140, 90),
        (195, 185, 235),
        (12, 18, 48),
        (185, 185, 190),
        (16, 16, 16),
    ]
    sheet = Image.new("RGB", (W * 2, H * 9))
    for i, t in enumerate(meta["tiers"]):
        bg = Image.new("RGBA", (W * 2, H), mids[i] + (255,))
        im = Image.open(os.path.join(OUT, t["file"]))
        bg.alpha_composite(im, (0, 0))
        bg.alpha_composite(im, (W, 0))
        sheet.paste(bg.convert("RGB"), (0, H * i))
    sheet.save(os.path.join(OUT, "sheet.jpg"), quality=85)
    print(json.dumps(meta, indent=1))


if __name__ == "__main__":
    main()
