"""Dusk Manta (Epic, Sunset Heights, Skittish): "A shadow with wings, seen only at dusk."

A manta caught mid-stroke: a plump raised dome back, two big swept diamond wings that curve up
into a V (the camera always sees a wing's face, never a sliver), two curled cephalic fins that
each hold a little Neon light, big white spots on the dome and a long whip tail with a Neon bead.
Stage 2: a swept head sail, a spade on the whip and a row of lights along each flank. Stage 3: three lilac-pink
streamers trail from under the wings and a big Neon star opens at the tail tip.
"""

from math import cos, radians, sin

from kit import C, MID_PLANE, X, Z, Profile, Vector, ribbon_shape, round_path, star_outline, tube_bmesh

ID = "DuskManta"
RARITY = "Epic"
ROOT_X = -0.3  # mid chord of the wings: their hinge must be on the side face
ROOT_Z = 0.2

COLORS = {
    # Sunset Heights is a mid magenta-violet sky: blue-violet, lighter than the sky, dark only in the accents
    "body": (176, 152, 240),  # config 143,111,214, lifted
    "belly": (234, 224, 255),
    "wing": (152, 124, 234),  # lighter than the lead's wings and than the sky
    "fin": (92, 70, 178),  # indigo whip: the dark accent
    "ceph": (116, 90, 204),  # cephalic fins: darker than the body, lighter than the whip, so they do not weigh on the face
    "spot": (252, 250, 255),
    "pale": (240, 232, 255),
    "mouth": (86, 60, 148),
    "lantern": (255, 200, 244),
    "streamer": (248, 178, 232),  # pastel lilac-pink
    "glow": (255, 176, 238),
}

P = dict(
    # a raised dome with a wide head: x, top, bottom, half width
    body_keys=[
        (-1.50, 0.04, 0.04, 0.04), (-1.38, 0.13, 0.11, 0.15), (-1.05, 0.30, 0.20, 0.40), (-0.50, 0.56, 0.30, 0.58),
        (0.10, 0.74, 0.36, 0.72), (0.70, 0.78, 0.38, 0.78), (1.20, 0.68, 0.36, 0.76), (1.60, 0.50, 0.30, 0.64),
        (1.85, 0.30, 0.20, 0.44), (1.98, 0.06, 0.06, 0.07),
    ],
    belly_keys=[(-1.52, 0.0), (-0.60, -0.10), (0.40, -0.16), (1.40, -0.14), (1.90, -0.04), (2.00, 0.0)],
    ring_xs=[1.93, 1.80, 1.60, 1.30, 0.95, 0.55, 0.15, -0.25, -0.65, -1.00, -1.25, -1.42],
    eye=(1.16, 0.30),
    eye_r=(0.270, 0.285, 0.115),
    pupil_r=(0.188, 0.206, 0.054),
    cheek=(0.90, -0.07),
    mouth=[(1.56, -0.02), (1.46, -0.11), (1.32, -0.13), (1.20, -0.08)],
    wing_origin=(0.60, -0.40, 0.10),  # behind the head: the front of the dome stays clear of the near wing
    # the wing leaves the body 30 degrees above level and curves up to about 60 at the tip, so at
    # the low end of the flap the outer half still shows its face to the camera
    wing_up=30.0,
    wing_curl=-0.75,
    whip=([(-1.10, 0, 0.06), (-1.70, 0, 0.02), (-2.40, 0, 0.10), (-3.10, 0, 0.34), (-3.75, 0, 0.50), (-4.35, 0, 0.44), (-4.85, 0, 0.22)],
          [0.18, 0.13, 0.10, 0.085, 0.07, 0.06, 0.05]),
    whip_tip=(-4.98, 0, 0.16),
    # three big white spots on the camera-facing slope of the dome, clear of the eye: x, z, radius
    spots=[(0.60, 0.63, 0.185), (0.14, 0.66, 0.160), (-0.30, 0.58, 0.135)],
    lights=[(0.44, 0.00, 0.115), (-0.02, -0.02, 0.100), (-0.46, -0.03, 0.085)],  # Stage 2, under the wing: x, z, radius
    cephalic_at=(1.58, 0.40, -0.12),  # root x, |y|, z
    cephalic_lift=22.0,  # the curl is turned up, off the chin
    cephalic_splay=18.0,  # and outward, so the far fin shows beside the near one
)

# the wing: a swept diamond with a round leading edge, a hooked tip and a hollow trailing edge,
# (chord u, span v), v < 0 inside the body
WING = [
    (0.00, -0.30, C), (0.02, 0.00), (-0.09, 0.60), (-0.35, 1.30), (-0.79, 2.00), (-1.32, 2.52), (-1.86, 2.80, C),
    (-1.58, 2.10), (-1.43, 1.40), (-1.40, 0.70), (-1.50, 0.15), (-1.55, 0.00), (-1.55, -0.30, C),
]
WING_SPINE = [(-0.82, -0.12), (-0.87, 0.80), (-1.14, 1.90), (-1.52, 2.50)]
# a cephalic fin: centre line (x, z, half width) from its root, forward, then curled down and back
CEPHALIC = [
    (0.00, 0.00, 0.130), (0.31, 0.03, 0.132), (0.56, -0.03, 0.115), (0.70, -0.20, 0.094), (0.65, -0.39, 0.072),
    (0.49, -0.46, 0.055), (0.37, -0.37, 0.040), (0.39, -0.27, 0.028),
]
LANTERN = (0.47, -0.30)  # in the curl
# Stage 2: a swept sail on the head, ahead of the wings
SAIL = [(1.45, 0.50, C), (1.38, 0.96), (1.14, 1.28), (0.74, 1.44, C), (0.90, 1.16), (0.66, 1.12), (0.38, 1.22, C), (0.52, 0.96), (0.40, 0.62, C)]
SAIL_SPINE = [(0.95, 0.70), (0.98, 1.06)]
SPADE = [(-3.50, 0.50, C), (-3.80, 0.80), (-4.15, 0.92, C), (-4.40, 0.62), (-4.55, 0.42, C), (-4.25, 0.22), (-4.05, 0.08, C), (-3.75, 0.26)]
SPADE_SPINE = [(-3.85, 0.50), (-4.25, 0.46)]
# Stage 3 streamers: centre line (x, z, half width), then y
STREAMERS = [
    ("RibbonTop", 0.0, [(-0.55, 0.26, 0.13), (-1.16, 0.62, 0.20), (-1.81, 0.86, 0.19), (-2.46, 0.72, 0.16), (-3.03, 0.94, 0.11), (-3.46, 0.86, 0.04)]),
    ("RibbonLowR", -0.24, [(-0.30, 0.02, 0.13), (-1.09, -0.34, 0.19), (-1.74, -0.30, 0.18), (-2.39, -0.56, 0.15), (-2.89, -0.46, 0.10), (-3.29, -0.58, 0.04)]),
    ("RibbonLowL", 0.24, [(-0.30, 0.00, 0.13), (-1.06, -0.56, 0.19), (-1.67, -0.76, 0.18), (-2.24, -0.64, 0.15), (-2.75, -0.86, 0.10), (-3.11, -0.80, 0.04)]),
]


def build(c):
    prof = Profile(P["body_keys"], nose=(2.00, 0.0), tail=(-1.52, 0.0), pow_top=1.0, pow_bot=0.9, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=5)
    c.fin_pair("Wing", WING, WING_SPINE, P["wing_origin"], -P["wing_up"], color="wing", mid=0.26, tip=0.11, bend=P["wing_curl"])
    x0, y0, z0 = P["cephalic_at"]
    outline, spine = ribbon_shape(CEPHALIC, spine_step=1)
    lift, splay = radians(P["cephalic_lift"]), radians(P["cephalic_splay"])
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        at = Vector((x0, side * y0, z0))
        e_u = Vector((cos(lift) * cos(splay), side * cos(lift) * sin(splay), sin(lift)))
        e_v = Vector((-sin(lift) * cos(splay), -side * sin(lift) * sin(splay), cos(lift)))
        c.fin("CephalicFin" + tag, outline, spine, (at, e_u, e_v), color="ceph", mid=0.22, tip=0.11, smooth=False)
        # the curl holds a little light
        c.blob("Lantern" + tag, at + e_u * LANTERN[0] + e_v * LANTERN[1], (0.105, 0.105, 0.105), "lantern", material="Neon", segs=6, rings=4, core=False)
    path, radii = P["whip"]
    dense = round_path(path)
    thick = [radii[i // 2] if i % 2 == 0 else (radii[i // 2] + radii[i // 2 + 1]) / 2 for i in range(len(dense))]
    c.add("WhipTail", tube_bmesh(dense, thick, segs=5), "fin", sharp=80)  # static: it carries the bead
    c.blob("WhipGlow", P["whip_tip"], (0.24, 0.24, 0.24), "glow", material="Neon", segs=8, rings=5, core=False)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.125, 0.085, 0.045), toward_camera=0.35, eye_segs=14,
           mouth_kw=dict(half=0.028, out=0.016))
    for i, (x, z, r) in enumerate(P["spots"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.spot("Spot%d%s" % (i + 1, tag), prof.surf, (x, z), r, "spot", side, segs=8)

    # Stage 2: a swept sail on the head, a spade on the whip and a row of lights along each flank
    for i, (x, z, r) in enumerate(P["lights"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.spot("Light%d%s" % (i + 1, tag), prof.surf, (x, z), r, "lantern", side, stage=2, material="Neon", depth=0.05, segs=6)
    c.fin("CrestSail", SAIL, SAIL_SPINE, MID_PLANE, color="pale", stage=2, mid=0.20, tip=0.12)
    c.fin("WhipFin", SPADE, SPADE_SPINE, MID_PLANE, color="fin", stage=2, mid=0.18, tip=0.11)

    # Stage 3: three lilac-pink streamers and a big star at the tail tip, clear of the spade and the streamers
    for name, y, keys in STREAMERS:
        kx = keys[0][0]
        outline, spine = ribbon_shape([(x - kx, z, w) for (x, z, w) in keys], spine_step=2)
        c.fin(name, outline, spine, (Vector((kx, y, 0)), X, Z), color="streamer", stage=3, mid=0.12, tip=0.09, smooth=False)
    tx, _, tz = P["whip_tip"]
    c.fin("Glow", star_outline(tx - 0.30, tz, 0.70, 0.27, 4, 0.0), [(tx - 0.30, tz)], MID_PLANE, color="glow", stage=3, material="Neon", mid=0.28, tip=0.28, smooth=False)
