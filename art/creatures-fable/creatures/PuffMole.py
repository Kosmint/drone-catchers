"""Puff Mole (Uncommon, Sunset Heights, Burrower): "Tucks itself into cozy sunset clouds and
pops out to say hello."

A round golden mole sitting in its own little sunset cloud: small eyes, a pink nose, round
ears and two digging paws. Stage 2: a sunset tuft and a cloud tail pom. Stage 3: a Neon
star around its nose (a star-nosed mole).
"""

from kit import C, MID_PLANE, Profile, scallops, star_outline

ID = "PuffMole"
RARITY = "Uncommon"
ROOT_X = 0.1

COLORS = {
    "body": (255, 216, 116),  # config 255,222,128, one step deeper
    "belly": (255, 240, 198),
    "fin": (232, 178, 80),
    "snout": (255, 150, 150),
    "cloud": (255, 228, 222),  # a sunset cloud
    "mouth": (170, 112, 40),
    "tuft": (255, 168, 150),  # a sunset-coloured tuft
    "glow": (255, 248, 204),
    "rim": (255, 176, 64),
}

P = dict(
    body_keys=[
        (-1.20, 0.05, 0.05, 0.05), (-1.10, 0.34, 0.32, 0.34), (-0.85, 0.66, 0.62, 0.66), (-0.40, 0.98, 0.90, 0.98),
        (0.10, 1.12, 1.02, 1.10), (0.60, 1.06, 0.98, 1.04), (1.00, 0.84, 0.78, 0.82), (1.30, 0.56, 0.52, 0.54),
        (1.48, 0.30, 0.28, 0.30), (1.55, 0.05, 0.05, 0.05),
    ],
    belly_keys=[(-1.22, -0.10), (-0.60, -0.45), (0.20, -0.50), (0.90, -0.40), (1.35, -0.20), (1.57, -0.05)],
    ring_xs=[1.50, 1.40, 1.20, 0.92, 0.58, 0.20, -0.20, -0.58, -0.88, -1.06, -1.16],
    eye=(1.10, 0.20),
    eye_r=(0.215, 0.230, 0.098),
    pupil_r=(0.152, 0.168, 0.048),
    cheek=(0.86, -0.12),
    mouth=[(1.42, -0.32), (1.34, -0.38), (1.24, -0.38), (1.16, -0.32)],
    snout=((1.60, 0, -0.05), (0.30, 0.21, 0.18)),
    ears=[("EarR", (0.20, -0.60, 0.98), (0.24, 0.14, 0.26)), ("EarL", (0.20, 0.60, 0.98), (0.24, 0.14, 0.26))],
    # the cloud it sits in
    nest=[
        ("Cloud1", (-0.70, 0, -0.85), (0.70, 0.80, 0.40)), ("Cloud2", (0.10, 0, -0.98), (0.80, 0.90, 0.42)),
        ("Cloud3", (0.85, 0, -0.82), (0.62, 0.72, 0.36)), ("CloudSideR", (0.10, -0.78, -0.72), (0.62, 0.45, 0.36)),
        ("CloudSideL", (0.10, 0.78, -0.72), (0.62, 0.45, 0.36)),
    ],
    cap=[("CapPuff1", (-0.10, 0, 1.20), (0.52, 0.52, 0.34)), ("CapPuff2", (-0.58, 0, 1.44), (0.36, 0.36, 0.28)), ("CapPuff3", (-0.94, 0, 1.30), (0.24, 0.24, 0.21))],
)

# a digging paw: a broad spade with three claws
PAW = (
    [(0.00, -0.30, C), (0.12, 0.00), (0.20, 0.40), (0.12, 0.74)]
    + scallops([(0.02, 1.02), (-0.24, 1.08), (-0.50, 1.00), (-0.72, 0.78)], 0.07, n=1)
    + [(-0.76, 0.40), (-0.66, 0.00), (-0.60, -0.30, C)]
)
PAW_SPINE = [(-0.28, -0.1), (-0.28, 0.50)]


def build(c):
    prof = Profile(P["body_keys"], nose=(1.57, -0.05), tail=(-1.22, 0.0), pow_top=1.0, pow_bot=0.94, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    centre, radii = P["snout"]
    c.blob("Snout", centre, radii, "snout", segs=8, rings=5, core=False)
    for name, centre, radii in P["ears"]:
        c.blob(name, centre, radii, "fin", segs=6, rings=4, core=False)
    for name, centre, radii in P["nest"]:
        c.blob(name, centre, radii, "cloud", segs=8, rings=5)
    c.fin_pair("Flipper", PAW, PAW_SPINE, (1.05, -0.74, -0.30), 34.0, sweep=-18.0, mid=0.24, tip=0.14, smooth=False)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], eye_segs=12, cheek_r=(0.13, 0.09, 0.045))

    # Stage 2: a sunset-coloured tuft that curls back over its head, and a cloud pom for a tail
    for name, centre, radii in P["cap"]:
        c.blob(name.replace("CapPuff", "Tuft"), centre, radii, "tuft", stage=2, segs=8, rings=5)
    c.blob("PomEnd", (-1.28, 0, 0.12), (0.34, 0.32, 0.30), "cloud", stage=2, segs=8, rings=5)

    # Stage 3: a Neon star around its nose
    c.fin("Glow", star_outline(1.64, -0.05, 0.60, 0.27, 5, 1.5708), [(1.64, -0.05)], MID_PLANE, color="glow", stage=3, material="Neon", mid=0.20, tip=0.20, smooth=False)
    c.fin("GlowRim", star_outline(1.64, -0.05, 0.80, 0.37, 5, 1.5708), [(1.64, -0.05)], MID_PLANE, color="rim", stage=3, material="Neon", mid=0.12, tip=0.12, smooth=False)
