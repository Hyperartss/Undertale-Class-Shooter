#!/usr/bin/env python3
"""Cuts the sprite sheets in replacementassets/sprites into the pieces the game
uses. Pure Pillow, no numpy.

    python3 tools/cut_sprites.py

Writes:
  assets/ui/souls/*.png        the human SOUL colours (red is the menu cursor)
  assets/ui/game_over.png      the GAME OVER lettering, background cut out

The room rip sheets (ruins/snowdin/waterfall/hotland/core/newhome) are 2D room
paintings, not tile atlases: each tile would have to be picked by hand, so this
tool leaves them alone. The effect sheet is labelled by hand in the original
rip, so its frames are not cut automatically either.

Re-running is safe: files are overwritten, nothing else is touched.
"""

import colorsys
import os
import sys
from collections import deque

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPRITES = os.path.join(ROOT, "replacementassets", "sprites")
OUT = os.path.join(ROOT, "assets", "ui")

# The sheets paint their empty space with this lavender instead of alpha.
TOLERANCE = 26


def background(im: Image.Image) -> tuple:
    """The sheet's empty space: its most common colour."""
    return key_colors(im, 1)[0]


def key_colors(im: Image.Image, count: int) -> list:
    """The sheet's [count] most common colours. Rip sheets often have two
    backdrops (a dark canvas and a lighter panel behind each sprite), and both
    have to go."""
    im = im.convert("RGBA")
    counts = im.getcolors(maxcolors=1 << 24) or []
    if not counts:
        return [im.getpixel((0, 0))[:3]]
    counts.sort(reverse=True)
    return [color[:3] for _c, color in counts[:count]]


def is_ink(pixel, bg) -> bool:
    r, g, b, a = pixel
    if a < 16:
        return False
    return abs(r - bg[0]) + abs(g - bg[1]) + abs(b - bg[2]) > TOLERANCE


def components(im: Image.Image, min_area: int = 30):
    """Connected opaque regions, as (area, (x0, y0, x1, y1), mean rgb)."""
    im = im.convert("RGBA")
    w, h = im.size
    px = im.load()
    bg = background(im)
    seen = bytearray(w * h)
    out = []
    for y0 in range(h):
        for x0 in range(w):
            i = y0 * w + x0
            if seen[i] or not is_ink(px[x0, y0], bg):
                continue
            queue = deque([(x0, y0)])
            seen[i] = 1
            minx = maxx = x0
            miny = maxy = y0
            area = 0
            sr = sg = sb = 0
            while queue:
                x, y = queue.popleft()
                area += 1
                r, g, b, _a = px[x, y]
                sr += r
                sg += g
                sb += b
                minx = min(minx, x)
                maxx = max(maxx, x)
                miny = min(miny, y)
                maxy = max(maxy, y)
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h:
                        j = ny * w + nx
                        if not seen[j] and is_ink(px[nx, ny], bg):
                            seen[j] = 1
                            queue.append((nx, ny))
            if area >= min_area:
                out.append((area, (minx, miny, maxx, maxy), (sr // area, sg // area, sb // area)))
    return out


def crop_with_alpha(im: Image.Image, box, keys=None) -> Image.Image:
    """Crop [box] and key out [keys] (default: the sheet's background).
    Sheets that already carry real alpha are only cropped."""
    im = im.convert("RGBA")
    if keys is None:
        keys = [background(im)]
    out = im.crop((box[0], box[1], box[2] + 1, box[3] + 1))
    px = out.load()
    cleared = 0
    for y in range(out.height):
        for x in range(out.width):
            r, g, b, a = px[x, y]
            if a <= 0:
                continue
            for key in keys:
                if abs(r - key[0]) + abs(g - key[1]) + abs(b - key[2]) <= TOLERANCE:
                    px[x, y] = (r, g, b, 0)
                    cleared += 1
                    break
    # Every pixel keyed out means the crop was all background; that is a bug,
    # not a sprite.
    if cleared == out.width * out.height:
        raise SystemExit("cut_sprites: crop %s is all background" % (box,))
    return out


def hue_name(rgb) -> str:
    r, g, b = [c / 255.0 for c in rgb]
    hue, sat, val = colorsys.rgb_to_hsv(r, g, b)
    deg = hue * 360.0
    if val < 0.25:
        return "dark"
    if sat < 0.35:
        return "white"
    if deg < 18 or deg >= 330:
        return "red"
    if deg < 45:
        return "orange"
    if deg < 70:
        return "yellow"
    if deg < 165:
        return "green"
    if deg < 210:
        return "cyan"
    if deg < 270:
        return "blue"
    return "purple"


def cut_souls() -> None:
    path = os.path.join(SPRITES, "humansouls.png")
    if not os.path.exists(path):
        print("souls: no sheet, skipped")
        return
    im = Image.open(path)
    parts = components(im, min_area=200)
    # The sheet also has labels and container boxes; the souls are the 16x16
    # blobs, and the big menu heart is the 20x16 red one.
    hearts = [p for p in parts if p[1][2] - p[1][0] + 1 == 16 and p[1][3] - p[1][1] + 1 == 16]
    big = sorted((p for p in parts if p[1][2] - p[1][0] + 1 == 20 and p[1][3] - p[1][1] + 1 == 16),
                 key=lambda p: -p[0])
    # The dark canvas and the lighter panel each heart sits on.
    keys = key_colors(im, 2)
    out_dir = os.path.join(OUT, "souls")
    os.makedirs(out_dir, exist_ok=True)
    used = {}
    for area, box, rgb in sorted(hearts, key=lambda p: (p[1][1], p[1][0])):
        name = hue_name(rgb)
        used[name] = used.get(name, 0) + 1
        label = name if used[name] == 1 else "%s_%d" % (name, used[name])
        crop_with_alpha(im, box, keys).save(os.path.join(out_dir, label + ".png"))
    if big:
        crop_with_alpha(im, big[0][1], keys).save(os.path.join(out_dir, "red.png"))
    print("souls: %d hearts, red.png from the menu heart" % len(hearts))


def cut_game_over() -> None:
    path = os.path.join(SPRITES, "gmaeover.png")
    if not os.path.exists(path):
        print("game over: no sheet, skipped")
        return
    im = Image.open(path)
    parts = components(im, min_area=200)
    if not parts:
        print("game over: nothing found")
        return
    x0 = min(p[1][0] for p in parts)
    y0 = min(p[1][1] for p in parts)
    x1 = max(p[1][2] for p in parts)
    y1 = max(p[1][3] for p in parts)
    os.makedirs(OUT, exist_ok=True)
    # This sheet is already transparent behind the lettering: crop, don't key.
    crop_with_alpha(im, (x0, y0, x1, y1), []).save(os.path.join(OUT, "game_over.png"))
    print("game over: assets/ui/game_over.png (%dx%d)" % (x1 - x0 + 1, y1 - y0 + 1))


def main() -> int:
    cut_souls()
    cut_game_over()
    return 0


if __name__ == "__main__":
    sys.exit(main())
