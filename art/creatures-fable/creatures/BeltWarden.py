"""Belt Warden (Epic, Asteroid Belt, Heavy): "An ancient rocky guardian that keeps the asteroids in line."

A big, calm turtle-like guardian: a slate-blue dome shell covered in fitted asteroid plates with
purple crystal studs in the seams, a round wise head with a stern little brow, a pale beak-like
muzzle and four broad flippers. Slate-blue so it reads as a creature, not a rock.
Stage 2: purple crystal spires rise from the shell. Stage 3: the crystals glow (Neon).
"""

from math import cos, radians, sin

from mathutils import Vector

from kit import C, tube_bmesh

ID = "BeltWarden"
RARITY = "Epic"
ROOT_X = -0.2

COLORS = {
    "body": (130, 140, 165),  # config 130,140,165
    "belly": (196, 202, 220),
    "shell": (104, 114, 142),
    "plate": (148, 158, 186),
    "plate2": (122, 132, 160),
    "crystal": (186, 120, 250),  # purple crystal seams
    "fin": (110, 122, 150),
    "mouth": (52, 58, 86),
    "cheek": (230, 160, 200),
    "glow": (214, 160, 255),
}

FLIPPER = [
    (0.00, -0.30, C), (0.14, 0.00), (0.16, 0.50), (-0.06, 0.96), (-0.44, 1.20), (-0.80, 1.06), (-0.80, 0.56),
    (-0.64, 0.00), (-0.56, -0.30, C),
]
FLIPPER_SPINE = [(-0.28, -0.1), (-0.34, 0.70)]
BACK = [(q[0] * 0.70, q[1] * 0.70) + tuple(q[2:]) for q in FLIPPER]
BACK_SPINE = [(u * 0.70, v * 0.70) for (u, v) in FLIPPER_SPINE]

SHELL_C = Vector((-0.30, 0.0, 0.10))
SHELL_R = (1.36, 1.14, 0.96)
# plates on the shell: (azimuth deg, elevation deg, size, colour)
PLATES = [(0, 70, 0.46, "plate"), (60, 40, 0.40, "plate2"), (130, 42, 0.42, "plate"), (180, 50, 0.40, "plate2"),
          (230, 42, 0.42, "plate"), (300, 40, 0.40, "plate2"), (0, 30, 0.38, "plate2"), (180, 18, 0.34, "plate"),
          (255, 12, 0.40, "plate"), (300, 10, 0.36, "plate2"), (205, 14, 0.36, "plate2"), (75, 12, 0.38, "plate"), (120, 12, 0.36, "plate2")]
STUDS = [(30, 56), (95, 48), (155, 52), (205, 52), (265, 48), (330, 56)]


def shell_point(az, el, lift=0.0):
    a, e = radians(az), radians(el)
    d = Vector((cos(e) * cos(a), cos(e) * sin(a), sin(e)))
    p = SHELL_C + Vector((d.x * SHELL_R[0], d.y * SHELL_R[1], d.z * SHELL_R[2]))
    n = Vector((d.x / SHELL_R[0], d.y / SHELL_R[1], d.z / SHELL_R[2])).normalized()
    return p + n * lift, n


def axes_for(n):
    a = n.cross(Vector((0, 0, 1)))
    if a.length < 1e-3:
        a = Vector((1, 0, 0))
    a.normalize()
    return a, n.cross(a).normalized(), n


def build(c):
    c.blob("Body", tuple(SHELL_C), SHELL_R, "shell", segs=14, rings=8)
    c.blob("Belly", (-0.20, 0.0, -0.46), (1.24, 1.00, 0.46), "belly", segs=12, rings=5)
    c.blob("Head", (1.28, 0.0, 0.10), (0.62, 0.56, 0.56), "body", segs=12, rings=7)
    c.blob("Muzzle", (1.70, 0.0, -0.06), (0.30, 0.38, 0.26), "belly", segs=9, rings=5)
    # fitted asteroid plates on the shell (faceted, few segments)
    for i, (az, el, s, col) in enumerate(PLATES):
        p, n = shell_point(az, el, 0.02)
        c.blob("Plate%d" % (i + 1), tuple(p), (s, s * 0.9, s * 0.30), col, segs=6, rings=3, core=False, axes=axes_for(n))
    # purple crystal studs in the seams
    for i, (az, el) in enumerate(STUDS):
        p, n = shell_point(az, el, -0.06)
        c.add("Stud%d" % (i + 1), tube_bmesh([tuple(p), tuple(p + n * 0.30)], [0.10, 0.02], segs=4), "crystal", sharp=20)
    # four broad flippers (they paddle slowly: "Flipper")
    c.fin_pair("Flipper", FLIPPER, FLIPPER_SPINE, (0.50, -0.90, -0.36), 22.0, sweep=40.0, mid=0.18, tip=0.12)
    c.fin_pair("FlipperBack", BACK, BACK_SPINE, (-1.10, -0.80, -0.36), 22.0, sweep=60.0, mid=0.16, tip=0.11)

    c.face(c.surf_ray, (1.46, 0.28), (0.20, 0.22, 0.10), (0.14, 0.16, 0.05), cheek=(1.30, -0.02), brow=(-14.0, 0.02),
           mouth=[(1.96, -0.12), (1.88, -0.16), (1.78, -0.16), (1.70, -0.13)], mouth_kw=dict(half=0.03, out=0.016))

    # Stage 2: purple crystal spires rise from the shell
    SPIRES = [(0, 86, 0.70, 0.20), (110, 64, 0.54, 0.16), (250, 64, 0.54, 0.16)]
    for i, (az, el, h, r) in enumerate(SPIRES):
        p, n = shell_point(az, el, -0.08)
        tip = p + (n + Vector((-0.2, 0, 0))).normalized() * h
        c.add("Spire%d" % (i + 1), tube_bmesh([tuple(p), tuple((p + tip) / 2), tuple(tip)], [r, r * 0.86, r * 0.16], segs=5), "crystal", stage=2, sharp=20)

    # Stage 3: the crystal spires glow from inside
    for i, (az, el, h, r) in enumerate(SPIRES):
        p, n = shell_point(az, el, -0.08)
        tip = p + (n + Vector((-0.2, 0, 0))).normalized() * (h + 0.12)
        c.add("Glow%d" % (i + 1), tube_bmesh([tuple(p), tuple((p + tip) / 2), tuple(tip)], [r * 0.7, r * 0.6, r * 0.1], segs=5), "glow", stage=3, material="Neon", sharp=20)
