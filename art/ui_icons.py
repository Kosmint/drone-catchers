"""Small UI icons for the panels (layout rule, plan/03_ART_AND_AUDIO.md section 4a): currencies, the
five boost families and a few states. They replace the C / E / P / T letters and the emoji.

Same chunky low-poly look as art/store_icons.py (its Pen and palette are reused), but without a
badge and with one thick ink outline, because they are drawn at 18-40 px in game.

Output (art/out/ui-icons/): <Name>.png 256x256, transparent; _sheet.png (each at 20, 28, 40 and 96 px
on the panel colour). Asset ids live in Shared/Config/UiIcons.luau.

Usage: python art/ui_icons.py
"""
import math
import os

from PIL import Image, ImageDraw, ImageFont

import store_icons as S
from store_icons import Pen, hexc, star_pts

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out", "ui-icons")
os.makedirs(OUT, exist_ok=True)
SIZE = 256
INK = hexc("#0a1226")
W = 26  # outline in 512-space


def i_coin(p):
    p.ell(256, 256, 212, 212, hexc("#e0991a"), INK, W)
    p.ell(256, 246, 186, 180, hexc("#ffd23c"))
    p.ell(256, 250, 128, 124, hexc("#fff0a0"), hexc("#e0991a"), 14)
    p.poly(star_pts(256, 254, 84, 38), hexc("#e0991a"))


def i_essence(p):
    top, bot, left, right = (256, 34), (256, 478), (84, 210), (428, 210)
    p.poly([top, right, bot, left], hexc("#8a5cf0"), INK, W)
    p.poly([top, left, (256, 250)], hexc("#d9c2ff"))
    p.poly([top, right, (256, 250)], hexc("#b48cff"))
    p.poly([left, bot, (256, 250)], hexc("#9a6cf5"))
    p.poly([right, bot, (256, 250)], hexc("#6d3fd6"))
    p.line([top, right, bot, left, top, right], INK, W)


def i_title(p):
    p.poly([(150, 270), (110, 480), (200, 430), (250, 490), (262, 300)], hexc("#ff6f8f"), INK, W)
    p.poly([(362, 270), (402, 480), (312, 430), (262, 490), (250, 300)], hexc("#e04a70"), INK, W)
    p.ell(256, 196, 170, 170, hexc("#39d5ff"), INK, W)
    p.ell(256, 196, 118, 118, hexc("#d6f6ff"))
    p.poly(star_pts(256, 200, 92, 42), hexc("#ffb84d"), hexc("#b06a10"), 10)


def i_money(p):
    for i, y in enumerate((400, 310, 220)):
        x = 206 + (14 if i == 1 else 0)
        p.rrect(x - 150, y - 50, x + 150, y + 60, 50, hexc("#e0991a"), INK, W)
        p.ell(x, y - 34, 150, 52, hexc("#ffd23c"), INK, W)
        p.ell(x, y - 34, 84, 24, hexc("#fff0a0"))
    p.poly([(392, 40), (486, 156), (428, 156), (428, 268), (356, 268), (356, 156), (298, 156)], hexc("#7cf58f"), INK, W)


def i_protection(p):
    out = [(256, 30), (442, 96), (430, 290), (256, 482), (82, 290), (70, 96)]
    p.poly(out, hexc("#3aa6f0"), INK, W)
    p.poly([(256, 70), (256, 436), (116, 276), (106, 122)], hexc("#8fd8ff"))
    p.poly([(230, 160), (282, 160), (282, 214), (336, 214), (336, 266), (282, 266), (282, 320), (230, 320), (230, 266),
            (176, 266), (176, 214), (230, 214)], hexc("#ffffff"))


def i_speed(p):
    for dx, c in ((0, "#5fce7c"), (170, "#a4f5b4")):
        p.poly([(60 + dx, 70), (150 + dx, 70), (282 + dx, 256), (150 + dx, 442), (60 + dx, 442), (186 + dx, 256)],
               hexc(c), INK, W)


def i_time(p):
    p.rrect(212, 20, 300, 84, 16, hexc("#8d6ad8"), INK, 20)
    p.ell(256, 282, 196, 196, hexc("#a583f2"), INK, W)
    p.ell(256, 282, 142, 142, hexc("#f3ecff"))
    p.line([(256, 282), (256, 182)], INK, 30)
    p.line([(256, 282), (330, 322)], INK, 30)
    p.ell(256, 282, 24, 24, hexc("#ff7abf"), INK, 10)


def i_luck(p):
    p.line([(256, 290), (300, 400), (360, 470)], INK, 58)
    p.line([(256, 290), (300, 400), (356, 464)], hexc("#2f9c5a"), 26)
    for k in range(4):
        a = math.radians(45 + 90 * k)
        cx, cy = 256 + math.cos(a) * 112, 226 + math.sin(a) * 112
        p.ell(cx, cy, 104, 104, hexc("#4fd884"), INK, W)
    for k in range(4):
        a = math.radians(45 + 90 * k)
        cx, cy = 256 + math.cos(a) * 100, 226 + math.sin(a) * 100
        p.ell(cx, cy, 82, 82, hexc("#4fd884"))
        p.ell(cx - 16, cy - 20, 34, 30, hexc("#b6f7cb"))
    p.ell(256, 226, 34, 34, hexc("#2f9c5a"))


def i_lock(p):
    p.ell(256, 190, 128, 142, None, INK, 92)
    p.ell(256, 190, 106, 120, None, hexc("#c8d4f0"), 44)
    p.rrect(84, 216, 428, 478, 48, hexc("#8ea4c8"), INK, W)
    p.rrect(112, 244, 400, 330, 26, hexc("#b6c6e4"))
    p.ell(256, 326, 38, 38, INK)
    p.rrect(238, 330, 274, 416, 14, INK)


def i_check(p):
    pts = [(70, 270), (206, 404), (446, 120)]
    p.line(pts, INK, 132)
    for x, y in pts:
        p.ell(x, y, 66, 66, INK)
    p.line(pts, hexc("#66d49c"), 78)
    for x, y in pts:
        p.ell(x, y, 39, 39, hexc("#66d49c"))


ICONS = [
    ("Coin", i_coin), ("Essence", i_essence), ("Title", i_title), ("Money", i_money), ("Protection", i_protection),
    ("Speed", i_speed), ("Time", i_time), ("Luck", i_luck), ("Lock", i_lock), ("Check", i_check),
]


def main():
    done = []
    for name, fn in ICONS:
        img = Image.new("RGBA", (S.N * S.SS, S.N * S.SS), (0, 0, 0, 0))
        fn(Pen(img))
        im = img.resize((SIZE, SIZE), Image.LANCZOS)
        im.save(os.path.join(OUT, name + ".png"))
        done.append((name, im))
    sizes = (20, 28, 40, 96)
    sh = Image.new("RGBA", (110 * len(done) + 10, 260), hexc("#101a2e"))
    d = ImageDraw.Draw(sh)
    f = ImageFont.load_default(size=14)
    for i, (name, im) in enumerate(done):
        y = 10
        for s in sizes:
            sh.alpha_composite(im.resize((s, s), Image.LANCZOS), (10 + i * 110 + (96 - s) // 2, y))
            y += s + 10
        d.text((10 + i * 110 + 48, y + 6), name, font=f, fill=hexc("#ffffff"), anchor="mt")
    sh.save(os.path.join(OUT, "_sheet.png"))
    print("wrote %d icons to %s" % (len(done), OUT))


if __name__ == "__main__":
    main()
