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

def i_battery(p):
    p.rrect(186, 26, 326, 110, 20, hexc("#8ea4c8"), INK, W)
    p.rrect(98, 80, 414, 486, 52, hexc("#dfe8fa"), INK, W)
    p.rrect(134, 116, 378, 450, 26, hexc("#22385c"))
    p.rrect(134, 196, 378, 450, 26, hexc("#4fd884"))
    p.rrect(134, 196, 250, 450, 26, hexc("#7cf0a4"))
    p.poly([(286, 150), (176, 310), (246, 310), (222, 420), (338, 254), (266, 254)], hexc("#fff0a0"), INK, 16)


def i_beam(p):
    p.poly([(196, 150), (316, 150), (442, 478), (70, 478)], hexc("#39d5ff"), INK, W)
    p.poly([(222, 168), (290, 168), (356, 456), (156, 456)], hexc("#b8f2ff"))
    p.poly([(256, 214), (340, 320), (290, 320), (290, 430), (222, 430), (222, 320), (172, 320)], hexc("#ffffff"), INK, 14)
    p.ell(256, 106, 168, 72, hexc("#8ea4c8"), INK, W)
    p.ell(256, 88, 92, 40, hexc("#dfe8fa"))


def i_range(p):
    p.line([(256, 256), (256, 256)], INK, 1)
    for a, b in (((146, 256), (366, 256)),):
        p.line([a, b], INK, 92)
        p.line([a, b], hexc("#39d5ff"), 44)
    p.poly([(26, 256), (176, 116), (176, 396)], hexc("#39d5ff"), INK, W)
    p.poly([(486, 256), (336, 116), (336, 396)], hexc("#39d5ff"), INK, W)
    p.line([(136, 256), (376, 256)], hexc("#39d5ff"), 44)
    p.poly([(70, 248), (156, 168), (156, 248)], hexc("#b8f2ff"))
    p.poly([(442, 248), (356, 168), (356, 248)], hexc("#b8f2ff"))


def i_cargo(p):
    p.poly([(256, 40), (464, 146), (464, 366), (256, 476), (48, 366), (48, 146)], hexc("#d98a3d"), INK, W)
    p.poly([(256, 66), (438, 156), (256, 250), (74, 156)], hexc("#ffcf85"))
    p.poly([(70, 178), (246, 270), (246, 448), (70, 354)], hexc("#f0a452"))
    p.poly([(442, 178), (266, 270), (266, 448), (442, 354)], hexc("#c4752c"))
    p.poly([(150, 104), (196, 84), (382, 180), (336, 204)], hexc("#fff0c8"))
    p.line([(256, 250), (256, 466)], INK, 16)
    p.line([(58, 156), (256, 256), (454, 156)], INK, 16)


def i_scanner(p):
    p.ell(256, 256, 214, 214, hexc("#1c8f63"), INK, W)
    p.ell(256, 256, 180, 180, hexc("#12583f"))
    p.poly([(256, 256), (256, 76), (330, 90), (394, 134), (430, 206)], hexc("#7cf0a4"))
    for r in (120, 60):
        p.ell(256, 256, r, r, None, hexc("#4fd884"), 12)
    p.line([(256, 256), (256, 80)], hexc("#e6fff0"), 18)
    p.ell(256, 256, 24, 24, hexc("#e6fff0"))
    p.ell(168, 318, 28, 28, hexc("#ffd23c"), INK, 10)
    p.ell(336, 170, 24, 24, hexc("#ffd23c"), INK, 10)


def i_hull(p):
    p.poly([(146, 40), (366, 40), (472, 146), (472, 366), (366, 472), (146, 472), (40, 366), (40, 146)],
           hexc("#8ea4c8"), INK, W)
    p.poly([(158, 74), (354, 74), (438, 158), (438, 256), (74, 256), (74, 158)], hexc("#c8d4f0"))
    for x, y in ((128, 128), (384, 128), (128, 384), (384, 384)):
        p.ell(x, y, 26, 26, hexc("#eef3ff"), INK, 12)
    p.poly([(256, 392), (148, 280), (148, 220), (196, 180), (256, 222), (316, 180), (364, 220), (364, 280)],
           hexc("#ff6f8f"), INK, 18)
    p.poly([(250, 352), (176, 274), (176, 232), (202, 214), (250, 250)], hexc("#ffb3c4"))


def i_engine(p):
    p.poly([(176, 300), (336, 300), (390, 390), (312, 376), (256, 492), (200, 376), (122, 390)], hexc("#ff7a3c"), INK, W)
    p.poly([(206, 300), (306, 300), (256, 436)], hexc("#ffd23c"))
    p.poly([(256, 18), (346, 120), (366, 250), (340, 320), (172, 320), (146, 250), (166, 120)], hexc("#eef3ff"), INK, W)
    p.poly([(256, 50), (256, 296), (186, 296), (172, 246), (190, 130)], hexc("#ffffff"))
    p.ell(256, 176, 46, 46, hexc("#39d5ff"), INK, 16)
    p.poly([(146, 226), (70, 330), (166, 320)], hexc("#e04a70"), INK, 20)
    p.poly([(366, 226), (442, 330), (346, 320)], hexc("#e04a70"), INK, 20)


def i_demand(p):
    p.poly([(270, 22), (330, 120), (410, 210), (438, 320), (396, 430), (300, 486), (206, 486), (110, 426), (74, 320),
            (106, 214), (160, 270), (190, 150)], hexc("#ff6a3c"), INK, W)
    p.poly([(262, 180), (330, 284), (356, 366), (316, 446), (256, 466), (196, 446), (156, 372), (180, 310), (222, 344)],
           hexc("#ffb63c"))
    p.poly([(258, 318), (300, 388), (286, 440), (256, 454), (226, 440), (214, 394)], hexc("#fff0a0"))


def i_gift(p):
    p.rrect(66, 206, 446, 480, 30, hexc("#8a5cf0"), INK, W)
    p.rrect(94, 234, 250, 452, 14, hexc("#b48cff"))
    p.poly([(256, 150), (120, 130), (110, 56), (186, 34)], hexc("#ffd23c"), INK, 22)
    p.poly([(256, 150), (392, 130), (402, 56), (326, 34)], hexc("#ffb63c"), INK, 22)
    p.rrect(40, 138, 472, 236, 26, hexc("#a583f2"), INK, W)
    p.rrect(214, 138, 298, 480, 4, hexc("#ffd23c"), INK, 16)
    p.ell(256, 150, 40, 40, hexc("#fff0a0"), INK, 16)


def i_sparkle(p):
    def star4(cx, cy, r, c, hi):
        k = r * 0.3
        p.poly([(cx, cy - r), (cx + k, cy - k), (cx + r, cy), (cx + k, cy + k), (cx, cy + r), (cx - k, cy + k),
                (cx - r, cy), (cx - k, cy - k)], hexc(c), INK, 24)
        p.poly([(cx, cy - r * 0.72), (cx, cy), (cx - r * 0.72, cy), (cx - k * 0.8, cy - k * 0.8)], hexc(hi))
    star4(212, 286, 196, "#ff8fe0", "#ffd6f4")
    star4(404, 110, 96, "#ffd23c", "#fff0a0")


def i_buddy(p):
    for x, y, rx, ry in ((96, 218, 54, 68), (196, 108, 56, 74), (316, 108, 56, 74), (416, 218, 54, 68)):
        p.ell(x, y, rx, ry, hexc("#ff7abf"), INK, W)
        p.ell(x - 10, y - 16, rx * 0.42, ry * 0.4, hexc("#ffc2e2"))
    p.poly([(256, 214), (360, 300), (404, 394), (346, 474), (256, 446), (166, 474), (108, 394), (152, 300)],
           hexc("#ff7abf"), INK, W)
    p.poly([(250, 246), (250, 412), (176, 436), (140, 388), (176, 314)], hexc("#ffc2e2"))


def i_trophy(p):
    p.ell(116, 168, 74, 78, hexc("#ffb63c"), INK, W)
    p.ell(396, 168, 74, 78, hexc("#ffb63c"), INK, W)
    p.ell(116, 168, 34, 38, INK)
    p.ell(396, 168, 34, 38, INK)
    p.poly([(112, 60), (400, 60), (386, 214), (322, 300), (190, 300), (126, 214)], hexc("#ffd23c"), INK, W)
    p.poly([(140, 86), (214, 86), (214, 276), (198, 276), (152, 206)], hexc("#fff0a0"))
    p.rrect(226, 296, 286, 384, 8, hexc("#ffb63c"), INK, 20)
    p.rrect(142, 376, 370, 462, 18, hexc("#a583f2"), INK, W)


def i_book(p):
    p.poly([(256, 120), (444, 74), (476, 92), (476, 406), (256, 456)], hexc("#39d5ff"), INK, W)
    p.poly([(256, 120), (68, 74), (36, 92), (36, 406), (256, 456)], hexc("#1fa8e0"), INK, W)
    p.poly([(256, 136), (420, 98), (420, 366), (256, 406)], hexc("#f4f8ff"), INK, 18)
    p.poly([(256, 136), (92, 98), (92, 366), (256, 406)], hexc("#d5e2f7"), INK, 18)
    for y in (176, 236, 296):
        p.poly([(290, y + 4), (388, y - 18), (388, y + 2), (290, y + 24)], hexc("#8ea4c8"))
        p.poly([(222, y + 4), (124, y - 18), (124, y + 2), (222, y + 24)], hexc("#8ea4c8"))


def i_rift(p):
    p.poly([(286, 26), (350, 150), (330, 236), (404, 322), (300, 486), (216, 388), (232, 292), (130, 206), (224, 128)],
           hexc("#a04bff"), INK, 34)
    p.poly([(284, 104), (312, 164), (284, 246), (340, 324), (294, 414), (256, 372), (276, 280), (196, 206), (256, 154)],
           hexc("#ff8fe0"))
    p.poly([(280, 168), (268, 246), (300, 324), (290, 358), (286, 290), (240, 212)], hexc("#ffffff"))
    for x, y, r in ((92, 110, 22), (424, 132, 26), (108, 390, 28), (438, 428, 20)):
        p.poly([(x, y - r), (x + r, y), (x, y + r), (x - r, y)], hexc("#c79bff"), INK, 14)


def i_target(p):
    for r, c in ((206, "#f4f8ff"), (150, "#ff5c6e"), (94, "#f4f8ff"), (42, "#ff5c6e")):
        p.ell(244, 268, r, r, hexc(c), INK if r == 206 else None, W if r == 206 else 0)
    p.poly([(236, 258), (392, 102), (410, 120), (254, 276)], hexc("#ffd23c"), INK, 16)
    p.poly([(372, 128), (382, 56), (438, 18), (446, 66), (494, 74), (456, 130), (384, 140)], hexc("#39d5ff"), INK, 20)


def i_arrow(p):
    p.poly([(60, 196), (270, 196), (270, 92), (462, 256), (270, 420), (270, 316), (60, 316)], hexc("#8ea4c8"), INK, W)


ICONS = [
    ("Coin", i_coin), ("Essence", i_essence), ("Title", i_title), ("Money", i_money), ("Protection", i_protection),
    ("Speed", i_speed), ("Time", i_time), ("Luck", i_luck), ("Lock", i_lock), ("Check", i_check),
    ("Battery", i_battery), ("Beam", i_beam), ("Range", i_range), ("Cargo", i_cargo), ("Scanner", i_scanner),
    ("Hull", i_hull), ("Engine", i_engine), ("Demand", i_demand), ("Gift", i_gift), ("Sparkle", i_sparkle),
    ("Buddy", i_buddy), ("Trophy", i_trophy), ("Book", i_book), ("Rift", i_rift), ("Target", i_target),
    ("Arrow", i_arrow),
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
