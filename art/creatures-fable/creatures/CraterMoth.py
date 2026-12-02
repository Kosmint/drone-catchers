"""Crater Moth (Common, Moon Approach, Drifter): "Its dusty wings are dotted with tiny moon craters."

A fluffy round moth that looks like a little moon with wings: a warm moon-grey ball body with
crater dimples on the camera side, a fluffy cream collar, two big round flapping wings, two
round lower wings and feathery antennae with soft yellow tips.
Stage 2: a fluffier collar and a tail tuft. Stage 3: Neon yellow crater lights and antenna tips.
Moon Approach sits in front of a big pale Moon: the body is warmer and darker than it, the wings
carry a darker rim so the silhouette holds against it.
"""

from mathutils import Vector

from kit import C, tube_bmesh

ID = "CraterMoth"
RARITY = "Common"
ROOT_X = 0.0

COLORS = {
    "body": (200, 190, 175),  # config 200,190,175
    "belly": (232, 222, 204),
    "crater": (150, 138, 124),
    "wing": (186, 168, 150),  # warmer and darker than the Moon behind it
    "wing2": (236, 214, 168),
    "fin": (110, 96, 84),
    "fluff": (246, 238, 222),
    "tip": (255, 226, 120),
    "glow": (255, 220, 110),
    "mouth": (96, 78, 64),
    "cheek": (255, 170, 150),
}

# a round wing (chord u, span v); v < 0 inside the body
WING = [
    (0.20, -0.30, C), (0.40, 0.10), (0.62, 0.60), (0.66, 1.20), (0.46, 1.70), (0.04, 1.96),
    (-0.42, 1.86), (-0.74, 1.44), (-0.82, 0.84), (-0.66, 0.24), (-0.40, -0.30, C),
]
WING_SPINE = [(-0.10, -0.10), (-0.08, 0.80), (-0.06, 1.60)]
LOW = [(q[0] * 0.62, q[1] * 0.62) + tuple(q[2:]) for q in WING]
LOW_SPINE = [(u * 0.62, v * 0.62) for (u, v) in WING_SPINE]

# crater dimples on the camera side of the body: (x, z, radius)
CRATERS = [(-0.30, 0.32, 0.20), (0.05, -0.20, 0.14), (-0.62, -0.10, 0.12), (-0.10, 0.62, 0.10)]


def crater(c, name, x, z, r, color, stage=1, material="SmoothPlastic", lift=0.0):
    loc, nrm = c.surf_ray(x, z, -1.0)
    n = Vector(nrm).normalized()
    a = n.cross(Vector((0, 0, 1)))
    if a.length < 1e-3:
        a = Vector((1, 0, 0))
    a.normalize()
    b = n.cross(a).normalized()
    centre = tuple(Vector(loc) + n * (lift - 0.02))
    c.blob(name, centre, (r, r, r * 0.30), color, stage=stage, material=material, segs=8, rings=3, core=False, axes=(a, b, n))


def build(c):
    c.blob("Body", (0.0, 0.0, 0.0), (1.00, 0.86, 0.90), "body", segs=12, rings=7)
    c.blob("Belly", (0.10, 0.0, -0.34), (0.78, 0.66, 0.50), "belly", segs=12, rings=6)
    # a fluffy collar under the face
    c.blob("Fluff", (0.52, 0.0, -0.40), (0.42, 0.62, 0.30), "fluff", segs=10, rings=5)

    for i, (x, z, r) in enumerate(CRATERS):
        crater(c, "Crater%d" % (i + 1), x, z, r, "crater")

    # big round wings held up and back (they flap: "Wing"), smaller round ones low behind
    c.fin_pair("Wing", WING, WING_SPINE, (-0.05, -0.30, 0.42), -46.0, sweep=24.0, color="wing", mid=0.12, tip=0.09)
    c.fin_pair("WingLow", LOW, LOW_SPINE, (-0.40, -0.34, 0.10), -28.0, sweep=58.0, color="wing2", mid=0.11, tip=0.08)

    # feathery antennae (static "Feeler": they must not swing out of the body) with yellow tips
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        path = [(0.52, side * 0.18, 0.70), (0.72, side * 0.30, 1.10), (1.00, side * 0.40, 1.34)]
        c.add("Feeler" + tag, tube_bmesh(path, [0.06, 0.055, 0.05], segs=5), "fin", sharp=80)
        c.blob("FeelerTip" + tag, (1.04, side * 0.41, 1.38), (0.15, 0.13, 0.13), "tip", segs=8, rings=5, core=False)

    c.face(c.surf_ray, (0.64, 0.20), (0.24, 0.26, 0.11), (0.16, 0.18, 0.05), cheek=(0.44, -0.10), mouth=[(0.94, -0.12), (0.86, -0.18), (0.76, -0.19), (0.68, -0.15)])

    # Stage 2: a fuller collar and a tail tuft
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.blob("Ruff" + tag, (0.05, side * 0.62, -0.30), (0.34, 0.24, 0.32), "fluff", stage=2, segs=7, rings=4, core=False)
    c.blob("Tuft", (-0.96, 0.0, -0.10), (0.38, 0.40, 0.36), "fluff", stage=2, segs=7, rings=4)

    # Stage 3: the craters light up and the antenna tips glow
    for i, (x, z, r) in enumerate(CRATERS[:2]):
        crater(c, "Glow" if i == 0 else "CraterGlow%d" % (i + 1), x, z, r * 0.6, "glow", stage=3, material="Neon", lift=0.05)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.blob("TipGlow" + tag, (1.04, side * 0.41, 1.38), (0.18, 0.16, 0.16), "glow", stage=3, material="Neon", segs=8, rings=5, core=False)
