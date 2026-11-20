#!/usr/bin/env python3
"""Splits the ripped sheets in replacementassets/sprites into one PNG per sprite
so the game can load them individually. Pure Pillow, no numpy.

    python3 tools/slice_sheets.py                  # every sheet
    python3 tools/slice_sheets.py ruins snowdin    # just these
    python3 tools/slice_sheets.py --min-area 40    # drop small specks
    python3 tools/slice_sheets.py --keep-backdrop  # only clear backdrops at the edges

A rip has no frame table, so the sprites are found by their pixels. The rips pad
their sheets with flat colours: anything purple or pink is empty space, and the
blue/cyan and green canvases the remaining sheets use are empty space too. Those
colours are cleared wherever they sit, even inside a sprite, and black is
cleared only where the sheet border can reach it (on most sheets black is
window and silhouette ink). What is left is split into 8-connected islands, and
each island becomes one sprite, cropped to its own bounds.

Writes:
  assets/sprites/<sheet>/<sheet>_###.png   one sprite each, backdrop transparent
  assets/sprites/manifest.json             sheet, rect and res:// path of each

Islands with too few pixels, hollow leftovers where keying ate a sprite's body
and only its outline grid remains, and the rips' own caption lettering are not
written: the folder only ever holds sprites worth loading. Re-running is safe: a
sheet's previous output is replaced, nothing else is touched. Seamless tiles
that touch each other stay one sprite, because the rip has no gap to split them
on.
"""

import argparse
import colorsys
import json
import os
import sys
from collections import deque

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPRITES = os.path.join(ROOT, "replacementassets", "sprites")
OUT = os.path.join(ROOT, "assets", "sprites")
MANIFEST = "manifest.json"

ALPHA_CUT = 16
MIN_AREA = 16
# Filling below this share of its own bounding box is a leftover outline, not a
# sprite (only applied once the box is big enough to be worth measuring).
MIN_FILL = 0.03
MIN_FILL_BOX = 576
# How far a pixel may stray from a backdrop colour and still be backdrop: the
# rips repeat the same canvas in a few near-identical shades.
KEY_TOLERANCE = 8

# The rips write their section labels straight onto the canvas, so the labels
# come apart into one sprite per letter. A run of small, flat, light, evenly
# spaced pieces on one line is a label, not game art.
GLYPH_MAX = 24
GLYPH_AREA = 320
GLYPH_GAP = 12
GLYPH_RUN = 4
GLYPH_SPAN = 40
# A lone letter is small and light too; nothing that small is a sprite.
GLYPH_SPECK_AREA = 60
GLYPH_SPECK_SIZE = 16

# Purple and pink are empty space everywhere (see is_purple below). These are
# the other backdrops each rip uses: its blue/cyan or green canvas, plus the
# lighter panel shade it laid sprites out on. Black is only listed where it is
# the canvas (waterfall); it is cleared at the sheet edge only, because on the
# other sheets it is sprite ink - windows, masks, silhouettes.
BACKDROPS = {
    "attackeffects": ("#8a5a9d", "#c386ff"),
    "buttons": ("#8a5a9d", "#c386ff"),
    "core": ("#38b3b8", "#79e6ea"),
    "gmaeover": (),
    "hotland": ("#38b3b8", "#79e6ea"),
    "humansouls": ("#8a5a9d", "#c386ff"),
    "miscitems": ("#22b14c",),
    "newhome": ("#37b1b6", "#55b1b6", "#79e6ea"),
    "ruins": ("#8a5a9d", "#c386ff"),
    "snowdin": ("#8a5a9d", "#c386ff"),
    "waterfall": ("#000000", "#8a5a9d", "#c386ff"),
}
EDGE_ONLY = ("#000000",)


def rgb(code):
    code = code.lstrip("#")
    return tuple(int(code[i:i + 2], 16) for i in (0, 2, 4))


def is_purple(p) -> bool:
    """Purple, lilac, violet or pink: the colour most of the rips pad with."""
    h, s, v = colorsys.rgb_to_hsv(p[0] / 255.0, p[1] / 255.0, p[2] / 255.0)
    return 240.0 <= h * 360.0 < 350.0 and s >= 0.15 and v >= 0.15


def near(p, keys) -> bool:
    for k in keys:
        if abs(p[0] - k[0]) + abs(p[1] - k[1]) + abs(p[2] - k[2]) <= KEY_TOLERANCE:
            return True
    return False


def edge_keys(px, w, h):
    """Colours the sheet border is painted with (for sheets with no entry in
    BACKDROPS)."""
    counts = {}
    edge = [(x, 0) for x in range(w)] + [(x, h - 1) for x in range(w)]
    edge += [(0, y) for y in range(h)] + [(w - 1, y) for y in range(h)]
    for x, y in edge:
        p = px[x, y]
        if p[3] >= ALPHA_CUT:
            counts[p[:3]] = counts.get(p[:3], 0) + 1
    least = max(2, len(edge) // 50)
    return tuple(c for c, n in counts.items() if n >= least)


def backdrop_mask(px, w, h, clear_keys, edge_keys_, purple_clear=True):
    """Which pixels are empty space. clear_keys are cleared wherever they are;
    edge_keys_ only where the border can reach them through empty space."""
    purple_cache = {}

    def empty(p) -> bool:
        if p[3] < ALPHA_CUT:
            return True
        got = purple_cache.get(p)
        if got is None:
            got = purple_cache[p] = (purple_clear and is_purple(p)) or near(p, clear_keys)
        return got

    mask = bytearray(w * h)
    stack = deque()

    def seed(x, y):
        i = y * w + x
        if mask[i]:
            return
        p = px[x, y]
        if empty(p) or near(p, edge_keys_):
            mask[i] = 1
            stack.append((x, y))

    for x in range(w):
        seed(x, 0)
        seed(x, h - 1)
    for y in range(h):
        seed(0, y)
        seed(w - 1, y)
    while stack:
        x, y = stack.pop()
        if x > 0:
            seed(x - 1, y)
        if x + 1 < w:
            seed(x + 1, y)
        if y > 0:
            seed(x, y - 1)
        if y + 1 < h:
            seed(x, y + 1)
    # The canvas colours are empty space even where a sprite encloses them, so
    # they do not have to be reachable from the border.
    for y in range(h):
        row = y * w
        for x in range(w):
            i = row + x
            if not mask[i] and empty(px[x, y]):
                mask[i] = 1
    return mask


def useful(area, x0, y0, x1, y1, min_area) -> bool:
    """Whether an island is a sprite worth writing out."""
    if area < min_area or x1 <= x0 or y1 <= y0:
        return False
    box = (x1 - x0 + 1) * (y1 - y0 + 1)
    return box < MIN_FILL_BOX or area / box >= MIN_FILL


def flat_light(c) -> bool:
    """A caption-letter colour: white or a light grey, no shading."""
    return max(c) - min(c) <= 24 and min(c) >= 170


def glyph_like(box) -> bool:
    """Small, flat and light: the shape of one letter of a rip's label."""
    return (box["w"] <= GLYPH_MAX and box["h"] <= GLYPH_MAX
            and box["area"] <= GLYPH_AREA and 1 <= len(box["colors"]) <= 2
            and all(flat_light(c) for c in box["colors"]))


def label_indices(boxes) -> set:
    """Indices of islands that make up the sheets' hand-written captions: runs
    of letter-sized flat-light pieces sitting on one line, and lone letters."""
    drop = {i for i, b in enumerate(boxes)
            if glyph_like(b) and b["area"] <= GLYPH_SPECK_AREA
            and b["w"] <= GLYPH_SPECK_SIZE and b["h"] <= GLYPH_SPECK_SIZE}
    cand = [i for i, b in enumerate(boxes) if glyph_like(b)]
    cand.sort(key=lambda i: ((boxes[i]["y0"] + boxes[i]["y1"]) // 2, boxes[i]["x0"]))
    for a in cand:
        if a in drop:
            continue
        line = (boxes[a]["y0"] + boxes[a]["y1"]) // 2
        run = [a]
        for b in cand:
            if b == a or b in drop:
                continue
            if abs((boxes[b]["y0"] + boxes[b]["y1"]) // 2 - line) > 3:
                continue
            gap = boxes[b]["x0"] - boxes[run[-1]]["x1"] - 1
            if -2 < gap <= GLYPH_GAP:
                run.append(b)
        if len(run) >= GLYPH_RUN and boxes[run[-1]]["x1"] - boxes[run[0]]["x0"] >= GLYPH_SPAN:
            drop.update(run)
    return drop


def islands(px, w, h, bg, min_area):
    """8-connected islands of non-backdrop pixels.
    Returns (boxes, dropped_tiny, dropped_hollow), boxes sorted top-left first
    as dicts of x0/y0/x1/y1/w/h/area/colors."""
    seen = bytearray(w * h)
    kept = []
    tiny = hollow = 0
    for start in range(w * h):
        if seen[start] or bg[start]:
            continue
        stack = [start]
        seen[start] = 1
        area = 0
        x0 = x1 = start % w
        y0 = y1 = start // w
        while stack:
            i = stack.pop()
            area += 1
            x = i % w
            y = i // w
            if x < x0:
                x0 = x
            elif x > x1:
                x1 = x
            if y < y0:
                y0 = y
            elif y > y1:
                y1 = y
            for ny in (y - 1, y, y + 1):
                if not 0 <= ny < h:
                    continue
                for nx in (x - 1, x, x + 1):
                    if not 0 <= nx < w:
                        continue
                    j = ny * w + nx
                    if bg[j] or seen[j]:
                        continue
                    seen[j] = 1
                    stack.append(j)
        if useful(area, x0, y0, x1, y1, min_area):
            colors = set()
            for yy in range(y0, y1 + 1):
                row = yy * w
                for xx in range(x0, x1 + 1):
                    p = px[xx, yy]
                    if not bg[row + xx] and p[3] >= ALPHA_CUT:
                        colors.add(p[:3])
                        if len(colors) > 2:
                            break
                if len(colors) > 2:
                    break
            kept.append({"x0": x0, "y0": y0, "x1": x1, "y1": y1,
                         "w": x1 - x0 + 1, "h": y1 - y0 + 1,
                         "area": area, "colors": colors})
        elif area < min_area:
            tiny += 1
        else:
            hollow += 1
    kept.sort(key=lambda b: (b["y0"], b["x0"]))
    return kept, tiny, hollow


def save_sprite(im, bg, w, box, path) -> bool:
    """Crop [box], key the backdrop out, save. False if nothing was left."""
    x0, y0, x1, y1 = box["x0"], box["y0"], box["x1"], box["y1"]
    crop = im.crop((x0, y0, x1 + 1, y1 + 1))
    px = crop.load()
    left = 0
    for y in range(crop.height):
        row = (y0 + y) * w
        for x in range(crop.width):
            if bg[row + x0 + x]:
                px[x, y] = (0, 0, 0, 0)
            elif px[x, y][3] >= ALPHA_CUT:
                left += 1
    if not left:
        return False
    crop.save(path)
    return True


def slice_sheet(name, min_area, entries, key_backdrop=True, drop_labels=True):
    src = os.path.join(SPRITES, name + ".png")
    im = Image.open(src).convert("RGBA")
    w, h = im.size
    px = im.load()
    if name in BACKDROPS:
        table = [rgb(c) for c in BACKDROPS[name]]
        clear = tuple(c for c in table if rgb_of(c) not in EDGE_ONLY)
        edge = tuple(c for c in table if rgb_of(c) in EDGE_ONLY)
    else:
        clear = ()
        edge = edge_keys(px, w, h)
    # --keep-backdrop: the canvas is only cleared where the border reaches it,
    # which keeps backdrops that are painted into a sprite's own artwork.
    bg = backdrop_mask(px, w, h, clear if key_backdrop else (), edge, key_backdrop)
    boxes, tiny, hollow = islands(px, w, h, bg, min_area)
    labels = label_indices(boxes) if drop_labels else set()
    if labels:
        boxes = [b for i, b in enumerate(boxes) if i not in labels]

    out_dir = os.path.join(OUT, name)
    os.makedirs(out_dir, exist_ok=True)
    for old in os.listdir(out_dir):
        if old.startswith(name + "_") and (old.endswith(".png") or old.endswith(".png.import")):
            os.remove(os.path.join(out_dir, old))

    kept = 0
    for box in boxes:
        sprite = "%s_%03d" % (name, kept + 1)
        path = os.path.join(out_dir, sprite + ".png")
        if not save_sprite(im, bg, w, box, path):
            continue
        kept += 1
        entries.append({
            "name": sprite,
            "file": "%s/%s.png" % (name, sprite),
            "path": "res://assets/sprites/%s/%s.png" % (name, sprite),
            "rect": [box["x0"], box["y0"], box["w"], box["h"]],
        })
    print("%-14s %4dx%-4d %3d sprites  (dropped %d tiny, %d hollow, %d label bits)"
          % (name, w, h, kept, tiny, hollow, len(labels)))
    return kept


def rgb_of(color):
    """Colour -> hex code, so EDGE_ONLY can be compared against BACKDROPS."""
    return "#%02x%02x%02x" % color


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("sheets", nargs="*", help="sheet names, default every PNG in the rip folder")
    ap.add_argument("--min-area", type=int, default=MIN_AREA,
                    help="smallest island to keep, in pixels (default %d)" % MIN_AREA)
    ap.add_argument("--keep-backdrop", action="store_true",
                    help="clear backdrop colours only where the sheet border reaches them")
    ap.add_argument("--keep-labels", action="store_true",
                    help="keep the rips' caption lettering instead of dropping it")
    args = ap.parse_args()

    if not os.path.isdir(SPRITES):
        raise SystemExit("slice_sheets: no %s" % SPRITES)
    names = args.sheets or sorted(f[:-4] for f in os.listdir(SPRITES) if f.endswith(".png"))
    missing = [n for n in names if not os.path.exists(os.path.join(SPRITES, n + ".png"))]
    if missing:
        raise SystemExit("slice_sheets: no such sheet: %s" % ", ".join(missing))

    os.makedirs(OUT, exist_ok=True)
    manifest_path = os.path.join(OUT, MANIFEST)
    manifest = {"generated_by": "tools/slice_sheets.py", "sheets": {}}
    if os.path.exists(manifest_path):
        try:
            with open(manifest_path) as fh:
                manifest = json.load(fh)
        except (OSError, ValueError):
            pass
    manifest.setdefault("sheets", {})

    total = 0
    for name in names:
        entries = []
        kept = slice_sheet(name, args.min_area, entries, not args.keep_backdrop,
                           not args.keep_labels)
        total += kept
        manifest["sheets"][name] = {
            "source": "replacementassets/sprites/%s.png" % name,
            "sprites": entries,
        }

    with open(manifest_path, "w") as fh:
        json.dump(manifest, fh, indent=1)
    print("%d sprites in assets/sprites, %s" % (total, MANIFEST))
    return 0


if __name__ == "__main__":
    sys.exit(main())
