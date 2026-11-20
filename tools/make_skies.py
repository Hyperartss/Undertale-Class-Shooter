#!/usr/bin/env python3
"""Paints one equirectangular sky per biome into assets/sky/<biome>.png.

The maps are walled courtyards, so what sits above the walls is a backdrop.
Each panorama is 2048x1024 (2:1, so PanoramaSkyMaterial wraps it) and carries
the place on its horizon:

    snowdin     pines, a moon, a distant snowed-in town and its gift tree
    ruins       a purple colonnade in dust
    waterfall   a dark cave roof with glowing crystal clusters
    hotland     red rock, lava glow, MTT Resort and the CORE on the skyline
    new_home    overcast rooftops in grey violet
    judgement   golden hour through the hall's arches

BiomeLook.LOOKS[*].sky.panorama points at these. The sun/moon disc is painted
where the biome's DirectionalLight3D points (sun.rotation), so the light in
the sky and the shadows on the ground agree - keep SUN_ROTATIONS in step with
BiomeLook if you move a sun.

    .venv/bin/python tools/make_skies.py              # all six
    .venv/bin/python tools/make_skies.py snowdin      # just one
    .venv/bin/python tools/make_skies.py --preview    # /tmp/ut_skies.png
"""

import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(__file__), "..")
OUT_DIR = os.path.join(ROOT, "assets", "sky")

W, H = 2048, 1024
HORIZON = 0.5

# Must match scripts/BiomeLook.gd -> LOOKS[biome].sun.rotation (degrees).
SUN_ROTATIONS = {
    "ruins": (-48.0, 38.0),
    "snowdin": (-38.0, -55.0),
    "waterfall": (-62.0, 24.0),
    "hotland": (-44.0, 62.0),
    "new_home": (-30.0, 20.0),
    "judgement": (-18.0, 12.0),
}
BIOMES = list(SUN_ROTATIONS)


# ------------------------------------------------------------------ helpers


def rgb(text):
    text = text.lstrip("#")
    return np.array([int(text[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], np.float32)


def ramp(stops):
    """Vertical gradient: stops = [(v, "#rrggbb"), ...], v from 0 (zenith)."""
    vs = np.linspace(0.0, 1.0, H, dtype=np.float32)
    cols = [rgb(c) for _, c in stops]
    out = np.zeros((H, 3), np.float32)
    for i in range(len(stops) - 1):
        a, b = stops[i][0], stops[i + 1][0]
        t = np.clip((vs - a) / max(b - a, 1e-6), 0.0, 1.0)
        t = t * t * (3.0 - 2.0 * t)
        out += (cols[i] * (1.0 - t)[:, None] + cols[i + 1] * t[:, None]) * (
            ((vs >= a) & (vs <= b + 1e-6)).astype(np.float32)[:, None])
    return np.repeat(out[:, None, :], W, axis=1)


def noise(sigma, seed, y_scale=1.0):
    """Periodic (seamless) fbm-ish field, normalised to mean 0 / std 1."""
    rng = np.random.default_rng(seed)
    src = rng.standard_normal((H, W)).astype(np.float32)
    spec = np.fft.fft2(src)
    fy = np.fft.fftfreq(H).astype(np.float32)[:, None] * y_scale
    fx = np.fft.fftfreq(W).astype(np.float32)[None, :]
    k = np.sqrt(fx * fx + fy * fy)
    spec *= np.exp(-((k / max(sigma, 1e-5)) ** 2))
    field = np.real(np.fft.ifft2(spec)).astype(np.float32)
    field -= field.mean()
    std = float(field.std())
    return field / std if std > 1e-6 else field


def fbm(sigma, seed, octaves=4, y_scale=1.0):
    out = np.zeros((H, W), np.float32)
    amp, total = 1.0, 0.0
    for i in range(octaves):
        out += noise(sigma * (1.6 ** i), seed + i * 17, y_scale) * amp
        total += amp
        amp *= 0.5
    return out / max(total, 1e-6)


def over(dst, color, alpha):
    """Alpha-composite [color] (a flat RGB or a whole image) over [dst]."""
    alpha = np.asarray(alpha, np.float32)
    if alpha.ndim == 1:
        alpha = alpha[:, None]
    a = np.clip(alpha, 0.0, 1.0)[..., None]
    col = np.asarray(color, np.float32)
    if col.ndim == 1:
        col = col[None, None, :]
    return dst * (1.0 - a) + col * a


def ground_alpha(soft=0.035):
    """Coverage below the horizon, softened so there is no hard seam where the
    painted floor starts."""
    vs = np.linspace(0.0, 1.0, H, dtype=np.float32)
    return np.clip((vs - HORIZON) / soft, 0.0, 1.0) ** 1.3


def glow(img, u, v, radius, color, power=2.0):
    """Round glow in panorama space (u covers 360 deg, v covers 180)."""
    x = np.linspace(0.0, 1.0, W, dtype=np.float32)
    du = np.abs(x - u)
    du = np.minimum(du, 1.0 - du) * 2.0
    dv = np.linspace(0.0, 1.0, H, dtype=np.float32)[:, None] - v
    d2 = (du[None, :] ** 2 + dv * dv) / max(radius * radius, 1e-8)
    g = np.exp(-(d2 ** (power * 0.5)))
    return img + np.asarray(color, np.float32)[None, None, :] * g[..., None]


def disc(img, u, v, radius, color, softness=0.35):
    x = np.linspace(0.0, 1.0, W, dtype=np.float32)
    du = np.abs(x - u)
    du = np.minimum(du, 1.0 - du) * 2.0
    dv = np.linspace(0.0, 1.0, H, dtype=np.float32)[:, None] - v
    d = np.sqrt(du[None, :] ** 2 + dv * dv)
    edge = np.clip((radius - d) / max(radius * softness, 1e-5), 0.0, 1.0)
    return img + np.asarray(color, np.float32)[None, None, :] * edge[..., None]


def add_stars(img, count, seed, vmax=HORIZON - 0.02, strength=1.0):
    rng = np.random.default_rng(seed)
    for _ in range(count):
        x = int(rng.random() * (W - 1))
        y = int(rng.random() * vmax * H)
        b = float(rng.random()) ** 2.4 * strength
        tint = np.array([0.82, 0.89, 1.0], np.float32) * b
        img[y, x] += tint
        if b > 0.45:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                yy = min(max(y + dy, 0), H - 1)
                img[yy, (x + dx) % W] += tint * 0.35


def sky_uv(rotation):
    """Where a DirectionalLight3D rotation puts its disc in the panorama."""
    rx, ry = rotation
    return ((ry / 360.0) + 0.5) % 1.0, HORIZON + rx / 180.0


def mask_layer():
    return Image.new("L", (W, H), 0)


def wrapped_poly(draw, pts):
    for off in (0, -W, W):
        draw.polygon([(x + off, y) for x, y in pts], fill=255)


def wrapped_rect(draw, x0, y0, x1, y1):
    for off in (0, -W, W):
        draw.rectangle([x0 + off, y0, x1 + off, y1], fill=255)


def wrapped_ellipse(draw, x0, y0, x1, y1):
    for off in (0, -W, W):
        draw.ellipse([x0 + off, y0, x1 + off, y1], fill=255)


def paint(mask, color, alpha=1.0):
    a = np.asarray(mask, np.float32) / 255.0 * alpha
    return color, a


def with_mask(img, mask, color, alpha=1.0):
    return over(img, color, np.asarray(mask, np.float32) / 255.0 * alpha)


def pine_silhouette(draw, x, base, height, width):
    h, w, top = height, width, base - height
    wrapped_poly(draw, [
        (x, top), (x + w * 0.18, top + h * 0.30), (x + w * 0.07, top + h * 0.30),
        (x + w * 0.31, top + h * 0.62), (x + w * 0.12, top + h * 0.62),
        (x + w * 0.50, base), (x - w * 0.50, base),
        (x - w * 0.12, top + h * 0.62), (x - w * 0.31, top + h * 0.62),
        (x - w * 0.07, top + h * 0.30), (x - w * 0.18, top + h * 0.30),
    ])


def gift_tree_silhouette(draw, x, base, scale):
    wrapped_rect(draw, x - 4 * scale, base - 40 * scale, x + 4 * scale, base)
    for r, y, hgt in ((30, 34, 44), (24, 62, 38), (17, 86, 30), (10, 106, 24)):
        wrapped_poly(draw, [(x, base - (y + hgt) * scale),
                            (x + r * scale, base - y * scale),
                            (x - r * scale, base - y * scale)])
    star = 6 * scale
    wrapped_poly(draw, [(x, base - 138 * scale), (x + star, base - 126 * scale),
                        (x + star * 2.2, base - 126 * scale), (x + star, base - 118 * scale),
                        (x + star * 1.6, base - 106 * scale), (x, base - 114 * scale),
                        (x - star * 1.6, base - 106 * scale), (x - star, base - 118 * scale),
                        (x - star * 2.2, base - 126 * scale), (x - star, base - 126 * scale)])


def window_dots(draw, x0, x1, base, rows, seed, spacing=26, size=5):
    """A scatter of warm little windows on a silhouette."""
    rng = np.random.default_rng(seed)
    for row in rows:
        x = x0
        while x < x1:
            if rng.random() < 0.55:
                wrapped_rect(draw, x, base - row, x + size, base - row + size)
            x += spacing


# ----------------------------------------------------------------- biomes


def sky_snowdin():
    img = ramp([(0.0, "#04091a"), (0.16, "#07142c"), (0.36, "#143050"),
                (0.49, "#2f5570"), (0.5, "#36596f"), (0.58, "#22394b"),
                (0.72, "#132231"), (1.0, "#0a1420")])
    # Thin cloud, lit from the moon side.
    cloud = fbm(0.011, 4, 3, y_scale=1.6)
    band = np.clip(1.0 - np.abs(np.linspace(0.0, 1.0, H, dtype=np.float32) - 0.34) / 0.22, 0.0, 1.0)[:, None]
    img += np.array([0.16, 0.22, 0.32], np.float32)[None, None, :] * np.clip(cloud, 0.0, 2.0)[..., None] * band[..., None] * 0.5
    add_stars(img, 900, 11, strength=0.9)
    sun_u, sun_v = sky_uv(SUN_ROTATIONS["snowdin"])
    img = glow(img, sun_u, sun_v, 0.16, np.array([0.35, 0.45, 0.62], np.float32), power=1.4)
    img = disc(img, sun_u, sun_v, 0.026, np.array([0.92, 0.95, 1.0], np.float32), softness=0.5)
    img = glow(img, sun_u, sun_v, 0.045, np.array([0.5, 0.6, 0.8], np.float32), power=1.6)

    # Snow field under the horizon, then the treeline on it.
    ground = ramp([(0.0, "#000000"), (0.52, "#0c1722"), (0.6, "#13212f"),
                   (0.8, "#0b1520"), (1.0, "#060d15")])
    img = over(img, ground, ground_alpha())
    base = int(HORIZON * H) + 8
    # Snowbanks: a jagged ridge just under the horizon so the field reads as
    # snow and not as a lake.
    bank = mask_layer()
    d = ImageDraw.Draw(bank)
    rng = np.random.default_rng(27)
    pts = []
    for k in range(0, W + 64, 64):
        pts.append((k, base + 10 + math.sin(k * 0.004) * 8 + rng.uniform(-3, 3)))
    wrapped_poly(d, pts + [(W + 64, H), (-64, H)])
    img = with_mask(img, bank, rgb("#1a2c3e"), 0.9)

    far = mask_layer()
    d = ImageDraw.Draw(far)
    rng = np.random.default_rng(21)
    x = -60.0
    while x < W + 60:
        pine_silhouette(d, x, base - 10, rng.uniform(20, 42), rng.uniform(12, 22))
        x += rng.uniform(26, 52)
    img = with_mask(img, far, rgb("#1a2c3f"), 0.92)

    # A snowed-in town on the right: roofs, lit windows, the gift tree.
    town = mask_layer()
    d = ImageDraw.Draw(town)
    tx = W * 0.66
    for i in range(9):
        bw = 34 + (i * 19) % 30
        bh = 20 + (i * 27) % 32
        wrapped_rect(d, tx, base - bh, tx + bw, base)
        wrapped_poly(d, [(tx - 4, base - bh), (tx + bw / 2, base - bh - 16), (tx + bw + 4, base - bh)])
        tx += bw + 8
    gift_tree_silhouette(d, W * 0.90, base, 0.42)
    img = with_mask(img, town, rgb("#101d2c"), 0.96)
    lit = mask_layer()
    window_dots(ImageDraw.Draw(lit), int(W * 0.66), int(W * 0.95), base - 8,
                rows=(9, 17, 25), seed=5, spacing=24, size=4)
    img = with_mask(img, lit, rgb("#ffc46a"), 0.95)
    img = glow(img, 0.90, HORIZON - 0.07, 0.075, np.array([1.0, 0.7, 0.28], np.float32), power=1.5) * 0.8 + img

    foreground = mask_layer()
    d = ImageDraw.Draw(foreground)
    rng = np.random.default_rng(33)
    x = -40.0
    while x < W + 40:
        pine_silhouette(d, x, H + 30, rng.uniform(90, 160), rng.uniform(50, 80))
        x += rng.uniform(120, 230)
    img = with_mask(img, foreground, rgb("#080f18"), 0.95)
    return img


def sky_ruins():
    img = ramp([(0.0, "#0a0412"), (0.2, "#180a28"), (0.40, "#3a1d52"),
                (0.49, "#5a2f73"), (0.5, "#5c3175"), (0.6, "#331b46"),
                (0.78, "#1c0f28"), (1.0, "#0d0614")])
    haze = np.exp(-np.abs(np.linspace(0.0, 1.0, H, dtype=np.float32) - 0.5) / 0.10)[:, None]
    img += np.array([0.28, 0.14, 0.38], np.float32)[None, None, :] * haze[..., None] * 0.55
    dust = fbm(0.02, 8, 3)
    img += np.array([0.06, 0.03, 0.08], np.float32)[None, None, :] * np.clip(dust, 0.0, 2.0)[..., None] * 0.5

    # Ruined colonnade: pillars with broken arch stones between them.
    base = int(HORIZON * H) + 10
    col = mask_layer()
    d = ImageDraw.Draw(col)
    x = 40.0
    rng = np.random.default_rng(41)
    while x < W + 40:
        ph = rng.uniform(54, 110)
        wrapped_rect(d, x, base - ph, x + 24, base)
        wrapped_rect(d, x - 4, base - ph - 8, x + 28, base - ph)
        if rng.random() < 0.7:
            wrapped_rect(d, x + 16, base - ph - 18, x + 66, base - ph - 8)
        x += rng.uniform(90, 150)
    img = with_mask(img, col, rgb("#1a0d26"), 0.9)

    floor = ramp([(0.0, "#000000"), (0.52, "#160b20"), (0.62, "#261535"), (1.0, "#0a040f")])
    img = over(img, floor, ground_alpha())
    for i in range(160):
        y = int(rng.uniform(H * 0.06, H * 0.46))
        xx = int(rng.uniform(0, W))
        img[y, xx] += np.array([0.55, 0.42, 0.75], np.float32) * rng.uniform(0.15, 0.5)
    return img


def sky_waterfall():
    img = ramp([(0.0, "#02090c"), (0.2, "#04141a"), (0.4, "#083035"),
                (0.49, "#0d4a4e"), (0.5, "#0d4a4e"), (0.6, "#062a30"),
                (0.8, "#03161c"), (1.0, "#010b10")])
    rock = fbm(0.006, 15, 4)
    ceiling = np.clip(1.0 - np.linspace(0.0, 1.0, H, dtype=np.float32) / 0.5, 0.0, 1.0)[:, None]
    img -= np.array([0.02, 0.05, 0.06], np.float32)[None, None, :] * np.clip(rock, 0.0, 2.5)[..., None] * ceiling[..., None]
    img += np.array([0.02, 0.10, 0.11], np.float32)[None, None, :] * np.clip(-rock, 0.0, 2.5)[..., None] * ceiling[..., None]

    base = int(HORIZON * H) + 12
    far = mask_layer()
    d = ImageDraw.Draw(far)
    rng = np.random.default_rng(52)
    x = -30.0
    while x < W + 30:
        w = rng.uniform(50, 120)
        h = rng.uniform(40, 100)
        wrapped_poly(d, [(x, base), (x + w * 0.2, base - h * 0.55),
                         (x + w * 0.5, base - h), (x + w * 0.8, base - h * 0.5),
                         (x + w, base)])
        x += w * 0.7
    img = with_mask(img, far, rgb("#03161b"), 0.95)

    # Waterfall ribbons falling out of the rock.
    falls = mask_layer()
    d = ImageDraw.Draw(falls)
    for i in range(9):
        fx = rng.uniform(0, W)
        fw = rng.uniform(4, 11)
        fh = rng.uniform(50, 140)
        wrapped_rect(d, fx, base - fh, fx + fw, base + 20)
    ribbon = np.asarray(falls, np.float32) / 255.0
    streaks = 0.55 + 0.45 * np.clip(fbm(0.06, 61, 2, y_scale=0.15), -1.0, 1.0)
    img += np.array([0.16, 0.42, 0.46], np.float32)[None, None, :] * (ribbon * streaks)[..., None] * 0.9

    # Crystal clusters and their glow along the horizon.
    pts = mask_layer()
    d = ImageDraw.Draw(pts)
    for i in range(26):
        cx = rng.uniform(0, W)
        cy = base - rng.uniform(0, 80)
        s = rng.uniform(5, 13)
        wrapped_poly(d, [(cx, cy - s * 2.2), (cx + s, cy), (cx, cy + s * 0.6), (cx - s, cy)])
    img = with_mask(img, pts, rgb("#7bfbfe"), 0.9)
    for i in range(14):
        gu = (i * 0.0713 + 0.021) % 1.0 + rng.uniform(-0.02, 0.02)
        img = glow(img, gu, HORIZON - rng.uniform(0.01, 0.07), 0.045,
                   np.array([0.12, 0.45, 0.5], np.float32), power=1.4)

    water = ramp([(0.0, "#000000"), (0.52, "#041a20"), (0.58, "#0a3138"), (1.0, "#020d12")])
    img = over(img, water, ground_alpha())
    pool = np.clip(fbm(0.03, 88, 2, y_scale=0.35), -1.0, 1.0) * 0.5 + 0.5
    img += np.array([0.03, 0.09, 0.10], np.float32)[None, None, :] * (ground_alpha()[:, None] * pool)[..., None] * 0.35
    return img


def sky_hotland():
    img = ramp([(0.0, "#0d0302"), (0.18, "#250705"), (0.36, "#571308"),
                (0.46, "#93280c"), (0.5, "#c4450f"), (0.56, "#7d2708"),
                (0.7, "#3a0d04"), (1.0, "#140402")])
    smoke = fbm(0.008, 71, 4)
    img += np.array([0.16, 0.05, 0.02], np.float32)[None, None, :] * np.clip(smoke, 0.0, 2.0)[..., None] * 0.55
    band = np.exp(-np.abs(np.linspace(0.0, 1.0, H, dtype=np.float32) - 0.5) / 0.07)[:, None]
    img += np.array([0.55, 0.16, 0.05], np.float32)[None, None, :] * band[..., None] * 0.85

    base = int(HORIZON * H) + 10
    # MTT Resort (left) and the CORE (right) on the horizon.
    resort = mask_layer()
    d = ImageDraw.Draw(resort)
    rx = W * 0.16
    wrapped_rect(d, rx, base - 92, rx + 38, base)
    wrapped_rect(d, rx + 9, base - 124, rx + 29, base - 92)
    wrapped_poly(d, [(rx + 19, base - 150), (rx + 27, base - 124), (rx + 11, base - 124)])
    wrapped_rect(d, rx + 48, base - 62, rx + 78, base)
    wrapped_poly(d, [(rx + 63, base - 96), (rx + 78, base - 62), (rx + 48, base - 62)])
    img = with_mask(img, resort, rgb("#170503"), 0.96)
    neon = mask_layer()
    d = ImageDraw.Draw(neon)
    wrapped_rect(d, rx + 11, base - 118, rx + 27, base - 113)
    for row in range(4):
        for col in range(2):
            wrapped_rect(d, rx + 6 + col * 9, base - 86 + row * 11, rx + 10 + col * 9, base - 82 + row * 11)
    img = with_mask(img, neon, rgb("#ff5f8a"), 0.85)
    img = glow(img, 0.16, HORIZON - 0.11, 0.11, np.array([0.9, 0.25, 0.35], np.float32), power=1.5)

    core = mask_layer()
    d = ImageDraw.Draw(core)
    cx = W * 0.78
    wrapped_rect(d, cx, base - 80, cx + 48, base)
    wrapped_rect(d, cx + 8, base - 108, cx + 40, base - 80)
    wrapped_rect(d, cx + 16, base - 132, cx + 32, base - 108)
    for k in range(3):
        wrapped_rect(d, cx - 70 + k * 80, base - 38, cx - 36 + k * 80, base)
    img = with_mask(img, core, rgb("#1b0a06"), 0.96)
    core_light = mask_layer()
    d = ImageDraw.Draw(core_light)
    for k in range(4):
        wrapped_rect(d, cx + 8, base - 104 + k * 19, cx + 40, base - 101 + k * 19)
    wrapped_rect(d, cx + 18, base - 129, cx + 30, base - 126)
    img = with_mask(img, core_light, rgb("#59e6ea"), 0.9)
    img = glow(img, 0.78, HORIZON - 0.12, 0.10, np.array([0.18, 0.55, 0.55], np.float32), power=1.5)

    # Lava lake below the horizon.
    ground = ramp([(0.0, "#000000"), (0.52, "#200804"), (0.62, "#3d0f05"), (1.0, "#120402")])
    img = over(img, ground, ground_alpha())

    # A lava lake: one continuous, slowly waving band of light.
    lava = mask_layer()
    d = ImageDraw.Draw(lava)
    top = []
    for k in range(0, W + 32, 32):
        y = base + 26 + math.sin(k * 0.006) * 10 + math.sin(k * 0.017 + 1.7) * 6
        top.append((k, y))
    wrapped_poly(d, top + [(W + 32, base + 84), (-32, base + 84)])
    img = with_mask(img, lava, rgb("#ff5c12"), 0.9)
    img = glow(img, 0.5, HORIZON + 0.05, 0.2, np.array([0.55, 0.15, 0.03], np.float32), power=1.3)

    rng = np.random.default_rng(77)
    for _ in range(220):
        x = int(rng.random() * W)
        y = int(rng.uniform(H * 0.05, H * 0.62))
        img[y, x] += np.array([1.0, 0.45, 0.15], np.float32) * rng.uniform(0.2, 0.8)
    return img


def sky_new_home():
    img = ramp([(0.0, "#1b1a22"), (0.22, "#2c2a34"), (0.42, "#565062"),
                (0.49, "#7d7683"), (0.5, "#7f7885"), (0.6, "#4b4652"),
                (0.78, "#2c2932"), (1.0, "#16151b")])
    clouds = fbm(0.007, 91, 5, y_scale=1.4)
    img += np.array([0.14, 0.13, 0.16], np.float32)[None, None, :] * np.clip(clouds, 0.0, 2.2)[..., None] * 0.8
    img = glow(img, 0.55, 0.44, 0.2, np.array([0.22, 0.20, 0.24], np.float32), power=1.4)

    base = int(HORIZON * H) + 8
    blocks = mask_layer()
    d = ImageDraw.Draw(blocks)
    rng = np.random.default_rng(97)
    x = -80.0
    while x < W + 80:
        w = rng.uniform(44, 104)
        h = rng.uniform(36, 118)
        wrapped_rect(d, x, base - h, x + w, base)
        if rng.random() < 0.6:
            wrapped_poly(d, [(x - 4, base - h), (x + w / 2, base - h - rng.uniform(14, 34)), (x + w + 4, base - h)])
        if rng.random() < 0.4:
            wrapped_rect(d, x + w * 0.3, base - h - 26, x + w * 0.36, base - h)
        x += w + rng.uniform(8, 30)
    img = with_mask(img, blocks, rgb("#211f27"), 0.92)

    lit = mask_layer()
    window_dots(ImageDraw.Draw(lit), 0, W, base - 16, rows=(14, 30, 50), seed=13, spacing=40, size=4)
    img = with_mask(img, lit, rgb("#c9c2a8"), 0.5)

    street = ramp([(0.0, "#000000"), (0.5, "#211f26"), (0.6, "#3a3740"), (1.0, "#141319")])
    below = np.clip((np.linspace(0.0, 1.0, H, dtype=np.float32) - 0.5) * 40.0, 0.0, 1.0)
    img = over(img, street, ground_alpha())
    return img


def sky_judgement():
    img = ramp([(0.0, "#2a1408"), (0.2, "#5b2a0e"), (0.38, "#a95517"),
                (0.46, "#e08a35"), (0.5, "#ffb457"), (0.56, "#c9762c"),
                (0.72, "#5a2c10"), (1.0, "#1d0d05")])
    clouds = fbm(0.009, 111, 4, y_scale=1.5)
    band = np.exp(-np.abs(np.linspace(0.0, 1.0, H, dtype=np.float32) - 0.4) / 0.18)[:, None]
    img += np.array([0.30, 0.16, 0.05], np.float32)[None, None, :] * np.clip(clouds, 0.0, 2.0)[..., None] * band[..., None] * 0.7
    sun_u, sun_v = sky_uv(SUN_ROTATIONS["judgement"])
    img = glow(img, sun_u, sun_v, 0.26, np.array([0.75, 0.42, 0.12], np.float32), power=1.3)
    img = disc(img, sun_u, sun_v, 0.038, np.array([1.0, 0.93, 0.72], np.float32), softness=0.7)
    img = glow(img, sun_u, sun_v, 0.06, np.array([1.0, 0.75, 0.4], np.float32), power=1.5)

    # The hall's arches, dark against the light, with god-rays between them.
    base = int(HORIZON * H) + 12
    arches = mask_layer()
    d = ImageDraw.Draw(arches)
    x = -60.0
    rng = np.random.default_rng(123)
    while x < W + 60:
        w = rng.uniform(70, 110)
        h = rng.uniform(84, 140)
        spring = base - h * 0.62
        # Two piers, and a pointed arch band between them - an arcade, not a
        # row of triangles.
        wrapped_rect(d, x, spring, x + 15, base)
        wrapped_rect(d, x + w - 15, spring, x + w, base)
        for k in range(25):
            t = k / 24.0
            ax = x + w * t
            ay = spring - math.sin(t * math.pi) * h * 0.34
            wrapped_rect(d, ax - 4, ay - 10, ax + 4, ay)
        x += w + rng.uniform(150, 260)
    img = with_mask(img, arches, rgb("#2a1207"), 0.9)

    rays = mask_layer()
    d = ImageDraw.Draw(rays)
    for k in range(9):
        rx = ((k * 0.113 + 0.05) % 1.0) * W
        wrapped_poly(d, [(rx, base - 330), (rx + 26, base - 330), (rx + 74, base), (rx + 16, base)])
    ray_a = np.asarray(rays, np.float32) / 255.0
    fade = np.clip(1.0 - (np.linspace(0.0, 1.0, H, dtype=np.float32) - 0.2) / 0.45, 0.0, 1.0)[:, None]
    img += np.array([0.20, 0.12, 0.04], np.float32)[None, None, :] * (ray_a * fade)[..., None] * 0.55

    ground = ramp([(0.0, "#000000"), (0.52, "#241005"), (0.62, "#4a2410"), (1.0, "#180a04")])
    img = over(img, ground, ground_alpha())
    return img


BUILDERS = {
    "snowdin": sky_snowdin,
    "ruins": sky_ruins,
    "waterfall": sky_waterfall,
    "hotland": sky_hotland,
    "new_home": sky_new_home,
    "judgement": sky_judgement,
}


def preview(paths):
    thumbs = []
    for name, path in paths:
        with Image.open(path) as im:
            thumbs.append(im.convert("RGB").resize((640, 320), Image.LANCZOS))
    sheet = Image.new("RGB", (640 * 3 + 8, 320 * 2 + 4), (16, 16, 20))
    for i, thumb in enumerate(thumbs):
        sheet.paste(thumb, ((i % 3) * 644 + 2, (i // 3) * 324 + 2))
    sheet.save("/tmp/ut_skies.png")
    print("preview /tmp/ut_skies.png")


def main(argv):
    wanted = [a for a in argv[1:] if not a.startswith("--")] or BIOMES
    os.makedirs(OUT_DIR, exist_ok=True)
    written = []
    for biome in wanted:
        img = BUILDERS[biome]()
        img = np.clip(img, 0.0, 1.0)
        data = (img ** (1.0 / 1.0) * 255.0 + 0.5).astype(np.uint8)
        path = os.path.join(OUT_DIR, "%s.png" % biome)
        Image.fromarray(data, "RGB").save(path, optimize=True)
        written.append((biome, path))
        print("wrote %-34s %dx%d" % (os.path.relpath(path, ROOT), W, H))
    if "--preview" in argv or not written:
        preview([(b, p) for b, p in written] if written else
                [(b, os.path.join(OUT_DIR, "%s.png" % b)) for b in BIOMES])


if __name__ == "__main__":
    main(sys.argv)
