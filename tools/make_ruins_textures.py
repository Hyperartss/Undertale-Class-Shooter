#!/usr/bin/env python3
"""Generates the small pixel-art textures the Ruins arena uses.

Writes assets/textures/ruins/*.png. Needs Pillow + numpy. Re-run after changing
the palettes below, then run build_arena.py if the material list changed.
"""

import os
import random

import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "textures", "ruins")
SIZE = 128


def hexc(h):
    return np.array([(h >> 16) & 255, (h >> 8) & 255, h & 255], np.float32)


def save(name, arr):
    os.makedirs(OUT, exist_ok=True)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")
    img.save(os.path.join(OUT, name))
    print("wrote", name)


def noise(rng, shape, amount):
    return (rng.random(shape + (1,)) - 0.5) * 2 * amount


def bricks(name, base_colors, mortar, rows=8, cols=4, seed=1):
    """Running-bond brick wall, one tile = rows x cols bricks."""
    rng = np.random.default_rng(seed)
    py = SIZE // rows
    px = SIZE // cols
    img = np.zeros((SIZE, SIZE, 3), np.float32)
    for r in range(rows):
        off = (px // 2) if r % 2 else 0
        for c in range(-1, cols + 1):
            x0 = c * px + off
            color = hexc(random.Random(seed * 1000 + r * 17 + c).choice(base_colors))
            for y in range(r * py, (r + 1) * py):
                for x in range(x0, x0 + px):
                    xx = x % SIZE
                    edge = (y == r * py) or (y == (r + 1) * py - 1) or (x == x0) or (x == x0 + px - 1)
                    img[y, xx] = hexc(mortar) if edge else color
    img += noise(rng, (SIZE, SIZE), 7)
    save(name, img)


def tiles(name, light, dark, grout, seed=2):
    """Square floor tiles with a worn centre and cracked grout."""
    rng = np.random.default_rng(seed)
    n = 2
    cell = SIZE // n
    img = np.zeros((SIZE, SIZE, 3), np.float32)
    for ty in range(n):
        for tx in range(n):
            tone = rng.random()
            base = hexc(light) * (1 - tone * 0.5) + hexc(dark) * (tone * 0.5)
            for y in range(cell):
                for x in range(cell):
                    gx, gy = tx * cell + x, ty * cell + y
                    edge = x < 2 or y < 2
                    img[gy, gx] = hexc(grout) if edge else base
    img += noise(rng, (SIZE, SIZE), 9)
    # A few hairline cracks.
    for _ in range(5):
        x, y = rng.integers(0, SIZE, 2)
        for _ in range(rng.integers(8, 24)):
            img[y % SIZE, x % SIZE] = hexc(grout)
            x += rng.integers(-1, 2)
            y += rng.integers(0, 2)
    save(name, img)


def fluted(name, light, dark, seed=3):
    """Vertical grooves, for the Ruins' columns."""
    rng = np.random.default_rng(seed)
    img = np.zeros((SIZE, SIZE, 3), np.float32)
    for x in range(SIZE):
        t = 0.5 + 0.5 * np.sin(x / SIZE * np.pi * 2 * 8)
        img[:, x] = hexc(dark) * (1 - t) + hexc(light) * t
    img += noise(rng, (SIZE, SIZE), 6)
    save(name, img)


def leaves(name, seed=4):
    """Pile of red leaves: dark red with brighter specks."""
    rng = np.random.default_rng(seed)
    img = np.zeros((SIZE, SIZE, 3), np.float32)
    img[:] = hexc(0x8a1a1e)
    for _ in range(420):
        x, y = rng.integers(0, SIZE, 2)
        w, h = rng.integers(2, 6, 2)
        c = hexc(random.Random(int(x * 31 + y)).choice([0xb02428, 0xc8322e, 0x6e1218, 0xd04a36]))
        for dy in range(h):
            for dx in range(w):
                img[(y + dy) % SIZE, (x + dx) % SIZE] = c
    save(name, img)


if __name__ == "__main__":
    bricks("wall.png", [0x4a2c5c, 0x52316a, 0x432758, 0x5a3a70], 0x261633, seed=11)
    bricks("trim.png", [0x35203f, 0x3b2446, 0x2f1c3a], 0x1c1026, rows=4, cols=2, seed=12)
    tiles("floor.png", 0x7a6490, 0x5b4872, 0x3a2a4a)
    fluted("pillar.png", 0x9a86b0, 0x6f5c86)
    leaves("leaves.png")
