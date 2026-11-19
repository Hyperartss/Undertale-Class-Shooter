#!/usr/bin/env python3
"""Generates every deathmatch map: scenes/maps/<id>.tscn.

    python3 tools/make_map_textures.py   # once, or after changing a palette
    python3 tools/build_maps.py          # all maps
    python3 tools/build_maps.py snowdin  # just one

Same rules as the original tools/build_arena.py:

* Gameplay geometry is explicit MeshInstance3D + StaticBody3D pairs under
  NavigationRegion3D/WorldGeometry, so the navmesh bakes from it at load.
* Decoration has no collision and lives under "Decor", outside the
  navigation region, so it never blocks or creates walkable surface.
* Ramps are kept at or under ~32 degrees so both CharacterBody3D (45 degree
  floor limit) and the navmesh (45 degree agent slope) accept them.

The maps are sized for Quake / Half-Life deathmatch: 100-150 m across, with
two or three height levels, loops instead of dead ends, jump pads, and health
items (Monster Candy, Nice Cream, Butterscotch Pie) to fight over.
"""

import math
import os
import random
import sys

ROOT = os.path.join(os.path.dirname(__file__), "..")
OUT_DIR = os.path.join(ROOT, "scenes", "maps")

# ------------------------------------------------------------------ helpers


def fmt(x):
    if isinstance(x, int):
        return "%d" % x
    v = round(float(x), 4) + 0.0
    return repr(v)


def v3(t):
    return "Vector3(%s, %s, %s)" % tuple(fmt(x) for x in t)


def matmul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def euler_basis(deg):
    """Basis for Godot's default YXZ euler order, as the first nine scalars of
    a .tscn Transform3D. Godot reads those ROW by row (basis.x is scalars 0,
    3, 6); emitting them column-major would mirror every rotation."""
    rx, ry, rz = [math.radians(d) for d in deg]
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    mx = [[1, 0, 0], [0, cx, -sx], [0, sx, cx]]
    my = [[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]
    mz = [[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]]
    m = matmul(matmul(my, mx), mz)
    return [m[r][c] for r in range(3) for c in range(3)]


def basis_apply(deg, v):
    rows = euler_basis(deg)
    return tuple(rows[r * 3] * v[0] + rows[r * 3 + 1] * v[1] + rows[r * 3 + 2] * v[2] for r in range(3))


def transform3d(deg, origin):
    return "Transform3D(%s)" % ", ".join(fmt(v) for v in euler_basis(deg) + list(origin))


def node_transform(rot, pos):
    if any(abs(r) > 1e-6 for r in rot):
        return "transform = %s" % transform3d(rot, pos)
    return "position = %s" % v3(pos)


# ---------------------------------------------------------------------- Map


class Map:
    """Collects a map's pieces and writes it as a .tscn."""

    def __init__(self, map_id, name, tex_dir, bounds_min, bounds_max):
        self.id = map_id
        self.name = name
        self.tex_dir = tex_dir
        self.bounds_min = bounds_min
        self.bounds_max = bounds_max
        self.materials = []      # (id, albedo, texture|None, tiles, emission|None, extra lines)
        self.solids = []         # (name, shape, size, rot, pos, mat)
        self.decor = []          # (name, shape, size, rot, pos, mat)
        self.lights = []         # (name, kind, pos, rot, color, energy, range, extra)
        self.spawns = []         # (x, y, z, yaw)
        self.pickups = []        # (kind, pos)
        self.pads = []           # (pos, target, apex, color)
        self.env = {}
        self.sun = None          # (rot, color, energy, shadows)
        self.weather = "none"
        self.weather_color = "Color(1, 1, 1, 1)"
        self._names = set()

    # -- naming --------------------------------------------------------
    def _unique(self, name):
        base, n = name, 2
        while name in self._names:
            name = "%s_%d" % (base, n)
            n += 1
        self._names.add(name)
        return name

    # -- materials -----------------------------------------------------
    def material(self, mat_id, albedo="Color(1, 1, 1, 1)", texture=None, tiles=0.25,
                 emission=None, energy=1.4, unshaded=False, alpha=None, rough=1.0):
        extra = []
        if unshaded:
            extra.append("shading_mode = 0")
        if alpha is not None:
            extra.append("transparency = 1")
        self.materials.append((mat_id, albedo, texture, tiles, emission, energy, rough, extra))

    # -- solid (collides, walkable, baked into navmesh) -----------------
    def box(self, name, size, pos, mat, rot=(0, 0, 0)):
        self.solids.append((self._unique(name), "box", tuple(size), tuple(rot), tuple(pos), mat))

    def cyl(self, name, radius, height, pos, mat, segments=16):
        self.solids.append((self._unique(name), "cylinder", (radius, height, segments), (0, 0, 0), tuple(pos), mat))

    def block(self, name, x0, x1, z0, z1, y0, y1, mat):
        """Axis-aligned solid from corner ranges."""
        self.box(name, (abs(x1 - x0), abs(y1 - y0), abs(z1 - z0)),
                 ((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2), mat)

    def ramp(self, name, bottom, yaw, run, rise, width, mat):
        """A solid wedge ramp. [bottom] is the centre of its lower edge; it
        climbs [rise] over [run] metres in the direction [yaw]
        (0 = toward -Z, 90 = toward -X, 180 = +Z, 270 = +X).

        Solid, not a tilted slab: a slab leaves a pocket underneath that a
        fighter can walk into but the navmesh can't see, and bots got stuck
        there."""
        pitch = math.degrees(math.atan2(rise, run))
        assert pitch <= 33.0, "%s too steep (%.1f deg)" % (name, pitch)
        ry = math.radians(yaw)
        dx, dz = -math.sin(ry), -math.cos(ry)
        centre = (bottom[0] + dx * run / 2, bottom[1] + rise / 2, bottom[2] + dz * run / 2)
        # PrismMesh(left_to_right = 0) rises toward local -X; turn that to [yaw].
        self.solids.append((self._unique(name), "wedge", (run, rise, width), (0, yaw - 90, 0), centre, mat))

    def wall_x(self, name, z, x0, x1, height, thick, mat, gaps=(), y0=0.0, lintel=None):
        """Wall along X at depth z from x0..x1, with door gaps [(centre, width)].
        A gap gets a lintel down to [lintel] height if given."""
        self._wall(name, "x", z, x0, x1, height, thick, mat, gaps, y0, lintel)

    def wall_z(self, name, x, z0, z1, height, thick, mat, gaps=(), y0=0.0, lintel=None):
        self._wall(name, "z", x, z0, z1, height, thick, mat, gaps, y0, lintel)

    def _wall(self, name, axis, fixed, a0, a1, height, thick, mat, gaps, y0, lintel):
        cuts = sorted((c - w / 2, c + w / 2) for c, w in gaps)
        start = a0
        segs = []
        for g0, g1 in cuts:
            if g0 > start:
                segs.append((start, g0))
            start = max(start, g1)
        if a1 > start:
            segs.append((start, a1))
        for i, (s0, s1) in enumerate(segs):
            ln = s1 - s0
            mid = (s0 + s1) / 2
            if axis == "x":
                self.box("%s_%d" % (name, i), (ln, height, thick), (mid, y0 + height / 2, fixed), mat)
            else:
                self.box("%s_%d" % (name, i), (thick, height, ln), (fixed, y0 + height / 2, mid), mat)
        if lintel is not None:
            for j, (g0, g1) in enumerate(cuts):
                h = height - lintel
                if h <= 0:
                    continue
                mid, ln = (g0 + g1) / 2, g1 - g0
                cy = y0 + lintel + h / 2
                if axis == "x":
                    self.box("%s_Lintel%d" % (name, j), (ln, h, thick), (mid, cy, fixed), mat)
                else:
                    self.box("%s_Lintel%d" % (name, j), (thick, h, ln), (fixed, cy, mid), mat)

    # -- decoration (visual only) ---------------------------------------
    def d_box(self, name, size, pos, mat, rot=(0, 0, 0)):
        self.decor.append((self._unique("D_" + name), "box", tuple(size), tuple(rot), tuple(pos), mat))

    def d_cyl(self, name, radius, height, pos, mat, top=None, rot=(0, 0, 0), segments=12):
        self.decor.append((self._unique("D_" + name), "cylinder",
                           (radius, height, segments, radius if top is None else top), tuple(rot), tuple(pos), mat))

    def d_sphere(self, name, radius, pos, mat, squash=1.0):
        self.decor.append((self._unique("D_" + name), "sphere", (radius, radius * 2 * squash), (0, 0, 0), tuple(pos), mat))

    def d_prism(self, name, size, pos, mat, rot=(0, 0, 0)):
        self.decor.append((self._unique("D_" + name), "prism", tuple(size), tuple(rot), tuple(pos), mat))

    # -- gameplay markers -----------------------------------------------
    def spawn(self, x, z, y=0.05, face=None):
        if face is None:
            face = math.degrees(math.atan2(-x, -z)) if (x or z) else 0.0
        self.spawns.append((x, y, z, face))

    def pickup(self, kind, x, z, y=0.0):
        self.pickups.append((kind, (x, y, z)))

    def pad(self, pos, target, apex=3.0, color="Color(1, 0.85, 0.2, 1)"):
        self.pads.append((tuple(pos), tuple(target), apex, color))

    def omni(self, name, pos, color, energy=1.5, rng=12.0, shadow=False):
        self.lights.append((self._unique(name), "omni", tuple(pos), (0, 0, 0), color, energy, rng, shadow))

    def spot(self, name, pos, rot, color, energy=8.0, rng=30.0, angle=25.0, shadow=True):
        self.lights.append((self._unique(name), "spot", tuple(pos), tuple(rot), color, energy, rng, (angle, shadow)))

    # -- output ----------------------------------------------------------
    def _mesh_sections(self, prefix, name, shape, size, with_collision):
        if shape == "box":
            mesh = '[sub_resource type="BoxMesh" id="Mesh_%s%s"]\nsize = %s' % (prefix, name, v3(size))
            col = '[sub_resource type="BoxShape3D" id="Shape_%s"]\nsize = %s' % (name, v3(size))
        elif shape == "cylinder":
            radius, height, segs = size[0], size[1], size[2]
            top = size[3] if len(size) > 3 else radius
            mesh = ('[sub_resource type="CylinderMesh" id="Mesh_%s%s"]\ntop_radius = %s\nbottom_radius = %s\n'
                    'height = %s\nradial_segments = %d\nrings = 1'
                    % (prefix, name, fmt(top), fmt(radius), fmt(height), segs))
            col = ('[sub_resource type="CylinderShape3D" id="Shape_%s"]\nheight = %s\nradius = %s'
                   % (name, fmt(height), fmt(radius)))
        elif shape == "sphere":
            radius, height = size
            mesh = ('[sub_resource type="SphereMesh" id="Mesh_%s%s"]\nradius = %s\nheight = %s\n'
                    'radial_segments = 10\nrings = 6' % (prefix, name, fmt(radius), fmt(height)))
            col = None
        elif shape == "prism":
            mesh = '[sub_resource type="PrismMesh" id="Mesh_%s%s"]\nsize = %s' % (prefix, name, v3(size))
            col = None
        elif shape == "wedge":
            run, rise, width = size
            mesh = ('[sub_resource type="PrismMesh" id="Mesh_%s%s"]\nleft_to_right = 0.0\nsize = %s'
                    % (prefix, name, v3(size)))
            hx, hy, hz = run / 2, rise / 2, width / 2
            pts = []
            for z in (-hz, hz):
                pts += [(-hx, -hy, z), (hx, -hy, z), (-hx, hy, z)]
            col = ('[sub_resource type="ConvexPolygonShape3D" id="Shape_%s"]\npoints = PackedVector3Array(%s)'
                   % (name, ", ".join(fmt(c) for p in pts for c in p)))
        else:
            raise ValueError(shape)
        return mesh, (col if with_collision else None)

    def build(self, env_block):
        ext = [
            '[ext_resource type="PackedScene" path="res://scenes/entities/spawn_point.tscn" id="spawn"]',
            '[ext_resource type="Script" path="res://scripts/arena/arena.gd" id="arena"]',
            '[ext_resource type="Script" path="res://scripts/maps/jump_pad.gd" id="pad"]',
            '[ext_resource type="Script" path="res://scripts/maps/pickup.gd" id="pickup"]',
        ]
        for m in self.materials:
            if m[2]:
                ext.append('[ext_resource type="Texture2D" path="res://assets/textures/%s/%s" id="tex_%s"]'
                           % (self.tex_dir, m[2], m[0]))
        subs = [env_block]

        for mat_id, albedo, tex, tiles, emission, energy, rough, extra in self.materials:
            body = ['[sub_resource type="StandardMaterial3D" id="%s"]' % mat_id]
            body += extra
            body.append("albedo_color = %s" % albedo)
            if tex:
                body.append('albedo_texture = ExtResource("tex_%s")' % mat_id)
                # nearest + mipmaps: crisp pixels up close, no shimmer far away
                body.append("texture_filter = 4")
                body.append("uv1_scale = Vector3(%s, %s, %s)" % ((fmt(tiles),) * 3))
                body.append("uv1_triplanar = true")
                body.append("uv1_world_triplanar = true")
            body.append("roughness = %s" % fmt(rough))
            if emission:
                body.append("emission_enabled = true")
                body.append("emission = %s" % emission)
                body.append("emission_energy_multiplier = %s" % fmt(energy))
            subs.append("\n".join(body))

        for name, shape, size, rot, pos, mat in self.solids:
            mesh, col = self._mesh_sections("", name, shape, size, True)
            subs.append(mesh)
            subs.append(col)
        for name, shape, size, rot, pos, mat in self.decor:
            mesh, _ = self._mesh_sections("", name, shape, size, False)
            subs.append(mesh)

        subs.append("""[sub_resource type="NavigationMesh" id="NavMesh_1"]
cell_size = 0.3
cell_height = 0.25
agent_height = 2.0
agent_radius = 0.6
agent_max_climb = 0.5
agent_max_slope = 40.0
region_min_size = 4.0
geometry_parsed_geometry_type = 1
geometry_collision_mask = 1
geometry_source_geometry_mode = 0""")

        out = []
        a = out.append
        a('[gd_scene load_steps=%d format=3 uid="uid://map_%s"]' % (len(ext) + len(subs) + 1, self.id))
        a("")
        for e in ext:
            a(e)
            a("")
        for s in subs:
            out.extend(s.split("\n"))
            a("")

        a('[node name="Arena" type="Node3D"]')
        a('script = ExtResource("arena")')
        a('map_id = &"%s"' % self.id)
        a('map_name = "%s"' % self.name)
        a("bounds_min = %s" % v3(self.bounds_min))
        a("bounds_max = %s" % v3(self.bounds_max))
        a('weather = "%s"' % self.weather)
        a("weather_color = %s" % self.weather_color)
        a("")
        a('[node name="NavigationRegion3D" type="NavigationRegion3D" parent="."]')
        a('navigation_mesh = SubResource("NavMesh_1")')
        a("")
        a('[node name="WorldGeometry" type="Node3D" parent="NavigationRegion3D"]')
        a("")
        for name, shape, size, rot, pos, mat in self.solids:
            a('[node name="%s" type="StaticBody3D" parent="NavigationRegion3D/WorldGeometry"]' % name)
            a(node_transform(rot, pos))
            a("")
            a('[node name="Mesh" type="MeshInstance3D" parent="NavigationRegion3D/WorldGeometry/%s"]' % name)
            a('mesh = SubResource("Mesh_%s")' % name)
            a('material_override = SubResource("%s")' % mat)
            a("")
            a('[node name="Collision" type="CollisionShape3D" parent="NavigationRegion3D/WorldGeometry/%s"]' % name)
            a('shape = SubResource("Shape_%s")' % name)
            a("")

        a('[node name="Decor" type="Node3D" parent="."]')
        a("")
        for name, shape, size, rot, pos, mat in self.decor:
            a('[node name="%s" type="MeshInstance3D" parent="Decor"]' % name)
            a(node_transform(rot, pos))
            a('mesh = SubResource("Mesh_%s")' % name)
            a('material_override = SubResource("%s")' % mat)
            a("cast_shadow = 0")
            a("")

        a('[node name="Lighting" type="Node3D" parent="."]')
        a("")
        a('[node name="WorldEnvironment" type="WorldEnvironment" parent="Lighting"]')
        a('environment = SubResource("Env_1")')
        a("")
        if self.sun:
            rot, color, energy, shadows = self.sun
            a('[node name="Sun" type="DirectionalLight3D" parent="Lighting"]')
            a("transform = %s" % transform3d(rot, (0, 30, 0)))
            a("light_color = %s" % color)
            a("light_energy = %s" % fmt(energy))
            a("shadow_enabled = %s" % ("true" if shadows else "false"))
            a("directional_shadow_max_distance = 80.0")
            a("")
        for name, kind, pos, rot, color, energy, rng, extra in self.lights:
            if kind == "omni":
                a('[node name="%s" type="OmniLight3D" parent="Lighting"]' % name)
                a("position = %s" % v3(pos))
                a("light_color = %s" % color)
                a("light_energy = %s" % fmt(energy))
                a("omni_range = %s" % fmt(rng))
                if extra:
                    a("shadow_enabled = true")
            else:
                angle, shadow = extra
                a('[node name="%s" type="SpotLight3D" parent="Lighting"]' % name)
                a("transform = %s" % transform3d(rot, pos))
                a("light_color = %s" % color)
                a("light_energy = %s" % fmt(energy))
                a("spot_range = %s" % fmt(rng))
                a("spot_angle = %s" % fmt(angle))
                a("spot_angle_attenuation = 0.7")
                a("shadow_enabled = %s" % ("true" if shadow else "false"))
            a("")

        a('[node name="SpawnPoints" type="Node3D" parent="."]')
        a("")
        for i, (x, y, z, face) in enumerate(self.spawns, start=1):
            a('[node name="Spawn%d" parent="SpawnPoints" instance=ExtResource("spawn")]' % i)
            a("transform = %s" % transform3d((0, face, 0), (x, y, z)))
            a("")

        a('[node name="Items" type="Node3D" parent="."]')
        a("")
        for i, (kind, pos) in enumerate(self.pickups, start=1):
            a('[node name="Item%d" type="Area3D" parent="Items"]' % i)
            a("position = %s" % v3(pos))
            a('script = ExtResource("pickup")')
            a('kind = "%s"' % kind)
            a("")
        for i, (pos, target, apex, color) in enumerate(self.pads, start=1):
            a('[node name="JumpPad%d" type="Area3D" parent="Items"]' % i)
            a("position = %s" % v3(pos))
            a('script = ExtResource("pad")')
            a("target = %s" % v3(target))
            a("apex_height = %s" % fmt(apex))
            a("color = %s" % color)
            a("")
        return "\n".join(out).rstrip("\n") + "\n"


def environment(bg, ambient, ambient_energy, fog_color, fog_density, glow=0.6, sky_top=None,
                tonemap=3, fog_height=None):
    lines = ['[sub_resource type="Environment" id="Env_1"]',
             "background_mode = 1",
             "background_color = %s" % bg,
             "ambient_light_source = 2",
             "ambient_light_color = %s" % ambient,
             "ambient_light_energy = %s" % fmt(ambient_energy),
             "tonemap_mode = %d" % tonemap,
             "glow_enabled = true",
             "glow_intensity = %s" % fmt(glow),
             "glow_bloom = 0.08",
             "fog_enabled = true",
             "fog_light_color = %s" % fog_color,
             "fog_density = %s" % fmt(fog_density)]
    if fog_height is not None:
        lines += ["fog_height = %s" % fmt(fog_height[0]), "fog_height_density = %s" % fmt(fog_height[1])]
    return "\n".join(lines)


def enterable_building(m, name, x0, x1, z0, z1, h, wall, roof, trim, door_side=1,
                       door="Mat_Door", floor_mat=None, accent="Mat_Window",
                       floors=1, floor_y=3.2, light="Color(1, 0.8, 0.5, 1)", windows=True,
                       south_open=False):
    """A building you can walk through, with a walkable roof and optionally an
    upper floor reached by an internal ramp. Doors go through both the front
    and back walls so it is a loop rather than a dead end.

    door_side: 1/-1 puts doors in the +Z/-Z walls, 2/-2 in the +X/-X walls.
    """
    if floor_mat is None:
        floor_mat = wall
    w, d = x1 - x0, z1 - z0
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    t = 0.8
    gap = 3.4
    ns_gap = [(cx, gap)] if abs(door_side) == 1 else []
    ew_gap = [(cz, gap)] if abs(door_side) == 2 else []
    m.wall_x(name + "_N", z0 + t / 2, x0, x1, h, t, wall, gaps=ns_gap, lintel=3.6)
    if not south_open:
        m.wall_x(name + "_S", z1 - t / 2, x0, x1, h, t, wall, gaps=ns_gap, lintel=3.6)
    m.wall_z(name + "_W", x0 + t / 2, z0, z1, h, t, wall, gaps=ew_gap, lintel=3.6)
    m.wall_z(name + "_E", x1 - t / 2, z0, z1, h, t, wall, gaps=ew_gap, lintel=3.6)

    # Roof slab: solid, walkable, and a ceiling for the rooms below.
    m.block(name + "_Roof", x0 - 0.2, x1 + 0.2, z0 - 0.2, z1 + 0.2, h - 0.45, h, roof)
    for px, pz, sw, sd in [(cx, z0 - 0.2, w + 0.4, 0.25), (cx, z1 + 0.2, w + 0.4, 0.25),
                           (x0 - 0.2, cz, 0.25, d + 0.4), (x1 + 0.2, cz, 0.25, d + 0.4)]:
        m.d_box(name + "_Parapet", (sw, 0.5, sd), (px, h + 0.25, pz), trim)

    # A second floor with a long stairwell cut into it. The ramp sits entirely
    # under the open cut, so there is headroom all the way up.
    if floors >= 2 and h - floor_y >= 2.2 and d > 9.0:
        fy = floor_y
        run = min(d - 3.2, fy / math.tan(math.radians(27)))
        hx0 = x1 - 4.8
        hx1 = x1 - 0.8
        hz0 = z0 + 1.2
        hz1 = hz0 + run + 0.5
        m.block(name + "_UpperW", x0 + 1, hx0, z0 + 1, z1 - 1, fy - 0.3, fy, floor_mat)
        m.block(name + "_UpperN", hx0, x1 - 1, z0 + 1, hz0, fy - 0.3, fy, floor_mat)
        m.block(name + "_UpperS", hx0, x1 - 1, hz1, z1 - 1, fy - 0.3, fy, floor_mat)
        m.ramp(name + "_Stair", ((hx0 + hx1) / 2, 0, hz1), 0, run, fy, hx1 - hx0 - 0.2, trim)
        for rz in (hz0, hz1):
            m.d_box(name + "_Rail", (hx1 - hx0, 0.12, 0.12), ((hx0 + hx1) / 2, fy + 0.8, rz), trim)
        m.d_box(name + "_RailW", (0.12, 0.12, hz1 - hz0), (hx0, fy + 0.8, (hz0 + hz1) / 2), trim)
        m.omni(name + "_UpperLight", (cx, min(h - 1.0, fy + 1.6), cz), light, 1.0, max(w, d) * 0.55)

    # Windows (decorative, emissive) on both long faces.
    if windows:
        for wx in (cx - w / 3.4, cx + w / 3.4):
            if not south_open:
                m.d_box(name + "_WinS", (1.8, 1.4, 0.16), (wx, 2.0, z1 + 0.1), accent)
            m.d_box(name + "_WinN", (1.8, 1.4, 0.16), (wx, 2.0, z0 - 0.1), accent)
            if floors >= 2:
                if not south_open:
                    m.d_box(name + "_WinS2", (1.8, 1.3, 0.16), (wx, floor_y + 1.2, z1 + 0.1), accent)
                m.d_box(name + "_WinN2", (1.8, 1.3, 0.16), (wx, floor_y + 1.2, z0 - 0.1), accent)
    m.omni(name + "_Light", (cx, h - 1.2, cz), light, 1.4, max(w, d) * 0.6)


# ============================================================== THE RUINS


def build_ruins():
    """A huge purple courtyard: Toriel's home tree on a raised dais in the
    middle, a walkable wall-top ring around it, four corner towers bridged
    to the ring, and an outer cloister of pillars and leaf piles."""
    m = Map("ruins", "The Ruins", "ruins", (-56, -12, -56), (56, 16, 56))
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Wall", texture="wall.png", tiles=0.3)
    m.material("Mat_Trim", texture="trim.png", tiles=0.3)
    m.material("Mat_Pillar", texture="pillar.png", tiles=0.5)
    m.material("Mat_Leaves", texture="leaves.png", tiles=0.6)
    m.material("Mat_Bark", "Color(0.22, 0.12, 0.1, 1)")
    m.material("Mat_Canopy", "Color(0.75, 0.12, 0.12, 1)", emission="Color(0.35, 0.02, 0.02, 1)", energy=0.4)
    m.material("Mat_Ivy", "Color(0.16, 0.42, 0.2, 1)")
    m.material("Mat_Flower", "Color(1, 0.85, 0.15, 1)", emission="Color(1, 0.75, 0.1, 1)", energy=1.4)
    m.material("Mat_Doorway", "Color(0.01, 0.005, 0.02, 1)", unshaded=True)
    m.material("Mat_Window", "Color(1, 0.8, 0.45, 1)", emission="Color(1, 0.7, 0.3, 1)", energy=2.0)
    m.material("Mat_Spikes", "Color(0.55, 0.5, 0.62, 1)")
    m.material("Mat_Switch", "Color(1, 0.9, 0.2, 1)", emission="Color(1, 0.8, 0.1, 1)", energy=1.0)

    H = 56            # outer half extent
    m.block("Floor", -H, H, -H, H, -1, 0, "Mat_Floor")
    for tag, (x0, x1, z0, z1) in {"N": (-H - 2, H + 2, -H - 2, -H), "S": (-H - 2, H + 2, H, H + 2),
                                  "E": (H, H + 2, -H, H), "W": (-H - 2, -H, -H, H)}.items():
        m.block("OuterWall_" + tag, x0, x1, z0, z1, 0, 14, "Mat_Wall")

    # --- Courtyard ring: 3 m thick, 6 m tall walls you can walk along the top of.
    R, T, WH = 23.0, 3.0, 6.0
    gap = [(0.0, 8.0)]
    m.wall_x("Ring_N", -R, -R - T / 2, R + T / 2, WH, T, "Mat_Wall", gap, lintel=4.6)
    m.wall_x("Ring_S", R, -R - T / 2, R + T / 2, WH, T, "Mat_Wall", gap, lintel=4.6)
    m.wall_z("Ring_E", R, -R + T / 2, R - T / 2, WH, T, "Mat_Wall", gap, lintel=4.6)
    m.wall_z("Ring_W", -R, -R + T / 2, R - T / 2, WH, T, "Mat_Wall", gap, lintel=4.6)
    # Ramps up to the ring, on its outside, one per side (rotationally placed).
    run = 11.0
    m.ramp("RingRamp_N", (-20, 0, -R - T / 2 - 2.0), 270, run, WH, 4, "Mat_Trim")
    m.ramp("RingRamp_S", (20, 0, R + T / 2 + 2.0), 90, run, WH, 4, "Mat_Trim")
    m.ramp("RingRamp_E", (R + T / 2 + 2.0, 0, -20), 180, run, WH, 4, "Mat_Trim")
    m.ramp("RingRamp_W", (-R - T / 2 - 2.0, 0, 20), 0, run, WH, 4, "Mat_Trim")

    # --- Central dais with Toriel's tree.
    m.block("Dais", -9, 9, -9, 9, 0, 1.6, "Mat_Floor")
    for i, yaw in enumerate((0, 90, 180, 270)):
        ry = math.radians(yaw)
        bx, bz = math.sin(ry) * 13.5, math.cos(ry) * 13.5
        m.ramp("DaisRamp%d" % i, (bx, 0, bz), yaw, 4.5, 1.6, 6, "Mat_Floor")
    m.cyl("TreeTrunk", 1.3, 9.0, (0, 1.6 + 4.5, 0), "Mat_Bark")
    rng = random.Random(3)
    for i in range(9):
        a = i / 9 * math.tau
        m.d_sphere("Canopy", rng.uniform(2.6, 3.6), (math.cos(a) * 3.2, 11.0 + rng.uniform(-0.8, 1.2), math.sin(a) * 3.2),
                   "Mat_Canopy", squash=0.7)
    m.d_sphere("CanopyTop", 3.8, (0, 12.8, 0), "Mat_Canopy", squash=0.7)
    for i in range(5):
        a = i / 5 * math.tau + 0.3
        m.d_box("Branch", (0.5, 0.5, 4.5), (math.cos(a) * 2.0, 9.0, math.sin(a) * 2.0), "Mat_Bark",
                rot=(30, math.degrees(-a) + 90, 0))
    for i in range(16):
        a = rng.uniform(0, math.tau)
        d = rng.uniform(2.2, 8.0)
        m.d_box("FallenLeaf", (0.35, 0.03, 0.25), (math.cos(a) * d, 1.62, math.sin(a) * d), "Mat_Leaves",
                rot=(0, rng.uniform(0, 180), 0))
    m.d_cyl("LeafCarpet", 6.5, 0.06, (0, 1.63, 0), "Mat_Leaves")

    # --- Corner towers, bridged from the ring's corners.
    for sx in (-1, 1):
        for sz in (-1, 1):
            cx, cz = 40 * sx, 40 * sz
            enterable_building(m, "Tower", cx - 5, cx + 5, cz - 5, cz + 5, WH, "Mat_Trim", "Mat_Trim",
                               "Mat_Floor", door_side=(2 if sx < 0 else -2), door="Mat_Doorway",
                               floor_mat="Mat_Floor", accent="Mat_Window", light="Color(0.8, 0.55, 1, 1)")
            # bridge: ring corner (24.5,24.5) -> tower corner (35,35)
            bx, bz = 29.75 * sx, 29.75 * sz
            m.box("Bridge", (3.4, 0.8, 19.0), (bx, WH - 0.4, bz), "Mat_Floor",
                  rot=(0, 45 if sx * sz > 0 else -45, 0))
            m.box("Parapet", (10.4, 0.9, 0.5), (cx, WH + 0.45, cz + 4.95 * sz), "Mat_Wall")
            m.box("Parapet", (0.5, 0.9, 10.4), (cx + 4.95 * sx, WH + 0.45, cz), "Mat_Wall")
            m.pickup("candy", cx, cz, WH)
            m.pickup("candy", cx, cz)
            m.spawn(cx - 2, cz + 2)
            # jump pad from the floor beside the tower straight up on top
            m.pad((cx - 9 * sx, 0, cz), (cx, WH, cz - 1 * sz), apex=2.5)
            m.omni("TowerGlow", (cx, WH + 3, cz), "Color(0.8, 0.55, 1, 1)", 1.2, 14)

    # --- Jump pads inside the courtyard, up onto the ring.
    for i, (px, pz, tx, tz) in enumerate([(-15, -15, -R, -12), (15, 15, R, 12), (15, -15, 12, -R), (-15, 15, -12, R)]):
        m.pad((px, 0, pz), (tx, WH, tz), apex=2.0)

    # --- Outer cloister: pillars, cover slabs, leaf piles.
    pillar_ring = [(-34, -12), (-34, 12), (34, -12), (34, 12), (-12, -34), (12, -34), (-12, 34), (12, 34),
                   (-48, 0), (48, 0), (0, -48), (0, 48)]
    for x, z in pillar_ring:
        m.cyl("Pillar", 1.4, 8.0, (x, 4.0, z), "Mat_Pillar")
        m.d_box("PillarBase", (3.4, 0.6, 3.4), (x, 0.3, z), "Mat_Trim")
        m.d_box("PillarCap", (3.4, 0.6, 3.4), (x, 7.7, z), "Mat_Trim")
    covers = [(-30, -30, 4, 1.6, 1.2), (30, 30, 4, 1.6, 1.2), (-30, 30, 1.2, 1.6, 4), (30, -30, 1.2, 1.6, 4),
              (-44, -20, 1.2, 2.2, 6), (44, 20, 1.2, 2.2, 6), (-20, 44, 6, 2.2, 1.2), (20, -44, 6, 2.2, 1.2),
              (-6, -30, 5, 1.2, 1.2), (6, 30, 5, 1.2, 1.2), (30, -6, 1.2, 1.2, 5), (-30, 6, 1.2, 1.2, 5)]
    for x, z, w, h, d in covers:
        m.box("Cover", (w, h, d), (x, h / 2, z), "Mat_Wall")
    # courtyard cover
    for x, z, w, d in [(-15, 0, 1.2, 5), (15, 0, 1.2, 5), (0, -16, 5, 1.2), (0, 16, 5, 1.2)]:
        m.box("CourtCover", (w, 1.4, d), (x, 0.7, z), "Mat_Trim")

    piles = [(-40, -24, 2.4), (40, 24, 2.4), (-24, 40, 2.0), (24, -40, 2.0), (-48, 46, 3), (48, -46, 3),
             (-16, 9, 1.4), (16, -9, 1.4), (-9, -18, 1.3), (9, 18, 1.3), (46, 46, 2.6), (-46, -46, 2.6)]
    for x, z, r in piles:
        m.d_cyl("LeafPile", r, 0.3, (x, 0.15, z), "Mat_Leaves")
        m.d_cyl("LeafMound", r * 0.55, 0.5, (x, 0.25, z), "Mat_Leaves", top=r * 0.3)

    # Spike-tile strips and wall switches (the Ruins' puzzles).
    for x0 in range(-6, 7, 2):
        m.d_box("Spikes", (1.6, 0.08, 1.6), (x0, 0.04, -40), "Mat_Spikes")
        for k in (-0.4, 0.4):
            m.d_prism("Spike", (0.3, 0.35, 0.3), (x0 + k, 0.25, -40), "Mat_Spikes")
    for x, z, rot in [(-H + 0.1, -30, 90), (H - 0.1, 30, 90), (-30, -H + 0.1, 0), (30, H - 0.1, 0)]:
        m.d_box("Switch", (0.8, 1.0, 0.15), (x, 1.6, z), "Mat_Switch", rot=(0, rot, 0))

    # Toriel's house: a real interior behind the courtyard, with a second
    # floor and a roof deck, rather than a painted facade on the outer wall.
    enterable_building(m, "TorielHouse", -12, 12, -50, -34, 8.0, "Mat_Wall", "Mat_Trim",
                       "Mat_Floor", door_side=1, door="Mat_Doorway", floor_mat="Mat_Floor",
                       accent="Mat_Window", floors=2, floor_y=3.8, light="Color(1, 0.75, 0.45, 1)")
    m.d_box("HouseRug", (13, 0.05, 8), (0, 0.04, -42), "Mat_Canopy")
    m.box("HouseTable", (3.0, 0.9, 2.0), (-6, 0.45, -44), "Mat_Floor")
    m.box("HouseShelf", (4.0, 2.2, 0.7), (6, 1.1, -49), "Mat_Floor")
    m.box("HouseSofa", (3.2, 1.1, 1.2), (7, 0.55, -38), "Mat_Trim")
    m.pickup("pie", 0, -42)
    m.pickup("candy", 6, -46, 3.8)
    m.spawn(-6, -42)
    m.spawn(6, -46, 3.85)
    m.spawn(0, -42, 8.05)
    m.pad((0, 0, -19), (0, 8.0, -42), apex=2.5, color="Color(0.8, 0.55, 1, 1)")
    # Ivy on the outer walls.
    for i in range(40):
        side = i % 4
        along = rng.uniform(-50, 50)
        h = rng.uniform(4, 10)
        if side == 0:
            m.d_box("Ivy", (rng.choice([0.3, 0.5]), h, 0.1), (along, 14 - h / 2, -H + 0.1), "Mat_Ivy")
        elif side == 1:
            m.d_box("Ivy", (rng.choice([0.3, 0.5]), h, 0.1), (along, 14 - h / 2, H - 0.1), "Mat_Ivy")
        elif side == 2:
            m.d_box("Ivy", (0.1, h, rng.choice([0.3, 0.5])), (H - 0.1, 14 - h / 2, along), "Mat_Ivy")
        else:
            m.d_box("Ivy", (0.1, h, rng.choice([0.3, 0.5])), (-H + 0.1, 14 - h / 2, along), "Mat_Ivy")
    for i in range(14):
        a = i / 14 * math.tau
        m.d_cyl("Flower", 0.22, 0.08, (math.cos(a) * 7.5, 1.66, math.sin(a) * 7.5), "Mat_Flower")

    # Items: pie on the dais, nice cream mid-cloister, candy around.
    m.pickup("pie", 3.5, 3.5, 1.6)
    for x, z in [(-48, -48), (48, 48), (-48, 48), (48, -48)]:
        m.pickup("nice_cream", x, z)
    for x, z in [(-15, -6), (15, 6), (6, -15), (-6, 15), (0, -R), (0, R), (-34, 0), (34, 0)]:
        m.pickup("candy", x, z, WH if abs(z) == R else 0.0)

    for x, z in [(-46, -51), (46, 51), (-51, 46), (51, -46), (-50, -10), (50, 10), (18, -48), (-10, 50),
                 (-30, -18), (30, 18), (-18, 30), (18, -30), (-17, -4), (17, 4), (4, -17), (-4, 17)]:
        m.spawn(x, z)

    m.sun = ((-62, 30, 0), "Color(0.75, 0.65, 1, 1)", 0.6, True)
    m.spot("SunShaft", (0, 30, 0), (-90, 0, 0), "Color(1, 0.88, 0.55, 1)", 16.0, 40.0, 20.0)
    for x, z in [(-35, -35), (35, 35), (-35, 35), (35, -35), (0, -35), (0, 35), (-35, 0), (35, 0)]:
        m.omni("Torch", (x, 5, z), "Color(0.75, 0.5, 1, 1)", 1.5, 18)
    m.weather = "motes"
    m.weather_color = "Color(1, 0.7, 0.75, 1)"
    env = environment("Color(0.03, 0.012, 0.06, 1)", "Color(0.5, 0.38, 0.68, 1)", 0.8,
                      "Color(0.13, 0.07, 0.2, 1)", 0.008)
    return m, env


# ============================================================ SNOWDIN TOWN


def snowdin_building(m, name, x0, x1, z0, z1, h, wall, roof, door_side, windows=True, accent="Mat_Window"):
    """Solid house block with a pitched roof (decor) on a flat, walkable roof
    deck. door_side: +1 = door faces +Z (street to the north), -1 faces -Z."""
    m.block(name, x0, x1, z0, z1, 0, h, wall)
    w, d = x1 - x0, z1 - z0
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    # snow on the roof deck
    m.d_box(name + "_RoofSnow", (w + 0.4, 0.25, d + 0.4), (cx, h + 0.12, cz), "Mat_SnowCap")
    m.d_box(name + "_Eave", (w + 1.2, 0.4, d + 1.2), (cx, h - 0.2, cz), roof)
    face = z1 if door_side > 0 else z0
    m.d_box(name + "_Door", (2.2, 3.4, 0.2), (cx, 1.7, face + 0.1 * door_side), "Mat_Door")
    if windows:
        for wx in (cx - w / 3.2, cx + w / 3.2):
            m.d_box(name + "_Win", (1.8, 1.6, 0.2), (wx, h * 0.55, face + 0.1 * door_side), accent)
        m.omni(name + "_Glow", (cx, 2.5, face + 2.5 * door_side), "Color(1, 0.7, 0.4, 1)", 1.4, 9)


def pine(m, x, z, s=1.0, collide=True):
    if collide:
        m.cyl("PineTrunk", 0.45 * s, 3.0 * s, (x, 1.5 * s, z), "Mat_Bark", segments=8)
    else:
        m.d_cyl("PineTrunk", 0.45 * s, 3.0 * s, (x, 1.5 * s, z), "Mat_Bark", segments=8)
    for i, (r, y) in enumerate([(2.6, 3.4), (2.0, 5.2), (1.4, 6.8), (0.8, 8.1)]):
        m.d_cyl("PineTier", r * s, 2.2 * s, (x, y * s, z), "Mat_Pine", top=0.05, segments=8)
        m.d_cyl("PineSnow", r * s * 0.55, 0.5 * s, (x, (y + 0.7) * s, z), "Mat_SnowCap", top=0.05, segments=8)


def build_snowdin():
    """Snowdin's main street at night: shops and houses with walkable roofs,
    Grillby's you can walk into, the big gift tree in the plaza, a frozen pond
    to the west and the WELCOME banner to the east, all ringed by pine forest."""
    m = Map("snowdin", "Snowdin Town", "snowdin", (-72, -12, -48), (72, 18, 48))
    m.material("Mat_Snow", "Color(0.82, 0.86, 0.95, 1)", texture="snow.png", tiles=0.2)
    m.material("Mat_SnowCap", "Color(0.85, 0.89, 0.97, 1)")
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Logs", texture="logs.png", tiles=0.35)
    m.material("Mat_Roof", texture="roof.png", tiles=0.35)
    m.material("Mat_Brick", texture="brick.png", tiles=0.3)
    m.material("Mat_Ice", texture="ice.png", tiles=0.15, rough=0.1)
    m.material("Mat_Pine", texture="pine.png", tiles=0.4)
    m.material("Mat_Bark", "Color(0.28, 0.18, 0.1, 1)")
    m.material("Mat_Door", "Color(0.22, 0.13, 0.07, 1)")
    m.material("Mat_Window", "Color(1, 0.8, 0.45, 1)", emission="Color(1, 0.65, 0.3, 1)", energy=2.2)
    m.material("Mat_Fire", "Color(1, 0.55, 0.15, 1)", emission="Color(1, 0.45, 0.1, 1)", energy=3.0)
    m.material("Mat_Banner", "Color(0.9, 0.85, 0.7, 1)")
    m.material("Mat_BannerText", "Color(0.2, 0.25, 0.6, 1)")
    m.material("Mat_Gift", "Color(0.85, 0.15, 0.2, 1)")
    m.material("Mat_Gift2", "Color(0.2, 0.6, 0.3, 1)")
    m.material("Mat_Gift3", "Color(0.25, 0.4, 0.85, 1)")
    m.material("Mat_Lights", "Color(1, 0.9, 0.4, 1)", emission="Color(1, 0.85, 0.3, 1)", energy=3.0)
    m.material("Mat_Lamp", "Color(1, 0.85, 0.55, 1)", emission="Color(1, 0.75, 0.4, 1)", energy=3.0)
    m.material("Mat_Metal", "Color(0.3, 0.32, 0.38, 1)", rough=0.6)
    m.material("Mat_Snowman", "Color(0.97, 0.98, 1, 1)")
    m.material("Mat_Carrot", "Color(1, 0.5, 0.1, 1)")

    X, Z = 70, 46
    m.block("Ground", -X, X, -Z, Z, -1, 0, "Mat_Snow")
    # Forest edge: a tall snow bank wall all round, trees in front of it.
    for tag, (x0, x1, z0, z1) in {"N": (-X - 2, X + 2, -Z - 2, -Z), "S": (-X - 2, X + 2, Z, Z + 2),
                                  "E": (X, X + 2, -Z, Z), "W": (-X - 2, -X, -Z, Z)}.items():
        m.block("SnowBank_" + tag, x0, x1, z0, z1, 0, 9, "Mat_Snow")

    # ---- North side of Main Street (doors face +Z toward the road, z=-8..8)
    # Shop + Inn (one long log building), roof deck at 6.
    enterable_building(m, "ShopInn", -60, -34, -30, -14, 6.0, "Mat_Logs", "Mat_Roof", "Mat_Wood",
                       door_side=1, door="Mat_Door", floor_mat="Mat_Wood", accent="Mat_Window",
                       floors=2, floor_y=3.0, light="Color(1, 0.75, 0.45, 1)")
    m.d_box("ShopInn_RoofSnow", (26.4, 0.2, 16.4), (-47, 6.1, -22), "Mat_SnowCap")
    m.box("ShopCounter", (7.0, 1.1, 1.3), (-54, 0.55, -18.5), "Mat_Wood")
    m.box("ShopShelf", (9.0, 2.2, 0.8), (-54, 1.1, -28.8), "Mat_Wood")
    m.box("ShopShelf2", (0.8, 2.2, 5.0), (-59.0, 1.1, -22), "Mat_Wood")
    m.pickup("candy", -50, -26)
    m.pickup("nice_cream", -52, -20, 3.0)
    m.spawn(-56, -26)
    m.spawn(-52, -18, 3.05)
    m.ramp("ShopInnRamp", (-31.8, 0, -16.4), 0, 11.0, 6.0, 3.6, "Mat_Wood")  # climbs toward -Z
    m.block("ShopInnLanding", -34, -29.6, -30, -27.4, 0, 6.0, "Mat_Logs")

    # Grillby's: an enterable bar (walls + roof slab), roof deck at 6.
    gx0, gx1, gz0, gz1, gh = -12, 12, -32, -14, 6.0
    m.wall_x("Grillbys_Front", gz1 - 0.5, gx0, gx1, gh, 1.0, "Mat_Brick", gaps=[(-6, 3.2), (6, 3.2)], lintel=3.6)
    m.wall_x("Grillbys_Back", gz0 + 0.5, gx0, gx1, gh, 1.0, "Mat_Brick", gaps=[(0, 3.2)], lintel=3.6)
    m.wall_z("Grillbys_W", gx0 + 0.5, gz0 + 1, gz1 - 1, gh, 1.0, "Mat_Brick", gaps=[(-23, 3.2)], lintel=3.6)
    m.wall_z("Grillbys_E", gx1 - 0.5, gz0 + 1, gz1 - 1, gh, 1.0, "Mat_Brick")
    m.block("Grillbys_Roof", gx0, gx1, gz0, gz1, gh - 0.6, gh, "Mat_Roof")
    m.d_box("Grillbys_RoofSnow", (24.4, 0.25, 18.4), (0, gh + 0.12, -23), "Mat_SnowCap")
    m.block("Grillbys_Bar", -7, 7, -27.5, -26, 0, 1.2, "Mat_Wood")
    for bx in (-5, -2, 1, 4):
        m.d_cyl("BarStool", 0.35, 0.8, (bx, 0.4, -24.6), "Mat_Wood", segments=8)
    for tx, tz in [(-8, -19), (8, -19)]:
        m.box("Table", (2.0, 0.9, 2.0), (tx, 0.45, tz), "Mat_Wood")
    m.d_box("Grillby", (0.8, 2.0, 0.8), (0, 1.0, -29), "Mat_Fire")
    m.omni("GrillbyFire", (0, 2.4, -28.8), "Color(1, 0.55, 0.2, 1)", 3.0, 14)
    m.omni("GrillbysInside", (0, 4.5, -20), "Color(1, 0.75, 0.45, 1)", 1.6, 16)
    m.d_box("GrillbysSign", (8, 1.4, 0.3), (0, gh + 1.2, gz1 - 0.2), "Mat_Fire")
    m.ramp("GrillbysRamp", (gx1 + 2.0, 0, -14.5), 0, 11.0, gh, 3.6, "Mat_Wood")
    m.block("GrillbysLanding", gx1, gx1 + 4, -32, -25.5, 0, gh, "Mat_Brick")
    m.pickup("pie", 0, -21.5)

    # Library ("Librarby"), solid, roof deck at 7, reached by a ramp from the east.
    enterable_building(m, "Librarby", 30, 50, -30, -15, 7.0, "Mat_Wood", "Mat_Roof", "Mat_Wood",
                       door_side=1, door="Mat_Door", floor_mat="Mat_Wood", accent="Mat_Window",
                       floors=2, floor_y=3.6, light="Color(1, 0.8, 0.5, 1)")
    m.d_box("Librarby_RoofSnow", (20.4, 0.2, 15.4), (40, 7.1, -22.5), "Mat_SnowCap")
    for bx in (34, 42):
        m.box("Bookcase", (0.8, 2.5, 5.0), (bx, 1.25, -27.0), "Mat_Wood")
    m.box("ReadingTable", (4.0, 0.9, 2.0), (38, 0.45, -22), "Mat_Wood")
    m.pickup("candy", 46, -19)
    m.pickup("nice_cream", 44, -20, 3.6)
    m.spawn(44, -26)
    m.spawn(36, -20, 3.65)
    m.ramp("LibrarbyRamp", (54, 0, -15.0), 0, 12.0, 7.0, 3.6, "Mat_Wood")
    m.block("LibrarbyLanding", 50, 56, -30, -26.5, 0, 7.0, "Mat_Wood")

    # ---- South side (doors face -Z)
    # Sans & Papyrus's house: tall, two-tone, lights strung on the eaves.
    enterable_building(m, "SkeleHouse", -48, -26, 15, 31, 8.0, "Mat_Wood", "Mat_Roof", "Mat_Wood",
                       door_side=-1, door="Mat_Door", floor_mat="Mat_Wood", accent="Mat_Window",
                       floors=2, floor_y=4.0, light="Color(1, 0.8, 0.5, 1)")
    m.d_box("SkeleHouse_RoofSnow", (22.4, 0.2, 16.4), (-37, 8.1, 23), "Mat_SnowCap")
    for i in range(12):
        m.d_sphere("XmasLight", 0.18, (-47.5 + i * 1.95, 7.5, 14.6), "Mat_Lights")
    m.box("Sofa", (4.0, 1.1, 1.4), (-42, 0.55, 25), "Mat_Wood")
    m.box("KitchenCounter", (5.0, 1.0, 1.2), (-31, 0.5, 29), "Mat_Wood")
    m.box("Bed", (2.2, 1.0, 3.6), (-45, 0.5, 28), "Mat_Roof")
    m.box("Desk", (2.4, 0.9, 1.4), (-42, 0.45, 20), "Mat_Wood")
    m.pickup("pie", -37, 20)
    m.pickup("candy", -42, 28, 4.0)
    m.spawn(-44, 20)
    m.spawn(-32, 24, 4.05)
    m.ramp("SkeleRamp", (-24.2, 0, 14.5), 180, 14.0, 8.0, 3.6, "Mat_Wood")   # climbs toward +Z
    m.block("SkeleLanding", -26, -22, 28.5, 33, 0, 8.0, "Mat_Wood")
    # Papyrus's shed
    m.block("Shed", -18, -13, 16, 21, 0, 3.2, "Mat_Wood")
    m.d_prism("ShedRoof", (5.6, 1.4, 5.6), (-15.5, 3.9, 18.5), "Mat_Roof")
    m.d_box("ShedRoofSnow", (5.8, 0.15, 5.8), (-15.5, 3.25, 18.5), "Mat_SnowCap")

    # Plaza with the gift tree.
    m.cyl("XmasTrunk", 0.9, 4.0, (0, 2.0, 22), "Mat_Bark")
    for i, (r, y) in enumerate([(5.0, 4.5), (4.0, 7.2), (3.0, 9.6), (1.9, 11.8), (0.9, 13.6)]):
        m.d_cyl("XmasTier", r, 3.2, (0, y, 22), "Mat_Pine", top=0.2, segments=10)
    m.d_prism("XmasStar", (1.0, 1.1, 0.25), (0, 15.2, 22), "Mat_Lamp")
    rng = random.Random(9)
    for i in range(24):
        a = rng.uniform(0, math.tau)
        y = rng.uniform(3.5, 13)
        r = 5.0 * (1 - (y - 3.0) / 11.5) + 0.2
        m.d_sphere("Ornament", 0.22, (math.cos(a) * r, y, 22 + math.sin(a) * r), "Mat_Lights")
    gifts = [(-4, 18.5, 1.6, "Mat_Gift"), (3.5, 18, 1.2, "Mat_Gift2"), (5, 25, 1.4, "Mat_Gift3"),
             (-5, 26, 1.8, "Mat_Gift2"), (0, 16.8, 1.0, "Mat_Gift3")]
    for gx, gz, s, mat in gifts:
        m.box("Gift", (s, s, s), (gx, s / 2, gz), mat)
    m.omni("TreeGlow", (0, 6, 22), "Color(1, 0.85, 0.5, 1)", 2.5, 18)

    # Shop row south-east: two solid houses with a plank bridge between roofs.
    snowdin_building(m, "HouseSE1", 14, 30, 15, 30, 6.0, "Mat_Logs", "Mat_Roof", -1)
    snowdin_building(m, "HouseSE2", 38, 54, 15, 30, 6.0, "Mat_Wood", "Mat_Roof", -1)
    m.box("RoofBridge", (8.4, 0.5, 3.0), (34, 5.75, 22), "Mat_Wood")
    m.d_box("RopeL", (8.4, 0.08, 0.08), (34, 6.7, 20.6), "Mat_Bark")
    m.d_box("RopeR", (8.4, 0.08, 0.08), (34, 6.7, 23.4), "Mat_Bark")
    m.ramp("HouseSERamp", (55.9, 0, 14.5), 180, 11.0, 6.0, 3.6, "Mat_Wood")
    m.block("HouseSELanding", 54, 58, 25.5, 30, 0, 6.0, "Mat_Wood")
    m.pickup("nice_cream", 34, 22, 6.0)

    # ---- Main street furniture: lamp posts, mailboxes, snow drifts (low cover).
    for x in range(-56, 60, 14):
        for z in (-9.5, 9.5):
            m.cyl("LampPost", 0.15, 4.2, (x, 2.1, z), "Mat_Metal", segments=6)
            m.d_sphere("LampBulb", 0.35, (x, 4.4, z), "Mat_Lamp")
        m.omni("StreetLamp", (x, 4.0, 0), "Color(1, 0.8, 0.5, 1)", 1.4, 16)
    drifts = [(-44, 0, 3.0), (-18, 4, 2.4), (8, -3, 2.6), (26, 3, 2.2), (44, -2, 2.8), (-30, -4, 2.0),
              (60, 4, 2.4), (-62, -4, 2.0)]
    for x, z, r in drifts:
        m.cyl("SnowDrift", r, 1.3, (x, 0.65, z), "Mat_Snow", segments=10)
        m.d_sphere("DriftTop", r * 0.9, (x, 1.25, z), "Mat_SnowCap", squash=0.25)
    for mx, mz in [(-38, 12), (-34, 12)]:
        m.box("Mailbox", (0.8, 1.4, 0.8), (mx, 0.7, mz), "Mat_Metal")
    # Street clutter: a broken sled and stacked crates break the long sightline.
    m.box("Sled", (4.2, 0.8, 1.6), (0, 0.4, 0), "Mat_Wood")
    m.box("Crate", (2.2, 1.4, 2.2), (-22, 0.7, 4), "Mat_Wood")
    m.box("Crate", (1.6, 1.0, 1.6), (20, 0.5, -4), "Mat_Wood")
    m.box("Crate", (1.4, 2.2, 1.4), (26, 1.1, 5), "Mat_Wood")
    m.box("MarketStall", (5.0, 2.2, 2.0), (-6, 1.1, 5), "Mat_Logs")

    # Snowman (Papyrus would approve).
    m.cyl("SnowmanBase", 1.1, 1.8, (16, 0.9, -40), "Mat_Snowman")
    m.d_sphere("SnowmanMid", 0.9, (16, 2.4, -40), "Mat_Snowman")
    m.d_sphere("SnowmanHead", 0.6, (16, 3.6, -40), "Mat_Snowman")
    m.d_cyl("SnowmanNose", 0.12, 0.6, (16, 3.6, -40.6), "Mat_Carrot", top=0.0, rot=(90, 0, 0))

    # West: frozen pond with an ice island; East: the WELCOME TO SNOWDIN banner.
    m.d_cyl("Pond", 13, 0.06, (-56, 0.03, 0), "Mat_Ice", segments=24)
    m.cyl("PondRock", 2.0, 1.6, (-56, 0.8, 0), "Mat_Snow", segments=10)
    for bx in (-5, 5):
        m.box("BannerPost", (0.8, 9, 0.8), (62, 4.5, bx * 1.6), "Mat_Wood")
    m.d_box("Banner", (0.3, 2.2, 16.2), (62, 7.6, 0), "Mat_Banner")
    for i in range(7):
        m.d_box("BannerLetter", (0.35, 1.2, 1.1), (61.85, 7.6, -6 + i * 2.0), "Mat_BannerText")

    # Sentry stations at the forest edges (cover with a counter).
    for sx, sz in [(-60, -38), (60, 38), (60, -38), (-60, 38)]:
        m.box("SentryCounter", (4, 1.3, 1.2), (sx, 0.65, sz), "Mat_Wood")
        m.box("SentryPostL", (0.3, 3.2, 0.3), (sx - 1.8, 1.6, sz - 1.4), "Mat_Wood")
        m.box("SentryPostR", (0.3, 3.2, 0.3), (sx + 1.8, 1.6, sz - 1.4), "Mat_Wood")
        m.d_box("SentryRoof", (4.6, 0.3, 3.4), (sx, 3.3, sz - 0.6), "Mat_Roof")
        m.d_box("SentrySnow", (4.7, 0.2, 3.5), (sx, 3.5, sz - 0.6), "Mat_SnowCap")

    # Pines: along the back of the map and in the gaps between buildings.
    trees = [(-66, -42), (-50, -40), (-40, -42), (-26, -40), (-20, -38), (24, -40), (34, -42), (46, -40),
             (64, -42), (-66, 42), (-54, 40), (-12, 40), (-4, 42), (8, 40), (20, 40), (44, 42), (58, 42),
             (66, -20), (66, 20), (-66, -22), (-66, 22), (-24, -26), (22, -24), (-56, 22), (8, 30)]
    for x, z in trees:
        pine(m, x, z, rng.uniform(0.9, 1.25))

    # Jump pads: street up to rooftops and back across.
    m.pad((-47, 0, -10.5), (-47, 6.0, -22), apex=2.0)
    m.pad((40, 0, -11), (40, 7.0, -22), apex=2.0)
    m.pad((-37, 0, 11), (-37, 8.0, 23), apex=2.0)
    m.pad((22, 0, 11), (22, 6.0, 22), apex=2.0)
    m.pad((-62, 0, -10), (-56, 1.6, 0), apex=3.5, color="Color(0.5, 0.85, 1, 1)")

    # Items.
    for x, z in [(-50, 0), (-20, -6), (20, 6), (50, 0), (7, 10), (-7, -10), (-60, 30), (60, -30)]:
        m.pickup("candy", x, z)
    m.pickup("candy", -47, -22, 6.0)
    m.pickup("candy", -37, 23, 8.0)
    m.pickup("nice_cream", 40, -22, 7.0)
    m.pickup("nice_cream", -56, 0, 1.6)

    for x, z in [(-64, -6), (64, 6), (-50, -36), (50, 36), (-30, 38), (30, -38), (0, -38), (0, 38),
                 (-14, -4), (14, 4), (-40, 6), (40, -6), (64, -30), (-64, 30), (-3, -19), (12, 24)]:
        m.spawn(x, z)

    m.sun = ((-50, -35, 0), "Color(0.6, 0.7, 1, 1)", 0.3, True)
    m.weather = "snow"
    m.weather_color = "Color(1, 1, 1, 0.9)"
    env = environment("Color(0.03, 0.04, 0.1, 1)", "Color(0.45, 0.52, 0.8, 1)", 0.5,
                      "Color(0.12, 0.15, 0.28, 1)", 0.008, glow=0.8)
    return m, env


# ============================================================== WATERFALL


def build_waterfall():
    """A dark-blue cavern split by a river channel you can drop into, crossed
    by three boardwalks. The west bank climbs in rock shelves to Undyne's
    lookout beside a roaring waterfall; the east bank is a field of tall
    grass, echo flowers and glowing mushrooms around Napstablook's houses."""
    m = Map("waterfall", "Waterfall", "waterfall", (-62, -14, -56), (62, 20, 56))
    m.material("Mat_Rock", texture="rock.png", tiles=0.25)
    m.material("Mat_Cliff", texture="cliff.png", tiles=0.2)
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Grass", texture="grass.png", tiles=0.5)
    m.material("Mat_Water", "Color(0.15, 0.45, 0.85, 0.55)", emission="Color(0.05, 0.25, 0.6, 1)", energy=0.8,
               alpha=True, rough=0.05)
    m.material("Mat_Falls", "Color(0.55, 0.8, 1, 0.65)", emission="Color(0.3, 0.6, 1, 1)", energy=1.4, alpha=True)
    m.material("Mat_Crystal", "Color(0.6, 0.85, 1, 1)", emission="Color(0.45, 0.75, 1, 1)", energy=3.5)
    m.material("Mat_Echo", "Color(0.45, 0.85, 1, 1)", emission="Color(0.3, 0.75, 1, 1)", energy=2.6)
    m.material("Mat_Stem", "Color(0.12, 0.35, 0.45, 1)")
    m.material("Mat_Mushroom", "Color(0.55, 0.95, 0.85, 1)", emission="Color(0.35, 0.9, 0.75, 1)", energy=2.0)
    m.material("Mat_Ghost", "Color(0.65, 0.68, 0.85, 1)")
    m.material("Mat_Dark", "Color(0.02, 0.02, 0.05, 1)", unshaded=True)
    m.material("Mat_Lantern", "Color(1, 0.75, 0.45, 1)", emission="Color(1, 0.6, 0.3, 1)", energy=2.2)

    X, Z = 60, 54
    CH = 6.0          # river channel half width
    D = 2.0           # channel depth
    # Banks (top at 0) and channel floor (top at -D).
    m.block("WestBank", -X, -CH, -Z, Z, -D - 1, 0, "Mat_Floor")
    m.block("EastBank", CH, X, -Z, Z, -D - 1, 0, "Mat_Floor")
    m.block("Channel", -CH, CH, -Z, Z, -D - 1, -D, "Mat_Rock")
    m.d_box("Water", (CH * 2, 0.1, Z * 2), (0, -D + 1.2, 0), "Mat_Water")
    # Channel exits: ramps out of the water at both ends.
    for sx in (-1, 1):
        # step ramps up from the channel floor onto each bank, near the middle
        m.ramp("ChannelExit", (sx * (CH - 3.2), -D, 14 * sx), 90 if sx < 0 else 270, 3.2, D, 3.0, "Mat_Rock")
        m.ramp("ChannelExit", (sx * (CH - 3.2), -D, -40 * sx), 90 if sx < 0 else 270, 3.2, D, 3.0, "Mat_Rock")
    for tag, (x0, x1, z0, z1) in {"N": (-X - 2, X + 2, -Z - 2, -Z), "S": (-X - 2, X + 2, Z, Z + 2),
                                  "E": (X, X + 2, -Z, Z), "W": (-X - 2, -X, -Z, Z)}.items():
        m.block("CaveWall_" + tag, x0, x1, z0, z1, -D - 1, 16, "Mat_Cliff")

    # Boardwalk bridges over the channel at z = -32, 0, 32.
    for z in (-32, 0, 32):
        m.box("Boardwalk", (CH * 2 + 1.0, 0.4, 4.0), (0, -0.2, z), "Mat_Wood")
        for x in (-CH + 0.5, CH - 0.5):
            for dz in (-1.8, 1.8):
                m.d_cyl("BridgePost", 0.15, 3.0, (x, -1.0, z + dz), "Mat_Wood", segments=6)
        m.d_box("RailN", (CH * 2 + 1, 0.12, 0.12), (0, 0.9, z - 1.9), "Mat_Wood")
        m.d_box("RailS", (CH * 2 + 1, 0.12, 0.12), (0, 0.9, z + 1.9), "Mat_Wood")
        m.omni("BridgeLantern", (0, 2.2, z), "Color(1, 0.7, 0.4, 1)", 1.2, 10)
        m.d_sphere("Lantern", 0.3, (0, 2.0, z), "Mat_Lantern")

    # ---- West bank: rock shelves climbing to the lookout.
    m.block("ShelfLow", -X, -32, -Z, -10, 0, 3.0, "Mat_Rock")           # north-west shelf at 3
    m.ramp("ShelfLowRamp", (-24, 0, -18), 90, 8.0, 3.0, 4.5, "Mat_Rock")  # climbs toward -X
    m.ramp("ShelfLowRamp2", (-44, 0, -2), 0, 8.0, 3.0, 4.5, "Mat_Rock")   # climbs toward -Z
    m.block("ShelfHigh", -X, -42, -Z, -30, 3.0, 7.0, "Mat_Rock")         # on top, at 7
    m.ramp("ShelfHighRamp", (-35, 3.0, -38), 90, 7.0, 4.0, 4.0, "Mat_Rock")
    # Undyne's lookout: a spur at 11 over the south-west.
    m.block("Lookout", -X, -44, 30, Z, 0, 11.0, "Mat_Cliff")
    m.block("LookoutStep", -44, -36, 38, Z, 0, 5.5, "Mat_Rock")
    # A watch room on top of the lookout: an interior high spot with a door
    # back onto the open deck.
    m.wall_x("WatchRoom_N", 36, -58, -46, 4.0, 0.8, "Mat_Wood", y0=11.0)
    m.wall_x("WatchRoom_S", 48, -58, -46, 4.0, 0.8, "Mat_Wood", y0=11.0)
    m.wall_z("WatchRoom_W", -58, 36, 48, 4.0, 0.8, "Mat_Wood", y0=11.0)
    m.wall_z("WatchRoom_E", -46, 36, 48, 4.0, 0.8, "Mat_Wood", gaps=[(42, 3.0)], y0=11.0, lintel=2.8)
    m.block("WatchRoom_Roof", -58.2, -45.8, 35.8, 48.2, 14.55, 15.0, "Mat_Rock")
    m.box("WatchDesk", (2.6, 0.9, 1.4), (-55, 11.45, 39), "Mat_Wood")
    m.pickup("nice_cream", -52, 44, 11.0)
    m.spawn(-52, 40, 11.05)
    m.omni("WatchGlow", (-52, 13.2, 42), "Color(0.5, 0.8, 1, 1)", 1.4, 9)
    # first flight: ground -> the step (5.5), climbing toward -X
    m.ramp("LookoutRamp1", (-26, 0, 46), 90, 10.0, 5.5, 4.0, "Mat_Rock")
    # second flight on top of the step, hugging the cliff face and climbing
    # toward -Z; at its top you step west onto the lookout (11).
    m.ramp("LookoutRamp2", (-42, 5.5, 51), 0, 10.0, 5.5, 4.0, "Mat_Rock")
    m.pickup("pie", -52, 44, 11.0)
    m.d_cyl("UndyneSpear", 0.12, 6.0, (-48, 14, 34), "Mat_Echo", rot=(0, 0, 20), segments=6)
    m.d_prism("UndyneSpearTip", (0.6, 1.0, 0.2), (-49.0, 17.0, 34), "Mat_Echo", rot=(0, 0, 20))

    # The waterfall itself: a curtain down the west wall into a plunge pool.
    m.d_box("Falls", (0.6, 18, 16), (-X + 0.5, 7, 4), "Mat_Falls")
    m.d_box("FallsMist", (6, 0.6, 18), (-X + 3, 0.3, 4), "Mat_Falls")
    m.omni("FallsGlow", (-X + 6, 4, 4), "Color(0.4, 0.7, 1, 1)", 2.5, 22)

    # West bank cover: boulders and crystal clusters.
    for x, z, r, h in [(-20, 8, 1.8, 2.4), (-14, 26, 1.4, 2.0), (-28, 18, 2.2, 3.0), (-50, 14, 1.6, 2.2),
                       (-18, -34, 2.0, 2.6), (-26, -48, 1.6, 2.0)]:
        m.cyl("Boulder", r, h, (x, h / 2, z), "Mat_Rock", segments=7)
    for x, z in [(-12, -6), (-36, 6), (-22, 42), (-30, 22)]:
        for k in range(3):
            m.d_box("CrystalCluster", (0.6, 1.8 - k * 0.4, 0.6), (x + k * 0.5, 0.9, z + (k % 2) * 0.4),
                    "Mat_Crystal", rot=(15 * (k - 1), k * 30, 10))
        m.omni("CrystalGlow", (x, 1.5, z), "Color(0.45, 0.75, 1, 1)", 1.2, 8)

    # ---- East bank: Napstablook's houses, a grass maze, mushrooms.
    enterable_building(m, "BlookHouse", 34, 46, -44, -32, 5.0, "Mat_Wood", "Mat_Rock", "Mat_Wood",
                       door_side=1, door="Mat_Dark", floor_mat="Mat_Wood", accent="Mat_Echo",
                       windows=False, light="Color(0.6, 0.7, 1, 1)")
    m.d_box("BlookRug", (6, 0.04, 6), (40, 0.04, -38), "Mat_Echo")
    m.box("BlookTable", (3.0, 0.9, 2.0), (38, 0.45, -41), "Mat_Wood")
    m.box("BlookBed", (2.0, 0.8, 3.0), (44, 0.4, -40), "Mat_Wood")
    enterable_building(m, "BlookHouse2", 48, 58, -44, -34, 5.0, "Mat_Wood", "Mat_Rock", "Mat_Wood",
                       door_side=1, door="Mat_Dark", floor_mat="Mat_Wood", accent="Mat_Echo",
                       windows=False, light="Color(0.6, 0.7, 1, 1)")
    m.box("BlookShelf", (0.7, 2.0, 4.0), (57, 1.0, -39), "Mat_Wood")
    m.ramp("BlookRamp", (40, 0, -24), 0, 8.0, 5.0, 3.6, "Mat_Wood")
    m.box("BlookBridge", (2.4, 0.4, 4.0), (47, 4.8, -39), "Mat_Wood")
    m.pickup("nice_cream", 40, -38, 5.0)
    m.pickup("candy", 53, -39, 5.0)
    m.pickup("candy", 40, -38)
    m.pickup("nice_cream", 53, -39)
    m.spawn(37, -38)
    m.spawn(51, -40)
    m.spawn(40, -38, 5.05)
    m.spawn(53, -39, 5.05)

    # Tall-grass maze: low hedges you can see over but must walk around.
    hedges = [(14, -14, 10, 1.2), (24, -6, 1.2, 10), (14, 6, 10, 1.2), (34, 14, 1.2, 6), (20, 24, 12, 1.2),
              (44, -6, 1.2, 10), (28, 38, 1.2, 10)]
    for x, z, w, d in hedges:
        m.box("Hedge", (w, 1.8, d), (x, 0.9, z), "Mat_Grass")
    rng = random.Random(21)
    for i in range(70):
        x, z = rng.uniform(10, 56), rng.uniform(-24, 46)
        m.d_box("Seagrass", (0.12, rng.uniform(1.2, 2.6), 0.12), (x, 0.9, z), "Mat_Grass",
                rot=(rng.uniform(-12, 12), rng.uniform(0, 90), rng.uniform(-12, 12)))
    # Echo flowers.
    for i, (x, z) in enumerate([(12, -24), (30, 0), (52, 8), (18, 44), (40, 30), (-16, -20), (-30, 34), (8, 18)]):
        m.d_cyl("EchoStem", 0.06, 1.1, (x, 0.55, z), "Mat_Stem", segments=5)
        for k in range(4):
            a = k / 4 * math.tau
            m.d_box("EchoPetal", (0.5, 0.06, 0.2), (x + math.cos(a) * 0.22, 1.12, z + math.sin(a) * 0.22),
                    "Mat_Echo", rot=(0, math.degrees(-a), 25))
        m.omni("EchoGlow", (x, 1.3, z), "Color(0.35, 0.8, 1, 1)", 0.9, 6)
    # Glowing mushroom lamps (solid stalks).
    for x, z in [(16, -40), (26, 18), (54, 34), (10, 30), (-10, 30), (-14, -44)]:
        m.cyl("MushroomStalk", 0.35, 2.2, (x, 1.1, z), "Mat_Stem", segments=8)
        m.d_sphere("MushroomCap", 1.1, (x, 2.4, z), "Mat_Mushroom", squash=0.45)
        m.omni("MushroomGlow", (x, 2.0, z), "Color(0.4, 1, 0.85, 1)", 1.3, 9)

    # East high ground: a broad rock table at 4 with ramps both ends.
    m.block("EastTable", 46, X, 2, 18, 0, 4.0, "Mat_Rock")
    m.ramp("EastTableRamp", (38.5, 0, 10), 270, 7.5, 4.0, 4.0, "Mat_Rock")
    m.pickup("candy", 54, 10, 4.0)

    # Crystal Chapel: a two-storey interior hall cut into the east bank, with
    # a roof deck and a lower ceiling so it reads as a cave, not a field.
    enterable_building(m, "CrystalChapel", 30, 50, 22, 40, 8.0, "Mat_Cliff", "Mat_Rock", "Mat_Floor",
                       door_side=-2, door="Mat_Dark", floor_mat="Mat_Floor", accent="Mat_Crystal",
                       floors=2, floor_y=3.8, light="Color(0.45, 0.8, 1, 1)")
    for cx, cz in [(34, 25), (46, 25), (34, 37), (46, 37)]:
        m.cyl("ChapelCrystal", 0.8, 2.6, (cx, 1.3, cz), "Mat_Crystal", segments=6)
        m.omni("ChapelGlow", (cx, 2.0, cz), "Color(0.45, 0.8, 1, 1)", 1.0, 7)
    m.box("ChapelAltar", (3.0, 1.2, 2.0), (40, 0.6, 36), "Mat_Rock")
    m.pickup("pie", 36, 36)
    m.pickup("candy", 44, 26, 3.8)
    m.spawn(34, 30)
    m.spawn(34, 34)
    m.spawn(40, 26, 3.85)
    m.pad((56, 0, 32), (40, 8.0, 32), apex=2.5, color="Color(0.4, 0.85, 1, 1)")
    m.block("CaveOverhangE", 28, 58, 20, 44, 12.0, 13.0, "Mat_Cliff")
    for sx, sz in [(32, 24), (44, 38), (36, 42)]:
        m.d_prism("Stalactite", (0.8, 2.2, 0.8), (sx, 11.0, sz), "Mat_Rock", rot=(180, 0, 0))

    # Ceiling of crystals: stars in the dark far overhead.
    for i in range(110):
        x, z = rng.uniform(-X, X), rng.uniform(-Z, Z)
        m.d_sphere("CeilingCrystal", rng.uniform(0.08, 0.2), (x, rng.uniform(20, 30), z), "Mat_Crystal")
    m.d_box("Ceiling", (X * 2 + 6, 1, Z * 2 + 6), (0, 32, 0), "Mat_Dark")

    # Jump pads.
    m.pad((-12, 0, -24), (-48, 7.0, -40), apex=3.0, color="Color(0.4, 0.85, 1, 1)")
    m.pad((-30, 0, 30), (-52, 11.0, 40), apex=2.0, color="Color(0.4, 0.85, 1, 1)")
    m.pad((12, 0, -44), (-12, 0, -46), apex=4.0, color="Color(0.4, 0.85, 1, 1)")
    m.pad((36, 0, 4), (52, 4.0, 10), apex=2.0, color="Color(0.4, 0.85, 1, 1)")

    for x, z in [(-20, 0), (20, 0), (-14, 40), (14, -40), (-8, -46), (8, 46)]:
        m.pickup("candy", x, z)
    m.pickup("candy", -40, -42, 3.0)      # on the low shelf
    m.pickup("candy", 0, 16, -D)          # down in the river
    m.pickup("nice_cream", -46, -20, 3.0)

    for x, z in [(-52, -2), (52, -2), (-24, 48), (24, 48), (-24, -50), (24, -50), (-10, 12), (10, -12),
                 (-46, 20), (46, 20), (30, -18), (-28, -24), (16, 34), (-14, -36), (52, -48), (-52, 26)]:
        m.spawn(x, z)

    m.sun = ((-70, 20, 0), "Color(0.45, 0.6, 1, 1)", 0.35, True)
    m.weather = "motes"
    m.weather_color = "Color(0.55, 0.85, 1, 1)"
    env = environment("Color(0.01, 0.015, 0.05, 1)", "Color(0.32, 0.45, 0.85, 1)", 0.85,
                      "Color(0.05, 0.1, 0.25, 1)", 0.01, glow=0.9)
    return m, env


# ================================================================ NEW HOME


def grey_house(m, name, x0, x1, z0, z1, h, door_side):
    m.block(name, x0, x1, z0, z1, 0, h, "Mat_Stone")
    w, d = x1 - x0, z1 - z0
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    m.d_box(name + "_Eave", (w + 1.0, 0.35, d + 1.0), (cx, h - 0.15, cz), "Mat_Roof")
    face = z1 if door_side > 0 else z0
    m.d_box(name + "_Door", (2.0, 3.2, 0.2), (cx, 1.6, face + 0.1 * door_side), "Mat_Dark")
    for wx in (cx - w / 3.5, cx + w / 3.5):
        m.d_box(name + "_Win", (1.6, 1.6, 0.2), (wx, h * 0.55, face + 0.1 * door_side), "Mat_Window")


def dead_tree(m, x, z, s=1.0):
    m.cyl("DeadTrunk", 0.4 * s, 5.0 * s, (x, 2.5 * s, z), "Mat_Trunk", segments=7)
    for k, (yaw, pitch, ln) in enumerate([(20, 40, 2.4), (140, 50, 2.0), (250, 35, 2.6), (320, 60, 1.6)]):
        ry = math.radians(yaw)
        m.d_box("DeadBranch", (0.18 * s, 0.18 * s, ln * s),
                (x + math.sin(ry) * 0.8 * s, (4.0 + k * 0.4) * s, z + math.cos(ry) * 0.8 * s),
                "Mat_Trunk", rot=(-pitch, yaw, 0))


def build_new_home():
    """The grey capital. Asgore's house sits in the middle and you can run
    through it and over its roof; to the north the throne-room garden of
    golden flowers glows under the Barrier; to the south a grey street of
    houses with walkable roofs; courtyards of dead trees east and west."""
    m = Map("new_home", "New Home", "newhome", (-66, -12, -58), (66, 18, 58))
    m.material("Mat_Stone", texture="stone.png", tiles=0.3)
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Street", texture="street.png", tiles=0.25)
    m.material("Mat_Roof", texture="roof.png", tiles=0.35)
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Trunk", "Color(0.3, 0.3, 0.32, 1)")
    m.material("Mat_Dark", "Color(0.04, 0.04, 0.05, 1)", unshaded=True)
    m.material("Mat_Window", "Color(0.85, 0.85, 0.8, 1)", emission="Color(0.75, 0.75, 0.7, 1)", energy=1.4)
    m.material("Mat_Flower", "Color(1, 0.85, 0.2, 1)", emission="Color(1, 0.8, 0.1, 1)", energy=1.6)
    m.material("Mat_Leaf", "Color(0.25, 0.5, 0.2, 1)")
    m.material("Mat_Barrier", "Color(1, 1, 1, 0.85)", emission="Color(1, 1, 1, 1)", energy=4.0, alpha=True,
               unshaded=True)
    m.material("Mat_Throne", "Color(0.55, 0.15, 0.6, 1)")
    m.material("Mat_Gold", "Color(0.9, 0.75, 0.3, 1)", rough=0.4)
    m.material("Mat_Coffin", "Color(0.35, 0.3, 0.28, 1)")

    X, Z = 64, 56
    m.block("Ground", -X, X, -Z, Z, -1, 0, "Mat_Street")
    for tag, (x0, x1, z0, z1) in {"N": (-X - 2, X + 2, -Z - 2, -Z), "S": (-X - 2, X + 2, Z, Z + 2),
                                  "E": (X, X + 2, -Z, Z), "W": (-X - 2, -X, -Z, Z)}.items():
        m.block("CityWall_" + tag, x0, x1, z0, z1, 0, 14, "Mat_Stone")

    # ---- Asgore's house (enterable): 28 x 18, walls 1 thick, roof slab at 6.
    hx0, hx1, hz0, hz1, hh = -14, 14, -9, 9, 6.0
    door = [(0, 3.4)]
    m.wall_x("House_S", hz1 - 0.5, hx0, hx1, hh, 1.0, "Mat_Stone", gaps=[(-8, 3.4), (8, 3.4)], lintel=3.8)
    m.wall_x("House_N", hz0 + 0.5, hx0, hx1, hh, 1.0, "Mat_Stone", gaps=door, lintel=3.8)
    m.wall_z("House_W", hx0 + 0.5, hz0 + 1, hz1 - 1, hh, 1.0, "Mat_Stone", gaps=door, lintel=3.8)
    m.wall_z("House_E", hx1 - 0.5, hz0 + 1, hz1 - 1, hh, 1.0, "Mat_Stone", gaps=door, lintel=3.8)
    # interior: a hallway wall with two doorways splitting it in half
    m.wall_x("House_Hall", 0, hx0 + 1, hx1 - 1, 4.6, 0.6, "Mat_Stone", gaps=[(-6, 3.0), (6, 3.0)])
    m.wall_z("House_Mid", 0, hz0 + 1, -0.3, 2.7, 0.6, "Mat_Stone", gaps=[(-5, 2.6)])
    m.block("House_Roof", hx0, hx1, hz0, hz1, hh - 0.6, hh, "Mat_Roof")
    # Mezzanine over the north half, reached by an internal ramp through the
    # hall doorway. This gives the house a real upper floor to fight on.
    m.block("House_Mezz", -13, 13, -8, -1, 2.7, 3.0, "Mat_Wood")
    m.ramp("House_MezzRamp", (6, 0, 6), 0, 7.0, 3.0, 3.0, "Mat_Wood")
    for rx0, rx1 in [(-13, 4), (8, 13)]:
        m.d_box("MezzRail", (rx1 - rx0, 0.12, 0.12), ((rx0 + rx1) / 2, 3.8, -1), "Mat_Wood")
    m.box("MezzTable", (2.4, 0.9, 1.4), (-6, 3.45, -5), "Mat_Wood")
    m.box("MezzShelf", (4.0, 2.0, 0.6), (8, 4.0, -8.3), "Mat_Wood")
    m.pickup("candy", -9, -4, 3.0)
    m.spawn(-8, -4, 3.05)
    m.d_box("House_Floor", (26, 0.05, 16), (0, 0.03, 0), "Mat_Wood")
    m.box("Table", (3.0, 0.9, 1.8), (-7, 0.45, -4.5), "Mat_Wood")
    m.box("Bookcase", (4.0, 2.4, 0.8), (8, 1.2, -7.6), "Mat_Wood")
    m.box("Coffin", (1.2, 0.9, 2.6), (-9, 0.45, 5), "Mat_Coffin")
    m.box("Coffin", (1.2, 0.9, 2.6), (-6, 0.45, 5), "Mat_Coffin")
    m.omni("HouseLightA", (-6, 4, -4), "Color(1, 1, 0.95, 1)", 1.2, 12)
    m.omni("HouseLightB", (6, 4, 4), "Color(1, 1, 0.95, 1)", 1.2, 12)
    m.ramp("HouseRamp", (hx1 + 2.0, 0, 19.0), 0, 10.0, hh, 3.6, "Mat_Stone")
    m.block("HouseRampLanding", hx1, hx1 + 4, 5, 9, 0, hh, "Mat_Stone")
    m.pickup("pie", 4, -4.5)
    m.pickup("candy", 0, 0, hh)

    # ---- Throne room garden (north): walled, golden flowers, the throne.
    tz0, tz1 = -54, -24
    m.wall_x("Garden_S", tz1, -30, 30, 7, 1.2, "Mat_Stone", gaps=[(-14, 5), (14, 5), (0, 6)], lintel=5.0)
    m.wall_z("Garden_W", -30, -Z, tz1, 7, 1.2, "Mat_Stone", gaps=[(-40, 5)], lintel=5.0)
    m.wall_z("Garden_E", 30, -Z, tz1, 7, 1.2, "Mat_Stone", gaps=[(-40, 5)], lintel=5.0)
    m.block("ThroneDais", -5, 5, -52, -46, 0, 1.0, "Mat_Floor")
    m.box("Throne", (2.6, 3.6, 1.4), (0, 1 + 1.8, -49.5), "Mat_Throne")
    m.box("Throne2", (2.0, 2.4, 1.2), (-4, 1 + 1.2, -49.5), "Mat_Throne")   # Toriel's chair, covered
    m.d_box("ThroneSheet", (2.2, 2.6, 1.4), (-4, 1 + 1.3, -49.5), "Mat_Window")
    m.d_box("Barrier", (40, 12, 0.3), (0, 8, -Z + 0.4), "Mat_Barrier")
    m.omni("BarrierGlow", (0, 6, -Z + 4), "Color(1, 1, 1, 1)", 3.0, 30)
    rng = random.Random(41)
    for i in range(160):
        x, z = rng.uniform(-28, 28), rng.uniform(-52, -26)
        if abs(x) < 6 and z < -45:
            continue
        m.d_cyl("GoldFlower", 0.18, 0.08, (x, 0.35, z), "Mat_Flower", segments=6)
        m.d_box("FlowerStem", (0.05, 0.35, 0.05), (x, 0.17, z), "Mat_Leaf")
    for x, z in [(-18, -36), (18, -36), (-10, -44), (10, -44)]:
        m.cyl("GardenPillar", 1.0, 7.0, (x, 3.5, z), "Mat_Stone", segments=10)
    m.pickup("nice_cream", -22, -48)
    m.pickup("nice_cream", 22, -48)

    # Garden wall-top walkway: the south garden wall is 1.2 thick at 7, so add
    # a proper 3 m deck on its top reachable from both sides by ramps.
    m.block("GardenDeck_W", -30, -16.5, tz1 - 1.5, tz1 + 1.5, 6.4, 7.0, "Mat_Floor")
    m.block("GardenDeck_E", 16.5, 30, tz1 - 1.5, tz1 + 1.5, 6.4, 7.0, "Mat_Floor")
    m.ramp("GardenDeckRampW", (-42.0, 0, tz1), 270, 12.0, 7.0, 3.0, "Mat_Stone")
    m.ramp("GardenDeckRampE", (42.0, 0, tz1), 90, 12.0, 7.0, 3.0, "Mat_Stone")
    m.pickup("candy", -24, tz1, 7.0)
    m.pickup("candy", 24, tz1, 7.0)

    # ---- South street: grey houses with roofs to fight over.
    for i, x0 in enumerate([-58, -36, 18, 40]):
        if i in (0, 3):
            enterable_building(m, "StreetHouse%d" % i, x0, x0 + 18, 32, 50, 6.0,
                               "Mat_Stone", "Mat_Roof", "Mat_Stone", door_side=-1, door="Mat_Dark",
                               floor_mat="Mat_Wood", accent="Mat_Window", floors=2, floor_y=3.0,
                               light="Color(0.95, 0.95, 0.9, 1)")
            m.box("HouseTable", (3.0, 0.9, 1.6), (x0 + 4, 0.45, 41), "Mat_Wood")
            m.box("HouseBed", (2.2, 0.9, 3.4), (x0 + 13, 0.45, 45), "Mat_Wood")
            m.pickup("candy", x0 + 4, 43, 3.0)
            m.spawn(x0 + 4, 36)
            m.spawn(x0 + 13, 42, 3.05)
        else:
            grey_house(m, "StreetHouse%d" % i, x0, x0 + 18, 32, 50, 6.0, -1)
    m.box("StreetBridgeW", (4.4, 0.5, 3.0), (-38.2, 5.75, 41), "Mat_Wood")
    m.box("StreetBridgeE", (4.4, 0.5, 3.0), (38.2, 5.75, 41), "Mat_Wood")
    m.ramp("StreetRampW", (-16.0, 0, 30.0), 180, 10.0, 6.0, 3.6, "Mat_Stone")
    m.block("StreetLandingW", -18, -14, 40, 44, 0, 6.0, "Mat_Stone")
    m.ramp("StreetRampE", (16.0, 0, 30.0), 180, 10.0, 6.0, 3.6, "Mat_Stone")
    m.block("StreetLandingE", 14, 18, 40, 44, 0, 6.0, "Mat_Stone")
    m.pickup("nice_cream", -27, 41, 6.0)
    m.pickup("nice_cream", 27, 41, 6.0)
    m.pickup("candy", 49, 41, 6.0)
    m.pickup("candy", -49, 41, 6.0)
    # street lamps + benches
    for x in range(-50, 51, 20):
        m.cyl("StreetLamp", 0.15, 4.0, (x, 2.0, 24), "Mat_Trunk", segments=6)
        m.d_sphere("LampGlobe", 0.35, (x, 4.2, 24), "Mat_Window")
        m.omni("StreetLampLight", (x, 4.0, 24), "Color(0.95, 0.95, 0.9, 1)", 1.2, 14)
    for x, z in [(-30, 26), (30, 26), (-8, 28), (8, 28)]:
        m.box("Bench", (3.0, 0.9, 1.0), (x, 0.45, z), "Mat_Wood")
    for x, z in [(-4, 22), (4, 22)]:
        m.box("MarketStall", (3.0, 2.0, 2.0), (x, 1.0, z), "Mat_Wood")
    for x, z in [(-20, 26), (20, 26)]:
        m.box("Rubble", (2.4, 1.0, 1.8), (x, 0.5, z), "Mat_Stone")

    # ---- Archive: a two-storey interior on the east side of the street.
    enterable_building(m, "Archive", 38, 54, -26, -14, 6.0, "Mat_Stone", "Mat_Roof", "Mat_Stone",
                       door_side=1, door="Mat_Dark", floor_mat="Mat_Wood", accent="Mat_Window",
                       floors=2, floor_y=3.0, light="Color(0.95, 0.95, 0.9, 1)")
    m.box("ArchiveShelf", (0.8, 2.6, 6.0), (42, 1.3, -22), "Mat_Wood")
    m.box("ArchiveDesk", (4.0, 0.9, 2.0), (46, 0.45, -17), "Mat_Wood")
    m.pickup("nice_cream", 46, -24)
    m.pickup("candy", 46, -23, 3.0)
    m.spawn(44, -24)
    m.spawn(44, -22, 3.05)
    m.pad((44, 0, -8), (44, 6.0, -20), apex=2.0, color="Color(0.95, 0.95, 0.9, 1)")

    # ---- East and west courtyards: dead trees, planters, cover walls.
    for sx in (-1, 1):
        for x, z in [(44, -10), (54, 6), (40, 12), (52, -22)]:
            dead_tree(m, sx * x, z, rng.uniform(0.9, 1.2))
        m.box("Planter", (6, 1.2, 2), (sx * 36, 0.6, -4), "Mat_Stone")
        m.box("Planter", (2, 1.2, 6), (sx * 42, 0.6, 10), "Mat_Stone")
        m.box("CourtWall", (1.2, 3.0, 10), (sx * 26, 1.5, 16), "Mat_Stone")
        m.box("CourtWall", (10, 3.0, 1.2), (sx * 50, 1.5, 22), "Mat_Stone")
        # raised terrace in each courtyard at 3.5
        m.block("Terrace", min(sx * 54, sx * X), max(sx * 54, sx * X), -18, 6, 0, 3.5, "Mat_Floor")
        m.ramp("TerraceRamp", (sx * 47.5, 0, -6), 270 if sx > 0 else 90, 6.5, 3.5, 4.0, "Mat_Stone")
        m.pickup("candy", sx * 59, -6, 3.5)

    # Jump pads.
    m.pad((-6, 0, 18), (-6, 6.0, 4), apex=2.0, color="Color(0.95, 0.95, 0.9, 1)")
    m.pad((6, 0, -18), (6, 6.0, -4), apex=2.0, color="Color(0.95, 0.95, 0.9, 1)")
    m.pad((-48, 0, 28), (-49, 6.0, 41), apex=2.0, color="Color(0.95, 0.95, 0.9, 1)")
    m.pad((48, 0, 28), (49, 6.0, 41), apex=2.0, color="Color(0.95, 0.95, 0.9, 1)")
    m.pad((0, 0, -30), (-22, 7.0, tz1), apex=2.5, color="Color(1, 0.85, 0.2, 1)")

    for x, z in [(-20, 0), (20, 0), (0, 20), (-40, -30), (40, -30), (-56, 16), (56, 16)]:
        m.pickup("candy", x, z)

    for x, z in [(-58, -44), (58, -44), (-61, 53), (61, 53), (-24, -30), (24, -30), (-8, -40), (8, -40),
                 (-20, 14), (20, 14), (-42, 0), (42, 0), (0, 26), (-56, -26), (56, -26), (0, -16)]:
        m.spawn(x, z)

    m.sun = ((-55, 140, 0), "Color(0.95, 0.95, 0.92, 1)", 0.9, True)
    m.weather = "dust"
    m.weather_color = "Color(0.9, 0.9, 0.9, 0.6)"
    env = environment("Color(0.12, 0.12, 0.13, 1)", "Color(0.62, 0.62, 0.64, 1)", 0.8,
                      "Color(0.3, 0.3, 0.32, 1)", 0.007, glow=0.5)
    return m, env


# ========================================================= JUDGEMENT HALL


def build_judgement_hall():
    """The Last Corridor, widened into an arena: a golden nave lined with
    pillars, side aisles under balconies, stained-glass windows throwing
    sunset light across the floor, and end halls with ramps up to the
    balconies so the fight runs in loops instead of one long sightline."""
    m = Map("judgement_hall", "Judgement Hall", "judgement", (-78, -12, -36), (78, 22, 48))
    m.material("Mat_Tiles", texture="tiles.png", tiles=0.25, rough=0.35)
    m.material("Mat_Wall", texture="wall.png", tiles=0.25)
    m.material("Mat_Pillar", texture="pillar.png", tiles=0.4)
    m.material("Mat_Trim", texture="trim.png", tiles=0.3)
    m.material("Mat_Glass", "Color(1, 0.85, 0.35, 1)", emission="Color(1, 0.75, 0.25, 1)", energy=3.0)
    m.material("Mat_GlassDark", "Color(0.85, 0.55, 0.15, 1)", emission="Color(0.8, 0.45, 0.1, 1)", energy=2.0)
    m.material("Mat_Save", "Color(1, 1, 0.4, 1)", emission="Color(1, 1, 0.3, 1)", energy=4.0)
    m.material("Mat_Dark", "Color(0.05, 0.035, 0.02, 1)", unshaded=True)
    m.material("Mat_Rail", "Color(0.75, 0.6, 0.3, 1)", rough=0.4)

    X = 60      # nave half length
    E = 76      # end-hall outer x
    W = 26      # half width (outer walls at +-W)
    B = 7.0     # balcony height
    m.block("Floor", -E, E, -W, W, -1, 0, "Mat_Tiles")
    m.wall_x("Wall_N", -W, -E - 2, E + 2, 20, 2, "Mat_Wall",
              gaps=[(-32, 4.0), (0, 4.0), (32, 4.0)], lintel=4.2)
    # South wall with window openings above the balcony (glass is decor).
    m.block("Wall_S_LowW", -E - 2, -4, W, W + 2, 0, B + 2, "Mat_Wall")
    m.block("Wall_S_LowE", 4, E + 2, W, W + 2, 0, B + 2, "Mat_Wall")
    m.block("Wall_S_Lintel", -4, 4, W, W + 2, 6, B + 2, "Mat_Wall")
    m.block("Wall_S_High", -E - 2, E + 2, W, W + 2, B + 12, 22, "Mat_Wall")
    for x in range(-E, E + 1, 12):
        m.block("WinMullion", x - 1.2, x + 1.2, W, W + 2, B + 2, B + 12, "Mat_Wall")
    for x in range(-E + 6, E, 12):
        m.d_box("Glass", (9.4, 9.8, 0.2), (x, B + 7, W + 1.2), "Mat_Glass")
        m.d_box("GlassBar", (9.4, 0.25, 0.25), (x, B + 7, W + 1.0), "Mat_GlassDark")
        m.d_box("GlassBarV", (0.25, 9.8, 0.25), (x, B + 7, W + 1.0), "Mat_GlassDark")
    m.block("Wall_E", E, E + 2, -W, W, 0, 22, "Mat_Wall")
    m.block("Wall_W", -E - 2, -E, -W, W, 0, 22, "Mat_Wall")

    # Balconies over the side aisles (z = +-12 .. +-26), full nave length.
    for s in (-1, 1):
        z0, z1 = sorted((s * 12, s * W))
        m.block("Balcony", -X, X, z0, z1, B - 0.8, B, "Mat_Trim")
        # railing with gaps so you can drop down
        for x0 in range(-X, X, 20):
            m.box("Rail", (14, 1.1, 0.4), (x0 + 10, B + 0.55, s * 12.2), "Mat_Rail")
        # Aisle columns holding the balconies up (also nave cover).
        for x in range(-X + 5, X, 10):
            m.cyl("Column", 1.1, B - 0.8, (x, (B - 0.8) / 2, s * 11.0), "Mat_Pillar", segments=12)
            m.d_box("ColumnCap", (2.8, 0.5, 2.8), (x, B - 1.05, s * 11.0), "Mat_Trim")
            m.d_box("ColumnBase", (2.8, 0.5, 2.8), (x, 0.25, s * 11.0), "Mat_Trim")
        # Tall nave pillars above the rail line, up to the roof line (decor).
        for x in range(-X + 5, X, 10):
            m.d_cyl("UpperPillar", 0.9, 12, (x, B + 6, s * 12.8), "Mat_Pillar", segments=12)
        # Back aisle cover: alcove walls.
        for x in range(-X + 10, X, 20):
            m.box("AisleWall", (1.0, 3.0, 5.0), (x, 1.5, s * 21.0), "Mat_Wall")

    # Side chapels behind the north wall: three rooms with doors onto the
    # nave, giving the hall interior side routes instead of one long lane.
    for cx in (-32, 0, 32):
        enterable_building(m, "Chapel%d" % (cx + 40), cx - 12, cx + 12, -34, -26, 5.0,
                           "Mat_Wall", "Mat_Trim", "Mat_Trim", door_side=1, door="Mat_Dark",
                           floor_mat="Mat_Tiles", accent="Mat_Glass", floors=1,
                           light="Color(1, 0.75, 0.4, 1)", windows=False, south_open=True)
        m.box("ChapelAltar", (3.0, 1.0, 1.6), (cx, 0.5, -32), "Mat_Trim")
        m.d_box("ChapelPew", (4.0, 0.8, 1.2), (cx, 0.4, -29), "Mat_Trim")
        m.pickup("candy", cx - 5, -30)
    m.block("ChapelGround", -48, 48, -36, -26, -1, 0, "Mat_Tiles")

    # End halls: ramps to the balconies.  x in [X, E] and [-E, -X].
    for sx in (-1, 1):
        inner, outer = sx * X, sx * E
        for s in (-1, 1):
            # landing block at balcony height in the end-hall corner
            xa, xb = sorted((inner, outer))
            m.block("EndLanding", xa, xb, min(s * 14, s * W), max(s * 14, s * W), 0, B, "Mat_Wall")
            # ramp from the hall floor near the centre line up to the landing
            # (climbs toward the corner along z)
            m.ramp("EndRamp", (sx * (X + 8), 0, s * 1.0), 0 if s < 0 else 180, 13.0, B, 4.5, "Mat_Trim")
        m.d_box("EndDoor", (0.3, 8, 6), (outer - sx * 0.2, 4, 0), "Mat_Dark")
        m.omni("EndLight", (sx * (X + 8), 6, 0), "Color(1, 0.8, 0.45, 1)", 2.0, 20)

    # Nave: low golden planters for cover, a save point, jump pads to balconies.
    for x, z in [(-40, -4), (-40, 4), (-20, 0), (20, 0), (40, -4), (40, 4)]:
        m.box("Planter", (4.0, 1.3, 1.4), (x, 0.65, z), "Mat_Trim")
    m.box("Altar", (6, 0.45, 6), (0, 0.225, 0), "Mat_Trim")
    m.d_prism("SavePoint", (0.9, 0.9, 0.2), (0, 2.6, 0), "Mat_Save")
    m.d_prism("SavePoint", (0.9, 0.9, 0.2), (0, 2.6, 0), "Mat_Save", rot=(0, 90, 0))
    m.omni("SaveGlow", (0, 2.6, 0), "Color(1, 1, 0.5, 1)", 1.5, 7)
    m.pickup("pie", 0, 0, 0.45)
    for x in (-30, 30):
        for s in (-1, 1):
            m.pad((x, 0, s * 6.5), (x + (-6 if x > 0 else 6), B, s * 18), apex=2.0)

    # Light pouring through the windows.
    for x in range(-E + 6, E, 24):
        m.spot("WindowBeam", (x, B + 8, W - 1), (-38, 0, 0), "Color(1, 0.75, 0.35, 1)", 7.0, 34.0, 26.0,
               shadow=(x % 48 == 0))
    for x in range(-50, 51, 25):
        m.omni("NaveFill", (x, 4, 0), "Color(1, 0.82, 0.5, 1)", 0.8, 18)

    for x in (-50, -10, 10, 50):
        m.pickup("candy", x, 0)
    for x in (-45, 45):
        for s in (-1, 1):
            m.pickup("candy", x, s * 19, B)
            m.pickup("candy", x + 10, s * 21)
    for sx in (-1, 1):
        m.pickup("nice_cream", sx * 68, 0)

    # South courtyard: the hall opens onto a sunset terrace through the main
    # door, so the map has an exterior as well as its long interior nave.
    m.block("CourtyardFloor", -30, 30, W, 46, -1, 0, "Mat_Tiles")
    m.block("CourtWall_W", -32, -30, W, 48, 0, 6, "Mat_Wall")
    m.block("CourtWall_E", 30, 32, W, 48, 0, 6, "Mat_Wall")
    m.block("CourtWall_S", -32, 32, 46, 48, 0, 6, "Mat_Wall")
    for tx in (-20, 20):
        m.cyl("CourtPillar", 1.0, 6.0, (tx, 3.0, 39), "Mat_Pillar", segments=10)
    for tx in (-12, 12):
        m.box("CourtPlanter", (5.0, 1.2, 2.0), (tx, 0.6, 33), "Mat_Trim")
    m.pickup("nice_cream", 0, 43)
    m.pad((0, 0, 32), (0, B, 18), apex=2.5, color="Color(1, 0.8, 0.4, 1)")

    for x, z in [(-70, 0), (70, 0), (-45, -18), (45, 18), (-45, 18), (45, -18), (-20, -8), (20, 8),
                 (-35, 20), (35, -20), (0, -16), (0, 16), (-56, -20), (56, 20), (-15, 21), (15, -21)]:
        m.spawn(x, z)
    # Two spawns up on the balconies.
    m.spawn(-20, -19, y=B + 0.05)
    m.spawn(20, 19, y=B + 0.05)
    for cx in (-32, 0, 32):
        m.spawn(cx - 5, -30)
    m.spawn(-20, 42)
    m.spawn(20, 42)
    m.spawn(0, 45)

    m.sun = ((-25, -20, 0), "Color(1, 0.72, 0.38, 1)", 1.4, True)
    m.weather = "dust"
    m.weather_color = "Color(1, 0.85, 0.5, 0.7)"
    env = environment("Color(0.35, 0.22, 0.1, 1)", "Color(0.85, 0.65, 0.4, 1)", 0.7,
                      "Color(0.6, 0.42, 0.2, 1)", 0.006, glow=0.8)
    return m, env


# ======================================================== CROSSFIRE VARIANTS
#
# One compact, symmetric arena per region, shaped for Quake pace and TF2
# objectives: a base with two gates and a battlement at each end, a forward
# yard, a raised centre, and two catwalks down the long sides. The layout is
# rotationally symmetric, so BLUE (low x) and RED (high x) get the same map.
#
# Because the mode objectives are generated from spawn points (see
# scripts/MatchMode.gd), the spawn positions here are deliberate:
#   * the six spawns in each base are the lowest / highest on x, so they are
#     the team spawn rooms and the two ends of the payload route;
#   * the spawns at x = -23, 0 and +23 become capture points A, B and C.
#
# Powerups: DETERMINATION in the middle, Sea Tea and Temmie Armor in the two
# side alleys.


def crossfire(m, P, style):
    """Shared geometry. P maps roles to material ids: floor, wall, trim,
    pillar, cover, rail. style is "bridge" (a span over the centre dais) or
    "plaza" (open sky and a tall landmark; the caller dresses it)."""
    L, W = 52, 30
    F, WL, T, PIL, CV, RL = P["floor"], P["wall"], P["trim"], P["pillar"], P["cover"], P["rail"]
    m.block("Floor", -L, L, -W, W, -1, 0, F)
    m.block("Wall_N", -L - 2, L + 2, -W - 2, -W, 0, 11, WL)
    m.block("Wall_S", -L - 2, L + 2, W, W + 2, 0, 11, WL)
    m.block("Wall_W", -L - 2, -L, -W, W, 0, 11, WL)
    m.block("Wall_E", L, L + 2, -W, W, 0, 11, WL)

    for s in (1, -1):
        up_x = 90 if s == 1 else 270          # yaw that climbs toward the centre line
        # --- base: gate wall, battlement on top, ramp up from the spawn room
        m.wall_z("BaseWall", s * 36, -W, W, 5.0, 2.0, WL, gaps=[(-16, 5.0), (16, 5.0)], lintel=3.6)
        xa, xb = sorted((s * 32, s * 38))
        m.block("Battlement", xa, xb, -W, W, 4.5, 5.0, T)
        m.ramp("BaseRamp", (s * 47.5, 0, 0), up_x, 9.5, 5.0, 6.0, T)
        for z0, z1 in [(-30, -20), (-12, 12), (20, 30)]:
            m.box("BattlementRail", (0.4, 1.0, z1 - z0), (s * 32.2, 5.5, (z0 + z1) / 2), RL)
        m.omni("BaseLight", (s * 45, 6, 0), P["light"], 1.6, 22)
        # Face straight down the map; the z = +-15 spawns look out of the gates.
        for z in (-23, -15, -8, 8, 15, 23):
            m.spawn(s * 46, z, face=up_x)
        m.pickup("nice_cream", s * 50, 0)

        # --- yard: cover between the gates and the first capture point
        m.box("YardWall", (2.0, 2.6, 7.0), (s * 28.5, 1.3, 0), CV)
        for z in (-9, 9):
            m.box("YardCrate", (3.0, 2.2, 3.0), (s * 16.5, 1.1, z), CV)
        m.spawn(s * 23, 0)
        m.omni("YardLight", (s * 22, 5, 0), P["light"], 1.2, 18)
        # pad from the yard corner up onto the enemy-facing battlement
        m.pad((s * 29, 0, s * 26), (s * 34.5, 5.0, s * 26), apex=2.2, color=P["pad"])

        # --- centre: ramps onto the dais from four sides (two per pass)
        m.ramp("DaisRampX", (s * 10.2, 0, 0), up_x, 3.6, 1.2, 4.0, T)
        m.ramp("DaisRampZ", (0, 0, s * 10.2), 0 if s == 1 else 180, 3.6, 1.2, 4.0, T)
        for z in (-11, 11):
            m.cyl("MidPillar", 1.0, 5.0, (s * 12, 2.5, z), PIL, segments=10)

        # --- catwalk along this side (z = s * 20), ramps at both ends
        z0, z1 = sorted((s * 17, s * 23))
        m.block("Catwalk", -22, 22, z0, z1, 4.0, 4.5, T)
        for x in (-18, -6, 6, 18):
            m.cyl("CatwalkPost", 0.7, 4.0, (x, 2.0, s * 20), PIL, segments=8)
        for sx in (1, -1):
            m.ramp("CatwalkRamp", (sx * 31, 0, s * 20), 90 if sx == 1 else 270, 9.0, 4.5, 5.0, T)
            m.box("CatwalkRail", (9.0, 1.0, 0.3), (sx * 13, 5.0, s * 23.0), RL)
            m.pickup("candy", sx * 16, s * 20, 4.5)
            m.pickup("candy", sx * 30, s * 26)
        m.spawn(s * 10, s * 20, y=4.55)
        m.spawn(-s * 10, s * 20, y=4.55)
        m.pad((s * 8, 0, s * 13.5), (s * 8, 4.5, s * 20), apex=2.0, color=P["pad"])
        # --- side alley behind the catwalk
        m.spawn(s * 12, s * 27)
        m.spawn(-s * 12, s * 27)
        m.pickup("nice_cream", s * 22, s * 27)
        m.omni("AlleyLight", (0, 3, s * 26.5), P["light"], 1.2, 16)

    # --- the dais (capture point B stands on it)
    m.cyl("Dais", 7.0, 1.2, (0, 0.6, 0), T, segments=20)
    m.pickup("sea_tea", 0, 27)
    m.pickup("temmie_armor", 0, -27)
    if style == "bridge":
        m.block("Bridge", -3, 3, -17, 17, 4.0, 4.5, T)
        for z in (-9, 9):
            m.box("BridgeRailW", (0.3, 1.0, 10.0), (-3, 5.0, z), RL)
            m.box("BridgeRailE", (0.3, 1.0, 10.0), (3, 5.0, z), RL)
        m.spawn(0, 0, y=1.25)
        m.pickup("determination", 0, 0, 4.5)
        m.pickup("pie", 0, 4.5, 1.2)
        m.omni("CentreLight", (0, 3.2, 0), P["light"], 1.6, 16)
    else:
        m.spawn(0, 3.6, y=1.25)
        m.pickup("determination", 0, -3.6, 1.2)
        m.pickup("nice_cream", 0, 20, 4.5)
        m.pickup("nice_cream", 0, -20, 4.5)
        m.omni("CentreLight", (0, 7, 0), P["light"], 2.2, 24)


def build_ruins_crossing():
    """Ruins variant: the red-leafed tree on the centre dais, open to the cave
    roof, with leaf piles in the yards."""
    m = Map("ruins_crossing", "Ruins: Leaf Crossing", "ruins", (-56, -12, -34), (56, 18, 34))
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Wall", texture="wall.png", tiles=0.3)
    m.material("Mat_Trim", texture="trim.png", tiles=0.3)
    m.material("Mat_Pillar", texture="pillar.png", tiles=0.5)
    m.material("Mat_Leaves", texture="leaves.png", tiles=0.6)
    m.material("Mat_Bark", "Color(0.22, 0.12, 0.1, 1)")
    m.material("Mat_Canopy", "Color(0.75, 0.12, 0.12, 1)", emission="Color(0.35, 0.02, 0.02, 1)", energy=0.4)
    m.material("Mat_Ivy", "Color(0.16, 0.42, 0.2, 1)")
    m.material("Mat_Window", "Color(1, 0.8, 0.45, 1)", emission="Color(1, 0.7, 0.3, 1)", energy=2.0)
    crossfire(m, {"floor": "Mat_Floor", "wall": "Mat_Wall", "trim": "Mat_Trim", "pillar": "Mat_Pillar",
                  "cover": "Mat_Pillar", "rail": "Mat_Trim", "light": "Color(0.75, 0.5, 1, 1)",
                  "pad": "Color(0.8, 0.5, 1, 1)"}, "plaza")
    # Toriel's tree.
    m.cyl("TreeTrunk", 1.0, 6.0, (0, 4.2, 0), "Mat_Bark", segments=10)
    for i, (x, y, z, r) in enumerate([(0, 8.6, 0, 4.2), (2.6, 7.6, 1.4, 2.6), (-2.4, 7.8, -1.2, 2.8),
                                      (0.8, 7.4, -2.8, 2.4), (-1.0, 7.5, 2.6, 2.4)]):
        m.d_sphere("Canopy", r, (x, y, z), "Mat_Canopy", squash=0.7)
    for s in (1, -1):
        for x, z, r in [(20, -14, 1.6), (25, 13, 1.3), (8, 26, 1.5), (40, 22, 1.2), (44, -24, 1.4)]:
            m.d_sphere("LeafPile", r, (s * x, 0.15, s * z), "Mat_Leaves", squash=0.3)
        for z in (-24, -8, 8, 24):
            m.d_box("Ivy", (0.2, 3.4, 2.4), (s * 34.9, 2.4, z), "Mat_Ivy")
        m.d_box("BaseWindow", (0.2, 1.6, 2.2), (s * 34.9, 2.4, 0), "Mat_Window")
    m.sun = ((-62, 30, 0), "Color(0.75, 0.65, 1, 1)", 0.6, True)
    m.spot("SunShaft", (0, 26, 0), (-90, 0, 0), "Color(1, 0.88, 0.55, 1)", 14.0, 34.0, 20.0)
    m.weather = "motes"
    m.weather_color = "Color(1, 0.7, 0.75, 1)"
    env = environment("Color(0.03, 0.012, 0.06, 1)", "Color(0.5, 0.38, 0.68, 1)", 0.8,
                      "Color(0.13, 0.07, 0.2, 1)", 0.008)
    return m, env


def build_snowdin_crossing():
    """Snowdin variant: the gift tree on an ice dais, log walls, pines in the
    alleys, snow falling."""
    m = Map("snowdin_crossing", "Snowdin: Gift Tree Yard", "snowdin", (-56, -12, -34), (56, 18, 34))
    m.material("Mat_Snow", "Color(0.82, 0.86, 0.95, 1)", texture="snow.png", tiles=0.2)
    m.material("Mat_SnowCap", "Color(0.85, 0.89, 0.97, 1)")
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Logs", texture="logs.png", tiles=0.35)
    m.material("Mat_Ice", texture="ice.png", tiles=0.15, rough=0.1)
    m.material("Mat_Pine", texture="pine.png", tiles=0.4)
    m.material("Mat_Bark", "Color(0.28, 0.18, 0.1, 1)")
    m.material("Mat_Gift", "Color(0.85, 0.15, 0.2, 1)")
    m.material("Mat_Gift2", "Color(0.2, 0.6, 0.3, 1)")
    m.material("Mat_Gift3", "Color(0.25, 0.4, 0.85, 1)")
    m.material("Mat_Lights", "Color(1, 0.9, 0.4, 1)", emission="Color(1, 0.85, 0.3, 1)", energy=3.0)
    m.material("Mat_Window", "Color(1, 0.8, 0.45, 1)", emission="Color(1, 0.65, 0.3, 1)", energy=2.2)
    crossfire(m, {"floor": "Mat_Snow", "wall": "Mat_Logs", "trim": "Mat_Wood", "pillar": "Mat_Logs",
                  "cover": "Mat_Ice", "rail": "Mat_Wood", "light": "Color(1, 0.8, 0.55, 1)",
                  "pad": "Color(0.6, 0.85, 1, 1)"}, "plaza")
    # The gift tree: a big pine with lights, presents round its foot.
    m.cyl("GiftTreeTrunk", 0.8, 3.0, (0, 2.7, 0), "Mat_Bark", segments=8)
    for r, y in [(3.6, 5.0), (2.8, 7.2), (2.0, 9.2), (1.1, 10.9)]:
        m.d_cyl("GiftTreeTier", r, 2.8, (0, y, 0), "Mat_Pine", top=0.05, segments=10)
        m.d_cyl("GiftTreeSnow", r * 0.55, 0.6, (0, y + 0.9, 0), "Mat_SnowCap", top=0.05, segments=10)
        for k in range(6):
            a = math.radians(k * 60 + y * 20)
            m.d_sphere("TreeLight", 0.16, (math.cos(a) * r * 0.8, y - 0.9, math.sin(a) * r * 0.8), "Mat_Lights")
    for k, mat in enumerate(["Mat_Gift", "Mat_Gift2", "Mat_Gift3", "Mat_Gift", "Mat_Gift3", "Mat_Gift2"]):
        a = math.radians(k * 60 + 30)
        m.d_box("Gift", (0.8, 0.7, 0.8), (math.cos(a) * 2.2, 1.55, math.sin(a) * 2.2), mat, rot=(0, k * 25, 0))
    for s in (1, -1):
        for x, z, sc in [(26, 27.5, 0.8), (38, 27, 0.7), (-30, 27.5, 0.75), (-40, 26.5, 0.9), (4, 28, 0.6)]:
            pine(m, s * x, s * z, sc, collide=False)
        for z in (-24, -8, 8, 24):
            m.d_box("BaseWindow", (0.2, 1.4, 1.8), (s * 34.9, 2.2, z), "Mat_Window")
        m.d_box("RoofSnow", (6.4, 0.3, 60.0), (s * 35, 5.15, 0), "Mat_SnowCap")
    m.sun = ((-50, -35, 0), "Color(0.6, 0.7, 1, 1)", 0.3, True)
    m.weather = "snow"
    m.weather_color = "Color(1, 1, 1, 0.9)"
    env = environment("Color(0.03, 0.04, 0.1, 1)", "Color(0.45, 0.52, 0.8, 1)", 0.5,
                      "Color(0.12, 0.15, 0.28, 1)", 0.008, glow=0.8)
    return m, env


def build_waterfall_crossing():
    """Waterfall variant: a boardwalk bridge over a glowing pool, echo flowers
    and crystals lighting the alleys."""
    m = Map("waterfall_crossing", "Waterfall: Echo Bridge", "waterfall", (-56, -12, -34), (56, 18, 34))
    m.material("Mat_Rock", texture="rock.png", tiles=0.25)
    m.material("Mat_Cliff", texture="cliff.png", tiles=0.2)
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Water", "Color(0.15, 0.45, 0.85, 0.55)", emission="Color(0.05, 0.25, 0.6, 1)", energy=0.8,
               alpha=True)
    m.material("Mat_Crystal", "Color(0.6, 0.85, 1, 1)", emission="Color(0.45, 0.75, 1, 1)", energy=3.5)
    m.material("Mat_Echo", "Color(0.45, 0.85, 1, 1)", emission="Color(0.3, 0.75, 1, 1)", energy=2.6)
    m.material("Mat_Stem", "Color(0.12, 0.35, 0.45, 1)")
    m.material("Mat_Mushroom", "Color(0.55, 0.95, 0.85, 1)", emission="Color(0.35, 0.9, 0.75, 1)", energy=2.0)
    crossfire(m, {"floor": "Mat_Floor", "wall": "Mat_Cliff", "trim": "Mat_Wood", "pillar": "Mat_Rock",
                  "cover": "Mat_Rock", "rail": "Mat_Wood", "light": "Color(0.45, 0.75, 1, 1)",
                  "pad": "Color(0.4, 0.8, 1, 1)"}, "bridge")
    # A shallow glowing pool round the dais (visual only: you run through it).
    m.d_cyl("Pool", 12.5, 0.06, (0, 0.04, 0), "Mat_Water", segments=24)
    for s in (1, -1):
        for x, z in [(6, 26), (-8, 27.5), (18, 28), (30, 22), (42, 26), (26, -8), (20, 12)]:
            m.d_cyl("EchoStem", 0.07, 1.1, (s * x, 0.55, s * z), "Mat_Stem", segments=6)
            m.d_sphere("EchoBloom", 0.32, (s * x, 1.2, s * z), "Mat_Echo", squash=0.6)
        for x, z, h in [(34.6, -22, 2.6), (34.6, 6, 2.0), (50.5, 20, 3.0), (-2, 29.2, 2.2), (14, 29.3, 1.6)]:
            m.d_prism("Crystal", (0.9, h, 0.9), (s * x, h / 2, s * z), "Mat_Crystal", rot=(0, 30, 8))
        for x, z in [(10, -27), (24, -28), (46, 27)]:
            m.d_cyl("MushStem", 0.14, 0.7, (s * x, 0.35, s * z), "Mat_Stem", segments=6)
            m.d_sphere("MushCap", 0.5, (s * x, 0.8, s * z), "Mat_Mushroom", squash=0.45)
    m.sun = ((-70, 20, 0), "Color(0.45, 0.6, 1, 1)", 0.35, True)
    m.weather = "motes"
    m.weather_color = "Color(0.55, 0.85, 1, 1)"
    env = environment("Color(0.01, 0.015, 0.05, 1)", "Color(0.32, 0.45, 0.85, 1)", 0.85,
                      "Color(0.05, 0.1, 0.25, 1)", 0.01, glow=0.9)
    return m, env


def build_new_home_crossing():
    """New Home variant: the throne garden. Golden flowers under a grey stone
    bridge, the throne on the dais."""
    m = Map("new_home_crossing", "New Home: Throne Garden", "newhome", (-56, -12, -34), (56, 18, 34))
    m.material("Mat_Stone", texture="stone.png", tiles=0.3)
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Street", texture="street.png", tiles=0.25)
    m.material("Mat_Roof", texture="roof.png", tiles=0.35)
    m.material("Mat_Window", "Color(0.85, 0.85, 0.8, 1)", emission="Color(0.75, 0.75, 0.7, 1)", energy=1.4)
    m.material("Mat_Flower", "Color(1, 0.85, 0.2, 1)", emission="Color(1, 0.8, 0.1, 1)", energy=1.6)
    m.material("Mat_Leaf", "Color(0.25, 0.5, 0.2, 1)")
    m.material("Mat_Throne", "Color(0.55, 0.15, 0.6, 1)")
    m.material("Mat_Gold", "Color(0.9, 0.75, 0.3, 1)", rough=0.4)
    crossfire(m, {"floor": "Mat_Street", "wall": "Mat_Stone", "trim": "Mat_Floor", "pillar": "Mat_Stone",
                  "cover": "Mat_Roof", "rail": "Mat_Gold", "light": "Color(0.95, 0.95, 0.9, 1)",
                  "pad": "Color(1, 0.85, 0.3, 1)"}, "bridge")
    # The throne, to one side of the dais so the capture point stays open.
    m.d_box("ThroneSeat", (1.6, 0.9, 1.4), (-4.2, 1.65, 0), "Mat_Throne")
    m.d_box("ThroneBack", (0.4, 2.2, 1.4), (-4.9, 2.3, 0), "Mat_Throne")
    m.d_box("ThroneTrim", (0.5, 0.25, 1.6), (-4.9, 3.5, 0), "Mat_Gold")
    # Flower beds: flat leaf patches dotted with golden flowers.
    for s in (1, -1):
        for bx, bz, bw, bd in [(20, -20, 12, 5), (40, 10, 6, 10), (8, 27, 10, 3), (22, 6, 5, 4)]:
            m.d_box("FlowerBed", (bw, 0.08, bd), (s * bx, 0.05, s * bz), "Mat_Leaf")
            for i in range(int(bw * bd / 5)):
                fx = bx - bw / 2 + ((i * 37) % 100) / 100.0 * bw
                fz = bz - bd / 2 + ((i * 61) % 100) / 100.0 * bd
                m.d_sphere("Flower", 0.2, (s * fx, 0.25, s * fz), "Mat_Flower", squash=0.5)
        for z in (-24, -8, 8, 24):
            m.d_box("BaseWindow", (0.2, 1.6, 1.6), (s * 34.9, 2.4, z), "Mat_Window")
    m.sun = ((-55, 140, 0), "Color(0.95, 0.95, 0.92, 1)", 0.9, True)
    m.weather = "dust"
    m.weather_color = "Color(0.9, 0.9, 0.9, 0.6)"
    env = environment("Color(0.12, 0.12, 0.13, 1)", "Color(0.62, 0.62, 0.64, 1)", 0.8,
                      "Color(0.3, 0.3, 0.32, 1)", 0.007, glow=0.5)
    return m, env


def build_judgement_crossing():
    """Judgement Hall variant: the corridor folded into a square. Golden
    pillars, a balcony bridge, stained glass along both long walls."""
    m = Map("judgement_crossing", "Judgement Hall: Golden Court", "judgement", (-56, -12, -34), (56, 18, 34))
    m.material("Mat_Tiles", texture="tiles.png", tiles=0.25, rough=0.35)
    m.material("Mat_Wall", texture="wall.png", tiles=0.25)
    m.material("Mat_Pillar", texture="pillar.png", tiles=0.4)
    m.material("Mat_Trim", texture="trim.png", tiles=0.3)
    m.material("Mat_Glass", "Color(1, 0.85, 0.35, 1)", emission="Color(1, 0.75, 0.25, 1)", energy=3.0)
    m.material("Mat_GlassDark", "Color(0.85, 0.55, 0.15, 1)", emission="Color(0.8, 0.45, 0.1, 1)", energy=2.0)
    m.material("Mat_Save", "Color(1, 1, 0.4, 1)", emission="Color(1, 1, 0.3, 1)", energy=4.0)
    m.material("Mat_Rail", "Color(0.75, 0.6, 0.3, 1)", rough=0.4)
    crossfire(m, {"floor": "Mat_Tiles", "wall": "Mat_Wall", "trim": "Mat_Trim", "pillar": "Mat_Pillar",
                  "cover": "Mat_Trim", "rail": "Mat_Rail", "light": "Color(1, 0.8, 0.45, 1)",
                  "pad": "Color(1, 0.8, 0.4, 1)"}, "bridge")
    for s in (1, -1):
        for x in range(-44, 45, 11):
            m.d_box("Glass", (7.0, 5.6, 0.2), (x, 7.4, s * 29.9), "Mat_Glass")
            m.d_box("GlassBar", (7.0, 0.22, 0.26), (x, 7.4, s * 29.8), "Mat_GlassDark")
            m.d_box("GlassBarV", (0.22, 5.6, 0.26), (x, 7.4, s * 29.8), "Mat_GlassDark")
        for x in (-27, 27):
            m.d_cyl("TallPillar", 0.9, 11.0, (x, 5.5, s * 28.6), "Mat_Pillar", segments=12)
        m.spot("WindowBeam", (s * 16, 12, s * 27), (-50, 0 if s == 1 else 180, 0),
               "Color(1, 0.75, 0.35, 1)", 6.0, 30.0, 28.0, shadow=(s == 1))
    # A save point glinting under the bridge.
    m.d_prism("SavePoint", (0.8, 0.8, 0.2), (0, 3.0, -4.5), "Mat_Save")
    m.d_prism("SavePoint", (0.8, 0.8, 0.2), (0, 3.0, -4.5), "Mat_Save", rot=(0, 90, 0))
    m.sun = ((-25, -20, 0), "Color(1, 0.72, 0.38, 1)", 1.4, True)
    m.weather = "dust"
    m.weather_color = "Color(1, 0.85, 0.5, 0.7)"
    env = environment("Color(0.35, 0.22, 0.1, 1)", "Color(0.85, 0.65, 0.4, 1)", 0.7,
                      "Color(0.6, 0.42, 0.2, 1)", 0.006, glow=0.8)
    return m, env


def add_powerups(m):
    """Gives a classic map its three powerups by promoting healing items that
    are already known to sit on open, reachable floor: the Monster Candy
    nearest the middle becomes DETERMINATION, and the candies furthest out
    along the long axis become Sea Tea and Temmie Armor."""
    axis = 0 if (m.bounds_max[0] - m.bounds_min[0]) >= (m.bounds_max[2] - m.bounds_min[2]) else 2
    candy = [i for i, (kind, pos) in enumerate(m.pickups) if kind == "candy"]
    if len(candy) < 6:
        return
    mid = min(candy, key=lambda i: m.pickups[i][1][0] ** 2 + m.pickups[i][1][2] ** 2 + m.pickups[i][1][1] * 4)
    rest = [i for i in candy if i != mid]
    low = min(rest, key=lambda i: (m.pickups[i][1][axis], m.pickups[i][1][1]))
    high = max(rest, key=lambda i: (m.pickups[i][1][axis], -m.pickups[i][1][1]))
    for i, kind in ((mid, "determination"), (low, "sea_tea"), (high, "temmie_armor")):
        m.pickups[i] = (kind, m.pickups[i][1])


def _classic(builder):
    def build():
        m, env = builder()
        add_powerups(m)
        return m, env
    return build


MAPS = {
    "ruins": _classic(build_ruins),
    "snowdin": _classic(build_snowdin),
    "waterfall": _classic(build_waterfall),
    "new_home": _classic(build_new_home),
    "judgement_hall": _classic(build_judgement_hall),
    "ruins_crossing": build_ruins_crossing,
    "snowdin_crossing": build_snowdin_crossing,
    "waterfall_crossing": build_waterfall_crossing,
    "new_home_crossing": build_new_home_crossing,
    "judgement_crossing": build_judgement_crossing,
}


def main(argv):
    wanted = argv[1:] or list(MAPS)
    os.makedirs(OUT_DIR, exist_ok=True)
    for key in wanted:
        m, env = MAPS[key]()
        path = os.path.join(OUT_DIR, "%s.tscn" % m.id)
        with open(path, "w") as f:
            f.write(m.build(env))
        print("wrote %-40s solids=%4d decor=%4d spawns=%2d items=%2d pads=%d" % (
            os.path.relpath(path, ROOT), len(m.solids), len(m.decor), len(m.spawns), len(m.pickups), len(m.pads)))


if __name__ == "__main__":
    main(sys.argv)
