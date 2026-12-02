"""Gravity Pearl (Legendary, Moon Approach, Heavy): "A heavy, shining pearl with a tiny moon orbiting it."

A big round lilac-white pearl with a sleepy, content face, a pearly sheen patch, little gold
flippers and a gold three-prong setting on top (a pearl in its clasp). A thin, diagonal Saturn-like
lilac ring circles it, carrying a tiny grey moonlet.
Stage 2: a gold crown band with gems and a gold tail fan. Stage 3: the ring and the moonlet glow
(Neon), and a gem shines in the crown.
Unlike the Orbit Mite (small cyan bug, flat white ring) it is big, round, pearly and gold.
"""

from math import cos, radians, sin

from mathutils import Vector

from kit import C, X, Y, Z, torus_bmesh, tube_bmesh

ID = "GravityPearl"
RARITY = "Legendary"
ROOT_X = 0.0

COLORS = {
    "body": (240, 225, 255),  # config 240,225,255
    "belly": (252, 246, 255),
    "sheen": (255, 255, 255),
    "fin": (250, 196, 92),  # Legendary gold
    "gold": (250, 196, 92),
    "ring": (206, 182, 250),
    "moon": (196, 192, 206),
    "crater": (160, 156, 176),
    "gem": (120, 210, 255),
    "mouth": (130, 90, 170),
    "cheek": (255, 170, 210),
    "glow": (226, 200, 255),
}

TILT = radians(22)  # the front of the ring dips below the face (Saturn-like)
ROLL = radians(24)  # and the whole ring rolls, so it reads as a diagonal orbit

FLIPPER = [
    (0.00, -0.30, C), (0.10, 0.00), (0.08, 0.34), (-0.12, 0.60), (-0.42, 0.70), (-0.66, 0.54), (-0.62, 0.24),
    (-0.52, 0.00), (-0.46, -0.30, C),
]
FLIPPER_SPINE = [(-0.24, -0.1), (-0.30, 0.36)]
FAN = [(-1.00, 0.20, C), (-1.36, 0.46), (-1.70, 0.62, C), (-1.62, 0.20), (-1.80, 0.00, C), (-1.62, -0.20), (-1.70, -0.62, C), (-1.36, -0.46), (-1.00, -0.20, C)]
FAN_SPINE = [(-1.10, 0.0), (-1.56, 0.0)]


def ring_axes():
    a = (X * cos(ROLL) + Z * sin(ROLL)).normalized()
    up = (Z * cos(ROLL) - X * sin(ROLL)).normalized()
    b = (Y * cos(TILT) + up * sin(TILT)).normalized()
    n = a.cross(b).normalized()
    return a, b, n


RING_C = (0.0, 0.0, -0.10)


def build(c):
    c.blob("Body", (0.0, 0.0, 0.0), (1.20, 1.10, 1.16), "body", segs=16, rings=10)
    c.blob("Belly", (0.16, 0.0, -0.40), (0.92, 0.84, 0.66), "belly", segs=12, rings=6)
    c.spot("Sheen", c.surf_ray, (-0.42, 0.56), 0.22, "sheen", -1.0)

    # the gold three-prong setting on top
    for i, (dx, dy) in enumerate([(0.30, 0.0), (-0.18, 0.28), (-0.18, -0.28)]):
        base = (dx * 1.4, dy * 1.4, 0.96)
        tip = (dx * 0.6, dy * 0.6, 1.34)
        c.add("Prong%d" % (i + 1), tube_bmesh([base, tip], [0.10, 0.06], segs=5), "gold", sharp=80)
    c.blob("Clasp", (0.0, 0.0, 1.34), (0.16, 0.16, 0.12), "gold", segs=8, rings=4)

    # little gold flippers (they paddle: "Flipper")
    c.fin_pair("Flipper", FLIPPER, FLIPPER_SPINE, (0.30, -1.00, -0.30), 25.0, sweep=35.0, mid=0.16, tip=0.11)

    # the thin tilted ring and its moonlet (static: the ring passes through the body)
    a, b, n = ring_axes()
    c.add("Ring", torus_bmesh(RING_C, (a, b, n), 1.62, 0.055, segs=30, tube=5), "ring", sharp=80)
    moon = Vector(RING_C) - a * 1.62
    c.blob("Moonlet", tuple(moon), (0.26, 0.26, 0.26), "moon", segs=10, rings=6, core=False)

    c.face(c.surf_ray, (0.72, 0.20), (0.24, 0.26, 0.11), (0.17, 0.19, 0.05), cheek=(0.52, -0.10),
           mouth=[(1.06, -0.12), (0.98, -0.18), (0.88, -0.19), (0.80, -0.15)])

    # Stage 2: a gold crown band round the prongs with two gems, and a gold tail fan
    c.add("Crown", torus_bmesh((0.0, 0.0, 1.02), (X, Y, Z), 0.40, 0.07, segs=16, tube=5), "gold", stage=2, sharp=80)
    for i, ang in enumerate((60, 300)):
        r = radians(ang)
        c.blob("Gem%d" % (i + 1), (0.42 * cos(r), 0.42 * sin(r), 1.04), (0.09, 0.09, 0.09), "gem", stage=2, segs=6, rings=4, core=False)
    c.fin("TailFan", FAN, FAN_SPINE, color="gold", stage=2, mid=0.16, tip=0.10)

    # Stage 3: the ring and the moonlet glow, and a gem shines on the clasp
    c.add("RingGlow", torus_bmesh(RING_C, (a, b, n), 1.62, 0.075, segs=30, tube=5), "glow", stage=3, material="Neon", sharp=80)
    c.blob("MoonGlow", tuple(moon), (0.30, 0.30, 0.30), "glow", stage=3, material="Neon", segs=10, rings=6, core=False)
    c.blob("GemGlow", (0.0, 0.0, 1.46), (0.10, 0.10, 0.10), "gem", stage=3, material="Neon", segs=6, rings=4, core=False)
