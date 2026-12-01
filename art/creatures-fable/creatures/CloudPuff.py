"""Cloud Puff (Common, Low Sky, Drifter): "Soft as a cloud and twice as lazy."

A lumpy little cumulus with a lilac belly, half-closed sleepy eyes, a tail of shrinking puffs
and two small fins. Stage 2: it starts to rain (a trail of three drops). Stage 3: a Neon
sun rises behind its back.
"""

from kit import C, MID_PLANE, Profile, star_outline, tube_bmesh

ID = "CloudPuff"
RARITY = "Common"
ROOT_X = -0.2

COLORS = {
    "body": (236, 241, 251),  # config 243,246,251, a touch cooler so it is never pure white
    "shade": (222, 226, 246),  # the puffs on the flanks: a second value, so it holds on cloud white
    "belly": (206, 192, 236),  # lilac belly, like a cloud's shaded base
    "flipper": (186, 170, 228),
    "mouth": (126, 110, 184),
    "drop": (140, 196, 248),
    "sun": (255, 212, 104),
    "rays": (250, 184, 70),
}

P = dict(
    # x, top, bottom, half width: a fat bean with a round back end
    body_keys=[
        (-1.95, 0.05, 0.05, 0.05), (-1.86, 0.30, 0.24, 0.30), (-1.62, 0.54, 0.38, 0.58), (-1.30, 0.70, 0.46, 0.76),
        (-0.90, 0.82, 0.52, 0.88), (-0.30, 0.92, 0.56, 0.98), (0.40, 0.95, 0.58, 1.02), (1.00, 0.92, 0.56, 0.98),
        (1.50, 0.82, 0.52, 0.88), (1.80, 0.64, 0.46, 0.70), (1.95, 0.42, 0.34, 0.46), (2.02, 0.05, 0.05, 0.05),
    ],
    belly_keys=[(-1.97, 0.0), (-1.50, 0.02), (0.60, 0.06), (1.40, 0.02), (1.90, -0.04), (2.02, 0.0)],
    ring_xs=[1.96, 1.84, 1.60, 1.25, 0.80, 0.30, -0.20, -0.70, -1.15, -1.50, -1.76, -1.90],
    # cumulus bumps: name, centre, radii, colour, segments, rings
    puffs=[
        ("PuffHead", (1.00, 0, 0.82), (0.78, 0.74, 0.70), "body", 10, 6),
        ("PuffMid", (0.00, 0, 1.14), (0.92, 0.84, 0.84), "body", 10, 6),
        ("PuffRear", (-1.00, 0, 0.80), (0.78, 0.70, 0.66), "body", 9, 6),
        ("PuffSideR", (0.15, -0.66, 0.52), (0.66, 0.50, 0.56), "shade", 8, 5),
        ("PuffSideL", (0.15, 0.66, 0.52), (0.66, 0.50, 0.56), "shade", 8, 5),
        ("PuffEnd1", (-2.06, 0, 0.30), (0.42, 0.38, 0.42), "body", 8, 5),  # the tail: two shrinking puffs
        ("PuffEnd2", (-2.56, 0, 0.56), (0.27, 0.24, 0.25), "shade", 6, 4),
    ],
    eye=(1.22, 0.46),
    eye_r=(0.265, 0.282, 0.120),
    pupil_r=(0.186, 0.204, 0.052),
    cheek=(0.86, 0.18),
    mouth=[(1.92, 0.06), (1.84, -0.03), (1.72, -0.08), (1.60, -0.07), (1.50, 0.00)],
    # a rain trail: three drops of different sizes, staggered toward the tail and slanting back
    # (never two upright parts side by side under the body: they read as legs)
    drops=[(-1.20, -0.40, 1.10), (-2.00, -0.06, 0.80), (-2.54, 0.36, 0.55)],  # x, top z, size: they climb with the tail
    sun=(-1.20, 1.66),
    tall=(1.22, 1.12),  # body height: top and bottom, so it is not a sliver in flight
)

FLIPPER = [
    (0.00, -0.30, C), (0.08, 0.00), (0.06, 0.35), (-0.14, 0.66), (-0.46, 0.80), (-0.74, 0.66), (-0.70, 0.30),
    (-0.58, 0.00), (-0.52, -0.30, C),
]
FLIPPER_SPINE = [(-0.26, -0.1), (-0.34, 0.40)]


def build(c):
    kt, kb = P["tall"]
    keys = [(x, top * kt, bottom * kb, w) for (x, top, bottom, w) in P["body_keys"]]
    prof = Profile(keys, nose=(2.02, 0.0), tail=(-1.97, 0.0), pow_top=1.0, pow_bot=0.66, belly_keys=P["belly_keys"])
    c.body(prof, P["ring_xs"], top_segs=8, belly_segs=5)
    for name, centre, radii, colour, segs, rings in P["puffs"]:
        c.blob(name, centre, radii, colour, segs=segs, rings=rings)
    # small fins on the flanks, swept back
    c.fin_pair("Flipper", FLIPPER, FLIPPER_SPINE, (0.55, -0.92, -0.10), 22.0, sweep=40.0, color="flipper", mid=0.20, tip=0.13)
    c.face(c.surf_ray, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], lid=0.44, eye_segs=12,
           shine_r=0.05, shine_out=0.142, shine_shift=(0.10, 0.02), cheek_r=(0.14, 0.09, 0.045), mouth_kw=dict(half=0.028, out=0.016))

    # Stage 2: it starts to rain: a trail of three drops behind and under it
    for i, (x, z, k) in enumerate(P["drops"]):
        path = [(x, 0, z), (x - 0.10 * k, 0, z - 0.20 * k), (x - 0.22 * k, 0, z - 0.42 * k), (x - 0.30 * k, 0, z - 0.56 * k)]
        c.add("Drop%d" % (i + 1), tube_bmesh(path, [0.05 * k, 0.12 * k, 0.19 * k, 0.12 * k], segs=7), "drop", stage=2, sharp=80)

    # Stage 3: a Neon sun rising behind its back
    sx, sz = P["sun"]
    c.blob("Glow", (sx, 0, sz), (0.56, 0.17, 0.56), "sun", stage=3, material="Neon", segs=12, rings=6, core=False)
    c.fin("GlowRays", star_outline(sx, sz, 0.92, 0.66, 8, 0.3), [(sx, sz)], MID_PLANE, color="rays", stage=3, material="Neon", mid=0.12, tip=0.12, smooth=False)
