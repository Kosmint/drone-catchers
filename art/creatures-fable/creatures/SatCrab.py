"""Sat Crab (Rare, Low Orbit, Skittish): "Wears an old satellite dish as a shell and hides behind space junk."

A round little crab whose shell is a silver satellite dish (a wide shallow bowl tipped toward
the camera) with one antenna and a blinking tip; orange claws and legs so it separates from the
grey space junk. Stage 2: two small solar panels on the shell rim. Stage 3: the dish rim and the
antenna tip glow (Neon).
"""

from math import cos, radians, sin

from mathutils import Vector

from kit import X, Y, Z, lens_bmesh, torus_bmesh, tube_bmesh

ID = "SatCrab"
RARITY = "Rare"
ROOT_X = 0.0

COLORS = {
    "body": (230, 230, 240),  # config 230,230,240: the dish shell is the Body
    "torso": (236, 140, 72),  # orange so it reads against grey debris
    "belly": (250, 206, 160),
    "shellin": (196, 200, 216),
    "claw": (240, 118, 54),
    "leg": (214, 104, 50),
    "fin": (214, 104, 50),
    "mast": (150, 156, 178),
    "panel": (70, 104, 190),
    "glow": (130, 230, 255),
    "mouth": (120, 50, 20),
    "cheek": (255, 160, 150),
}

TIP = radians(28)  # the dish tips toward the camera (+Y in Blender is away; camera side is -Y)


def dish_axes():
    n = (Z * cos(TIP) - Y * sin(TIP)).normalized()  # dish normal, tipped toward the camera
    a = X
    b = n.cross(a).normalized()
    return a, b, n


def build(c):
    c.blob("Torso", (0.0, 0.0, -0.05), (1.00, 0.78, 0.60), "torso", segs=14, rings=8)
    c.blob("Belly", (0.10, 0.0, -0.34), (0.82, 0.62, 0.34), "belly", segs=12, rings=6)

    # the dish shell: an outer lens (convex back) and a lighter inner face, plus the rim
    a, b, n = dish_axes()
    centre = Vector((-0.38, 0.12, 0.72))
    c.add("Body", lens_bmesh(centre, (a, b, n), (0.98, 0.92, 0.22), 18, back=1.6), "body", sharp=80, core=True)
    c.add("ShellInner", lens_bmesh(centre + n * 0.08, (a, b, n), (0.82, 0.76, 0.06), 18, back=0.3), "shellin", sharp=80)
    c.add("Rim", torus_bmesh(tuple(centre + n * 0.06), (a, b, n), 0.92, 0.06, segs=24, tube=5), "body", sharp=80)
    # the antenna from the dish centre, with a round tip
    tip = centre + n * 0.95
    c.add("Mast", tube_bmesh([tuple(centre + n * 0.05), tuple(centre + n * 0.55), tuple(tip)], [0.07, 0.06, 0.05], segs=5), "mast", sharp=80)
    c.blob("MastTip", tuple(tip + n * 0.05), (0.13, 0.13, 0.13), "glow", material="Neon", segs=6, rings=4, core=False)

    # claws: an upper arm and a two-part pincer each side, held up in front
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.add("Arm" + tag, tube_bmesh([(0.50, side * 0.60, -0.30), (0.90, side * 0.95, -0.22), (1.22, side * 1.05, -0.05)], [0.11, 0.10, 0.09], segs=6), "claw", sharp=80)
        c.blob("Claw" + tag, (1.40, side * 1.08, 0.04), (0.30, 0.18, 0.20), "claw", segs=10, rings=6)
        c.blob("Pincer" + tag, (1.60, side * 1.08, 0.20), (0.20, 0.10, 0.08), "claw", segs=8, rings=4, axes=(X, Y, Z))
    # three legs each side
    for i, x in enumerate((0.30, -0.10, -0.50)):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            path = [(x, side * 0.55, -0.25), (x - 0.10, side * 0.95, -0.20), (x - 0.22, side * 1.10, -0.62)]
            c.add("Leg%d%s" % (i + 1, tag), tube_bmesh(path, [0.08, 0.07, 0.05], segs=5), "leg", sharp=80)

    c.face(c.surf_ray, (0.62, 0.02), (0.22, 0.24, 0.10), (0.15, 0.17, 0.05), cheek=(0.42, -0.20), mouth=[(0.92, -0.20), (0.84, -0.26), (0.74, -0.27), (0.66, -0.23)])

    # Stage 2: two small solar panels on the shell rim
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        p = centre + a * (side * 0.90)
        c.add("Panel" + tag, lens_bmesh(p + a * side * 0.35, (a, b, n), (0.42, 0.30, 0.04), 4, back=1.0), "panel", stage=2, sharp=80)
        c.add("PanelArm" + tag, tube_bmesh([tuple(p - a * side * 0.10), tuple(p + a * side * 0.10)], [0.05, 0.05], segs=5), "mast", stage=2, sharp=80)

    # Stage 3: the dish rim lights up
    c.add("Glow", torus_bmesh(tuple(centre + n * 0.07), (a, b, n), 0.92, 0.085, segs=24, tube=5), "glow", stage=3, material="Neon", sharp=80)
