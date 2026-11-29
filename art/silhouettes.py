"""Giant sky silhouettes (Stage 3, #162): friendly shapes gliding far behind the flight sky.

Flat low-poly, in the style of demo_sky.py: neutral light-grey facets that the game tints with
ImageColor3 (dark navy at low alpha in the day sky, pale lavender up in space), so the facets read
as soft shading, never detail. Both face right; the game mirrors them for a right-to-left glide.
  whale.png        a round sky whale with a big tail fluke, a pectoral fin and a calm eye
  ribbonfish.png   a long wavy ribbon fish with a fin crest along its back
Rendered at 4x and downsampled for clean anti-aliased edges.

Usage: python art/silhouettes.py   -> art/out/silhouettes/*.png (+ sizes.json)
"""
import json
import math
import os

from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out", "silhouettes")
os.makedirs(OUT, exist_ok=True)
SS = 4  # supersampling

# neutral tones, like the demo clouds: the game tints the whole image
HI, BASE, SHADE = 1.0, 0.93, 0.84


def grey(v, a=255):
    g = int(round(v * 255))
    return (g, g, g, a)


def canvas(w, h):
    return Image.new("RGBA", (w * SS, h * SS), (0, 0, 0, 0))


def finish(img, name):
    w, h = img.size
    img = img.resize((w // SS, h // SS), Image.LANCZOS)
    img.save(os.path.join(OUT, name))
    return img.size


def poly(d, pts, fill):
    d.polygon([(x * SS, y * SS) for x, y in pts], fill=fill)


def fan(d, centre, ring, shades):
    """Facet a convex-ish outline as a triangle fan from `centre`, cycling `shades`."""
    n = len(ring)
    for i in range(n):
        a, b = ring[i], ring[(i + 1) % n]
        poly(d, [centre, a, b], grey(shades[i % len(shades)]))


def hole(img, cx, cy, r):
    """Punch a transparent round hole (an eye that the sky shows through)."""
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).ellipse(
        [(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS], fill=255
    )
    alpha = img.getchannel("A")
    alpha.paste(0, mask=mask)
    img.putalpha(alpha)


# --------------------------------------------------------------------------- whale
def whale():
    W, H = 1024, 512
    img = canvas(W, H)
    d = ImageDraw.Draw(img)

    # body: a teardrop, round head on the right, tapering to the tail stock on the left
    cx, cy = 600, 250
    ring = []
    steps = 18
    for i in range(steps):
        t = i / steps * 2 * math.pi
        x = math.cos(t)
        y = math.sin(t)
        # fuller at the head (x > 0), thinner toward the tail (x < 0); flatter belly
        rx = 330 if x > 0 else 400
        ry = 150 * (0.55 + 0.45 * (x + 1) / 2) * (1.0 if y < 0 else 0.92)
        ring.append((cx + x * rx, cy + y * ry))
    # body facets: upper half lighter, belly a little darker
    for i in range(steps):
        a, b = ring[i], ring[(i + 1) % steps]
        mid_y = (a[1] + b[1]) / 2
        shade = (HI if i % 2 == 0 else BASE) if mid_y < cy else (BASE if i % 2 == 0 else SHADE)
        poly(d, [(cx + 40, cy - 10), a, b], grey(shade))

    # tail stock and fluke (left)
    stock = [(250, 225), (150, 238), (150, 262), (250, 282)]
    poly(d, stock, grey(BASE))
    poly(d, [(160, 240), (60, 150), (95, 248)], grey(HI))  # upper fluke
    poly(d, [(160, 260), (60, 350), (95, 252)], grey(SHADE))  # lower fluke
    poly(d, [(160, 240), (95, 248), (95, 252), (160, 260)], grey(BASE))

    # pectoral fin (a soft paddle under the body)
    poly(d, [(560, 330), (500, 430), (470, 425), (520, 320)], grey(SHADE))
    poly(d, [(560, 330), (530, 400), (500, 430)], grey(BASE))

    # small dorsal bump
    poly(d, [(420, 140), (380, 112), (350, 150)], grey(BASE))

    # calm eye: the sky shows through
    hole(img, 830, 230, 13)
    return finish(img, "whale.png")


# --------------------------------------------------------------------------- ribbon fish
def ribbonfish():
    W, H = 1024, 384
    img = canvas(W, H)
    d = ImageDraw.Draw(img)

    # centre line: a gentle wave, head on the right
    n = 26
    x0, x1 = 60, 900
    pts = []
    for i in range(n + 1):
        u = i / n
        x = x0 + (x1 - x0) * u
        y = 190 + math.sin(u * math.pi * 2.2 + 0.6) * 55 * (1 - 0.6 * u)
        pts.append((x, y))

    def width(u):
        # thin tail, widest just behind the head
        return 6 + 44 * math.sin(min(1.0, u * 1.15) * math.pi * 0.5) ** 1.6

    top, bot = [], []
    for i, (x, y) in enumerate(pts):
        u = i / n
        # normal of the centre line
        a = pts[max(0, i - 1)]
        b = pts[min(n, i + 1)]
        tx, ty = b[0] - a[0], b[1] - a[1]
        ln = math.hypot(tx, ty) or 1
        nx, ny = -ty / ln, tx / ln
        w = width(u)
        top.append((x - nx * w, y - ny * w))
        bot.append((x + nx * w, y + ny * w))

    # body quads, each split in two facets (light top, darker bottom)
    for i in range(n):
        tA, tB, bA, bB = top[i], top[i + 1], bot[i], bot[i + 1]
        c0 = pts[i]
        c1 = pts[i + 1]
        poly(d, [tA, tB, c1, c0], grey(HI if i % 2 == 0 else BASE))
        poly(d, [c0, c1, bB, bA], grey(BASE if i % 2 == 0 else SHADE))

    # soft continuous fin along the back (like an oarfish), its height gently rippling
    fin = []
    for i in range(2, n):
        u = i / n
        a = pts[max(0, i - 1)]
        b = pts[min(n, i + 1)]
        tx, ty = b[0] - a[0], b[1] - a[1]
        ln = math.hypot(tx, ty) or 1
        nx, ny = -ty / ln, tx / ln
        h = (10 + 16 * math.sin(u * math.pi)) * (0.8 + 0.2 * math.sin(i * 1.3))
        fin.append((top[i][0] - nx * h, top[i][1] - ny * h))
    for k in range(len(fin) - 1):
        i = k + 2
        poly(d, [top[i], top[i + 1], fin[k + 1], fin[k]], grey(BASE if k % 2 == 0 else SHADE))

    # rounded head (a facet fan that overlaps the last body segment, so there is no seam)
    hx, hy = pts[-1]
    head = []
    for k in range(11):
        t = -math.pi / 2 - 0.35 + k / 10 * (math.pi + 0.7)
        head.append((hx - 14 + math.cos(t) * 62, hy + math.sin(t) * 48))
    fan(d, (hx - 20, hy), head, [HI, BASE, HI, BASE, HI, BASE, SHADE, BASE, SHADE, BASE, SHADE])
    # three long, soft crest streamers above the head (friendly, flowing back)
    for k, (dx, ln) in enumerate([(-34, 110), (-14, 150), (6, 95)]):
        bx, by = hx + dx, hy - 36
        poly(d, [(bx - 8, by + 4), (bx + 8, by), (bx - ln, by - 70 - k * 10)], grey(BASE if k % 2 == 0 else HI))

    # long trailing tail streamer
    tx, ty = pts[0]
    poly(d, [(tx + 4, ty - 5), (tx - 50, ty - 30), (tx - 40, ty), (tx + 4, ty + 5)], grey(BASE))

    hole(img, hx + 22, hy - 10, 9)
    return finish(img, "ribbonfish.png")


if __name__ == "__main__":
    sizes = {"whale": whale(), "ribbonfish": ribbonfish()}
    with open(os.path.join(OUT, "sizes.json"), "w") as f:
        json.dump(sizes, f, indent=2)
    print(sizes)
