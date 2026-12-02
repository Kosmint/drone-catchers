"""Comet Fox (Rare, Asteroid Belt, Skittish): "Zips between asteroids, leaving a sparkling tail behind."

A small sky-blue fox mid-dash: a round head with a pointed snout and dark nose, big pointed ears,
a white chest, four little legs tucked back, and a long icy-blue comet tail streaming behind it.
Stage 2: a white streak down the tail and white ear tufts. Stage 3: Neon sparkles in the comet tail.
Cold colours against the warm belt dust.
"""

from kit import C, MID_PLANE, star_outline, tube_bmesh

ID = "CometFox"
RARITY = "Rare"
ROOT_X = -0.4

COLORS = {
    "body": (110, 200, 255),  # config 110,200,255
    "belly": (246, 252, 255),
    "tail": (170, 230, 255),
    "tail2": (226, 246, 255),
    "fin": (64, 132, 210),
    "ear": (90, 176, 246),
    "earin": (226, 244, 255),
    "nose": (36, 52, 90),
    "mouth": (40, 70, 130),
    "cheek": (255, 176, 200),
    "glow": (200, 245, 255),
}

# the comet tail: a long flared teardrop streaming back (static: it is part of the dash pose)
TAIL = [
    (-0.70, 0.22, C), (-1.20, 0.46), (-1.80, 0.70), (-2.40, 0.80), (-3.00, 0.84), (-3.70, 0.70, C), (-3.20, 0.44),
    (-4.00, 0.20, C), (-3.30, 0.0), (-3.90, -0.34, C), (-3.10, -0.40), (-2.50, -0.52), (-1.80, -0.44), (-1.20, -0.26),
    (-0.70, -0.08, C),
]
TAIL_SPINE = [(-0.90, 0.07), (-2.00, 0.14), (-2.90, 0.20)]
# Stage 2: a white streak down the middle of the tail
TAIL2 = [(-1.40, 0.16, C), (-2.20, 0.34), (-3.00, 0.40), (-3.60, 0.24, C), (-3.10, 0.06), (-2.30, -0.10), (-1.40, 0.0, C)]
TAIL2_SPINE = [(-1.60, 0.08), (-2.80, 0.18)]


def build(c):
    c.blob("Body", (-0.10, 0.0, -0.10), (0.92, 0.62, 0.60), "body", segs=12, rings=7)
    c.blob("Head", (0.80, 0.0, 0.26), (0.70, 0.64, 0.62), "body", segs=12, rings=7)
    c.blob("Chest", (0.48, 0.0, -0.20), (0.50, 0.50, 0.46), "belly", segs=10, rings=6)
    c.blob("Snout", (1.36, 0.0, 0.10), (0.34, 0.30, 0.24), "belly", segs=9, rings=5)
    c.blob("Nose", (1.68, 0.0, 0.14), (0.09, 0.10, 0.08), "nose", segs=6, rings=4, core=False)
    # big pointed ears
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.add("Ear" + tag, tube_bmesh([(0.66, side * 0.32, 0.70), (0.58, side * 0.40, 1.08), (0.48, side * 0.46, 1.42)], [0.24, 0.16, 0.03], segs=4), "ear", sharp=20)
        c.add("EarIn" + tag, tube_bmesh([(0.72, side * 0.40, 0.76), (0.64, side * 0.46, 1.04), (0.56, side * 0.50, 1.26)], [0.12, 0.08, 0.02], segs=4), "earin", sharp=20)
    # four little legs tucked back in a dash
    for i, (x, z) in enumerate([(0.40, -0.52), (-0.56, -0.46)]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            path = [(x, side * 0.30, z + 0.20), (x - 0.24, side * 0.32, z - 0.10), (x - 0.54, side * 0.32, z - 0.22)]
            c.add("Leg%d%s" % (i + 1, tag), tube_bmesh(path, [0.12, 0.10, 0.08], segs=5), "fin", sharp=80)
    c.fin("CometTail", TAIL, TAIL_SPINE, MID_PLANE, color="tail", mid=0.14, tip=0.08)

    c.face(c.surf_ray, (1.02, 0.42), (0.22, 0.24, 0.10), (0.16, 0.18, 0.05), cheek=(0.92, 0.06),
           mouth=[(1.56, -0.04), (1.48, -0.08), (1.38, -0.08), (1.30, -0.04)])

    # Stage 2: a white streak down the tail and white ear tufts
    c.fin("CometStreak", TAIL2, TAIL2_SPINE, MID_PLANE, color="tail2", stage=2, mid=0.20, tip=0.12)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.blob("Tuft" + tag, (0.62, side * 0.36, 0.80), (0.12, 0.10, 0.14), "belly", stage=2, segs=6, rings=4, core=False)

    # Stage 3: Neon sparkles in the comet tail
    for i, (x, z, r) in enumerate([(-1.70, 0.30, 0.34), (-2.60, -0.18, 0.42), (-3.40, 0.52, 0.32)]):
        c.fin("Glow" if i == 1 else "Spark%d" % (i + 1), star_outline(x, z, r, r * 0.42, 4, 0.0), [(x - r * 0.3, z), (x + r * 0.3, z)], MID_PLANE, color="glow", stage=3, material="Neon", mid=0.30, tip=0.26, smooth=False)
