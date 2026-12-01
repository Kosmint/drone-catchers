"""Pebble Surfer (Rare, Sunset Heights, only during a meteor shower): "Catches a glowing pebble
from every meteor shower and surfs it until the last spark fades."

A small orange surfer riding a dark meteor pebble that glows from below, with a round sail on
its back, a red sweatband across its forehead, two arms out for balance and a ball-tipped
tail. Stage 2: big crystals on the pebble. Stage 3: the pebble trails a Neon comet flame.
"""

from kit import C, MID_PLANE, Y, Profile, Vector, ellipsoid_bmesh, torus_bmesh, tube_bmesh

ID = "PebbleSurfer"
RARITY = "Rare"
ROOT_X = 0.0
ROOT_Z = 0.3  # between the rider and the pebble

COLORS = {
    "body": (255, 174, 92),  # config 255,176,92
    "belly": (255, 232, 196),
    "fin": (232, 128, 60),
    "band": (232, 80, 84),
    "stone": (92, 78, 122),  # deep plum-charcoal meteor rock
    "crystal": (190, 176, 240),
    "mouth": (166, 90, 40),
    "ember": (255, 196, 96),
    "glow": (255, 226, 120),
    "core": (255, 250, 222),
}

P = dict(
    body_keys=[
        (-1.10, 0.05, 0.05, 0.05), (-1.00, 0.22, 0.20, 0.22), (-0.70, 0.40, 0.36, 0.40), (-0.20, 0.56, 0.50, 0.56),
        (0.30, 0.66, 0.58, 0.64), (0.70, 0.66, 0.58, 0.64), (1.05, 0.56, 0.50, 0.54), (1.30, 0.40, 0.36, 0.38),
        (1.45, 0.22, 0.20, 0.20), (1.50, 0.04, 0.04, 0.04),
    ],
    zc_keys=[(-1.12, 0.36), (0.00, 0.56), (1.52, 0.80)],  # leaning forward on its board, head up
    belly_keys=[(-1.12, 0.16), (-0.30, 0.26), (0.50, 0.42), (1.20, 0.58), (1.52, 0.80)],
    ring_xs=[1.45, 1.33, 1.12, 0.85, 0.55, 0.20, -0.15, -0.50, -0.80, -0.98, -1.07],
    eye=(1.00, 0.84),
    eye_r=(0.200, 0.215, 0.100),
    pupil_r=(0.142, 0.156, 0.050),
    cheek=(0.74, 0.62),
    mouth=[(1.44, 0.69), (1.36, 0.63), (1.26, 0.62), (1.18, 0.66)],
    pebble=[("Pebble", (0.10, 0, -0.36), (1.60, 0.64, 0.42)), ("PebbleFront", (0.92, 0, -0.30), (0.72, 0.52, 0.34)), ("PebbleBack", (-0.84, 0, -0.32), (0.62, 0.48, 0.30))],
    embers=[(0.98, -0.32, 0.17), (0.30, -0.40, 0.20), (-0.50, -0.36, 0.16)],  # x, z, radius
    under=((0.10, 0, -0.64), (1.30, 0.50, 0.20)),  # the glowing underside of the pebble
    band=((0.62, 0, 0.86), 0.60, 0.11),
    tail=([(-0.86, 0, 0.42), (-1.40, 0, 0.50), (-1.95, 0, 0.74), (-2.34, 0, 1.12), (-2.46, 0, 1.52)], [0.20, 0.17, 0.14, 0.11, 0.10]),
    tail_ball=((-2.48, 0, 1.68), (0.24, 0.24, 0.24)),
    crystals=[((-1.05, 0, -0.24), (-1.56, 0, 0.56), 0.28), ((-1.30, 0, -0.36), (-2.20, 0, -0.02), 0.24), ((1.30, 0, -0.34), (1.92, 0, -0.10), 0.20)],
)

ARM = [
    (0.00, -0.30, C), (0.08, 0.00), (0.08, 0.36), (-0.06, 0.66), (-0.30, 0.78), (-0.52, 0.64), (-0.56, 0.30),
    (-0.50, 0.00), (-0.46, -0.30, C),
]
ARM_SPINE = [(-0.22, -0.1), (-0.24, 0.40)]
# the old signature: a round sail on its back
SAIL = [(0.40, 0.66, C), (0.44, 1.36), (0.26, 1.82), (-0.10, 2.06), (-0.52, 1.96), (-0.78, 1.60), (-0.80, 1.14), (-0.60, 0.44, C)]
SAIL_SPINE = [(-0.10, 0.86), (-0.14, 1.50)]
FLAME = [
    (-1.10, -0.10, C), (-1.60, 0.06), (-2.20, 0.04), (-2.90, 0.20), (-3.60, 0.42, C), (-3.00, -0.02), (-3.40, -0.34, C),
    (-2.70, -0.36), (-3.00, -0.78, C), (-2.20, -0.70), (-1.60, -0.74), (-1.10, -0.60, C),
]  # yellow-white, so it does not read as a second orange tail
CORE = [(-1.20, -0.20, C), (-1.70, -0.10), (-2.60, -0.06, C), (-2.10, -0.34), (-2.50, -0.54, C), (-1.70, -0.56), (-1.20, -0.50, C)]


def build(c):
    prof = Profile(P["body_keys"], nose=(1.52, 0.0), tail=(-1.12, 0.0), pow_top=1.0, pow_bot=0.92, belly_keys=P["belly_keys"], zc_keys=P["zc_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    # the pebble: three faceted lumps of meteor rock, with glowing embers in it (the Rare accent)
    for name, centre, radii in P["pebble"]:
        c.add(name, ellipsoid_bmesh(centre, radii, 8, 5), "stone", sharp=24, core=True)
    for i, (x, z, r) in enumerate(P["embers"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.spot("Ember%d%s" % (i + 1, tag), c.surf_ray, (x, z), r, "ember", side, material="Neon")
    path, radii = P["tail"]
    c.add("BalanceTail", tube_bmesh(path, radii, segs=6, squash=0.8), "fin", sharp=80)  # static: it hinges far from its root
    c.fin_pair("Flipper", ARM, ARM_SPINE, (0.55, -0.50, 0.62), 30.0, sweep=10.0, mid=0.20, tip=0.13)
    c.fin("DorsalFin", SAIL, SAIL_SPINE, mid=0.20, tip=0.11)
    # a sweatband across the forehead that drops behind the eye
    centre, big_r, small_r = P["band"]
    lean = Vector((0.64, 0, 0.77))
    c.add("Band", torus_bmesh(centre, (Y, lean, Y.cross(lean)), big_r, small_r, segs=14, tube=6), "band", sharp=80)
    centre, radii = P["tail_ball"]
    c.blob("BallEnd", centre, radii, "ember", segs=8, rings=5, core=False)
    centre, radii = P["under"]
    c.add("EmberUnder", ellipsoid_bmesh(centre, radii, 10, 5), "ember", material="Neon", sharp=40)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.11, 0.075, 0.04))

    # Stage 2: big crystals grow out of the pebble, front and back
    for i, (base, tip, r) in enumerate(P["crystals"]):
        mid = tuple((a + b) / 2 for a, b in zip(base, tip))
        c.add("Crystal%d" % (i + 1), tube_bmesh([base, mid, tip], [r, r * 0.8, r * 0.2], segs=5), "crystal", stage=2, sharp=20)

    # Stage 3: the pebble trails a Neon comet flame with a bright core
    c.fin("Glow", FLAME, [(-1.40, -0.34), (-2.40, -0.24)], MID_PLANE, color="glow", stage=3, material="Neon", mid=0.34, tip=0.14)
    c.fin("GlowCore", CORE, [(-1.40, -0.34), (-2.00, -0.30)], MID_PLANE, color="core", stage=3, material="Neon", mid=0.44, tip=0.20)
