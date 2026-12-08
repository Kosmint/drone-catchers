"""Luna (special pet, Robux, #668): a sleepy pale violet moon bunny cub.

A baby bunny: a big round head with half-closed sleepy eyes, a small pale muzzle with a pink
nose, rosy cheeks and tiny star freckles, a glowing Neon crescent moon on its forehead (both
sides), long soft ears lying back over its head, a small body with round haunches, big hind feet
and little front paws, and a cotton tail that wags (`Tail`).
The ears are static on purpose: each carries a pink inner ear (a moving part cannot carry a
second coloured part), and lying back they would hinge far from their root.
A pet, not a catchable creature: no Stage 2 / Stage 3 extras (pets do not evolve). Delivered as
its own file, not in all_creatures.fbx. Budget: Legendary (pets are premium).
Unlike Lunar Jelly (a pale-blue jellyfish bell with tentacles) it is a cub: head bigger than the
body, ears, legs, sleepy eyes.
"""

from math import pi, sin

from kit import X, crescent_outline, ellipsoid_bmesh, join_bmesh, star_outline, tube_bmesh

ID = "PetLuna"
RARITY = "Legendary"  # the triangle budget only; pets have no rarity in Config/Creatures
ROOT_X = 0.0
ROOT_Z = 0.2

COLORS = {
    "body": (200, 185, 255),  # the design colour
    "muzzle": (232, 224, 255),
    "lid": (216, 204, 255),  # a soft, lighter eyelid: sleepy, not grumpy
    "earin": (255, 190, 226),
    "nose": (255, 140, 190),
    "mouth": (112, 86, 182),
    "cheek": (255, 160, 206),
    "tail": (246, 242, 255),
    "freckle": (255, 238, 170),
    "moon": (255, 240, 168),  # Neon: the glow accent
}

HEAD = ((0.72, 0, 0.52), (0.92, 0.90, 0.86))
BODY = ((-0.40, 0, -0.14), (0.78, 0.66, 0.62))
# long ears lying back over the head: a centre line (x, z) per ear, |y| and radii along it
EAR_PATH = [(0.50, 1.10), (0.34, 1.54), (0.02, 1.84), (-0.42, 1.92), (-0.80, 1.78)]
EAR_R = [0.18, 0.21, 0.21, 0.17, 0.10]
EAR_Y = [0.30, 0.34, 0.38, 0.40, 0.41]
MOON = (0.86, 1.10, 0.21, 0.13)  # crescent on the forehead: x, z, radius, thickness
FRECKLES = [(0.70, 0.40, 0.075), (0.76, 0.22, 0.065), (0.62, 0.28, 0.06)]  # x, z, radius


def surface_frame(c, x, z, side, sink=0.03):
    """A frame lying on the body surface at (x, z): origin, forward tangent, up tangent."""
    q, n = c.surf_ray(x, z, side)
    t1 = (X - n * X.dot(n)).normalized()
    t2 = n.cross(t1)
    if t2.z < 0:
        t2 = -t2
    return q - n * sink, t1, t2


def build(c):
    c.blob("Body", BODY[0], BODY[1], "body", segs=14, rings=8)
    c.blob("Head", HEAD[0], HEAD[1], "body", segs=16, rings=10)
    c.blob("Muzzle", (1.48, 0, 0.26), (0.28, 0.34, 0.22), "muzzle", segs=10, rings=6)
    c.blob("Nose", (1.74, 0, 0.36), (0.08, 0.11, 0.07), "nose", segs=8, rings=5, core=False)
    for side, tag, lift in ((-1.0, "R", 0.0), (1.0, "L", 0.14)):
        path = [(x, side * y, z + lift * k / 4) for k, ((x, z), y) in enumerate(zip(EAR_PATH, EAR_Y))]
        c.add("Ear" + tag, tube_bmesh(path, EAR_R, segs=10, squash=0.5), "body", sharp=80)
        inner = [(x, side * (y + 0.06), z + lift * k / 4) for k, ((x, z), y) in enumerate(zip(EAR_PATH[:4], EAR_Y[:4]))]
        c.add("EarIn" + tag, tube_bmesh(inner, [r * 0.55 for r in EAR_R[:4]], segs=6, squash=0.5), "earin", sharp=80)
    # little front paws, and round haunches with big bunny feet behind
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        c.add("Paw" + tag, tube_bmesh([(0.18, side * 0.28, -0.24), (0.22, side * 0.30, -0.62), (0.30, side * 0.30, -0.70)], [0.15, 0.14, 0.13], segs=7), "body", sharp=80)
        haunch = ellipsoid_bmesh((-0.62, side * 0.40, -0.26), (0.44, 0.24, 0.40), segs=10, rings=6)
        foot = ellipsoid_bmesh((-0.42, side * 0.38, -0.70), (0.40, 0.17, 0.14), segs=10, rings=5)
        c.add("Haunch" + tag, join_bmesh([haunch, foot]), "body", sharp=80)
    # a cotton tail that wags
    c.blob("Tail", (-1.18, 0, 0.04), (0.27, 0.29, 0.29), "tail", segs=10, rings=6, core=False)

    c.face(c.surf_ray, (1.12, 0.62), (0.26, 0.29, 0.12), (0.18, 0.21, 0.055), pupil_shift=(0.04, -0.06),
           cheek=(0.92, 0.30), cheek_r=(0.17, 0.10, 0.045), lid=0.42, lid_color="lid", shine_r=0.045, shine_shift=(0.10, -0.05),
           mouth=[(1.70, 0.18), (1.64, 0.12), (1.57, 0.12), (1.51, 0.16)], mouth_kw=dict(half=0.024, out=0.016))
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        mx, mz, mr, mt = MOON
        # a crescent opening forward; its ridge runs through the middle of the band
        ridge = [(-(mr - mt * 0.45 * sin(pi * t)) * 0.94, (t - 0.5) * mr * 0.9) for t in (0.3, 0.7)]
        c.fin("MoonMark" + tag, crescent_outline(0, 0, mr, mt, 105, 285, 8), ridge, surface_frame(c, mx, mz, side),
              color="moon", material="Neon", rim=0.085, mid=0.10, tip=0.10, smooth=False)
        for i, (x, z, r) in enumerate(FRECKLES):
            c.fin("Freckle%d%s" % (i + 1, tag), star_outline(0, 0, r, r * 0.45, 4, 0.0), [(0, 0), (0.001, 0.0)], surface_frame(c, x, z, side),
                  color="freckle", rim=0.085, mid=0.10, tip=0.10, smooth=False)
