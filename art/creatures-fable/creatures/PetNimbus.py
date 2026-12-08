"""Nimbus (special pet, Robux, #668): a fluffy storm-cloud bear cub. Bonus: coins.

A baby bear made of cloud: a big round head with round ears, a pale muzzle, big eyes and rosy
cheeks, a small body ringed with cloud puffs, four stubby legs, a darker storm tuft between the
ears and a puff tail with a tiny yellow lightning bolt that wags (`TailBolt`).
A pet, not a catchable creature: no Stage 2 / Stage 3 extras (pets do not evolve). Delivered as
its own file, not in all_creatures.fbx. Budget: Legendary (pets are premium).
Unlike Nimbus Wink (a pink cloud fish with a curled tail and a wink) it is a cub: head bigger
than the body, legs, ears, both eyes open.
"""

from math import cos, radians, sin

from kit import C, MID_PLANE, ellipsoid_bmesh, join_bmesh, tube_bmesh

ID = "PetNimbus"
RARITY = "Legendary"  # the triangle budget only; pets have no rarity in Config/Creatures
ROOT_X = 0.0
ROOT_Z = 0.2

COLORS = {
    "body": (225, 238, 255),  # the design colour
    "fluff": (244, 249, 255),  # the cloud puffs: a second, whiter value so it reads as fluffy
    "muzzle": (250, 252, 255),
    "ear": (206, 222, 250),
    "earin": (255, 204, 222),
    "storm": (138, 158, 206),  # the storm tuft on the head
    "nose": (64, 74, 120),
    "mouth": (80, 92, 150),
    "cheek": (255, 150, 176),
    "bolt": (255, 214, 64),
}

HEAD = ((0.72, 0, 0.55), (0.94, 0.92, 0.88))
BODY = ((-0.42, 0, -0.12), (0.82, 0.70, 0.66))
FLUFF = [  # name, centre, radii: puffs round the body so it reads as a cloud
    ("PuffBack", (-0.62, 0, 0.42), (0.50, 0.46, 0.36)),
    ("PuffRump", (-1.06, 0, -0.02), (0.40, 0.48, 0.44)),
    ("PuffChest", (0.14, 0, -0.36), (0.42, 0.46, 0.36)),
    ("PuffSideR", (-0.40, -0.50, -0.12), (0.40, 0.28, 0.32)),
    ("PuffSideL", (-0.40, 0.50, -0.12), (0.40, 0.28, 0.32)),
]
STORM = [("TuftStorm1", (0.70, 0, 1.42), (0.30, 0.26, 0.22)), ("TuftStorm2", (0.98, 0, 1.30), (0.20, 0.20, 0.17)), ("TuftStorm3", (0.44, 0, 1.36), (0.20, 0.20, 0.17))]
LEGS = [(0.10, 0.34), (-0.86, 0.36)]  # x, |y|: front and back pair
# a little zigzag bolt (Nimbus Wink's bolt shape, small), hung by its top edge inside the puff
# tail and pointing back and up
BOLT = [(0.35, -0.60, C), (0.05, -1.15, C), (0.30, -1.15, C), (0.00, -1.75, C), (0.62, -0.98, C), (0.38, -0.98, C), (0.62, -0.60, C)]
BOLT_AT, BOLT_SIZE, BOLT_TURN = (-1.32, 0.14), 0.92, -132.0


def bolt():
    a = radians(BOLT_TURN)
    out = []
    for (x, z, _) in BOLT:
        dx, dz = (x - 0.48) * BOLT_SIZE, (z + 0.60) * BOLT_SIZE
        out.append((BOLT_AT[0] + dx * cos(a) - dz * sin(a), BOLT_AT[1] + dx * sin(a) + dz * cos(a), C))
    return out


def build(c):
    c.blob("Body", BODY[0], BODY[1], "body", segs=14, rings=8)
    c.blob("Head", HEAD[0], HEAD[1], "body", segs=16, rings=10)
    c.blob("Muzzle", (1.50, 0, 0.30), (0.36, 0.40, 0.28), "muzzle", segs=10, rings=6)
    c.blob("Nose", (1.80, 0, 0.42), (0.11, 0.13, 0.08), "nose", segs=8, rings=5, core=False)
    for name, centre, radii in FLUFF:
        c.blob(name, centre, radii, "fluff", segs=8, rings=6, core=False)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.blob("Ear" + tag, (0.40, side * 0.52, 1.30), (0.22, 0.17, 0.27), "ear", segs=8, rings=5, core=False)
        c.blob("EarIn" + tag, (0.50, side * 0.56, 1.32), (0.12, 0.10, 0.17), "earin", segs=6, rings=4, core=False)
    for name, centre, radii in STORM:
        c.blob(name, centre, radii, "storm", segs=8, rings=5, core=False)
    # four stubby legs: a short tube into the body and a round paw
    for i, (x, w) in enumerate(LEGS):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            leg = tube_bmesh([(x, side * w, -0.20), (x, side * w, -0.62)], [0.21, 0.20], segs=7)
            paw = ellipsoid_bmesh((x + 0.04, side * w, -0.72), (0.26, 0.22, 0.17), segs=8, rings=5)
            c.add("Leg%d%s" % (i + 1, tag), join_bmesh([leg, paw]), "body", sharp=80)
    # the puff tail (static, part of the body) and the bolt that wags out of it
    c.blob("PuffTail", (-1.34, 0, 0.12), (0.30, 0.30, 0.30), "fluff", segs=10, rings=6)
    outline = bolt()
    mid = ((outline[1][0] + outline[5][0]) / 2, (outline[1][1] + outline[5][1]) / 2)
    c.fin("TailBolt", outline, [(BOLT_AT[0] - 0.02, BOLT_AT[1] + 0.02), mid], MID_PLANE, color="bolt", mid=0.18, tip=0.13, smooth=False)

    c.face(c.surf_ray, (1.14, 0.64), (0.27, 0.30, 0.12), (0.19, 0.22, 0.055), pupil_shift=(0.04, 0.0),
           cheek=(0.90, 0.36), cheek_r=(0.19, 0.11, 0.045), shine_r=0.055, shine_shift=(0.09, 0.09),
           mouth=[(1.78, 0.20), (1.72, 0.14), (1.64, 0.13), (1.57, 0.17)], mouth_kw=dict(half=0.026, out=0.016))
