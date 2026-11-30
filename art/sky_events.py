"""Sky Event art (Stage 8 #284) in the flat low-poly look of the approved flight demo (art/demo_sky.py).

Sprites (transparent PNG, art/out/sky_events/):
  star_streak.png   shooting star (Star Shower), head on the right
  star_spark.png    4-point sparkle (Star Shower particles, Rift Storm)
  aurora.png        three faceted aurora ribbons (Aurora Night), tiles horizontally
  ice_shard.png     faceted crystal shard (Crystal Hail particles)
  storm_cloud.png   dark faceted storm cloud (Thunderstorm, Sunset Heights)
  bolt.png          lightning bolt (Thunderstorm flashes)
  whale.png         low-poly sky whale, facing right (Whale Migration)
  rift.png          jagged violet rift portal (Rift Storm)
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
    W, H = 1024, 256
    img, _ = canvas(W, H)
    bands = [
        ("#7cf5c8", "#5fe0b4", 70, 38, 0.0),
        ("#46d6c8", "#36b8b0", 120, 34, 1.7),
        ("#a98bff", "#8a6cf0", 168, 30, 3.1),
    ]
    seg = 32
    for col_a, col_b, y0, thick, phase in bands:
        for i in range(seg):
            x0, x1 = i * W / seg, (i + 1) * W / seg
            # whole sine periods across the width so the image tiles
            ya = y0 + math.sin(phase + 2 * math.pi * 2 * i / seg) * 22
            yb = y0 + math.sin(phase + 2 * math.pi * 2 * (i + 1) / seg) * 22
            col = col_a if i % 2 == 0 else col_b
            # bright upper edge, curtain fading downward in three facets
            for k, (f0, f1, a) in enumerate(((0, 0.25, 210), (0.25, 0.6, 140), (0.6, 1.0, 70))):
                pts = [(x0, ya + thick * f0), (x1, yb + thick * f0), (x1, yb + thick * f1), (x0, ya + thick * f1)]
                layer(img, lambda dd, pts=pts, col=col, a=a: poly(dd, pts, hexc(col, a)), W, H)
    return finish(img, "aurora.png")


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
    }
    icons()
    for k, v in sizes.items():
        print(k, v)
    print("written to", OUT)
