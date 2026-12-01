"""Nimbus Wink (Rare, Low Sky, Mimic): "Pretends to be a harmless cloud until you get too close."

A round pink cloud with a curled tail and two small fins. The right eye (the camera side in flight) is open and
the left one is shut in a wink. Stage 2: two curved horns and a dark storm
base. Stage 3: one big Neon lightning bolt out of its rear.
"""

from math import cos, radians, sin

from kit import C, MID_PLANE, X, Z, Profile, Vector, ribbon_shape, tube_bmesh

ID = "NimbusWink"
RARITY = "Rare"
ROOT_X = -0.2

COLORS = {
    "body": (255, 150, 184),  # config 255,142,178
    "puff": (250, 212, 232),  # pale pink-lilac: the cloud it pretends to be
    "belly": (255, 194, 214),
    "tip": (255, 226, 120),
    "fin": (232, 100, 148),
    "storm": (214, 98, 150),
    "mouth": (166, 56, 102),
    "cheek": (255, 112, 140),
    "glow": (255, 206, 60),
}

P = dict(
    body_keys=[
        (-1.30, 0.05, 0.05, 0.05), (-1.20, 0.36, 0.30, 0.36), (-0.90, 0.70, 0.56, 0.70), (-0.40, 0.98, 0.74, 0.98),
        (0.20, 1.08, 0.80, 1.06), (0.80, 1.00, 0.76, 0.98), (1.20, 0.80, 0.64, 0.78), (1.45, 0.52, 0.44, 0.50),
        (1.56, 0.28, 0.24, 0.27), (1.60, 0.04, 0.04, 0.04),
    ],
    belly_keys=[(-1.32, 0.0), (-0.80, -0.20), (0.20, -0.28), (1.10, -0.20), (1.50, -0.06), (1.62, 0.0)],
    ring_xs=[1.56, 1.45, 1.20, 0.85, 0.45, 0.05, -0.40, -0.80, -1.08, -1.24],
    puffs=[
        ("PuffTop", (0.05, 0, 0.98), (0.82, 0.78, 0.60), 12, 7),
        ("PuffBack", (-0.78, 0, 0.70), (0.68, 0.64, 0.52), 12, 7),
        ("PuffFront", (0.66, 0, 0.98), (0.54, 0.54, 0.40), 10, 6),
        ("PuffSideR", (-0.25, -0.72, 0.24), (0.62, 0.46, 0.46), 10, 6),
        ("PuffSideL", (-0.25, 0.72, 0.24), (0.62, 0.46, 0.46), 10, 6),
        ("PuffFlankR", (-0.92, -0.52, -0.16), (0.50, 0.40, 0.40), 8, 5),  # puffs down the flank and the rear:
        ("PuffFlankL", (-0.92, 0.52, -0.16), (0.50, 0.40, 0.40), 8, 5),  # the cloud disguise
        ("PuffRump", (-1.16, 0, 0.18), (0.50, 0.50, 0.42), 8, 5),
    ],
    eye=(0.98, 0.20),
    eye_r=(0.240, 0.255, 0.110),
    pupil_r=(0.170, 0.186, 0.050),
    cheek=(0.94, -0.16),
    mouth=[(1.54, -0.04), (1.46, -0.12), (1.34, -0.16), (1.22, -0.12)],
    storm=[("PuffStorm1", (-0.60, 0, -0.56), (0.52, 0.50, 0.36)), ("PuffStorm2", (0.20, 0, -0.66), (0.60, 0.56, 0.38)), ("PuffStorm3", (0.92, 0, -0.52), (0.46, 0.44, 0.32))],
)

# the curled tail: centre line (x, z, half width)
CURL = [
    (-1.10, 0.05, 0.20), (-1.75, 0.10, 0.20), (-2.30, 0.40, 0.19), (-2.55, 0.95, 0.17), (-2.30, 1.45, 0.15),
    (-1.80, 1.50, 0.13), (-1.55, 1.15, 0.10), (-1.75, 0.88, 0.06),
]
FLIPPER = [
    (0.00, -0.30, C), (0.08, 0.00), (0.06, 0.35), (-0.14, 0.62), (-0.44, 0.74), (-0.70, 0.60), (-0.66, 0.28),
    (-0.56, 0.00), (-0.50, -0.30, C),
]
FLIPPER_SPINE = [(-0.25, -0.1), (-0.32, 0.38)]
BOLT = [(0.35, -0.60, C), (0.05, -1.15, C), (0.30, -1.15, C), (0.00, -1.75, C), (0.62, -0.98, C), (0.38, -0.98, C), (0.62, -0.60, C)]


def bolt(at, size, turn):
    """The bolt, scaled, turned `turn` degrees and hung by the middle of its top edge at `at`."""
    a = radians(turn)
    out = []
    for (x, z, _) in BOLT:
        dx, dz = (x - 0.48) * size, (z + 0.60) * size
        out.append((at[0] + dx * cos(a) - dz * sin(a), at[1] + dx * sin(a) + dz * cos(a), C))
    return out


def build(c):
    prof = Profile(P["body_keys"], nose=(1.62, 0.0), tail=(-1.32, 0.0), pow_top=1.0, pow_bot=0.72, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    for name, centre, radii, segs, rings in P["puffs"]:
        c.blob(name, centre, radii, "puff", segs=segs, rings=rings)
    x0 = CURL[0][0]
    outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in CURL], spine_step=1)
    c.blob("CurlTip", (CURL[-1][0] - 0.02, 0, CURL[-1][1] - 0.02), (0.17, 0.17, 0.17), "tip", segs=8, rings=5, core=False)  # the Rare accent
    # static on purpose: a curl hinges far above its root, so a swaying one would pull out of the body
    c.fin("CurlTail", outline, spine, (Vector((x0, 0, 0)), X, Z), mid=0.26, tip=0.12, smooth=False)
    c.fin_pair("Flipper", FLIPPER, FLIPPER_SPINE, (0.45, -0.94, -0.16), 24.0, sweep=40.0, mid=0.20, tip=0.13)
    # the wink: the open eye is on the right, the camera side in flight; the far eye is shut
    c.face(c.surf_ray, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], closed=(1.0,),
           cheek_r=(0.15, 0.10, 0.045), mouth_kw=dict(half=0.026, out=0.016))

    # Stage 2: it shows its storm side: two small horns and a dark base
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        path = [(0.50, side * 0.30, 1.10), (0.66, side * 0.44, 1.60), (0.96, side * 0.52, 2.02), (1.30, side * 0.52, 2.14)]
        c.add("Horn" + tag, tube_bmesh(path, [0.24, 0.19, 0.12, 0.04], segs=7), "fin", stage=2, sharp=80)
    for name, centre, radii in P["storm"]:
        c.blob(name, centre, radii, "storm", stage=2, segs=8, rings=5)

    # Stage 3: one big Neon bolt strikes out of its rear, slanting back (one bolt, not two side by
    # side under the belly: two read as legs)
    outline = bolt((-0.55, -0.42), 1.45, -27.0)
    mid = ((outline[1][0] + outline[5][0]) / 2, (outline[1][1] + outline[5][1]) / 2)
    c.fin("Glow", outline, [(-0.60, -0.62), mid], MID_PLANE, color="glow", stage=3, material="Neon", mid=0.18, tip=0.13, smooth=False)
