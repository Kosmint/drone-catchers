"""Creature models built in Blender (trial: Breeze Fin + Dusk Manta).

Shared style functions + one parameter table per creature, so the roster can grow to all 18.
Re-runnable like art/demo_sky.py. Blender 5.3, headless:

  "C:\\Program Files\\Blender Foundation\\Blender 5.3\\blender.exe" --background --factory-startup ^
      --python art/creatures/build_creatures.py -- [CreatureId ...] [--no-render]

Output (art/creatures/out/):
  <Id>_<A|B>.fbx           all stages, one object per colour region, plus a 1x1x1 stud `ScaleRef` cube
  <Id>.parts.json          (next to this file) name -> colour, material, folder, light, floating
  render/<Id>_<V>_s<N>_<card|flight|sil>.jpg   preview renders from the game angle (FOV 35)

Conventions (code contract, see src/ReplicatedStorage/Shared/CreatureLook.luau and CreatureIdle.luau):
  * Blender +X = head (Roblox +X), Blender +Z = up (Roblox +Y), Blender -Y = camera side (Roblox +Z).
    1 Blender unit = 1 stud. The FBX exporter maps -Y to +Z (axis_forward -Z, axis_up Y).
  * Animated parts are separate objects named by prefix (Wing*, Fin*, Dorsal*, Tail*, Ribbon*, ...),
    their root sunk 0.05-0.1 stud into the body. Animated parts never carry other moving parts.
  * One object per colour region, no textures and no vertex colours (ModifierFx recolours parts by
    name: eye/pupil/iris = eye, fin/tail/wing/horn/crest/glow/accent = accent, others = body).
  * Every mesh is watertight; fins are >= 0.08 stud thick.
  * Stage 2 / Stage 3 objects only carry the EXTRA parts (the code scales the whole model 1 / 1.15 / 1.3).
  * Variant A = faceted (flat shading), variant B = smooth with sharp edges above 35 degrees.
"""
import json
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
RENDER = os.path.join(OUT, "render")
os.makedirs(RENDER, exist_ok=True)

ARGV = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
DO_RENDER = "--no-render" not in ARGV
ONLY = [a for a in ARGV if not a.startswith("--")]

STAGE_SCALE = {1: 1.0, 2: 1.15, 3: 1.3}  # CreatureLook.SCALE (applied by the game, here only for renders)
GAME_YAW = 15  # degrees, head turned toward the camera (game: -12 yaw)
GAME_PITCH = 12  # degrees, top tilted toward the camera (game: 10 pitch)
FOV = 35  # vertical field of view (game flight camera)
FLIGHT_VIEW = 62  # studs visible vertically in flight

EYE_WHITE = (250, 252, 255)
PUPIL = (34, 40, 66)
CHEEK = (255, 186, 170)


def rgb(c):
    return tuple(round(v / 255, 4) for v in c)


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


# ---------------------------------------------------------------------------------------------
# scene helpers
# ---------------------------------------------------------------------------------------------
def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = "METRIC"
    sc.unit_settings.scale_length = 1.0


def link(obj, coll):
    coll.objects.link(obj)
    return obj


def mesh_object(name, bm, coll):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(name, me)
    return link(obj, coll)


def tri_count(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def apply_modifiers(obj):
    dg = bpy.context.evaluated_depsgraph_get()
    ev = obj.evaluated_get(dg)
    me = bpy.data.meshes.new_from_object(ev)
    old = obj.data
    obj.modifiers.clear()
    obj.data = me
    bpy.data.meshes.remove(old)


def set_origin(obj, point):
    """Move the object origin to `point` (world) without moving the geometry."""
    offset = Vector(point) - obj.matrix_world.translation
    obj.data.transform(Matrix.Translation(-offset))
    obj.matrix_world.translation += offset


# ---------------------------------------------------------------------------------------------
# shape builders (all return watertight meshes)
# ---------------------------------------------------------------------------------------------
def blob(name, ellipsoids, coll, voxel=0.06, smooth=6, target_tris=500):
    """Fused soft body: ellipsoids -> voxel remesh (union) -> smooth -> decimate."""
    bm = bmesh.new()
    for center, radii in ellipsoids:
        m = Matrix.Translation(center) @ Matrix.Diagonal((*radii, 1.0))
        bmesh.ops.create_uvsphere(bm, u_segments=32, v_segments=16, radius=1.0, matrix=m)
    obj = mesh_object(name, bm, coll)
    rem = obj.modifiers.new("remesh", "REMESH")
    rem.mode = "VOXEL"
    rem.voxel_size = voxel
    rem.adaptivity = 0.0
    sm = obj.modifiers.new("smooth", "SMOOTH")
    sm.factor = 0.6
    sm.iterations = smooth
    apply_modifiers(obj)
    cur = tri_count(obj)
    if cur > target_tris:
        dec = obj.modifiers.new("decimate", "DECIMATE")
        dec.decimate_type = "COLLAPSE"
        dec.ratio = target_tris / cur
        dec.use_collapse_triangulate = True
        apply_modifiers(obj)
    return obj


def ellipsoid(name, center, radii, coll, segs=10, rings=6, rot=None):
    bm = bmesh.new()
    m = Matrix.Translation(center) @ (rot or Matrix.Identity(4)) @ Matrix.Diagonal((*radii, 1.0))
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0, matrix=m)
    return mesh_object(name, bm, coll)


def slab(name, outline, coll, plane="XZ", depth=0.0, thickness=0.1, bend=None, taper=1.0):
    """Flat fin: a 2D outline extruded to `thickness`, placed in `plane` at `depth` along the third
    axis. `bend(u, v) -> offset along the third axis` curls it (wing tips, curled lobes). `taper`
    thins the outer edge (fraction of the thickness kept at the far end of the outline)."""
    bm = bmesh.new()
    n = len(outline)
    us = [p[0] for p in outline]
    vs = [p[1] for p in outline]
    # distance from the first edge (the root) for tapering: use the outline's v extent
    vmin, vmax = min(vs), max(vs)
    umin, umax = min(us), max(us)

    def place(u, v, w):
        if plane == "XZ":
            return Vector((u, w, v))
        if plane == "XY":
            return Vector((u, v, w))
        return Vector((w, u, v))  # YZ

    top, bot = [], []
    for u, v in outline:
        far = 0.0
        if taper < 1.0:
            span = max(abs(vmax), abs(vmin), 1e-6) if plane != "XZ" else max(vmax - vmin, 1e-6)
            far = min(1.0, abs(v - (vmin if plane == "XZ" else 0.0)) / span)
        half = thickness / 2 * (1.0 - (1.0 - taper) * far)
        half = max(half, 0.04)  # never thinner than 0.08 total
        w0 = depth + (bend(u, v) if bend else 0.0)
        top.append(bm.verts.new(place(u, v, w0 + half)))
        bot.append(bm.verts.new(place(u, v, w0 - half)))
    bm.faces.new(top)
    bm.faces.new(list(reversed(bot)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((top[j], top[i], bot[i], bot[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="EAR_CLIP")
    return mesh_object(name, bm, coll)


def tube(name, points, radii, coll, sides=6):
    """Tapered closed tube along `points` (whip tails, streamers)."""
    bm = bmesh.new()
    rings = []
    for k, p in enumerate(points):
        p = Vector(p)
        t = (Vector(points[min(k + 1, len(points) - 1)]) - Vector(points[max(k - 1, 0)])).normalized()
        a = Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((0, 1, 0))
        n1 = t.cross(a).normalized()
        n2 = t.cross(n1).normalized()
        r = radii[k]
        ring = [bm.verts.new(p + (n1 * math.cos(2 * math.pi * s / sides) + n2 * math.sin(2 * math.pi * s / sides)) * r) for s in range(sides)]
        rings.append(ring)
    for k in range(len(rings) - 1):
        for s in range(sides):
            a, b = rings[k][s], rings[k][(s + 1) % sides]
            c, d = rings[k + 1][(s + 1) % sides], rings[k + 1][s]
            bm.faces.new((a, b, c, d))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    return mesh_object(name, bm, coll)


# ---------------------------------------------------------------------------------------------
# surface helpers
# ---------------------------------------------------------------------------------------------
class Surface:
    def __init__(self, obj):
        dg = bpy.context.evaluated_depsgraph_get()
        self.tree = BVHTree.FromObject(obj, dg)

    def hit(self, origin, direction):
        loc, normal, _, _ = self.tree.ray_cast(Vector(origin), Vector(direction).normalized())
        return loc, normal

    def side_point(self, x, z, side=-1):
        """Point on the body at (x, z) on the camera side (side=-1, Blender -Y) or the far side."""
        loc, normal = self.hit((x, side * 20, z), (0, -side, 0))
        if loc is None:
            raise RuntimeError(f"no body surface at x={x} z={z}")
        return loc, normal


def face_parts(spec, surf, coll, side, suffix):
    """Eye (white, sticks out of the body), pupil, Neon shine and a small peach cheek."""
    loc, nrm = surf.side_point(spec["x"], spec["z"], side)
    r = spec["r"]
    out = []
    center = loc + nrm * (r * 0.35)  # about 35 % of the eye sticks out
    out.append((ellipsoid("Eye" + suffix, center, (r, r * 0.75, r * 1.05), coll, 10, 6), "eye"))
    look = (nrm + Vector((0.55, 0, 0))).normalized()  # pupils look a little forward
    pc = center + look * (r * 0.62)
    out.append((ellipsoid("Pupil" + suffix, pc, (r * 0.55, r * 0.45, r * 0.68), coll, 8, 5), "pupil"))
    sc = pc + look * (r * 0.32) + Vector((0.06 * r, 0, 0.32 * r))
    out.append((ellipsoid("EyeShine" + suffix, sc, (r * 0.2, r * 0.2, r * 0.2), coll, 5, 3), "shine"))
    if spec.get("cheek", True):
        cl, cn = surf.side_point(spec["x"] - r * 0.15, spec["z"] - r * 1.35, side)
        out.append((ellipsoid("Cheek" + suffix, cl + cn * 0.01, (r * 0.62, r * 0.16, r * 0.36), coll, 6, 4), "cheek"))
    return out


# ---------------------------------------------------------------------------------------------
# creature table
# ---------------------------------------------------------------------------------------------
def mirror_y(pts):
    return [(u, -v) for u, v in pts]


def breeze_fin():
    body = (159, 227, 224)
    return {
        "id": "BreezeFin",
        "rarity": "Common",
        "colors": {
            "body": body,
            "belly": lerp(body, (255, 255, 250), 0.55),
            "fin": (64, 160, 170),
            "ribbon": (110, 235, 220),  # Stage 3 Neon (creature theme)
            "glow": (216, 224, 234),  # Common rarity colour: the Glow PointLight
        },
        "roll": 0,
        "body": [  # torpedo: snout (+X), head, main, rear, peduncle
            ((1.78, 0, -0.02), (0.38, 0.27, 0.28)),
            ((1.2, 0, 0.02), (0.6, 0.44, 0.48)),
            ((0.15, 0, 0.0), (1.3, 0.47, 0.54)),
            ((-0.9, 0, 0.04), (0.85, 0.32, 0.38)),
            ((-1.5, 0, 0.06), (0.4, 0.15, 0.2)),
        ],
        "belly": [((0.35, 0, -0.2), (1.5, 0.42, 0.38)), ((1.3, 0, -0.14), (0.62, 0.34, 0.32))],
        "body_tris": 440,
        "belly_tris": 160,
        "eye": {"x": 1.46, "z": 0.12, "r": 0.13},
        "parts": [
            # big sail-like dorsal fin (animated: Dorsal*, accent)
            {"name": "DorsalFin", "stage": 1, "color": "fin", "kind": "slab", "plane": "XZ",
             "outline": [(0.7, 0.36), (0.42, 0.95), (0.05, 1.55), (-0.2, 1.82), (-0.32, 1.48), (-0.52, 1.56),
                         (-0.62, 1.2), (-0.84, 1.16), (-0.86, 0.72), (-0.62, 0.34)],
             "thickness": 0.1, "taper": 0.8},
            # forked tail (two lobes, both sway as Tail*)
            {"name": "TailTop", "stage": 1, "color": "fin", "kind": "slab", "plane": "XZ",
             "outline": [(-1.45, 0.02), (-1.85, 0.3), (-2.75, 1.05), (-2.5, 0.42), (-2.05, 0.1), (-1.6, -0.06)],
             "thickness": 0.1},
            {"name": "TailBot", "stage": 1, "color": "fin", "kind": "slab", "plane": "XZ",
             "outline": [(-1.45, 0.1), (-1.6, -0.02), (-2.05, -0.14), (-2.62, -0.7), (-2.3, -0.1), (-1.82, 0.2)],
             "thickness": 0.1},
            # pectoral fins that open like wings (Wing*: flap around the body axis, mirrored)
            {"name": "WingL", "stage": 1, "color": "fin", "kind": "slab", "plane": "XY", "depth": -0.05,
             "outline": [(0.9, -0.3), (0.55, -0.3), (-0.55, -1.35), (-1.0, -1.85), (-0.45, -1.72), (0.2, -1.2), (0.7, -0.62)],
             "thickness": 0.09, "taper": 0.8, "bend": lambda u, v: 0.58 * max(0.0, -v - 0.3)},
            {"name": "WingR", "stage": 1, "color": "fin", "kind": "slab", "plane": "XY", "depth": -0.05,
             "outline": mirror_y([(0.9, -0.3), (0.55, -0.3), (-0.55, -1.35), (-1.0, -1.85), (-0.45, -1.72), (0.2, -1.2), (0.7, -0.62)]),
             "thickness": 0.09, "taper": 0.8, "bend": lambda u, v: 0.58 * max(0.0, v - 0.3)},
            # stage 2: head crest (static) + ventral fin (animated Fin*)
            {"name": "Crest", "stage": 2, "color": "fin", "kind": "slab", "plane": "XZ",
             "outline": [(1.45, 0.32), (1.32, 0.72), (0.95, 0.95), (0.8, 0.8), (0.95, 0.4)],
             "thickness": 0.09},
            {"name": "FinVentral", "stage": 2, "color": "fin", "kind": "slab", "plane": "XZ",
             "outline": [(0.0, -0.42), (-0.35, -1.0), (-0.85, -0.95), (-0.8, -0.32)],
             "thickness": 0.09},
            # stage 3: long Neon wind ribbons from the tail root (Ribbon*: wave), glowing fin edge, glow
            {"name": "RibbonTop", "stage": 3, "color": "ribbon", "material": "Neon", "kind": "slab", "plane": "XZ",
             "outline": [(-1.2, 0.18), (-2.0, 0.7), (-3.1, 1.25), (-3.75, 1.3), (-3.15, 1.12), (-2.0, 0.52), (-1.25, 0.05)],
             "thickness": 0.08},
            {"name": "RibbonBot", "stage": 3, "color": "ribbon", "material": "Neon", "kind": "slab", "plane": "XZ",
             "outline": [(-1.2, -0.02), (-2.0, -0.42), (-3.0, -0.92), (-3.6, -0.95), (-3.0, -0.75), (-2.0, -0.28), (-1.25, 0.12)],
             "thickness": 0.08},
            {"name": "DorsalGlow", "stage": 3, "color": "ribbon", "material": "Neon", "kind": "slab", "plane": "XZ",
             "outline": [(0.38, 1.02), (0.02, 1.6), (-0.2, 1.88), (-0.3, 1.68), (-0.1, 1.5), (0.28, 0.98)],
             "thickness": 0.13},
        ],
        "glow": {"pos": (0.2, 0, 0.1), "range": 9, "brightness": 1.0},
    }


def dusk_manta():
    # review 1 (2026-11-30): lighter dome, darker wings so they separate in grey
    body = (166, 136, 228)
    wing = (86, 60, 158)

    def wing_outline(side):
        pts = [(0.95, 0.5), (0.35, 1.7), (-0.15, 3.0), (-0.5, 2.62), (-0.85, 1.35), (-0.95, 0.5)]
        return [(u, side * v) for u, v in pts]

    def wing_bend(side):
        # dihedral + tips curling up
        return lambda u, v: 0.06 * max(0.0, abs(v) - 0.5) ** 2 + 0.12 * max(0.0, abs(v) - 2.2) ** 1.5 * 3

    return {
        "id": "DuskManta",
        "rarity": "Epic",
        "colors": {
            "body": body,
            "belly": lerp(body, (255, 245, 255), 0.6),
            "fin": wing,
            "glow": (184, 107, 255),
            "ribbon": (196, 92, 255),  # Stage 3 Neon, saturated so it reads against the sky
            "accent": (225, 175, 255),
        },
        "roll": 22,  # banked toward the camera so the diamond planform reads (35 looked like a dive)
        "body": [  # domed back: centre dome, head, rear
            ((0.05, 0, 0.12), (1.2, 0.85, 0.5)),
            ((0.95, 0, 0.04), (0.58, 0.55, 0.34)),
            ((-0.85, 0, 0.05), (0.75, 0.48, 0.3)),
            ((0.0, 0, 0.38), (0.75, 0.5, 0.28)),
        ],
        "belly": [((0.05, 0, -0.14), (1.25, 0.8, 0.26)), ((0.95, 0, -0.08), (0.55, 0.5, 0.2))],
        "body_tris": 460,
        "belly_tris": 150,
        "eye": {"x": 0.98, "z": 0.3, "r": 0.17},  # on the front of the dome, not on the lobes
        "parts": [
            {"name": "WingL", "stage": 1, "color": "fin", "kind": "slab", "plane": "XY", "depth": 0.02,
             "outline": wing_outline(-1), "thickness": 0.14, "taper": 0.6, "bend": wing_bend(-1)},
            {"name": "WingR", "stage": 1, "color": "fin", "kind": "slab", "plane": "XY", "depth": 0.02,
             "outline": wing_outline(1), "thickness": 0.14, "taper": 0.6, "bend": wing_bend(1)},
            # curled lobes beside the mouth (Fin*), on both sides
            # leaf-shaped lobes beside the mouth, curling in toward the face (Fin*)
            {"name": "FinMouthL", "stage": 1, "color": "fin", "kind": "slab", "plane": "XZ", "depth": -0.46,
             "outline": [(1.12, 0.1), (1.52, 0.22), (1.86, 0.1), (1.95, -0.14), (1.78, -0.34), (1.46, -0.27), (1.18, -0.1)], "thickness": 0.13, "bend": lambda u, v: 0.3 * max(0.0, u - 1.4)},
            {"name": "FinMouthR", "stage": 1, "color": "fin", "kind": "slab", "plane": "XZ", "depth": 0.46,
             "outline": [(1.12, 0.1), (1.52, 0.22), (1.86, 0.1), (1.95, -0.14), (1.78, -0.34), (1.46, -0.27), (1.18, -0.1)], "thickness": 0.13, "bend": lambda u, v: -0.3 * max(0.0, u - 1.4)},
            # thin whip tail (Tail*)
            {"name": "Tail", "stage": 1, "color": "fin", "kind": "tube",
             "points": [(-1.35, 0, 0.06), (-2.1, 0, 0.12), (-2.9, 0, 0.26), (-3.55, 0, 0.45)],
             "radii": [0.1, 0.07, 0.05, 0.045]},
            # Epic accent: small Neon dots along the back (on the body: static)
            {"name": "AccentDot1", "stage": 1, "color": "accent", "material": "Neon", "kind": "dot", "at": (0.55, 0.42), "r": 0.07},
            {"name": "AccentDot2", "stage": 1, "color": "accent", "material": "Neon", "kind": "dot", "at": (0.05, 0.62), "r": 0.08},
            {"name": "AccentDot3", "stage": 1, "color": "accent", "material": "Neon", "kind": "dot", "at": (-0.45, 0.48), "r": 0.07},
            # stage 2: back ridge crest (static) + small fins at the tail root (Fin*)
            # stage 2: a small dorsal fin behind the dome (static) - the Neon dots stay visible
            {"name": "Crest", "stage": 2, "color": "fin", "kind": "slab", "plane": "XZ",
             "outline": [(-0.35, 0.38), (-0.55, 0.92), (-0.82, 1.02), (-0.95, 0.6), (-0.8, 0.3)],
             "thickness": 0.11},
            {"name": "FinTailL", "stage": 2, "color": "fin", "kind": "slab", "plane": "XY", "depth": 0.0,
             "outline": [(-0.95, -0.3), (-1.5, -1.05), (-1.9, -0.95), (-1.5, -0.26)], "thickness": 0.1},
            {"name": "FinTailR", "stage": 2, "color": "fin", "kind": "slab", "plane": "XY", "depth": 0.0,
             "outline": mirror_y([(-0.95, -0.3), (-1.5, -1.05), (-1.9, -0.95), (-1.5, -0.26)]), "thickness": 0.1},
            # stage 3: glowing trailing ribbons (Ribbon*) + a Neon crown on the dome + glow
            {"name": "RibbonL", "stage": 3, "color": "ribbon", "material": "Neon", "kind": "slab", "plane": "XY", "depth": 0.1,
             "outline": [(-0.7, -0.35), (-1.6, -0.9), (-2.8, -1.4), (-3.3, -1.35), (-2.7, -1.15), (-1.6, -0.6), (-0.85, -0.2)],
             "thickness": 0.08},
            {"name": "RibbonR", "stage": 3, "color": "ribbon", "material": "Neon", "kind": "slab", "plane": "XY", "depth": 0.1,
             "outline": mirror_y([(-0.7, -0.35), (-1.6, -0.9), (-2.8, -1.4), (-3.3, -1.35), (-2.7, -1.15), (-1.6, -0.6), (-0.85, -0.2)]),
             "thickness": 0.08},
            # the dorsal fin lights up: a Neon edge along its top
            {"name": "CrestGlow", "stage": 3, "color": "ribbon", "material": "Neon", "kind": "slab", "plane": "XZ",
             "outline": [(-0.42, 0.78), (-0.55, 0.98), (-0.82, 1.08), (-0.93, 0.9), (-0.78, 0.92), (-0.55, 0.86)],
             "thickness": 0.14},
        ],
        "glow": {"pos": (0.0, 0, 0.2), "range": 10, "brightness": 1.3},
    }


CREATURES = [breeze_fin, dusk_manta]


# ---------------------------------------------------------------------------------------------
# build
# ---------------------------------------------------------------------------------------------
def build(spec, coll):
    """Builds every object of one creature (all stages). Returns [(obj, info)]."""
    C = spec["colors"]
    parts = []
    body = blob("Body", spec["body"], coll, target_tris=spec["body_tris"])
    parts.append((body, {"color": C["body"], "material": "SmoothPlastic", "stage": 1}))
    belly = blob("Belly", spec["belly"], coll, target_tris=spec["belly_tris"])
    parts.append((belly, {"color": C["belly"], "material": "SmoothPlastic", "stage": 1}))
    surf = Surface(body)
    # attached parts are authored with their root edge inside the body (>= 0.05 stud), checked by
    # check_attached() below and by the Studio model-integrity check (#255)

    for p in spec["parts"]:
        mat = p.get("material", "SmoothPlastic")
        kind = p["kind"]
        if kind == "slab":
            obj = slab(p["name"], p["outline"], coll, plane=p.get("plane", "XZ"), depth=p.get("depth", 0.0),
                       thickness=p.get("thickness", 0.1), bend=p.get("bend"), taper=p.get("taper", 1.0))
        elif kind == "ellipsoid":
            obj = ellipsoid(p["name"], p["center"], p["radii"], coll, 12, 7)
        elif kind == "tube":
            obj = tube(p["name"], p["points"], p["radii"], coll)
        elif kind == "dot":
            x, z = p["at"]
            loc, nrm = surf.hit((x, 0, 10), (0, 0, -1))
            r = p["r"]
            obj = ellipsoid(p["name"], loc + nrm * (r * 0.3), (r, r, r * 0.7), coll, 8, 5)
        else:
            raise ValueError(kind)
        parts.append((obj, {"color": C[p["color"]], "material": mat, "stage": p["stage"]}))

    # face on both sides (the aquarium shows both), camera side first
    for side, suffix in ((-1, "L"), (1, "R")):
        for obj, role in face_parts(spec["eye"], surf, coll, side, suffix):
            color = {"eye": EYE_WHITE, "pupil": PUPIL, "shine": EYE_WHITE, "cheek": CHEEK}[role]
            material = "Neon" if role == "shine" else "SmoothPlastic"
            parts.append((obj, {"color": color, "material": material, "stage": 1, "transparency": 0.15 if role == "cheek" else 0}))

    # glow holder (invisible in game, carries the PointLight)
    g = spec["glow"]
    gobj = ellipsoid("Glow", g["pos"], (0.2, 0.2, 0.2), coll, 6, 4)
    parts.append((gobj, {"color": C["glow"], "material": "SmoothPlastic", "stage": 3, "transparency": 1,
                         "light": {"color": C["glow"], "range": g["range"], "brightness": g["brightness"]}}))

    # bank (manta) about the body axis toward the camera, baked into the meshes
    if spec.get("roll"):
        rot = Matrix.Rotation(math.radians(spec["roll"]), 4, "X")
        for obj, _ in parts:
            obj.data.transform(rot)

    # origins: body parts at the creature centre, attached parts at the point nearest the centre
    for obj, info in parts:
        verts = [v.co for v in obj.data.vertices]
        if obj.name in ("Body", "Belly"):
            continue
        nearest = min(verts, key=lambda c: c.length)
        set_origin(obj, nearest)
    return parts


def shade(parts, variant):
    for obj, _ in parts:
        if variant == "A":
            obj.data.shade_flat()
        else:
            obj.data.shade_smooth()
            obj.data.set_sharp_from_angle(angle=math.radians(35))


def check_watertight(obj):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    ok = all(e.is_manifold for e in bm.edges) and all(len(e.link_faces) == 2 for e in bm.edges)
    bm.free()
    return ok


def check_attached(parts):
    """Every visible part must touch the body, directly or through other parts (model-integrity
    check #255). Returns the names of detached parts."""
    dg = bpy.context.evaluated_depsgraph_get()
    visible = [(o, i) for o, i in parts if i.get("transparency", 0) < 1]
    trees = {o.name: BVHTree.FromObject(o, dg) for o, _ in visible}
    names = [o.name for o, _ in visible]
    linked = {"Body"}
    changed = True
    while changed:
        changed = False
        for n in names:
            if n in linked:
                continue
            if any(trees[n].overlap(trees[m]) for m in linked):
                linked.add(n)
                changed = True
    return [n for n in names if n not in linked]


def scale_ref(coll):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation((0, 0, -6)))
    return mesh_object("ScaleRef", bm, coll)


def export_fbx(spec, parts, variant):
    coll = parts[0][0].users_collection[0]
    ref = scale_ref(coll)
    bpy.ops.object.select_all(action="DESELECT")
    for obj, _ in parts:
        obj.select_set(True)
    ref.select_set(True)
    bpy.context.view_layer.objects.active = parts[0][0]
    path = os.path.join(OUT, f"{spec['id']}_{variant}.fbx")
    bpy.ops.export_scene.fbx(
        filepath=path,
        use_selection=True,
        object_types={"MESH"},
        apply_unit_scale=True,
        apply_scale_options="FBX_SCALE_NONE",
        use_mesh_modifiers=True,
        mesh_smooth_type="FACE",
        add_leaf_bones=False,
        bake_anim=False,
        axis_forward="-Z",
        axis_up="Y",
        use_custom_props=False,
        path_mode="AUTO",
    )
    bpy.data.objects.remove(ref)
    return path


def write_parts_json(spec, parts):
    data = {"id": spec["id"], "rarity": spec["rarity"], "units": "stud", "parts": []}
    for obj, info in parts:
        entry = {
            "name": obj.name,
            "folder": f"Stage{info['stage']}" if info["stage"] > 1 else "Stage1",
            "color": list(info["color"]),
            "material": info["material"],
        }
        if info.get("transparency"):
            entry["transparency"] = info["transparency"]
        if info.get("light"):
            L = info["light"]
            entry["light"] = {"color": list(L["color"]), "range": L["range"], "brightness": L["brightness"]}
        data["parts"].append(entry)
    with open(os.path.join(HERE, f"{spec['id']}.parts.json"), "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)


# ---------------------------------------------------------------------------------------------
# preview renders
# ---------------------------------------------------------------------------------------------
def material(name, color, neon=False, transparent=0.0, black=False):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if black:
        bsdf.inputs["Base Color"].default_value = (0, 0, 0, 1)
        bsdf.inputs["Roughness"].default_value = 1
        bsdf.inputs["Specular IOR Level"].default_value = 0
        return m
    c = (*[pow(v, 2.2) for v in rgb(color)], 1)
    bsdf.inputs["Base Color"].default_value = c
    bsdf.inputs["Roughness"].default_value = 0.55
    if neon:
        bsdf.inputs["Emission Color"].default_value = c
        bsdf.inputs["Emission Strength"].default_value = 0.9  # preview only: keeps the hue readable
    if transparent > 0:
        bsdf.inputs["Alpha"].default_value = 1 - transparent
    return m


def setup_render(sc, width, height):
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.resolution_x = width
    sc.render.resolution_y = height
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "Standard"
    sc.render.image_settings.file_format = "JPEG"  # small previews in the repo
    sc.render.image_settings.quality = 88
    world = bpy.data.worlds.new("World")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.62, 0.7, 0.86, 1)  # pastel sky
    bg.inputs["Strength"].default_value = 0.9


def render_set(spec, parts, variant, coll):
    sc = bpy.context.scene
    setup_render(sc, 900, 900)
    sun = bpy.data.lights.new("Sun", "SUN")
    sun.energy = 3.2
    sun_obj = bpy.data.objects.new("Sun", sun)
    sun_obj.rotation_euler = (math.radians(50), math.radians(-20), math.radians(25))
    coll.objects.link(sun_obj)
    cam_data = bpy.data.cameras.new("Cam")
    cam_data.sensor_fit = "VERTICAL"
    cam_data.angle_y = math.radians(FOV)
    cam = bpy.data.objects.new("Cam", cam_data)
    coll.objects.link(cam)
    sc.camera = cam

    # materials
    mats = {}
    for obj, info in parts:
        key = (tuple(info["color"]), info["material"], info.get("transparency", 0))
        if key not in mats:
            mats[key] = material(f"m{len(mats)}", info["color"], neon=info["material"] == "Neon", transparent=info.get("transparency", 0))
        obj.data.materials.clear()
        obj.data.materials.append(mats[key])
        obj.hide_render = info.get("transparency", 0) >= 1
    black = material("black", (0, 0, 0), black=True)

    pose = Matrix.Rotation(math.radians(GAME_PITCH), 4, "X") @ Matrix.Rotation(math.radians(-GAME_YAW), 4, "Z")
    base = {obj.name: obj.matrix_world.copy() for obj, _ in parts}

    def look(dist):
        cam.location = (0, -dist, dist * 0.06)
        cam.rotation_euler = (math.radians(90 - math.degrees(math.atan(0.06))), 0, 0)

    flight_dist = (FLIGHT_VIEW / 2) / math.tan(math.radians(FOV / 2))
    for stage in (1, 2, 3):
        s = STAGE_SCALE[stage]
        M = pose @ Matrix.Diagonal((s, s, s, 1))
        for obj, info in parts:
            obj.matrix_world = M @ base[obj.name]
            obj.hide_render = info["stage"] > stage or info.get("transparency", 0) >= 1
        tag = f"{spec['id']}_{variant}_s{stage}"
        # card size
        setup_size(sc, 900, 900)
        look(14)
        sc.render.filepath = os.path.join(RENDER, tag + "_card.jpg")
        bpy.ops.render.render(write_still=True)
        # flight size (whole 16:9 frame, creature at game size)
        setup_size(sc, 1280, 720)
        look(flight_dist)
        sc.render.filepath = os.path.join(RENDER, tag + "_flight.jpg")
        bpy.ops.render.render(write_still=True)
        # black silhouette (card distance, white background)
        sc.world.node_tree.nodes["Background"].inputs["Color"].default_value = (1, 1, 1, 1)
        saved = {}
        for obj, _ in parts:
            saved[obj.name] = list(obj.data.materials)
            obj.data.materials.clear()
            obj.data.materials.append(black)
        setup_size(sc, 900, 900)
        look(14)
        sc.render.filepath = os.path.join(RENDER, tag + "_sil.jpg")
        bpy.ops.render.render(write_still=True)
        for obj, _ in parts:
            obj.data.materials.clear()
            for m in saved[obj.name]:
                obj.data.materials.append(m)
        sc.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.62, 0.7, 0.86, 1)
    for obj, _ in parts:
        obj.matrix_world = base[obj.name]


def setup_size(sc, w, h):
    sc.render.resolution_x = w
    sc.render.resolution_y = h


# ---------------------------------------------------------------------------------------------
def main():
    report = {}
    for make in CREATURES:
        spec = make()
        if ONLY and spec["id"] not in ONLY:
            continue
        for variant in ("A", "B"):
            reset_scene()
            coll = bpy.context.scene.collection
            parts = build(spec, coll)
            shade(parts, variant)
            leaks = [o.name for o, _ in parts if not check_watertight(o)]
            detached = check_attached(parts)
            tris = {1: 0, 2: 0, 3: 0}
            for obj, info in parts:
                if info.get("transparency", 0) >= 1:
                    continue
                tris[info["stage"]] += tri_count(obj)
            report[f"{spec['id']}_{variant}"] = {
                "tris_stage1": tris[1],
                "tris_all_stages": tris[1] + tris[2] + tris[3],
                "not_watertight": leaks,
                "detached": detached,
                "parts": len(parts),
            }
            export_fbx(spec, parts, variant)
            if variant == "A":
                write_parts_json(spec, parts)
            if DO_RENDER:
                render_set(spec, parts, variant, coll)
    with open(os.path.join(OUT, "report.json"), "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2)
    print("REPORT", json.dumps(report))


main()
