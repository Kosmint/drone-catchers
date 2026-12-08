"""Draft store thumbnails from Studio captures. Nothing is uploaded.

Usage: python art/store_thumbs.py <flight> <reward> <base>
The captures come from a 1920x1080 PC playtest viewport with the game UI hidden (see
plan/qa/store-listing.md, section 3); the base shot may be a frame pulled from a video_capture of
the launch (the encoder rounds the height to 1088, so that viewport is 1920x1088). Each one is
centre-cropped to 16:9 at its own resolution (no upscaling, no zoom) and given the game title and
a short tagline, sized to the image.
Output: art/out/store-thumbs/thumb_<n>.png and _sheet.png.
"""

import os
import sys

from PIL import Image, ImageDraw, ImageFont

OUT = os.path.join(os.path.dirname(__file__), "out", "store-thumbs")
FONT_TITLE = "C:/Windows/Fonts/seguibl.ttf"
FONT_TAG = "C:/Windows/Fonts/segoeuib.ttf"

# taglines, in the order flight, reward, base (#747; reward caption matches the aquarium, 2026-12-08)
TAGLINES = ["CATCH SKY CREATURES", "COLLECT GLOWING CREATURES", "LAUNCH. CATCH. COLLECT."]


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(path, size)
    except OSError:
        return ImageFont.load_default()


def crop_16_9(img: Image.Image) -> Image.Image:
    w, h = img.size
    if w * 9 > h * 16:  # too wide: trim the sides
        nw = round(h * 16 / 9)
        x = (w - nw) // 2
        return img.crop((x, 0, x + nw, h))
    nh = round(w * 9 / 16)
    y = (h - nh) // 2
    return img.crop((0, y, w, y + nh))


def make(src: str, tagline: str) -> Image.Image:
    img = crop_16_9(Image.open(src).convert("RGB"))
    w, h = img.size
    k = h / 1080  # layout was designed at 1080p; scale it to the native height

    # soft dark band at the bottom so the title reads on any background
    band = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(band)
    bh = round(320 * k)
    for i in range(bh):
        a = int(150 * (i / bh) ** 1.6)
        bd.line([(0, h - bh + i), (w, h - bh + i)], fill=(14, 18, 40, a))
    img = Image.alpha_composite(img.convert("RGBA"), band)

    d = ImageDraw.Draw(img)
    title = font(FONT_TITLE, round(132 * k))
    tag = font(FONT_TAG, round(58 * k))
    d.text(
        (round(72 * k), h - round(250 * k)),
        "DRONE CATCHERS",
        font=title,
        fill=(255, 214, 77),
        stroke_width=max(2, round(10 * k)),
        stroke_fill=(24, 32, 72),
    )
    d.text(
        (round(80 * k), h - round(100 * k)),
        tagline,
        font=tag,
        fill=(120, 232, 255),
        stroke_width=max(1, round(6 * k)),
        stroke_fill=(24, 32, 72),
    )
    return img.convert("RGB")


def main() -> None:
    srcs = sys.argv[1:4]
    if len(srcs) != 3:
        sys.exit(__doc__)
    os.makedirs(OUT, exist_ok=True)
    thumbs = []
    for n, (src, tagline) in enumerate(zip(srcs, TAGLINES), start=1):
        t = make(src, tagline)
        t.save(os.path.join(OUT, f"thumb_{n}.png"))
        print(f"thumb_{n}.png {t.size[0]}x{t.size[1]}")
        thumbs.append(t)
    tw = min(t.size[0] for t in thumbs)
    th = round(tw * 9 / 16)
    sheet = Image.new("RGB", (tw * 3 + 40, th + 40), (28, 32, 56))
    for i, t in enumerate(thumbs):
        sheet.paste(t.resize((tw, th), Image.LANCZOS), (10 + i * (tw + 10), 20))
    sheet.save(os.path.join(OUT, "_sheet.png"))


if __name__ == "__main__":
    main()
