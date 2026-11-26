"""Authoring helpers for resources/anim/clips.json.

Poses use mmd_rig.gd's units: arms/thighs (forward swing, twist, outward),
elbows/knees flex on x, ankles lift the toes on x, spine/neck/head/hips are
plain euler (x nods forward, y turns to the character's left, z leans to the
character's right). "bob" raises the whole body by a fraction of its height.
"""
import json, math, os, sys
import numpy as np

PARTS = ["hips", "spine", "spine2", "neck", "head", "arm_L", "arm_R", "elbow_L", "elbow_R",
         "wrist_L", "wrist_R", "thigh_L", "thigh_R", "knee_L", "knee_R", "ankle_L", "ankle_R"]

# One-shot lengths, matching CLIPS in mmd_rig.gd. Animation only: no ability
# waits on a clip, so these set how the move reads, not when it hits. (They
# were ~25% shorter and the swings and flinches read as twitchy.)
ONESHOT_LEN = {"jump": 0.55, "land": 0.40, "attack_melee": 0.65, "attack_ranged": 0.55,
               "attack_heavy": 1.1, "cast": 1.0, "dash": 0.45, "attack_melee_2": 0.65,
               "hurt": 0.42, "death": 1.2, "spawn": 0.8, "taunt": 1.7}
LOOPS = {"idle", "walk", "run", "fall"}


def rest():
    p = {k: [0.0, 0.0, 0.0] for k in PARTS}
    p["elbow_L"] = [0.25, 0, 0]; p["elbow_R"] = [0.25, 0, 0]
    p["bob"] = 0.0
    return p


def pose(base=None, **kw):
    """A full pose: [base] (or rest), with parts in kw replaced."""
    p = {k: (list(v) if isinstance(v, (list, tuple)) else v) for k, v in (base or rest()).items()}
    for k, v in kw.items():
        p[k] = list(v) if isinstance(v, (list, tuple)) else float(v)
    return p


def add(base, **kw):
    """[base] with kw added on top (vectors add component-wise)."""
    p = pose(base)
    for k, v in kw.items():
        if isinstance(v, (list, tuple)):
            o = p.get(k, [0, 0, 0])
            p[k] = [o[0] + v[0], o[1] + v[1], o[2] + v[2]]
        else:
            p[k] = p.get(k, 0.0) + v
    return p


def mirror(p):
    """Swap left and right (twists and side-leans flip sign)."""
    out = {}
    for k, v in p.items():
        if k.endswith("_L"): k2 = k[:-2] + "_R"
        elif k.endswith("_R"): k2 = k[:-2] + "_L"
        else: k2 = k
        if isinstance(v, list) and not (k.endswith("_L") or k.endswith("_R")):
            v = [v[0], -v[1], -v[2]]
        out[k2] = list(v) if isinstance(v, list) else v
    return out


def combine(a, b):
    """a + b for every part."""
    out = pose(a)
    for k, v in b.items():
        if isinstance(v, list):
            o = out.get(k, [0, 0, 0]); out[k] = [o[0] + v[0], o[1] + v[1], o[2] + v[2]]
        else:
            out[k] = out.get(k, 0.0) + v
    return out


def blend(a, b, f):
    out = {}
    for k in set(a) | set(b):
        va = a.get(k, b.get(k)); vb = b.get(k, va)
        if isinstance(va, list):
            out[k] = [va[i] + (vb[i] - va[i]) * f for i in range(3)]
        else:
            out[k] = va + (vb - va) * f
    return out


class Clip:
    def __init__(self, length, loop, keys, interp="cubic"):
        """keys: [(fraction 0..1, pose)]"""
        self.length = float(length); self.loop = loop; self.interp = interp
        ks = sorted(keys, key=lambda k: k[0])
        if loop and ks[-1][0] < 1.0:
            ks.append((1.0, ks[0][1]))
        self.keys = [{"t": round(f * self.length, 4), "pose": p} for f, p in ks]

    def to_json(self):
        keys = []
        for k in self.keys:
            pz = {}
            for part, v in k["pose"].items():
                pz[part] = [round(x, 4) for x in v] if isinstance(v, list) else round(v, 4)
            keys.append({"t": k["t"], "pose": pz})
        return {"length": round(self.length, 4), "loop": self.loop, "interp": self.interp, "keys": keys}

    def sample(self, time):
        return sample(self.to_json(), time)


# ---------------------------------------------------------------- AnimStore.sample port

def _slope(other, part, c, other_t, p0, ta, p1, tb, at_start):
    if other is None or part not in other:
        return 0.0
    ov = other[part]
    if c >= 0:
        if not isinstance(ov, list): return 0.0
        o = ov[c]
    else:
        if isinstance(ov, list): return 0.0
        o = ov
    h_mid = tb - ta
    d_mid = (p1 - p0) / h_mid
    h_out = (ta - other_t) if at_start else (other_t - tb)
    if h_out <= 0: return 0.0
    d_out = (p0 - o) / h_out if at_start else (o - p1) / h_out
    if d_out * d_mid <= 0: return 0.0
    h0, h1 = (h_out, h_mid) if at_start else (h_mid, h_out)
    d0, d1 = (d_out, d_mid) if at_start else (d_mid, d_out)
    return 3 * (h0 + h1) / ((2 * h1 + h0) / d0 + (h1 + 2 * h0) / d1)


def sample(clip, time):
    keys = clip["keys"]; n = len(keys)
    if n == 1 or time <= keys[0]["t"]: return keys[0]["pose"]
    if time >= keys[-1]["t"]: return keys[-1]["pose"]
    i = 0
    while i < n - 2 and time > keys[i + 1]["t"]: i += 1
    ta, tb = keys[i]["t"], keys[i + 1]["t"]; span = tb - ta
    f = 0.0 if span <= 0 else min(max((time - ta) / span, 0), 1)
    a, b = keys[i]["pose"], keys[i + 1]["pose"]
    if clip.get("interp") != "cubic" or span <= 0:
        f = f * f * (3 - 2 * f)
        return {k: ([a[k][j] + (b.get(k, a[k])[j] - a[k][j]) * f for j in range(3)] if isinstance(a[k], list)
                    else a[k] + (b.get(k, a[k]) - a[k]) * f) for k in a}
    loop = clip["loop"]; L = clip["length"]
    prev = None; prev_t = 0
    if i > 0: prev, prev_t = keys[i - 1]["pose"], keys[i - 1]["t"]
    elif loop and n > 2: prev, prev_t = keys[n - 2]["pose"], keys[n - 2]["t"] - L
    nxt = None; next_t = 0
    if i + 2 < n: nxt, next_t = keys[i + 2]["pose"], keys[i + 2]["t"]
    elif loop and n > 2: nxt, next_t = keys[1]["pose"], keys[1]["t"] + L
    f2 = f * f; f3 = f2 * f
    h00 = 2 * f3 - 3 * f2 + 1; h10 = f3 - 2 * f2 + f; h01 = -2 * f3 + 3 * f2; h11 = f3 - f2
    out = {}
    for k, va in a.items():
        vb = b.get(k, va)
        if isinstance(va, list):
            r = []
            for c in range(3):
                m0 = _slope(prev, k, c, prev_t, va[c], ta, vb[c], tb, True)
                m1 = _slope(nxt, k, c, next_t, va[c], ta, vb[c], tb, False)
                r.append(h00 * va[c] + h10 * span * m0 + h01 * vb[c] + h11 * span * m1)
            out[k] = r
        else:
            m0 = _slope(prev, k, -1, prev_t, va, ta, vb, tb, True)
            m1 = _slope(nxt, k, -1, next_t, va, ta, vb, tb, False)
            out[k] = h00 * va + h10 * span * m0 + h01 * vb + h11 * span * m1
    return out


# ---------------------------------------------------------------- gait builder

WALK_LEGS = [  # (frac, thigh_front, knee_front, ankle_front, thigh_back, knee_back, ankle_back, bob)
    (0.000, 1.00, 0.06, 0.25, -0.85, 0.30, -0.30, 0.0),   # contact
    (0.125, 0.70, 0.38, 0.00, -0.45, 0.75, -0.15, -1.0),  # down: weight absorbs
    (0.250, 0.10, 0.12, 0.00, 0.35, 1.15, 0.10, 0.2),     # passing: swing leg lifted
    (0.375, -0.55, 0.05, -0.30, 0.90, 0.50, 0.15, 1.0),   # up: push off the toe
]
RUN_LEGS = [
    (0.000, 0.65, 0.35, 0.15, -0.70, 0.65, -0.25, 0.0),   # contact
    (0.125, 0.30, 0.75, 0.05, -0.15, 1.70, 0.10, -1.0),   # down: tuck the trailing heel
    (0.250, -0.45, 0.25, -0.45, 0.75, 1.55, 0.25, 0.4),   # push-off
    (0.375, -0.80, 0.60, -0.20, 1.05, 0.75, 0.20, 1.0),   # flight
]


def gait(length, legs, stride=0.55, bob=(0.012, 0.012), lean=0.06, arm=0.45, arm_out=0.06,
         elbow=0.3, elbow_swing=0.4, hip_twist=0.12, spine_twist=0.14, hip_roll=0.03,
         head_bob=0.03, arm_lag=0.04, base=None, post=None, knee_gain=1.0):
    """A walk / run loop. [legs] is WALK_LEGS / RUN_LEGS (left leg in front for
    the first half; the second half is the mirror). [post](pose, frac) can lock
    a weapon arm or add a persona after mirroring."""
    keys = []
    half = []
    zero = {k: [0.0, 0.0, 0.0] for k in PARTS}; zero["bob"] = 0.0
    for (f, tf, kf, af, tb, kb, ab, b) in legs:
        p = pose(zero)
        p = add(p, thigh_L=[tf * stride, 0, 0], knee_L=[kf * knee_gain, 0, 0], ankle_L=[af, 0, 0],
                thigh_R=[tb * stride, 0, 0], knee_R=[kb * knee_gain, 0, 0], ankle_R=[ab, 0, 0])
        p["bob"] = p.get("bob", 0.0) + (b * bob[1] if b > 0 else b * bob[0])
        # Left leg forward: left hip forward (turn right), shoulders counter.
        k = math.cos(2 * math.pi * f)
        p = add(p, hips=[0, -hip_twist * k, hip_roll * math.sin(2 * math.pi * f * 2) * 0],
                spine=[lean, spine_twist * k, 0], spine2=[lean * 0.4, spine_twist * 0.5 * k, 0],
                head=[-lean * 0.8 - head_bob * (b), -(spine_twist * 1.2) * k * 0.6, 0])
        half.append((f, p))
    for f, p in half:
        keys.append((f, p))
        keys.append((f + 0.5, mirror(p)))
    keys.sort(key=lambda k: k[0])
    out = []
    for f, p in keys:
        # The stance goes on after mirroring, so an asymmetric one stays put.
        p = combine(base or rest(), p)
        # Arms swing against the legs, a beat behind them.
        c = math.cos(2 * math.pi * (f - arm_lag))
        p = add(p, arm_L=[-arm * c, 0, arm_out], arm_R=[arm * c, 0, arm_out],
                elbow_L=[elbow + elbow_swing * max(0.0, -c) - 0.25, 0, 0],
                elbow_R=[elbow + elbow_swing * max(0.0, c) - 0.25, 0, 0])
        if post:
            p = post(p, f)
        out.append((f, p))
    return Clip(length, True, out)
