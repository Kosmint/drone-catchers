"""Void Orca (Mythic, Asteroid Belt, Aggressive): "A star-speckled orca that swims through space and splashes back."

A chunky deep-indigo space orca: a round head, a tall straight orca dorsal fin, paddle flippers
and wide flukes; the classic orca patches are violet (the belly, and a Neon patch behind the eye), the body is
dotted with tiny white star specks, and a red-orange star crest on its head is the Mythic accent.
Stage 2: a red-orange stripe along its back.
Stage 3: a Neon violet glow outline round the whole body and Neon star specks.
"""

from kit import C, MID_PLANE, Profile, star_outline

ID = "VoidOrca"
RARITY = "Mythic"
ROOT_X = 0.2

COLORS = {
    "body": (40, 35, 70),  # config 40,35,70
    "belly": (168, 118, 255),  # the orca patch, violet
    "patch": (190, 140, 255),
    "fin": (52, 46, 92),
    "speck": (236, 236, 255),
    "accent": (255, 110, 64),  # Mythic red-orange
    "mouth": (20, 16, 40),
    "cheek": (255, 130, 170),
    "glow": (178, 120, 255),
}

P = dict(
    body_keys=[
        (-2.40, 0.06, 0.06, 0.06), (-2.20, 0.22, 0.20, 0.20), (-1.80, 0.40, 0.36, 0.36), (-1.20, 0.66, 0.60, 0.62),
        (-0.50, 0.92, 0.86, 0.86), (0.30, 1.06, 1.02, 0.98), (1.00, 1.08, 1.04, 1.00), (1.60, 0.98, 0.94, 0.92),
        (2.10, 0.78, 0.74, 0.74), (2.45, 0.52, 0.50, 0.50), (2.66, 0.26, 0.24, 0.24), (2.74, 0.04, 0.04, 0.04),
    ],
    zc_keys=[(-2.42, 0.40), (-1.40, 0.10), (-0.40, 0.0), (2.76, 0.0)],
    belly_keys=[(-2.42, 0.36), (-1.40, -0.12), (-0.40, -0.34), (0.80, -0.40), (1.90, -0.32), (2.50, -0.18), (2.76, -0.04)],
    ring_xs=[2.66, 2.50, 2.28, 2.00, 1.66, 1.28, 0.90, 0.50, 0.10, -0.30, -0.70, -1.10, -1.46, -1.80, -2.08, -2.28],
    eye=(1.86, 0.20),
    eye_r=(0.230, 0.244, 0.108),
    pupil_r=(0.160, 0.176, 0.052),
    cheek=(1.60, -0.16),
    mouth=[(2.62, -0.16), (2.46, -0.24), (2.24, -0.26), (2.04, -0.22)],
    eye_patch=((1.40, 0.52), 0.24),
    specks=[(0.90, 0.62, 0.06), (0.40, 0.78, 0.07), (-0.10, 0.60, 0.06), (-0.60, 0.66, 0.07), (-1.10, 0.42, 0.06), (0.10, 0.30, 0.05), (-0.40, 0.20, 0.05), (1.20, 0.80, 0.05)],
)

FLIPPER = [
    (0.00, -0.30, C), (0.14, 0.00), (0.16, 0.50), (-0.04, 0.96), (-0.40, 1.20), (-0.76, 1.08), (-0.80, 0.56),
    (-0.66, 0.00), (-0.58, -0.30, C),
]
FLIPPER_SPINE = [(-0.28, -0.1), (-0.34, 0.70)]
# a tall, straight orca dorsal fin
DORSAL = [(0.40, 0.30, C), (0.16, 1.40), (-0.10, 2.10), (-0.30, 2.40, C), (-0.40, 1.90), (-0.56, 1.30), (-0.76, 0.30, C)]
DORSAL_SPINE = [(-0.16, 0.60), (-0.26, 1.80)]
FLUKE = [
    (-2.10, 0.56, C), (-2.50, 0.80), (-2.90, 1.30), (-3.36, 1.70, C), (-3.20, 1.00), (-2.96, 0.48, C), (-3.24, -0.10),
    (-3.50, -0.70, C), (-2.96, -0.28), (-2.50, 0.14), (-2.10, 0.30, C),
]
_A, _B, _U, _L = (-2.24, 0.44), (-2.62, 0.48), (-3.14, 1.30), (-3.20, -0.30)
FLUKE_SPINE = [_A, _B, _U, _B, _L]
# Stage 2: a red-orange stripe along the back
STRIPE = [(1.70, 0.96, C), (1.20, 1.16), (0.60, 1.20), (0.00, 1.16, C), (0.00, 1.00), (0.60, 1.02), (1.20, 0.98), (1.60, 0.84, C)]
STRIPE_SPINE = [(1.20, 1.04), (0.40, 1.08)]


def outline_from(prof, xs, grow):
    """A closed side outline of the body (mid plane), pushed out by `grow`."""
    top = [(x, prof.ZC(x) + prof.HT(x) + grow) for x in xs]
    bot = [(x, prof.ZC(x) - prof.HB(x) - grow) for x in reversed(xs)]
    return top + bot


def build(c):
    prof = Profile(P["body_keys"], nose=(2.76, -0.04), tail=(-2.42, 0.36), pow_top=0.98, pow_bot=0.86, belly_keys=P["belly_keys"], zc_keys=P["zc_keys"])
    c.body(prof, P["ring_xs"], top_segs=10, belly_segs=8)
    c.fin_pair("Flipper", FLIPPER, FLIPPER_SPINE, (1.10, -0.80, -0.40), 30.0, sweep=20.0, mid=0.22, tip=0.12, bend=-0.16)
    c.fin("DorsalFin", DORSAL, DORSAL_SPINE, mid=0.20, tip=0.11)
    c.fin("SternFluke", FLUKE, FLUKE_SPINE, mid=0.22, tip=0.12)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        (px, pz), r = P["eye_patch"]
        c.spot("FacePatch" + tag, prof.surf, (px, pz), r, "patch", side, material="Neon")
        for i, (x, z, rr) in enumerate(P["specks"]):
            c.spot("Speck%d%s" % (i + 1, tag), prof.surf, (x, z), rr, "speck", side, segs=6)
    # the Mythic accent: a red-orange star crest on the head
    c.fin("CrestStar", star_outline(1.70, 1.10, 0.42, 0.18, 5, 0.0), [(1.66, 1.04), (1.74, 1.16)], MID_PLANE, color="accent", mid=0.18, tip=0.14, smooth=False)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"],
           cheek_r=(0.13, 0.09, 0.045), mouth_kw=dict(half=0.028, out=0.016))

    # Stage 2: a red-orange back stripe
    c.fin("CrestStripe", STRIPE, STRIPE_SPINE, MID_PLANE, color="accent", stage=2, mid=0.30, tip=0.20, smooth=False)

    # Stage 3: a Neon violet outline round the body, seen from the side
    xs = [2.80, 2.60, 2.30, 1.90, 1.40, 0.80, 0.20, -0.40, -1.00, -1.60, -2.10, -2.46]
    ol = outline_from(prof, xs, 0.12)
    ol[0] = ol[0] + (C,)
    ol[len(xs) - 1] = ol[len(xs) - 1] + (C,)
    ol[len(xs)] = ol[len(xs)] + (C,)
    ol[-1] = ol[-1] + (C,)
    c.fin("Glow", ol, [(2.00, 0.0), (0.00, 0.0), (-1.80, 0.10)], MID_PLANE, color="glow", stage=3, material="Neon", mid=0.10, tip=0.08, smooth=False)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        for i, (x, z, rr) in enumerate(P["specks"][:4]):
            c.spot("StarLight%d%s" % (i + 1, tag), prof.surf, (x, z), rr * 1.6, "glow", side, stage=3, material="Neon", segs=6)
