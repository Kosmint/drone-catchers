"""Halo Glider (Rare, Low Sky, Skittish): "A ring of light follows it everywhere."

A small glider: a sleek pod, long straight wings held up in a V, a swept tail fin, and a Neon
halo over its head. Stage 2: a head crest and one long tail plume. Stage 3: a big ring of light
follows it, around its tail.
"""

from kit import C, MID_PLANE, X, Y, Z, Profile, Vector, ribbon_shape, torus_bmesh, tube_bmesh

ID = "HaloGlider"
RARITY = "Rare"
ROOT_X = 0.1

COLORS = {
    "body": (158, 202, 250),  # config 191,224,255, deeper so it separates from the sky
    "belly": (236, 243, 253),
    "fin": (104, 154, 224),
    "wing": (128, 176, 236),
    "plume": (146, 190, 244),
    "mouth": (70, 112, 180),
    "halo": (255, 220, 110),
    "glow": (255, 204, 88),
}

P = dict(
    body_keys=[
        (-1.60, 0.05, 0.05, 0.05), (-1.45, 0.16, 0.14, 0.16), (-1.10, 0.30, 0.26, 0.30), (-0.50, 0.44, 0.38, 0.46),
        (0.20, 0.52, 0.44, 0.54), (0.80, 0.52, 0.44, 0.52), (1.25, 0.46, 0.40, 0.45), (1.60, 0.34, 0.30, 0.33),
        (1.80, 0.20, 0.18, 0.20), (1.90, 0.04, 0.04, 0.04),
    ],
    belly_keys=[(-1.62, 0.0), (-0.80, -0.10), (0.20, -0.16), (1.20, -0.14), (1.70, -0.06), (1.92, 0.0)],
    ring_xs=[1.84, 1.70, 1.50, 1.25, 0.95, 0.60, 0.25, -0.10, -0.45, -0.80, -1.10, -1.35, -1.52],
    eye=(1.12, 0.12),
    eye_r=(0.200, 0.215, 0.100),
    pupil_r=(0.140, 0.155, 0.050),
    cheek=(0.84, -0.10),
    mouth=[(1.84, -0.04), (1.76, -0.07), (1.66, -0.07), (1.58, -0.04)],
    halo_stalk=([(0.80, 0, 0.42), (0.70, 0, 0.80), (0.60, 0, 1.12)], [0.06, 0.055, 0.055]),
    halo=((1.18, 0, 0.98), 0.60, 0.09),
    nimbus=((-1.45, 0, 0.30), 0.92, 0.08),  # the big ring follows behind, around the tail
)

# long straight glider wing: (chord u, span v), v < 0 inside the body
WING = [
    (0.00, -0.30, C), (0.08, 0.00), (0.08, 0.50), (0.00, 1.20), (-0.10, 1.90), (-0.22, 2.50), (-0.38, 2.74),
    (-0.54, 2.60), (-0.58, 1.90), (-0.60, 1.20), (-0.64, 0.50), (-0.66, 0.00), (-0.62, -0.30, C),
]
WING_SPINE = [(-0.29, -0.1), (-0.30, 0.9), (-0.34, 1.9)]
TAIL = [
    (-0.85, 0.16, C), (-1.45, 0.42), (-1.90, 0.88), (-2.20, 1.04, C), (-2.10, 0.56), (-1.98, 0.16), (-2.12, -0.34, C),
    (-1.70, -0.20), (-0.85, -0.12, C),
]
TAIL_SPINE = [(-1.20, 0.04), (-1.80, 0.40)]
CREST = [(0.72, 0.38, C), (0.68, 0.72), (0.44, 0.98), (0.02, 1.14, C), (0.18, 0.84), (-0.08, 0.88, C), (0.12, 0.62), (0.16, 0.36, C)]
CREST_SPINE = [(0.40, 0.52), (0.30, 0.82)]
PLUME = [(-1.30, -0.05, 0.06), (-1.90, -0.32, 0.12), (-2.60, -0.52, 0.15), (-3.20, -0.48, 0.12), (-3.70, -0.28, 0.05)]


def build(c):
    prof = Profile(P["body_keys"], nose=(1.92, 0.0), tail=(-1.62, 0.02), pow_top=0.98, pow_bot=0.84, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    # long narrow wings swept back and held up in a V: even at the bottom of a flap the camera-side
    # wing keeps some area
    c.fin_pair("Wing", WING, WING_SPINE, (0.62, -0.36, 0.28), -42.0, sweep=40.0, color="wing", mid=0.16, tip=0.10)
    c.fin("Tail", TAIL, TAIL_SPINE, mid=0.18, tip=0.11)
    path, radii = P["halo_stalk"]
    c.add("HaloStalk", tube_bmesh(path, radii, segs=5), "fin", sharp=80)
    centre, big_r, small_r = P["halo"]
    tilt = Vector((0.966, 0, -0.259))  # the ring leans forward 15 degrees
    c.add("HaloRing", torus_bmesh(centre, (tilt, Y, tilt.cross(Y)), big_r, small_r, segs=16, tube=6), "halo", material="Neon", sharp=80)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"])

    # Stage 2: a swept head crest and one long tail plume
    c.fin("Crest", CREST, CREST_SPINE, stage=2, mid=0.16, tip=0.11)
    x0 = PLUME[0][0]
    outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in PLUME], spine_step=1)
    c.fin("RibbonTail", outline, spine, (Vector((x0, 0, 0)), X, Z), color="plume", stage=2, mid=0.11, tip=0.09, smooth=False)

    # Stage 3: a big ring of light follows it, around the tail (it passes through the body, so it is attached)
    centre, big_r, small_r = P["nimbus"]
    c.add("Glow", torus_bmesh(centre, (X, Z, Y), big_r, small_r, segs=24, tube=6), "glow", stage=3, material="Neon", sharp=80)
