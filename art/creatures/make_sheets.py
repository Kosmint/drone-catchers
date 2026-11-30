"""Preview sheets for the Blender creature trial (run after build_creatures.py).

  python art/creatures/make_sheets.py [path/to/gate-shots]

out/sheet_<Id>.png   rows: variant A / B; columns per stage: card | game size (1:1) | silhouette | grey
out/compare.png      old part model | Roblox Cube | new A | new B, at the same flight-camera scale
The old and Cube images come from the gate-shots branch (gate/stage-6/236-roster-stage1.jpg,
gate/night/248-cube-vs-old.jpg); pass the folder that holds `gate/` as the first argument.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont, ImageOps

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
R = os.path.join(OUT, "render")
SHOTS = sys.argv[1] if len(sys.argv) > 1 else None

try:
    FONT = ImageFont.truetype("arial.ttf", 22)
    SMALL = ImageFont.truetype("arial.ttf", 16)
except OSError:
    FONT = SMALL = ImageFont.load_default()

CELL = 260


def card(cid, v, s):
    return Image.open(os.path.join(R, f"{cid}_{v}_s{s}_card.jpg")).convert("RGB").crop((90, 90, 810, 810)).resize((CELL, CELL))


def flight(cid, v, s, box=CELL):
    im = Image.open(os.path.join(R, f"{cid}_{v}_s{s}_flight.jpg")).convert("RGB")
    cx, cy = im.width // 2, im.height // 2
    return im.crop((cx - box // 2, cy - box // 2, cx + box // 2, cy + box // 2))  # 1:1, the real game size


def sil(cid, v, s):
    return Image.open(os.path.join(R, f"{cid}_{v}_s{s}_sil.jpg")).convert("RGB").crop((90, 90, 810, 810)).resize((CELL, CELL))


def fit(im, T, bg):
    """Crop to the creature (pixels that differ from the corner colour) and fit it into a TxT tile."""
    rgb = im.convert("RGB")
    corner = rgb.getpixel((2, 2))
    diff = Image.new("L", rgb.size)
    px, dp = rgb.load(), diff.load()
    for y in range(0, rgb.height):
        for x in range(0, rgb.width):
            p = px[x, y]
            dp[x, y] = 255 if sum(abs(p[i] - corner[i]) for i in range(3)) > 40 else 0
    box = diff.getbbox() or (0, 0, rgb.width, rgb.height)
    pad = 6
    box = (max(0, box[0] - pad), max(0, box[1] - pad), min(rgb.width, box[2] + pad), min(rgb.height, box[3] + pad))
    crop = rgb.crop(box)
    crop.thumbnail((T - 16, T - 16), Image.LANCZOS) if max(crop.size) > T - 16 else None
    if max(crop.size) < T - 16:
        k = (T - 16) / max(crop.size)
        crop = crop.resize((int(crop.width * k), int(crop.height * k)), Image.LANCZOS)
    return ImageOps.pad(crop, (T, T), color=bg)


def label(draw, xy, text, font=FONT, fill=(30, 30, 50)):
    draw.text(xy, text, font=font, fill=fill)


def sheet(cid):
    cols = ["card", "game size 1:1", "silhouette", "grey"]
    W = 3 * len(cols) * CELL + 40
    H = 2 * CELL + 110
    out = Image.new("RGB", (W, H), (245, 246, 250))
    d = ImageDraw.Draw(out)
    label(d, (12, 8), f"{cid}  -  variant A (faceted) / B (smooth), stages 1 / 2 / 3", FONT)
    for si, s in enumerate((1, 2, 3)):
        for ci, c in enumerate(cols):
            x = 20 + (si * len(cols) + ci) * CELL
            label(d, (x + 6, 44), f"stage {s}: {c}", SMALL)
    for vi, v in enumerate(("A", "B")):
        y = 70 + vi * (CELL + 20)
        label(d, (2, y + CELL // 2), v, FONT)
        for si, s in enumerate((1, 2, 3)):
            c0 = card(cid, v, s)
            tiles = [c0, flight(cid, v, s), sil(cid, v, s), ImageOps.grayscale(c0).convert("RGB")]
            for ci, t in enumerate(tiles):
                out.paste(t, (20 + (si * len(cols) + ci) * CELL, y))
    out.save(os.path.join(OUT, f"sheet_{cid}.png"))


def compare():
    """Old | Cube | new A | new B, each creature fitted to the same tile (crops from in-game shots)."""
    if not SHOTS:
        print("compare: no gate-shots folder given, skipped")
        return
    cube = Image.open(os.path.join(SHOTS, "gate", "night", "248-cube-vs-old.jpg")).convert("RGB")
    crops = {
        # boxes in the in-game comparison screenshot of #248 (1193x670)
        "BreezeFin": {"old": (300, 190, 500, 295), "cube": (560, 190, 700, 300)},
        "DuskManta": {"old": (335, 370, 505, 455), "cube": (740, 355, 870, 470)},
    }
    T = 250
    bg = (205, 212, 230)
    out = Image.new("RGB", (4 * T + 80, 2 * T + 130), (245, 246, 250))
    d = ImageDraw.Draw(out)
    label(d, (12, 8), "Stage 1, each fitted to the tile:  old parts  |  Roblox Cube  |  new A  |  new B", FONT)
    for ci, name in enumerate(("old (parts)", "Cube (#248)", "new A faceted", "new B smooth")):
        label(d, (70 + ci * T + 8, 44), name, SMALL)
    for ri, cid in enumerate(("BreezeFin", "DuskManta")):
        y = 72 + ri * (T + 24)
        label(d, (4, y + T // 2 - 10), "Breeze" if ri == 0 else "Manta", SMALL)
        tiles = [fit(cube.crop(crops[cid][k]), T, bg) for k in ("old", "cube")]
        for v in ("A", "B"):
            tiles.append(fit(Image.open(os.path.join(R, f"{cid}_{v}_s1_card.jpg")), T, bg))
        for ci, t in enumerate(tiles):
            out.paste(t, (70 + ci * T, y))
    out.save(os.path.join(OUT, "compare.png"))


for cid in ("BreezeFin", "DuskManta"):
    sheet(cid)
compare()
print("sheets written to", OUT)
