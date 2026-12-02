"""Lunar Jelly (Uncommon, Moon Approach, Drifter): "Glows softly like moonlight and drifts without a care."

A small, tall moon jellyfish: a round pale-blue bell, a glowing Neon moon-core hanging under it,
a soft rim band and five short wavy tentacles. Self-lit, so it reads on the black sky.
Stage 2: a scalloped skirt of little lobes round the rim. Stage 3: a Neon crescent moon on top
of the bell and a glowing ring under the bell.
Unlike the Frost Drifter (a wide, heavy ice bell) it is tall, light and round, with no crystals.
"""

from math import cos, radians, sin

from kit import MID_PLANE, X, Y, Z, crescent_outline, round_path, torus_bmesh, tube_bmesh

ID = "LunarJelly"
RARITY = "Uncommon"
ROOT_X = 0.0
ROOT_Z = 0.4

COLORS = {
    "body": (190, 215, 255),  # config 190,215,255
    "belly": (226, 238, 255),
    "rim": (150, 182, 246),
    "fin": (166, 196, 252),
    "skirt": (212, 228, 255),
    "mouth": (70, 96, 170),
    "cheek": (255, 176, 210),
    "glow": (214, 238, 255),
    "moon": (255, 240, 170),
}

BELL = ([1.70, 1.58, 1.30, 0.86, 0.36, 0.02, -0.10], [0.30, 0.82, 1.14, 1.26, 1.20, 1.04, 0.80])
UNDER = ([0.02, -0.14, -0.28], [0.98, 0.80, 0.40])
TENDRILS = [(0.72, -0.25), (0.20, 0.70), (-0.45, -0.60), (-0.75, 0.25), (0.35, 0.40)]
LOBES = (0, 45, 90, 135, 180, 225, 270, 315)


def build(c):
    heights, radii = BELL
    c.add("Body", tube_bmesh([(0, 0, z) for z in heights], radii, segs=14), "body", core=True, sharp=50)
    heights, radii = UNDER
    c.add("Belly", tube_bmesh([(0, 0, z) for z in heights], radii, segs=14), "belly", core=True, sharp=50)
    c.add("RimBand", torus_bmesh((0, 0, 0.02), (X, Y, Z), 1.04, 0.08, segs=18, tube=5), "rim", sharp=80)
    # the glowing moon-core hangs just under the bell
    c.blob("CoreLight", (0.0, 0.0, -0.52), (0.46, 0.46, 0.42), "glow", material="Neon", segs=10, rings=6, core=False)

    # five short wavy tentacles (they sway: "Tendril")
    for i, (x, y) in enumerate(TENDRILS):
        path = round_path([(x, y, 0.10), (x + 0.12, y, -0.62), (x - 0.12, y, -1.06), (x + 0.08, y, -1.46)])
        thick = [0.14 - 0.10 * k / (len(path) - 1) for k in range(len(path))]
        c.add("Tendril%d" % (i + 1), tube_bmesh(path, thick, segs=5), "fin", sharp=80)

    c.face(c.surf_ray, (0.70, 0.86), (0.26, 0.28, 0.11), (0.18, 0.20, 0.05), cheek=(0.48, 0.62), mouth=[(1.02, 0.66), (0.94, 0.60), (0.84, 0.59), (0.76, 0.63)])

    # Stage 2: a scalloped skirt round the rim
    for i, ang in enumerate(LOBES):
        a = radians(ang)
        c.blob("Skirt%d" % (i + 1), (1.02 * cos(a), 1.02 * sin(a), -0.10), (0.26, 0.26, 0.16), "skirt", stage=2, segs=6, rings=4, core=False)

    # Stage 3: a crescent moon stands on the bell, and a glowing ring under the bell
    c.fin("CrestMoon", crescent_outline(-0.10, 2.06, 0.52, 0.36, 105, 285, 8), [(-0.32, 1.63), (-0.53, 2.00)], MID_PLANE, color="moon", stage=3, material="Neon", mid=0.13, tip=0.11, smooth=False)
    c.add("Glow", torus_bmesh((0, 0, -0.52), (X, Y, Z), 0.46, 0.08, segs=18, tube=5), "glow", stage=3, material="Neon", sharp=80)
