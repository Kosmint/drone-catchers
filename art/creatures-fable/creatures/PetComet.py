"""Comet (special pet, Robux, #668): a warm gold kitten cub with a comet tail.

A baby cat: a big round head with round ears, a cream muzzle and chest, whiskers, big eyes and
rosy cheeks, a small body on four stubby legs with cream paws, a Neon star on its forehead and a
streaming comet tail behind it, orange at the edge and pale yellow inside, with two sparkles.
The comet tail is static on purpose: it is one shape from the rump to the tips, and the inner
streak and the sparkles sit on it (a moving part cannot carry a second coloured part).
A pet, not a catchable creature: no Stage 2 / Stage 3 extras (pets do not evolve). Delivered as
its own file, not in all_creatures.fbx. Budget: Legendary (pets are premium).
Unlike Comet Fox (a sky-blue fox with a pointed snout, pointed ears and a long straight icy tail)
it is warm gold, round-faced with round ears, head bigger than the body, and its tail rises in
flame tongues.
"""

from math import pi, radians

from kit import C, MID_PLANE, mouth_bmesh, star_outline, tube_bmesh

ID = "PetComet"
RARITY = "Legendary"  # the triangle budget only; pets have no rarity in Config/Creatures
ROOT_X = 0.0
ROOT_Z = 0.2

COLORS = {
    "body": (255, 200, 90),  # the design colour
    "cream": (255, 240, 204),
    "earin": (255, 168, 120),
    "nose": (240, 116, 128),
    "mouth": (168, 96, 34),
    "whisker": (196, 128, 46),
    "cheek": (255, 140, 140),
    "tail": (255, 138, 48),  # comet tail: orange edge
    "streak": (255, 238, 160),  # pale yellow core
    "star": (255, 250, 214),
}

HEAD = ((0.72, 0, 0.55), (0.92, 0.90, 0.86))
BODY = ((-0.40, 0, -0.12), (0.78, 0.64, 0.62))
LEGS = [(0.12, 0.30), (-0.80, 0.32)]  # x, |y|: front and back pair
# the comet tail: rises back from the rump and ends in three soft flame tongues (counter-clockwise)
TAIL = [
    (-0.90, 0.32, C), (-1.30, 0.60), (-1.75, 0.92), (-2.25, 1.20), (-2.70, 1.36), (-2.52, 1.08), (-2.95, 0.96),
    (-2.62, 0.74), (-2.92, 0.50), (-2.40, 0.36), (-1.90, 0.18), (-1.40, -0.02), (-0.90, -0.14, C),
]
TAIL_SPINE = [(-1.05, 0.10), (-1.75, 0.52), (-2.35, 0.80)]
STREAK = [(-1.25, 0.26, C), (-1.70, 0.56), (-2.15, 0.84), (-2.52, 0.98), (-2.32, 0.74), (-2.62, 0.62), (-2.10, 0.44), (-1.62, 0.20), (-1.25, 0.08, C)]
STREAK_SPINE = [(-1.38, 0.17), (-2.10, 0.60)]
SPARKS = [(-1.95, 1.10, 0.18), (-2.35, 0.30, 0.15)]  # x, z, radius: on the edge of the tail
STAR = (1.24, 1.24, 0.27)  # forehead star: x, z, radius (it stands half out of the head)


def build(c):
    c.blob("Body", BODY[0], BODY[1], "body", segs=14, rings=8)
    c.blob("Head", HEAD[0], HEAD[1], "body", segs=16, rings=10)
    c.blob("Muzzle", (1.48, 0, 0.28), (0.30, 0.36, 0.23), "cream", segs=10, rings=6)
    c.blob("Chest", (0.16, 0, -0.30), (0.40, 0.44, 0.36), "cream", segs=8, rings=6, core=False)
    c.blob("Nose", (1.76, 0, 0.38), (0.08, 0.11, 0.07), "nose", segs=8, rings=5, core=False)
    # round ears: short soft cones with a rounded tip, and the inner ear facing forward and out
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.add("Ear" + tag, tube_bmesh([(0.48, side * 0.40, 1.06), (0.46, side * 0.47, 1.34), (0.44, side * 0.50, 1.44)], [0.29, 0.26, 0.19], segs=8), "body", sharp=80)
        c.add("EarIn" + tag, tube_bmesh([(0.62, side * 0.48, 1.12), (0.60, side * 0.53, 1.32), (0.58, side * 0.55, 1.38)], [0.15, 0.13, 0.09], segs=6), "earin", sharp=80)
    for i, (x, w) in enumerate(LEGS):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.add("Leg%d%s" % (i + 1, tag), tube_bmesh([(x, side * w, -0.20), (x, side * w, -0.66)], [0.18, 0.17], segs=7), "body", sharp=80)
            c.blob("Paw%d%s" % (i + 1, tag), (x + 0.05, side * w, -0.72), (0.23, 0.19, 0.14), "cream", segs=8, rings=5, core=False)

    # the comet tail, its pale core and two sparkles (all static)
    c.fin("CometTail", TAIL, TAIL_SPINE, MID_PLANE, color="tail", mid=0.16, tip=0.10)
    c.fin("CometStreak", STREAK, STREAK_SPINE, MID_PLANE, color="streak", mid=0.24, tip=0.15)
    for i, (x, z, r) in enumerate(SPARKS):
        c.fin("Spark%d" % (i + 1), star_outline(x, z, r, r * 0.42, 4, 0.0), [(x - r * 0.3, z), (x + r * 0.3, z)], MID_PLANE,
              color="star", material="Neon", mid=0.26, tip=0.22, smooth=False)
    # the forehead star: five points, standing half out of the head at the front of the crown
    sx, sz, sr = STAR
    c.fin("StarMark", star_outline(sx, sz, sr, sr * 0.45, 5, pi / 2 - radians(35)), [(sx - 0.05, sz - 0.05), (sx + 0.05, sz + 0.05)], MID_PLANE,
          color="star", material="Neon", mid=0.30, tip=0.30, smooth=False)

    c.face(c.surf_ray, (1.12, 0.66), (0.26, 0.30, 0.12), (0.18, 0.22, 0.055), pupil_shift=(0.04, 0.0),
           cheek=(0.90, 0.34), cheek_r=(0.18, 0.11, 0.045), shine_r=0.055, shine_shift=(0.09, 0.09),
           mouth=[(1.72, 0.20), (1.66, 0.14), (1.58, 0.14), (1.52, 0.19)], mouth_kw=dict(half=0.024, out=0.016))
    # whiskers: two thin lines on each cheek, fanning back from the muzzle
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        for k, dz in enumerate((0.07, -0.05)):
            path = [(1.36, 0.26 + dz * 0.5), (1.22, 0.27 + dz), (1.08, 0.27 + dz * 1.6)]
            c.add("Whisker%d%s" % (k + 1, tag), mouth_bmesh(c.surf_ray, path, side, half=0.018, out=0.014), "whisker")
