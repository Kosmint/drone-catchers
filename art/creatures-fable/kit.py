"""Shared style kit for the Drone Catchers creatures (headless Blender 5.3).

Every creature module in creatures/<Id>.py has a parameter table and a build(c) function that
only calls this kit, so one fix here re-runs for every creature. The FBX export settings live in
EXPORT below and nowhere else.

Axes, as the model ends up in Roblox after Studio's 3D Importer:
    Blender +X = Roblox +X (head)
    Blender +Z = Roblox +Y (up)
    Blender -Y = Roblox +Z (the creature's right side; the flight camera sits at +Z)
The importer turns an FBX half a turn about the up axis (measured in Studio on 2026-11-30:
every position came out as (-x, y, -z)). So the meshes are written into the file turned half a
turn the other way (TO_FILE below); every node in the file is identity.
1 Blender unit = 1 stud. Each file carries a 1x1x1 cube `ScaleRef` to check that after import.

Code contract the kit enforces (CreatureLook, CreatureIdle, CreatureIdleRunner, ModifierFx):
    - a `Root` cube at the origin, every part a separate closed mesh, extras in Stage2 / Stage3;
    - animated parts are named with the CreatureIdle prefixes and hinge where the runner would
      put the hinge; their root must stay inside the body at +-20 degrees;
    - static parts must intersect another static part (nothing detached);
    - no textures, no vertex colours: one object per colour region.
"""

import json
import math
import os
from math import cos, pi, radians, sin

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from mathutils.geometry import delaunay_2d_cdt

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")

# --------------------------------------------------------------------------------------
# One place for the things a Studio test may force us to change
# --------------------------------------------------------------------------------------
EXPORT = dict(
    use_selection=True,
    object_types={"EMPTY", "MESH"},
    global_scale=1.0,
    apply_unit_scale=True,
    apply_scale_options="FBX_SCALE_ALL",
    use_space_transform=False,  # meshes are pre-rotated by TO_FILE instead, see export_fbx()
    bake_space_transform=False,
    axis_forward="-Z",
    axis_up="Y",
    use_mesh_modifiers=True,
    mesh_smooth_type="OFF",
    colors_type="NONE",
    use_triangles=True,
    use_custom_props=False,
    add_leaf_bones=False,
    bake_anim=False,
    path_mode="STRIP",
    embed_textures=False,
)
TO_ROBLOX = Matrix.Rotation(radians(-90.0), 4, "X")  # Blender (x, y, z) -> Roblox space (x, z, -y)
# What Studio's 3D Importer does to the file's coordinates: a half turn about the up axis,
# (x, y, z) -> (-x, y, -z). Measured on all 17 creatures (2026-11-30); sizes and scale were right.
ROBLOX_IMPORT_TURN = Matrix.Rotation(radians(180.0), 4, "Y")
# What is written into the FBX, so that after the import the model is in Roblox space:
# Blender (x, y, z) -> file (-x, z, y). Two rotations, so nothing is mirrored.
TO_FILE = ROBLOX_IMPORT_TURN.inverted() @ TO_ROBLOX
# One size knob for the whole roster. The creature tables are drawn at about 4.5 studs for a
# Common; the Studio test (2026-11-30) showed them at 55-70 % of the old models in flight, so
# every model is scaled about Root when it is assembled. Positions, hinges, sizes and the
# all-in-one grid in the part tables are all in the scaled space; triangle counts do not change.
GLOBAL_SCALE = 1.35
SMOOTH_ANGLE = 42.0  # default crease angle for smooth shading
FIN_SHARP = 180.0  # fins are shaded fully smooth, so the thin rim reads as a soft rounded edge
FIN_RIM = 0.085  # minimum fin thickness (>= 0.08)

STAGE_SCALE = {1: 1.0, 2: 1.15, 3: 1.3}  # CreatureLook.SCALE (applied by code; here only for renders)
GAME_YAW = 12.0  # CreatureSimClient YAW_RIGHT
GAME_PITCH = 10.0  # CreatureSimClient CAM_PITCH
CAM_DIST = 31.0 / math.tan(radians(17.5))  # 62 studs visible at FOV 35 -> 98.3 studs
CAM_RISE = 0.06  # CameraController: eye = look + (0, d*0.06, d)
PX_PER_STUD = 1080.0 / 62.0  # 1:1 on a 1080p screen

BUDGETS = {  # rarity -> (Stage 1 triangles, with the stage extras)
    "Common": (1500, 2000),
    "Uncommon": (1500, 2000),
    "Rare": (1800, 2400),
    "Epic": (1800, 2400),
    "Legendary": (2500, 3200),
    "Mythic": (3000, 3800),
    # the rarities between Mythic and Secret have no creature model yet; Secret (the two hidden
    # finds, #593/#602) gets one step above Mythic
    "Secret": (3200, 4000),
}

BASE_COLORS = {
    "eye": (246, 248, 250),
    "pupil": (26, 32, 46),
    "shine": (255, 255, 255),
    "cheek": (255, 176, 158),
}

IDLE = [  # CreatureIdle.PREFIXES: prefix, axis in Roblox Root space, amplitude in degrees
    ("Wing", "X", 16), ("Flipper", "X", 16), ("Fin", "Z", 14), ("Dorsal", "Z", 14), ("TailFan", "Z", 10),
    ("Tail", "Z", 10), ("Fluke", "Z", 10), ("Ribbon", "Z", 9), ("Tendril", "Z", 9), ("Antenna", "Z", 9),
]

X = Vector((1, 0, 0))
Y = Vector((0, 1, 0))
Z = Vector((0, 0, 1))
MID_PLANE = (Vector((0, 0, 0)), X, Z)  # outlines given as (x, z) on the body's mid plane
C = "c"  # marks a sharp corner in an outline


# --------------------------------------------------------------------------------------
# Curves and outlines
# --------------------------------------------------------------------------------------
def sgn(v):
    return -1.0 if v < 0 else 1.0


def pchip(xs, ys):
    """Monotone cubic through the keys (no overshoot); returns f(x)."""
    xs = np.asarray(xs, float)
    ys = np.asarray(ys, float)
    h = np.diff(xs)
    d = np.diff(ys) / h
    m = np.zeros_like(ys)
    m[0], m[-1] = d[0], d[-1]
    for i in range(1, len(xs) - 1):
        if d[i - 1] * d[i] > 0:
            w1, w2 = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])

    def f(x):
        x = min(max(x, xs[0]), xs[-1])
        i = int(min(max(np.searchsorted(xs, x) - 1, 0), len(xs) - 2))
        t = (x - xs[i]) / h[i]
        t2, t3 = t * t, t * t * t
        return float(
            (2 * t3 - 3 * t2 + 1) * ys[i]
            + (t3 - 2 * t2 + t) * h[i] * m[i]
            + (-2 * t3 + 3 * t2) * ys[i + 1]
            + (t3 - t2) * h[i] * m[i + 1]
        )

    return f


def scallops(tips, sag, n=2):
    """Pointed fin rays joined by concave webbing: outline points from tips[0] to tips[-1].

    The outline runs counter-clockwise, so the webbing sags to the left of the travel direction.
    """
    out = []
    for a, b in zip(tips[:-1], tips[1:]):
        a2, b2 = Vector(a), Vector(b)
        chord = b2 - a2
        inward = Vector((-chord.y, chord.x)).normalized()
        out.append((a[0], a[1], C))
        for k in range(1, n + 1):
            t = k / (n + 1)
            q = a2 + chord * t + inward * (sag * 4 * t * (1 - t))
            out.append((q.x, q.y, C))
    out.append((tips[-1][0], tips[-1][1], C))
    return out


def smooth_outline(points, min_len=0.30):
    """Round a control polygon: long edges get a Catmull-Rom mid point; "c" points stay sharp."""
    n = len(points)
    pts = [Vector((p[0], p[1])) for p in points]
    corner = [len(p) > 2 for p in points]
    out = []
    for i in range(n):
        j = (i + 1) % n
        p1, p2 = pts[i], pts[j]
        out.append((p1.x, p1.y))
        if (corner[i] and corner[j]) or (p2 - p1).length < min_len:
            continue
        p0 = pts[i - 1] if not corner[i] else p1 * 2 - p2
        p3 = pts[(i + 2) % n] if not corner[j] else p2 * 2 - p1
        m = (p1 * 9 + p2 * 9 - p0 - p3) / 16
        out.append((m.x, m.y))
    return out


def round_path(keys):
    """Catmull-Rom mid points for a list of vectors/tuples of any length (open path)."""
    dense = []
    for i in range(len(keys) - 1):
        k1, k2 = Vector(keys[i]), Vector(keys[i + 1])
        k0 = Vector(keys[i - 1]) if i > 0 else k1 * 2 - k2
        k3 = Vector(keys[i + 2]) if i + 2 < len(keys) else k2 * 2 - k1
        dense.append(k1)
        dense.append((k1 * 9 + k2 * 9 - k0 - k3) / 16)
    dense.append(Vector(keys[-1]))
    return dense


def ribbon_shape(keys, zsign=1.0, spine_from=2, spine_step=3, rounds=1):
    """Band outline + ridge from a centre line (x, z, half width), rounded with Catmull-Rom
    (`rounds` times: 2 gives long smooth waves)."""
    dense = keys
    for _ in range(rounds):
        dense = round_path(dense)
    pts = [Vector((k.x, k.y * zsign)) for k in dense]
    top, bot = [], []
    for i, p in enumerate(pts):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, len(pts) - 1)]
        t = (b - a).normalized()
        nrm = Vector((-t.y, t.x))
        w = dense[i].z
        top.append(tuple(p + nrm * w))
        bot.append(tuple(p - nrm * w))
    end = pts[-1] + (pts[-1] - pts[-2]).normalized() * 0.14
    # the ridge starts behind the root, never on the outline; tight curls need spine_step=1
    spine = [tuple(pts[i]) for i in range(spine_from, len(pts), spine_step)]
    return top + [tuple(end)] + bot[::-1], spine


# --------------------------------------------------------------------------------------
# Body profile: a lofted torpedo with superellipse sections
# --------------------------------------------------------------------------------------
class Profile:
    """keys = (x, top height, bottom depth (positive), half width), ascending x.

    pow_top / pow_bot: section exponents (1 = ellipse, lower = boxier).
    belly_keys = (x, z): the height of the belly colour edge on the flank; None = one colour.
    zc_keys = (x, z): optional lift of the centre line (a curved back, a raised tail).
    """

    def __init__(self, keys, nose, tail, pow_top=0.94, pow_bot=0.80, belly_keys=None, zc_keys=None):
        self.keys = keys
        xs = [k[0] for k in keys]
        self.HT = pchip(xs, [k[1] for k in keys])
        self.HB = pchip(xs, [k[2] for k in keys])
        self.HW = pchip(xs, [k[3] for k in keys])
        self.ZB = pchip([k[0] for k in belly_keys], [k[1] for k in belly_keys]) if belly_keys else None
        self.ZC = pchip([k[0] for k in zc_keys], [k[1] for k in zc_keys]) if zc_keys else (lambda x: 0.0)
        self.pow_top, self.pow_bot = pow_top, pow_bot
        self.x_min, self.x_max = xs[0], xs[-1]
        self.nose = Vector((nose[0], 0, nose[1] + self.ZC(nose[0])))
        self.tail = Vector((tail[0], 0, tail[1] + self.ZC(tail[0])))

    def section_point(self, x, a):
        """Point on the cross-section at x for angle a (0 = +Y side, pi/2 = top)."""
        c, s = cos(a), sin(a)
        p = self.pow_top if s >= 0 else self.pow_bot
        y = self.HW(x) * sgn(c) * abs(c) ** p
        z = (self.HT(x) if s >= 0 else self.HB(x)) * sgn(s) * abs(s) ** p
        return Vector((x, y, z + self.ZC(x)))

    def _half(self, x, zr):
        return (self.HT(x), 2.0 / self.pow_top) if zr >= 0 else (self.HB(x), 2.0 / self.pow_bot)

    def level(self, x, y, z):
        """< 1 inside the body, 1 on the surface."""
        if x > self.x_max or x < self.x_min:
            return 9.0
        zr = z - self.ZC(x)
        h, e = self._half(x, zr)
        return abs(y / self.HW(x)) ** e + abs(zr / h) ** e

    def surface_y(self, x, z):
        """Half width of the body at (x, z), i.e. |y| of the flank surface."""
        zr = z - self.ZC(x)
        h, e = self._half(x, zr)
        r = 1.0 - abs(zr / h) ** e
        return self.HW(x) * max(r, 0.0) ** (1.0 / e)

    def normal(self, x, y, z):
        eps = 1e-3
        g = Vector(
            (
                self.level(x + eps, y, z) - self.level(x - eps, y, z),
                self.level(x, y + eps, z) - self.level(x, y - eps, z),
                self.level(x, y, z + eps) - self.level(x, y, z - eps),
            )
        )
        return g.normalized()

    def surf(self, x, z, side):
        """Surface point and normal on the flank (side -1 = camera side, +1 = far side)."""
        y = self.surface_y(x, z) * side
        return Vector((x, y, z)), self.normal(x, y, z)

    def boundary_angle(self, x):
        """Section angle where the belly colour edge sits (negative = below the mid line)."""
        zb = self.ZB(x) - self.ZC(x)
        if zb >= 0:
            return math.asin(min((zb / self.HT(x)) ** (1 / self.pow_top), 0.95))
        return -math.asin(min((-zb / self.HB(x)) ** (1 / self.pow_bot), 0.95))

    def split_loops(self, ring_xs, top_segs, belly_segs):
        top, belly = [], []
        for x in ring_xs:
            ab = self.boundary_angle(x)
            top.append([self.section_point(x, ab + (pi - 2 * ab) * i / top_segs) for i in range(top_segs + 1)])
            belly.append([self.section_point(x, (pi - ab) + (pi + 2 * ab) * i / belly_segs) for i in range(belly_segs + 1)])
        return top, belly

    def full_loops(self, ring_xs, segs, scale=None):
        loops = []
        for i, x in enumerate(ring_xs):
            k = scale[i] if scale else 1.0
            zc = self.ZC(x)
            loops.append([Vector((x, q.y * k, (q.z - zc) * k + zc)) for q in (self.section_point(x, 2 * pi * j / segs) for j in range(segs))])
        return loops


# --------------------------------------------------------------------------------------
# Mesh builders (all return a bmesh of one closed solid)
# --------------------------------------------------------------------------------------
def loft(loops, pole_a, pole_b):
    """Closed loops of equal length joined in order, fanned to a pole at each end."""
    bm = bmesh.new()
    rings = [[bm.verts.new(p) for p in loop] for loop in loops]
    n = len(rings[0])
    for r0, r1 in zip(rings[:-1], rings[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((r0[i], r0[j], r1[j], r1[i]))
    for ring, pole in ((rings[0], pole_a), (rings[-1], pole_b)):
        pv = bm.verts.new(pole)
        for i in range(n):
            bm.faces.new((ring[i], ring[(i + 1) % n], pv))
    return bm


def fin_bmesh(outline, spine, frame, rim=FIN_RIM, mid=0.20, tip=0.11, bend=0.0, cup=0.0, smooth=True):
    """A fin blade from a 2D outline: thickest along `spine` (mid at its first point, tip at its
    farthest), `rim` thick at the edge. With smooth shading this reads as a soft lens, not a slab.

    frame = (origin, e_u, e_v): outline (u, v) -> origin + u*e_u + v*e_v; thickness along e_u x e_v.
    spine is a polyline along the ridge (a repeated point makes a branch, e.g. a forked tail).
    bend curls the tip along the thickness axis (studs at the far end of v); cup bows the fin
    across its chord (studs at the trailing edge).
    """
    origin, e_u, e_v = frame
    e_n = e_u.cross(e_v).normalized()
    if smooth:
        outline = smooth_outline(outline)
    outer = [Vector((q[0], q[1])) for q in outline]
    uniq = []
    for q in spine:
        if q not in uniq:
            uniq.append(q)
    n = len(outer)
    ridge = sorted({tuple(sorted((n + uniq.index(a), n + uniq.index(b)))) for a, b in zip(spine[:-1], spine[1:]) if a != b})
    coords = outer + [Vector(q) for q in uniq]
    # constrained Delaunay: triangles inside the outline, with the ridge as fixed edges
    verts, _, faces, orig, _, _ = delaunay_2d_cdt(coords, ridge, [list(range(n))], 1, 1e-5)
    if len(verts) != len(coords):
        raise RuntimeError("fin outline or spine self-intersects (%d -> %d points)" % (len(coords), len(verts)))
    index = [o[0] for o in orig]  # output vertex -> input point
    root = Vector(uniq[0])
    far = max((Vector(q) - root).length for q in uniq) or 1.0

    def thick(k):
        if k < n:
            return rim
        t = (coords[k] - root).length / far
        return mid + (tip - mid) * t

    bm = bmesh.new()
    sides = []
    for sign in (1.0, -1.0):
        vs = [bm.verts.new((v.x, sign * thick(index[i]) / 2, v.y)) for i, v in enumerate(verts)]
        for f in faces:
            bm.faces.new([vs[i] for i in f])
        sides.append({index[i]: vs[i] for i in range(len(verts))})
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((sides[0][i], sides[0][j], sides[1][j], sides[1][i]))
    us = [q.x for q in outer]
    vv_all = [q.y for q in outer]
    umin, umax, vmax = min(us), max(us), max(vv_all)
    for v in bm.verts:
        u, nn, vv = v.co.x, v.co.y, v.co.z
        if bend:
            t = max(vv, 0.0) / max(vmax, 1e-6)
            nn += bend * t * t
        if cup:
            t = (umax - u) / max(umax - umin, 1e-6)
            nn += cup * t * t * max(vv, 0.0) / max(vmax, 1e-6)
        v.co = origin + e_u * u + e_v * vv + e_n * nn
    return bm


def lens_bmesh(center, axes, radii, segs=12, back=1.0):
    """Low-poly lens: a dome toward n (pole, mid ring, rim) and a cone behind it that stays embedded.

    axes = (t1, t2, n) unit vectors; radii = (along t1, along t2, depth along n).
    """
    t1, t2, n = axes
    bm = bmesh.new()
    front = bm.verts.new(center + n * radii[2])
    rear = bm.verts.new(center - n * radii[2] * back)
    rings = []
    for lat in (radians(50), 0.0):
        ring = []
        for i in range(segs):
            a = 2 * pi * i / segs
            ring.append(bm.verts.new(center + t1 * (cos(a) * cos(lat) * radii[0]) + t2 * (sin(a) * cos(lat) * radii[1]) + n * (sin(lat) * radii[2])))
        rings.append(ring)
    for i in range(segs):
        j = (i + 1) % segs
        bm.faces.new((front, rings[0][i], rings[0][j]))
        bm.faces.new((rings[0][i], rings[1][i], rings[1][j], rings[0][j]))
        bm.faces.new((rings[1][i], rear, rings[1][j]))
    return bm


def ellipsoid_bmesh(center, radii, segs=12, rings=7, axes=(X, Y, Z)):
    """Smooth low-poly ellipsoid with its poles along axes[0] (so the poles hide front and back)."""
    a0, a1, a2 = axes
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0)
    c = Vector(center)
    for v in bm.verts:
        v.co = c + a0 * (v.co.z * radii[0]) + a1 * (v.co.x * radii[1]) + a2 * (v.co.y * radii[2])
    return bm


def tube_bmesh(path, radii, segs=6, squash=1.0):
    """A tapered tube along a path of points (horns, antennae, stalks, tentacles).

    radii: one radius per path point. squash < 1 flattens it sideways (along Y).
    """
    pts = [Vector(q) for q in path]
    loops = []
    for i, q in enumerate(pts):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, len(pts) - 1)]
        t = (b - a).normalized()
        side = t.cross(Z)
        if side.length < 1e-4:
            side = t.cross(X)
        side.normalize()
        up = side.cross(t).normalized()
        loops.append([q + side * (cos(2 * pi * j / segs) * radii[i] * squash) + up * (sin(2 * pi * j / segs) * radii[i]) for j in range(segs)])
    first = pts[0] - (pts[1] - pts[0]).normalized() * radii[0] * 0.5
    last = pts[-1] + (pts[-1] - pts[-2]).normalized() * radii[-1] * 0.8
    return loft(loops, first, last)


def mouth_bmesh(surf, path, side, half=0.021, out=0.012, depth=0.035):
    """A thin smile line laid on the surface: rectangular sections along a path of (x, z)."""
    pts = [surf(x, z, side) for x, z in path]
    loops = []
    for i, (q, n) in enumerate(pts):
        a = pts[max(i - 1, 0)][0]
        b = pts[min(i + 1, len(pts) - 1)][0]
        along = (b - a).normalized()
        up = n.cross(along).normalized()
        w = half * (0.55 if i in (0, len(pts) - 1) else 1.0)
        loops.append([q + up * w + n * out, q - up * w + n * out, q - up * w - n * depth, q + up * w - n * depth])
    first = pts[0][0] + (pts[0][0] - pts[1][0]).normalized() * 0.03 - pts[0][1] * 0.01
    last = pts[-1][0] + (pts[-1][0] - pts[-2][0]).normalized() * 0.03 - pts[-1][1] * 0.01
    return loft(loops, first, last)


def torus_bmesh(center, axes, big_r, small_r, segs=16, tube=6):
    """A ring: axes = (a, b, n), the ring lies in the plane of a and b."""
    a, b, n = axes
    c = Vector(center)
    bm = bmesh.new()
    rings = []
    for i in range(segs):
        t = 2 * pi * i / segs
        out = a * cos(t) + b * sin(t)
        rings.append([bm.verts.new(c + out * (big_r + small_r * cos(2 * pi * j / tube)) + n * (small_r * sin(2 * pi * j / tube))) for j in range(tube)])
    for i in range(segs):
        r0, r1 = rings[i], rings[(i + 1) % segs]
        for j in range(tube):
            k = (j + 1) % tube
            bm.faces.new((r0[j], r0[k], r1[k], r1[j]))
    return bm


def crescent_outline(cx, cz, radius, thick, a0, a1, n=8):
    """A crescent in the mid plane: an arc from a0 to a1 degrees (counter-clockwise), `thick` wide
    in the middle and pointed at both ends."""
    outer, inner = [], []
    for i in range(n + 1):
        t = i / n
        a = radians(a0 + (a1 - a0) * t)
        outer.append((cx + radius * cos(a), cz + radius * sin(a), C))
        if 0 < i < n:
            r2 = radius - thick * sin(pi * t)
            inner.append((cx + r2 * cos(a), cz + r2 * sin(a), C))
    return outer + inner[::-1]


def star_outline(cx, cz, r_out, r_in, points, phase=0.0):
    """Counter-clockwise star polygon (sun rays, sparkles) as an outline of sharp corners."""
    out = []
    for i in range(points * 2):
        r = r_out if i % 2 == 0 else r_in
        t = phase + pi * i / points
        out.append((cx + r * cos(t), cz + r * sin(t), C))
    return out


def band_bmesh(points, frame, width, thick, closed=True, segs=6, rounds=1):
    """A flat band along a path in a plane: a hollow frame (closed=True: a loop with no ends, e.g.
    a see-through wing rim) or a vein (closed=False: rounded ends).

    points = (u, v) in frame = (origin, e_u, e_v); width = in-plane width (one value, or a list of
    keys spread evenly along the path, for a taper); thick = along e_u x e_v. rounds = Catmull-Rom
    passes (closed paths wrap around).
    """
    origin, e_u, e_v = frame
    e_n = e_u.cross(e_v).normalized()
    pts = [Vector((p[0], p[1])) for p in points]
    for _ in range(rounds):
        n = len(pts)
        dense = []
        for i in range(n if closed else n - 1):
            k1, k2 = pts[i], pts[(i + 1) % n]
            if closed:
                k0, k3 = pts[i - 1], pts[(i + 2) % n]
            else:
                k0 = pts[i - 1] if i > 0 else k1 * 2 - k2
                k3 = pts[i + 2] if i + 2 < n else k2 * 2 - k1
            dense.append(k1)
            dense.append((k1 * 9 + k2 * 9 - k0 - k3) / 16)
        if not closed:
            dense.append(pts[-1])
        pts = dense
    n = len(pts)
    if isinstance(width, (list, tuple)):
        # spread the keys smoothly over the rounded path
        ws = [float(np.interp(i / max(n - 1, 1), np.linspace(0, 1, len(width)), width)) for i in range(n)]
    else:
        ws = [width] * n
    loops = []
    for i, p in enumerate(pts):
        if closed:
            a, b = pts[i - 1], pts[(i + 1) % n]
        else:
            a, b = pts[max(i - 1, 0)], pts[min(i + 1, n - 1)]
        t = (b - a).normalized()
        m = Vector((-t.y, t.x))
        ring = []
        for j in range(segs):
            ang = 2 * pi * j / segs
            q = p + m * (cos(ang) * ws[i] / 2)
            ring.append(origin + e_u * q.x + e_v * q.y + e_n * (sin(ang) * thick / 2))
        loops.append(ring)
    if not closed:
        def pole(i, j):
            d = (pts[i] - pts[j]).normalized() * ws[i] * 0.45 + pts[i]
            return origin + e_u * d.x + e_v * d.y
        return loft(loops, pole(0, 1), pole(n - 1, n - 2))
    bm = bmesh.new()
    rings = [[bm.verts.new(q) for q in ring] for ring in loops]
    for i in range(n):
        r0, r1 = rings[i], rings[(i + 1) % n]
        for j in range(segs):
            k = (j + 1) % segs
            bm.faces.new((r0[j], r0[k], r1[k], r1[j]))
    return bm


def join_bmesh(parts):
    """Several closed solids as one part (they may overlap; each stays a closed shell)."""
    out = bmesh.new()
    for bm in parts:
        me = bpy.data.meshes.new("_join")
        bm.to_mesh(me)
        bm.free()
        out.from_mesh(me)
        bpy.data.meshes.remove(me)
    return out


def arc_path(center, radius, a0, a1, n=6):
    """Points on an arc in the mid plane (angles in degrees, 0 = forward, 90 = up)."""
    c = Vector(center)
    return [c + X * (radius * cos(radians(a0 + (a1 - a0) * i / n))) + Z * (radius * sin(radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def mirrored_y(bm):
    for v in bm.verts:
        v.co.y = -v.co.y
    return bm


def wing_frame(origin, anhedral, side=-1.0, sweep=0.0):
    """Frame for a wing outline (chord u, span v): span points outward on `side` and `anhedral`
    degrees below level (negative = raised). sweep turns the span backward (degrees)."""
    a, s = radians(anhedral), radians(sweep)
    span = Vector((-sin(s) * cos(a), side * cos(s) * cos(a), -sin(a)))
    return (Vector(origin), X, span)


def _finish(name, bm, sharp):
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.shade_smooth()
    me.set_sharp_from_angle(angle=radians(sharp))
    return me


def _bvh(me):
    return BVHTree.FromPolygons([v.co.copy() for v in me.vertices], [tuple(p.vertices) for p in me.polygons])


def idle_motion(name):
    for prefix, axis, amp in IDLE:
        if name.startswith(prefix):
            rest = name[len(prefix) :]
            if rest == "" or rest[0].isdigit() or rest[0].isupper() or rest[0] == "_":
                return axis, amp
    return None


def classify(name, material):
    """ModifierFx.classifyPart."""
    low = name.lower()
    if any(k in low for k in ("eye", "pupil", "iris")):
        return "eye"
    if material == "Neon" or any(k in low for k in ("tuft", "fin", "tail", "wing", "horn", "crest", "glow", "accent")):
        return "accent"
    return "body"


def to_roblox(v):
    return Vector((v.x, v.z, -v.y))


# --------------------------------------------------------------------------------------
# One creature
# --------------------------------------------------------------------------------------
class Creature:
    def __init__(self, cid, rarity, colors, root_x=0.0, root_z=0.0, coll=None, prefix=""):
        self.id = cid
        self.rarity = rarity
        self.colors = dict(BASE_COLORS)
        self.colors.update(colors)
        self.root = Vector((root_x, 0, root_z))  # Root in body coordinates; meshes are shifted so it ends at the origin
        self.coll = coll or bpy.context.scene.collection
        self.prefix = prefix  # object-name prefix, only for the all-in-one file
        self.parts = []
        self.cores = []  # BVH trees of the solid body, for the "stays embedded" test
        self.report = None
        self.ok = True

    # ---- adding parts
    def add(self, name, bm, color, stage=1, material="SmoothPlastic", sharp=SMOOTH_ANGLE, core=False):
        me = _finish(self.prefix + name, bm, sharp)
        ob = bpy.data.objects.new(self.prefix + name, me)
        self.coll.objects.link(ob)
        part = dict(name=name, ob=ob, color=color, material=material, stage=stage)
        self.parts.append(part)
        if core:
            self.cores.append(_bvh(me))
        return part

    def add_core(self, bm):
        """A solid that only serves the inside test (e.g. the unsplit body); not exported."""
        me = _finish("_core", bm, SMOOTH_ANGLE)
        self.cores.append(_bvh(me))
        bpy.data.meshes.remove(me)

    def body(self, prof, ring_xs, top_segs=9, belly_segs=7, body_color="body", belly_color="belly", name="Body", belly_name="Belly", stage=1):
        """Lofted body; with belly keys it is split along the colour edge into two closed meshes."""
        if prof.ZB is not None:
            top, belly = prof.split_loops(ring_xs, top_segs, belly_segs)
            self.add(name, loft(top, prof.nose, prof.tail), body_color, stage=stage)
            self.add(belly_name, loft(belly, prof.nose, prof.tail), belly_color, stage=stage)
        else:
            self.add(name, loft(prof.full_loops(ring_xs, top_segs + belly_segs), prof.nose, prof.tail), body_color, stage=stage)
        self.add_core(loft(prof.full_loops(ring_xs, 12), prof.nose, prof.tail))

    def blob(self, name, center, radii, color, stage=1, segs=12, rings=7, core=True, material="SmoothPlastic", axes=(X, Y, Z)):
        return self.add(name, ellipsoid_bmesh(center, radii, segs, rings, axes), color, stage=stage, core=core, material=material, sharp=80)

    def fin(self, name, outline, spine, frame=MID_PLANE, color="fin", stage=1, material="SmoothPlastic", **kw):
        return self.add(name, fin_bmesh(outline, spine, frame, **kw), color, stage=stage, material=material, sharp=FIN_SHARP)

    def fin_pair(self, name, outline, spine, origin, anhedral, sweep=0.0, color="fin", stage=1, material="SmoothPlastic", **kw):
        """Mirrored pair <name>R (camera side) and <name>L."""
        fr = wing_frame(origin, anhedral, -1.0, sweep)
        self.add(name + "R", fin_bmesh(outline, spine, fr, **kw), color, stage=stage, material=material, sharp=FIN_SHARP)
        self.add(name + "L", mirrored_y(fin_bmesh(outline, spine, fr, **kw)), color, stage=stage, material=material, sharp=FIN_SHARP)

    def surf_ray(self, x, z, side):
        """Surface point and normal of the solid body seen from the side at (x, z)."""
        best = None
        for bvh in self.cores:
            loc, nrm, _, dist = bvh.ray_cast(Vector((x, side * 50.0, z)), Vector((0, -side, 0)))
            if loc is not None and (best is None or dist < best[2]):
                best = (loc, nrm, dist)
        if best is None:
            raise RuntimeError("%s: no body surface at x=%.2f z=%.2f" % (self.id, x, z))
        return best[0], best[1]

    def face(self, surf, eye, eye_r, pupil_r, pupil_out=0.090, pupil_shift=(0.030, 0.006), shine_r=0.042, shine_out=0.128,
             shine_shift=(0.075, 0.075), eye_sink=0.0, cheek=None, cheek_r=(0.118, 0.078, 0.042), cheek_sink=0.006,
             mouth=None, mouth_kw=None, toward_camera=0.2, eye_segs=16, stage=1, sides=(-1.0, 1.0), tags=None,
             lid=None, lid_color="body", brow=None, closed=()):
        """Eye white + pupil + Neon shine, optional cheek and smile line, on both flanks.

        surf(x, z, side) -> (point, normal). eye / cheek = (x, z); mouth = list of (x, z).
        lid = fraction of the eye covered from the top by a lid in the body colour (a sleepy look).
        brow = (tilt in degrees, lift): a short dark brow above the eye, tilted down toward the nose
        when the tilt is positive (a grumpy look).
        closed = the sides on which the eye is shut: a dark arc instead of the eye (a wink).
        """
        for side in sides:
            tag = (tags or {-1.0: "R", 1.0: "L"})[side]
            q, n0 = surf(eye[0], eye[1], side)
            n = (n0 * (1 - toward_camera) + Vector((0, side, 0)) * toward_camera).normalized()
            t1 = (X - n * X.dot(n)).normalized()
            t2 = n.cross(t1)
            if t2.z < 0:
                t2 = -t2
            axes = (t1, t2, n)
            c = q - n * eye_sink
            if side in closed:
                # a happy shut eye: a thick arc, a little wider than the open eye
                arc = [(eye[0] + eye_r[0] * 1.2 * k, eye[1] + eye_r[1] * (0.45 - 0.80 * k * k)) for k in (-1.0, -0.6, -0.2, 0.2, 0.6, 1.0)]
                self.add("EyeWink" + tag, mouth_bmesh(surf, arc, side, half=0.058, out=0.024, depth=0.04), "pupil", stage=stage)
            else:
                self.add("EyeWhite" + tag, lens_bmesh(c, axes, eye_r, eye_segs, back=1.3), "eye", stage=stage, sharp=80)
                pc = c + n * pupil_out + t1 * pupil_shift[0] + t2 * pupil_shift[1]
                self.add("Pupil" + tag, lens_bmesh(pc, axes, pupil_r, 12), "pupil", stage=stage, sharp=80)
                sc = c + n * shine_out + t1 * shine_shift[0] + t2 * shine_shift[1]
                self.add("EyeShine" + tag, lens_bmesh(sc, axes, (shine_r, shine_r, shine_r * 0.7), 6), "shine", stage=stage, material="Neon", sharp=80)
            if lid and side not in closed:
                lc = c + t2 * (eye_r[1] * (1.0 - lid)) + n * 0.012
                self.add("Lid" + tag, lens_bmesh(lc, axes, (eye_r[0] * 1.12, eye_r[1] * (lid + 0.12), eye_r[2] + pupil_r[2] * 1.3), 10, back=0.6), lid_color, stage=stage, sharp=80)
            if brow:
                tilt, lift = radians(brow[0]), brow[1]
                b1 = (t1 * cos(tilt) + t2 * sin(tilt)).normalized()
                bc = c + t2 * (eye_r[1] + lift) + n * (eye_r[2] * 0.5)
                self.add("Brow" + tag, lens_bmesh(bc, (b1, n.cross(b1), n), (eye_r[0] * 1.05, 0.05, 0.07), 8, back=1.2), "pupil_brow" if "pupil_brow" in self.colors else "mouth", stage=stage, sharp=80)
            if cheek:
                cq, cn = surf(cheek[0], cheek[1], side)
                ct1 = (X - cn * X.dot(cn)).normalized()
                ct2 = cn.cross(ct1)
                if ct2.z < 0:
                    ct2 = -ct2
                self.add("Cheek" + tag, lens_bmesh(cq - cn * cheek_sink, (ct1, ct2, cn), cheek_r, 8, back=1.6), "cheek", stage=stage, sharp=80)
            if mouth:
                self.add("Mouth" + tag, mouth_bmesh(surf, mouth, side, **(mouth_kw or {})), "mouth", stage=stage)

    def spot(self, name, surf, pos, r, color, side, stage=1, material="SmoothPlastic", sink=0.004, depth=0.035, segs=8):
        """A flat round spot seated on the surface (a marking, a dew drop, a glow dot)."""
        q, n = surf(pos[0], pos[1], side)
        t1 = (X - n * X.dot(n)).normalized()
        t2 = n.cross(t1)
        rr = r if isinstance(r, tuple) else (r, r)
        return self.add(name, lens_bmesh(q - n * sink, (t1, t2, n), (rr[0], rr[1], depth), segs, back=1.6), color, stage=stage, material=material, sharp=80)

    # ---- checks
    def depth(self, p):
        """> 0 inside the solid body (distance to its surface), < 0 outside."""
        best = -1e9
        for bvh in self.cores:
            loc, nrm, _, dist = bvh.find_nearest(p)
            if loc is not None:
                best = max(best, dist if (p - loc).dot(nrm) < 0 else -dist)
        return best

    def _check(self, part):
        ob = part["ob"]
        me = ob.data
        bm = bmesh.new()
        bm.from_mesh(me)
        bad = [e for e in bm.edges if not e.is_manifold]
        loose = [v for v in bm.verts if not v.link_faces]
        vol = bm.calc_volume(signed=True)
        tris = len(bm.faces)
        bm.free()
        co = [to_roblox((v.co - self.root) * GLOBAL_SCALE) for v in me.vertices]  # as it will be in Roblox
        lo = Vector((min(c.x for c in co), min(c.y for c in co), min(c.z for c in co)))
        hi = Vector((max(c.x for c in co), max(c.y for c in co), max(c.z for c in co)))
        info = dict(tris=tris, watertight=(not bad and not loose and vol > 0), size=[round(v, 3) for v in (hi - lo)])
        part["center_rbx"] = (lo + hi) / 2
        motion = idle_motion(part["name"])
        if motion:
            # CreatureIdleRunner.hingeOf: the bounding-box face nearest Root on the dominant axis
            axis, amp = motion
            center = (lo + hi) / 2
            half = (hi - lo) / 2
            to_body = -center
            ax = max(range(3), key=lambda i: abs(to_body[i]))
            hinge = center.copy()
            hinge[ax] += sgn(to_body[ax]) * half[ax]
            hinge_root = Vector((hinge.x, -hinge.z, hinge.y))  # Root space, Blender axes, scaled
            hb = hinge_root / GLOBAL_SCALE + self.root  # back to the unscaled body coordinates of the tables
            info["idle"] = dict(axis=axis, amp=amp, hinge_face="XYZ"[ax], hinge=[round(v, 3) for v in hinge])
            # no gap: the root of the part (its 4 vertices deepest inside the body) must stay inside at +-20 degrees
            axis_b = Vector((1, 0, 0)) if axis == "X" else Vector((0, -1, 0))
            deep = sorted(((self.depth(v.co), v.co.copy()) for v in me.vertices), key=lambda t: -t[0])[:4]
            deep = [(d, c) for d, c in deep if d > 0.02]
            worst = 1e9
            for ang in (-20, 20):
                rot = Matrix.Rotation(radians(ang), 4, axis_b)
                for _, p in deep:
                    worst = min(worst, self.depth(hb + rot @ (p - hb)))
            info["idle"]["root_depth"] = round(min((d for d, _ in deep), default=0.0) * GLOBAL_SCALE, 3)
            info["idle"]["root_depth_at_20deg"] = round((worst if deep else 0.0) * GLOBAL_SCALE, 3)
            info["idle"]["stays_embedded"] = len(deep) >= 2 and worst > 0.0
            part["hinge_b"] = hinge_root
            part["axis_b"] = axis_b
            part["flap_sign"] = -1.0 if axis == "X" and center.z < 0 else 1.0  # CreatureIdle mirror for paired wings
        else:
            # static parts: must intersect another static part of the same or an earlier stage
            mine = _bvh(me)
            info["attached"] = any(
                mine.overlap(_bvh(o["ob"].data))
                for o in self.parts
                if o is not part and o["stage"] <= part["stage"] and not idle_motion(o["name"])
            )
        return info

    def check(self):
        report, total = [], {1: 0, 2: 0, 3: 0}
        ok = True
        for p in self.parts:
            info = self._check(p)
            total[p["stage"]] += info["tris"]
            good = info["watertight"] and (info["idle"]["stays_embedded"] if "idle" in info else info["attached"])
            if not good:
                print("FAIL %s %-14s %s" % (self.id, p["name"], json.dumps(info)))
            ok = ok and good
            report.append(
                dict(
                    name=p["name"],
                    fbx_name=p["ob"].name,
                    color=list(self.colors[p["color"]]),
                    material=p["material"],
                    folder=None if p["stage"] == 1 else "Stage%d" % p["stage"],
                    role=classify(p["name"], p["material"]),
                    position=[round(v, 3) for v in p["center_rbx"]],
                    **info,
                )
            )
        names = [p["name"] for p in self.parts]
        if len(set(names)) != len(names):
            print("FAIL %s duplicate part names" % self.id)
            ok = False
        ext = {}
        for upto in (1, 2, 3):
            allv = [to_roblox((v.co - self.root) * GLOBAL_SCALE) for p in self.parts if p["stage"] <= upto for v in p["ob"].data.vertices]
            ext[upto] = [round(max(c[i] for c in allv) - min(c[i] for c in allv), 2) for i in range(3)]
        b1, ball = BUDGETS[self.rarity]
        if total[1] > b1 or sum(total.values()) > ball:
            print("FAIL %s triangle budget %s > %d / %d" % (self.id, total, b1, ball))
            ok = False
        print(
            "CREATURE %-13s %-9s tris stage1=%d (max %d) +s2=%d +s3=%d total=%d (max %d) size=%s parts=%d %s"
            % (self.id, self.rarity, total[1], b1, total[2], total[3], sum(total.values()), ball, ext[1], len(self.parts), "OK" if ok else "FAILED")
        )
        self.ok = ok
        self.report = dict(
            model=self.id,
            rarity=self.rarity,
            units="1 file unit = 1 stud; check with ScaleRef (1x1x1), then delete ScaleRef",
            global_scale=GLOBAL_SCALE,
            axes="Positions are in Roblox space after Studio's import: +X = head, +Y = up, +Z = the creature's right side (camera side). Blender +X/+Z/-Y.",
            root=dict(name="Root", note="PrimaryPart at the origin: Transparency 1, Anchored, weld every part to it"),
            triangles=dict(stage1=total[1], stage2_extra=total[2], stage3_extra=total[3], total=sum(total.values()), budget=[b1, ball]),
            size_studs=dict(stage1=ext[1], stage2=ext[2], stage3=ext[3]),  # before the stage scale 1 / 1.15 / 1.3
            notes=[
                "position = bounding-box centre of the part in Root space (Roblox axes), for checking the import.",
                "Put the PointLight in the Stage3 part named Glow.",
                "Neon parts are light: set CastShadow off on them.",
                "Eye*, Pupil* are never recoloured; EyeShine* is Neon white.",
                "idle.hinge = where CreatureIdleRunner.hingeOf puts the hinge (Root space), computed with its own rule.",
            ],
            parts=report,
        )
        return ok

    # ---- hierarchy and export
    def assemble(self, offset=(0, 0, 0)):
        """Root to the origin, the model scaled by GLOBAL_SCALE about it, Model / Stage2 / Stage3
        empties; `offset` only for the all-in-one file."""
        off = Vector(offset)
        self.model = bpy.data.objects.new(self.id, None)
        self.coll.objects.link(self.model)
        self.folders = {1: self.model}
        for s in (2, 3):
            f = bpy.data.objects.new(self.prefix + "Stage%d" % s, None)
            f.parent = self.model
            self.coll.objects.link(f)
            self.folders[s] = f
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=0.4)
        me = _finish(self.prefix + "Root", bm, SMOOTH_ANGLE)
        me.transform(Matrix.Translation(off))
        self.root_ob = bpy.data.objects.new(self.prefix + "Root", me)
        self.root_ob.parent = self.model
        self.root_ob.hide_render = True
        self.coll.objects.link(self.root_ob)
        for p in self.parts:
            p["ob"].data.transform(Matrix.Translation(off) @ Matrix.Scale(GLOBAL_SCALE, 4) @ Matrix.Translation(-self.root))
            p["ob"].parent = self.folders[p["stage"]]
        self.offset = off

    def objects(self):
        return [self.model, self.folders[2], self.folders[3], self.root_ob] + [p["ob"] for p in self.parts]

    def write_json(self, path=None):
        path = path or os.path.join(OUT, self.id + ".parts.json")
        with open(path, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(self.report, fh, indent=1)
            fh.write("\n")


def scale_ref(coll, loc=(0, 0, -6.0)):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    me = _finish("ScaleRef", bm, SMOOTH_ANGLE)
    me.transform(Matrix.Translation(Vector(loc)))
    ob = bpy.data.objects.new("ScaleRef", me)
    ob.hide_render = True
    coll.objects.link(ob)
    return ob


def export_fbx(path, objects):
    """Write the objects with EXPORT. Meshes go out pre-rotated by TO_FILE and the exporter adds
    no transform of its own, so every node in the file is identity at any depth and the model
    lands in Roblox space once Studio has imported it."""
    meshes = [o for o in objects if o.type == "MESH"]
    for ob in meshes:
        ob.data.transform(TO_FILE)
    bpy.ops.object.select_all(action="DESELECT")
    for ob in objects:
        ob.select_set(True)
    bpy.ops.export_scene.fbx(filepath=path, **EXPORT)
    for ob in meshes:
        ob.data.transform(TO_FILE.inverted())


def reimport_to_roblox(v):
    """A point of an FBX re-imported into Blender -> where Studio's importer will put it.

    Blender's importer reads the Y-up file as (x_f, y_f, z_f) -> (x_f, -z_f, y_f); undo that to get
    the file's own coordinates, then apply the half turn Studio adds.
    """
    return ROBLOX_IMPORT_TURN @ Vector((v.x, v.z, -v.y))


def verify_fbx(fbx_path, docs):
    """Re-import an FBX and compare it, as Studio will show it, with the part tables
    (docs: list of parts.json dicts). Also checks that no part is mirrored."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=fbx_path)
    obs = {o.name: o for o in bpy.data.objects}
    ok = True

    def bounds(o):
        pts = [o.matrix_world @ v.co for v in o.data.vertices]
        lo = Vector([min(p[i] for p in pts) for i in range(3)])
        hi = Vector([max(p[i] for p in pts) for i in range(3)])
        return lo, hi

    lo, hi = bounds(obs["ScaleRef"])
    d = hi - lo
    ok = ok and all(abs(v - 1.0) < 1e-3 for v in d)
    seen = {"ScaleRef"}
    for doc in docs:
        off = Vector(doc.get("fbx_offset", [0, 0, 0]))  # Roblox axes
        pre = doc.get("fbx_prefix", "")
        root = obs.get(pre + "Root")
        if root is None:
            print("VERIFY missing Root of", doc["model"])
            ok = False
            continue
        rlo, rhi = bounds(root)
        rc = (rlo + rhi) / 2
        ok = ok and (reimport_to_roblox(rc) - off).length < 2e-3
        seen.update({doc["model"], pre + "Root", pre + "Stage2", pre + "Stage3"})
        for part in doc["parts"]:
            o = obs.get(part["fbx_name"])
            seen.add(part["fbx_name"])
            if o is None or o.type != "MESH":
                print("VERIFY missing", doc["model"], part["fbx_name"])
                ok = False
                continue
            lo, hi = bounds(o)
            c = (lo + hi) / 2
            rbx = reimport_to_roblox(c) - off
            tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
            parent = o.parent.name if o.parent else None
            want = (pre + part["folder"]) if part["folder"] else doc["model"]
            # not mirrored: a proper rotation (positive determinant) and outward faces (positive volume)
            bm = bmesh.new()
            bm.from_mesh(o.data)
            bm.transform(o.matrix_world)
            solid = o.matrix_world.to_3x3().determinant() > 0 and bm.calc_volume(signed=True) > 0
            bm.free()
            good = (rbx - Vector(part["position"])).length < 3e-3 and tris == part["tris"] and parent == want and solid
            if not good:
                print("VERIFY mismatch", doc["model"], part["fbx_name"], list(rbx), part["position"], tris, part["tris"], parent, "solid" if solid else "MIRRORED")
            ok = ok and good
    extra = sorted(set(obs) - seen)
    if extra:
        print("VERIFY unexpected objects:", extra)
        ok = False
    ok = ok and not bpy.data.armatures and not bpy.data.actions
    print(
        "VERIFY %s ScaleRef %.4f %.4f %.4f creatures=%d parts=%d armatures=%d actions=%d %s"
        % (os.path.basename(fbx_path), d.x, d.y, d.z, len(docs), sum(len(x["parts"]) for x in docs), len(bpy.data.armatures), len(bpy.data.actions), "OK" if ok else "FAILED")
    )
    return ok


# --------------------------------------------------------------------------------------
# Renders
# --------------------------------------------------------------------------------------
def srgb_to_linear(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def make_material(name, rgb255, neon):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    rgb = [srgb_to_linear(c) for c in rgb255] + [1.0]
    bsdf.inputs["Base Color"].default_value = rgb
    bsdf.inputs["Roughness"].default_value = 0.72
    for nm in ("Specular IOR Level", "Specular"):
        if nm in bsdf.inputs:
            bsdf.inputs[nm].default_value = 0.25
            break
    if neon:  # Roblox Neon: the colour itself, unlit
        bsdf.inputs["Base Color"].default_value = (0, 0, 0, 1)
        for nm in ("Emission Color", "Emission"):
            if nm in bsdf.inputs:
                bsdf.inputs[nm].default_value = rgb
                break
        bsdf.inputs["Emission Strength"].default_value = 1.0
    return mat


def setup_scene():
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.film_transparent = True
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.view_settings.view_transform = "Standard"  # colours stay the Color3 values, no filmic wash-out
    sc.view_settings.look = "None"
    for attr, val in (("taa_render_samples", 64), ("use_shadows", True), ("use_raytracing", True)):
        try:
            setattr(sc.eevee, attr, val)
        except Exception:
            pass
    world = bpy.data.worlds.new("W")
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.86, 0.84, 0.96, 1.0)  # lavender ambient like the Low Sky preset
    bg.inputs[1].default_value = 0.78
    sc.world = world

    def sun(name, direction, strength, color, shadow):
        d = bpy.data.lights.new(name, "SUN")
        d.energy = strength
        d.color = color
        d.angle = radians(12)
        d.use_shadow = shadow
        o = bpy.data.objects.new(name, d)
        o.rotation_euler = Vector(direction).normalized().to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(o)

    # lit = albedo * (0.67 ambient + 1.25/pi sun) = about 1.05; shade = about 0.67 (Roblox Low Sky feel)
    sun("Key", (-0.30, 0.70, -0.65), 1.25, (1.0, 0.97, 0.92), True)  # afternoon sun from the camera side
    sun("Bounce", (0.1, 0.3, 1.0), 0.50, (1.0, 0.95, 0.95), False)  # light from the cloud sea below
    cam_data = bpy.data.cameras.new("Cam")
    cam = bpy.data.objects.new("Cam", cam_data)
    sc.collection.objects.link(cam)
    sc.camera = cam
    return sc, cam


GAME_DIR = Vector((0.0, 1.0, -CAM_RISE)).normalized()  # camera on the -Y side (Roblox +Z), slightly above
POSE = Matrix.Rotation(radians(GAME_PITCH), 4, "X") @ Matrix.Rotation(radians(-GAME_YAW), 4, "Z")
POSE_LEFT = Matrix.Rotation(radians(GAME_PITCH), 4, "X") @ Matrix.Rotation(radians(-180.0 + GAME_YAW), 4, "Z")
CAM_UP = Vector((0.0, CAM_RISE, 1.0)).normalized()


def aim(cam, target, view_h, res):
    """Telephoto at the real flight distance: `view_h` studs fill the frame vertically."""
    pos = target - GAME_DIR * math.hypot(CAM_DIST, CAM_DIST * CAM_RISE)
    cam.location = pos
    cam.rotation_euler = (target - pos).to_track_quat("-Z", "Z").to_euler()
    cam.data.sensor_fit = "VERTICAL"
    cam.data.angle_y = 2 * math.atan(view_h / 2 / (target - pos).length)
    cam.data.clip_start = 1.0
    cam.data.clip_end = 400.0
    sc = bpy.context.scene
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.resolution_percentage = 100


def render_creature(c, sc, cam, mats):
    """Stage cards + 1:1 game renders + idle-limit and left-facing poses into out/render/<Id>/."""
    for p in c.parts:
        key = (tuple(c.colors[p["color"]]), p["material"] == "Neon")
        if key not in mats:
            mats[key] = make_material("M%d" % len(mats), key[0], key[1])
        p["ob"].data.materials.append(mats[key])
        if key[1]:
            p["ob"].visible_shadow = False  # light does not cast a shadow (set CastShadow off on Neon parts)
    rdir = os.path.join(OUT, "render", c.id)
    os.makedirs(rdir, exist_ok=True)

    def frame(matrix, parts, margin):
        us, vs = [], []
        for p in parts:
            for v in p["ob"].data.vertices:
                q = matrix @ v.co
                us.append(q.x)
                vs.append(q.dot(CAM_UP))
        w, h = max(us) - min(us) + 2 * margin, max(vs) - min(vs) + 2 * margin
        cu, cv = (max(us) + min(us)) / 2, (max(vs) + min(vs)) / 2
        return Vector((cu, 0, 0)) + CAM_UP * cv, w, h

    # one frame for all three stages (sized for Stage 3 at 1.3), so the growth shows
    target, w, h = frame(POSE @ Matrix.Scale(STAGE_SCALE[3], 4), c.parts, 0.7)
    view_h = max(h, w * 9.0 / 13.0, 5.0)
    view_w = view_h * 13.0 / 9.0
    for stage in (1, 2, 3):
        for p in c.parts:
            p["ob"].hide_render = p["stage"] > stage
        c.model.matrix_world = POSE @ Matrix.Scale(STAGE_SCALE[stage], 4)
        aim(cam, target, view_h, (1300, 900))
        sc.render.filepath = os.path.join(rdir, "s%d_card.png" % stage)
        bpy.ops.render.render(write_still=True)
        aim(cam, target, view_h, (round(view_w * PX_PER_STUD), round(view_h * PX_PER_STUD)))  # 1:1 on a 1080p screen
        sc.render.filepath = os.path.join(rdir, "s%d_game.png" % stage)
        bpy.ops.render.render(write_still=True)

    # the full Stage 3 model at scale 1: idle limits and the left-facing pose
    for p in c.parts:
        p["ob"].hide_render = False
    c.model.matrix_world = POSE
    target, w, h = frame(POSE, c.parts, 1.0)
    ph = max(h, w * 9.0 / 13.0, 4.0)
    for tag, ang in (("plus", 20.0), ("minus", -20.0)):
        for p in c.parts:
            if "hinge_b" in p:
                hm = Matrix.Translation(p["hinge_b"] + c.offset)
                p["ob"].matrix_local = hm @ Matrix.Rotation(radians(ang * p["flap_sign"]), 4, p["axis_b"]) @ hm.inverted()
        aim(cam, target, ph, (1040, 720))
        sc.render.filepath = os.path.join(rdir, "pose_%s.png" % tag)
        bpy.ops.render.render(write_still=True)
    for p in c.parts:
        p["ob"].matrix_local = Matrix.Identity(4)
    c.model.matrix_world = POSE_LEFT
    target, w, h = frame(POSE_LEFT, c.parts, 1.0)
    aim(cam, target, ph, (1040, 720))
    sc.render.filepath = os.path.join(rdir, "pose_left.png")
    bpy.ops.render.render(write_still=True)
    c.model.matrix_world = Matrix.Identity(4)
    for p in c.parts:
        p["ob"].hide_render = True  # out of the way of the next creature
    with open(os.path.join(rdir, "frame.json"), "w", encoding="utf-8", newline="\n") as fh:
        json.dump(dict(card_studs=[round(view_w, 2), round(view_h, 2)], px_per_stud_game=PX_PER_STUD), fh)
        fh.write("\n")
