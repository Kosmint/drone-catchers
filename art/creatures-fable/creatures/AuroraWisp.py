"""Aurora Wisp (Rare, Edge of Space, Hidden): "Invisible until the aurora touches it."

A ball of a spirit that trails three smooth aurora ribbons (teal, violet, mint) and wears a
small flame tuft. Stage 2: two mitten hands and violet spots along its flanks. Stage 3: an
aurora curtain of Neon light rises from its back.
"""

from kit import C, MID_PLANE, X, Z, Profile, Vector, ribbon_shape

ID = "AuroraWisp"
RARITY = "Rare"
ROOT_X = -0.2

COLORS = {
    "body": (132, 232, 194),  # config 143,240,200
    "belly": (204, 244, 226),
    "fin": (46, 172, 160),
    "violet": (172, 144, 250),
    "mint": (92, 214, 178),
    "tuft": (176, 248, 222),
    "mouth": (40, 132, 116),
    "glow": (120, 255, 206),
    "glow2": (186, 156, 255),
}

P = dict(
    body_keys=[
        (-0.95, 0.05, 0.05, 0.05), (-0.86, 0.40, 0.40, 0.40), (-0.60, 0.72, 0.72, 0.72), (-0.15, 0.96, 0.94, 0.96),
        (0.35, 1.00, 0.98, 1.00), (0.80, 0.86, 0.84, 0.86), (1.10, 0.60, 0.58, 0.60), (1.28, 0.32, 0.31, 0.32),
        (1.35, 0.04, 0.04, 0.04),
    ],
    belly_keys=[(-0.97, -0.20), (-0.50, -0.46), (0.20, -0.52), (0.85, -0.40), (1.22, -0.16), (1.37, 0.0)],
    ring_xs=[1.31, 1.22, 1.04, 0.80, 0.50, 0.18, -0.15, -0.45, -0.68, -0.83, -0.91],
    eye=(0.88, 0.22),
    eye_r=(0.225, 0.240, 0.105),
    pupil_r=(0.158, 0.174, 0.050),
    cheek=(0.60, -0.10),
    mouth=[(1.28, -0.08), (1.20, -0.14), (1.08, -0.15), (0.98, -0.10)],
    spots=[(0.20, 0.34, 0.13), (-0.20, 0.10, 0.11), (-0.52, -0.16, 0.09)],  # Stage 2: x, z, radius
)

# aurora ribbons: centre line (x, z, half width): wide at the root, long smooth waves, a fine tip
RIB_TOP = [(-0.50, 0.32, 0.16), (-1.20, 0.66, 0.22), (-2.00, 0.48, 0.20), (-2.80, 0.80, 0.16), (-3.50, 0.62, 0.10), (-4.00, 0.80, 0.04)]
RIB_MID = [(-0.55, 0.00, 0.16), (-1.30, 0.14, 0.23), (-2.15, -0.12, 0.21), (-3.00, 0.12, 0.17), (-3.75, -0.08, 0.11), (-4.30, 0.06, 0.04)]
RIB_LOW = [(-0.50, -0.32, 0.16), (-1.20, -0.60, 0.22), (-2.00, -0.44, 0.20), (-2.80, -0.76, 0.16), (-3.50, -0.60, 0.10), (-3.95, -0.78, 0.04)]
# a wisp of flame: it leans back and ends in a curl
TUFT = [(0.56, 0.74, C), (0.66, 1.16), (0.52, 1.56), (0.16, 1.86), (-0.20, 1.80, C), (0.04, 1.58), (0.12, 1.30), (-0.04, 1.02), (-0.06, 0.74, C)]
TUFT_SPINE = [(0.26, 0.92), (0.30, 1.36)]
MITT = [
    (0.00, -0.30, C), (0.10, 0.00), (0.10, 0.34), (-0.04, 0.60), (-0.28, 0.70), (-0.50, 0.58), (-0.54, 0.28),
    (-0.48, 0.00), (-0.44, -0.30, C),
]
MITT_SPINE = [(-0.22, -0.1), (-0.24, 0.36)]
# Stage 3 aurora curtain: three uneven sheets of light rising from the back, rooted in the body
CURTAIN = [
    (0.10, 0.60, C), (0.02, 1.50), (-0.10, 2.20), (-0.36, 2.86, C), (-0.44, 2.10), (-0.56, 1.70), (-0.72, 2.30), (-0.96, 2.62, C),
    (-1.00, 1.90), (-1.12, 1.50), (-1.30, 1.96), (-1.56, 2.16, C), (-1.44, 1.40), (-1.10, 0.86), (-0.70, 0.40, C),
]
CURTAIN_SPINE = [(-0.40, 0.90), (-0.50, 1.50)]
INNER = [(-0.06, 0.70, C), (-0.14, 1.40), (-0.34, 2.10, C), (-0.46, 1.50), (-0.68, 1.26), (-0.90, 1.90, C), (-0.96, 1.30), (-0.84, 0.70, C)]
INNER_SPINE = [(-0.46, 0.90), (-0.50, 1.20)]


def build(c):
    prof = Profile(P["body_keys"], nose=(1.37, 0.0), tail=(-0.97, 0.0), pow_top=1.0, pow_bot=0.96, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=9, belly_segs=7)
    for keys, y, colour, tag in ((RIB_TOP, 0.16, "fin", "Top"), (RIB_MID, 0.0, "violet", "Mid"), (RIB_LOW, -0.16, "mint", "Low")):
        x0 = keys[0][0]
        outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in keys], spine_step=2, rounds=2)
        c.fin("RibbonAurora" + tag, outline, spine, (Vector((x0, y, 0)), X, Z), color=colour, mid=0.12, tip=0.09, smooth=False)
    c.fin("CrestWisp", TUFT, TUFT_SPINE, color="tuft", mid=0.20, tip=0.11)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"])

    # Stage 2: two mitten hands and violet spots along the flanks
    c.fin_pair("Flipper", MITT, MITT_SPINE, (0.55, -0.86, -0.20), 30.0, sweep=20.0, color="violet", stage=2, mid=0.20, tip=0.13)
    for i, (x, z, r) in enumerate(P["spots"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.spot("Spot%d%s" % (i + 1, tag), prof.surf, (x, z), r, "violet", side, stage=2)

    # Stage 3: an aurora curtain rises from its back: mint sheets with a violet heart
    c.fin("Glow", CURTAIN, CURTAIN_SPINE, MID_PLANE, color="glow", stage=3, material="Neon", mid=0.16, tip=0.12)
    c.fin("GlowCurtain2", INNER, INNER_SPINE, MID_PLANE, color="glow2", stage=3, material="Neon", mid=0.30, tip=0.20)
