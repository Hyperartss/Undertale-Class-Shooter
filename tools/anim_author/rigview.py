"""Offline preview of the game's MMD-rig clips.

A Python port of scripts/anim/mmd_rig.gd's pose -> bone solve, plus glTF
linear-blend skinning and a tiny painter's-algorithm renderer, so clips can be
checked as contact sheets without running Godot.
"""
import json, io, math, os, sys
import numpy as np
from pygltflib import GLTF2
from PIL import Image

# ------------------------------------------------------------ quaternions (x,y,z,w)

def qmul(a, b):
    ax, ay, az, aw = a; bx, by, bz, bw = b
    return np.array([aw*bx + ax*bw + ay*bz - az*by,
                     aw*by - ax*bz + ay*bw + az*bx,
                     aw*bz + ax*by - ay*bx + az*bw,
                     aw*bw - ax*bx - ay*by - az*bz])

def qinv(q):
    return np.array([-q[0], -q[1], -q[2], q[3]])

def qnorm(q):
    return q / np.linalg.norm(q)

def qaxis(axis, ang):
    s = math.sin(ang / 2)
    return np.array([axis[0]*s, axis[1]*s, axis[2]*s, math.cos(ang / 2)])

def qeuler(v):  # Godot Quaternion.from_euler: Y * X * Z
    return qmul(qmul(qaxis((0, 1, 0), v[1]), qaxis((1, 0, 0), v[0])), qaxis((0, 0, 1), v[2]))

def qarc(a, b):  # Godot Quaternion(arc_from, arc_to)
    a = a / np.linalg.norm(a); b = b / np.linalg.norm(b)
    d = float(np.dot(a, b))
    if d < -0.999999:
        ax = np.cross([1, 0, 0], a)
        if np.linalg.norm(ax) < 1e-6:
            ax = np.cross([0, 1, 0], a)
        return qaxis(ax / np.linalg.norm(ax), math.pi)
    c = np.cross(a, b)
    s = math.sqrt((1 + d) * 2)
    return np.array([c[0] / s, c[1] / s, c[2] / s, s / 2])

def qslerp(a, b, t):
    d = float(np.dot(a, b))
    if d < 0: b = -b; d = -d
    if d > 0.9995:
        return qnorm(a + (b - a) * t)
    th = math.acos(d)
    return (a * math.sin((1 - t) * th) + b * math.sin(t * th)) / math.sin(th)

def qmat(q):
    x, y, z, w = q
    return np.array([[1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
                     [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
                     [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]])

def qrot(q, v):
    return qmat(q) @ np.asarray(v)

def mat_to_q(m):
    m = m.copy()
    for i in range(3):
        n = np.linalg.norm(m[:, i])
        if n > 0: m[:, i] /= n
    t = np.trace(m)
    if t > 0:
        s = math.sqrt(t + 1) * 2
        return np.array([(m[2,1]-m[1,2])/s, (m[0,2]-m[2,0])/s, (m[1,0]-m[0,1])/s, s/4])
    i = int(np.argmax([m[0,0], m[1,1], m[2,2]]))
    if i == 0:
        s = math.sqrt(1 + m[0,0] - m[1,1] - m[2,2]) * 2
        return np.array([s/4, (m[0,1]+m[1,0])/s, (m[0,2]+m[2,0])/s, (m[2,1]-m[1,2])/s])
    if i == 1:
        s = math.sqrt(1 + m[1,1] - m[0,0] - m[2,2]) * 2
        return np.array([(m[0,1]+m[1,0])/s, s/4, (m[1,2]+m[2,1])/s, (m[0,2]-m[2,0])/s])
    s = math.sqrt(1 + m[2,2] - m[0,0] - m[1,1]) * 2
    return np.array([(m[0,2]+m[2,0])/s, (m[1,2]+m[2,1])/s, s/4, (m[1,0]-m[0,1])/s])

def trs(t, q, s):
    m = np.eye(4)
    m[:3, :3] = qmat(q) * np.asarray(s)[None, :]
    m[:3, 3] = t
    return m

# ------------------------------------------------------------ glTF loading

class Model:
    def __init__(self, glb_path):
        self.path = glb_path
        g = GLTF2().load(glb_path)
        self.g = g
        blob = g.binary_blob()
        self.blob = blob
        n = len(g.nodes)
        self.parent = [-1] * n
        for i, nd in enumerate(g.nodes):
            for c in nd.children or []:
                self.parent[c] = i
        self.local_t, self.local_q, self.local_s = [], [], []
        for nd in g.nodes:
            if nd.matrix:
                m = np.array(nd.matrix).reshape(4, 4).T
                t = m[:3, 3]; s = np.linalg.norm(m[:3, :3], axis=0)
                q = mat_to_q(m[:3, :3])
            else:
                t = np.array(nd.translation or [0, 0, 0], float)
                q = np.array(nd.rotation or [0, 0, 0, 1], float)
                s = np.array(nd.scale or [1, 1, 1], float)
            self.local_t.append(t); self.local_q.append(q); self.local_s.append(s)
        skin = g.skins[0]
        self.joints = list(skin.joints)
        self.joint_set = set(self.joints)
        self.ibm = self._acc(skin.inverseBindMatrices).reshape(-1, 4, 4).transpose(0, 2, 1)
        self.name_to_node = {}
        for i in self.joints:
            self.name_to_node.setdefault(g.nodes[i].name, i)
        # "Skeleton" bones: joints plus nodes between joints (Godot does the same).
        self.bones = set(self.joints)
        for j in self.joints:
            p = self.parent[j]
            chain = []
            while p >= 0 and p not in self.bones:
                chain.append(p); p = self.parent[p]
            if p >= 0:
                self.bones.update(chain)
        for b in self.bones:
            self.name_to_node.setdefault(g.nodes[b].name, b)
        self._load_meshes()

    def _acc(self, idx):
        a = self.g.accessors[idx]
        bv = self.g.bufferViews[a.bufferView]
        comp = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8, 5122: np.int16, 5120: np.int8}[a.componentType]
        ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a.type]
        off = (bv.byteOffset or 0) + (a.byteOffset or 0)
        itemsize = np.dtype(comp).itemsize * ncomp
        stride = bv.byteStride or itemsize
        raw = np.frombuffer(self.blob, np.uint8, count=stride * (a.count - 1) + itemsize, offset=off)
        if stride == itemsize:
            arr = np.frombuffer(raw.tobytes(), comp).reshape(a.count, ncomp)
        else:
            rows = np.lib.stride_tricks.as_strided(raw, (a.count, itemsize), (stride, 1))
            arr = np.frombuffer(rows.copy().tobytes(), comp).reshape(a.count, ncomp)
        arr = arr.astype(np.float64)
        if a.normalized:
            arr /= float(np.iinfo(comp).max)
        return arr if ncomp > 1 else arr[:, 0]

    def _image(self, mat_idx):
        if mat_idx is None:
            return None, np.array([0.8, 0.8, 0.8])
        m = self.g.materials[mat_idx]
        pbr = m.pbrMetallicRoughness
        base = np.array((pbr.baseColorFactor if pbr and pbr.baseColorFactor else [1, 1, 1, 1])[:3])
        if pbr and pbr.baseColorTexture is not None:
            tex = self.g.textures[pbr.baseColorTexture.index]
            img = self.g.images[tex.source]
            if img.bufferView is not None:
                bv = self.g.bufferViews[img.bufferView]
                data = self.blob[(bv.byteOffset or 0):(bv.byteOffset or 0) + bv.byteLength]
                try:
                    im = Image.open(io.BytesIO(data)).convert("RGBA")
                    im.thumbnail((256, 256))
                    return np.asarray(im).astype(np.float64) / 255.0, base
                except Exception:
                    pass
        return None, base

    def _load_meshes(self):
        P, J, W, F, C = [], [], [], [], []
        off = 0
        for ni, nd in enumerate(self.g.nodes):
            if nd.mesh is None or nd.skin is None:
                continue
            for prim in self.g.meshes[nd.mesh].primitives:
                at = prim.attributes
                if at.JOINTS_0 is None:
                    continue
                pos = self._acc(at.POSITION)
                jn = self._acc(at.JOINTS_0).astype(int)
                wt = self._acc(at.WEIGHTS_0)
                idx = self._acc(prim.indices).astype(int).reshape(-1, 3)
                img, base = self._image(prim.material)
                if img is not None and at.TEXCOORD_0 is not None:
                    uv = self._acc(at.TEXCOORD_0)
                    cuv = uv[idx].mean(axis=1)
                    h, w = img.shape[:2]
                    px = np.clip((cuv[:, 0] % 1.0) * w, 0, w - 1).astype(int)
                    py = np.clip((cuv[:, 1] % 1.0) * h, 0, h - 1).astype(int)
                    rgba = img[py, px]
                    col = rgba[:, :3] * base
                    keep = rgba[:, 3] > 0.3
                else:
                    col = np.tile(base, (len(idx), 1)); keep = np.ones(len(idx), bool)
                P.append(pos); J.append(jn); W.append(wt)
                F.append(idx[keep] + off); C.append(col[keep])
                off += len(pos)
        self.pos = np.vstack(P); self.jn = np.vstack(J); self.wt = np.vstack(W)
        self.faces = np.vstack(F); self.fcol = np.vstack(C)
        s = self.wt.sum(axis=1, keepdims=True); s[s == 0] = 1; self.wt /= s

    def find_bone(self, name):
        if not name:
            return -1
        if name in self.name_to_node: return self.name_to_node[name]
        alt = name.replace(" ", "_")
        if alt in self.name_to_node: return self.name_to_node[alt]
        lo = name.lower()
        for k, v in self.name_to_node.items():
            if k.lower() in (lo, alt.lower()):
                return v
        return -1

    def bone_parent(self, b):
        p = self.parent[b]
        return p if p in self.bones else -1

    def rest(self, b):
        return self.local_t[b], self.local_q[b], self.local_s[b]

    def global_rest_q(self, b):
        q = np.array([0, 0, 0, 1.0])
        chain = []
        while b >= 0:
            chain.append(b); b = self.bone_parent(b)
        for c in reversed(chain):
            q = qmul(q, self.local_q[c])
        return qnorm(q)

    def global_rest_origin(self, b):
        m = np.eye(4); chain = []
        while b >= 0:
            chain.append(b); b = self.bone_parent(b)
        for c in reversed(chain):
            m = m @ trs(*self.rest(c))
        return m[:3, 3]

    def skin(self, rot=None, pos=None):
        """Posed vertex positions. rot/pos: node -> local rotation/translation."""
        rot = rot or {}; pos = pos or {}
        world = {}
        def wm(i):
            if i in world: return world[i]
            t = pos.get(i, self.local_t[i]); q = rot.get(i, self.local_q[i])
            m = trs(t, q, self.local_s[i])
            p = self.parent[i]
            world[i] = (wm(p) @ m) if p >= 0 else m
            return world[i]
        mats = np.stack([wm(j) @ self.ibm[k] for k, j in enumerate(self.joints)])
        self.last_world = world
        v = np.hstack([self.pos, np.ones((len(self.pos), 1))])
        out = np.zeros((len(v), 3))
        for k in range(4):
            m = mats[self.jn[:, k]]
            out += self.wt[:, k:k+1] * np.einsum("nij,nj->ni", m, v)[:, :3]
        return out

# ------------------------------------------------------------ mmd_rig.gd port

PARTS = ["hips", "spine", "spine2", "neck", "head", "arm_L", "arm_R", "elbow_L", "elbow_R",
         "wrist_L", "wrist_R", "thigh_L", "thigh_R", "knee_L", "knee_R", "ankle_L", "ankle_R"]

class Rig:
    def __init__(self, model, sidecar):
        self.m = model
        parts = sidecar["parts"]
        self.part_bone = {}
        for p in PARTS:
            b = model.find_bone(parts.get(p) or "")
            if b >= 0: self.part_bone[p] = b
        rb = model.find_bone(parts.get("root") or "")
        self.center_rest = np.zeros(3)
        if rb >= 0:
            self.center_rest = model.local_t[rb].copy(); self.part_bone["root"] = rb
        self.body_h = max(float(sidecar.get("max_y", 20)) - float(sidecar.get("min_y", 0)), 1.0)
        self.up = np.array([0, 0, 0, 1.0])
        gro = model.global_rest_origin
        if "hips" in self.part_bone and "head" in self.part_bone:
            d = gro(self.part_bone["head"]) - gro(self.part_bone["hips"])
            if np.linalg.norm(d) > 0.001:
                self.up = qarc(d, np.array([0, 1.0, 0]))
        self.bob_dir = np.array([0, 1.0, 0])
        if "hips" in self.part_bone and "head" in self.part_bone:
            span = gro(self.part_bone["head"]) - gro(self.part_bone["hips"])
            if np.linalg.norm(span) > 0.001:
                self.bob_dir = span / np.linalg.norm(span)
                self.body_h = min(self.body_h, np.linalg.norm(span) / 0.33)
        if rb >= 0:
            rp = model.bone_parent(rb)
            if rp >= 0:
                self.bob_dir = qrot(qinv(model.global_rest_q(rp)), self.bob_dir)
                self.bob_dir /= np.linalg.norm(self.bob_dir)
        self.side = {}
        for s in "LR":
            if "arm_" + s in self.part_bone:
                self.side[s] = 1.0 if gro(self.part_bone["arm_" + s])[0] >= 0 else -1.0
        self.base = {}
        for s in "LR":
            if "arm_" + s not in self.part_bone: continue
            sg = self.side.get(s, 1.0)
            arm = self.part_bone["arm_" + s]
            tgt = np.array([sg * 0.10, -1.0, 0.0]); tgt /= np.linalg.norm(tgt)
            ad = qrot(self.up, self._limb(arm, self.part_bone.get("elbow_" + s, -1)))
            qa = qarc(ad, tgt)
            self.base["arm_" + s] = qa
            if "elbow_" + s in self.part_bone and "wrist_" + s in self.part_bone:
                fd = self._limb(self.part_bone["elbow_" + s], self.part_bone["wrist_" + s])
                ft = np.array([sg * 0.04, -1.0, 0.22]); ft /= np.linalg.norm(ft)
                self.base["elbow_" + s] = qmul(qinv(qa), qarc(fd, ft))
        self.copies = []
        for e in sidecar.get("bones", []):
            inh = e.get("inherit")
            if not isinstance(inh, dict): continue
            d = model.find_bone(e.get("name", "")); src = model.find_bone(inh.get("from", ""))
            if d >= 0 and src >= 0:
                self.copies.append((d, src, float(inh.get("weight", 1.0))))

    def _limb(self, a, b):
        if a < 0 or b < 0: return np.array([0, -1.0, 0])
        d = self.m.global_rest_origin(b) - self.m.global_rest_origin(a)
        n = np.linalg.norm(d)
        return d / n if n > 1e-4 else np.array([0, -1.0, 0])

    def part_rot(self, part, v):
        side = part.split("_")[1] if "_" in part else ""
        s = self.side.get(side, 1.0)
        base = self.base.get(part, np.array([0, 0, 0, 1.0]))
        v = np.asarray(v, float)
        if part.startswith("arm_"):
            return qmul(qeuler([-v[0], s * v[1], s * v[2]]), base)
        if part.startswith("elbow_"):
            fix = self.base.get("arm_" + side, np.array([0, 0, 0, 1.0]))
            return qmul(qmul(qmul(qinv(fix), qeuler([-v[0], s * v[1], s * v[2]])), fix), base)
        if part.startswith("thigh_"):
            return qeuler([-v[0], s * v[1], s * v[2]])
        if part.startswith("knee_"):
            return qeuler([v[0], 0, 0])
        if part.startswith("ankle_"):
            return qeuler([-v[0], 0, 0])
        return qeuler(v)

    def solve(self, pose):
        out = {}
        m = self.m
        for part, bone in self.part_bone.items():
            if part == "root": continue
            delta = qmul(qmul(qinv(self.up), self.part_rot(part, pose.get(part, (0, 0, 0)))), self.up)
            par = m.bone_parent(bone)
            frame = m.global_rest_q(par) if par >= 0 else np.array([0, 0, 0, 1.0])
            rest = m.local_q[bone]
            out[bone] = qnorm(qmul(qmul(qmul(qinv(frame), delta), frame), rest))
        for _ in range(3):
            for d, src, w in self.copies:
                if src not in out: continue
                motion = qmul(qinv(m.local_q[src]), out[src])
                frac = qslerp(np.array([0, 0, 0, 1.0]), motion, abs(w))
                if w < 0: frac = qinv(frac)
                out[d] = qnorm(qmul(m.local_q[d], frac))
        posd = {}
        if "root" in self.part_bone:
            posd[self.part_bone["root"]] = self.center_rest + self.bob_dir * float(pose.get("bob", 0.0)) * self.body_h
        return out, posd

# ------------------------------------------------------------ render

def render(ax, model, verts, view="front", light=(0.3, 0.6, 0.75)):
    from matplotlib.collections import PolyCollection
    f = model.faces
    tri = verts[f]
    # Game turns the model 180 degrees; glTF forward is +Z, so "front" looks down -Z.
    if view == "front":
        X, Y, D = tri[..., 0], tri[..., 1], tri[..., 2]
    elif view == "side":
        X, Y, D = tri[..., 2], tri[..., 1], -tri[..., 0]
    else:  # three-quarter
        a = math.radians(40)
        X = tri[..., 0] * math.cos(a) + tri[..., 2] * math.sin(a)
        D = -tri[..., 0] * math.sin(a) + tri[..., 2] * math.cos(a)
        Y = tri[..., 1]
    n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    nn = np.linalg.norm(n, axis=1, keepdims=True); nn[nn == 0] = 1; n /= nn
    L = np.array(light); L /= np.linalg.norm(L)
    shade = 0.45 + 0.55 * np.abs(n @ L)
    order = np.argsort(D.mean(axis=1))
    cols = np.clip(model.fcol * shade[:, None], 0, 1)[order]
    polys = np.stack([X, Y], axis=-1)[order]
    ax.add_collection(PolyCollection(polys, facecolors=cols, edgecolors="none", antialiased=False))
