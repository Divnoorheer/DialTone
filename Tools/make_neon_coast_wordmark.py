#!/usr/bin/env python3
"""Render a Neon Coast Dialtone wordmark using the Rage Italic font supplied in the workspace."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont


ROOT = Path(__file__).resolve().parents[1]
FONT = ROOT.parents[3] / "rage italic.ttf"
OUTPUT = ROOT / "NativeRadio" / "Design" / "LogoConcepts" / "neon-coast-wordmark.png"
SIZE = 1024
TEXT_SCALE = 4


def gradient(size, top, bottom):
    width, height = size
    strip = Image.new("RGB", (1, height))
    for y in range(height):
        t = y / max(1, height - 1)
        color = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        strip.putpixel((0, y), color)
    return strip.resize(size).convert("RGBA")


def render():
    if not FONT.is_file():
        raise FileNotFoundError(f"Rage Italic font not found: {FONT}")

    image = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))

    text = "Dialtone"
    font_size = 300
    while font_size > 120:
        font = ImageFont.truetype(str(FONT), font_size)
        box = font.getbbox(text, stroke_width=2)
        if box[2] - box[0] <= 850:
            break
        font_size -= 8
    hi_size = SIZE * TEXT_SCALE
    hi_font = ImageFont.truetype(str(FONT), font_size * TEXT_SCALE)
    hi_box = hi_font.getbbox(text, stroke_width=3 * TEXT_SCALE)
    text_width, text_height = hi_box[2] - hi_box[0], hi_box[3] - hi_box[1]
    x = (hi_size - text_width) // 2 - hi_box[0]
    y = SIZE // 2 * TEXT_SCALE - text_height // 2 - hi_box[1]

    text_mask_hi = Image.new("L", (hi_size, hi_size), 0)
    ImageDraw.Draw(text_mask_hi).text(
        (x, y), text, font=hi_font, fill=255, stroke_width=3 * TEXT_SCALE
    )
    text_mask = text_mask_hi.resize((SIZE, SIZE), Image.Resampling.LANCZOS)

    # A pink keyline keeps the script legible without a background.
    outline_mask = text_mask.filter(ImageFilter.MaxFilter(7))
    outline = Image.new("RGBA", (SIZE, SIZE), (255, 66, 166, 0))
    outline.putalpha(outline_mask.point(lambda alpha: min(245, alpha)))
    image = Image.alpha_composite(image, outline)

    text_glow = Image.new("RGBA", (SIZE, SIZE), (255, 121, 186, 0))
    text_glow.putalpha(text_mask.filter(ImageFilter.GaussianBlur(12)).point(lambda alpha: alpha // 7))
    image = Image.alpha_composite(image, text_glow)

    fill = gradient((SIZE, SIZE), (255, 248, 226), (255, 201, 220))
    fill.putalpha(text_mask)
    image = Image.alpha_composite(image, fill)

    return image


if __name__ == "__main__":
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    render().save(OUTPUT)
    print(f"Generated {OUTPUT}")
