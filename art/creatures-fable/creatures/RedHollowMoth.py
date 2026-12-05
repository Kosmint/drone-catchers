"""Red Hollow Moth (Secret, Moon Approach, Drifter): "Its hollow wings fill with red light whenever the Blood Moon rises."

A slim, elegant moth with a round crimson head and a blush-pink chest fluff. Its wings are
hollow: each one is only a glowing red frame with two veins, and the black sky shows through.
The broad, pointed forewings stand up over the back like a butterfly's at rest, so the camera
sees the whole frame; the hindwings trail back and a little down and run out into short
swallowtails that end in a small open loop. Feathery leaf antennae and a pale Neon crescent on
its head mark it as the rarest find of the Moon.
Stage 2: a fluffy blush collar round the neck and a tail tuft.
Stage 3 (the Blood Moon rises): a Neon red blood moon fills the crescent (an eclipse) and two
red light bands glow round the abdomen.
Unlike the Crater Moth (a round grey ball with solid round wings) it is dark crimson, slim, with
see-through frame wings and swallowtails, so it reads from far away as a different, special moth.
Against the grey Moon dust the crimson body and the bright frames both stand out.
"""

from math import cos, radians, sin

from kit import C, MID_PLANE, X, Profile, Vector, band_bmesh, crescent_outline, ellipsoid_bmesh, join_bmesh, mirrored_y, torus_bmesh, wing_frame

ID = "RedHollowMoth"
RARITY = "Secret"
ROOT_X = 0.1

COLORS = {
    "body": (160, 30, 52),  # config 190,40,60, one step deeper: dark crimson
    "belly": (236, 146, 162),
    "frame": (240, 48, 80),  # Neon: the hollow wing frames
    "fin": (200, 72, 100),  # feathery antennae: rose, so they show on the black sky
    "fluff": (255, 220, 228),
    "moon": (255, 238, 218),
    "glow": (226, 26, 58),
    "mouth": (92, 12, 30),
    "cheek": (255, 160, 182),
}

P = dict(
    body_keys=[
        (-1.40, 0.05, 0.05, 0.05), (-1.28, 0.24, 0.24, 0.24), (-0.95, 0.42, 0.42, 0.42), (-0.45, 0.54, 0.54, 0.54),
        (0.05, 0.64, 0.60, 0.62), (0.45, 0.74, 0.68, 0.72), (0.85, 0.78, 0.72, 0.76), (1.20, 0.68, 0.64, 0.68),
        (1.45, 0.46, 0.42, 0.46), (1.56, 0.23, 0.21, 0.23), (1.60, 0.04, 0.04, 0.04),
    ],
    zc_keys=[(-1.42, -0.18), (-0.50, -0.04), (0.20, 0.0), (1.62, 0.0)],  # the abdomen hangs a little
    belly_keys=[(-1.42, -0.26), (-0.50, -0.24), (0.40, -0.26), (1.20, -0.22), (1.58, -0.04), (1.62, 0.0)],
    ring_xs=[1.56, 1.45, 1.30, 1.10, 0.85, 0.55, 0.25, -0.10, -0.45, -0.78, -1.05, -1.25, -1.36],
    eye=(1.08, 0.22),
    eye_r=(0.25, 0.27, 0.11),
    pupil_r=(0.175, 0.19, 0.05),
    cheek=(0.86, -0.14),
    mouth=[(1.55, -0.08), (1.47, -0.13), (1.37, -0.13), (1.29, -0.09)],
)

# forewing frame (chord u, span v; v < 0 is inside the body): a broad moth forewing with a pointed tip
FORE = [
    (0.30, -0.35), (0.46, 0.30), (0.70, 1.00), (0.90, 1.70), (0.84, 2.10), (0.40, 2.16), (-0.30, 1.94),
    (-0.90, 1.50), (-1.10, 0.90), (-0.95, 0.30), (-0.62, -0.35),
]
# two veins fan out from the root, so the empty frame reads as a wing, not a hoop
FORE_VEINS = [
    [(-0.12, -0.10), (0.16, 0.80), (0.40, 1.50), (0.52, 2.00)],
    [(-0.20, -0.10), (-0.46, 0.70), (-0.80, 1.30)],
]
# hindwing frame: a rounded wing that runs out into a short swallowtail with an open loop at the tip
HIND = [
    (0.10, -0.35), (0.30, 0.25), (0.30, 0.80), (0.05, 1.20), (-0.25, 1.42), (-0.40, 1.80), (-0.36, 2.16),
    (-0.58, 2.38), (-0.80, 2.16), (-0.72, 1.80), (-0.72, 1.40), (-0.88, 0.90), (-0.76, 0.30), (-0.48, -0.35),
]
HIND_VEINS = [[(-0.18, -0.10), (-0.18, 0.60), (-0.32, 1.14)]]

ANTENNA = [(0.00, -0.25, C), (0.09, 0.30), (0.13, 0.76), (0.07, 1.12), (-0.03, 1.26, C), (-0.08, 0.96), (-0.08, 0.40), (-0.05, -0.25, C)]
ANTENNA_SPINE = [(0.02, 0.0), (0.03, 0.90)]
MOON = (1.04, 0.98, 0.30)  # the crescent on the head: centre x, z and radius


def hind_frame(origin, back=1.0, out=0.40, down=0.10):
    """Frame for a hindwing on the camera side whose span runs backward (chord u = up)."""
    span = Vector((-back, -out, -down)).normalized()
    up = Vector((0, 0, 1))
    chord = (up - span * up.dot(span)).normalized()
    return (Vector(origin), chord, span)


def frame_wing(c, name, outline, veins, fr, band=0.30, vein=(0.16, 0.09), thick=0.12):
    """A hollow wing: one Neon frame loop plus its veins, as one part per side (they move together).
    fr = the frame of the camera-side wing; the far one is its mirror."""
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        shells = [band_bmesh(outline, fr, band, thick, closed=True, segs=6)]
        shells += [band_bmesh(v, fr, list(vein), thick * 0.9, closed=False, segs=5) for v in veins]
        bm = join_bmesh(shells)
        if side > 0:
            mirrored_y(bm)
        c.add(name + tag, bm, "frame", material="Neon", sharp=60)


def build(c):
    prof = Profile(P["body_keys"], nose=(1.62, 0.0), tail=(-1.42, -0.18), pow_top=1.0, pow_bot=0.94, belly_keys=P["belly_keys"], zc_keys=P["zc_keys"])
    c.body(prof, P["ring_xs"], top_segs=9, belly_segs=7)
    # a blush chest fluff under the head
    c.blob("Fluff", (0.62, 0.0, -0.46), (0.40, 0.56, 0.28), "fluff", segs=10, rings=5, core=False)

    # hollow frame wings held up nearly upright over the back, like a butterfly at rest: the camera
    # looks at the face of the frame and the far wing hides behind the near one (they flap)
    frame_wing(c, "Wing", FORE, FORE_VEINS, wing_frame((0.10, -0.30, 0.45), -80.0, -1.0, 18.0))
    # hindwings trail back and a little down, the far one hidden behind the near one, with the
    # swallowtails behind the abdomen; static on purpose
    # ("Hindwing", no idle prefix): that far behind Root the runner would hinge them in the air
    frame_wing(c, "Hindwing", HIND, HIND_VEINS, hind_frame((-0.20, -0.20, 0.05), out=0.12, down=0.38), band=0.26)

    # feathery leaf antennae (static "Feeler": they arc over the head)
    for side, tag in ((-1.0, "R"), (1.0, "L")):
        fr = (Vector((1.22, side * 0.18, 0.46)), X, Vector((0.30, side * 0.34, 0.90)).normalized())
        c.fin("Feeler" + tag, ANTENNA, ANTENNA_SPINE, fr, color="fin", mid=0.10, tip=0.07)
    # the Secret mark: a pale Neon crescent standing on the head, open toward the front
    cx, cz, r = MOON
    k = r / 0.52
    c.fin("CrestMoon", crescent_outline(cx, cz, r, r * 0.66, 105, 285, 8), [(cx - 0.22 * k, cz - 0.43 * k), (cx - 0.43 * k, cz - 0.06 * k)],
          MID_PLANE, color="moon", material="Neon", mid=0.12, tip=0.10, smooth=False)

    c.face(prof.surf, P["eye"], P["eye_r"], P["pupil_r"], cheek=P["cheek"], mouth=P["mouth"], cheek_r=(0.12, 0.08, 0.042))

    # Stage 2: a fluffy blush collar round the neck and a tail tuft
    # (a ring of overlapping soft puffs, so it reads as fur and not as a belt)
    rad = (prof.HT(0.42) + prof.HB(0.42)) / 2
    for i in range(10):
        a = radians(18 + 36 * i)
        c.blob("Ruff%d" % (i + 1), (0.42, cos(a) * rad * 0.96, prof.ZC(0.42) + sin(a) * rad * 0.96), (0.24, 0.31, 0.31), "fluff", stage=2, segs=8, rings=5, core=False)
    c.blob("Tuft", (-1.40, 0, -0.22), (0.40, 0.34, 0.32), "fluff", stage=2, segs=8, rings=5, core=False)

    # Stage 3: the Blood Moon rises: a red moon fills the crescent, red light bands round the abdomen
    c.add("Glow", ellipsoid_bmesh((cx + 0.02, 0, cz), (0.21, 0.07, 0.21), segs=12, rings=6, axes=(X, Vector((0, 1, 0)), Vector((0, 0, 1)))), "glow",
          stage=3, material="Neon", sharp=80)
    for i, x in enumerate((-0.55, -0.95)):
        rad = (prof.HT(x) + prof.HB(x)) / 2
        c.add("GlowBand%d" % (i + 1), torus_bmesh((x, 0, prof.ZC(x)), (Vector((0, 1, 0)), Vector((0, 0, 1)), X), rad, 0.065, segs=16, tube=5),
              "glow", stage=3, material="Neon", sharp=80)
