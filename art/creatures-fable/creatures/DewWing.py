"""Dew Wing (Uncommon, Low Sky, Drifter): "Its wings collect morning dew."

A damselfly: big head, slim curved body with a dew drop at the tail tip, and two tall aqua
leaf wings held up over its back. Stage 2: big dew beads along the back and a swept lower wing
pair. Stage 3: the tail drop becomes a Neon teardrop that sheds two glowing droplets.
"""

from kit import C, Profile, tube_bmesh

ID = "DewWing"
RARITY = "Uncommon"
ROOT_X = 0.3

COLORS = {
    "body": (158, 226, 194),  # config 189,240,214, deeper so it holds against the sky
    "belly": (232, 250, 236),
    "wing": (122, 204, 210),  # aqua: one value step from the body and from cloud white
    "fin": (86, 172, 150),
    "dew": (140, 204, 246),
    "mouth": (62, 140, 116),
    "glow": (112, 226, 242),
}

P = dict(
    # head bulge, a neck, the thorax, then a thin abdomen
    body_keys=[
        (-2.00, 0.05, 0.05, 0.05), (-1.90, 0.14, 0.14, 0.14), (-1.50, 0.20, 0.20, 0.20), (-0.90, 0.24, 0.24, 0.24),
        (-0.30, 0.30, 0.30, 0.30), (0.20, 0.42, 0.40, 0.42), (0.60, 0.50, 0.46, 0.50), (1.00, 0.48, 0.44, 0.48),
        (1.25, 0.44, 0.42, 0.46), (1.50, 0.56, 0.52, 0.58), (1.80, 0.58, 0.54, 0.60), (2.05, 0.44, 0.42, 0.46),
        (2.20, 0.24, 0.22, 0.25), (2.27, 0.04, 0.04, 0.04),
    ],
    zc_keys=[(-2.02, 0.36), (-1.20, 0.08), (-0.30, 0.0), (2.28, 0.0)],  # the tail curls up
    belly_keys=[(-2.02, 0.30), (-1.20, 0.00), (-0.30, -0.10), (0.60, -0.16), (1.25, -0.12), (1.80, -0.20), (2.20, -0.08), (2.28, 0.0)],
    ring_xs=[2.22, 2.10, 1.90, 1.65, 1.42, 1.25, 1.05, 0.75, 0.40, 0.05, -0.30, -0.70, -1.10, -1.50, -1.80, -1.94],
    eye=(1.76, 0.14),
    eye_r=(0.235, 0.250, 0.110),
    pupil_r=(0.150, 0.165, 0.050),
    cheek=(1.48, -0.20),
    mouth=[(2.20, -0.10), (2.11, -0.14), (2.01, -0.135), (1.93, -0.10)],
    drop=((-2.16, 0, 0.44), (0.34, 0.30, 0.30)),
    beads=[(0.50, 0.50, 0.24), (-0.02, 0.38, 0.21), (-0.52, 0.34, 0.18), (-1.00, 0.36, 0.15)],  # x, z, radius
    # Stage 3: a Neon teardrop around the tail drop (a lathe along the tail) and two shed droplets
    teardrop=([(-1.78, 0, 0.38), (-2.02, 0, 0.43), (-2.30, 0, 0.47), (-2.62, 0, 0.52), (-2.92, 0, 0.57)], [0.20, 0.46, 0.48, 0.30, 0.10]),
    shed=[([(-2.95, 0, 0.58), (-3.20, 0, 0.62), (-3.48, 0, 0.67)], [0.12, 0.27, 0.09]), ([(-3.50, 0, 0.67), (-3.72, 0, 0.71), (-3.94, 0, 0.75)], [0.08, 0.18, 0.06])],
)

# leaf wing: (chord u, span v), v < 0 inside the body
WING = [
    (0.00, -0.30, C), (0.08, 0.00), (0.20, 0.60), (0.15, 1.30), (-0.10, 1.90), (-0.45, 2.20), (-0.75, 2.00),
    (-0.85, 1.40), (-0.70, 0.70), (-0.50, 0.10), (-0.45, -0.30, C),
]
WING_SPINE = [(-0.22, -0.1), (-0.25, 0.7), (-0.35, 1.5)]
HIND = [(q[0] * 0.80, q[1] * 0.80) + tuple(q[2:]) for q in WING]
HIND_SPINE = [(u * 0.80, v * 0.80) for (u, v) in WING_SPINE]


def build(c):
    prof = Profile(P["body_keys"], nose=(2.28, 0.0), tail=(-2.02, 0.0), pow_top=1.0, pow_bot=0.94, belly_keys=P["belly_keys"], zc_keys=P["zc_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    centre, radii = P["drop"]
    c.blob("DewDrop", centre, radii, "dew", segs=10, rings=6)
    # wings held up over the back: seen from the side they stand above the body as two leaves
    c.fin_pair("Wing", WING, WING_SPINE, (0.80, -0.26, 0.30), -52.0, sweep=22.0, color="wing", mid=0.13, tip=0.09, bend=0.10)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        path = [(1.78, side * 0.12, 0.24), (1.90, side * 0.18, 0.52), (2.06, side * 0.24, 0.86), (2.30, side * 0.28, 1.06)]
        c.add("Antenna" + tag, tube_bmesh(path, [0.05, 0.05, 0.042, 0.05], segs=5), "fin", sharp=80)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.105, 0.070, 0.040))

    # Stage 2: big dew beads along the back (a new kind of element) and a lower wing pair, the
    # same leaf, swept far back so it trails along the tail instead of hanging like a leg
    for i, (x, z, r) in enumerate(P["beads"]):
        c.blob("Dew%d" % (i + 1), (x, 0, z), (r, r, r), "dew", stage=2, segs=8, rings=5, core=False)
    c.fin_pair("WingHind", HIND, HIND_SPINE, (0.50, -0.30, 0.12), 26.0, sweep=58.0, color="wing", stage=2, mid=0.13, tip=0.09, bend=-0.06)

    # Stage 3: the tail drop becomes a Neon teardrop that sheds two glowing droplets
    path, radii = P["teardrop"]
    c.add("Glow", tube_bmesh(path, radii, segs=10), "glow", stage=3, material="Neon", sharp=80, core=True)
    for i, (path, radii) in enumerate(P["shed"]):
        c.add("GlowDrop%d" % (i + 1), tube_bmesh(path, radii, segs=8), "glow", stage=3, material="Neon", sharp=80)
