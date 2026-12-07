"""Build the Drone Catchers creatures in headless Blender 5.3.

Run from the repo root:
    blender.exe --background --factory-startup --python art/creatures-fable/build_creatures.py -- [Ids...] [flags]

No Ids = every module in creatures/. Flags:
    --no-render   build, check and export only
    --verify      re-import each out/<Id>.fbx and compare it with out/<Id>.parts.json (no build)
    --all         build every creature into one file: out/all_creatures.fbx + out/all.parts.json
                  (object names are prefixed "<Id>__" there, because Blender names must be unique)

Per creature (art/creatures-fable/out/): <Id>.fbx, <Id>.parts.json, render/<Id>/*.png.
The sheets are composed afterwards by make_sheets.py (system Python + Pillow).
"""

import importlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import bpy  # noqa: E402

import kit  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
FLAGS = {a for a in ARGV if a.startswith("--")}

# roster order (Config/Creatures.luau)
ORDER = [
    "CloudPuff", "BreezeFin", "ChimeLark", "SkySkipper", "DewWing", "HaloGlider", "NimbusWink",
    "DuskMoth", "EmberRay", "PuffMole", "AmberKite", "CinderSnout", "DuskManta", "PebbleSurfer",
    "StarKrill", "AuroraWisp", "FrostDrifter", "Skyhorn",
    # Chapter 2 (#340)
    "OrbitMite", "SolarLeaf", "SatCrab", "CraterMoth", "LunarJelly", "DustSerpent", "GravityPearl", "RockNibbler", "CometFox", "BeltWarden", "VoidOrca",
    # Secret (#593/#602): one per chapter, never in a zone spawn table
    "HushLantern", "RedHollowMoth",
    # Robux special pets (#668): own files, no stages, never in a zone spawn table
    "PetNimbus", "PetComet", "PetLuna",
]


def available():
    have = {f[:-3] for f in os.listdir(os.path.join(HERE, "creatures")) if f.endswith(".py") and not f.startswith("_")}
    return [i for i in ORDER if i in have] + sorted(have - set(ORDER))


def make(cid, prefix="", offset=(0, 0, 0)):
    mod = importlib.import_module("creatures." + cid)
    c = kit.Creature(mod.ID, mod.RARITY, mod.COLORS, root_x=getattr(mod, "ROOT_X", 0.0), root_z=getattr(mod, "ROOT_Z", 0.0), prefix=prefix)
    mod.build(c)
    c.check()
    c.assemble(offset)
    return c


def main():
    ids = [a for a in ARGV if not a.startswith("--")] or available()
    os.makedirs(kit.OUT, exist_ok=True)
    ok = True
    if "--verify" in FLAGS:
        for cid in ids:
            with open(os.path.join(kit.OUT, cid + ".parts.json"), encoding="utf-8") as fh:
                ok = kit.verify_fbx(os.path.join(kit.OUT, cid + ".fbx"), [json.load(fh)]) and ok
    elif "--all" in FLAGS:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        coll = bpy.context.scene.collection
        docs, objects = [], [kit.scale_ref(coll, (0, 0, -8.0))]
        for i, cid in enumerate(ids):
            offset = ((i % 6) * 16.0 - 40.0, (i // 6) * 16.0, 0.0)  # a 6-wide grid, 16 studs apart
            c = make(cid, prefix=cid + "__", offset=offset)
            ok = ok and c.ok
            c.report["fbx_prefix"] = cid + "__"
            c.report["fbx_offset"] = [offset[0], offset[2], -offset[1]]  # Roblox axes
            docs.append(c.report)
            objects += c.objects()
        doc = dict(
            file="all_creatures.fbx",
            note="Each creature is a top-level node named by its Id. Object names carry the prefix '<Id>__' (strip it: the real part name is 'name'). fbx_offset = where its Root sits in the file (Roblox axes). One ScaleRef (1x1x1).",
            creatures=docs,
        )
        with open(os.path.join(kit.OUT, "all.parts.json"), "w", encoding="utf-8", newline="\n") as fh:
            json.dump(doc, fh, indent=1)
            fh.write("\n")
        path = os.path.join(kit.OUT, "all_creatures.fbx")
        kit.export_fbx(path, objects)
        ok = kit.verify_fbx(path, docs) and ok
    else:
        for cid in ids:
            bpy.ops.wm.read_factory_settings(use_empty=True)
            c = make(cid)
            ok = ok and c.ok
            c.write_json()
            ref = kit.scale_ref(bpy.context.scene.collection)
            kit.export_fbx(os.path.join(kit.OUT, cid + ".fbx"), [ref] + c.objects())
            if "--no-render" not in FLAGS:
                sc, cam = kit.setup_scene()
                kit.render_creature(c, sc, cam, {})
    print("BUILD", "OK" if ok else "FAILED")
    if not ok:
        sys.exit(1)


main()
