"""Sky Skipper (Uncommon, Low Sky, Skittish): "Darts away the moment it notices you."

A golden dart: needle-nosed bullet body, a big orange chevron tail like an arrow's fletching
and two long swept glide wings. Stage 2: a blunt nose spike and a low back blade. Stage 3: Neon
speed chevrons.
"""

from kit import C, MID_PLANE, Profile, tube_bmesh

ID = "SkySkipper"
RARITY = "Uncommon"
ROOT_X = -0.1

COLORS = {
    "body": (250, 202, 108),  # config 255,210,122, one step deeper
    "belly": (255, 241, 206),
    "fin": (232, 152, 86),
    "mouth": (176, 104, 40),
    "glow": (255, 204, 84),
}

P = dict(
    body_keys=[
        (-1.50, 0.06, 0.06, 0.06), (-1.30, 0.20, 0.18, 0.20), (-0.90, 0.36, 0.32, 0.36), (-0.30, 0.50, 0.44, 0.50),
        (0.30, 0.57, 0.49, 0.55), (0.90, 0.57, 0.48, 0.51), (1.40, 0.47, 0.40, 0.41), (1.80, 0.31, 0.27, 0.26),
        (2.10, 0.16, 0.14, 0.13), (2.30, 0.03, 0.03, 0.03),
    ],
    belly_keys=[(-1.52, 0.0), (-0.80, -0.12), (0.30, -0.20), (1.20, -0.16), (1.90, -0.06), (2.32, 0.0)],
    ring_xs=[2.20, 2.00, 1.75, 1.45, 1.10, 0.70, 0.30, -0.10, -0.50, -0.85, -1.15, -1.38],
    eye=(1.20, 0.14),
    eye_r=(0.212, 0.228, 0.100),
    pupil_r=(0.140, 0.154, 0.048),  # smallish pupils: wide awake and ready to bolt
    cheek=(0.86, -0.13),
    mouth=[(2.02, -0.045), (1.93, -0.075), (1.83, -0.070), (1.75, -0.040)],
    nose_spike=([(2.08, 0, 0.0), (2.40, 0, 0.02), (2.76, 0, 0.04)], [0.14, 0.09, 0.04]),
)

# the chevron tail: an arrow's fletching, open to the back
TAIL = [
    (-1.20, 0.14, C), (-1.60, 0.40), (-2.05, 0.82), (-2.50, 1.10, C), (-2.30, 0.60), (-2.00, 0.22), (-1.85, 0.00, C),
    (-2.00, -0.22), (-2.30, -0.60), (-2.50, -1.10, C), (-2.05, -0.82), (-1.60, -0.40), (-1.20, -0.14, C),
]
_A, _B, _U, _L = (-1.35, 0.0), (-1.65, 0.0), (-2.20, 0.72), (-2.20, -0.72)
TAIL_SPINE = [_A, _B, _U, _B, _L]
# a long glide wing, swept back like the tail: the dart is a sky creature, not a swordfish
WING = [
    (0.00, -0.35, C), (0.06, 0.00), (-0.02, 0.45), (-0.30, 0.95), (-0.80, 1.40), (-1.45, 1.72, C), (-1.20, 1.15),
    (-0.95, 0.55), (-0.78, 0.00), (-0.72, -0.35, C),
]
WING_SPINE = [(-0.36, -0.15), (-0.45, 0.45), (-0.85, 1.15)]
BLADE = [(0.30, 0.30, C), (0.26, 0.56), (0.04, 0.76), (-0.36, 0.88), (-0.52, 0.80), (-0.44, 0.56), (-0.46, 0.30, C)]
BLADE_SPINE = [(-0.06, 0.42), (-0.20, 0.68)]
# Stage 3 speed marks: a thin spine through the tail notch with two chevrons on it, one piece
TRAIL = [
    (-1.30, 0.07, C), (-2.50, 0.07, C), (-2.96, 0.62, C), (-3.30, 0.62, C), (-2.96, 0.07, C), (-3.24, 0.07, C),
    (-3.58, 0.44, C), (-3.88, 0.44, C), (-3.58, 0.0, C),
    (-3.88, -0.44, C), (-3.58, -0.44, C), (-3.24, -0.07, C), (-2.96, -0.07, C), (-3.30, -0.62, C), (-2.96, -0.62, C),
    (-2.50, -0.07, C), (-1.30, -0.07, C),
]
TRAIL_SPINE = [(-1.40, 0.0), (-2.74, 0.0), (-3.42, 0.0)]


def build(c):
    prof = Profile(P["body_keys"], nose=(2.32, 0.0), tail=(-1.52, 0.0), pow_top=0.96, pow_bot=0.84, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    c.fin("Tail", TAIL, TAIL_SPINE, mid=0.20, tip=0.12)
    c.fin_pair("Wing", WING, WING_SPINE, (0.45, -0.47, 0.00), 32.0, mid=0.19, tip=0.11, bend=-0.10, cup=0.06)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.105, 0.070, 0.040))

    # Stage 2: a needle nose and a swept blade on the back
    path, radii = P["nose_spike"]
    c.add("NoseHorn", tube_bmesh(path, radii, segs=6), "fin", stage=2, sharp=80)
    c.fin("CrestBlade", BLADE, BLADE_SPINE, stage=2, mid=0.17, tip=0.11)

    # Stage 3: Neon speed marks trailing through the tail notch
    c.fin("Glow", TRAIL, TRAIL_SPINE, MID_PLANE, color="glow", stage=3, material="Neon", mid=0.13, tip=0.11, smooth=False)
