"""Rift sky landmarks (#530 part 2): one far layer per rift tier, flat low-poly like the approved
demo (art/demo_sky.py). Each image is horizontally tileable so SkyController can scroll it.

  rift_1.png  Anomaly: broken cubes floating at odd angles (green / magenta, some missing a face)
  rift_2.png  Flicker: thin zig-zag spires with pale yellow tips
  rift_3.png  Static: tall slabs banded with grey "static"
  rift_4.png  Echo: one mountain range repeated three times, each copy offset and fainter
  rift_5.png  Mirage: upside-down dunes and pyramids hanging from the top, wavy reflection

R1-R4 sit on the bottom of the screen (anchor "bottom"), R5 hangs from the top (anchor "top").
Colours follow Shared/RiftSkyPalette. Rendered at 4x and downsampled (anti-aliased edges).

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
        ],
    }
    with open(os.path.join(OUT, "meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    # contact sheet for review: each tier over its palette's mid colour, tiled twice
    mids = [(140, 96, 176), (160, 160, 160), (130, 130, 130), (60, 90, 150), (180, 140, 90)]
    sheet = Image.new("RGB", (W * 2, H * 5))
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
