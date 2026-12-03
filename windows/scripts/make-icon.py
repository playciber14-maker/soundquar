#!/usr/bin/env python3
"""Draws the SoundQuar icon (our own: a violet rounded square with a white note, like the one in the
side menu; nothing from SoundCloud). Writes icons/src.png (1024) and icons/tray.png (64, simpler).
Run with a Python that has Pillow:  python3 scripts/make-icon.py"""
import os
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'src-tauri', 'icons')
SS = 4                                   # supersampling for smooth edges


def gradient(size, c1, c2):
    img = Image.new('RGB', (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(c1, c2))
    return img


def note(draw, box, stroke, fill):
    """The note of the app (Lucide-like 24-unit layout): two heads, two stems, a beam."""
    x0, y0, w = box                      # top-left and width of the 24-unit square
    k = w / 24
    P = lambda x, y: (x0 + x * k, y0 + y * k)
    r = 3.2 * k
    for cx, cy in ((6, 18), (16, 16)):
        c = P(cx, cy)
        draw.ellipse((c[0] - r, c[1] - r, c[0] + r, c[1] + r), fill=fill)
    s = stroke * k
    for (ax, ay), (bx, by) in (((9, 18), (9, 6)), ((19, 16), (19, 4))):
        a, b = P(ax, ay), P(bx, by)
        draw.line((a, b), fill=fill, width=round(s))
    beam = [P(9, 6), P(19, 4), P(19, 4 + stroke * 1.6), P(9, 6 + stroke * 1.6)]
    draw.polygon(beam, fill=fill)


def make(size, radius, highlight, note_scale, stroke):
    big = size * SS
    base = gradient(big, (205, 105, 250), (120, 40, 200)).convert('RGBA')
    mask = Image.new('L', (big, big), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, big - 1, big - 1), radius=int(big * radius), fill=255)
    if highlight:
        glow = Image.new('RGBA', (big, big), (0, 0, 0, 0))
        ImageDraw.Draw(glow).ellipse((-big * 0.2, -big * 0.55, big * 1.2, big * 0.45), fill=(255, 255, 255, 46))
        base = Image.alpha_composite(base, glow)
    # soft shadow under the note
    w = big * note_scale
    x0, y0 = (big - w) / 2 - w * 0.5 / 24, (big - w) / 2
    shadow = Image.new('RGBA', (big, big), (0, 0, 0, 0))
    note(ImageDraw.Draw(shadow), (x0, y0 + big * 0.012, w), stroke, (40, 0, 80, 110))
    base = Image.alpha_composite(base, shadow.filter(ImageFilter.GaussianBlur(big * 0.012)))
    top = Image.new('RGBA', (big, big), (0, 0, 0, 0))
    note(ImageDraw.Draw(top), (x0, y0, w), stroke, (255, 255, 255, 255))
    base = Image.alpha_composite(base, top)
    out = Image.new('RGBA', (big, big), (0, 0, 0, 0))
    out.paste(base, (0, 0), mask)
    return out.resize((size, size), Image.LANCZOS)


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    make(1024, 0.225, True, 0.62, 2.1).save(os.path.join(OUT, 'src.png'))
    make(64, 0.2, False, 0.72, 2.8).save(os.path.join(OUT, 'tray.png'))
    print('ok')
