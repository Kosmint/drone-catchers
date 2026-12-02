"""Dust Serpent (Epic, Moon Approach, Aggressive): "A grumpy dust dragon that guards the road to the Moon."

A chubby sandy-orange dust dragon: a big round head with a grumpy brow, a small horn and two
puffy cheeks, then a chain of round segments in an S curve, getting smaller toward a tail tuft,
with darker stripe bands. A dust puff trails from the tail. Cute and grumpy, never scary.
Stage 2: a ridge of soft back spikes and a second horn. Stage 3: Neon gold stripe bands and a
glowing dust trail.
"""

from math import pi, sin

from kit import tube_bmesh

ID = "DustSerpent"
RARITY = "Epic"
ROOT_X = -0.6

COLORS = {
    "body": (215, 160, 95),  # config 215,160,95
    "belly": (244, 214, 164),
    "stripe": (164, 104, 56),
    "horn": (250, 236, 206),
    "fin": (164, 104, 56),
    "spike": (238, 196, 132),
    "dust": (232, 206, 160),
    "mouth": (100, 56, 30),
    "cheek": (255, 160, 130),
    "glow": (255, 214, 110),
}

# segments behind the head: (x, radius); z follows an S curve
SEGS = [(0.20, 0.62), (-0.40, 0.58), (-0.98, 0.52), (-1.52, 0.46), (-2.02, 0.39), (-2.46, 0.32), (-2.84, 0.25)]


def seg_z(x):
    return 0.32 * sin((x - 0.20) / 3.0 * 2.0 * pi)


def build(c):
    # head: big and round, a little up from the body
    c.blob("Body", (1.00, 0.0, 0.18), (0.86, 0.76, 0.76), "body", segs=12, rings=7)
    c.blob("Belly", (1.18, 0.0, -0.18), (0.62, 0.56, 0.44), "belly", segs=10, rings=5)
    for i, (x, r) in enumerate(SEGS):
        c.blob("Seg%d" % (i + 1), (x, 0.0, seg_z(x)), (r * 1.05, r, r), "body", segs=9, rings=5)
        if i % 2 == 0:
            c.blob("Stripe%d" % (i + 1), (x, 0.0, seg_z(x)), (0.10, r * 1.04, r * 1.04), "stripe", segs=10, rings=5, core=False)
    # a tail tuft and a few dust puffs trailing behind it (static)
    x_end = SEGS[-1][0]
    c.blob("Tuft", (x_end - 0.30, 0.0, seg_z(x_end) + 0.04), (0.28, 0.24, 0.24), "belly", segs=8, rings=5)
    for i, (dx, dz, r) in enumerate([(-0.58, 0.10, 0.17)]):
        c.blob("Dust%d" % (i + 1), (x_end + dx, 0.0, seg_z(x_end) + dz), (r, r, r), "dust", segs=6, rings=4, core=False)
    # a small blunt horn on the forehead
    c.add("Horn", tube_bmesh([(1.30, 0, 0.78), (1.44, 0, 1.06), (1.50, 0, 1.28)], [0.16, 0.10, 0.03], segs=6), "horn", sharp=80)

    c.face(c.surf_ray, (1.36, 0.36), (0.21, 0.23, 0.10), (0.15, 0.17, 0.05), cheek=(1.20, 0.02), brow=(-22.0, 0.02),
           mouth=[(1.78, -0.10), (1.68, -0.04), (1.56, -0.03), (1.46, -0.08)], mouth_kw=dict(half=0.03, out=0.016))

    # Stage 2: soft back spikes along the segments and a second, smaller horn
    for i, (x, r) in enumerate(SEGS[:5]):
        z = seg_z(x) + r - 0.10
        h = 0.34 - 0.04 * i
        c.add("CrestSpike%d" % (i + 1), tube_bmesh([(x, 0, z), (x - 0.08, 0, z + h * 0.55), (x - 0.18, 0, z + h)], [0.15, 0.09, 0.03], segs=5), "spike", stage=2, sharp=80)
    c.add("Horn2", tube_bmesh([(1.02, 0, 0.84), (1.06, 0, 1.04), (1.04, 0, 1.18)], [0.12, 0.08, 0.025], segs=6), "horn", stage=2, sharp=80)

    # Stage 3: the stripes glow gold and the dust trail lights up
    for i, (x, r) in enumerate(SEGS):
        if i % 2 == 1:
            c.blob("StripeGlow%d" % (i + 1), (x, 0.0, seg_z(x)), (0.08, r * 1.05, r * 1.05), "glow", stage=3, material="Neon", segs=10, rings=5, core=False)
    c.blob("DustGlow", (x_end - 0.66, 0.0, seg_z(x_end) + 0.12), (0.13, 0.13, 0.13), "glow", stage=3, material="Neon", segs=6, rings=4, core=False)
