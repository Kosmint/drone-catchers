"""Draft store thumbnails (1920x1080) from Studio captures. Nothing is uploaded.

Usage: python art/store_thumbs.py <flight.jpg> <hub.jpg> <aerial.jpg>
The captures are Studio screen_capture JPGs with the HUD hidden (see plan/qa/store-listing.md,
section 3). Each one is cropped to 16:9, scaled to 1920x1080 and given the game title and a
short tagline. Output: art/out/store-thumbs/thumb_<n>.png and _sheet.png.
"""

import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = os.path.join(os.path.dirname(__file__), "out", "store-thumbs")
W, H = 1920, 1080
FONT_TITLE = "C:/Windows/Fonts/seguibl.ttf"
FONT_TAG = "C:/Windows/Fonts/segoeuib.ttf"

# (crop box in the source capture, tagline)
SHOTS = [
    ((470, 165, 1368, 670), "CATCH SKY CREATURES"),
    ((178, 0, 1369, 670), "BUILD YOUR SKY BASE"),
    ((0, 0, 1193, 670), "LAUNCH. CATCH. COLLECT."),
]


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(path, size)
    except OSError:
        return ImageFont.load_default()


def outlined(draw: ImageDraw.ImageDraw, xy, text, fnt, fill, stroke, width):
    draw.text(xy, text, font=fnt, fill=fill, stroke_width=width, stroke_fill=stroke)


def make(src: str, box, tagline: str) -> Image.Image:
    img = Image.open(src).convert("RGB").crop(box).resize((W, H), Image.LANCZOS)
    img = img.filter(ImageFilter.UnsharpMask(radius=2, percent=60, threshold=2))

    # soft dark band at the bottom so the title reads on any background
    band = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bd = ImageDraw.Draw(band)
    for i in range(320):
        a = int(150 * (i / 320) ** 1.6)
        bd.line([(0, H - 320 + i), (W, H - 320 + i)], fill=(14, 18, 40, a))
    img = Image.alpha_composite(img.convert("RGBA"), band)

    d = ImageDraw.Draw(img)
    title = font(FONT_TITLE, 132)
    tag = font(FONT_TAG, 58)
    outlined(d, (72, H - 250), "DRONE CATCHERS", title, (255, 214, 77), (24, 32, 72), 10)
    outlined(d, (80, H - 100), tagline, tag, (120, 232, 255), (24, 32, 72), 6)
    return img.convert("RGB")


def main() -> None:
    srcs = sys.argv[1:4]
    if len(srcs) != 3:
        sys.exit(__doc__)
    os.makedirs(OUT, exist_ok=True)
    thumbs = []
    for n, (src, (box, tagline)) in enumerate(zip(srcs, SHOTS), start=1):
        t = make(src, box, tagline)
        t.save(os.path.join(OUT, f"thumb_{n}.png"))
        thumbs.append(t)
    sheet = Image.new("RGB", (960 * 3 + 40, 540 + 40), (28, 32, 56))
    for i, t in enumerate(thumbs):
        sheet.paste(t.resize((960, 540), Image.LANCZOS), (10 + i * 970, 20))
    sheet.save(os.path.join(OUT, "_sheet.png"))


if __name__ == "__main__":
    main()
