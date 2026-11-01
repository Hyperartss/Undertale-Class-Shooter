#!/usr/bin/env python3
"""Generates scenes/arena/arena.tscn: the arena as a hall of the Undertale RUINS.

Gameplay geometry (floor, walls, platforms, ramps, cover, pillars) is built from
explicit MeshInstance3D + StaticBody3D/CollisionShape3D pairs rather than CSG
nodes. CSG defers mesh generation (and therefore navmesh baking) and is much
heavier at runtime; explicit primitives are deterministic, bake into
NavigationMesh reliably, and are still trivial to edit by hand.

Pure decoration (trim, ivy, archways, leaf piles, flowers) goes under a separate
"Decor" node OUTSIDE the NavigationRegion3D, so it neither blocks nor creates
walkable surface in the navmesh, and has no collision.

Run tools/make_ruins_textures.py first (once), then re-run this after editing
the tables below.
"""

import math
import os
import random

OUT = os.path.join(os.path.dirname(__file__), "..", "scenes", "arena", "arena.tscn")
TEX_DIR = "res://assets/textures/ruins/"

# --------------------------------------------------------------- gameplay

# (name, shape, size, rotation_deg, position, material)
#   shape: "box" | "cylinder"
#   size:  (x, y, z) for box, (radius, height) for cylinder
PIECES = [
    ("Floor",          "box",      (60.0, 1.0, 60.0),  (0, 0, 0),    (0, -0.5, 0),      "Mat_Floor"),
    ("CenterPlatform", "box",      (12.0, 3.0, 12.0),  (0, 0, 0),    (0, 1.5, 0),       "Mat_Floor"),
    ("CoverBlock1",    "box",      (4.0, 4.0, 4.0),    (0, 0, 0),    (-10, 2, 5),       "Mat_Wall"),
    ("CoverBlock2",    "box",      (4.0, 4.0, 4.0),    (0, 0, 0),    (10, 2, -5),       "Mat_Wall"),
    ("CoverBlock3",    "box",      (6.0, 4.0, 3.0),    (0, 0, 0),    (-5, 2, -12),      "Mat_Wall"),
    ("CoverBlock4",    "box",      (3.0, 4.0, 6.0),    (0, 0, 0),    (15, 2, 8),        "Mat_Wall"),
    # Ramps: 6.1 long x 0.5 thick slabs tilted to climb 3.5 over 5 units.
    ("Ramp1",          "box",      (16.0, 0.5, 6.1),   (-35, 0, 0),  (0, 2.25, -12.5),  "Mat_Floor"),
    ("Ramp2",          "box",      (6.1, 0.5, 6.0),    (0, 0, 35),   (15, 2.25, 14),    "Mat_Floor"),
    ("HighPlatform1",  "box",      (8.0, 2.0, 8.0),    (0, 0, 0),    (-15, 6, -15),     "Mat_Trim"),
    ("HighPlatform2",  "box",      (8.0, 2.0, 8.0),    (0, 0, 0),    (15, 6, 15),       "Mat_Trim"),
    ("Pillar1",        "cylinder", (1.5, 6.0),         (0, 0, 0),    (-8, 3, 12),       "Mat_Pillar"),
    ("Pillar2",        "cylinder", (1.5, 6.0),         (0, 0, 0),    (8, 3, -12),       "Mat_Pillar"),
    ("Pillar3",        "cylinder", (2.0, 8.0),         (0, 0, 0),    (0, 3, 0),         "Mat_Pillar"),
    ("Wall_North",     "box",      (60.0, 10.0, 2.0),  (0, 0, 0),    (0, 5, -30),       "Mat_Wall"),
    ("Wall_South",     "box",      (60.0, 10.0, 2.0),  (0, 0, 0),    (0, 5, 30),        "Mat_Wall"),
    ("Wall_East",      "box",      (2.0, 10.0, 60.0),  (0, 0, 0),    (30, 5, 0),        "Mat_Wall"),
    ("Wall_West",      "box",      (2.0, 10.0, 60.0),  (0, 0, 0),    (-30, 5, 0),       "Mat_Wall"),
]

SPAWNS = [
    (-20, 0.05, -20), (20, 0.05, 20), (-20, 0.05, 20), (20, 0.05, -20),
    (0, 0.05, 20), (0, 0.05, -20), (20, 0.05, 0), (-20, 0.05, 0),
]

# ------------------------------------------------------------- materials

# (id, albedo, roughness, texture file or None, world tiles per metre, emission or None)
MATERIALS = [
    ("Mat_Floor",  "Color(1, 1, 1, 1)", 1.0, "floor.png",  0.25, None),
    ("Mat_Wall",   "Color(1, 1, 1, 1)", 1.0, "wall.png",   0.30, None),
    ("Mat_Trim",   "Color(1, 1, 1, 1)", 1.0, "trim.png",   0.30, None),
    ("Mat_Pillar", "Color(1, 1, 1, 1)", 1.0, "pillar.png", 0.50, None),
    ("Mat_Leaves", "Color(1, 1, 1, 1)", 1.0, "leaves.png", 0.60, None),
    ("Mat_Ivy",    "Color(0.16, 0.42, 0.2, 1)", 1.0, None, 0.0, None),
    ("Mat_IvyDark", "Color(0.1, 0.3, 0.15, 1)", 1.0, None, 0.0, None),
    ("Mat_Stem",   "Color(0.2, 0.5, 0.2, 1)", 1.0, None, 0.0, None),
    ("Mat_Flower", "Color(1, 0.85, 0.15, 1)", 0.8, None, 0.0, "Color(1, 0.75, 0.1, 1)"),
    ("Mat_Doorway", "Color(0.01, 0.005, 0.02, 1)", 1.0, None, 0.0, None),
]

# ------------------------------------------------------------ decoration

DECOR = []
LIGHTS = []   # (name, position, color, energy, range)


def add(name, shape, size, pos, mat, rot=(0, 0, 0)):
    DECOR.append((name, shape, size, rot, pos, mat))


def build_decor():
    rng = random.Random(7)
    DECOR.clear()
    LIGHTS.clear()

    # Wall trim: dark skirting along the floor and a cornice under the top edge.
    # Walls are 2 thick centred on +/-30, so the inner face sits at +/-29.
    for tag, (sx, sz), (px, pz) in (
        ("N", (58.0, 0.4), (0, -28.8)), ("S", (58.0, 0.4), (0, 28.8)),
        ("E", (0.4, 58.0), (28.8, 0)), ("W", (0.4, 58.0), (-28.8, 0)),
    ):
        add("Skirting_" + tag, "box", (sx, 1.4, sz), (px, 0.7, pz), "Mat_Trim")
        add("Cornice_" + tag, "box",
            (sx if sx > sz else 1.0, 0.9, sz if sz > sx else 1.0),
            (px, 9.55, pz), "Mat_Trim")

    # Archways: a dark doorway with stepped jambs and a lintel, one per wall.
    for tag, axis, sign in (("N", "z", -1), ("S", "z", 1), ("E", "x", 1), ("W", "x", -1)):
        d = 28.75 * sign
        def at(along, y, depth=0.0):
            return (along, y, d - sign * depth) if axis == "z" else (d - sign * depth, y, along)
        def sz(w, h, t):
            return (w, h, t) if axis == "z" else (t, h, w)
        add("Door_" + tag, "box", sz(5.0, 6.4, 0.25), at(0, 3.2), "Mat_Doorway")
        add("JambL_" + tag, "box", sz(1.1, 7.2, 0.9), at(-3.05, 3.6, 0.2), "Mat_Pillar")
        add("JambR_" + tag, "box", sz(1.1, 7.2, 0.9), at(3.05, 3.6, 0.2), "Mat_Pillar")
        add("Lintel_" + tag, "box", sz(7.4, 1.1, 1.0), at(0, 6.95, 0.2), "Mat_Pillar")
        add("Keystone_" + tag, "box", sz(1.4, 1.6, 1.15), at(0, 7.4, 0.25), "Mat_Trim")
        LIGHTS.append(("DoorGlow_" + tag, at(0, 3.0, 3.0), "Color(0.75, 0.5, 1, 1)", 1.4, 15.0))

    # Pillar bases and capitals.
    for name, (x, z), r, base_y, top_y in (
        ("Pillar1", (-8, 12), 1.5, 0.0, 6.0),
        ("Pillar2", (8, -12), 1.5, 0.0, 6.0),
        ("Pillar3", (0, 0), 2.0, 3.0, 7.0),
    ):
        w = r * 2 + 0.7
        add(name + "_Base", "box", (w, 0.6, w), (x, base_y + 0.3, z), "Mat_Trim")
        add(name + "_Cap", "box", (w, 0.6, w), (x, top_y - 0.3, z), "Mat_Trim")

    # Ivy creeping down the inner wall faces: long strands plus a few patches.
    for tag, axis, sign in (("N", "z", -1), ("S", "z", 1), ("E", "x", 1), ("W", "x", -1)):
        face = 28.92 * sign
        for i in range(9):
            along = rng.uniform(-26, 26)
            if abs(along) < 4.5:
                continue   # keep the doorways clear
            h = rng.uniform(3.0, 7.5)
            y = 9.4 - h / 2
            w = rng.choice([0.25, 0.35, 0.5])
            mat = rng.choice(["Mat_Ivy", "Mat_IvyDark"])
            size = (w, h, 0.1) if axis == "z" else (0.1, h, w)
            pos = (along, y, face) if axis == "z" else (face, y, along)
            add("Ivy_%s_%d" % (tag, i), "box", size, pos, mat)
            if rng.random() < 0.6:
                pw, ph = rng.uniform(1.2, 2.4), rng.uniform(1.0, 1.8)
                size = (pw, ph, 0.08) if axis == "z" else (0.08, ph, pw)
                pos = (along, 9.4 - h + ph / 2, face * 0.998) if axis == "z" else \
                      (face * 0.998, 9.4 - h + ph / 2, along)
                add("IvyPatch_%s_%d" % (tag, i), "box", size, pos, "Mat_IvyDark")

    # Red leaf piles (a Ruins staple): flattened discs with a few loose leaves.
    piles = [(-12, -4, 2.0), (12, 4, 1.8), (-24, 8, 2.4), (24, -9, 2.2), (-6, 24, 2.0),
             (7, -24, 2.3), (-25, -25, 2.6), (25, 25, 2.6), (-3, 9, 1.4), (4, -8, 1.5),
             (-17, 18, 1.6), (18, -18, 1.8)]
    for i, (x, z, r) in enumerate(piles):
        add("LeafPile_%d" % i, "cylinder", (r, 0.3), (x, 0.15, z), "Mat_Leaves")
        add("LeafMound_%d" % i, "cylinder", (r * 0.55, 0.5), (x, 0.25, z), "Mat_Leaves")
        for j in range(5):
            a = rng.uniform(0, math.tau)
            d = rng.uniform(r * 0.9, r * 1.7)
            add("Leaf_%d_%d" % (i, j), "box", (0.32, 0.03, 0.22),
                (x + math.cos(a) * d, 0.03, z + math.sin(a) * d), "Mat_Leaves",
                rot=(0, rng.uniform(0, 180), 0))

    # Golden flowers on the central dais, around the column.
    for i in range(12):
        a = i / 12 * math.tau + rng.uniform(-0.15, 0.15)
        d = rng.uniform(3.0, 4.6)
        x, z = math.cos(a) * d, math.sin(a) * d
        add("Stem_%d" % i, "cylinder", (0.035, 0.36), (x, 3.18, z), "Mat_Stem")
        add("Flower_%d" % i, "cylinder", (0.2, 0.07), (x, 3.4, z), "Mat_Flower")

    # The shaft of light from the hole above the first Ruins room.
    LIGHTS.append(("SunShaftGlow", (0, 5.0, 0), "Color(1, 0.9, 0.5, 1)", 1.2, 9.0))


# ------------------------------------------------------------------ output

def v3(t):
    return "Vector3(%s, %s, %s)" % tuple(fmt(x) for x in t)


def fmt(x):
    return ("%g" % x) if isinstance(x, int) else repr(float(x) + 0.0)


def transform3d(deg, origin):
    """Godot .tscn writes transforms as Transform3D(xx, xy, xz, yx, yy, yz,
    zx, zy, zz, ox, oy, oz) - twelve scalars, column-major basis."""
    basis = euler_basis(deg)
    return "Transform3D(%s)" % ", ".join(fmt(v) for v in basis + list(origin))


def matmul(a, b):
    """3x3 row-major matrices: a @ b."""
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def euler_basis(deg):
    """Godot Transform3D(12 floats) uses basis.x, basis.y, basis.z, origin,
    i.e. the basis matrix in column-major order: [x.x x.y x.z | y.x ... ]."""
    rx, ry, rz = [math.radians(d) for d in deg]
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    mx = [[1, 0, 0], [0, cx, -sx], [0, sx, cx]]
    my = [[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]
    mz = [[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]]
    # Godot's default Euler order is YXZ.
    m = matmul(matmul(my, mx), mz)
    # m is row-major; emit the 9 basis components column-major.
    cols = [m[0][c] for c in range(3)] + [m[1][c] for c in range(3)] + [m[2][c] for c in range(3)]
    return cols


def mesh_section(name, shape, size):
    if shape == "box":
        return ('[sub_resource type="BoxMesh" id="Mesh_%s"]\nsize = %s' % (name, v3(size)),
                '[sub_resource type="BoxShape3D" id="Shape_%s"]\nsize = %s' % (name, v3(size)))
    radius, height = size
    return ('[sub_resource type="CylinderMesh" id="Mesh_%s"]\n'
            'top_radius = %s\nbottom_radius = %s\nheight = %s\nradial_segments = 16\nrings = 1'
            % (name, fmt(radius), fmt(radius), fmt(height)),
            '[sub_resource type="CylinderShape3D" id="Shape_%s"]\n'
            'height = %s\nradius = %s' % (name, fmt(height), fmt(radius)))


def node_transform(rot, pos):
    if rot != (0, 0, 0):
        return 'transform = %s' % transform3d(rot, pos)
    return 'position = %s' % v3(pos)


def build():
    build_decor()
    out = []
    a = out.append

    textures = [(m[0], m[3]) for m in MATERIALS if m[3]]
    ext_sections = [
        '[ext_resource type="PackedScene" path="res://scenes/entities/spawn_point.tscn" id="1"]',
        '[ext_resource type="Script" path="res://scripts/arena/arena.gd" id="2"]',
    ]
    for mat_id, tex in textures:
        ext_sections.append('[ext_resource type="Texture2D" path="%s%s" id="tex_%s"]'
                            % (TEX_DIR, tex, mat_id))
    sub_sections = []

    # --- Environment: a dark purple cavern with a warm shaft of light ---
    sub_sections.append("""[sub_resource type="Environment" id="Env_1"]
background_mode = 1
background_color = Color(0.03, 0.012, 0.06, 1)
ambient_light_source = 2
ambient_light_color = Color(0.5, 0.38, 0.68, 1)
ambient_light_energy = 0.75
tonemap_mode = 3
glow_enabled = true
glow_intensity = 0.5
glow_bloom = 0.1
fog_enabled = true
fog_light_color = Color(0.13, 0.07, 0.2, 1)
fog_density = 0.012""")

    # --- Materials ---
    for mat_id, color, rough, tex, tiles, emission in MATERIALS:
        body = ['[sub_resource type="StandardMaterial3D" id="%s"]' % mat_id,
                'albedo_color = %s' % color]
        if tex:
            body.append('albedo_texture = ExtResource("tex_%s")' % mat_id)
            body.append('texture_filter = 0')   # nearest: keeps the pixel-art look
            body.append('uv1_scale = Vector3(%s, %s, %s)' % ((fmt(tiles),) * 3))
            body.append('uv1_triplanar = true')
            body.append('uv1_world_triplanar = true')
        body.append('roughness = %s' % fmt(rough))
        if emission:
            body.append('emission_enabled = true')
            body.append('emission = %s' % emission)
            body.append('emission_energy_multiplier = 1.4')
        if mat_id == "Mat_Doorway":
            body.append('shading_mode = 0')
        sub_sections.append('\n'.join(body))

    # --- Geometry meshes (+ collision shapes for gameplay pieces) ---
    for name, shape, size, rot, pos, mat in PIECES:
        mesh, col = mesh_section(name, shape, size)
        sub_sections.append(mesh)
        sub_sections.append(col)
    for name, shape, size, rot, pos, mat in DECOR:
        mesh, _ = mesh_section("D_" + name, shape, size)
        sub_sections.append(mesh)

    # --- NavigationMesh ---
    sub_sections.append("""[sub_resource type="NavigationMesh" id="NavMesh_1"]
cell_size = 0.25
cell_height = 0.25
agent_height = 1.8
agent_radius = 0.5
agent_max_climb = 0.6
agent_max_slope = 45.0
geometry_parsed_geometry_type = 0
geometry_source_geometry_mode = 0""")

    steps = len(ext_sections) + len(sub_sections) + 1
    a('[gd_scene load_steps=%d format=3 uid="uid://arena"]' % steps)
    a('')
    for e in ext_sections:
        a(e)
        a('')
    for section in sub_sections:
        out.extend(section.split('\n'))
        a('')
    a('[node name="Arena" type="Node3D"]')
    a('script = ExtResource("2")')
    a('')
    # WorldGeometry lives under NavigationRegion3D because the NavigationMesh
    # uses SOURCE_GEOMETRY_ROOT_NODE_CHILDREN, which only scans the region's
    # own descendants.
    a('[node name="NavigationRegion3D" type="NavigationRegion3D" parent="."]')
    a('navigation_mesh = SubResource("NavMesh_1")')
    a('')
    a('[node name="WorldGeometry" type="Node3D" parent="NavigationRegion3D"]')
    a('')

    for name, shape, size, rot, pos, mat in PIECES:
        a('[node name="%s" type="StaticBody3D" parent="NavigationRegion3D/WorldGeometry"]' % name)
        a(node_transform(rot, pos))
        a('collision_layer = 1')
        a('collision_mask = 1')
        a('')
        a('[node name="Mesh" type="MeshInstance3D" parent="NavigationRegion3D/WorldGeometry/%s"]' % name)
        a('mesh = SubResource("Mesh_%s")' % name)
        a('material_override = SubResource("%s")' % mat)
        a('')
        a('[node name="Collision" type="CollisionShape3D" parent="NavigationRegion3D/WorldGeometry/%s"]' % name)
        a('shape = SubResource("Shape_%s")' % name)
        a('')

    # --- Decoration: visual only, outside the navigation region ---
    a('[node name="Decor" type="Node3D" parent="."]')
    a('')
    for name, shape, size, rot, pos, mat in DECOR:
        a('[node name="%s" type="MeshInstance3D" parent="Decor"]' % name)
        a(node_transform(rot, pos))
        a('mesh = SubResource("Mesh_D_%s")' % name)
        a('material_override = SubResource("%s")' % mat)
        a('cast_shadow = 0')
        a('')

    # --- Lighting ---
    a('[node name="Lighting" type="Node3D" parent="."]')
    a('')
    a('[node name="WorldEnvironment" type="WorldEnvironment" parent="Lighting"]')
    a('environment = SubResource("Env_1")')
    a('')
    # Faint cool fill from above so the walls read.
    a('[node name="DirectionalLight3D" type="DirectionalLight3D" parent="Lighting"]')
    a('light_color = Color(0.75, 0.65, 1, 1)')
    a('light_energy = 0.55')
    a('shadow_enabled = true')
    a('rotation_degrees = Vector3(-62, 30, 0)')
    a('')
    # The warm shaft of light falling on the central dais.
    a('[node name="SunShaft" type="SpotLight3D" parent="Lighting"]')
    a('transform = %s' % transform3d((-90, 0, 0), (0, 20, 0)))
    a('light_color = Color(1, 0.88, 0.55, 1)')
    a('light_energy = 14.0')
    a('light_specular = 0.2')
    a('shadow_enabled = true')
    a('spot_range = 30.0')
    a('spot_angle = 24.0')
    a('spot_angle_attenuation = 0.6')
    a('')
    for name, pos, color, energy, rng_ in LIGHTS:
        a('[node name="%s" type="OmniLight3D" parent="Lighting"]' % name)
        a('position = %s' % v3(pos))
        a('light_color = %s' % color)
        a('light_energy = %s' % fmt(energy))
        a('omni_range = %s' % fmt(rng_))
        a('')

    # --- Spawn points ---
    a('[node name="SpawnPoints" type="Node3D" parent="."]')
    a('')
    for i, sp in enumerate(SPAWNS, start=1):
        a('[node name="Spawn%d" parent="SpawnPoints" instance=ExtResource("1")]' % i)
        a('transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, %s)' % ", ".join(fmt(c) for c in sp))
        a('')

    return '\n'.join(out).rstrip('\n') + '\n'


if __name__ == "__main__":
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w") as f:
        f.write(build())
    print("wrote", os.path.normpath(OUT))
