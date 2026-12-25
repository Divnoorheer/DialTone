#!/usr/bin/env python3
"""Generate the Dialtone app icon: a GTA-radio style mark.

Renders one high-resolution master at 4x, then downsamples to the macOS
AppIcon sizes. Design: dark rounded-square plate, warm sunset glow, a radio
tuning dial arc with tick marks along the top, and a bold Pricedown "D".
"""
import math
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter

FONT = "NativeRadio/Resources/pricedown bl.ttf"
OUT = "build/dialtone-icon"
os.makedirs(OUT, exist_ok=True)

S = 1024          # logical icon size
SS = 4            # supersample factor
N = S * SS        # master canvas size


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(len(a)))


def vertical_gradient(size, top, bottom):
    w, h = size
    grad = Image.new("RGB", (1, h))
    for y in range(h):
        grad.putpixel((0, y), lerp(top, bottom, y / max(1, h - 1)))
    return grad.resize((w, h))


def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle([0, 0, size[0] - 1, size[1] - 1], radius=radius, fill=255)
    return m


def make_master():
    img = Image.new("RGBA", (N, N), (0, 0, 0, 0))

    # --- Plate: dark charcoal base, Apple "squircle"-ish rounded corners ---
    radius = int(N * 0.225)
    plate = vertical_gradient((N, N), (28, 26, 36), (12, 11, 17)).convert("RGBA")

    # Warm radio glow rising from the lower third (Vice City sunset).
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    cx, cy = N // 2, int(N * 0.60)
    for i in range(60, 0, -1):
        t = i / 60
        r = int(N * 0.62 * t)
        col = lerp((255, 70, 120), (255, 150, 40), 1 - t)  # pink core -> orange edge
        a = int(90 * (1 - t) ** 1.4)
        gd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(col[0], col[1], col[2], a))
    glow = glow.filter(ImageFilter.GaussianBlur(N * 0.02))
    plate = Image.alpha_composite(plate, glow)

    mask = rounded_mask((N, N), radius)
    img.paste(plate, (0, 0), mask)

    draw = ImageDraw.Draw(img)

    # --- Tuning dial: an arc of tick marks across the upper area ---
    # The dial sits in the TOP third; the D sits below it, so the needle points
    # up to the dial without ever crossing the letter.
    arc_cx, arc_cy = N // 2, int(N * 1.02)
    arc_r = int(N * 0.74)
    start_deg, end_deg = 230, 310          # a tighter sweep across the top
    ticks = 25
    for k in range(ticks):
        t = k / (ticks - 1)
        ang = math.radians(start_deg + (end_deg - start_deg) * t)
        major = (k % 6 == 0)
        inner = arc_r - (int(N * 0.050) if major else int(N * 0.028))
        x1 = arc_cx + math.cos(ang) * arc_r
        y1 = arc_cy + math.sin(ang) * arc_r
        x2 = arc_cx + math.cos(ang) * inner
        y2 = arc_cy + math.sin(ang) * inner
        # Ticks glow warm toward the centre of the dial.
        col = lerp((255, 235, 210), (255, 120, 70), abs(t - 0.5) * 2)
        w = int(N * 0.013) if major else int(N * 0.0065)
        draw.line([x1, y1, x2, y2], fill=col + (255,), width=w)

    # Needle: points up from the dial centre to a station left of top, stopping
    # at the arc so it reads as a tuner, not a line slashing the icon.
    needle_ang = math.radians(270 - 20)
    nx = arc_cx + math.cos(needle_ang) * arc_r
    ny = arc_cy + math.sin(needle_ang) * arc_r
    bx = arc_cx + math.cos(needle_ang) * (arc_r - int(N * 0.14))
    by = arc_cy + math.sin(needle_ang) * (arc_r - int(N * 0.14))
    draw.line([bx, by, nx, ny], fill=(255, 55, 110, 255), width=int(N * 0.016))
    draw.ellipse([nx - int(N*0.014)]*1 + [ny - int(N*0.014), nx + int(N*0.014), ny + int(N*0.014)],
                 fill=(255, 90, 130, 255))

    # --- The "D" in Pricedown, centred, sitting below the dial ---
    font = ImageFont.truetype(FONT, int(N * 0.56))
    letter = "D"
    bbox = draw.textbbox((0, 0), letter, font=font)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    tx = (N - tw) // 2 - bbox[0]
    ty = int(N * 0.56) - th // 2 - bbox[1]

    # Soft drop shadow for depth.
    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.text((tx + int(N * 0.012), ty + int(N * 0.018)), letter, font=font, fill=(0, 0, 0, 190))
    shadow = shadow.filter(ImageFilter.GaussianBlur(N * 0.013))
    img = Image.alpha_composite(img, shadow)
    draw = ImageDraw.Draw(img)

    # Gradient-filled letter: hot GTA sunset, pale-gold top -> hot pink bottom.
    letter_grad = vertical_gradient((N, N), (255, 214, 120), (255, 40, 96)).convert("RGBA")
    lmask = Image.new("L", (N, N), 0)
    ld = ImageDraw.Draw(lmask)
    ld.text((tx, ty), letter, font=font, fill=255)
    img.paste(letter_grad, (0, 0), lmask)
    draw = ImageDraw.Draw(img)

    # Thin bright keyline around the plate edge for a crisp GTA-chrome look.
    edge = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ed = ImageDraw.Draw(edge)
    ed.rounded_rectangle([int(N*0.012)]*2 + [N-1-int(N*0.012)]*2, radius=radius-int(N*0.012),
                         outline=(255, 255, 255, 60), width=int(N * 0.006))
    img = Image.alpha_composite(img, edge)

    # Re-clip to the rounded mask so nothing bleeds past the corners.
    clipped = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    clipped.paste(img, (0, 0), mask)
    return clipped


master = make_master().resize((S, S), Image.LANCZOS)
master.save(os.path.join(OUT, "icon_master_1024.png"))

# macOS AppIcon sizes (points@scale -> pixels)
sizes = {
    "icon_16x16.png": 16, "icon_16x16@2x.png": 32,
    "icon_32x32.png": 32, "icon_32x32@2x.png": 64,
    "icon_128x128.png": 128, "icon_128x128@2x.png": 256,
    "icon_256x256.png": 256, "icon_256x256@2x.png": 512,
    "icon_512x512.png": 512, "icon_512x512@2x.png": 1024,
}
for name, px in sizes.items():
    master.resize((px, px), Image.LANCZOS).save(os.path.join(OUT, name))

print("wrote", len(sizes) + 1, "files to", OUT)
