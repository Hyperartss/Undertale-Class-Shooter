#!/usr/bin/env python3
"""Converts an MMD .pmx model into a skinned .glb that Godot imports natively.

    python3 tools/pmx_to_glb.py <model.pmx> [out.glb]

Godot cannot read PMX, so this writes a self-contained GLB: one skinned mesh
(one primitive per PMX material), the full bone hierarchy as the skeleton, and
the diffuse textures re-encoded to PNG and embedded. It also writes
<out>.rig.json next to it: a map from the generic body parts the game animates
(hips, spine, head, arms, legs ...) to this model's bone names, plus the PMX
"append rotation" links (MMD's D-bones / twist bones copy another bone's
rotation, and the game's animator has to do the same by hand).

Not converted: morphs (facial expressions), rigid bodies / joints (hair and skirt
physics), IK chains, sphere / toon maps, edge outlines. The model is posed by
rotating its bones directly (forward kinematics).

Axes: PMX is left-handed with the model facing -Z. glTF is right-handed with
the model facing +Z, so Z is negated and triangle winding is fixed to match.
(Godot's -Z forward then needs rigged_yaw_degrees = 180, same as Sans.)

Needs only numpy and Pillow.
"""

import json
import os
import struct
import sys

import numpy as np
from PIL import Image

# --------------------------------------------------------------------- reading


class Reader:
    def __init__(self, data):
        self.d = data
        self.p = 0

    def read(self, fmt):
        size = struct.calcsize(fmt)
        v = struct.unpack_from("<" + fmt, self.d, self.p)
        self.p += size
        return v if len(v) > 1 else v[0]

    def bytes(self, n):
        b = self.d[self.p:self.p + n]
        self.p += n
        return b

    def index(self, size, signed=True):
        code = {1: "b", 2: "h", 4: "i"}[size] if signed else {1: "B", 2: "H", 4: "i"}[size]
        return self.read(code)


def read_text(r, utf8):
    n = r.read("i")
    raw = r.bytes(n)
    return raw.decode("utf-8" if utf8 else "utf-16-le", errors="replace")


def parse_pmx(path):
    r = Reader(open(path, "rb").read())
    # The fourth byte is a space in the spec, but some exporters write 0xA0.
    if r.bytes(3) != b"PMX":
        raise ValueError("not a PMX file (PMD is not supported)")
    r.bytes(1)
    version = r.read("f")
    n_globals = r.read("B")
    g = [r.read("B") for _ in range(n_globals)]
    utf8 = g[0] == 1
    add_uv = g[1]
    vsz, tsz, msz, bsz = g[2], g[3], g[4], g[5]

    name = read_text(r, utf8)
    name_en = read_text(r, utf8)
    read_text(r, utf8)
    read_text(r, utf8)

    # Vertices.
    nv = r.read("i")
    pos = np.zeros((nv, 3), np.float32)
    nrm = np.zeros((nv, 3), np.float32)
    uv = np.zeros((nv, 2), np.float32)
    joints = np.zeros((nv, 4), np.uint16)
    weights = np.zeros((nv, 4), np.float32)
    for i in range(nv):
        pos[i] = r.read("3f")
        nrm[i] = r.read("3f")
        uv[i] = r.read("2f")
        for _ in range(add_uv):
            r.read("4f")
        wt = r.read("B")
        if wt == 0:
            joints[i, 0] = max(r.index(bsz), 0)
            weights[i, 0] = 1.0
        elif wt in (1, 3):
            b0, b1 = r.index(bsz), r.index(bsz)
            w = r.read("f")
            joints[i, 0], joints[i, 1] = max(b0, 0), max(b1, 0)
            weights[i, 0], weights[i, 1] = w, 1.0 - w
            if wt == 3:
                r.read("9f")  # SDEF C, R0, R1: treated as plain BDEF2
        elif wt in (2, 4):
            bs = [r.index(bsz) for _ in range(4)]
            ws = r.read("4f")
            for k in range(4):
                joints[i, k] = max(bs[k], 0)
                weights[i, k] = ws[k]
        else:
            raise ValueError("unknown vertex weight type %d" % wt)
        r.read("f")  # edge scale

    # Faces.
    ni = r.read("i")
    code = {1: "B", 2: "H", 4: "i"}[vsz]
    faces = np.array(struct.unpack_from("<%d%s" % (ni, code), r.d, r.p), dtype=np.uint32)
    r.p += ni * struct.calcsize(code)

    # Textures.
    textures = []
    for _ in range(r.read("i")):
        textures.append(read_text(r, utf8).replace("\\", "/"))

    # Materials.
    materials = []
    for _ in range(r.read("i")):
        m = {}
        m["name"] = read_text(r, utf8)
        m["name_en"] = read_text(r, utf8)
        m["diffuse"] = r.read("4f")
        r.read("3f")
        r.read("f")
        r.read("3f")
        m["flags"] = r.read("B")
        r.read("4f")
        r.read("f")
        m["texture"] = r.index(tsz)
        r.index(tsz)
        r.read("B")
        shared = r.read("B")
        if shared == 0:
            r.index(tsz)
        else:
            r.read("B")
        read_text(r, utf8)
        m["count"] = r.read("i")
        materials.append(m)

    # Bones.
    bones = []
    for _ in range(r.read("i")):
        b = {}
        b["name"] = read_text(r, utf8)
        b["name_en"] = read_text(r, utf8)
        b["pos"] = np.array(r.read("3f"), np.float32)
        b["parent"] = r.index(bsz)
        r.read("i")  # transform layer
        flags = r.read("H")
        b["flags"] = flags
        if flags & 0x0001:
            r.index(bsz)
        else:
            r.read("3f")
        b["inherit"] = None
        if flags & (0x0100 | 0x0200):
            ip = r.index(bsz)
            iw = r.read("f")
            b["inherit"] = {
                "parent": ip,
                "weight": iw,
                "rotation": bool(flags & 0x0100),
                "translation": bool(flags & 0x0200),
            }
        if flags & 0x0400:
            r.read("3f")
        if flags & 0x0800:
            r.read("6f")
        if flags & 0x2000:
            r.read("i")
        b["ik"] = bool(flags & 0x0020)
        if flags & 0x0020:
            r.index(bsz)
            r.read("i")
            r.read("f")
            for _ in range(r.read("i")):
                r.index(bsz)
                if r.read("B"):
                    r.read("6f")
        bones.append(b)

    return {
        "name": name, "name_en": name_en, "version": version,
        "pos": pos, "nrm": nrm, "uv": uv, "joints": joints, "weights": weights,
        "faces": faces, "textures": textures, "materials": materials, "bones": bones,
    }


# ------------------------------------------------------------------- bone map

# Generic part -> candidate bone names (English or Japanese, any case). The first
# candidate found wins. "{s}" is replaced by L / R, and by the Japanese 左 / 右.
PART_NAMES = {
    "root": ["center", "センター"],
    "hips": ["lower body", "下半身", "hips", "waist", "腰"],
    "spine": ["upper body", "上半身", "spine"],
    "spine2": ["upper body2", "上半身2", "chest"],
    "neck": ["neck", "首"],
    "head": ["head", "頭"],
}
SIDED_NAMES = {
    "shoulder": ["shoulder_{s}", "{j}肩"],
    "arm": ["arm_{s}", "{j}腕"],
    "elbow": ["elbow_{s}", "{j}ひじ"],
    "wrist": ["wrist_{s}", "{j}手首"],
    "thigh": ["leg_{s}", "{j}足", "thigh_{s}"],
    "knee": ["knee_{s}", "{j}ひざ"],
    "ankle": ["ankle_{s}", "{j}足首"],
    "toe": ["toe_{s}", "{j}つま先"],
}
# Deform-copy ("D") bones that mirror a part in MMD rigs with twist/D bones.
D_SUFFIX = ["D", "d"]


def build_bone_map(bones, names):
    """names[i] is the final glTF name of bone i."""
    lookup = {}
    for i, b in enumerate(bones):
        for n in (b["name_en"], b["name"]):
            if n:
                lookup.setdefault(n.lower(), i)

    def find(cands):
        for c in cands:
            if c.lower() in lookup:
                return names[lookup[c.lower()]]
        return None

    out = {}
    for part, cands in PART_NAMES.items():
        out[part] = find(cands)
    for part, cands in SIDED_NAMES.items():
        for side, j in (("L", "左"), ("R", "右")):
            out["%s_%s" % (part, side)] = find([c.format(s=side, j=j) for c in cands])
    return out


# ---------------------------------------------------------------- GLB writing


def unique_names(bones):
    names, seen = [], {}
    for i, b in enumerate(bones):
        n = b["name_en"].strip() or b["name"].strip() or "bone_%d" % i
        n = "".join("_" if ch in ':/\\"@.%' else ch for ch in n)
        if n in seen:
            seen[n] += 1
            n = "%s_%d" % (n, seen[n])
        else:
            seen[n] = 0
        names.append(n)
    return names


def convert(pmx_path, out_path, max_tex=2048, static=None, scale=None):
    # Items (a spear, a bone, a knife) are single-bone props: PMX_STATIC=1 drops
    # the skin so they import as plain meshes, and PMX_SCALE bakes MMD's ~8cm
    # units into real-world metres.
    if static is None:
        static = os.environ.get("PMX_STATIC", "") == "1"
    if scale is None:
        scale = float(os.environ.get("PMX_SCALE", "1") or "1")
    m = parse_pmx(pmx_path)
    base = os.path.dirname(os.path.abspath(pmx_path))

    # Some PMX files have a bone parented to itself (or a parent loop). glTF
    # importers walk the tree forever on that, so cut such links to the root.
    nb = len(m["bones"])
    for i, b in enumerate(m["bones"]):
        p, seen = b["parent"], {i}
        while 0 <= p < nb and p not in seen:
            seen.add(p)
            p = m["bones"][p]["parent"]
        if b["parent"] >= nb or (0 <= p < nb):
            print("  bone %d '%s': broken parent %d -> root" % (i, b["name_en"] or b["name"], b["parent"]))
            b["parent"] = -1

    # Drop vertices no face uses. TDA models carry ~40k of them (morph-only
    # helpers parked far from the body); they wreck bounding boxes.
    used = np.zeros(len(m["pos"]), bool)
    used[m["faces"]] = True
    if not used.all():
        remap = np.cumsum(used) - 1
        for k in ("pos", "nrm", "uv", "joints", "weights"):
            m[k] = m[k][used]
        m["faces"] = remap[m["faces"]].astype(np.uint32)

    # PMX (left-handed, faces -Z) -> glTF (right-handed, faces +Z): negate Z.
    pos = m["pos"].copy() * scale
    pos[:, 2] *= -1
    nrm = m["nrm"].copy()
    nrm[:, 2] *= -1
    bones = m["bones"]
    bone_pos = np.array([b["pos"] for b in bones], np.float32) * scale
    bone_pos[:, 2] *= -1

    # Winding: choose whichever order agrees with the (flipped) vertex normals.
    faces = m["faces"].reshape(-1, 3)
    a, b, c = pos[faces[:, 0]], pos[faces[:, 1]], pos[faces[:, 2]]
    geo = np.cross(b - a, c - a)
    avg_n = nrm[faces[:, 0]] + nrm[faces[:, 1]] + nrm[faces[:, 2]]
    agree = float(np.mean(np.sum(geo * avg_n, axis=1) > 0))
    if agree < 0.5:
        faces = faces[:, ::-1].copy()

    # Normalise weights.
    w = m["weights"]
    s = w.sum(axis=1, keepdims=True)
    s[s == 0] = 1.0
    w = w / s

    names = unique_names(bones)
    n_bones = len(bones)

    blob = bytearray()
    views, accessors = [], []

    def add_view(arr, target=None):
        while len(blob) % 4:
            blob.append(0)
        v = {"buffer": 0, "byteOffset": len(blob), "byteLength": arr.nbytes}
        if target:
            v["target"] = target
        blob.extend(arr.tobytes())
        views.append(v)
        return len(views) - 1

    def add_acc(view, ctype, count, atype, mn=None, mx=None, offset=0):
        a_ = {"bufferView": view, "componentType": ctype, "count": count,
              "type": atype, "byteOffset": offset}
        if mn is not None:
            a_["min"], a_["max"] = [float(x) for x in mn], [float(x) for x in mx]
        accessors.append(a_)
        return len(accessors) - 1

    FLOAT, USHORT, UINT = 5126, 5123, 5125
    acc_pos = add_acc(add_view(pos.astype(np.float32), 34962), FLOAT, len(pos), "VEC3",
                      pos.min(axis=0), pos.max(axis=0))
    acc_nrm = add_acc(add_view(nrm.astype(np.float32), 34962), FLOAT, len(nrm), "VEC3")
    acc_uv = add_acc(add_view(m["uv"].astype(np.float32), 34962), FLOAT, len(m["uv"]), "VEC2")
    acc_j = add_acc(add_view(m["joints"].astype(np.uint16), 34962), USHORT, len(pos), "VEC4")
    acc_w = add_acc(add_view(w.astype(np.float32), 34962), FLOAT, len(pos), "VEC4")

    # Inverse bind matrices (column-major, translation in the last column).
    ibm = np.zeros((n_bones, 16), np.float32)
    for i in range(n_bones):
        ibm[i] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0,
                  -bone_pos[i][0], -bone_pos[i][1], -bone_pos[i][2], 1]
    acc_ibm = add_acc(add_view(ibm), FLOAT, n_bones, "MAT4")

    # Images / textures / materials.
    images, textures, gltf_mats = [], [], []
    tex_cache = {}
    tex_alpha = {}

    def load_texture(idx):
        if idx < 0 or idx >= len(m["textures"]):
            return None
        if idx in tex_cache:
            return tex_cache[idx]
        rel = m["textures"][idx]
        path = os.path.join(base, rel)
        if not os.path.exists(path):
            # PMX paths are often a different case from the files on disk.
            folder, fname = os.path.dirname(path), os.path.basename(path)
            hit = None
            if os.path.isdir(folder):
                for f in os.listdir(folder):
                    if f.lower() == fname.lower():
                        hit = os.path.join(folder, f)
                        break
            if hit is None:
                print("  missing texture:", rel)
                tex_cache[idx] = None
                return None
            path = hit
        try:
            im = Image.open(path)
            im.load()
        except Exception as e:  # noqa: BLE001
            print("  cannot read texture %s: %s" % (rel, e))
            tex_cache[idx] = None
            return None
        im = im.convert("RGBA")
        if max(im.size) > max_tex:
            k = max_tex / max(im.size)
            im = im.resize((max(1, int(im.width * k)), max(1, int(im.height * k))), Image.LANCZOS)
        alpha = np.array(im)[:, :, 3]
        tex_alpha[idx] = bool(alpha.min() < 250)
        import io
        buf = io.BytesIO()
        im.save(buf, "PNG", optimize=False)
        data = np.frombuffer(buf.getvalue(), np.uint8)
        view = add_view(data)
        images.append({"bufferView": view, "mimeType": "image/png", "name": os.path.basename(rel)})
        textures.append({"source": len(images) - 1, "sampler": 0})
        tex_cache[idx] = len(textures) - 1
        return tex_cache[idx]

    primitives = []
    attrs = {"POSITION": acc_pos, "NORMAL": acc_nrm, "TEXCOORD_0": acc_uv}
    if not static:
        attrs["JOINTS_0"] = acc_j
        attrs["WEIGHTS_0"] = acc_w
    cursor = 0
    for mi, mat in enumerate(m["materials"]):
        count = mat["count"]
        tri = faces.reshape(-1)[cursor:cursor + count]
        cursor += count
        if count == 0:
            continue
        idx_view = add_view(np.ascontiguousarray(tri, dtype=np.uint32), 34963)
        acc_idx = add_acc(idx_view, UINT, count, "SCALAR")

        d = mat["diffuse"]
        gm = {
            "name": mat["name_en"] or mat["name"] or "mat_%d" % mi,
            "pbrMetallicRoughness": {
                "baseColorFactor": [float(d[0]), float(d[1]), float(d[2]), float(d[3])],
                "metallicFactor": 0.0,
                "roughnessFactor": 1.0,
            },
            "doubleSided": bool(mat["flags"] & 1),
        }
        t = load_texture(mat["texture"])
        if t is not None:
            gm["pbrMetallicRoughness"]["baseColorTexture"] = {"index": t}
            # The diffuse colour is a tint over the texture in MMD; for most
            # models it is already ~white, so use it only when it is not.
            if min(d[0], d[1], d[2]) > 0.95:
                gm["pbrMetallicRoughness"]["baseColorFactor"] = [1, 1, 1, float(d[3])]
        if d[3] < 0.99:
            gm["alphaMode"] = "BLEND"
        elif t is not None and tex_alpha.get(mat["texture"], False):
            gm["alphaMode"] = "MASK"
            gm["alphaCutoff"] = 0.5
        gltf_mats.append(gm)
        primitives.append({
            "attributes": attrs,
            "indices": acc_idx,
            "material": len(gltf_mats) - 1,
        })

    # Node tree: node 0 = Armature, then one node per bone, then the mesh node.
    nodes = [{"name": "Armature", "children": []}]
    for i, b in enumerate(bones):
        local = bone_pos[i] - (bone_pos[b["parent"]] if b["parent"] >= 0 else 0)
        nodes.append({"name": names[i], "translation": [float(x) for x in local]})
    for i, b in enumerate(bones):
        parent_node = 0 if b["parent"] < 0 else b["parent"] + 1
        nodes[parent_node].setdefault("children", []).append(i + 1)
    mesh_node = len(nodes)
    nodes.append({"name": "Body", "mesh": 0} if static else {"name": "Body", "mesh": 0, "skin": 0})

    gltf = {
        "asset": {"version": "2.0", "generator": "pmx_to_glb.py"},
        "scene": 0,
        "scenes": [{"nodes": [0, mesh_node]}],
        "nodes": nodes,
        "meshes": [{"name": m["name_en"] or m["name"] or "Body", "primitives": primitives}],
        **({} if static else {"skins": [{"name": "Skin", "inverseBindMatrices": acc_ibm,
                   "joints": list(range(1, n_bones + 1)), "skeleton": 0}]}),
        "materials": gltf_mats,
        "accessors": accessors,
        "bufferViews": views,
        "buffers": [{"byteLength": len(blob)}],
    }
    if textures:
        gltf["textures"] = textures
        gltf["images"] = images
        gltf["samplers"] = [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}]

    js = json.dumps(gltf, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    while len(blob) % 4:
        blob.append(0)
    total = 12 + 8 + len(js) + 8 + len(blob)
    with open(out_path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack("<II", len(blob), 0x004E4942))
        f.write(bytes(blob))

    # Sidecar rig description.
    rig = {
        "source": os.path.basename(pmx_path),
        "bone_count": n_bones,
        "min_y": float(pos[:, 1].min()),
        "max_y": float(pos[:, 1].max()),
        "parts": build_bone_map(bones, names),
        "bones": [{
            "name": names[i],
            "jp": bones[i]["name"],
            "parent": names[bones[i]["parent"]] if bones[i]["parent"] >= 0 else None,
            "rest": [float(x) for x in bone_pos[i]],
            "deforms": False,
            "inherit": ({"from": names[bones[i]["inherit"]["parent"]],
                         "weight": bones[i]["inherit"]["weight"]}
                        if bones[i]["inherit"] and bones[i]["inherit"]["rotation"]
                        and bones[i]["inherit"]["parent"] >= 0 else None),
            "ik": bones[i]["ik"],
        } for i in range(n_bones)],
    }
    used = set(np.unique(m["joints"][m["weights"] > 0]).tolist())
    for i in used:
        rig["bones"][i]["deforms"] = True
    with open(os.path.splitext(out_path)[0] + ".rig.json", "w", encoding="utf-8") as f:
        json.dump(rig, f, ensure_ascii=False, indent=1)

    print("%s: %d verts, %d tris, %d bones, %d materials, %d textures, winding agree=%.2f -> %s (%.1f MB)"
          % (os.path.basename(pmx_path), len(pos), len(faces), n_bones, len(primitives),
             len(textures), agree, out_path, os.path.getsize(out_path) / 1e6))
    return rig


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    src = sys.argv[1]
    dst = sys.argv[2] if len(sys.argv) > 2 else os.path.splitext(src)[0] + ".glb"
    convert(src, dst)
