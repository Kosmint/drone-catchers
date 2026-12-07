"""Compose the creature review sheets from the Blender renders (system Python + Pillow).

    python art/creatures-fable/make_sheets.py [Ids...]          -> out/sheet_<Id>.png for each
    python art/creatures-fable/make_sheets.py --batch N Ids...  -> also out/batch_N_compare.png (old vs new)
    python art/creatures-fable/make_sheets.py --breeze-compare  -> out/compare.png (old / Cube / Opus round 1 / Fable)
    python art/creatures-fable/make_sheets.py --roster          -> out/roster_stage1.png, out/roster_stage3.png
    python art/creatures-fable/make_sheets.py --pets-compare    -> out/pets_vs_roster.png (needs the six renders)
    python art/creatures-fable/make_sheets.py --zone-check [ref] -> out/zone_check.png (weakest three on their zone sky)
    python art/creatures-fable/make_sheets.py DuskManta --zone-tile -> out/zone_DuskManta.png (and its sheet)

The old looks are read with `git show` from origin/gate/stage-2-shots; nothing is copied here.
"""

import io
import json
import os
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
RENDER = os.path.join(OUT, "render")
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))

SKY_TOP = (150, 198, 240)  # Low Sky pastel blue
SKY_BOTTOM = (206, 226, 244)
CLOUD = (244, 246, 250)  # cloud white: the hardest background for a light creature
INK = (24, 32, 48)
PAPER = (250, 250, 252)
STAGE_SCALE = {1: 1.0, 2: 1.15, 3: 1.3}

ORDER = [
    "CloudPuff", "BreezeFin", "ChimeLark", "SkySkipper", "DewWing", "HaloGlider", "NimbusWink", "DuskMoth", "EmberRay",
    "PuffMole", "AmberKite", "CinderSnout", "DuskManta", "PebbleSurfer", "StarKrill", "AuroraWisp", "FrostDrifter", "Skyhorn",
    # Chapter 2 (#340)
    "OrbitMite", "SolarLeaf", "SatCrab", "CraterMoth", "LunarJelly", "DustSerpent", "GravityPearl", "RockNibbler", "CometFox", "BeltWarden", "VoidOrca",
    # Secret (#593/#602)
    "HushLantern", "RedHollowMoth",
    # Robux special pets (#668)
    "PetNimbus", "PetComet", "PetLuna",
]
OLD_S1 = "origin/gate/stage-2-shots:gate/stage-6/236-roster-stage1.jpg"
OLD_S3 = "origin/gate/stage-2-shots:gate/stage-6/236-roster-stage3.jpg"
# where each creature sits in the old roster screenshots (1193 x 670): centre x, centre y
OLD_POS = {
    "CloudPuff": (282, 237), "BreezeFin": (402, 237), "ChimeLark": (532, 228), "SkySkipper": (648, 238),
    "DewWing": (768, 235), "HaloGlider": (898, 235), "NimbusWink": (288, 330), "DuskMoth": (414, 322),
    "EmberRay": (524, 330), "PuffMole": (655, 332), "AmberKite": (760, 330), "CinderSnout": (892, 330),
    "DuskManta": (292, 425), "PebbleSurfer": (414, 422), "StarKrill": (532, 420), "AuroraWisp": (648, 425),
    "FrostDrifter": (770, 428), "Skyhorn": (895, 425),
}
OLD_POS_S3 = dict(OLD_POS, EmberRay=(520, 330), PuffMole=(652, 332))
OLD_BOX = (124, 96)  # crop size around the centre
OLD_BOX_S1 = {"EmberRay": (150, 44)}  # the Stage 1 screenshot has thumbnails above and below this one


def font(size, bold=False):
    for name in (("segoeuib.ttf", "arialbd.ttf") if bold else ("segoeui.ttf", "arial.ttf")):
        try:
            return ImageFont.truetype(os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts", name), size)
        except OSError:
            pass
    return ImageFont.load_default()


def label(draw, xy, text, size=20, bold=False, fill=INK):
    draw.text(xy, text, font=font(size, bold), fill=fill)


def sky(size):
    w, h = size
    col = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / max(h - 1, 1)
        col.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(SKY_TOP, SKY_BOTTOM)))
    return col.resize((w, h))


def over(bg, rgba, pos=(0, 0)):
    out = bg.convert("RGBA")
    out.alpha_composite(rgba, pos)
    return out.convert("RGB")


def silhouette(rgba):
    alpha = rgba.getchannel("A").point(lambda a: 255 if a > 96 else 0)
    out = Image.new("RGB", rgba.size, (255, 255, 255))
    out.paste((0, 0, 0), mask=alpha)
    return out


def bbox_crop(rgba, pad):
    box = rgba.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    return rgba.crop((max(box[0] - pad, 0), max(box[1] - pad, 0), min(box[2] + pad, rgba.width), min(box[3] + pad, rgba.height)))


def fit(im, size, bg=PAPER):
    w, h = size
    k = min(w / im.width, h / im.height)
    r = im.resize((max(round(im.width * k), 1), max(round(im.height * k), 1)), Image.LANCZOS)
    out = Image.new("RGB", size, bg)
    out.paste(r, ((w - r.width) // 2, (h - r.height) // 2))
    return out


def git_image(ref_path):
    data = subprocess.run(["git", "-C", REPO, "show", ref_path], check=True, capture_output=True).stdout
    return Image.open(io.BytesIO(data)).convert("RGB")


def parts_doc(cid):
    with open(os.path.join(OUT, cid + ".parts.json"), encoding="utf-8") as fh:
        return json.load(fh)


def render(cid, name):
    return Image.open(os.path.join(RENDER, cid, name)).convert("RGBA")


def sheet(cid):
    doc = parts_doc(cid)
    eye = next((q["size"][0] for q in doc["parts"] if q["name"].startswith("EyeWhite")), None)
    with open(os.path.join(RENDER, cid, "frame.json"), encoding="utf-8") as fh:
        frame = json.load(fh)
    cw, ch = 650, 450  # one cell
    gw = 470  # game-size column
    head, rowlab = 96, 40
    pw, ph = 813, 563  # pose tiles
    W = 24 + cw + gw + cw + cw + 5 * 12
    H = head + 3 * (ch + rowlab) + rowlab + ph + 60
    img = Image.new("RGB", (W, H), PAPER)
    d = ImageDraw.Draw(img)
    tri = doc["triangles"]
    label(d, (24, 14), "%s  (%s)" % (cid, doc["rarity"]), 34, True)
    label(
        d,
        (24, 60),
        "Game angle: yaw 12, model pitch 10, camera 98.3 studs away at FOV 35 (62 studs tall). Stage scale 1 / 1.15 / 1.3. "
        "Card frame %.1f x %.1f studs. Stage 1 is %.1f x %.1f studs. Triangles: %d / +%d / +%d." % (frame["card_studs"][0], frame["card_studs"][1], doc["size_studs"]["stage1"][0], doc["size_studs"]["stage1"][1], tri["stage1"], tri["stage2_extra"], tri["stage3_extra"]),
        18,
    )
    xs = [24, 24 + cw + 12, 24 + cw + 12 + gw + 12, 24 + cw + 12 + gw + 12 + cw + 12]
    for stage in (1, 2, 3):
        y = head + (stage - 1) * (ch + rowlab)
        card = render(cid, "s%d_card.png" % stage)
        game = render(cid, "s%d_game.png" % stage)
        small = card.resize((cw, ch), Image.LANCZOS)
        heads = ["Stage %d: card close-up" % stage, "game size 1:1 at flight distance (1080p)", "black silhouette (card and 1:1)", "greyscale"]
        for x, t in zip(xs, heads):
            label(d, (x, y + 6), t, 19, True)
        y += rowlab - 6
        img.paste(over(sky((cw, ch)), small), (xs[0], y))
        # game size: the 1:1 render pasted unscaled, on sky and on cloud white (with a half-size copy
        # for a phone), and a pixel zoom when there is room left
        cell = sky((gw, ch))
        g = bbox_crop(game, 6)
        band = min(max(g.height + 26, 120), ch // 2)
        if g.width > gw - 12 or g.height > band - 4:  # a very big creature: shrink only the picture, say so
            k = min((gw - 12) / g.width, (band - 4) / g.height)
            shown = g.resize((max(round(g.width * k), 1), max(round(g.height * k), 1)), Image.LANCZOS)
        else:
            k, shown = 1.0, g
        cell = over(cell, shown, ((gw - shown.width) // 2, 20 + (band - 20 - shown.height) // 2))
        cell.paste(Image.new("RGB", (gw, band), CLOUD), (0, band))
        half = g.resize((max(g.width // 2, 1), max(g.height // 2, 1)), Image.LANCZOS)
        room = gw - 24 - half.width
        left = shown if shown.width <= room else shown.resize((room, max(round(shown.height * room / shown.width), 1)), Image.LANCZOS)
        cell = over(cell, left, (8, band + 20 + (band - 20 - left.height) // 2))
        cell = over(cell, half, (gw - half.width - 8, band + 20 + (band - 20 - half.height) // 2))
        dc = ImageDraw.Draw(cell)
        label(dc, (8, 3), "1:1, %d x %d px%s" % (g.width - 12, g.height - 12, "" if k == 1.0 else " (shown at %d %%)" % round(k * 100)), 14)
        label(dc, (8, band + 3), "on cloud white, and 0.5x (phone)", 14)
        rest = ch - 2 * band
        if rest >= 96:
            kz = min(2.0, (gw - 12) / g.width, (rest - 24) / g.height)
            zoom = g.resize((max(round(g.width * kz), 1), max(round(g.height * kz), 1)), Image.NEAREST)
            cell = over(cell, zoom, ((gw - zoom.width) // 2, 2 * band + 22 + (rest - 22 - zoom.height) // 2))
            note = "pixel zoom x%.1f" % kz
            if eye:
                note += ": the eye is %d px wide at 1:1" % round(eye * STAGE_SCALE[stage] * 1080 / 62)
            label(dc, (8, 2 * band + 3), note, 14)
        elif eye:
            label(dc, (8, ch - 20), "the eye is %d px wide at 1:1" % round(eye * STAGE_SCALE[stage] * 1080 / 62), 14)
        img.paste(cell, (xs[1], y))
        sil = silhouette(small)
        gs = silhouette(g)
        if gs.width > cw * 0.28:  # keep the 1:1 inset clear of the big silhouette
            gs = gs.resize((round(cw * 0.28), max(round(gs.height * cw * 0.28 / gs.width), 1)), Image.LANCZOS)
        sil.paste(gs, (cw - gs.width - 10, ch - gs.height - 10))
        img.paste(sil, (xs[2], y))
        img.paste(over(sky((cw, ch)), small).convert("L").convert("RGB"), (xs[3], y))
    y = head + 3 * (ch + rowlab)
    poses = [("pose_plus.png", "Stage 3, idle limit +20 degrees (every animated part)"), ("pose_minus.png", "idle limit -20 degrees"), ("pose_left.png", "facing left")]
    for i, (name, text) in enumerate(poses):
        x = 24 + i * (pw + 12)
        label(d, (x, y + 6), text, 19, True)
        img.paste(over(sky((pw, ph)), render(cid, name).resize((pw, ph), Image.LANCZOS)), (x, y + rowlab - 6))
    label(d, (24, H - 34), "Renders: EEVEE, Standard view transform, SmoothPlastic = matte, Neon = flat unlit colour (it glows in the engine). No outline Highlight applied (added in Studio).", 16)
    path = os.path.join(OUT, "sheet_%s.png" % cid)
    img.save(path)
    print("wrote", path, img.size)


def new_tile(cid, stage, size):
    card = render(cid, "s%d_card.png" % stage)
    full = over(sky(card.size), card)
    box = card.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    w, h = size
    # a crop with the tile's aspect around the creature, with some air
    bw, bh = box[2] - box[0], box[3] - box[1]
    k = max(bw * 1.25 / w, bh * 1.3 / h)
    cw_, ch_ = w * k, h * k
    cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
    l = min(max(cx - cw_ / 2, 0), max(card.width - cw_, 0))
    t = min(max(cy - ch_ / 2, 0), max(card.height - ch_, 0))
    return fit(full.crop((round(l), round(t), round(min(l + cw_, card.width)), round(min(t + ch_, card.height)))), size, SKY_BOTTOM)


def old_tile(image, pos, size, box=None):
    bw, bh = box or OLD_BOX
    crop = image.crop((pos[0] - bw // 2, pos[1] - bh // 2, pos[0] + bw // 2, pos[1] + bh // 2))
    return fit(crop, size)


def batch_compare(n, ids):
    old1, old3 = git_image(OLD_S1), git_image(OLD_S3)
    tw, th = 560, 430
    img = Image.new("RGB", (150 + 4 * (tw + 12), 60 + len(ids) * (th + 12) + 40), PAPER)
    d = ImageDraw.Draw(img)
    for j, t in enumerate(("old, Stage 1 (in game)", "new, Stage 1", "old, Stage 3 (in game)", "new, Stage 3")):
        label(d, (150 + j * (tw + 12), 16), t, 24, True)
    for i, cid in enumerate(ids):
        y = 60 + i * (th + 12)
        label(d, (12, y + th // 2 - 14), cid, 20, True)
        tiles = [old_tile(old1, OLD_POS[cid], (tw, th), OLD_BOX_S1.get(cid)), new_tile(cid, 1, (tw, th)), old_tile(old3, OLD_POS_S3[cid], (tw, th)), new_tile(cid, 3, (tw, th))]
        for j, t in enumerate(tiles):
            img.paste(t, (150 + j * (tw + 12), y))
    label(d, (12, img.height - 32), "old = small in-game screenshots, upscaled. new = Blender renders at the game angle, not yet imported into Studio. Each tile is fitted to its creature, so sizes are not comparable.", 16)
    path = os.path.join(OUT, "batch_%d_compare.png" % n)
    img.save(path)
    print("wrote", path, img.size)


def breeze_compare():
    """BreezeFin: old part-built model, Roblox Cube attempt, Opus round 1 (variant B), the Fable build."""
    with open(os.path.join(HERE, "compare_boxes.json"), encoding="utf-8") as fh:
        boxes = json.load(fh)
    src = {"old": git_image(OLD_S1), "cube": git_image(boxes["cube_ref"]), "opus": git_image(boxes["opus_ref"])}
    tw, th = 640, 460
    tiles = []
    for key, title in (("old", "old (parts, in game)"), ("cube", "Roblox Cube (rejected)"), ("opus", "Opus round 1, variant B")):
        im = src[key]
        l, t, r, b = boxes[key]
        tiles.append((title, fit(im.crop((round(l * im.width), round(t * im.height), round(r * im.width), round(b * im.height))), (tw, th))))
    tiles.append(("Fable (this build), Stage 1", new_tile("BreezeFin", 1, (tw, th))))
    img = Image.new("RGB", (4 * tw + 5 * 12, th + 104), PAPER)
    d = ImageDraw.Draw(img)
    for i, (title, t) in enumerate(tiles):
        x = 12 + i * (tw + 12)
        img.paste(t, (x, 56))
        label(d, (x, 14), title, 24, True)
    label(d, (12, th + 68), "old and Cube are in-game screenshots (small, upscaled). Opus and Fable are Blender renders; neither has been imported into Studio yet.", 18)
    path = os.path.join(OUT, "compare.png")
    img.save(path)
    print("wrote", path, img.size)


def roster():
    """All 18 side by side, Stage 1 and Stage 3 (the lead's old DuskManta render only if ours is missing)."""
    manta = None
    try:
        manta = git_image("origin/gate/stage-2-shots:gate/creatures-blender/sheet_DuskManta.png")
    except Exception as exc:  # the lead's sheet is optional here
        print("no DuskManta sheet:", exc)
    tw, th = 420, 320
    for stage in (1, 3):
        img = Image.new("RGB", (12 + 6 * (tw + 12), 60 + 3 * (th + 44) + 30), PAPER)
        d = ImageDraw.Draw(img)
        label(d, (12, 12), "Chapter 1 roster, Stage %d" % stage, 30, True)
        for i, cid in enumerate(ORDER[:18]):
            x = 12 + (i % 6) * (tw + 12)
            y = 60 + (i // 6) * (th + 44)
            if os.path.exists(os.path.join(RENDER, cid, "s%d_card.png" % stage)):
                tile = new_tile(cid, stage, (tw, th))
            elif cid == "DuskManta" and manta is not None:
                with open(os.path.join(HERE, "compare_boxes.json"), encoding="utf-8") as fh:
                    l, t, r, b = json.load(fh)["manta_stage%d" % stage]
                tile = fit(manta.crop((round(l * manta.width), round(t * manta.height), round(r * manta.width), round(b * manta.height))), (tw, th))
            else:
                tile = Image.new("RGB", (tw, th), (230, 230, 234))
            img.paste(tile, (x, y))
            label(d, (x, y + th + 6), cid, 20, True)
        path = os.path.join(OUT, "roster_stage%d.png" % stage)
        img.save(path)
        print("wrote", path, img.size)


# zone sky colours, sampled from the lead's Studio lineup shots (gate/creatures-fable/lineup-*.jpg)
ZONE_SKY = {
    "SunsetHeights": ((129, 78, 147), (167, 106, 156)),  # a mid magenta-violet
    "EdgeOfSpace": ((4, 2, 60), (14, 5, 84)),  # a deep navy
    "MoonApproach": ((6, 6, 12), (18, 18, 26)),  # black sky (estimated, no lineup shot yet)
}
ZONE_CHECK = [("DuskMoth", "SunsetHeights"), ("EmberRay", "SunsetHeights"), ("StarKrill", "EdgeOfSpace")]
ZONE_OF = {"DuskManta": "SunsetHeights", "HushLantern": "EdgeOfSpace", "RedHollowMoth": "MoonApproach"}  # for --zone-tile


def zone_sky(size, zone):
    top, bottom = ZONE_SKY[zone]
    w, h = size
    col = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / max(h - 1, 1)
        col.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return col.resize((w, h))


def zone_check(before_ref=None):
    """The creatures that were weakest against their own zone sky, at game size 1:1 and zoomed 3x,
    Stage 1 and Stage 3. With before_ref (a git ref) the previous renders are shown next to them."""
    tw, th = 430, 250
    cols = [("Stage 1", 1, None), ("Stage 3", 3, None)]
    if before_ref:
        cols = [("before, Stage 1", 1, before_ref), ("now, Stage 1", 1, None), ("before, Stage 3", 3, before_ref), ("now, Stage 3", 3, None)]
    img = Image.new("RGB", (170 + len(cols) * (tw + 10), 56 + len(ZONE_CHECK) * (th + 10) + 34), PAPER)
    d = ImageDraw.Draw(img)
    for j, (title, _, _) in enumerate(cols):
        label(d, (170 + j * (tw + 10), 16), title, 22, True)
    for i, (cid, zone) in enumerate(ZONE_CHECK):
        y = 56 + i * (th + 10)
        label(d, (10, y + th // 2 - 22), cid, 20, True)
        label(d, (10, y + th // 2 + 4), zone, 15)
        for j, (_, stage, ref) in enumerate(cols):
            rel = "art/creatures-fable/out/render/%s/s%d_game.png" % (cid, stage)
            if ref:
                data = subprocess.run(["git", "-C", REPO, "show", "%s:%s" % (ref, rel)], check=True, capture_output=True).stdout
                game = Image.open(io.BytesIO(data)).convert("RGBA")
            else:
                game = render(cid, "s%d_game.png" % stage)
            g = bbox_crop(game, 4)
            tile = zone_sky((tw, th), zone)
            tile = over(tile, g, (16, (th - g.height) // 2))
            k = min(2.4, (tw - g.width - 50) / g.width, (th - 16) / g.height)
            z = g.resize((max(round(g.width * k), 1), max(round(g.height * k), 1)), Image.LANCZOS)
            tile = over(tile, z, (g.width + 34, (th - z.height) // 2))
            img.paste(tile, (170 + j * (tw + 10), y))
    label(d, (10, img.height - 28), "Left in each tile: 1:1 at flight distance (1080p). Right: the same, enlarged. Sky colours sampled from the Studio lineup shots; no outline Highlight, Neon shown unlit.", 15)
    path = os.path.join(OUT, "zone_check.png")
    img.save(path)
    print("wrote", path, img.size)


def zone_tile(cid):
    """One creature on its own zone sky, Stages 1 to 3: 1:1 at flight distance and enlarged."""
    zone = ZONE_OF.get(cid) or dict(ZONE_CHECK)[cid]
    tw, th = 620, 280
    img = Image.new("RGB", (20 + 3 * (tw + 10), 56 + th + 34), PAPER)
    d = ImageDraw.Draw(img)
    for j, stage in enumerate((1, 2, 3)):
        label(d, (20 + j * (tw + 10), 16), "%s on the %s sky, Stage %d" % (cid, zone, stage), 20, True)
        g = bbox_crop(render(cid, "s%d_game.png" % stage), 4)
        tile = zone_sky((tw, th), zone)
        tile = over(tile, g, (12, 12))
        k = min(2.2, (tw - 24) / g.width, (th - g.height - 36) / g.height)
        z = g.resize((max(round(g.width * k), 1), max(round(g.height * k), 1)), Image.LANCZOS)
        tile = over(tile, z, (tw - z.width - 12, th - z.height - 10))
        img.paste(tile, (20 + j * (tw + 10), 56))
    label(d, (20, img.height - 28), "Top left in each tile: 1:1 at flight distance (1080p). Bottom right: the same, enlarged. No outline Highlight, Neon shown unlit.", 15)
    path = os.path.join(OUT, "zone_%s.png" % cid)
    img.save(path)
    print("wrote", path, img.size)


def pets_compare():
    """The three Robux pets (#668) next to the roster creatures with similar names: Stage 1 card
    close-ups and the unscaled 1:1 game-size renders."""
    pairs = [("PetNimbus", "NimbusWink"), ("PetComet", "CometFox"), ("PetLuna", "LunarJelly")]
    tw, th, gh = 560, 400, 130
    img = Image.new("RGB", (24 + 6 * (tw + 12), 70 + th + 40 + gh + 70), PAPER)
    d = ImageDraw.Draw(img)
    label(d, (24, 14), "Robux pets (#668) next to the roster creatures with similar names (Stage 1, card close-up and 1:1 at flight distance)", 26, True)
    col = 0
    for pet, other in pairs:
        for cid in (pet, other):
            x = 24 + col * (tw + 12)
            img.paste(new_tile(cid, 1, (tw, th)), (x, 70))
            label(d, (x, 70 + th + 6), cid + ("  (pet)" if cid.startswith("Pet") else "  (roster)"), 22, True)
            g = bbox_crop(render(cid, "s1_game.png"), 6)
            img.paste(over(sky((tw, gh)), g, ((tw - g.width) // 2, (gh - g.height) // 2)), (x, 70 + th + 40))
            col += 1
    label(d, (24, img.height - 40), "Top: each tile fitted to its creature (sizes not comparable). Bottom: unscaled 1:1 game-size render (1080p), so sizes compare. Blender renders, not yet imported into Studio.", 16)
    path = os.path.join(OUT, "pets_vs_roster.png")
    img.save(path)
    print("wrote", path, img.size)


if __name__ == "__main__":
    args = sys.argv[1:]
    ids = [a for a in args if not a.startswith("--") and not a.isdigit() and a in ORDER]
    for cid in ids:
        sheet(cid)
    if "--batch" in args:
        batch_compare(int(args[args.index("--batch") + 1]), ids)
    if "--breeze-compare" in args:
        breeze_compare()
    if "--roster" in args:
        roster()
    if "--pets-compare" in args:
        pets_compare()
    if "--zone-tile" in args:
        for cid in ids:
            zone_tile(cid)
    if "--zone-check" in args:
        i = args.index("--zone-check")
        zone_check(args[i + 1] if i + 1 < len(args) and not args[i + 1].startswith("--") else None)
