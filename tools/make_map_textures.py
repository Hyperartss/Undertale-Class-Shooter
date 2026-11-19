#!/usr/bin/env python3
"""Generates the pixel-art textures for every map except the Ruins (which has
its own tools/make_ruins_textures.py).

Writes assets/textures/<map>/*.png. Needs Pillow + numpy. Re-run after changing
a palette below, then re-run tools/build_maps.py if a material list changed.
"""

import os
import random

import numpy as np
from PIL import Image

ROOT = os.path.join(os.path.dirname(__file__), "..", "assets", "textures")
SIZE = 128


def hexc(h):
    return np.array([(h >> 16) & 255, (h >> 8) & 255, h & 255], np.float32)


def save(folder, name, arr):
    out = os.path.join(ROOT, folder)
    os.makedirs(out, exist_ok=True)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")
    img.save(os.path.join(out, name))
    print("wrote", folder + "/" + name)


def noise(rng, amount):
    return (rng.random((SIZE, SIZE, 1)) - 0.5) * 2 * amount


def blank(color):
    img = np.zeros((SIZE, SIZE, 3), np.float32)
    img[:] = hexc(color)
    return img


# ------------------------------------------------------------------ patterns

def bricks(base_colors, mortar, rows=8, cols=4, seed=1, grain=7):
    rng = np.random.default_rng(seed)
    py, px = SIZE // rows, SIZE // cols
    img = blank(mortar)
    for r in range(rows):
        off = (px // 2) if r % 2 else 0
        for c in range(-1, cols + 1):
            x0 = c * px + off
            color = hexc(random.Random(seed * 1000 + r * 17 + c).choice(base_colors))
            for y in range(r * py + 1, (r + 1) * py - 1):
                for x in range(x0 + 1, x0 + px - 1):
                    img[y, x % SIZE] = color
    return img + noise(rng, grain)


def tiles(light, dark, grout, n=2, seed=2, grain=9, cracks=5):
    rng = np.random.default_rng(seed)
    cell = SIZE // n
    img = blank(grout)
    for ty in range(n):
        for tx in range(n):
            tone = rng.random()
            base = hexc(light) * (1 - tone * 0.5) + hexc(dark) * (tone * 0.5)
            img[ty * cell + 2:(ty + 1) * cell, tx * cell + 2:(tx + 1) * cell] = base
    img += noise(rng, grain)
    for _ in range(cracks):
        x, y = rng.integers(0, SIZE, 2)
        for _ in range(rng.integers(8, 24)):
            img[y % SIZE, x % SIZE] = hexc(grout)
            x += rng.integers(-1, 2)
            y += rng.integers(0, 2)
    return img


def checker(a, b, grout, n=4, seed=3, grain=5):
    rng = np.random.default_rng(seed)
    cell = SIZE // n
    img = blank(grout)
    for ty in range(n):
        for tx in range(n):
            c = hexc(a if (tx + ty) % 2 == 0 else b)
            img[ty * cell + 1:(ty + 1) * cell, tx * cell + 1:(tx + 1) * cell] = c
    return img + noise(rng, grain)


def planks(colors, gap, boards=6, seed=4, vertical=False):
    rng = np.random.default_rng(seed)
    h = SIZE // boards
    img = blank(gap)
    for b in range(boards):
        c = hexc(random.Random(seed * 77 + b).choice(colors))
        img[b * h + 1:(b + 1) * h, :] = c
        # wood grain streaks
        for _ in range(6):
            y = b * h + 1 + rng.integers(0, h - 1)
            x0 = rng.integers(0, SIZE)
            ln = rng.integers(12, 50)
            for x in range(x0, x0 + ln):
                img[y, x % SIZE] = c * 0.85
        # a board seam
        sx = rng.integers(0, SIZE)
        img[b * h:(b + 1) * h, sx] = hexc(gap)
    img += noise(rng, 6)
    return np.transpose(img, (1, 0, 2)) if vertical else img


def fluted(light, dark, flutes=8, seed=5):
    rng = np.random.default_rng(seed)
    img = np.zeros((SIZE, SIZE, 3), np.float32)
    for x in range(SIZE):
        t = 0.5 + 0.5 * np.sin(x / SIZE * np.pi * 2 * flutes)
        img[:, x] = hexc(dark) * (1 - t) + hexc(light) * t
    return img + noise(rng, 6)


def speckle(base, specks, count=500, seed=6, size=(1, 3), grain=10):
    rng = np.random.default_rng(seed)
    img = blank(base) + noise(rng, grain)
    for _ in range(count):
        x, y = rng.integers(0, SIZE, 2)
        w, h = rng.integers(size[0], size[1] + 1, 2)
        c = hexc(random.Random(int(x * 31 + y * 7 + seed)).choice(specks))
        for dy in range(h):
            for dx in range(w):
                img[(y + dy) % SIZE, (x + dx) % SIZE] = c
    return img


def stripes(colors, seed=7, grain=8):
    """Vertical blade-like streaks (grass, shingles seen edge-on)."""
    rng = np.random.default_rng(seed)
    img = blank(colors[0])
    for x in range(SIZE):
        c = hexc(colors[rng.integers(0, len(colors))])
        top = rng.integers(0, SIZE // 3)
        img[top:, x] = c
    return img + noise(rng, grain)


def shingles(colors, edge, rows=8, seed=8):
    rng = np.random.default_rng(seed)
    h = SIZE // rows
    w = SIZE // 8
    img = blank(edge)
    for r in range(rows):
        off = (w // 2) if r % 2 else 0
        for c in range(-1, 9):
            col = hexc(random.Random(seed + r * 13 + c).choice(colors))
            x0 = c * w + off
            for y in range(r * h, (r + 1) * h - 1):
                # rounded bottom corners
                inset = 1 if y > (r + 1) * h - 3 else 0
                for x in range(x0 + 1 + inset, x0 + w - 1 - inset):
                    img[y, x % SIZE] = col
    return img + noise(rng, 6)


def logs(colors, dark, rows=6, seed=9):
    """Stacked horizontal logs, shaded so each reads as round."""
    rng = np.random.default_rng(seed)
    h = SIZE // rows
    img = np.zeros((SIZE, SIZE, 3), np.float32)
    for r in range(rows):
        c = hexc(random.Random(seed * 5 + r).choice(colors))
        for y in range(h):
            t = abs((y + 0.5) / h - 0.5) * 2  # 0 at the middle, 1 at the edge
            img[r * h + y, :] = c * (1.0 - 0.45 * t * t)
        img[r * h, :] = hexc(dark)
    return img + noise(rng, 7)


def rock(base, light, dark, seed=10):
    """Irregular cave rock: blotches of light/dark over a base tone."""
    rng = np.random.default_rng(seed)
    img = blank(base)
    for _ in range(90):
        x, y = rng.integers(0, SIZE, 2)
        r = rng.integers(3, 12)
        c = hexc(light if rng.random() < 0.5 else dark)
        for dy in range(-r, r + 1):
            for dx in range(-r, r + 1):
                if dx * dx + dy * dy <= r * r:
                    yy, xx = (y + dy) % SIZE, (x + dx) % SIZE
                    img[yy, xx] = img[yy, xx] * 0.6 + c * 0.4
    return img + noise(rng, 8)


# ---------------------------------------------------------------- per map

def snowdin():
    f = "snowdin"
    save(f, "snow.png", speckle(0xdfe8f5, [0xffffff, 0xc9d6ea, 0xeef4ff], count=700, seed=21, grain=6))
    save(f, "wood.png", planks([0x8a5a32, 0x7a4e2a, 0x94653a], 0x3e2614, seed=22))
    save(f, "logs.png", logs([0x7d5130, 0x6f4728, 0x86582f], 0x2e1c0e, seed=23))
    save(f, "roof.png", shingles([0x3a4a6a, 0x34435f, 0x41537a], 0x1c2333, seed=24))
    save(f, "brick.png", bricks([0x7a3a2a, 0x833f2e, 0x6e3224], 0x2a1610, seed=25))
    save(f, "ice.png", speckle(0x9fd8ee, [0xd8f4ff, 0x7cc4e2, 0xbfeaff], count=260, seed=26, size=(1, 6), grain=4))
    save(f, "pine.png", speckle(0x1f4a35, [0x2b5e44, 0x173a29, 0x356e50], count=600, seed=27))


def waterfall():
    f = "waterfall"
    save(f, "rock.png", rock(0x2a2f5a, 0x3b4378, 0x181b3a, seed=31))
    save(f, "floor.png", tiles(0x2b3f6e, 0x1d2c52, 0x111a33, seed=32, cracks=8))
    save(f, "wood.png", planks([0x4a3a52, 0x41334a, 0x52405c], 0x1a1220, seed=33))
    save(f, "grass.png", stripes([0x1e5a6a, 0x237080, 0x174a58, 0x2b8090], seed=34))
    save(f, "cliff.png", rock(0x1f2448, 0x2c3466, 0x10132a, seed=35))


def new_home():
    f = "newhome"
    save(f, "stone.png", bricks([0x8a8a8a, 0x7e7e7e, 0x939393, 0x858585], 0x4a4a4a, seed=41))
    save(f, "floor.png", tiles(0xa9a9a9, 0x8c8c8c, 0x5c5c5c, seed=42))
    save(f, "roof.png", shingles([0x5a5a5a, 0x535353, 0x616161], 0x2e2e2e, seed=43))
    save(f, "wood.png", planks([0x6e6e6e, 0x666666, 0x777777], 0x333333, seed=44))
    save(f, "street.png", bricks([0x6a6a6a, 0x727272, 0x636363], 0x3f3f3f, rows=8, cols=8, seed=45, grain=5))


def judgement():
    f = "judgement"
    save(f, "tiles.png", checker(0xe8c766, 0xd2a944, 0x8a6a22, n=4, seed=51))
    save(f, "wall.png", bricks([0xf0dca0, 0xe8d090, 0xf5e4b0], 0xb89a58, rows=6, cols=3, seed=52, grain=5))
    save(f, "pillar.png", fluted(0xf7e7b4, 0xc9a85a, flutes=6, seed=53))
    save(f, "trim.png", bricks([0xc79a3c, 0xb88c32, 0xd2a648], 0x6e5218, rows=4, cols=2, seed=54))


def hotland():
    f = "hotland"
    save(f, "rock.png", rock(0x8a2e1c, 0xb4442a, 0x4e160c, seed=61))
    save(f, "floor.png", checker(0x5a4a48, 0x4a3c3a, 0x2a1e1c, n=4, seed=62))
    save(f, "metal.png", bricks([0x6c6a74, 0x63616b, 0x75737e], 0x34323a, rows=4, cols=2, seed=63, grain=4))
    save(f, "grate.png", tiles(0x3a3438, 0x2c272a, 0x141012, n=8, seed=64, cracks=0))
    save(f, "pipe.png", stripes([0xd0702a, 0xb85e20, 0xe0843a, 0xa45218], seed=65))


if __name__ == "__main__":
    hotland()
    snowdin()
    waterfall()
    new_home()
    judgement()
