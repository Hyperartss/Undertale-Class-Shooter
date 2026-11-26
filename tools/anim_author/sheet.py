import os, sys, json, math, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from rigview import Model, Rig, render
from animlib import sample

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "3DModels", "Characters") + "/"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "sheets")
MODELS = {
    "Toriel": "Toriel 1.0/Toriel", "Papyrus": "Papyrus/Papyrus", "Undyne": "Undyne/Undyne",
    "UndyneUndying": "Undyne/UndyneUndying", "Asgore": "Asgore 1.0/Asgore",
    "GodAsriel": "God Asriel 1.0/GodAsriel", "Frisk": "Frisk/Frisk", "Chara": "Chara/Chara",
    "Flowey": "Flowey 1.0/Flowey", "OmegaFlowey": "Omega Flowey/OmegaFlowey",
    "MettatonEX": "Mettaton/Mettaton EX/MettatonEX", "MettatonNEO": "Mettaton/Mettaton NEO/MettatonNEO",
    "Armature": "Sans/Armature",
}
UPPER_ONLY = {"attack_melee", "attack_melee_2", "attack_ranged", "attack_heavy", "cast", "hurt"}
LOWER = {"hips", "thigh_L", "thigh_R", "knee_L", "knee_R", "ankle_L", "ankle_R", "bob"}
_cache = {}


def load(key):
    if key not in _cache:
        m = Model(ROOT + MODELS[key] + ".glb")
        _cache[key] = (m, Rig(m, json.load(open(ROOT + MODELS[key] + ".rig.json"))))
    return _cache[key]


def weapon_line(m, rig, length):
    """Where the right-hand item points (character_animator._update_hand_slots)."""
    w = m.last_world
    b = rig.part_bone.get("wrist_R")
    if b is None: return None
    wrist = w[b][:3, 3]
    p = m.parent[b]; fore = np.array([0, -1.0, 0])
    for _ in range(3):
        if p < 0: break
        j = w[p][:3, 3]
        if np.linalg.norm(j - wrist) > 0.02 * rig.body_h / 10:
            fore = (wrist - j) / np.linalg.norm(wrist - j); break
        p = m.parent[p]
    bx = np.array([-1.0, 0, 0])  # character's right in model space (model faces +Z)
    point = np.cross(bx, fore) + np.array([0, 0.3, 0])
    point /= np.linalg.norm(point)
    palm = wrist + fore * 0.05 * rig.body_h / 10
    return palm - point * length * 0.33, palm + point * length * 0.67


def project(v, view):
    if view == "front": return v[0], v[1]
    if view == "side": return v[2], v[1]
    a = math.radians(40)
    return v[0] * math.cos(a) + v[2] * math.sin(a), v[1]


def draw(ax, key, p, view, weapon=0.0):
    m, rig = load(key)
    rot, pos = rig.solve(p)
    v = m.skin(rot, pos)
    render(ax, m, v, view)
    ax.autoscale()
    if weapon:
        seg = weapon_line(m, rig, weapon * rig.body_h)
        if seg is not None:
            a, b = project(seg[0], view), project(seg[1], view)
            ax.plot([a[0], b[0]], [a[1], b[1]], color="#d0a020", lw=3, solid_capstyle="round", zorder=5)
    ax.set_aspect("equal"); ax.axis("off")


def sheet(key, clips, names=None, frames=6, view="tq", out=None, weapon=0.0, idle=None, dpi=72):
    names = names or list(clips)
    fig, axes = plt.subplots(len(names), frames, figsize=(frames * 1.9, len(names) * 2.6))
    axes = np.atleast_2d(axes)
    m, rig = load(key)
    h = rig.body_h
    for r, name in enumerate(names):
        c = clips[name] if isinstance(clips[name], dict) else clips[name].to_json()
        L = c["length"]
        for i in range(frames):
            t = L * i / (frames if c["loop"] else frames - 1)
            p = sample(c, t)
            if name in UPPER_ONLY and idle is not None:
                ip = sample(idle, t % idle["length"])
                p = dict(p); [p.__setitem__(k, ip[k]) for k in LOWER if k in ip]
            ax = axes[r, i]
            draw(ax, key, p, view, weapon)
            ax.set_title(f"{name} {t:.2f}s", fontsize=7)
    # Same scale everywhere so bob / crouches read.
    xs = [a.get_xlim() for a in axes.flat]; ys = [a.get_ylim() for a in axes.flat]
    lo = min(y[0] for y in ys); hi = max(y[1] for y in ys)
    for a in axes.flat:
        cx = sum(a.get_xlim()) / 2; half = (hi - lo) * 0.42
        a.set_xlim(cx - half, cx + half); a.set_ylim(lo, hi)
    plt.tight_layout(pad=0.2)
    os.makedirs(OUT, exist_ok=True)
    plt.savefig(out or os.path.join(OUT, f"{key}.png"), dpi=dpi)
    plt.close(fig)
