"""Star Krill (Common, Edge of Space, Swarm): "Tiny lights that swarm like a galaxy."

A curled krill: six round segments that shrink and curl down toward the tail, in two
alternating tones, with a tail fan and two long antennae that carry a tiny light each. Stage 2: a golden star crest and a
pair of paddles. Stage 3: a Neon light on every segment.
"""

from kit import C, MID_PLANE, scallops, star_outline, tube_bmesh

ID = "StarKrill"
RARITY = "Common"
ROOT_X = 0.0

COLORS = {
    # Edge of Space is a deep navy sky: dark fins vanished in it, so the accent is a bright aqua
    "body": (196, 206, 255),  # config 201,210,255
    "pale": (232, 238, 255),
    "fin": (120, 224, 250),
    "mouth": (84, 94, 180),
    "star": (255, 214, 110),
    "glow": (255, 226, 110),
}

P = dict(
    # name, centre, radii, colour, segments, rings: a row of beads that curls down at the tail
    segments=[
        ("Body", (1.30, 0, 0.22), (0.66, 0.56, 0.56), "body", 12, 7),
        ("Segment2", (0.55, 0, 0.42), (0.56, 0.47, 0.47), "pale", 10, 6),
        ("Segment3", (-0.15, 0, 0.42), (0.50, 0.42, 0.42), "body", 10, 6),
        ("Segment4", (-0.80, 0, 0.24), (0.44, 0.37, 0.37), "pale", 10, 6),
        ("Segment5", (-1.34, 0, -0.08), (0.37, 0.31, 0.31), "body", 8, 5),
        ("Segment6", (-1.74, 0, -0.46), (0.30, 0.25, 0.25), "pale", 8, 5),
    ],
    eye=(1.52, 0.30),
    eye_r=(0.200, 0.215, 0.100),
    pupil_r=(0.142, 0.156, 0.050),
    cheek=(1.24, 0.06),
    mouth=[(1.90, 0.06), (1.82, 0.00), (1.72, -0.01), (1.64, 0.03)],
    lights=[(1.20, 0.84, 0.28), (0.55, 0.94, 0.26), (-0.15, 0.88, 0.24), (-0.80, 0.64, 0.21), (-1.34, 0.26, 0.18), (-1.74, -0.18, 0.16)],  # x, z, radius
)

TAIL = [(-1.70, -0.34, C), (-2.00, -0.20)] + scallops([(-2.50, -0.16), (-2.62, -0.80), (-2.20, -1.20)], 0.08) + [(-1.92, -0.84), (-1.66, -0.56, C)]
TAIL_SPINE = [(-1.86, -0.50), (-2.24, -0.70)]
PADDLE = [
    (0.00, -0.30, C), (0.08, 0.00), (0.06, 0.34), (-0.10, 0.60), (-0.34, 0.70), (-0.56, 0.56), (-0.58, 0.26),
    (-0.52, 0.00), (-0.48, -0.30, C),
]
PADDLE_SPINE = [(-0.24, -0.1), (-0.28, 0.36)]


def build(c):
    for name, centre, radii, colour, segs, rings in P["segments"]:
        c.blob(name, centre, radii, colour, segs=segs, rings=rings)
    c.fin("TailFan", TAIL, TAIL_SPINE, mid=0.18, tip=0.11)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        # long antennae that sweep back over the body, each with a round tip
        path = [(1.55, side * 0.20, 0.50), (1.80, side * 0.30, 0.95), (1.50, side * 0.40, 1.42), (0.80, side * 0.46, 1.66), (0.10, side * 0.48, 1.62)]
        c.add("Feeler" + tag, tube_bmesh(path, [0.09, 0.085, 0.078, 0.07, 0.07], segs=5), "fin", sharp=80)  # static: they arc far above their root
        # a tiny light on each tip, from Stage 1 on
        c.blob("FeelerLight" + tag, path[-1], (0.15, 0.15, 0.15), "glow", material="Neon", segs=6, rings=4, core=False)
    c.face(c.surf_ray, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.11, 0.075, 0.04))

    # Stage 2: a golden star crest on its head and a pair of paddles
    c.fin("CrestStar", star_outline(1.10, 0.98, 0.44, 0.19, 5, 1.5708), [(1.10, 0.86)], MID_PLANE, color="star", stage=2, mid=0.16, tip=0.16, smooth=False)
    c.fin_pair("Flipper", PADDLE, PADDLE_SPINE, (0.80, -0.40, 0.16), 28.0, sweep=55.0, stage=2, mid=0.18, tip=0.12)

    # Stage 3: a Neon light on every segment: a little galaxy on its back
    for i, (x, z, r) in enumerate(P["lights"]):
        c.blob("Glow" if i == 0 else "GlowLight%d" % (i + 1), (x, 0, z), (r, r, r), "glow", stage=3, material="Neon", segs=8, rings=5, core=False)
