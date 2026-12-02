"""Orbit Mite (Common, Low Orbit, Swarm): "Tiny mites that circle the Earth in neat little rings."

A round beetle-bot with a thin ring around it like a mini planet: a cyan dome body on a paler
belly, a white ring held by two struts, six little legs, two antennae with blinking tips.
Stage 2: a small solar dish on its back. Stage 3: the ring lights up (Neon) with a glow core.
Low Orbit is a black-navy sky over a blue Earth: the cyan body and the white ring both read on it.
"""

from math import cos, radians, sin

from mathutils import Vector

from kit import X, Y, Z, tube_bmesh, torus_bmesh

ID = "OrbitMite"
RARITY = "Common"
ROOT_X = 0.0

COLORS = {
    "body": (120, 230, 255),  # config 120,230,255
    "belly": (206, 246, 255),
    "ring": (244, 246, 255),
    "leg": (52, 74, 128),
    "fin": (52, 74, 128),
    "dish": (226, 232, 244),
    "panel": (70, 104, 190),
    "glow": (150, 240, 255),
    "mouth": (40, 70, 120),
    "cheek": (255, 170, 200),
}

TILT = radians(18)  # the ring leans toward the camera a little, like a planet ring


def ring_axes():
    a = X
    b = (Y * cos(TILT) + Z * sin(TILT)).normalized()
    n = a.cross(b)
    return a, b, n


def build(c):
    # body: a round dome on a slightly flatter belly
    c.blob("Body", (0.0, 0.0, 0.10), (1.00, 0.88, 0.82), "body", segs=14, rings=8)
    c.blob("Belly", (0.05, 0.0, -0.22), (0.86, 0.76, 0.52), "belly", segs=12, rings=6)

    # the planet ring around the body, held by two short struts
    a, b, n = ring_axes()
    c.add("Ring", torus_bmesh((0.0, 0.0, 0.0), (a, b, n), 1.34, 0.075, segs=28, tube=6), "ring", sharp=80)
    for side in (-1.0, 1.0):
        p0 = Vector((0.0, 0.0, 0.0)) + b * side * 0.70
        p1 = Vector((0.0, 0.0, 0.0)) + b * side * 1.36
        c.add("Strut" + ("L" if side > 0 else "R"), tube_bmesh([tuple(p0), tuple(p1)], [0.07, 0.06], segs=5), "ring", sharp=80)

    # six little legs under the belly
    for i, x in enumerate((0.45, 0.0, -0.45)):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            path = [(x, side * 0.40, -0.40), (x + 0.05, side * 0.66, -0.66), (x + 0.12, side * 0.74, -0.86)]
            c.add("Leg%d%s" % (i + 1, tag), tube_bmesh(path, [0.07, 0.06, 0.05], segs=5), "leg", sharp=80)

    # two feelers with round light tips (static: "Antenna" parts would swing out of the body)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        path = [(0.55, side * 0.20, 0.62), (0.78, side * 0.30, 1.02), (1.02, side * 0.36, 1.26)]
        c.add("Feeler" + tag, tube_bmesh(path, [0.06, 0.055, 0.05], segs=5), "leg", sharp=80)
        c.blob("FeelerLight" + tag, (1.06, side * 0.37, 1.30), (0.12, 0.12, 0.12), "glow", material="Neon", segs=6, rings=4, core=False)

    c.face(c.surf_ray, (0.62, 0.22), (0.25, 0.27, 0.12), (0.17, 0.19, 0.06), cheek=(0.40, -0.02), mouth=[(0.86, -0.06), (0.78, -0.12), (0.68, -0.13), (0.60, -0.10)])

    # Stage 2: a small solar dish on its back
    c.blob("Dish", (-0.25, 0.0, 0.88), (0.42, 0.42, 0.10), "dish", stage=2, segs=12, rings=4)
    c.add("DishMast", tube_bmesh([(-0.25, 0.0, 0.70), (-0.25, 0.0, 0.90)], [0.06, 0.06], segs=5), "panel", stage=2, sharp=80)

    # Stage 3: the ring lights up
    c.add("Glow", torus_bmesh((0.0, 0.0, 0.0), (a, b, n), 1.34, 0.095, segs=28, tube=6), "glow", stage=3, material="Neon", sharp=80)
    c.blob("GlowCore", (-0.25, 0.0, 0.98), (0.14, 0.14, 0.14), "glow", stage=3, material="Neon", segs=6, rings=4, core=False)
