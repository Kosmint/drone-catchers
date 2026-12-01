"""Chime Lark (Common, Low Sky, Caller): "Sings a bright sky chime that calls its friends over."

A round lavender songbird with a cone beak, a fan tail and a golden bell hanging from a head
stalk. Stage 2: two long lyre plumes. Stage 3: Neon chime waves ring out of the bell, and a
small golden crown.
"""

from kit import C, Z, Profile, Vector, join_bmesh, ribbon_shape, round_path, scallops, tube_bmesh

ID = "ChimeLark"
RARITY = "Common"
ROOT_X = 0.0

COLORS = {
    "body": (174, 165, 253),  # config 176,168,255
    "belly": (234, 228, 255),
    "fin": (118, 104, 212),
    "beak": (255, 168, 82),
    "bell": (255, 206, 96),
    "plume": (190, 178, 250),
    "mouth": (96, 84, 176),
    "glow": (255, 214, 110),
}

P = dict(
    body_keys=[
        (-1.25, 0.05, 0.05, 0.05), (-1.15, 0.30, 0.28, 0.30), (-0.95, 0.55, 0.52, 0.55), (-0.60, 0.86, 0.80, 0.84),
        (-0.10, 1.05, 0.98, 1.00), (0.40, 1.08, 1.00, 1.02), (0.85, 0.95, 0.88, 0.90), (1.15, 0.74, 0.68, 0.70),
        (1.33, 0.50, 0.45, 0.47), (1.43, 0.28, 0.25, 0.26), (1.48, 0.04, 0.04, 0.04),
    ],
    belly_keys=[(-1.27, -0.20), (-0.80, -0.45), (0.00, -0.50), (0.80, -0.34), (1.30, -0.06), (1.48, 0.05)],
    ring_xs=[1.44, 1.36, 1.20, 0.95, 0.62, 0.25, -0.15, -0.50, -0.80, -1.02, -1.18],
    eye=(0.92, 0.30),
    eye_r=(0.250, 0.268, 0.110),
    pupil_r=(0.176, 0.192, 0.052),
    cheek=(0.66, -0.10),
    beak=([(1.28, 0, 0.02), (1.62, 0, -0.02), (1.96, 0, -0.07)], [0.24, 0.14, 0.03]),
    stalk=([(0.62, 0, 0.92), (0.74, 0, 1.36), (1.00, 0, 1.70), (1.36, 0, 1.86), (1.66, 0, 1.78), (1.72, 0, 1.60)], [0.125, 0.105, 0.088, 0.072, 0.060, 0.050]),
    # the bell is a lathe: points down its axis and the radius at each
    bell=([(1.72, 0, 1.72), (1.72, 0, 1.60), (1.72, 0, 1.42), (1.72, 0, 1.26), (1.72, 0, 1.17), (1.72, 0, 1.14)], [0.07, 0.20, 0.26, 0.29, 0.38, 0.12]),
    clapper=((1.72, 0, 1.08), (0.10, 0.10, 0.10)),
    # Stage 3 chime waves: two curves that start at the bell's rim and fan out in front of it
    waves=[
        [(2.06, 0, 1.17), (2.17, 0, 1.30), (2.18, 0, 1.46), (2.10, 0, 1.61), (1.97, 0, 1.71)],
        [(2.08, 0, 1.13), (2.34, 0, 1.21), (2.47, 0, 1.43), (2.44, 0, 1.68), (2.28, 0, 1.87)],
    ],
)

WING = (
    [(0.00, -0.30, C), (0.12, 0.00), (0.15, 0.40), (-0.05, 0.85), (-0.40, 1.15)]
    + scallops([(-0.85, 1.22), (-0.97, 0.76), (-0.86, 0.32), (-0.60, 0.00)], 0.06)
    + [(-0.55, -0.30, C)]
)
WING_SPINE = [(-0.25, -0.1), (-0.35, 0.45), (-0.55, 0.9)]
TAIL = (
    [(-0.90, 0.35, C), (-1.40, 0.72)]
    + scallops([(-2.00, 1.15), (-2.30, 0.62), (-2.20, 0.08)], 0.07)
    + [(-1.50, -0.05), (-0.90, -0.15, C)]
)
TAIL_SPINE = [(-1.20, 0.15), (-1.80, 0.50)]
CROWN = [(0.50, 0.80, C), (0.46, 1.12), (0.30, 1.42, C), (0.22, 1.16), (0.02, 1.36, C), (-0.02, 1.08), (-0.26, 1.20, C), (-0.20, 0.90), (-0.22, 0.70, C)]
CROWN_SPINE = [(0.14, 0.90), (0.12, 1.10)]
# Stage 2 lyre plumes: centre line (x, z, half width); the far one curls up, the near one down
PLUME_UP = [(-0.90, -0.10, 0.08), (-1.60, -0.20, 0.15), (-2.40, -0.24, 0.19), (-3.10, -0.10, 0.19), (-3.65, 0.22, 0.15), (-4.00, 0.62, 0.08)]
PLUME_DOWN = [(-0.90, -0.16, 0.08), (-1.50, -0.44, 0.15), (-2.15, -0.78, 0.19), (-2.80, -1.02, 0.19), (-3.35, -1.08, 0.15), (-3.80, -0.94, 0.08)]


def build(c):
    prof = Profile(P["body_keys"], nose=(1.48, 0.05), tail=(-1.27, 0.0), pow_top=1.0, pow_bot=0.92, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=9, belly_segs=7)
    path, radii = P["beak"]
    c.add("Beak", tube_bmesh(path, radii, segs=8, squash=0.9), "beak", sharp=60)
    c.fin_pair("Wing", WING, WING_SPINE, (0.35, -0.90, 0.12), 42.0, sweep=8.0, mid=0.20, tip=0.11, bend=-0.08)
    c.fin("TailFan", TAIL, TAIL_SPINE, mid=0.20, tip=0.11)
    path, radii = P["stalk"]
    c.add("CrestStalk", tube_bmesh(path, radii, segs=6), "fin", sharp=80)
    path, radii = P["bell"]
    c.add("CrestBell", tube_bmesh(path, radii, segs=10), "bell", sharp=50)
    centre, radii = P["clapper"]
    c.blob("CrestClapper", centre, radii, "beak", segs=6, rings=4, core=False)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"])

    # Stage 2: two long lyre plumes from the tail base
    for keys, side, tag in ((PLUME_UP, 1.0, "L"), (PLUME_DOWN, -1.0, "R")):
        x0 = keys[0][0]
        frame = (Vector((x0, side * 0.10, 0.0)), Vector((0.985, -side * 0.17, 0)), Z)
        outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in keys], spine_step=1)
        c.fin("RibbonPlume" + tag, outline, spine, frame, color="plume", stage=2, mid=0.11, tip=0.09, smooth=False)

    # Stage 3: Neon chime waves ringing out of the bell (one part: two curves that start at the
    # bell's rim) and a small golden crown behind the stalk
    shells = [tube_bmesh(round_path(path), [0.07] * 9, segs=5) for path in P["waves"]]
    c.add("Glow", join_bmesh(shells), "glow", stage=3, material="Neon", sharp=80)
    c.fin("CrestCrown", CROWN, CROWN_SPINE, color="bell", stage=3, mid=0.16, tip=0.11)
