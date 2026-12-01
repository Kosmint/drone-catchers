"""Frost Drifter (Epic, Edge of Space, Heavy): "Slow, cold, and incredibly heavy."

An ice jellyfish: a wide, heavy dome bell with a glowing Neon rim, a pale underside, a cluster
of ice crystals on top and four thick tentacles. Stage 2: an icicle fringe hangs from the rim
and the crown gets more crystals. Stage 3: a great ice crystal grows out of the crown around a
Neon core.
"""

from math import cos, radians, sin

from kit import X, Y, Z, round_path, torus_bmesh, tube_bmesh

ID = "FrostDrifter"
RARITY = "Epic"
ROOT_X = 0.0
ROOT_Z = 0.3

COLORS = {
    "body": (196, 226, 252),  # config 207,234,255, one step deeper
    "belly": (214, 234, 252),
    "fin": (116, 168, 232),
    "crystal": (176, 222, 250),
    "mouth": (70, 118, 190),
    "frost": (120, 236, 255),
    "glow": (150, 246, 255),
}

P = dict(
    # the bell is a lathe: heights down its axis and the radius at each (wide and flat: it is heavy)
    bell=([1.05, 0.92, 0.66, 0.32, 0.02, -0.12], [0.42, 1.05, 1.48, 1.70, 1.68, 1.34]),
    under=([0.00, -0.20, -0.40, -0.52], [1.38, 1.25, 0.88, 0.38]),
    rim=((0, 0, 0.06), 1.70, 0.11),  # the Neon rim: the Epic detail
    eye=(1.02, 0.46),
    eye_r=(0.240, 0.255, 0.110),
    pupil_r=(0.168, 0.184, 0.052),
    cheek=(0.70, 0.22),
    mouth=[(1.48, 0.30), (1.40, 0.23), (1.28, 0.22), (1.18, 0.27)],
    crystals=[((0.05, 0, 0.84), (0.10, 0, 1.80), 0.34), ((-0.42, 0.10, 0.80), (-0.82, 0.16, 1.44), 0.26), ((0.50, -0.10, 0.80), (0.86, -0.16, 1.36), 0.24)],
    crystals2=[((-0.10, -0.36, 0.80), (-0.34, -0.66, 1.30), 0.22), ((0.18, 0.38, 0.80), (0.40, 0.70, 1.24), 0.20)],
    tendrils=[(0.95, -0.38), (0.26, 0.58), (-0.38, -0.58), (-0.95, 0.26)],  # x, y under the bell
    icicles=(20, 80, 140, 200, 260, 320),  # angle of each round the rim
    big=[((0.02, 0, 1.10), (0.16, 0, 2.90), 0.44), ((-0.30, 0, 1.00), (-0.90, 0, 2.20), 0.30), ((0.40, 0, 1.00), (0.98, 0, 2.06), 0.28)],
    core=((0.06, 0, 1.40), (0.20, 0, 3.24), 0.24),
)


def crystal(base, tip, r):
    mid = tuple((a + b) / 2 for a, b in zip(base, tip))
    return tube_bmesh([base, mid, tip], [r, r * 0.86, r * 0.16], segs=5)


def build(c):
    heights, radii = P["bell"]
    c.add("Body", tube_bmesh([(0, 0, z) for z in heights], radii, segs=14), "body", core=True, sharp=50)
    heights, radii = P["under"]
    c.add("Belly", tube_bmesh([(0, 0, z) for z in heights], radii, segs=14), "belly", core=True, sharp=50)
    centre, big_r, small_r = P["rim"]
    c.add("FrostRim", torus_bmesh(centre, (X, Y, Z), big_r, small_r, segs=18, tube=5), "frost", material="Neon", sharp=80)
    for i, (base, tip, r) in enumerate(P["crystals"]):
        c.add("CrestCrystal%d" % (i + 1), crystal(base, tip, r), "crystal", sharp=20)
    for i, (x, y) in enumerate(P["tendrils"]):
        path = round_path([(x, y, -0.22), (x + 0.14, y, -0.90), (x - 0.14, y, -1.60), (x + 0.10, y, -2.25), (x, y, -2.75)])
        thick = [0.21 - 0.15 * k / (len(path) - 1) for k in range(len(path))]
        c.add("Tendril%d" % (i + 1), tube_bmesh(path, thick, segs=6), "fin", sharp=80)
    c.face(c.surf_ray, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.13, 0.085, 0.045))

    # Stage 2: an icicle fringe hangs from the rim, and two more crystals join the crown
    for i, ang in enumerate(P["icicles"]):
        a = radians(ang)
        x, y = 1.50 * cos(a), 1.50 * sin(a)
        c.add("Icicle%d" % (i + 1), tube_bmesh([(x, y, 0.06), (x * 1.03, y * 1.03, -0.42), (x * 1.05, y * 1.05, -0.92)], [0.20, 0.13, 0.03], segs=5), "crystal", stage=2, sharp=20)
    for i, (base, tip, r) in enumerate(P["crystals2"]):
        c.add("CrestCrystal%d" % (i + 4), crystal(base, tip, r), "crystal", stage=2, sharp=20)

    # Stage 3: a great ice crystal grows out of the crown, around a Neon core that shows at its tip
    for i, (base, tip, r) in enumerate(P["big"]):
        c.add("CrestIce%d" % (i + 1), crystal(base, tip, r), "crystal", stage=3, sharp=20)
    base, tip, r = P["core"]
    c.add("Glow", crystal(base, tip, r), "glow", stage=3, material="Neon", sharp=20)
