#!/usr/bin/env python3
"""Render refined Dialtone icon variations using the existing brand mark."""
from pathlib import Path
import math

from PIL import Image, ImageDraw, ImageFilter, ImageFont


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "NativeRadio" / "Design" / "LogoConcepts"
FONT = ROOT / "NativeRadio" / "Resources" / "pricedown bl.ttf"
SIZE = 1024


def lerp(start, end, amount):
    return tuple(round(start[i] + (end[i] - start[i]) * amount) for i in range(3))


def gradient(top, bottom):
    strip = Image.new("RGB", (1, SIZE))
    for y in range(SIZE):
        strip.putpixel((0, y), lerp(top, bottom, y / (SIZE - 1)))
    return strip.resize((SIZE, SIZE)).convert("RGBA")


def rounded_mask():
    mask = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, SIZE - 1, SIZE - 1), radius=220, fill=255)
    return mask


def glow_layer(color, center=(0.5, 0.62)):
    glow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(glow)
    cx, cy = int(SIZE * center[0]), int(SIZE * center[1])
    for step in range(48, 0, -1):
        radius = int(SIZE * 0.58 * step / 48)
        alpha = int(52 * (1 - step / 48) ** 1.4)
        draw.ellipse((cx - radius, cy - radius, cx + radius, cy + radius),
                     fill=(*color, alpha))
    return glow.filter(ImageFilter.GaussianBlur(24))


def arc_points(cx, cy, radius, start, end, count=120):
    return [
        (cx + math.cos(math.radians(start + (end - start) * i / (count - 1))) * radius,
         cy + math.sin(math.radians(start + (end - start) * i / (count - 1))) * radius)
        for i in range(count)
    ]


def add_sunset(draw, palette):
    cx, cy, radius = SIZE // 2, int(SIZE * 0.52), 232
    draw.ellipse((cx - radius, cy - radius, cx + radius, cy + radius), fill=palette["sun"])
    for offset, height in [(42, 12), (76, 17), (117, 13), (151, 22), (190, 16)]:
        y = cy + offset
        half_width = math.sqrt(max(radius * radius - (y - cy) ** 2, 0))
        draw.rectangle((cx - half_width, y, cx + half_width, y + height), fill=palette["sun_cut"])


def add_skyline(draw, palette):
    baseline = 913
    buildings = [
        (0, 98, 188), (83, 86, 260), (152, 74, 145), (810, 70, 180),
        (870, 90, 280), (945, 79, 205),
    ]
    for x, width, height in buildings:
        top = baseline - height
        draw.rectangle((x, top, x + width, baseline), fill=palette["building"])
        draw.rectangle((x + 12, top + 18, x + width - 12, top + 24), fill=palette["building_lit"])
        for row in range(top + 42, baseline - 18, 38):
            for col in range(x + 14, x + width - 12, 24):
                draw.rectangle((col, row, col + 7, row + 12), fill=palette["window"])


def add_palm(draw, palette, crown, base_point, height):
    cx, cy = crown
    bx, by = base_point
    trunk = [(bx, by), (bx + (cx - bx) * 0.42 - 12, by - height * 0.40),
             (cx + 6, cy + height * 0.12), (cx, cy)]
    draw.line(trunk, fill=palette["palm"], width=18, joint="curve")
    for angle in range(198, 343, 24):
        radians = math.radians(angle)
        length = height * (0.36 if angle in (222, 318) else 0.30)
        end = (cx + math.cos(radians) * length, cy + math.sin(radians) * length * 0.78)
        bend = (cx + math.cos(radians) * length * 0.50,
                cy + math.sin(radians) * length * 0.34 + 28)
        draw.line((crown, bend, end), fill=palette["palm"], width=11, joint="curve")
        for fraction in (0.42, 0.58, 0.72, 0.84):
            px = cx + (end[0] - cx) * fraction
            py = cy + (end[1] - cy) * fraction
            spread = height * 0.075 * (1 - fraction * 0.45)
            for side in (-1, 1):
                draw.line((px, py, px + side * spread, py + spread * 0.72),
                          fill=palette["palm"], width=5)


def make_icon(palette):
    image = gradient(palette["top"], palette["bottom"])
    image = Image.alpha_composite(image, glow_layer(palette["glow"]))
    mask = rounded_mask()

    background_art = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    background_draw = ImageDraw.Draw(background_art)
    add_sunset(background_draw, palette)
    add_skyline(background_draw, palette)
    add_palm(background_draw, palette, (112, 475), (36, 920), 400)
    add_palm(background_draw, palette, (915, 466), (1012, 920), 410)
    image = Image.alpha_composite(image, background_art)

    dial = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(dial)
    cx, cy, radius = SIZE // 2, int(SIZE * 1.015), int(SIZE * 0.72)
    draw.line(arc_points(cx, cy, radius, 230, 310), fill=palette["arc"], width=6, joint="curve")
    for index in range(27):
        t = index / 26
        angle = math.radians(230 + 80 * t)
        major = index % 6 == 0
        inner = radius - (50 if major else 26)
        start = (cx + math.cos(angle) * radius, cy + math.sin(angle) * radius)
        end = (cx + math.cos(angle) * inner, cy + math.sin(angle) * inner)
        color = lerp(palette["tick_edge"], palette["tick_center"], abs(t - 0.5) * 2)
        draw.line((start, end), fill=(*color, 255), width=11 if major else 6)

    angle = math.radians(palette["needle_angle"])
    outer = radius - 7
    inner = radius - 138
    start = (cx + math.cos(angle) * inner, cy + math.sin(angle) * inner)
    end = (cx + math.cos(angle) * outer, cy + math.sin(angle) * outer)
    draw.line((start, end), fill=palette["needle"], width=15)
    draw.ellipse((end[0] - 14, end[1] - 14, end[0] + 14, end[1] + 14), fill=palette["needle"])
    image = Image.alpha_composite(image, dial)

    font = ImageFont.truetype(str(FONT), 590)
    letter = "D"
    glyph = Image.new("L", (SIZE, SIZE), 0)
    glyph_draw = ImageDraw.Draw(glyph)
    bbox = glyph_draw.textbbox((0, 0), letter, font=font)
    width, height = bbox[2] - bbox[0], bbox[3] - bbox[1]
    x = (SIZE - width) // 2 - bbox[0]
    y = int(SIZE * 0.57) - height // 2 - bbox[1]
    glyph_draw.text((x, y), letter, font=font, fill=255)

    shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).text((x + 12, y + 22), letter, font=font, fill=(0, 0, 0, 170))
    image = Image.alpha_composite(image, shadow.filter(ImageFilter.GaussianBlur(16)))

    letter_gradient = gradient(palette["letter_top"], palette["letter_bottom"])
    letter_gradient.putalpha(glyph)
    image = Image.alpha_composite(image, letter_gradient)

    border = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ImageDraw.Draw(border).rounded_rectangle(
        (13, 13, SIZE - 14, SIZE - 14), radius=207,
        outline=palette["border"], width=5,
    )
    image = Image.alpha_composite(image, border)
    final = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    final.paste(image, (0, 0), mask)
    return final.resize((512, 512), Image.Resampling.LANCZOS)


PALETTES = [
    ("01-vice-frequency", "VICE FREQUENCY", {
        "top": (28, 26, 36), "bottom": (12, 11, 17), "glow": (255, 75, 92),
        "sun": (255, 134, 105, 235), "sun_cut": (131, 47, 76, 255),
        "building": (14, 17, 29, 245), "building_lit": (255, 112, 114, 200),
        "window": (255, 197, 138, 155), "palm": (13, 19, 30, 245),
        "arc": (255, 183, 142, 90), "tick_edge": (255, 117, 90), "tick_center": (255, 225, 180),
        "needle": (255, 58, 112, 255), "needle_angle": 250,
        "letter_top": (255, 217, 132), "letter_bottom": (255, 48, 103),
        "border": (255, 238, 230, 65),
    }),
    ("02-neon-coast", "NEON COAST", {
        "top": (19, 20, 42), "bottom": (12, 12, 25), "glow": (156, 59, 138),
        "sun": (255, 141, 174, 235), "sun_cut": (64, 42, 101, 255),
        "building": (13, 18, 38, 245), "building_lit": (66, 210, 224, 185),
        "window": (255, 190, 211, 150), "palm": (12, 20, 39, 245),
        "arc": (207, 183, 255, 85), "tick_edge": (255, 157, 181), "tick_center": (231, 220, 255),
        "needle": (255, 97, 147, 255), "needle_angle": 252,
        "letter_top": (255, 226, 179), "letter_bottom": (255, 105, 150),
        "border": (231, 220, 255, 68),
    }),
    ("03-after-dark", "AFTER DARK RADIO", {
        "top": (18, 27, 35), "bottom": (8, 15, 22), "glow": (207, 91, 73),
        "sun": (255, 178, 113, 220), "sun_cut": (38, 55, 62, 255),
        "building": (10, 23, 31, 250), "building_lit": (129, 231, 203, 185),
        "window": (255, 201, 140, 155), "palm": (8, 20, 29, 250),
        "arc": (165, 219, 205, 85), "tick_edge": (255, 164, 120), "tick_center": (215, 241, 220),
        "needle": (255, 185, 112, 255), "needle_angle": 248,
        "letter_top": (255, 223, 157), "letter_bottom": (246, 94, 103),
        "border": (202, 234, 224, 67),
    }),
]


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    icons = []
    for filename, label, palette in PALETTES:
        image = make_icon(palette)
        image.save(OUTPUT / f"{filename}.png")
        icons.append((label, image))

    sheet = Image.new("RGB", (1560, 680), (13, 14, 21))
    draw = ImageDraw.Draw(sheet)
    font = ImageFont.load_default()
    for index, (label, icon) in enumerate(icons):
        x = 70 + index * 510
        sheet.paste(icon.resize((440, 440)), (x, 38), icon.resize((440, 440)))
        draw.text((x, 520), label, font=font, fill=(245, 224, 207))
    sheet.save(OUTPUT / "comparison.png")
    print(f"Generated 3 icon variations in {OUTPUT}")


if __name__ == "__main__":
    main()
