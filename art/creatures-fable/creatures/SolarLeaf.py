"""Solar Leaf (Uncommon, Low Orbit, Drifter): "Unfolds its leafy panels to soak up sunshine above the clouds."

A round lime seed-pod body with two big leaf wings whose blades are solar-panel blue (a leaf
that learned to be a solar panel), a curly stem for a tail and a sprout on its head.
Stage 2: a second, smaller pair of panel leaves. Stage 3: a Neon sun-gold bud on the sprout
and glowing leaf tips.
Low Orbit is black-navy over a blue Earth: the lime body carries it, the panel blue is a
step lighter than the sky so the wings still read.
"""

from kit import C, tube_bmesh

ID = "SolarLeaf"
RARITY = "Uncommon"
ROOT_X = 0.0

COLORS = {
    "body": (150, 235, 110),  # config 150,235,110
    "belly": (214, 248, 182),
    "wing": (78, 128, 230),  # solar-panel blue, lighter than the Low Orbit sky
    "fin": (96, 186, 82),
    "stem": (96, 186, 82),
    "mouth": (52, 110, 48),
    "cheek": (255, 176, 150),
    "glow": (255, 214, 96),
}

# leaf blade (chord u, span v); v < 0 inside the body
LEAF = [
    (0.10, -0.30, C), (0.22, 0.10), (0.42, 0.70), (0.44, 1.30), (0.20, 1.86), (-0.10, 2.10, C),
    (-0.40, 1.80), (-0.66, 1.20), (-0.70, 0.60), (-0.52, 0.06), (-0.40, -0.30, C),
]
LEAF_SPINE = [(-0.12, -0.10), (-0.10, 0.80), (-0.08, 1.70)]
SMALL = [(q[0] * 0.68, q[1] * 0.68) + tuple(q[2:]) for q in LEAF]
SMALL_SPINE = [(u * 0.68, v * 0.68) for (u, v) in LEAF_SPINE]
SPROUT = [(0.0, -0.20, C), (0.18, 0.10), (0.30, 0.42), (0.12, 0.66, C), (-0.08, 0.40), (-0.12, 0.10), (-0.06, -0.20, C)]


def build(c):
    c.blob("Body", (0.0, 0.0, 0.0), (1.05, 0.80, 0.86), "body", segs=14, rings=8)
    c.blob("Belly", (0.12, 0.0, -0.30), (0.80, 0.64, 0.50), "belly", segs=12, rings=6)

    # the two panel leaves held up and back over the body (they flap slowly: "Wing")
    c.fin_pair("Wing", LEAF, LEAF_SPINE, (-0.10, -0.30, 0.40), -48.0, sweep=28.0, color="wing", mid=0.12, tip=0.08, bend=0.10)

    # a curly stem for a tail (static)
    stem = [(-0.80, 0.0, -0.20), (-1.30, 0.0, -0.34), (-1.70, 0.0, -0.18), (-1.82, 0.0, 0.16), (-1.60, 0.0, 0.34)]
    c.add("Stem", tube_bmesh(stem, [0.16, 0.13, 0.11, 0.09, 0.07], segs=6), "stem", sharp=80)
    # a sprout on its head
    c.fin("Sprout", [(0.30 + u, 0.80 + v) + tuple(r) for (u, v, *r) in SPROUT], [(0.30, 0.70), (0.38, 1.20)], color="fin", mid=0.10, tip=0.08)

    c.face(c.surf_ray, (0.62, 0.18), (0.24, 0.26, 0.11), (0.16, 0.18, 0.05), cheek=(0.42, -0.10), mouth=[(0.94, -0.12), (0.86, -0.18), (0.76, -0.19), (0.68, -0.15)])

    # Stage 2: a second, smaller pair of panel leaves swept low along the sides
    c.fin_pair("WingLow", SMALL, SMALL_SPINE, (-0.30, -0.40, -0.10), 24.0, sweep=50.0, color="wing", stage=2, mid=0.11, tip=0.08)

    # Stage 3: a sun-gold bud on the sprout
    c.blob("Glow", (0.46, 0.0, 1.42), (0.16, 0.16, 0.16), "glow", stage=3, material="Neon", segs=8, rings=5, core=False)
    c.blob("GlowBud", (0.40, 0.0, 1.30), (0.10, 0.10, 0.12), "fin", stage=3, segs=6, rings=4, core=False)
