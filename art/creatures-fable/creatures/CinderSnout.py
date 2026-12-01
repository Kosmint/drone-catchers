"""Cinder Snout (Rare, Sunset Heights, Aggressive): "A grumpy sunset puffer that bonks any
drone invading its favourite cloud."

A round red puffer with a dark bumper snout, a grumpy brow and frown, pale spikes along its
back, small fins and a fan tail. Stage 2: a big bonking horn and ember spots. Stage 3: it is
fired up: a Neon flame mane.
"""

from kit import C, MID_PLANE, Profile, scallops, tube_bmesh

ID = "CinderSnout"
RARITY = "Rare"
ROOT_X = 0.0

COLORS = {
    "body": (242, 104, 86),  # config 242,102,84
    "belly": (255, 214, 196),
    "snout": (196, 68, 66),
    "fin": (188, 60, 62),
    "spike": (255, 212, 160),
    "mouth": (112, 34, 40),
    "ember": (255, 204, 96),
    "glow": (255, 150, 60),
    "core": (255, 232, 130),
}

P = dict(
    body_keys=[
        (-1.50, 0.05, 0.05, 0.05), (-1.38, 0.30, 0.28, 0.30), (-1.10, 0.60, 0.56, 0.60), (-0.60, 0.92, 0.86, 0.92),
        (0.00, 1.08, 1.00, 1.06), (0.60, 1.04, 0.96, 1.02), (1.10, 0.84, 0.80, 0.84), (1.45, 0.60, 0.58, 0.60),
        (1.70, 0.42, 0.42, 0.44), (1.88, 0.26, 0.26, 0.28), (1.96, 0.05, 0.05, 0.05),
    ],
    belly_keys=[(-1.52, -0.10), (-0.80, -0.50), (0.00, -0.60), (0.90, -0.50), (1.50, -0.35), (1.98, -0.10)],
    ring_xs=[1.90, 1.75, 1.50, 1.20, 0.85, 0.45, 0.05, -0.35, -0.75, -1.08, -1.30, -1.44],
    snout=((1.70, 0, -0.02), (0.36, 0.44, 0.38)),
    eye=(1.02, 0.40),
    eye_r=(0.205, 0.218, 0.100),
    pupil_r=(0.142, 0.156, 0.050),
    cheek=(0.74, 0.04),
    mouth=[(1.74, -0.46), (1.62, -0.39), (1.46, -0.38), (1.32, -0.46)],  # a frown
    spikes=[(0.62, 0.50), (0.00, 0.62), (-0.62, 0.48)],  # x, height
    horn=([(1.80, 0, 0.14), (2.20, 0, 0.40), (2.52, 0, 0.78), (2.62, 0, 1.10)], [0.30, 0.24, 0.15, 0.05]),
    embers=[(0.30, -0.10, 0.13), (-0.25, 0.05, 0.11), (-0.75, -0.05, 0.09)],  # Stage 2 ember spots: x, z, radius
    puff=1.12,  # how inflated it is
)

FLIPPER = [
    (0.00, -0.30, C), (0.08, 0.00), (0.06, 0.36), (-0.14, 0.66), (-0.46, 0.80), (-0.74, 0.64), (-0.70, 0.30),
    (-0.58, 0.00), (-0.52, -0.30, C),
]
FLIPPER_SPINE = [(-0.26, -0.1), (-0.34, 0.40)]
TAIL = [(-1.20, 0.25, C), (-1.70, 0.50)] + scallops([(-2.20, 0.85), (-2.42, 0.00), (-2.20, -0.85)], 0.10) + [(-1.70, -0.50), (-1.20, -0.25, C)]
TAIL_SPINE = [(-1.40, 0.0), (-2.00, 0.0)]
# a flame mane that sweeps back and tapers toward the tail, with a bright core
FLAME = [
    (1.00, 0.90, C), (0.84, 1.50), (0.46, 2.06, C), (0.44, 1.60), (0.06, 1.90), (-0.40, 2.36, C), (-0.30, 1.72),
    (-0.72, 1.86), (-1.20, 2.06, C), (-1.02, 1.50), (-1.40, 1.44), (-1.86, 1.40, C), (-1.50, 1.04), (-1.30, 0.50, C),
]
FLAME_SPINE = [(-0.10, 1.10), (-0.30, 1.60)]
CORE = [(0.70, 0.95, C), (0.52, 1.44), (0.16, 1.72, C), (0.12, 1.40), (-0.40, 1.70, C), (-0.42, 1.30), (-0.96, 1.36, C), (-0.86, 0.80, C)]
CORE_SPINE = [(-0.10, 1.08), (-0.14, 1.36)]


def build(c):
    k = P["puff"]
    keys = [(x, top * k, bottom * k, w) for (x, top, bottom, w) in P["body_keys"]]
    belly = [(x, z * k) for (x, z) in P["belly_keys"]]
    prof = Profile(keys, nose=(1.98, -0.05), tail=(-1.52, 0.0), pow_top=1.0, pow_bot=0.94, belly_keys=belly)
    c.body(prof, P["ring_xs"], top_segs=9, belly_segs=7)
    centre, radii = P["snout"]
    c.blob("Snout", centre, radii, "snout", segs=10, rings=6)
    c.fin_pair("Flipper", FLIPPER, FLIPPER_SPINE, (0.45, -0.96, -0.20), 25.0, sweep=35.0, mid=0.20, tip=0.13)
    c.fin("TailFan", TAIL, TAIL_SPINE, mid=0.22, tip=0.12)
    for i, (x, h) in enumerate(P["spikes"]):
        z = prof.HT(x) - 0.12
        c.add("CrestSpike%d" % (i + 1), tube_bmesh([(x, 0, z), (x - 0.10, 0, z + h * 0.55), (x - 0.24, 0, z + h)], [0.21, 0.12, 0.035], segs=6), "spike", sharp=80)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], brow=(-24.0, 0.02),
           cheek_r=(0.11, 0.075, 0.04), mouth_kw=dict(half=0.03, out=0.016))

    # Stage 2: a big blunt bonking horn on the snout and ember spots on its flanks
    path, radii = P["horn"]
    c.add("NoseHorn", tube_bmesh(path, radii, segs=7), "spike", stage=2, sharp=80)
    for i, (x, z, r) in enumerate(P["embers"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.spot("Ember%d%s" % (i + 1, tag), prof.surf, (x, z), r, "ember", side, stage=2)

    # Stage 3: fired up: a Neon flame mane along the back
    c.fin("Glow", FLAME, FLAME_SPINE, MID_PLANE, color="glow", stage=3, material="Neon", mid=0.34, tip=0.14, smooth=False)
    c.fin("GlowCore", CORE, CORE_SPINE, MID_PLANE, color="core", stage=3, material="Neon", mid=0.50, tip=0.24, smooth=False)
