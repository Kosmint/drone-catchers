"""Amber Kite (Rare, Sunset Heights, Skittish): "Rides the golden edge of the clouds."

A living kite: a pillow-thick diamond, amber above and cream below, with a face on its upper
half, a cross of spars and a long knotted tail. Stage 2: a bow at the tail root and a pennant on top. Stage 3:
its edge turns to Neon gold and it trails a second, glowing ribbon.
"""

from kit import C, MID_PLANE, X, Z, Profile, Vector, mouth_bmesh, ribbon_shape, tube_bmesh

ID = "AmberKite"
RARITY = "Rare"
ROOT_X = 0.0

COLORS = {
    "body": (255, 190, 128),  # config 255,196,138
    "belly": (246, 212, 172),  # warm peach-tan: it holds on cloud white
    "fin": (226, 128, 72),
    "bow": (236, 96, 86),
    "mouth": (170, 96, 46),
    "glow": (255, 224, 110),
}

P = dict(
    # a diamond seen from the side: x, top, bottom, half width (the thickness toward the camera)
    body_keys=[
        (-1.25, 0.05, 0.05, 0.06), (-1.10, 0.20, 0.26, 0.22), (-0.80, 0.52, 0.76, 0.30), (-0.45, 0.88, 1.36, 0.33),
        (-0.10, 1.22, 1.78, 0.34), (0.25, 1.50, 1.30, 0.34), (0.60, 1.10, 0.88, 0.34), (0.95, 0.70, 0.52, 0.32),
        (1.25, 0.36, 0.26, 0.28), (1.45, 0.14, 0.10, 0.20), (1.55, 0.05, 0.05, 0.06),
    ],
    belly_keys=[(-1.27, 0.0), (-0.60, 0.05), (0.40, 0.10), (1.20, 0.05), (1.57, 0.0)],
    ring_xs=[1.48, 1.34, 1.12, 0.85, 0.60, 0.40, 0.25, 0.08, -0.10, -0.30, -0.45, -0.66, -0.90, -1.08, -1.20],
    eye=(0.62, 0.50),
    eye_r=(0.215, 0.230, 0.100),
    pupil_r=(0.150, 0.166, 0.050),
    cheek=(0.34, 0.28),
    mouth=[(1.12, 0.26), (1.02, 0.20), (0.90, 0.19), (0.80, 0.24)],
)

# the tail: a string with knots, centre line (x, z, half width)
STRING = [
    (-0.20, -1.10, 0.07), (-0.80, -1.80, 0.07), (-1.35, -1.96, 0.20), (-1.80, -1.94, 0.07), (-2.30, -2.00, 0.20),
    (-2.80, -1.94, 0.07), (-3.25, -1.90, 0.17), (-3.70, -1.96, 0.05),
]
# Stage 3: a second, glowing ribbon from the back corner
STREAMER = [(-0.95, 0.12, 0.07), (-1.60, 0.30, 0.13), (-2.25, 0.16, 0.15), (-2.90, 0.34, 0.12), (-3.45, 0.22, 0.05)]
BOW = [(-0.44, -1.58, C), (-0.92, -1.34, C), (-0.88, -2.00, C), (-0.44, -1.72, C), (-0.28, -1.72, C), (0.16, -1.98, C), (0.12, -1.32, C), (-0.28, -1.58, C)]
PENNANT = [(0.38, 1.22, C), (0.32, 1.62, C), (-0.54, 1.84, C), (-0.16, 1.54, C), (-0.48, 1.36, C), (0.16, 1.22, C)]


def build(c):
    prof = Profile(P["body_keys"], nose=(1.57, 0.0), tail=(-1.27, 0.0), pow_top=0.56, pow_bot=0.56, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=8)
    x0 = STRING[0][0]
    outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in STRING], spine_step=1)
    c.fin("RibbonTail", outline, spine, (Vector((x0, 0, 0)), X, Z), mid=0.14, tip=0.10, smooth=False)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"])
    # the kite's spars (the Rare accent): a cross drawn on both faces, and its four tips
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.add("SparDown" + tag, mouth_bmesh(prof.surf, [(0.20, 1.20), (0.08, 0.60), (0.00, -0.20), (-0.08, -1.00), (-0.12, -1.50)], side, half=0.035, out=0.02, depth=0.04), "fin")
        c.add("SparAcross" + tag, mouth_bmesh(prof.surf, [(-1.02, 0.10), (-0.50, 0.12), (0.00, 0.14), (0.30, 0.14)], side, half=0.035, out=0.02, depth=0.04), "fin")
    for i, (base, tip) in enumerate((((1.40, 0, 0.06), (1.78, 0, 0.06)), ((0.22, 0, 1.36), (0.28, 0, 1.76)), ((-1.12, 0, 0.08), (-1.48, 0, 0.08)), ((-0.12, 0, -1.62), (-0.16, 0, -2.00)))):
        c.add("SparTip%d" % (i + 1), tube_bmesh([base, tip], [0.085, 0.07], segs=5), "fin", sharp=80)

    # Stage 2: a bow at the tail root and a pennant on top
    c.fin("Bow", BOW, [(-0.36, -1.65), (-0.66, -1.65)], MID_PLANE, color="bow", stage=2, mid=0.30, tip=0.16, smooth=False)
    c.fin("CrestFlag", PENNANT, [(0.26, 1.32), (-0.04, 1.54)], MID_PLANE, color="bow", stage=2, mid=0.16, tip=0.11, smooth=False)

    # Stage 3: the golden edge: a Neon rim all the way round the diamond, and a second, glowing ribbon
    xs = [1.50, 1.30, 1.00, 0.65, 0.25, -0.10, -0.45, -0.80, -1.05, -1.20]
    top = [(x, 0, prof.HT(x)) for x in xs]
    bottom = [(x, 0, -prof.HB(x)) for x in reversed(xs)]
    path = [(1.57, 0, 0.0)] + top + [(-1.27, 0, 0.0)] + bottom + [(1.57, 0, 0.0)]
    c.add("Glow", tube_bmesh(path, [0.10] * len(path), segs=5), "glow", stage=3, material="Neon", sharp=80)
    x0 = STREAMER[0][0]
    outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in STREAMER], spine_step=1)
    c.fin("RibbonGlow", outline, spine, (Vector((x0, 0, 0)), X, Z), color="glow", stage=3, material="Neon", mid=0.12, tip=0.09, smooth=False)
