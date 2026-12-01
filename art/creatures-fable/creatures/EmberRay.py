"""Ember Ray (Uncommon, Sunset Heights, Drifter): "Glides on the heat rising off sunset clouds."

A stingray: a low dome body, two big triangular wings angled down so the camera sees their
lit upper face, and a long whip tail that ends in an ember. Stage 2: ember plates along the
spine and ember spots on the back. Stage 3: it runs hot: the ember swells into a Neon orb and heat bands glow round
its body.
"""

from kit import C, MID_PLANE, Profile, Vector, loft, round_path, tube_bmesh

ID = "EmberRay"
RARITY = "Uncommon"
ROOT_X = 0.2

COLORS = {
    # Sunset Heights is a mid magenta-violet sky: dark red wings sank into it, light ember orange holds
    "body": (246, 124, 100),  # config 255,154,122, a step redder so the wings can be the light block
    "belly": (255, 226, 196),
    "wing": (255, 188, 124),  # light ember orange: a clear value step above the body and the sky
    "fin": (150, 50, 66),  # a dark maroon tail: the dark accent
    "ember": (255, 204, 96),
    "mouth": (156, 62, 60),
    "glow": (255, 164, 66),
}

P = dict(
    # a flat dome: x, top, bottom, half width
    body_keys=[
        (-1.40, 0.04, 0.04, 0.04), (-1.30, 0.12, 0.10, 0.14), (-1.00, 0.24, 0.18, 0.32), (-0.50, 0.36, 0.24, 0.52),
        (0.10, 0.44, 0.28, 0.66), (0.70, 0.46, 0.28, 0.70), (1.20, 0.42, 0.26, 0.62), (1.60, 0.32, 0.22, 0.46),
        (1.85, 0.20, 0.15, 0.28), (1.97, 0.04, 0.04, 0.04),
    ],
    belly_keys=[(-1.42, 0.0), (-0.60, -0.06), (0.40, -0.10), (1.40, -0.08), (1.90, -0.02), (1.99, 0.0)],
    ring_xs=[1.92, 1.80, 1.60, 1.30, 0.95, 0.55, 0.15, -0.25, -0.65, -1.00, -1.22, -1.34],
    eye=(1.22, 0.13),
    eye_r=(0.190, 0.200, 0.100),
    pupil_r=(0.135, 0.150, 0.050),
    cheek=(0.94, 0.02),
    mouth=[(1.90, -0.02), (1.80, -0.06), (1.68, -0.07), (1.58, -0.04)],
    whip=([(-0.95, 0, 0.08), (-1.55, 0, 0.10), (-2.15, 0, 0.20), (-2.70, 0, 0.44), (-3.10, 0, 0.84), (-3.24, 0, 1.24)], [0.30, 0.25, 0.20, 0.16, 0.13, 0.11]),
    ember=((-3.26, 0, 1.44), (0.26, 0.26, 0.26)),
    bands=[0.36, -0.15, -0.66],  # Stage 3 heat bands: x of each
    spikes=[(0.90, 0.36), (0.30, 0.38), (-0.30, 0.32)],  # x, base height
    spots=[(0.62, 0.30, 0.12), (0.10, 0.30, 0.10), (-0.40, 0.24, 0.085)],  # x, z, radius
)

# the ray's wing: a long-rooted triangle, (chord u, span v), v < 0 inside the body
WING = [
    (0.00, -0.25, C), (0.00, 0.00), (-0.35, 0.60), (-0.85, 1.25), (-1.30, 1.70, C), (-1.60, 1.20), (-2.00, 0.60),
    (-2.45, 0.10), (-2.60, 0.00), (-2.60, -0.25, C),
]
WING_SPINE = [(-1.30, -0.1), (-1.30, 0.5), (-1.30, 1.2)]


def build(c):
    prof = Profile(P["body_keys"], nose=(1.99, 0.0), tail=(-1.42, 0.0), pow_top=1.0, pow_bot=0.9, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=6)
    # 30 degrees down: at any point of the flap the camera-side wing shows its upper face
    c.fin_pair("Wing", WING, WING_SPINE, (1.50, -0.40, 0.00), 30.0, color="wing", mid=0.20, tip=0.11, bend=-0.16)
    path, radii = P["whip"]
    dense = round_path(path)
    thick = [radii[i // 2] if i % 2 == 0 else (radii[i // 2] + radii[i // 2 + 1]) / 2 for i in range(len(dense))]
    c.add("WhipTail", tube_bmesh(dense, thick, segs=6), "fin", sharp=80)  # static: the ember sits on its tip
    centre, radii = P["ember"]
    c.blob("Ember", centre, radii, "ember", segs=8, rings=5, core=False)
    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.105, 0.07, 0.04), toward_camera=0.35)

    # Stage 2: ember plates along the spine and ember spots on the back
    for i, (x, z) in enumerate(P["spikes"]):
        outline = [(x + 0.24, z - 0.12, C), (x + 0.06, z + 0.22), (x - 0.22, z + 0.46, C), (x - 0.20, z + 0.10), (x - 0.24, z - 0.12, C)]
        c.fin("CrestSpike%d" % (i + 1), outline, [(x, z), (x - 0.08, z + 0.24)], MID_PLANE, color="ember", stage=2, mid=0.16, tip=0.11)
    for i, (x, z, r) in enumerate(P["spots"]):
        for side, tag in ((-1.0, "R"), (1.0, "L")):
            c.spot("Spot%d%s" % (i + 1, tag), prof.surf, (x, z), r, "ember", side, stage=2)

    # Stage 3: it runs hot: the ember swells into a Neon orb and heat bands glow round its body
    centre, _ = P["ember"]
    c.blob("Glow", centre, (0.46, 0.46, 0.46), "glow", stage=3, material="Neon", segs=10, rings=6, core=False)
    for i, x in enumerate(P["bands"]):
        loops = prof.full_loops([x + 0.07, x - 0.07], 10, [1.06, 1.06])
        c.add("GlowBand%d" % (i + 1), loft(loops, Vector((x + 0.08, 0, 0.05)), Vector((x - 0.08, 0, 0.05))), "glow", stage=3, material="Neon")
