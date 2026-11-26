import os, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from multiprocessing import Pool
import numpy as np
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
ROWS = [("Frisk", [("idle",0.3),("run",0.28),("attack_melee",0.21),("taunt",0.6)]),
        ("Chara", [("idle",0.4),("walk",0.25),("attack_melee",0.2),("taunt",0.62)]),
        ("Papyrus", [("idle",0.6),("walk",0.2),("attack_heavy",0.4),("taunt",0.5)]),
        ("Toriel", [("idle",1.0),("walk",0.3),("attack_heavy",0.6),("taunt",0.45)]),
        ("Undyne", [("idle",0.3),("run",0.15),("attack_ranged",0.12),("taunt",0.6)]),
        ("UndyneUndying", [("idle",0.5),("walk",0.3),("cast",0.4),("taunt",0.6)]),
        ("Asgore", [("idle",1.0),("walk",0.3),("attack_heavy",0.52),("taunt",0.9)]),
        ("GodAsriel", [("idle",1.0),("run",0.2),("attack_heavy",0.4),("taunt",0.4)]),
        ("MettatonEX", [("idle",0.5),("walk",0.2),("attack_melee",0.25),("taunt",0.5)]),
        ("MettatonNEO", [("idle",0.5),("walk",0.3),("attack_heavy",0.45),("cast",0.4)]),
        ("Flowey", [("idle",0.5),("walk",0.25),("attack_ranged",0.2),("taunt",0.5)]),
        ("OmegaFlowey", [("idle",0.5),("idle",2.2),("attack_ranged",0.25),("taunt",0.5)])]
WEAPON = {"Frisk": 0.12, "Chara": 0.12, "Papyrus": 0.3, "Undyne": 0.55, "UndyneUndying": 0.55, "Asgore": 0.55}
def row(i):
    key, shots = ROWS[i]
    from char_cast import build
    from sheet import draw, UPPER_ONLY, LOWER, OUT
    from animlib import sample
    js = {k: v.to_json() for k, v in build(key).items()}
    fig, axes = plt.subplots(1, 4, figsize=(8, 2.6))
    for ax, (clip, t) in zip(axes, shots):
        p = dict(sample(js[clip], t))
        if clip in UPPER_ONLY:
            ip = sample(js["idle"], t)
            for k in LOWER: p[k] = ip[k]
        draw(ax, key, p, "tq", WEAPON.get(key, 0)); ax.set_title(f"{key} · {clip}", fontsize=7)
    lo = min(a.get_ylim()[0] for a in axes); hi = max(a.get_ylim()[1] for a in axes)
    for a in axes:
        cx = sum(a.get_xlim()) / 2; h = (hi - lo) * 0.5
        a.set_xlim(cx - h, cx + h); a.set_ylim(lo, hi)
    os.makedirs(OUT, exist_ok=True)
    plt.tight_layout(pad=0.2); out = os.path.join(OUT, f"_row{i:02d}.png"); plt.savefig(out, dpi=80); plt.close(fig)
    return out
if __name__ == "__main__":
    with Pool(2) as p: outs = p.map(row, range(len(ROWS)))
    from PIL import Image
    ims = [Image.open(o).convert("RGB") for o in outs]
    W = max(i.width for i in ims)
    half = (len(ims) + 1) // 2
    cols = [ims[:half], ims[half:]]
    H = max(sum(i.height for i in c) for c in cols)
    sheet = Image.new("RGB", (W * 2, H), "white")
    for ci, c in enumerate(cols):
        y = 0
        for im in c: sheet.paste(im, (ci * W, y)); y += im.height
    sheet.save(os.path.join(OUT, "anim_roster_preview.png"))
    print(sheet.size)
