#!/usr/bin/env python3
"""Builds the library desk banner (v5.1) from the full librarian-cat picture.

Usage: python3 -I scripts/make_desk_banner.py <source.jpg> <out-dir>

Writes into <out-dir> (normally AudiobookForge/Resources/Scenes):
  desk_banner.jpg       the banner band (2000 x 640, source rows 360..1000)
  desk_banner_tile.jpg  the bookcase at the left edge, repeated to widen it
  desk_eyes_closed.png  a patch with the cat's eyes closed (blink, sleep);
                        its place is DeskBannerArt.eyes (banner coordinates)
"""
import os
import sys
from PIL import Image, ImageDraw

TOP, HEIGHT = 360, 640
TILE_WIDTH = 307
PATCH = (1100, 488, 1275, 550)          # source coordinates
EYES = [(1110, 498, 1160, 540), (1215, 498, 1263, 540)]
P = 8                                    # pixel-art block size of the picture
FUR_TOP, FUR_BOTTOM = (214, 140, 66), (238, 186, 118)
LID = (74, 40, 22, 255)


def closed_eyes(src):
    patch = src.crop(PATCH).convert('RGBA')
    draw = ImageDraw.Draw(patch)
    ox, oy = PATCH[0], PATCH[1]
    for (x0, y0, x1, y1) in EYES:
        rows = (y1 - y0) // P + 1
        for i in range(rows):
            t = i / max(1, rows - 1)
            colour = tuple(int(FUR_TOP[k] * (1 - t) + FUR_BOTTOM[k] * t) for k in range(3))
            inset = P if i in (0, rows - 1) else 0
            y = y0 + i * P
            draw.rectangle([x0 - ox + inset, y - oy, x1 - ox - inset, y - oy + P - 1], fill=colour + (255,))
        cx, my = (x0 + x1) // 2, (y0 + y1) // 2
        for (bx, by) in [(-3, -1), (-2, 0), (-1, 1), (0, 1), (1, 0), (2, -1)]:
            x = cx + bx * (P - 1) - ox - 3
            y = my + by * (P - 2) - oy - 2
            draw.rectangle([x, y, x + P - 1, y + P - 3], fill=LID)
    return patch


def main():
    src = Image.open(sys.argv[1]).convert('RGB')
    out = sys.argv[2]
    band = src.crop((0, TOP, src.width, TOP + HEIGHT))
    band.save(os.path.join(out, 'desk_banner.jpg'), quality=88, optimize=True)
    band.crop((0, 0, TILE_WIDTH, HEIGHT)).save(os.path.join(out, 'desk_banner_tile.jpg'), quality=88, optimize=True)
    closed_eyes(src).save(os.path.join(out, 'desk_eyes_closed.png'), optimize=True)


if __name__ == '__main__':
    main()
