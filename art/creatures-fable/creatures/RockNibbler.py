"""Rock Nibbler (Common, Asteroid Belt, Swarm): "Nibbles asteroids all day and never gets a tummy ache."

A small lumpy rock critter: a faceted brown-grey rock body with a couple of bumps, a paler
muzzle, two big white front teeth, stubby feet and a cluster of mint crystals on its back
(the crystals separate it from the brown rocks around it). Stage 2: more crystals and a crystal
on its head. Stage 3: the crystals glow (Neon).
"""

from kit import tube_bmesh

ID = "RockNibbler"
RARITY = "Common"
ROOT_X = 0.0

COLORS = {
    "body": (160, 130, 110),  # config 160,130,110
    "belly": (204, 180, 160),
    "bump": (138, 112, 96),
    "tooth": (255, 252, 240),
    "fin": (120, 96, 82),
    "crystal": (140, 250, 200),  # mint
    "glow": (150, 255, 210),
    "mouth": (80, 56, 44),
    "cheek": (255, 160, 140),
}

CRYSTALS = [((-0.10, 0.0, 0.62), (-0.24, 0.0, 1.30), 0.22), ((-0.46, 0.18, 0.52), (-0.80, 0.30, 1.04), 0.17), ((0.24, -0.16, 0.58), (0.36, -0.26, 1.02), 0.15)]
CRYSTALS2 = [((-0.52, -0.22, 0.46), (-0.90, -0.40, 0.86), 0.14), ((0.46, 0.0, 0.60), (0.70, 0.0, 1.06), 0.14)]


def crystal(base, tip, r):
    mid = tuple((a + b) / 2 for a, b in zip(base, tip))
    return tube_bmesh([base, mid, tip], [r, r * 0.86, r * 0.16], segs=5)


def build(c):
    # a faceted rock: few segments so it reads as stone, plus two bumps
    c.blob("Body", (0.0, 0.0, 0.0), (1.00, 0.86, 0.78), "body", segs=9, rings=6)
    c.blob("Belly", (0.18, 0.0, -0.30), (0.74, 0.62, 0.44), "belly", segs=9, rings=5)
    c.blob("Bump1", (-0.60, -0.30, 0.20), (0.40, 0.36, 0.34), "bump", segs=7, rings=4)
    c.blob("Bump2", (-0.20, 0.40, 0.40), (0.36, 0.32, 0.30), "bump", segs=7, rings=4)
    c.blob("Muzzle", (0.78, 0.0, -0.18), (0.36, 0.42, 0.28), "belly", segs=9, rings=5)
    # two big front teeth
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.blob("Tooth" + tag, (1.10, side * 0.10, -0.40), (0.08, 0.09, 0.17), "tooth", segs=6, rings=4, core=False)
    # stubby feet
    for i, x in enumerate((0.40, -0.40)):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.blob("Foot%d%s" % (i + 1, tag), (x, side * 0.40, -0.56), (0.22, 0.17, 0.16), "fin", segs=6, rings=4)
    # the mint crystals on its back
    for i, (base, tip, r) in enumerate(CRYSTALS):
        c.add("Crystal%d" % (i + 1), crystal(base, tip, r), "crystal", sharp=20)

    c.face(c.surf_ray, (0.56, 0.20), (0.22, 0.24, 0.10), (0.16, 0.18, 0.05), cheek=(0.40, -0.12),
           mouth=[(1.02, -0.26), (0.96, -0.30), (0.90, -0.30), (0.84, -0.27)])

    # Stage 2: more crystals, one on its head
    for i, (base, tip, r) in enumerate(CRYSTALS2):
        c.add("Crystal%d" % (i + 4), crystal(base, tip, r), "crystal", stage=2, sharp=20)

    # Stage 3: the two big crystals glow from inside
    base, tip, r = CRYSTALS[0]
    c.add("Glow", crystal(base, (tip[0] - 0.02, tip[1], tip[2] + 0.10), r * 1.12), "glow", stage=3, material="Neon", sharp=20)
    base, tip, r = CRYSTALS[1]
    c.add("Glow2", crystal(base, (tip[0] - 0.02, tip[1], tip[2] + 0.06), r * 1.12), "glow", stage=3, material="Neon", sharp=20)
