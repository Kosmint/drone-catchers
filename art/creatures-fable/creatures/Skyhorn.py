"""Skyhorn (Legendary, Edge of Space, Phaser): "Its call can be heard for a hundred kilometers."

The showpiece: a great cream sky whale with a long ivory spiral horn that ends in a Neon tip,
big golden flippers, a wide fluke, throat grooves and a constellation of cyan Neon stars along
its flanks. Stage 2: a golden crown and a wavy mane down its back. Stage 3: two crossed Neon
rings of stars circle its body.
"""

from math import cos, radians, sin

from kit import C, MID_PLANE, X, Z, Profile, Vector, mouth_bmesh, star_outline, torus_bmesh, tube_bmesh

ID = "Skyhorn"
RARITY = "Legendary"
ROOT_X = 0.2

COLORS = {
    "body": (255, 236, 184),  # config 255,241,194
    "belly": (250, 238, 208),
    "groove": (238, 212, 158),
    "fin": (250, 196, 92),  # gold
    "mouth": (170, 120, 50),
    "horn": (250, 240, 214),  # ivory
    "star": (170, 240, 255),  # the accent: cyan starlight
    "glow": (150, 232, 255),
}

P = dict(
    body_keys=[
        (-2.70, 0.06, 0.06, 0.06), (-2.50, 0.20, 0.18, 0.18), (-2.10, 0.34, 0.30, 0.30), (-1.50, 0.56, 0.50, 0.50),
        (-0.80, 0.80, 0.74, 0.74), (0.00, 1.04, 1.02, 0.96), (0.80, 1.16, 1.14, 1.04), (1.50, 1.16, 1.14, 1.04),
        (2.10, 1.04, 1.00, 0.92), (2.60, 0.80, 0.76, 0.70), (2.95, 0.46, 0.44, 0.40), (3.12, 0.22, 0.20, 0.18),
        (3.18, 0.04, 0.04, 0.04),
    ],
    zc_keys=[(-2.72, 0.50), (-1.60, 0.12), (-0.40, 0.0), (3.20, 0.0)],  # the tail stalk lifts
    belly_keys=[(-2.72, 0.45), (-1.60, -0.10), (-0.40, -0.30), (1.00, -0.38), (2.20, -0.34), (2.90, -0.20), (3.20, -0.05)],
    ring_xs=[3.12, 2.98, 2.75, 2.45, 2.10, 1.70, 1.30, 0.90, 0.50, 0.10, -0.30, -0.70, -1.10, -1.50, -1.85, -2.15, -2.40, -2.58],
    eye=(2.26, 0.10),
    eye_r=(0.240, 0.252, 0.110),
    pupil_r=(0.166, 0.182, 0.052),
    cheek=(1.92, -0.20),
    mouth=[(3.08, -0.20), (2.88, -0.30), (2.60, -0.36), (2.30, -0.36), (2.05, -0.30), (1.90, -0.20)],
    # the horn: a twist of fat and thin turns
    # the horn: long, ivory, a spiral of fat and thin turns, with a Neon tip
    horn=([(2.50, 0, 0.56), (2.80, 0, 0.78), (3.10, 0, 0.99), (3.40, 0, 1.19), (3.70, 0, 1.38), (4.00, 0, 1.56), (4.30, 0, 1.73), (4.60, 0, 1.89), (4.90, 0, 2.04), (5.20, 0, 2.18)],
          [0.30, 0.20, 0.25, 0.16, 0.20, 0.12, 0.15, 0.085, 0.10, 0.04]),
    grooves=[-0.62, -0.82],  # throat grooves: height of each on the belly
    stars=[(1.30, 0.54, 0.11), (0.70, 0.70, 0.14), (0.10, 0.50, 0.11), (-0.50, 0.56, 0.15), (-1.10, 0.36, 0.11)],  # x, z, radius
    ring=((-0.70, 0, 0.25), 2.55, 0.15),  # wide enough to clear the body all the way round
)

FLIPPER = [
    (0.00, -0.40, C), (0.10, 0.00), (0.05, 0.60), (-0.25, 1.25), (-0.80, 1.85), (-1.50, 2.30, C), (-1.35, 1.60),
    (-1.10, 0.90), (-0.95, 0.30), (-0.90, 0.00), (-0.85, -0.40, C),
]
FLIPPER_SPINE = [(-0.42, -0.2), (-0.50, 0.6), (-0.90, 1.5)]
# a low, rounded whale's dorsal fin
DORSAL = [(-0.30, 0.46, C), (-0.42, 1.10), (-0.66, 1.36), (-0.98, 1.42), (-1.10, 1.26), (-1.06, 1.00), (-1.10, 0.30, C)]
DORSAL_SPINE = [(-0.70, 0.66), (-0.80, 1.16)]
# a wide whale's fluke
FLUKE = [
    (-2.40, 0.64, C), (-2.80, 0.86), (-3.30, 1.50), (-3.84, 2.14, C), (-3.60, 1.30), (-3.30, 0.56, C), (-3.66, -0.14),
    (-3.96, -0.90, C), (-3.34, -0.36), (-2.80, 0.16), (-2.40, 0.34, C),
]
_A, _B, _U, _L = (-2.55, 0.50), (-2.95, 0.54), (-3.56, 1.56), (-3.64, -0.38)
FLUKE_SPINE = [_A, _B, _U, _B, _L]
CROWN = [(2.48, 0.80, C), (2.46, 1.34, C), (2.26, 1.10), (2.10, 1.56, C), (1.92, 1.16), (1.70, 1.50, C), (1.60, 1.00, C)]
CROWN_SPINE = [(2.08, 1.06), (2.10, 1.28)]
# Stage 2: a mane, one long wavy crest from the crown to the dorsal fin
MANE = [(1.56, 1.02, C), (1.40, 1.52), (1.06, 1.38), (0.76, 1.70), (0.42, 1.44), (0.10, 1.66), (-0.20, 1.32), (-0.30, 0.86, C)]
MANE_SPINE = [(1.00, 1.14), (0.30, 1.16)]


def build(c):
    prof = Profile(P["body_keys"], nose=(3.20, -0.05), tail=(-2.72, 0.05), pow_top=0.98, pow_bot=0.86, belly_keys=P["belly_keys"], zc_keys=P["zc_keys"])
    c.body(prof, P["ring_xs"], top_segs=10, belly_segs=8)
    path, radii = P["horn"]
    c.add("Horn", tube_bmesh(path, radii, segs=7), "horn", sharp=50)
    c.blob("HornGlow", (5.26, 0, 2.21), (0.19, 0.19, 0.19), "glow", material="Neon", segs=8, rings=5, core=False)
    c.fin_pair("Flipper", FLIPPER, FLIPPER_SPINE, (1.50, -0.80, -0.35), 30.0, sweep=15.0, mid=0.24, tip=0.12, bend=-0.20, cup=0.10)
    c.fin("DorsalFin", DORSAL, DORSAL_SPINE, mid=0.20, tip=0.11)
    c.fin("Fluke", FLUKE, FLUKE_SPINE, mid=0.24, tip=0.12)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], lid=0.20,
           cheek_r=(0.15, 0.10, 0.045), mouth_kw=dict(half=0.028, out=0.016))
    for i, z in enumerate(P["grooves"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            line = [(2.40 - 0.10 * i, z), (1.80, z - 0.04), (1.20, z - 0.04), (0.60 + 0.10 * i, z)]
            c.add("Groove%d%s" % (i + 1, tag), mouth_bmesh(prof.surf, line, side, half=0.022, out=0.012, depth=0.03), "groove")
    # a constellation along each flank (Neon)
    for i, (x, z, r) in enumerate(P["stars"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.spot("Star%d%s" % (i + 1, tag), prof.surf, (x, z), r, "star", side, material="Neon")

    # Stage 2: a golden crown behind the horn and a wavy mane down its back
    c.fin("CrestCrown", CROWN, CROWN_SPINE, stage=2, mid=0.18, tip=0.12, smooth=False)
    c.fin("CrestMane", MANE, MANE_SPINE, stage=2, mid=0.20, tip=0.12)

    # Stage 3: two crossed Neon rings circle its body, set with stars (an armillary of starlight).
    # They lean 48 degrees to either side, so from the left and from the right alike one ring opens
    # toward the camera. Both pass through the body behind the eye and at the tail stalk (attached).
    centre, big_r, small_r = P["ring"]
    for n, side in enumerate((-1.0, 1.0)):
        lean = Vector((0, side * cos(radians(48)), -sin(radians(48))))
        c.add("Glow" if n == 0 else "GlowRing2", torus_bmesh(centre, (X, lean, X.cross(lean)), big_r, small_r, segs=24, tube=5), "glow", stage=3, material="Neon", sharp=80)
        for i, ang in enumerate((55, 90, 125)):
            q = Vector(centre) + X * (big_r * cos(radians(ang))) + lean * (big_r * sin(radians(ang)))
            c.fin("GlowStar%d" % (n * 3 + i + 1), star_outline(q.x, q.z, 0.50, 0.19, 4, 0.0), [(q.x, q.z)], (Vector((0, q.y, 0)), X, Z), color="star", stage=3, material="Neon", mid=0.22, tip=0.22, smooth=False)
