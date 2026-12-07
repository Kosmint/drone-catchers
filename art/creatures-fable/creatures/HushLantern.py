"""Hush Lantern (Secret, Edge of Space, Drifter): "A paper-thin lantern that only lights up when the aurora sings."

A small paper lantern that floats on its own: pale aurora-mint paper with a big happy face
on the upper half, the lower half glowing mint-white (Neon) as if lit from inside,
thin teal ribs and caps (a tall chochin shape), a ring handle on top, two little violet fins
swept back and one violet tassel that sways underneath. Self-lit and pale, so it reads on the
deep navy Edge of Space sky.
Stage 2: an aurora ribbon streaming behind and a violet bow on the handle.
Stage 3 ("the aurora sings"): a Neon flame stands inside the ring handle and Neon aurora stars
light up on the paper.
Secret = the rarest find: the glow, the ring handle and the tassel make it read as special,
the face keeps it as cute as the rest of the roster.
"""

from kit import C, MID_PLANE, X, Y, Z, Vector, ellipsoid_bmesh, join_bmesh, ribbon_shape, star_outline, torus_bmesh, tube_bmesh

ID = "HushLantern"
RARITY = "Secret"
ROOT_X = 0.0
ROOT_Z = 0.0

COLORS = {
    "body": (200, 255, 235),  # config 200,255,235: the paper
    "belly": (150, 255, 212),  # Neon: the lit lower half of the paper, a little more mint than the paper
    "fin": (38, 150, 136),  # teal caps and handle
    "rib": (66, 186, 166),  # the thin paper ribs, lighter than the caps
    "violet": (150, 116, 236),  # fins, tassel, ribbon, bow
    "mouth": (28, 104, 96),
    "cheek": (255, 168, 196),
    "glow": (170, 255, 222),
    "star": (190, 160, 255),
}

# the lantern is a lathe about the vertical axis, taller than wide: (heights, radii)
UPPER = ([-0.30, 0.05, 0.45, 0.85, 1.14, 1.22], [1.01, 1.03, 0.97, 0.80, 0.56, 0.18])  # the last ring closes it under the cap
LOWER = ([-1.22, -1.14, -0.85, -0.55, -0.30], [0.18, 0.56, 0.80, 0.95, 1.01])
RIBS = [(-0.30, 1.01, 0.055), (0.85, 0.80, 0.045), (-0.85, 0.80, 0.045)]  # (height, radius, thickness)
HANDLE_Z = 1.74

FIN = [
    (0.00, -0.40, C), (0.18, 0.00), (0.18, 0.45), (-0.03, 0.78), (-0.36, 0.90), (-0.66, 0.72), (-0.72, 0.30),
    (-0.63, 0.00), (-0.57, -0.40, C),
]
FIN_SPINE = [(-0.27, -0.15), (-0.30, 0.48)]
# aurora ribbon: centre line (x, z, half width), long smooth waves, a fine tip
RIBBON = [(-0.55, 0.55, 0.15), (-1.30, 0.86, 0.20), (-2.05, 0.58, 0.18), (-2.80, 0.88, 0.13), (-3.40, 0.70, 0.05)]
# a bow on top of the handle: two lobes round a knot (mid plane, x and z)
BOW_R = [(0.06, 2.10), (0.22, 2.30), (0.42, 2.32), (0.48, 2.12), (0.36, 1.94), (0.06, 2.02)]
# Stage 3: a teardrop flame inside the handle ring, rooted in the cap
FLAME = [(0.0, 1.38, C), (0.16, 1.50), (0.20, 1.64), (0.14, 1.79), (0.02, 1.98, C), (-0.12, 1.79), (-0.18, 1.64), (-0.15, 1.50)]
FLAME_SPINE = [(0.01, 1.52), (0.01, 1.78)]
STARS = [(0.05, 0.70, 0.17), (-0.50, 0.36, 0.15), (-0.32, -0.62, 0.15)]  # x, z, radius (painted on the paper)


def bow_lobe(sign):
    """One bow lobe as a closed outline; sign = +1 forward, -1 back."""
    pts = [(sign * x, z) for (x, z) in BOW_R]
    if sign < 0:
        pts = pts[::-1]
    return [(pts[0][0], pts[0][1], C)] + pts[1:-1] + [(pts[-1][0], pts[-1][1], C)]


def build(c):
    heights, radii = UPPER
    c.add("Body", tube_bmesh([(0, 0, z) for z in heights], radii, segs=16), "body", sharp=50)
    heights, radii = LOWER
    c.add("Belly", tube_bmesh([(0, 0, z) for z in heights], radii, segs=16), "belly", material="Neon", sharp=50)
    # the inside test and the face use a smooth ellipsoid instead of the lathe: the flat shoulders
    # under the caps would give wrong inside/outside answers next to them
    c.add_core(ellipsoid_bmesh((0, 0, 0), (1.03, 1.03, 1.30), segs=24, rings=12))
    for i, (z, r, t) in enumerate(RIBS):
        c.add("Rib%d" % (i + 1), torus_bmesh((0, 0, z), (X, Y, Z), r, t, segs=20, tube=5), "rib", sharp=80)
    c.blob("CapTop", (0, 0, 1.24), (0.62, 0.62, 0.18), "fin", segs=16, rings=5, core=False)
    c.blob("CapBottom", (0, 0, -1.24), (0.62, 0.62, 0.18), "fin", segs=16, rings=5, core=False)
    # a ring handle on top, facing the camera
    c.add("Handle", torus_bmesh((0, 0, HANDLE_Z), (X, Z, Y), 0.36, 0.075, segs=16, tube=5), "fin", sharp=80)

    # two little fins swept back low on the flanks (they flap: "Flipper"), one tassel that sways ("Tendril")
    c.fin_pair("Flipper", FIN, FIN_SPINE, (-0.20, -0.78, -0.45), 22.0, sweep=62.0, color="violet", mid=0.18, tip=0.12)
    cord = tube_bmesh([(0, 0, -0.95), (0.02, 0, -1.50), (-0.02, 0, -1.78)], [0.06, 0.055, 0.05], segs=5)
    bob = ellipsoid_bmesh((-0.02, 0, -2.00), (0.17, 0.17, 0.27), segs=8, rings=5, axes=(Z, X, Y))
    c.add("TendrilTassel", join_bmesh([cord, bob]), "violet", sharp=80)

    c.face(c.surf_ray, (0.52, 0.30), (0.30, 0.32, 0.12), (0.21, 0.23, 0.055), cheek=(0.28, -0.08),
           mouth=[(0.94, 0.04), (0.87, -0.02), (0.78, -0.03), (0.70, 0.01)])

    # Stage 2: an aurora ribbon streaming behind and a bow on the handle
    x0 = RIBBON[0][0]
    outline, spine = ribbon_shape([(x - x0, z, w) for (x, z, w) in RIBBON], spine_step=2, rounds=2)
    c.fin("RibbonAurora", outline, spine, (Vector((x0, 0, 0)), X, Z), color="violet", stage=2, mid=0.12, tip=0.09, smooth=False)
    for sign, tag in ((1.0, "Front"), (-1.0, "Back")):
        c.fin("Bow" + tag, bow_lobe(sign), [(sign * 0.10, 2.10), (sign * 0.34, 2.16)], MID_PLANE, color="violet", stage=2, mid=0.16, tip=0.12)
    c.blob("BowKnot", (0, 0, 2.10), (0.12, 0.13, 0.12), "violet", stage=2, segs=8, rings=5, core=False)

    # Stage 3: the aurora sings: a flame in the handle and glowing stars on the paper
    c.fin("Glow", FLAME, FLAME_SPINE, MID_PLANE, color="glow", stage=3, material="Neon", mid=0.24, tip=0.16)
    for i, (x, z, r) in enumerate(STARS):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            q, n = c.surf_ray(x, z, side)
            t1 = (X - n * X.dot(n)).normalized()
            t2 = n.cross(t1)
            fr = (q - n * 0.03, t1, t2)
            c.fin("StarLight%d%s" % (i + 1, tag), star_outline(0, 0, r, r * 0.45, 4, 0.0), [(0, 0), (0.001, 0.0)], fr,
                  color="star", stage=3, material="Neon", rim=0.085, mid=0.10, tip=0.10, smooth=False)
