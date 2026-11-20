#!/usr/bin/env python3
"""Draws every level surface texture: one seamless pixel-art tile per material.

    python3 tools/make_map_textures.py            # write assets/textures/<biome>/*.png
    python3 tools/make_map_textures.py --preview  # only write /tmp/ut_tiles.png

Each tile is drawn on a 32x32 logical pixel grid and scaled 4x to 128 with
nearest-neighbour, so it reads as pixel art next to the character sprites and
does not shimmer under the maps' world-triplanar UVs (one tile spans roughly
4 m, see uv1_scale in the map scenes).

Every shape wraps at the tile border (all coordinates go through `% 32`), so
the same tile repeats in both directions without a visible seam. Palettes are
taken from the rip sheets in `replacementassets/sprites/` - the purples of the
Ruins, Snowdin's snow/wood/night forest, Waterfall's navy and cyan, the CORE's
teal steel, New Home's greys and the Judgement Hall's gold - so surfaces match
the sprites and each other inside a biome.

Needs Pillow + numpy. This is the only generator for these files; running it
rewrites the whole set.
"""

import math
import os
import random
import sys

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "textures")
S = 32          # logical pixels per tile
UP = 4          # 32 -> 128
SIZE = S * UP


# ------------------------------------------------------------------ helpers
def rgb(h):
    return np.array([(h >> 16) & 255, (h >> 8) & 255, h & 255], np.uint8)


def shade(c, d):
    return np.clip(c.astype(np.int16) + d, 0, 255).astype(np.uint8)


def blank(c):
    img = np.zeros((S, S, 3), np.uint8)
    img[:] = rgb(c) if isinstance(c, int) else c
    return img


def put(img, x, y, c):
    img[int(y) % S, int(x) % S] = rgb(c) if isinstance(c, int) else c


def box(img, x, y, w, h, c):
    c = rgb(c) if isinstance(c, int) else c
    for yy in range(int(y), int(y) + int(h)):
        row = img[yy % S]
        for xx in range(int(x), int(x) + int(w)):
            row[xx % S] = c


def hline(img, x, y, w, c):
    box(img, x, y, w, 1, c)


def vline(img, x, y, h, c):
    box(img, x, y, 1, h, c)


def col(c):
    return rgb(c) if isinstance(c, int) else c


def disc(img, cx, cy, r, c):
    c = col(c)
    for dy in range(-r, r + 1):
        for dx in range(-r, r + 1):
            if dx * dx + dy * dy <= r * r:
                put(img, cx + dx, cy + dy, c)


def walk(img, rng, x, y, steps, c, spread=1):
    """A short wandering crack, wrapped like everything else."""
    for _ in range(steps):
        put(img, x, y, c)
        x += rng.randint(-spread, spread)
        y += rng.randint(0, spread)


# ---------------------------------------------------------------- patterns
def bricks(tones, mortar, bw=8, bh=4, seed=1, grit=True):
    """Running-bond brick. Rows are offset by half a brick and wrap at 32."""
    rng = random.Random(seed)
    img = blank(mortar)
    for r in range(S // bh):
        off = (bw // 2) if r % 2 else 0
        for c in range(-1, S // bw + 1):
            x0, y0 = c * bw + off, r * bh
            col = rgb(rng.choice(tones))
            box(img, x0 + 1, y0 + 1, bw - 2, bh - 2, col)
            # one-pixel bevel: lit top/left, shaded bottom/right
            hline(img, x0 + 1, y0 + 1, bw - 2, shade(col, 20))
            if bh > 5:
                vline(img, x0 + 1, y0 + 1, bh - 2, shade(col, 14))
            if bh > 3:
                hline(img, x0 + 1, y0 + bh - 2, bw - 2, shade(col, -26))
            if bw > 5:
                vline(img, x0 + bw - 2, y0 + 2, bh - 4, shade(col, -18))
            if grit:
                for _ in range(2):
                    put(img, x0 + 2 + rng.randrange(max(1, bw - 4)),
                        y0 + 2 + rng.randrange(max(1, bh - 3)),
                        shade(col, -34))
    return img


def floor_tiles(tones, grout, cell=8, seed=2, pits=2):
    rng = random.Random(seed)
    img = blank(grout)
    for ty in range(S // cell):
        for tx in range(S // cell):
            x0, y0 = tx * cell, ty * cell
            col = rgb(rng.choice(tones))
            box(img, x0 + 1, y0 + 1, cell - 2, cell - 2, col)
            hline(img, x0 + 1, y0 + 1, cell - 2, shade(col, 16))
            vline(img, x0 + 1, y0 + 1, cell - 2, shade(col, 10))
            hline(img, x0 + 1, y0 + cell - 2, cell - 2, shade(col, -22))
            vline(img, x0 + cell - 2, y0 + 2, cell - 4, shade(col, -14))
            for _ in range(pits):
                put(img, x0 + 2 + rng.randrange(max(1, cell - 4)),
                    y0 + 2 + rng.randrange(max(1, cell - 4)),
                    shade(col, -30))
    return img


def checker(a, b, grout, cell=8, seed=3):
    rng = random.Random(seed)
    img = blank(grout)
    for ty in range(S // cell):
        for tx in range(S // cell):
            x0, y0 = tx * cell, ty * cell
            col = rgb(a if (tx + ty) % 2 == 0 else b)
            box(img, x0 + 1, y0 + 1, cell - 2, cell - 2, col)
            hline(img, x0 + 1, y0 + 1, cell - 2, shade(col, 18))
            vline(img, x0 + 1, y0 + 1, cell - 2, shade(col, 12))
            hline(img, x0 + 1, y0 + cell - 2, cell - 2, shade(col, -26))
            vline(img, x0 + cell - 2, y0 + 2, cell - 4, shade(col, -18))
            put(img, x0 + 3 + rng.randrange(max(1, cell - 6)),
                y0 + 3 + rng.randrange(max(1, cell - 6)), shade(col, -24))
    return img


def planks(tones, seam, bh=8, seed=4, vertical=False):
    """Boards with a dark seam, a lit top edge and short grain streaks."""
    rng = random.Random(seed)
    img = blank(seam)
    for b in range(S // bh):
        col = rgb(rng.choice(tones))
        box(img, 0, b * bh + 1, S, bh - 1, col)
        hline(img, 0, b * bh + 1, S, shade(col, 14))
        hline(img, 0, b * bh + bh - 1, S, shade(col, -24))
        for _ in range(4):
            x, y = rng.randrange(S), b * bh + 2 + rng.randrange(max(1, bh - 3))
            hline(img, x, y, rng.randint(5, 16), shade(col, -22))
        vline(img, rng.randrange(S), b * bh + 1, bh - 1, seam)
    return np.transpose(img, (1, 0, 2)) if vertical else img


def logs(tones, seam, bh=8, seed=5):
    """Stacked logs; each is shaded dark at the top and bottom so it reads round."""
    rng = random.Random(seed)
    bands = [-26, 6, 16, 18, 8, -8, -26]
    img = blank(seam)
    for b in range(S // bh):
        col = rgb(rng.choice(tones))
        for y in range(bh):
            t = bands[min(len(bands) - 1, y * len(bands) // bh)]
            hline(img, 0, b * bh + y, S, shade(col, t))
        # a knot and a couple of long grain lines
        kx, ky = rng.randrange(S), b * bh + bh // 2
        disc(img, kx, ky, 1, shade(col, -30))
        for _ in range(2):
            hline(img, rng.randrange(S), b * bh + 2 + rng.randrange(bh - 4),
                  rng.randint(8, 22), shade(col, -18))
    return img


def shingles(tones, edge, w=8, h=8, seed=6):
    rng = random.Random(seed)
    img = blank(edge)
    for r in range(S // h):
        off = (w // 2) if r % 2 else 0
        for c in range(-1, S // w + 1):
            x0, y0 = c * w + off, r * h
            col = rgb(rng.choice(tones))
            for y in range(h - 1):
                inset = 1 if y >= h - 3 else 0
                box(img, x0 + inset, y0 + y, w - 1 - 2 * inset, 1, col)
            hline(img, x0, y0, w - 1, shade(col, 18))
            hline(img, x0 + 1, y0 + h - 2, w - 3, shade(col, -30))
    return img


def boulders(base, tones, rim, shadow, count=12, rmin=4, rmax=8, seed=7, cracks=None):
    """Overlapping stones on dark rock, each outlined so it reads as one stone."""
    rng = random.Random(seed)
    img = blank(base)
    outline = shade(rgb(base), -18)
    for _ in range(count):
        x, y, r = rng.randrange(S), rng.randrange(S), rng.randint(rmin, rmax)
        col = rgb(rng.choice(tones))
        disc(img, x, y, r + 1, outline)
        disc(img, x, y, r, col)
        for dy in range(-r, r + 1):
            for dx in range(-r, r + 1):
                d = dx * dx + dy * dy
                if (r - 1.2) ** 2 <= d <= r * r:
                    if dx <= 0 and dy <= 0:
                        put(img, x + dx, y + dy, rgb(rim))
                    elif dx >= 0 and dy >= 0:
                        put(img, x + dx, y + dy, shade(col, -34))
        put(img, x - r // 3, y - r // 3, shade(col, 26))
        for _ in range(2):
            put(img, x + rng.randint(0, r // 2), y + rng.randint(0, r // 2), shade(col, -30))
    if cracks:
        for _ in range(3):
            walk(img, rng, rng.randrange(S), rng.randrange(S), rng.randint(6, 12), rgb(cracks))
    return img


def stone_blocks(tones, mortar, lift=30, seed=18, bh=8, glow=None):
    """Cave wall: rows of rough blocks whose widths always add up to 32."""
    rng = random.Random(seed)
    img = blank(mortar)
    for r in range(S // bh):
        y0 = r * bh
        x = rng.randrange(4) * 2          # stagger each course a little
        total = 0
        while total < S:
            w = rng.choice([4, 4, 8, 8, 12])
            if total + w > S:
                w = S - total
            col = rgb(rng.choice(tones))
            box(img, x + 1, y0 + 1, w - 2, bh - 2, col)
            hline(img, x + 1, y0 + 1, w - 2, shade(col, lift))
            vline(img, x + 1, y0 + 1, bh - 2, shade(col, 16))
            hline(img, x + 1, y0 + bh - 2, w - 2, shade(col, -28))
            vline(img, x + w - 2, y0 + 2, bh - 4, shade(col, -20))
            for _ in range(2):
                put(img, x + 2 + rng.randrange(max(1, w - 4)),
                    y0 + 2 + rng.randrange(max(1, bh - 3)), shade(col, -30))
            if glow and rng.random() < 0.18:
                put(img, x + 2 + rng.randrange(max(1, w - 4)), y0 + 2, rgb(glow))
            x += w
            total += w
    return img


def pine(base, dark, mid, light, seed=8):
    """Layered boughs: a dark stem with needles slanting up off it."""
    rng = random.Random(seed)
    img = blank(base)
    for row in range(0, S, 8):
        for x in range(S):
            y = row + 3 + int(2 * math.sin(x / S * 2 * math.pi))
            put(img, x, y, rgb(mid))
            put(img, x, y + 1, rgb(dark))
            if x % 3 == 0:
                for k in range(1, 5):
                    put(img, x - k, y - k, rgb(mid if k < 4 else light))
                    put(img, x + k, y - k, rgb(dark if k > 2 else mid))
    # snow settled on the tops of the boughs
    for row in range(0, S, 8):
        for x in range(0, S, 4):
            if rng.random() < 0.55:
                y = row + 2 + int(2 * math.sin((x + 1) / S * 2 * math.pi))
                hline(img, x, y - 2, rng.randint(1, 3), rgb(0xcfdbff))
    for _ in range(40):
        put(img, rng.randrange(S), rng.randrange(S), rgb(rng.choice([dark, light])))
    return img


def foliage(base, tones, accent, seed=9, clusters=26):
    rng = random.Random(seed)
    img = blank(base)
    outline = shade(rgb(base), -14)
    for _ in range(clusters):
        x, y = rng.randrange(S), rng.randrange(S)
        r = rng.randint(2, 4)
        col = rgb(rng.choice(tones))
        disc(img, x, y, r + 1, outline)
        disc(img, x, y, r, col)
        for dx in range(-r, r + 1):
            put(img, x + dx, y + r, shade(col, -34))
        for dx in range(-r // 2, r // 2 + 1):
            put(img, x + dx, y - r, shade(col, 26))
    for _ in range(10):
        put(img, rng.randrange(S), rng.randrange(S), rgb(accent))
    return img


def blades(base, tones, tips, seed=10, strokes=80):
    """Grass: tall blades in two or three greens with a lit tip."""
    rng = random.Random(seed)
    img = blank(base)
    for _ in range(strokes):
        x, y = rng.randrange(S), rng.randrange(S)
        col = rgb(rng.choice(tones))
        h = rng.randint(5, 11)
        vline(img, x, y, h, col)
        put(img, x, y, rgb(tips))
        if h > 8:
            put(img, x + 1, y + 2, shade(col, -24))
    return img


def ice(base, light, crack, seed=11, cell=16):
    """Frozen blocks: frost on the surface and short bright diagonal shines."""
    rng = random.Random(seed)
    img = blank(crack)
    for ty in range(S // cell):
        for tx in range(S // cell):
            x0, y0 = tx * cell, ty * cell
            tone = shade(rgb(base), rng.randint(-12, 12))
            box(img, x0 + 1, y0 + 1, cell - 2, cell - 2, tone)
            hline(img, x0 + 1, y0 + 1, cell - 2, shade(tone, 26))
            vline(img, x0 + 1, y0 + 1, cell - 2, shade(tone, 16))
            hline(img, x0 + 1, y0 + cell - 2, cell - 2, shade(tone, -26))
            vline(img, x0 + cell - 2, y0 + 1, cell - 2, shade(tone, -20))
            for _ in range(1):
                sx, sy = x0 + 2, y0 + cell - 3
                for i in range(cell - 4):
                    put(img, sx + i, sy - i, rgb(light))
                    if i % 3 == 0:
                        put(img, sx + i, sy - i + 1, shade(rgb(light), -30))
            for _ in range(4):
                put(img, x0 + 2 + rng.randrange(cell - 3), y0 + 2 + rng.randrange(cell - 3),
                    rgb(0xd8f2ff))
            put(img, x0 + 4 + rng.randrange(cell - 8), y0 + 4 + rng.randrange(cell - 8),
                shade(tone, -36))
    return img


def snow(base, drift, shadow, seed=12):
    """Snow banks: big soft drifts with a shaded underside and wind ripples."""
    rng = random.Random(seed)
    img = blank(base)
    for _ in range(6):
        x, y, r = rng.randrange(S), rng.randrange(S), rng.randint(6, 11)
        disc(img, x, y, r, rgb(drift))
        for dy in range(r - 2, r + 1):
            for dx in range(-r, r + 1):
                if dx * dx + dy * dy <= r * r:
                    put(img, x + dx, y + dy, rgb(shadow))
    for _ in range(5):
        x, y = rng.randrange(S), rng.randrange(S)
        hline(img, x, y, rng.randint(5, 12), rgb(0xffffff))
        hline(img, x + 1, y + 1, rng.randint(4, 8), rgb(shadow))
    for _ in range(20):
        put(img, rng.randrange(S), rng.randrange(S), rgb(0xffffff))
    return img


def metal_panels(tones, seam, rivet, cell=16, seed=13):
    rng = random.Random(seed)
    img = blank(seam)
    for ty in range(S // cell):
        for tx in range(S // cell):
            x0, y0 = tx * cell, ty * cell
            col = rgb(rng.choice(tones))
            box(img, x0 + 1, y0 + 1, cell - 2, cell - 2, col)
            hline(img, x0 + 1, y0 + 1, cell - 2, shade(col, 22))
            vline(img, x0 + 1, y0 + 1, cell - 2, shade(col, 16))
            hline(img, x0 + 1, y0 + cell - 2, cell - 2, shade(col, -30))
            vline(img, x0 + cell - 2, y0 + 1, cell - 2, shade(col, -24))
            for cx, cy in ((x0 + 2, y0 + 2), (x0 + cell - 4, y0 + 2),
                           (x0 + 2, y0 + cell - 4), (x0 + cell - 4, y0 + cell - 4)):
                box(img, cx, cy, 2, 2, rgb(rivet))
                put(img, cx, cy, shade(rgb(rivet), 30))
            for _ in range(2):
                hline(img, x0 + 4 + rng.randrange(cell - 8), y0 + 4 + rng.randrange(cell - 8),
                      rng.randint(3, 6), shade(col, -18))
    return img


def grate(hole, bar, seed=14):
    img = blank(hole)
    for y in range(0, S, 8):
        box(img, 0, y, S, 2, rgb(bar))
        hline(img, 0, y, S, shade(rgb(bar), 26))
        hline(img, 0, y + 2, S, shade(rgb(bar), -30))
    for x in range(0, S, 16):
        box(img, x, 0, 2, S, shade(rgb(bar), -12))
        vline(img, x, 0, S, shade(rgb(bar), 10))
    return img


def cylinders(tones, dark, band, seed=15, width=10, pipe_w=6):
    """Vertical pipes: rounded steel shafts with a painted warning band."""
    img = blank(dark)
    for i, tone in enumerate(tones):
        x0 = i * width + 2
        col = rgb(tone)
        box(img, x0, 0, pipe_w, S, col)
        vline(img, x0, 0, S, shade(col, 34))
        vline(img, x0 + 1, 0, S, shade(col, 12))
        vline(img, x0 + pipe_w - 1, 0, S, shade(col, -40))
        for y in (5, 21):
            box(img, x0, y, pipe_w, 2, rgb(band))
            hline(img, x0, y, pipe_w, shade(rgb(band), 40))
    return img


def glow_tiles(tones, grout, glow, cell=8, seed=17):
    """Dark floor tiles with a lit inner edge, for Waterfall's glowing seams."""
    rng = random.Random(seed)
    img = blank(grout)
    for ty in range(S // cell):
        for tx in range(S // cell):
            x0, y0 = tx * cell, ty * cell
            col = rgb(rng.choice(tones))
            box(img, x0 + 1, y0 + 1, cell - 2, cell - 2, col)
            hline(img, x0 + 1, y0 + 1, cell - 2, rgb(glow))
            vline(img, x0 + 1, y0 + 1, cell - 2, shade(rgb(glow), -20))
            hline(img, x0 + 1, y0 + cell - 2, cell - 2, shade(col, -28))
            vline(img, x0 + cell - 2, y0 + 2, cell - 4, shade(col, -20))
            put(img, x0 + 3 + rng.randrange(max(1, cell - 6)),
                y0 + 3 + rng.randrange(max(1, cell - 6)), shade(col, -34))
    return img


def fluted(light, base, dark, seed=16, flutes=8):
    """A column of vertical grooves; width divides 32 so it tiles."""
    rng = random.Random(seed)
    img = blank(base)
    w = S // flutes
    for f in range(flutes):
        x0 = f * w
        vline(img, x0, 0, S, rgb(dark))
        box(img, x0 + 1, 0, w - 2, S, rgb(base))
        vline(img, x0 + w - 2, 0, S, shade(rgb(light), 0))
        vline(img, x0 + 1, 0, S, shade(rgb(light), -18))
        for _ in range(6):
            put(img, x0 + 1 + rng.randrange(max(1, w - 2)), rng.randrange(S),
                shade(rgb(light), -40))
    return img


# ------------------------------------------------------------------ maps
def ruins():
    f = "ruins"
    tex(f, "wall", bricks([0x8a5a9d, 0x815a98, 0x9463a8, 0x7a5290], 0x3a2a44, seed=101))
    tex(f, "floor", bricks([0x6d4880, 0x754e88, 0x644278], 0x2e2038, bw=8, bh=4, seed=102))
    tex(f, "trim", bricks([0xa349a4, 0x9a3f9c, 0xad55ae], 0x4b1f4c, seed=103))
    tex(f, "pillar", fluted(0xd0c2e4, 0xa87cc0, 0x5f3f70, seed=104))
    tex(f, "leaves", foliage(0x1b2320, [0x2b4433, 0x36553b, 0x446a48, 0x2a3b4e],
                             0x6b4a80, seed=105))


def snowdin():
    f = "snowdin"
    tex(f, "snow", snow(0xcfdbff, 0xe8f0ff, 0xaab9d8, seed=201))
    tex(f, "wood", planks([0xa64a00, 0xb55208, 0x944100, 0x9e4703], 0x4a2200, seed=202))
    tex(f, "logs", logs([0x8f3f00, 0xa64a00, 0x7d3600], 0x331700, seed=203))
    tex(f, "roof", shingles([0x1b2a44, 0x162240, 0x223454], 0x0c1424, seed=204))
    tex(f, "brick", bricks([0x8a4030, 0x7d382a, 0x944a36], 0x3a1a12, seed=205))
    tex(f, "ice", ice(0x9fd8ee, 0xdff0ff, 0x63aac8, seed=206))
    tex(f, "pine", pine(0x0d2a1e, 0x143423, 0x1f4a35, 0x3a7a52, seed=207))


def waterfall():
    f = "waterfall"
    tex(f, "rock", stone_blocks([0x1b215a, 0x232b63, 0x171d4c, 0x1f2757], 0x0c1030,
                                lift=34, seed=301, glow=0x2f7f8f))
    tex(f, "cliff", stone_blocks([0x121835, 0x1b1548, 0x151132, 0x191c44], 0x070a1c,
                                 lift=24, seed=302))
    tex(f, "floor", glow_tiles([0x1b215a, 0x232b6b, 0x171d4c], 0x0d1233, 0x1f4f63,
                                cell=16, seed=303))
    tex(f, "wood", planks([0x3a2b4d, 0x43325a, 0x312343], 0x160d29, seed=304))
    tex(f, "grass", blades(0x0f3a45, [0x1e5a6a, 0x2a7a86, 0x17505f], 0x2fa0a8,
                          strokes=55, seed=305))


def hotland():
    f = "hotland"
    tex(f, "rock", boulders(0x2a1410, [0x3c1c14, 0x4a2418, 0x331710], 0x6b3520, 0x180a08,
                            count=13, seed=401, cracks=0xb4442a))
    tex(f, "floor", metal_panels([0x3b4650, 0x333d46, 0x44505a], 0x141a1f, 0x5f707c, seed=402))
    tex(f, "metal", metal_panels([0x63616b, 0x5a5862, 0x6c6a74], 0x2c2a32, 0x8f8d99, seed=403))
    tex(f, "grate", grate(0x0e0b12, 0x5a5764, seed=404))
    tex(f, "pipe", cylinders([0x6c6a74, 0x63616b, 0x75737e], 0x1a1820, 0xc06028, seed=405))


def new_home():
    f = "newhome"
    tex(f, "stone", bricks([0x767676, 0x7f7f7f, 0x6b6b6b, 0x828282], 0x2e2e2e, seed=501))
    tex(f, "floor", bricks([0x9a9a9a, 0xa3a3a3, 0x8f8f8f], 0x4a4a4a, bw=8, bh=4, seed=502))
    tex(f, "street", boulders(0x242424, [0x6a6a6a, 0x757575, 0x5e5e5e, 0x808080],
                              0x6f6f6f, 0x191919, count=16, rmin=3, rmax=6, seed=503))
    tex(f, "roof", shingles([0x434343, 0x3a3a3a, 0x4c4c4c], 0x1f1f1f, seed=504))
    tex(f, "wood", planks([0x6e6e6e, 0x666666, 0x767676], 0x2b2b2b, seed=505))


def judgement():
    f = "judgement"
    tex(f, "tiles", checker(0xe8c766, 0xd2a944, 0x8a6a22, cell=16, seed=601))
    tex(f, "wall", bricks([0xf0dca0, 0xe8d090, 0xf5e4b0, 0xe2c882], 0xa8894a, seed=602))
    tex(f, "pillar", fluted(0xfdf3cc, 0xe8d090, 0xb8955a, seed=603))
    tex(f, "trim", bricks([0xc79a3c, 0xb88c32, 0xd2a648], 0x6e5218, seed=604))


# ------------------------------------------------------------------ output
WRITTEN = []


def tex(biome, slot, img):
    WRITTEN.append(("%s/%s.png" % (biome, slot), img))
    if PREVIEW:
        return
    folder = os.path.join(OUT, biome)
    os.makedirs(folder, exist_ok=True)
    Image.fromarray(img, "RGB").resize((SIZE, SIZE), Image.NEAREST).save(
        os.path.join(folder, slot + ".png"))


def preview():
    """A 2x2 tiling of every tile, so seams and the repeat read at a glance."""
    cell, tile = 128, 64
    cols = 5
    rows = (len(WRITTEN) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (cell + 10), rows * (cell + 24)), (18, 18, 22))
    d = ImageDraw.Draw(sheet)
    for n, (label, img) in enumerate(WRITTEN):
        cx, cy = (n % cols) * (cell + 10), (n // cols) * (cell + 24)
        d.text((cx + 2, cy + 2), label, fill=(255, 240, 120))
        small = Image.fromarray(img, "RGB").resize((tile, tile), Image.NEAREST)
        for ty in range(2):
            for tx in range(2):
                sheet.paste(small, (cx + tx * tile, cy + 16 + ty * tile))
    sheet.save("/tmp/ut_tiles.png")
    print("/tmp/ut_tiles.png", sheet.size, len(WRITTEN), "tiles")


def main():
    for build in (ruins, snowdin, waterfall, hotland, new_home, judgement):
        build()
    if PREVIEW:
        preview()
    else:
        print("wrote %d textures at %dpx" % (len(WRITTEN), SIZE))
    return 0


PREVIEW = "--preview" in sys.argv

if __name__ == "__main__":
    sys.exit(main())
