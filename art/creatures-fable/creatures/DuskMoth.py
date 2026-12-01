"""Dusk Moth (Common, Sunset Heights, Drifter): "Follows the last warm light of the day."

A plump moth: fuzzy body, two swept mauve forewings held up, two smaller scalloped peach
hindwings and ball-tipped antennae. Stage 2: a cream neck ruff and a tail tuft. Stage 3: a Neon lantern
tail with a crescent moon rising behind it.
"""

from kit import C, MID_PLANE, Profile, crescent_outline, tube_bmesh

ID = "DuskMoth"
RARITY = "Common"
ROOT_X = 0.2

COLORS = {
    # Sunset Heights is a mid magenta-violet sky: the moth has to be lighter than it, with one dark accent
    "body": (244, 200, 226),  # config 231,179,217, lifted
    "belly": (255, 236, 240),
    "wing": (214, 164, 244),  # light orchid
    "wing2": (255, 204, 160),  # the last warm light of the day
    "fin": (88, 44, 112),  # dark plum antennae: the dark accent
    "ruff": (242, 222, 238),
    "mouth": (130, 78, 150),
    "glow": (255, 180, 84),
    "moon": (255, 232, 160),
}

P = dict(
    body_keys=[
        (-1.20, 0.05, 0.05, 0.05), (-1.10, 0.26, 0.26, 0.26), (-0.80, 0.46, 0.46, 0.46), (-0.30, 0.60, 0.60, 0.60),
        (0.15, 0.68, 0.64, 0.68), (0.50, 0.70, 0.64, 0.70), (0.80, 0.62, 0.58, 0.64), (1.00, 0.62, 0.58, 0.64),
        (1.30, 0.58, 0.54, 0.60), (1.52, 0.42, 0.38, 0.43), (1.62, 0.24, 0.20, 0.24), (1.67, 0.04, 0.04, 0.04),
    ],
    zc_keys=[(-1.22, -0.20), (-0.50, -0.05), (0.20, 0.0), (1.68, 0.0)],  # the abdomen hangs a little
    belly_keys=[(-1.22, -0.28), (-0.50, -0.22), (0.40, -0.18), (1.20, -0.16), (1.60, -0.04), (1.68, 0.0)],
    ring_xs=[1.62, 1.50, 1.30, 1.05, 0.80, 0.50, 0.15, -0.20, -0.52, -0.80, -1.00, -1.13],
    eye=(1.22, 0.18),
    eye_r=(0.225, 0.240, 0.105),
    pupil_r=(0.158, 0.174, 0.050),
    cheek=(0.96, -0.14),
    mouth=[(1.62, -0.06), (1.54, -0.10), (1.45, -0.10), (1.38, -0.06)],
    # a collar behind the head: a strip of body colour stays between it and the eye
    ruff=[("RuffTop", (0.52, 0, 0.60), (0.30, 0.52, 0.30)), ("RuffR", (0.52, -0.56, 0.04), (0.30, 0.28, 0.46)), ("RuffL", (0.52, 0.56, 0.04), (0.30, 0.28, 0.46)), ("RuffChin", (0.52, 0, -0.52), (0.30, 0.50, 0.26))],
)

# forewing: a moth's swept triangle with a rounded tip
WING = [
    (0.00, -0.30, C), (0.16, 0.00), (0.40, 0.70), (0.42, 1.50), (0.20, 2.15), (-0.20, 2.36), (-0.56, 2.10),
    (-0.80, 1.40), (-0.86, 0.70), (-0.74, 0.00), (-0.66, -0.30, C),
]
WING_SPINE = [(-0.28, -0.1), (-0.24, 0.9), (-0.20, 1.7)]
# hindwing: smaller, with a scalloped edge, swept far back so a notch shows between the two
LOW = [
    (0.00, -0.45, C), (0.10, 0.00), (0.20, 0.50), (0.08, 1.00), (-0.20, 1.34, C), (-0.34, 1.08), (-0.56, 1.14, C),
    (-0.60, 0.80), (-0.80, 0.66, C), (-0.66, 0.30), (-0.56, 0.00), (-0.50, -0.45, C),
]
LOW_SPINE = [(-0.22, -0.2), (-0.22, 0.45), (-0.24, 0.95)]


def build(c):
    keys = [(x, top * 1.18, bottom * 1.14, w) for (x, top, bottom, w) in P["body_keys"]]  # a fuller body
    prof = Profile(keys, nose=(1.68, 0.0), tail=(-1.22, 0.0), pow_top=1.0, pow_bot=0.96, belly_keys=P["belly_keys"], zc_keys=P["zc_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    # both wing pairs are held up steeply, so neither can flatten into a bar at the bottom of a flap
    c.fin_pair("Wing", WING, WING_SPINE, (0.78, -0.36, 0.44), -50.0, sweep=26.0, color="wing", mid=0.12, tip=0.09)
    c.fin_pair("WingLow", LOW, LOW_SPINE, (0.05, -0.38, 0.28), -44.0, sweep=40.0, color="wing2", mid=0.12, tip=0.09, smooth=False)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        path = [(1.20, side * 0.16, 0.28), (1.30, side * 0.24, 0.70), (1.50, side * 0.30, 1.05), (1.78, side * 0.32, 1.20)]
        c.add("Antenna" + tag, tube_bmesh(path, [0.06, 0.055, 0.05, 0.11], segs=6), "fin", sharp=80)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.11, 0.075, 0.04))

    # Stage 2: a fluffy cream neck ruff and a tail tuft (fur, not more wings)
    for name, centre, radii in P["ruff"]:
        c.blob(name, centre, radii, "ruff", stage=2, segs=8, rings=5)
    c.blob("Tuft", (-1.26, 0, -0.20), (0.46, 0.40, 0.38), "ruff", stage=2, segs=8, rings=5)

    # Stage 3: a Neon lantern at the tail tip and a crescent moon on its head
    # the abdomen tapers into a glowing lantern (a lathe along the tail)
    path = [(-0.86, 0, -0.10), (-1.12, 0, -0.17), (-1.40, 0, -0.24), (-1.66, 0, -0.30), (-1.86, 0, -0.35)]
    c.add("Glow", tube_bmesh(path, [0.36, 0.52, 0.54, 0.44, 0.24], segs=10), "glow", stage=3, material="Neon", sharp=80, core=True)
    # the moon rises behind it: a fat crescent standing on the lantern, clear of the wings
    c.fin("CrestMoon", crescent_outline(-1.52, 0.80, 0.66, 0.44, 105, 285, 8), [(-1.80, 0.26), (-2.06, 0.72)], MID_PLANE, color="moon", stage=3, material="Neon", mid=0.15, tip=0.13, smooth=False)
