"""Breeze Fin (Common, Low Sky, Swarm): "Schools of them ride the morning wind."

A flying fish: slim torpedo, swept sail, long wings rooted at the shoulder, forked tail.
Stage 2: a second sail and a keel fin on the tail stalk. Stage 3: Neon streamers + glow band.
"""

from math import cos, pi, radians, sin

from kit import C, MID_PLANE, X, Z, Profile, Vector, loft, ribbon_shape, scallops

ID = "BreezeFin"
RARITY = "Common"
ROOT_X = -0.25  # mid length: keeps each wing "sideways" of Root, so the runner hinges it at the body

COLORS = {
    "body": (140, 220, 216),  # the config teal (159,227,224), one step deeper so it survives bright light
    "belly": (243, 240, 216),  # warm cream: clearly off-white, so it does not vanish on a cloud
    "fin": (70, 162, 178),
    "mouth": (40, 112, 132),
    "ribbon": (104, 238, 206),  # Neon streamers: saturated enough to show on sky and on cloud
    "glow": (150, 250, 226),
}

P = dict(
    # body profile keys: x, top height, bottom depth (positive), half width
    body_keys=[
        (-1.82, 0.085, 0.060, 0.070),
        (-1.72, 0.130, 0.090, 0.100),
        (-1.56, 0.180, 0.135, 0.145),
        (-1.35, 0.250, 0.200, 0.200),
        (-1.00, 0.360, 0.300, 0.290),
        (-0.60, 0.480, 0.420, 0.390),
        (-0.15, 0.590, 0.520, 0.480),
        (0.30, 0.660, 0.590, 0.540),
        (0.75, 0.680, 0.610, 0.560),
        (1.15, 0.650, 0.585, 0.530),
        (1.45, 0.570, 0.515, 0.455),
        (1.70, 0.440, 0.400, 0.345),
        (1.86, 0.310, 0.285, 0.240),
        (1.96, 0.170, 0.160, 0.135),
        (2.00, 0.030, 0.030, 0.030),
    ],
    ring_xs=[1.96, 1.89, 1.76, 1.58, 1.36, 1.10, 0.82, 0.52, 0.22, -0.08, -0.38, -0.68, -0.96, -1.20, -1.40, -1.58, -1.72],
    # belly / body colour edge: low under the head (a cream throat, the face stays teal), then it
    # rises to the middle of the flank behind the wing
    belly_keys=[
        (-1.82, 0.02), (-1.40, 0.03), (-0.90, 0.04), (-0.20, 0.00), (0.35, -0.10), (0.80, -0.22),
        (1.20, -0.27), (1.60, -0.24), (1.86, -0.16), (1.96, -0.09), (2.00, -0.03),
    ],
    eye=(1.22, 0.17),
    eye_r=(0.185, 0.200, 0.100),  # along body, up, depth
    pupil_r=(0.132, 0.145, 0.048),
    cheek=(0.90, -0.08),
    mouth=[(1.925, -0.035), (1.86, -0.062), (1.78, -0.068), (1.70, -0.048), (1.635, -0.005)],
    wing_origin=(0.62, -0.53, 0.00),
    wing_anhedral=28.0,
    # Stage 3 streamers: they start on the centre line inside the tail stalk and fan out sideways
    ribbon_x=-1.15,
    ribbon_y=0.06,
    ribbon_splay=12.0,
    # Stage 3 Glow: a Neon band around the tail stalk
    glow_xs=[-1.38, -1.43, -1.53, -1.58],
    glow_scale=[1.15, 1.50, 1.50, 1.15],
)

# Outlines: sail, tail, rear sail, keel are (x, z) on the mid plane; the wing is (chord u, span v),
# v < 0 is inside the body. Trailing edges are pointed rays with concave webbing.
SAIL = (
    [(0.85, 0.16, C), (0.85, 0.68), (0.70, 1.00), (0.44, 1.30), (0.10, 1.54), (-0.22, 1.66)]
    + scallops([(-0.52, 1.72), (-0.64, 1.24), (-0.62, 0.80), (-0.38, 0.40)], 0.09)
    + [(-0.36, 0.08, C)]
)
SAIL_SPINE = [(0.22, 0.38), (0.12, 0.90), (-0.14, 1.36)]
TAIL = [
    (-1.38, 0.15, C), (-1.70, 0.30), (-2.00, 0.64), (-2.24, 0.94), (-2.42, 1.04, C), (-2.30, 0.62),
    (-2.16, 0.30), (-2.04, 0.03, C), (-2.20, -0.34), (-2.38, -0.74), (-2.50, -1.16, C), (-2.24, -1.00),
    (-2.02, -0.68), (-1.72, -0.30), (-1.38, -0.11, C),
]
_TA, _TB, _TU, _TL = (-1.52, 0.02), (-1.86, 0.03), (-2.20, 0.64), (-2.24, -0.72)
TAIL_SPINE = [_TA, _TB, _TU, _TB, _TL]  # Y-shaped ridge: stalk, upper lobe, back, lower lobe
# long and swept back: on screen the camera-side wing runs from the shoulder to the tail base
WING = (
    [(0.00, -0.45, C), (0.05, 0.00), (0.00, 0.35), (-0.22, 0.75), (-0.62, 1.15), (-1.10, 1.48), (-1.62, 1.72)]
    + scallops([(-2.05, 1.82), (-1.70, 1.22), (-1.30, 0.66), (-0.76, 0.02)], 0.10)
    + [(-0.72, -0.45, C)]
)
WING_SPINE = [(-0.36, -0.25), (-0.45, 0.40), (-0.85, 0.95), (-1.40, 1.45)]
# Stage 2: a second sail over the tail stalk and a keel fin under it (both static: that far
# behind Root the runner would hinge them at their front face, in the air)
REAR_SAIL = (
    [(-0.84, 0.04, C), (-0.86, 0.48), (-0.98, 0.84), (-1.16, 1.14)]
    + scallops([(-1.40, 1.36), (-1.50, 0.84), (-1.30, 0.24)], 0.08)
    + [(-1.28, 0.04, C)]
)
REAR_SAIL_SPINE = [(-1.08, 0.30), (-1.24, 0.88)]
KEEL = [
    (-1.26, -0.02, C), (-1.28, -0.22), (-1.36, -0.50), (-1.38, -0.80, C), (-1.18, -0.74), (-0.98, -0.60),
    (-0.84, -0.36), (-0.80, -0.04, C),
]
KEEL_SPINE = [(-1.05, -0.24), (-1.20, -0.56)]
# Tail streamers: centre line (x, z) and half width; mirrored in z for the other side.
# They run level through the notch of the tail fork and only spread behind it.
RIBBON = [
    (-1.15, 0.02, 0.05), (-1.75, 0.02, 0.09), (-2.35, 0.04, 0.11), (-2.90, 0.22, 0.14),
    (-3.40, 0.50, 0.13), (-3.85, 0.60, 0.09), (-4.20, 0.46, 0.045),
]


def build(c):
    # the lower half of the section is boxier, so the belly colour sits on a flank that faces the camera
    prof = Profile(P["body_keys"], nose=(2.0, -0.03), tail=(-1.82, 0.02), pow_top=0.94, pow_bot=0.74, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=9, belly_segs=7)

    c.fin("DorsalFin", SAIL, SAIL_SPINE, mid=0.22, tip=0.12)
    c.fin("Tail", TAIL, TAIL_SPINE, mid=0.20, tip=0.12)
    # wings: rooted at the shoulder (mid flank), swept back and angled down, so the camera-side one
    # shows its lit upper face as a broad blade, not a dark stripe on the body
    c.fin_pair("Wing", WING, WING_SPINE, P["wing_origin"], P["wing_anhedral"], mid=0.21, tip=0.11, bend=-0.14, cup=0.08)

    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"])

    # Stage 2: a second sail over the tail stalk and a keel fin under it
    c.fin("RearFin", REAR_SAIL, REAR_SAIL_SPINE, stage=2, mid=0.19, tip=0.11)
    c.fin("KeelFin", KEEL, KEEL_SPINE, stage=2, mid=0.17, tip=0.11)

    # Stage 3: two Neon streamers from the tail base + a Neon band around the tail stalk
    sp = radians(P["ribbon_splay"])
    for zsign, side, tag in ((1.0, 1.0, "L"), (-1.0, -1.0, "R")):
        x0 = P["ribbon_x"]
        frame = (Vector((x0, side * P["ribbon_y"], 0.0)), Vector((cos(sp), -side * sin(sp), 0)), Z)
        outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in RIBBON], zsign)
        c.fin("RibbonTail" + tag, outline, spine, frame, color="ribbon", stage=3, material="Neon", mid=0.105, tip=0.09, smooth=False)
    xs = P["glow_xs"]
    loops = prof.full_loops(xs, 8, P["glow_scale"])
    c.add("Glow", loft(loops, Vector((xs[0] + 0.02, 0, 0.02)), Vector((xs[-1] - 0.02, 0, 0.02))), "glow", stage=3, material="Neon")
