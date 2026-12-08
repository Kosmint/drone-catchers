"""Store art drafts (#745): 512x512 icons for the 10 passes and 16 developer products of
Config/Monetization, plus the game icon, in the flat low-poly look of art/sky_events.py.
DRAFTS ONLY: nothing is uploaded; the humans approve the sheet first.

Output (art/out/store-icons/):
  <Key>.png     one per Monetization key (LuckyDrone.png, Pet2.png, ...), 512x512, transparent outside the badge
  GameIcon.png  512x512, fully opaque (Concept A of plan/qa/store-listing.md section 4)
  _sheet.png    contact sheet: every icon at 128 px with its in-game name, plus the game icon at 512

Colour family per tab: passes gold on cyan, potions and luck violet/teal, coins warm gold, pets and skins sky blue.
Symbols reuse the shapes of the Sky Event sprites (art/sky_events.py: star streak/spark, bolt, comet,
crystal shard, solar flare, rift swirl, eclipse, nebula), re-drawn here at 512 px instead of upscaled.
Pets follow the shapes and colours of art/creatures-fable/creatures/PetNimbus.py, PetComet.py, PetLuna.py.
Everything is drawn at 4x and downsampled, like sky_events.py.

Usage: python art/store_icons.py
"""
import math
import os

from PIL import Image, ImageDraw, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out", "store-icons")
os.makedirs(OUT, exist_ok=True)
SS = 4
N = 512


def hexc(h, a=255):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (a,)


def mix(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,)


class Pen:
    """Draws in 512-space onto a 4x canvas."""

    def __init__(self, img):
        self.img = img
        self.d = ImageDraw.Draw(img)

    def poly(self, pts, fill, line=None, w=8):
        p = [(x * SS, y * SS) for x, y in pts]
        self.d.polygon(p, fill=fill)
        if line:
            self.d.line(p + [p[0], p[1]], fill=line, width=w * SS, joint="curve")

    def ell(self, cx, cy, rx, ry, fill, line=None, w=8):
        self.d.ellipse([(cx - rx) * SS, (cy - ry) * SS, (cx + rx) * SS, (cy + ry) * SS], fill=fill,
                       outline=line, width=w * SS if line else 0)

    def rrect(self, x0, y0, x1, y1, r, fill, line=None, w=8):
        self.d.rounded_rectangle([x0 * SS, y0 * SS, x1 * SS, y1 * SS], radius=r * SS, fill=fill,
                                 outline=line, width=w * SS if line else 0)

    def line(self, pts, fill, w=8):
        self.d.line([(x * SS, y * SS) for x, y in pts], fill=fill, width=w * SS, joint="curve")

    def text(self, cx, cy, s, size, fill, line=None):
        f = ImageFont.load_default(size=size * SS)
        self.d.text((cx * SS, cy * SS), s, font=f, fill=fill, anchor="mm",
                    stroke_width=(5 * SS if line else 0), stroke_fill=line)


def star_pts(cx, cy, ro, ri, n=5, rot=-math.pi / 2):
    out = []
    for i in range(n * 2):
        r = ro if i % 2 == 0 else ri
        a = rot + i * math.pi / n
        out.append((cx + math.cos(a) * r, cy + math.sin(a) * r))
    return out


# ------------------------------------------------------------------ palettes
GOLD, GOLD_D, GOLD_L = hexc("#ffd23c"), hexc("#e0991a"), hexc("#fff0a0")
INK = hexc("#1a2040")
WHITE = hexc("#ffffff")
FAMILY = {  # top, bottom, outline
    "pass": ("#6fe9ff", "#2a8fe0", "#11487a"),
    "potion": ("#b99bff", "#5a3fc0", "#2a1a6a"),
    "coin": ("#ffe58f", "#f0a020", "#7a4208"),
    "pet": ("#c4ebff", "#6db3f0", "#25558f"),
}


def badge(family, draw_fn):
    top, bot, edge = FAMILY[family]
    img = Image.new("RGBA", (N * SS, N * SS), (0, 0, 0, 0))
    strip = Image.new("RGBA", (1, N))
    for y in range(N):
        strip.putpixel((0, y), mix(hexc(top), hexc(bot), y / (N - 1)))
    grad = strip.resize((N * SS, N * SS), Image.BILINEAR)
    m = 18 * SS
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([m, m, N * SS - m, N * SS - m], radius=96 * SS, fill=255)
    img.paste(grad, (0, 0), mask)
    p = Pen(img)
    # soft low-poly facets
    lay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(lay)
    ld.polygon([(m, m), (330 * SS, m), (m, 330 * SS)], fill=(255, 255, 255, 38))
    ld.polygon([(N * SS - m, N * SS - m), (N * SS - m, 200 * SS), (200 * SS, N * SS - m)], fill=(0, 0, 0, 30))
    img.alpha_composite(Image.composite(lay, Image.new("RGBA", img.size, (0, 0, 0, 0)), mask))
    draw_fn(p)
    ImageDraw.Draw(img).rounded_rectangle([m, m, N * SS - m, N * SS - m], radius=96 * SS,
                                          outline=hexc(edge), width=14 * SS)
    return img


def save(img, name):
    img.resize((N, N), Image.LANCZOS).save(os.path.join(OUT, name + ".png"))


# ------------------------------------------------------------------ symbols
def star(p, cx, cy, r, fill=GOLD, line=GOLD_D, w=8):
    p.poly(star_pts(cx, cy, r, r * 0.46), fill, line, w)
    p.poly(star_pts(cx, cy, r * 0.5, r * 0.23), GOLD_L)


def spark(p, cx, cy, r, fill=WHITE):
    p.poly(star_pts(cx, cy, r, r * 0.22, n=4, rot=0), fill)


def bolt(p, cx, cy, s=1.0, fill=GOLD, line=GOLD_D):
    pts = [(72, 16), (40, 68), (60, 68), (46, 112), (88, 56), (66, 56), (82, 16)]
    pts = [(cx + (x - 64) * 3.4 * s, cy + (y - 64) * 3.4 * s) for x, y in pts]
    p.poly(pts, fill, line, 9)


def coin(p, cx, cy, r, ry=None):
    ry = ry or r
    p.ell(cx, cy, r, ry, GOLD_D, hexc("#8a4b0a"), 7)
    p.ell(cx, cy - 2, r, ry, GOLD)
    p.ell(cx, cy - 2, r * 0.68, ry * 0.68, GOLD_L, GOLD_D, 5)


def coin_stack(p, cx, base, n, r=70, ry=26, step=26):
    for i in range(n):
        y = base - i * step
        p.rrect(cx - r, y - ry, cx + r, y + 14, 14, GOLD_D, hexc("#8a4b0a"), 7)
        p.ell(cx, y, r, ry, GOLD, hexc("#8a4b0a"), 7)
        p.ell(cx, y, r * 0.62, ry * 0.58, GOLD_L)


def crown(p, cx, cy):
    pts = [(cx - 130, cy + 90), (cx - 150, cy - 70), (cx - 70, cy), (cx, cy - 110), (cx + 70, cy), (cx + 150, cy - 70), (cx + 130, cy + 90)]
    p.poly(pts, GOLD, GOLD_D, 10)
    p.rrect(cx - 130, cy + 60, cx + 130, cy + 110, 14, GOLD_D, hexc("#8a4b0a"), 6)
    for dx, col in ((-70, "#ff5f8f"), (0, "#39d5ff"), (70, "#7cf5c8")):
        p.ell(cx + dx, cy + 85, 17, 17, hexc(col), hexc("#8a4b0a"), 4)
    for x, y in ((cx - 150, cy - 70), (cx, cy - 110), (cx + 150, cy - 70)):
        p.ell(x, y, 17, 17, GOLD_L, GOLD_D, 5)


def rocket(p, cx, cy, tilt=0.0, flame=True):
    def T(x, y):
        a = math.radians(tilt)
        return (cx + x * math.cos(a) - y * math.sin(a), cy + x * math.sin(a) + y * math.cos(a))
    if flame:
        p.poly([T(-34, 70), T(0, 170), T(34, 70)], hexc("#ff8a30"), hexc("#b84a10"), 6)
        p.poly([T(-16, 70), T(0, 128), T(16, 70)], hexc("#ffe27a"))
    p.poly([T(-58, 30), T(-100, 100), T(-30, 80)], hexc("#ff6f6f"), hexc("#7a2230"), 8)
    p.poly([T(58, 30), T(100, 100), T(30, 80)], hexc("#ff6f6f"), hexc("#7a2230"), 8)
    p.poly([T(0, -140), T(-52, -40), T(-46, 80), T(46, 80), T(52, -40)], hexc("#f4f8ff"), hexc("#3a4a78"), 9)
    p.poly([T(0, -140), T(-40, -62), T(40, -62)], hexc("#ff6f6f"), hexc("#7a2230"), 7)
    wx, wy = T(0, -4)
    p.ell(wx, wy, 26, 26, hexc("#39d5ff"), hexc("#3a4a78"), 7)


def drone(p, cx, cy, s=1.0):
    def X(x, y):
        return (cx + x * s, cy + y * s)
    p.poly([X(-120, -70), X(-40, -90), X(-40, -62), X(-120, -48)], hexc("#c8d4f0"), hexc("#3a4a78"), 6)
    p.poly([X(120, -70), X(40, -90), X(40, -62), X(120, -48)], hexc("#c8d4f0"), hexc("#3a4a78"), 6)
    p.ell(cx, cy, 98 * s, 74 * s, hexc("#f4f8ff"), hexc("#3a4a78"), int(9 * s))
    p.ell(cx, cy + 20 * s, 66 * s, 38 * s, hexc("#1a2848"), None)
    p.ell(cx, cy + 20 * s, 22 * s, 22 * s, hexc("#39d5ff"))
    p.ell(cx - 6 * s, cy + 12 * s, 7 * s, 7 * s, WHITE)
    p.poly([X(-98, 10), X(-70, 60), X(-84, 80), X(-112, 30)], hexc("#ffc7a8"))
    p.poly([X(98, 10), X(70, 60), X(84, 80), X(112, 30)], hexc("#ffc7a8"))
    p.poly([X(-24, 70), X(24, 70), X(14, 100), X(-14, 100)], hexc("#39d5ff"), hexc("#3a4a78"), 5)


def comet_shape(p, cx, cy, s=1.0):
    p.poly([(cx - 150 * s, cy + 150 * s), (cx - 24 * s, cy - 30 * s), (cx + 30 * s, cy + 24 * s)], hexc("#ffb060", 230))
    p.poly([(cx - 110 * s, cy + 120 * s), (cx - 14 * s, cy - 10 * s), (cx + 10 * s, cy + 14 * s)], hexc("#fff1b0"))
    p.ell(cx + 50 * s, cy - 50 * s, 78 * s, 78 * s, hexc("#e8f6ff"), hexc("#5a7aa8"), 8)
    p.ell(cx + 40 * s, cy - 60 * s, 34 * s, 34 * s, WHITE)


def potion(p, liquid, liquid_d, symbol):
    cx = 256
    p.rrect(cx - 34, 74, cx + 34, 120, 10, hexc("#c98a52"), hexc("#5a3a1a"), 7)  # cork
    p.poly([(cx - 40, 112), (cx + 40, 112), (cx + 44, 196), (cx + 128, 330), (cx + 128, 400), (cx + 90, 448),
            (cx - 90, 448), (cx - 128, 400), (cx - 128, 330), (cx - 44, 196)], hexc("#e9f4ff", 235), hexc("#2a3a6a"), 11)
    p.poly([(cx - 118, 318), (cx + 118, 318), (cx + 118, 400), (cx + 84, 438), (cx - 84, 438), (cx - 118, 400)],
           liquid, None)
    p.poly([(cx - 118, 318), (cx + 118, 318), (cx + 118, 350), (cx - 118, 350)], liquid_d)
    p.poly([(cx - 90, 200), (cx - 60, 200), (cx - 100, 300), (cx - 112, 300)], hexc("#ffffff", 160))
    symbol(p, cx, 385)


# ------------------------------------------------------------------ passes
def i_lucky(p):
    star(p, 256, 270, 190)
    spark(p, 112, 120, 40)
    spark(p, 410, 130, 30)


def i_superlucky(p):
    for a in range(8):
        r = math.radians(a * 45)
        p.poly([(256 + math.cos(r - .1) * 90, 262 + math.sin(r - .1) * 90), (256 + math.cos(r) * 205, 262 + math.sin(r) * 205),
                (256 + math.cos(r + .1) * 90, 262 + math.sin(r + .1) * 90)], hexc("#fff3a8", 200))
    star(p, 256, 262, 150)
    spark(p, 112, 112, 36)
    spark(p, 410, 114, 36)
    spark(p, 400, 410, 30)
    spark(p, 112, 400, 30)


def i_double(p):
    coin(p, 256, 230, 150)
    p.text(256, 236, "x2", 150, hexc("#8a4b0a"))
    spark(p, 112, 96, 32)
    spark(p, 412, 112, 26)


def i_vip(p):
    crown(p, 256, 240)
    spark(p, 106, 118, 28)
    spark(p, 410, 128, 32)


def i_boostslots(p):
    for i, x in enumerate((92, 214, 336)):
        full = i < 2
        p.rrect(x, 180, x + 90, 320, 22, hexc("#ffffff", 235 if full else 90), hexc("#11487a"), 9)
        if full:
            bolt(p, x + 45, 250, 0.28)
    p.ell(256, 410, 52, 52, GOLD, GOLD_D, 8)
    p.rrect(228, 400, 284, 420, 6, hexc("#8a4b0a"))
    p.rrect(246, 382, 266, 438, 6, hexc("#8a4b0a"))


def i_storage(p):
    p.poly([(96, 200), (256, 130), (416, 200), (256, 270)], hexc("#ffe08a"), hexc("#8a4b0a"), 9)
    p.poly([(96, 200), (256, 270), (256, 430), (96, 360)], GOLD, hexc("#8a4b0a"), 9)
    p.poly([(416, 200), (256, 270), (256, 430), (416, 360)], GOLD_D, hexc("#8a4b0a"), 9)
    p.poly([(230, 252), (282, 252), (282, 420), (230, 420)], hexc("#ff6f6f"))
    p.poly([(256, 40), (322, 110), (282, 110), (282, 140), (230, 140), (230, 110), (190, 110)], WHITE, hexc("#11487a"), 8)


def i_fast(p):
    for y, x0 in ((170, 54), (250, 30), (330, 54)):
        p.rrect(x0, y - 9, x0 + 120, y + 9, 9, hexc("#ffffff", 200))
    rocket(p, 290, 250, 35)


def i_cargo(p):
    p.line([(256, 78), (176, 190)], hexc("#3a4a78"), 10)
    p.line([(256, 78), (336, 190)], hexc("#3a4a78"), 10)
    p.ell(256, 78, 28, 28, hexc("#f4f8ff"), hexc("#3a4a78"), 7)
    p.poly([(120, 190), (392, 190), (392, 420), (120, 420)], GOLD, hexc("#8a4b0a"), 10)
    p.poly([(120, 190), (392, 190), (392, 240), (120, 240)], GOLD_L)
    p.poly([(232, 190), (280, 190), (280, 420), (232, 420)], hexc("#ff6f6f"), hexc("#7a2230"), 6)
    for sx, sy in ((1, 1), (-1, 1)):
        pass
    p.poly([(396, 330), (470, 330), (470, 260), (448, 282), (410, 244), (388, 266), (426, 304)], WHITE, hexc("#11487a"), 6)


def paw(p, cx, cy, s, fill, line):
    p.ell(cx, cy + 40 * s, 82 * s, 66 * s, fill, line, 8)
    for dx, dy, r in ((-96, -36, 36), (-34, -84, 38), (34, -84, 38), (96, -36, 36)):
        p.ell(cx + dx * s, cy + dy * s, r * s, (r + 8) * s, fill, line, 8)


def i_petslot(p):
    paw(p, 256, 270, 1.3, hexc("#ffffff"), hexc("#11487a"))
    p.ell(396, 120, 70, 70, GOLD, GOLD_D, 9)
    p.text(396, 124, "+1", 84, hexc("#8a4b0a"))


def i_trail(p):
    pts = [(110, 380, 70), (190, 300, 55), (270, 230, 44), (344, 170, 34), (410, 120, 26)]
    for i, (x, y, r) in enumerate(pts):
        star(p, x, y, r, GOLD if i < 4 else GOLD_L)
    spark(p, 360, 330, 36)
    spark(p, 150, 150, 30)


# ------------------------------------------------------------------ potions and luck
TEAL, TEAL_D = hexc("#46d6c8"), hexc("#2aa89c")
VIOLET, VIOLET_D = hexc("#a98bff"), hexc("#7a5ae0")
PINK, PINK_D = hexc("#ff7ad9"), hexc("#d04ab0")


def p_luck1(p):
    potion(p, hexc("#7cf5c8"), TEAL, lambda p, x, y: star(p, x, y, 40))


def p_luck2(p):
    potion(p, hexc("#ffd23c"), GOLD_D, lambda p, x, y: (star(p, x - 36, y + 4, 32), star(p, x + 36, y + 4, 32), spark(p, x, y - 40, 20)))


def p_modifier(p):
    def s(p, x, y):
        p.poly([(x, y - 44), (x - 28, y), (x, y + 44)], hexc("#bfefff"))
        p.poly([(x, y - 44), (x + 28, y), (x, y + 44)], hexc("#86d6f5"))
    potion(p, hexc("#ff9fe6"), PINK_D, s)


def p_speed(p):
    potion(p, hexc("#ffb060"), hexc("#e8741c"), lambda p, x, y: bolt(p, x, y, 0.3))


def p_evo(p):
    def s(p, x, y):
        pts = []
        for i in range(60):
            a = i * 0.28
            r = 3 + i * 0.7
            pts.append((x + math.cos(a) * r, y + math.sin(a) * r))
        p.line(pts, WHITE, 8)
    potion(p, hexc("#c38cff"), hexc("#8a4ce0"), s)


def p_research(p):
    def s(p, x, y):
        p.ell(x, y, 38, 38, hexc("#14082e"), hexc("#ffd23c"), 8)
    potion(p, hexc("#7fb0ff"), hexc("#4a78d8"), s)


def p_server(p):
    for cx, cy, r, c in ((170, 300, 100, "#ff7ad9"), (340, 290, 110, "#6fd8ff"), (256, 220, 120, "#b48cff"), (256, 350, 90, "#8f7bff")):
        p.ell(cx, cy, r, r * 0.8, hexc(c), None)
    p.ell(256, 280, 150, 110, hexc("#ffffff", 70))
    star(p, 256, 270, 100)
    spark(p, 110, 120, 30)
    spark(p, 410, 130, 34)
    spark(p, 400, 420, 26)


def p_recharge(p):
    p.rrect(120, 130, 392, 440, 40, hexc("#f4f8ff"), hexc("#2a1a6a"), 11)
    p.rrect(206, 88, 306, 140, 14, hexc("#cfd8f0"), hexc("#2a1a6a"), 9)
    p.rrect(150, 330, 362, 410, 22, TEAL)
    p.rrect(150, 250, 362, 320, 22, hexc("#7cf5c8"))
    bolt(p, 256, 270, 1.0)


# ------------------------------------------------------------------ coins
def c_small(p):
    coin_stack(p, 256, 380, 4, r=105, ry=40, step=40)
    spark(p, 130, 150, 30)
    spark(p, 392, 120, 24)


def c_medium(p):
    p.poly([(106, 250), (406, 250), (390, 430), (122, 430)], hexc("#c98a52"), hexc("#5a3a1a"), 10)
    p.line([(140, 300), (372, 300)], hexc("#5a3a1a"), 8)
    p.line([(140, 360), (372, 360)], hexc("#5a3a1a"), 8)
    for x in (150, 210, 270, 330, 390):
        coin(p, x - 15, 235, 48, 38)
    coin_stack(p, 256, 190, 2, 55, 20, 22)
    spark(p, 100, 120, 28)
    spark(p, 420, 110, 24)


def c_large(p):
    p.ell(256, 270, 190, 175, hexc("#a9b4cc"), hexc("#3a4a68"), 12)
    p.ell(256, 270, 140, 128, hexc("#d4dcee"), hexc("#3a4a68"), 9)
    for a in range(8):
        r = math.radians(a * 45 + 22)
        p.line([(256 + math.cos(r) * 40, 270 + math.sin(r) * 40), (256 + math.cos(r) * 112, 270 + math.sin(r) * 112)], hexc("#7d8aa8"), 12)
    p.ell(256, 270, 52, 52, GOLD, GOLD_D, 9)
    coin_stack(p, 110, 440, 4, 44, 16, 22)
    coin_stack(p, 402, 440, 4, 44, 16, 22)
    spark(p, 256, 60, 34)


# ------------------------------------------------------------------ pets (front views)
def eyes(p, cx, cy, dx, r=24, sleepy=False):
    for s in (-1, 1):
        x = cx + s * dx
        p.ell(x, cy, r, r * 1.15, WHITE, INK, 5)
        p.ell(x + 3, cy + 4, r * 0.62, r * 0.78, INK)
        p.ell(x + 9, cy - 4, 5, 5, WHITE)
        if sleepy:
            p.poly([(x - r - 4, cy - r * 1.3), (x + r + 4, cy - r * 1.3), (x + r + 4, cy - 2), (x - r - 4, cy - 2)], hexc("#d8ccff"))
            p.line([(x - r, cy - 2), (x + r, cy - 2)], INK, 6)


def pet_nimbus(p):
    body, fluff, ear, storm = hexc("#e1eeff"), hexc("#f4f9ff"), hexc("#ced8fa"), hexc("#8a9ece")
    line = hexc("#4a5a98")
    for x, y, r in ((130, 400, 60), (382, 400, 60), (256, 440, 66), (84, 330, 44), (428, 330, 44)):
        p.ell(x, y, r, r * 0.85, fluff, line, 7)
    p.ell(256, 380, 118, 90, body, line, 8)
    for s in (-1, 1):
        p.ell(256 + s * 120, 150, 50, 56, ear, line, 8)
        p.ell(256 + s * 120, 156, 26, 32, hexc("#ffcade"))
    p.ell(256, 250, 156, 138, body, line, 9)
    for dx, dy, r in ((0, 110, 38), (-40, 118, 26), (40, 118, 26)):
        p.ell(256 + dx, dy, r, r * 0.8, storm, line, 6)
    p.ell(256, 300, 70, 52, hexc("#fafcff"), line, 6)
    p.ell(256, 282, 20, 14, hexc("#404a78"))
    p.line([(256, 296), (256, 318)], hexc("#50609a"), 6)
    p.line([(228, 322), (256, 332), (284, 322)], hexc("#50609a"), 6)
    eyes(p, 256, 232, 62)
    for s in (-1, 1):
        p.ell(256 + s * 112, 296, 26, 16, hexc("#ff96b0", 200))
    bolt(p, 410, 440, 0.34)


def pet_comet(p):
    body, cream, tail = hexc("#ffc85a"), hexc("#fff0cc"), hexc("#ff8a30")
    line = hexc("#a8601a")
    p.poly([(330, 400), (500, 250), (460, 190), (490, 130), (420, 150), (390, 90), (340, 300)], tail, hexc("#b8501a"), 7)
    p.poly([(350, 380), (470, 260), (440, 220), (460, 190), (400, 220), (360, 300)], hexc("#fff0a0"))
    p.ell(256, 400, 112, 84, body, line, 8)
    p.ell(256, 424, 70, 60, cream)
    for s in (-1, 1):
        p.ell(256 + s * 70, 454, 36, 24, cream, line, 6)
    for s in (-1, 1):
        p.poly([(256 + s * 120, 130), (256 + s * 150, 232), (256 + s * 50, 200)], body, line, 8)
        p.poly([(256 + s * 112, 160), (256 + s * 124, 214), (256 + s * 72, 200)], hexc("#ffa878"))
    p.ell(256, 252, 150, 130, body, line, 9)
    p.ell(256, 306, 66, 48, cream, line, 6)
    p.poly([(240, 288), (272, 288), (256, 306)], hexc("#f07480"))
    p.line([(256, 304), (256, 322)], hexc("#a8601a"), 5)
    p.line([(226, 330), (256, 338), (286, 330)], hexc("#a8601a"), 5)
    star(p, 256, 152, 30, hexc("#fffad6"), hexc("#e0991a"), 5)
    eyes(p, 256, 244, 60)
    for s in (-1, 1):
        p.ell(256 + s * 104, 300, 24, 15, hexc("#ff8c8c", 200))
        for k in (-14, 6):
            p.line([(256 + s * 66, 316 + k), (256 + s * 136, 304 + k * 2)], hexc("#c4802e"), 4)


def pet_luna(p):
    body, muzzle, earin = hexc("#c8b9ff"), hexc("#e8e0ff"), hexc("#ffbee2")
    line = hexc("#5a46a8")
    for s in (-1, 1):
        p.ell(256 + s * 62, 120, 42, 104, body, line, 8)
        p.ell(256 + s * 62, 132, 20, 80, earin)
    p.ell(256, 410, 108, 80, body, line, 8)
    for s in (-1, 1):
        p.ell(256 + s * 70, 460, 44, 24, body, line, 7)
    p.ell(256, 280, 150, 130, body, line, 9)
    p.ell(256, 326, 62, 44, muzzle, line, 6)
    p.ell(256, 312, 18, 12, hexc("#ff8cbe"))
    p.line([(232, 342), (256, 352), (280, 342)], hexc("#705ab4"), 5)
    eyes(p, 256, 270, 58, sleepy=True)
    for s in (-1, 1):
        p.ell(256 + s * 106, 324, 24, 15, hexc("#ffa0ce", 200))
    # forehead crescent moon
    p.ell(256, 204, 34, 34, hexc("#fff0a8"), hexc("#e0b030"), 5)
    p.ell(268, 198, 28, 28, body)
    for x, y in ((190, 258), (322, 258)):
        p.poly(star_pts(x, y - 40, 9, 4, 4, 0), hexc("#ffeeaa"))


def s_cometchaser(p):
    rocket(p, 220, 270, -35, flame=False)
    p.poly([(120, 420), (60, 480), (160, 470)], hexc("#ffb060"))
    comet_shape(p, 330, 250, 1.0)
    spark(p, 110, 110, 30)


def s_starlight(p):
    drone(p, 256, 290, 1.25)
    star(p, 256, 112, 52)
    spark(p, 100, 160, 32)
    spark(p, 416, 170, 32)
    spark(p, 96, 420, 24)
    spark(p, 424, 424, 24)


# ------------------------------------------------------------------ game icon (Concept A)
def game_icon():
    img = Image.new("RGBA", (N * SS, N * SS), (0, 0, 0, 255))
    strip = Image.new("RGBA", (1, N))
    stops = [(0.0, hexc("#7fc8ff")), (0.55, hexc("#c8d8ff")), (0.8, hexc("#ffdccd")), (1.0, hexc("#aaa0dc"))]
    for y in range(N):
        t = y / (N - 1)
        for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
            if t0 <= t <= t1:
                strip.putpixel((0, y), mix(c0, c1, (t - t0) / (t1 - t0)))
    img.paste(strip.resize(img.size, Image.BILINEAR), (0, 0))
    p = Pen(img)
    lay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(lay).polygon([(0, 0), (300 * SS, 0), (0, 300 * SS)], fill=(255, 255, 255, 36))
    img.alpha_composite(lay)
    p = Pen(img)
    # gold glow behind the creature
    for r, a in ((190, 50), (150, 80), (112, 120)):
        lay = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(lay).ellipse([(380 - r) * SS, (350 - r) * SS, (380 + r) * SS, (350 + r) * SS], fill=hexc("#ffd860", a))
        img.alpha_composite(lay)
    # beam
    lay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(lay).polygon([(p0 * SS, p1 * SS) for p0, p1 in ((170, 190), (260, 140), (440, 400), (330, 440))], fill=hexc("#39d5ff", 120))
    img.alpha_composite(lay)
    lay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(lay).polygon([(p0 * SS, p1 * SS) for p0, p1 in ((190, 200), (250, 170), (390, 380), (340, 400))], fill=hexc("#bff3ff", 170))
    img.alpha_composite(lay)
    p = Pen(img)
    # Cloud Puff creature, gold outline
    line = hexc("#4a5a98")
    for x, y, r in ((320, 360, 46), (440, 360, 46), (380, 300, 62), (380, 396, 62)):
        p.ell(x, y, r, r * 0.9, hexc("#f4f9ff"), line, 9)
    p.ell(380, 350, 84, 70, hexc("#fafcff"), line, 9)
    p.ell(352, 344, 14, 18, INK)
    p.ell(408, 344, 14, 18, INK)
    p.ell(356, 338, 5, 5, WHITE)
    p.ell(412, 338, 5, 5, WHITE)
    p.ell(330, 372, 16, 10, hexc("#ff96b0", 210))
    p.ell(430, 372, 16, 10, hexc("#ff96b0", 210))
    p.line([(366, 372), (380, 382), (394, 372)], hexc("#50609a"), 6)
    star(p, 440, 250, 34)
    spark(p, 310, 250, 24)
    # clouds along the bottom
    for x, y, r, c in ((60, 470, 90, "#ffffff"), (190, 500, 90, "#f4eeff"), (330, 510, 80, "#ffffff"), (470, 490, 92, "#f4eeff"), (20, 430, 56, "#ffe8e0")):
        p.ell(x, y, r, r * 0.7, hexc(c), None)
    # drone, upper left
    drone(p, 120, 150, 0.95)
    return img


# ------------------------------------------------------------------ registry and sheet
ICONS = [  # key, in-game name, family, fn
    ("LuckyDrone", "Lucky Drone", "pass", i_lucky),
    ("SuperLuckyDrone", "Super Lucky Drone", "pass", i_superlucky),
    ("DoubleCoins", "2x Coins", "pass", i_double),
    ("VIP", "VIP", "pass", i_vip),
    ("ExtraBoostSlots", "Extra Boost Slots", "pass", i_boostslots),
    ("BiggerStorage", "Bigger Storage", "pass", i_storage),
    ("FastLaunch", "Fast Launch", "pass", i_fast),
    ("BiggerCargo", "Bigger Cargo", "pass", i_cargo),
    ("PetSlot", "+1 Pet Slot", "pass", i_petslot),
    ("PetTrail", "Pet Trail", "pass", i_trail),
    ("PotionLuck1", "Luck Potion I", "potion", p_luck1),
    ("PotionLuck2", "Luck Potion II", "potion", p_luck2),
    ("PotionModifier", "Modifier Potion", "potion", p_modifier),
    ("PotionSpeed", "Speed Potion", "potion", p_speed),
    ("PotionEvolution", "Evolution Potion", "potion", p_evo),
    ("PotionResearch", "Research Potion", "potion", p_research),
    ("ServerLuck", "Server Luck", "potion", p_server),
    ("InstantRecharge", "Instant Recharge", "potion", p_recharge),
    ("CoinPackSmall", "Coin Pack", "coin", c_small),
    ("CoinPackMedium", "Coin Crate", "coin", c_medium),
    ("CoinPackLarge", "Coin Vault", "coin", c_large),
    ("Pet1", "Nimbus", "pet", pet_nimbus),
    ("Pet2", "Comet", "pet", pet_comet),
    ("Pet3", "Luna", "pet", pet_luna),
    ("SkinCometChaser", "Comet Chaser Rocket", "pet", s_cometchaser),
    ("SkinStarlight", "Starlight Drone", "pet", s_starlight),
]


def sheet(thumbs):
    cols, cell_w, cell_h, pad = 7, 176, 176, 12
    rows = math.ceil(len(thumbs) / cols)
    top = 512 + 3 * pad + 30
    W = cols * cell_w + pad
    H = top + rows * cell_h + pad
    sh = Image.new("RGBA", (W, H), hexc("#1b2036"))
    d = ImageDraw.Draw(sh)
    f = ImageFont.load_default(size=14)
    big = ImageFont.load_default(size=22)
    g = Image.open(os.path.join(OUT, "GameIcon.png"))
    sh.paste(g, (pad, pad))
    d.text((512 + 2 * pad, pad + 20), "Drone Catchers: game icon (512 px)", font=big, fill=hexc("#ffffff"))
    d.text((512 + 2 * pad, pad + 56), "Drafts, not uploaded. Every icon below is 128 px.", font=f, fill=hexc("#aab4d4"))
    d.text((512 + 2 * pad, pad + 80), "Row 1-2: passes. Row 3: potions and luck. Then coins, pets, skins.", font=f, fill=hexc("#aab4d4"))
    for i, (name, im) in enumerate(thumbs):
        x = pad + (i % cols) * cell_w + (cell_w - 128 - pad) // 2 + pad // 2
        y = top + (i // cols) * cell_h
        sh.alpha_composite(im.resize((128, 128), Image.LANCZOS), (x, y))
        tw = d.textlength(name, font=f)
        d.text((x + 64 - tw / 2, y + 134), name, font=f, fill=hexc("#ffffff"))
    sh.save(os.path.join(OUT, "_sheet.png"))


def main():
    g = game_icon()
    g.convert("RGB").resize((N, N), Image.LANCZOS).save(os.path.join(OUT, "GameIcon.png"))
    thumbs = []
    for key, name, fam, fn in ICONS:
        im = badge(fam, fn)
        save(im, key)
        thumbs.append((name, Image.open(os.path.join(OUT, key + ".png")).convert("RGBA")))
    sheet(thumbs)
    print("wrote %d icons + game icon + sheet to %s" % (len(ICONS), OUT))


if __name__ == "__main__":
    main()
