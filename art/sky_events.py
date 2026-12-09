"""Sky Event art (Stage 8 #284) in the flat low-poly look of the approved flight demo (art/demo_sky.py).

Sprites (transparent PNG, art/out/sky_events/):
  star_streak.png   shooting star (Star Shower), head on the right
  star_spark.png    4-point sparkle (Star Shower particles, Rift Storm)
  aurora.png        three smooth aurora ribbons (Aurora Night), tiles horizontally
  ice_shard.png     faceted crystal shard (Crystal Hail particles)
  storm_cloud.png   dark faceted storm cloud (Thunderstorm, Sunset Heights)
  bolt.png          lightning bolt (Thunderstorm flashes)
  whale.png         low-poly sky whale, facing right (Whale Migration)
  rift.png          jagged violet rift portal (Rift Storm)
  nebula.png        faceted pastel gas cloud (Nebula Bloom, Chapter 2)
  flare.png         sun flare: a faceted starburst of rays (Solar Flare, Chapter 2)
  comet.png         comet, head on the right, long icy tail (Comet Pass, Chapter 2)
  eclipse.png       dark disc with a golden corona (Eclipse, Chapter 2)
  blood_moon.png    big faceted red Moon (Blood Moon, Chapter 2)
  icon_<EventId>.png  128 px round HUD / Observatory badges, one per Config/SkyEvents id
Rendered at 4x and downsampled, like demo_sky.py.

Usage: python art/sky_events.py
"""
import math
import os
import random

from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out", "sky_events")
os.makedirs(OUT, exist_ok=True)
SS = 4


def hexc(h, a=255):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (a,)


def canvas(w, h):
    img = Image.new("RGBA", (w * SS, h * SS), (0, 0, 0, 0))
    return img, ImageDraw.Draw(img)


def finish(img, name):
    w, h = img.size
    img = img.resize((w // SS, h // SS), Image.LANCZOS)
    img.save(os.path.join(OUT, name))
    return img.size


def poly(d, pts, fill):
    d.polygon([(x * SS, y * SS) for x, y in pts], fill=fill)


def star_pts(cx, cy, r_out, r_in, n=5, rot=-math.pi / 2):
    pts = []
    for i in range(n * 2):
        r = r_out if i % 2 == 0 else r_in
        a = rot + i * math.pi / n
        pts.append((cx + math.cos(a) * r, cy + math.sin(a) * r))
    return pts


def layer(base_img, draw_fn, w, h):
    """Draw on a separate layer and alpha-composite it, so translucent facets blend."""
    lay, d = canvas(w, h)
    draw_fn(d)
    base_img.alpha_composite(lay)


# ------------------------------------------------------------------------ Star Shower
def star_streak():
    W, H = 320, 64
    img, d = canvas(W, H)
    cy = H / 2
    head = W - 34
    # tail: facets that taper and fade toward the left
    steps = 7
    for i in range(steps):
        x0 = head - (i + 1) * (head - 8) / steps
        x1 = head - i * (head - 8) / steps
        t0 = 1 - (i + 1) / steps
        t1 = 1 - i / steps
        a = int(40 + 180 * t1)
        top = [(x1, cy - 9 * t1 - 1), (x0, cy - 9 * t0 - 0.5), (x0, cy)]
        bot = [(x1, cy), (x0, cy), (x0, cy + 9 * t0 + 0.5), (x1, cy + 9 * t1 + 1)]
        layer(img, lambda dd, top=top, a=a: poly(dd, top + [(x1, cy)], hexc("#fff6c8", a)), W, H)
        layer(img, lambda dd, bot=bot, a=a: poly(dd, bot, hexc("#ffd86b", int(a * 0.85))), W, H)
    d = ImageDraw.Draw(img)
    poly(d, star_pts(head, cy, 24, 10), hexc("#ffd23c"))
    poly(d, star_pts(head, cy, 15, 7), hexc("#fff3b0"))
    poly(d, [(head - 4, cy - 4), (head + 4, cy - 4), (head, cy + 3)], hexc("#ffffff"))
    return finish(img, "star_streak.png")


def star_spark():
    W = H = 48
    img, d = canvas(W, H)
    c = W / 2
    poly(d, star_pts(c, c, 22, 5, n=4, rot=0), hexc("#fff3b0"))
    poly(d, star_pts(c, c, 12, 3, n=4, rot=math.pi / 4), hexc("#ffffff", 230))
    return finish(img, "star_spark.png")


# ------------------------------------------------------------------------ Aurora Night
def aurora():
    """Three smooth aurora ribbons (#814): each band is one continuous curtain, a bright upper rim
    fading softly downward, one colour per band with a gentle hue drift along it. Every wave has a
    whole number of periods across the width, so the image tiles seamlessly."""
    W, H = 1024, 256
    bands = [
        # top colour, bottom colour, mid y, thickness, amplitude, phase
        ("#b4ffe0", "#4fd9a8", 72, 46, 20, 0.0),
        ("#9af2ea", "#2fb3b0", 122, 40, 18, 1.7),
        ("#d2c2ff", "#8a6cf0", 170, 36, 16, 3.1),
    ]
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    acc = [[(0.0, 0.0, 0.0, 0.0)] * H for _ in range(W)]
    for top_hex, bot_hex, y0, thick, amp, ph in bands:
        ct, cb = hexc(top_hex), hexc(bot_hex)
        for x in range(W):
            u = 2 * math.pi * x / W
            top = y0 + amp * math.sin(2 * u + ph) + amp * 0.35 * math.sin(5 * u + ph * 1.3)
            t = thick * (1 + 0.22 * math.sin(3 * u + ph * 0.7))
            glow = 0.85 + 0.15 * math.sin(4 * u + ph * 2.1)  # gentle brightness drift along the band
            col = acc[x]
            for y in range(max(0, int(top - 6)), min(H, int(top + t + 2))):
                v = (y + 0.5 - top) / t
                if v < 0:
                    a = max(0.0, 1 + v * t / 4.0)  # 4 px soft rim above the curtain
                else:
                    a = max(0.0, 1 - v) ** 1.35
                a *= 0.96 * glow
                if a <= 0:
                    continue
                k = min(1.0, max(0.0, v))
                c = tuple(ct[i] + (cb[i] - ct[i]) * k for i in range(3))
                r0, g0, b0, a0 = col[y]
                na = a + a0 * (1 - a)
                mix = lambda cn, co: (cn * a + co * a0 * (1 - a)) / na
                col[y] = (mix(c[0], r0), mix(c[1], g0), mix(c[2], b0), na)
    for x in range(W):
        for y in range(H):
            r, g, b, a = acc[x][y]
            if a > 0:
                px[x, y] = (int(r + 0.5), int(g + 0.5), int(b + 0.5), int(a * 255 + 0.5))
    img.save(os.path.join(OUT, "aurora.png"))
    return img.size


# ------------------------------------------------------------------------ Crystal Hail
def ice_shard():
    W, H = 64, 128
    img, d = canvas(W, H)
    cx = W / 2
    top, bot, mid_y, half = 6, H - 6, H * 0.42, 20
    left = [(cx, top), (cx - half, mid_y), (cx, bot)]
    right = [(cx, top), (cx + half, mid_y), (cx, bot)]
    poly(d, left, hexc("#bfefff"))
    poly(d, right, hexc("#86d6f5"))
    poly(d, [(cx, top), (cx - half * 0.45, mid_y), (cx, mid_y + 10)], hexc("#ffffff", 220))
    poly(d, [(cx, bot), (cx + half, mid_y), (cx + half * 0.5, mid_y + 6)], hexc("#5fb8e0"))
    return finish(img, "ice_shard.png")


# ------------------------------------------------------------------------ Thunderstorm
def storm_cloud():
    W, H = 512, 256
    img, d = canvas(W, H)
    rnd = random.Random(7)
    puffs = []
    for i in range(6):
        cx = 70 + i * 74 + rnd.uniform(-10, 10)
        cy = 140 - math.sin(i / 5 * math.pi) * 45 + rnd.uniform(-6, 6)
        r = rnd.uniform(52, 78)
        puffs.append((cx, cy, r))
    # solid body behind the puffs (no gaps between them), then shade rim, base, top facets
    x0, x1 = puffs[0][0] - 40, puffs[-1][0] + 40
    poly(d, [(x0, 150), (puffs[1][0], 110), (puffs[-2][0], 110), (x1, 150), (x1 - 20, 214), (x0 + 20, 214)], hexc("#2f2c4c"))
    poly(d, [(x0 + 6, 150), (puffs[1][0], 116), (puffs[-2][0], 116), (x1 - 6, 150), (x1 - 24, 196), (x0 + 24, 196)], hexc("#4b4870"))
    for cx, cy, r in puffs:
        poly(d, [(cx + math.cos(a) * r * 1.05, cy + 8 + math.sin(a) * r * 0.85) for a in [j / 7 * 6.283 + 0.3 for j in range(7)]], hexc("#2f2c4c"))
    for cx, cy, r in puffs:
        poly(d, [(cx + math.cos(a) * r, cy + math.sin(a) * r * 0.8) for a in [j / 7 * 6.283 + 0.3 for j in range(7)]], hexc("#4b4870"))
    for cx, cy, r in puffs:
        poly(d, [(cx - r * 0.55, cy - r * 0.25), (cx - r * 0.1, cy - r * 0.72), (cx + r * 0.45, cy - r * 0.45), (cx + r * 0.1, cy - r * 0.1)], hexc("#625e90"))
    return finish(img, "storm_cloud.png")


def bolt():
    W, H = 96, 256
    img, d = canvas(W, H)
    pts = [(58, 4), (22, 120), (48, 120), (30, 252), (78, 100), (50, 100), (70, 4)]
    poly(d, pts, hexc("#ffd23c"))
    core = [(60, 18), (34, 116), (54, 116), (40, 220), (68, 108), (46, 108), (64, 18)]
    poly(d, core, hexc("#fff8d0"))
    return finish(img, "bolt.png")


# ------------------------------------------------------------------------ Whale Migration
def whale():
    W, H = 900, 360
    img, d = canvas(W, H)
    body_top, body_bot, belly = hexc("#7fa8e8"), hexc("#5f87d0"), hexc("#dde8ff")
    # body: a faceted lens from tail (x=170) to nose (x=860)
    top = [(170, 175), (260, 128), (380, 96), (520, 86), (660, 98), (780, 130), (860, 178)]
    bot = [(860, 178), (790, 232), (660, 262), (500, 268), (360, 252), (250, 222), (170, 190)]
    for i in range(len(top) - 1):
        a, b = top[i], top[i + 1]
        poly(d, [a, b, (b[0], 182), (a[0], 182)], body_top if i % 2 == 0 else hexc("#8db4ee"))
    for i in range(len(bot) - 1):
        a, b = bot[i], bot[i + 1]
        poly(d, [(a[0], 182), a, b, (b[0], 182)], body_bot if i % 2 == 0 else hexc("#6a92d8"))
    # belly stripes
    poly(d, [(360, 236), (660, 246), (790, 214), (660, 262), (500, 268), (360, 252)], belly)
    # tail fluke (left)
    poly(d, [(176, 182), (70, 96), (110, 178)], hexc("#7fa8e8"))
    poly(d, [(176, 186), (70, 270), (110, 190)], hexc("#5f87d0"))
    poly(d, [(110, 178), (176, 182), (176, 186), (110, 190)], hexc("#6a92d8"))
    # pectoral fin
    poly(d, [(560, 214), (470, 300), (620, 232)], hexc("#5f87d0"))
    # eye + smile
    d.ellipse([(770 - 8) * SS, (165 - 8) * SS, (770 + 8) * SS, (165 + 8) * SS], fill=hexc("#1a2040"))
    d.ellipse([(773 - 3) * SS, (162 - 3) * SS, (773 + 3) * SS, (162 + 3) * SS], fill=hexc("#ffffff"))
    poly(d, [(800, 200), (840, 196), (836, 202), (802, 206)], hexc("#3d5ea8"))
    # back spots (stars)
    for x, y, r in ((430, 118, 10), (520, 108, 8), (610, 116, 9)):
        poly(d, star_pts(x, y, r, r * 0.45, n=4, rot=0), hexc("#f3f7ff"))
    return finish(img, "whale.png")


# ------------------------------------------------------------------------ Rift Storm
def rift():
    W = H = 512
    img, _ = canvas(W, H)
    c = W / 2
    rings = [(230, "#6a3fd0", 150), (190, "#a44cff", 190), (150, "#ff5fd2", 210), (110, "#3a1a7a", 255), (70, "#14082e", 255)]
    rnd = random.Random(11)
    for r, col, a in rings:
        n = 14
        pts = []
        for j in range(n * 2):
            ang = j / (n * 2) * 2 * math.pi + r * 0.01
            rr = r * (1.0 if j % 2 == 0 else rnd.uniform(0.8, 0.9))
            pts.append((c + math.cos(ang) * rr, c + math.sin(ang) * rr))
        layer(img, lambda dd, pts=pts, col=col, a=a: poly(dd, pts, hexc(col, a)), W, H)
    d = ImageDraw.Draw(img)
    for _ in range(9):
        ang = rnd.uniform(0, 2 * math.pi)
        rr = rnd.uniform(120, 220)
        poly(d, star_pts(c + math.cos(ang) * rr, c + math.sin(ang) * rr, 10, 3, n=4, rot=0), hexc("#fff3ff"))
    return finish(img, "rift.png")


# ------------------------------------------------------------------------ HUD / Observatory badges
def badge(name, draw_symbol, ring="#ffc83c", fill="#262a4a"):
    W = H = 128
    img, d = canvas(W, H)
    d.ellipse([4 * SS, 4 * SS, 124 * SS, 124 * SS], fill=hexc(ring))
    d.ellipse([12 * SS, 12 * SS, 116 * SS, 116 * SS], fill=hexc(fill))
    draw_symbol(d)
    return finish(img, name)


def icons():
    badge("icon_StarShower.png", lambda d: (
        poly(d, [(20, 92), (60, 60), (64, 68)], hexc("#ffd86b", 220)),
        poly(d, star_pts(72, 54, 26, 11), hexc("#ffd23c")),
    ))

    def aur(d):
        for k, col in enumerate(("#7cf5c8", "#46d6c8", "#a98bff")):
            y = 46 + k * 16
            pts = [(22, y), (44, y - 10), (64, y), (86, y - 10), (106, y), (106, y + 9), (86, y - 1), (64, y + 9), (44, y - 1), (22, y + 9)]
            poly(d, pts, hexc(col))
    badge("icon_AuroraNight.png", aur)
    badge("icon_CrystalHail.png", lambda d: (
        poly(d, [(64, 18), (40, 60), (64, 110)], hexc("#bfefff")),
        poly(d, [(64, 18), (88, 60), (64, 110)], hexc("#86d6f5")),
    ))
    badge("icon_Thunderstorm.png", lambda d: (
        poly(d, [(72, 16), (40, 68), (60, 68), (46, 112), (88, 56), (66, 56), (82, 16)], hexc("#ffd23c")),
    ))

    def wh(d):
        poly(d, [(34, 64), (54, 46), (80, 44), (100, 56), (104, 66), (88, 80), (58, 82), (34, 70)], hexc("#7fa8e8"))
        poly(d, [(34, 66), (18, 48), (26, 66), (18, 84)], hexc("#5f87d0"))
        poly(d, [(58, 74), (88, 72), (82, 80), (58, 82)], hexc("#dde8ff"))
        d.ellipse([88 * SS, 56 * SS, 94 * SS, 62 * SS], fill=hexc("#1a2040"))
    badge("icon_WhaleMigration.png", wh)

    def rf(d):
        for r, col in ((44, "#a44cff"), (32, "#ff5fd2"), (20, "#14082e")):
            poly(d, star_pts(64, 64, r, r * 0.82, n=10, rot=r * 0.05), hexc(col))
    badge("icon_RiftStorm.png", rf)


# ------------------------------------------------------------------------ Chapter 2 events
def nebula():
    W, H = 512, 320
    img, _ = canvas(W, H)
    rnd = random.Random(21)
    cols = ["#ff7ad9", "#b48cff", "#6fd8ff", "#ffa8e8", "#8f7bff"]
    for i in range(22):
        cx = 70 + rnd.uniform(0, W - 140)
        cy = 60 + rnd.uniform(0, H - 120)
        r = rnd.uniform(34, 80)
        n = rnd.randint(6, 9)
        pts = [(cx + math.cos(j / n * 2 * math.pi + rnd.uniform(-0.2, 0.2)) * r * rnd.uniform(0.7, 1.05),
                cy + math.sin(j / n * 2 * math.pi) * r * 0.7 * rnd.uniform(0.7, 1.05)) for j in range(n)]
        col = cols[i % len(cols)]
        layer(img, lambda dd, pts=pts, col=col: poly(dd, pts, hexc(col, 70)), W, H)
        inner = [(cx + (x - cx) * 0.55, cy + (y - cy) * 0.55) for x, y in pts]
        layer(img, lambda dd, pts=inner, col=col: poly(dd, pts, hexc(col, 80)), W, H)
    d = ImageDraw.Draw(img)
    for _ in range(14):
        poly(d, star_pts(rnd.uniform(30, W - 30), rnd.uniform(30, H - 30), 7, 2, n=4, rot=0), hexc("#ffffff", 220))
    return finish(img, "nebula.png")


def flare():
    W = H = 512
    img, _ = canvas(W, H)
    c = W / 2
    n = 16
    for k in range(n):
        a0 = k / n * 2 * math.pi
        a1 = a0 + math.pi / n * 0.7
        long = 250 if k % 2 == 0 else 170
        pts = [(c, c), (c + math.cos(a0) * long, c + math.sin(a0) * long), (c + math.cos(a1) * long * 0.9, c + math.sin(a1) * long * 0.9)]
        layer(img, lambda dd, pts=pts, k=k: poly(dd, pts, hexc("#ffb43c" if k % 2 == 0 else "#ff8a3c", 170)), W, H)
    for r, col, a in ((110, "#ff9a3c", 230), (80, "#ffc84a", 255), (50, "#fff0a0", 255)):
        pts = [(c + math.cos(j / 12 * 2 * math.pi) * r, c + math.sin(j / 12 * 2 * math.pi) * r) for j in range(12)]
        layer(img, lambda dd, pts=pts, col=col, a=a: poly(dd, pts, hexc(col, a)), W, H)
    return finish(img, "flare.png")


def comet():
    W, H = 640, 160
    img, d = canvas(W, H)
    cy = H / 2
    head = W - 60
    steps = 9
    for i in range(steps):
        x0 = head - (i + 1) * (head - 10) / steps
        x1 = head - i * (head - 10) / steps
        t0, t1 = 1 - (i + 1) / steps, 1 - i / steps
        a = int(35 + 170 * t1)
        top = [(x1, cy - 34 * t1), (x0, cy - 34 * t0), (x0, cy), (x1, cy)]
        bot = [(x1, cy), (x0, cy), (x0, cy + 34 * t0), (x1, cy + 34 * t1)]
        layer(img, lambda dd, top=top, a=a: poly(dd, top, hexc("#e6f8ff", a)), W, H)
        layer(img, lambda dd, bot=bot, a=a: poly(dd, bot, hexc("#8fd8ff", int(a * 0.85))), W, H)
    d = ImageDraw.Draw(img)
    poly(d, star_pts(head, cy, 44, 34, n=7, rot=0.2), hexc("#9fb8d8"))
    poly(d, star_pts(head + 4, cy - 3, 32, 24, n=7, rot=0.5), hexc("#dff1ff"))
    poly(d, [(head - 10, cy - 14), (head + 12, cy - 14), (head + 2, cy + 6)], hexc("#ffffff"))
    return finish(img, "comet.png")


def eclipse():
    W = H = 512
    img, _ = canvas(W, H)
    c = W / 2
    for r, a in ((250, 60), (222, 110), (196, 170)):
        n = 20
        pts = [(c + math.cos(j / n * 2 * math.pi) * r * (1 if j % 2 == 0 else 0.93),
                c + math.sin(j / n * 2 * math.pi) * r * (1 if j % 2 == 0 else 0.93)) for j in range(n)]
        layer(img, lambda dd, pts=pts, a=a: poly(dd, pts, hexc("#ffc84a", a)), W, H)
    d = ImageDraw.Draw(img)
    r = 170
    n = 24
    poly(d, [(c + math.cos(j / n * 2 * math.pi) * r, c + math.sin(j / n * 2 * math.pi) * r) for j in range(n)], hexc("#0d0b1c"))
    poly(d, [(c + math.cos(j / n * 2 * math.pi) * r * 0.82, c + math.sin(j / n * 2 * math.pi) * r * 0.82) for j in range(n)], hexc("#1a1633"))
    return finish(img, "eclipse.png")


def blood_moon():
    W = H = 512
    img, d = canvas(W, H)
    c = W / 2
    r = 220
    n = 24
    ring = [(c + math.cos(j / n * 2 * math.pi) * r, c + math.sin(j / n * 2 * math.pi) * r) for j in range(n)]
    poly(d, ring, hexc("#b0262e"))
    for j in range(0, n, 2):  # lit facets toward the upper right
        a0, a1 = j / n * 2 * math.pi, (j + 1) / n * 2 * math.pi
        lit = math.cos((a0 + a1) / 2 + math.pi / 4)
        col = "#e5483f" if lit > 0 else "#8d1d2c"
        poly(d, [(c, c), ring[j], ring[(j + 1) % n]], hexc(col))
    rnd = random.Random(5)
    for _ in range(7):
        x, y, rr = c + rnd.uniform(-130, 130), c + rnd.uniform(-130, 130), rnd.uniform(16, 34)
        poly(d, [(x + math.cos(k / 6 * 2 * math.pi) * rr, y + math.sin(k / 6 * 2 * math.pi) * rr * 0.8) for k in range(6)], hexc("#7a1626", 200))
    return finish(img, "blood_moon.png")


def icons_ch2():
    def nb(d):
        for x, y, r, col in ((50, 62, 26, "#ff7ad9"), (74, 56, 26, "#b48cff"), (64, 76, 22, "#6fd8ff")):
            poly(d, [(x + math.cos(k / 7 * 2 * math.pi) * r, y + math.sin(k / 7 * 2 * math.pi) * r * 0.75) for k in range(7)], hexc(col, 230))
    badge("icon_NebulaBloom.png", nb, ring="#ff7ad9")

    def sf(d):
        for k in range(12):
            a = k / 12 * 2 * math.pi
            poly(d, [(64, 64), (64 + math.cos(a) * 44, 64 + math.sin(a) * 44), (64 + math.cos(a + 0.25) * 36, 64 + math.sin(a + 0.25) * 36)], hexc("#ff9a3c"))
        poly(d, [(64 + math.cos(j / 10 * 2 * math.pi) * 22, 64 + math.sin(j / 10 * 2 * math.pi) * 22) for j in range(10)], hexc("#fff0a0"))
    badge("icon_SolarFlare.png", sf, ring="#ff9a3c")

    def cm(d):
        poly(d, [(20, 94), (70, 56), (76, 70)], hexc("#8fd8ff", 220))
        poly(d, star_pts(80, 50, 20, 14, n=7, rot=0.2), hexc("#dff1ff"))
    badge("icon_CometPass.png", cm, ring="#8fd8ff")

    def ec(d):
        poly(d, [(64 + math.cos(j / 16 * 2 * math.pi) * 40, 64 + math.sin(j / 16 * 2 * math.pi) * 40) for j in range(16)], hexc("#ffc84a"))
        poly(d, [(64 + math.cos(j / 16 * 2 * math.pi) * 30, 64 + math.sin(j / 16 * 2 * math.pi) * 30) for j in range(16)], hexc("#0d0b1c"))
    badge("icon_Eclipse.png", ec, ring="#ffc84a")

    def bm(d):
        poly(d, [(64 + math.cos(j / 16 * 2 * math.pi) * 38, 64 + math.sin(j / 16 * 2 * math.pi) * 38) for j in range(16)], hexc("#e5483f"))
        poly(d, [(64, 64), (64 + 38, 64), (64 + math.cos(0.8) * 38, 64 + math.sin(0.8) * 38)], hexc("#8d1d2c"))
    badge("icon_BloodMoon.png", bm, ring="#e5483f")


if __name__ == "__main__":
    sizes = {
        "star_streak": star_streak(),
        "star_spark": star_spark(),
        "aurora": aurora(),
        "ice_shard": ice_shard(),
        "storm_cloud": storm_cloud(),
        "bolt": bolt(),
        "whale": whale(),
        "rift": rift(),
        "nebula": nebula(),
        "flare": flare(),
        "comet": comet(),
        "eclipse": eclipse(),
        "blood_moon": blood_moon(),
    }
    icons()
    icons_ch2()
    for k, v in sizes.items():
        print(k, v)
    print("written to", OUT)
