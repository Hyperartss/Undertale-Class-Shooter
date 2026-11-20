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

import json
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
        self.spawns = []         # (x, y, z, yaw, team, stage)
        # Objective markers (read by scripts/MatchMode.gd). Maps built for a
        # team mode place these by hand instead of letting the mode guess.
        self.points = []         # (letter, (x, y, z), radius)
        self.cart_route = []     # [(x, y, z, is_checkpoint, rollback)]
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
    def spawn(self, x, z, y=0.05, face=None, team="", stage=0):
        """team: "" (anyone, deathmatch), "blue" or "red". stage is for
        payload: a BLUE spawn opens once that many checkpoints are taken; a
        RED spawn is used until more than that many are taken."""
        if face is None:
            face = math.degrees(math.atan2(-x, -z)) if (x or z) else 0.0
        self.spawns.append((x, y, z, face, team, stage))

    def point(self, letter, x, z, y=0.0, radius=5.5, owner=""):
        """A capture point (Capture Points mode). owner: who holds it at the
        start ("blue", "red" or "" for nobody)."""
        self.points.append((letter, (x, y, z), radius, owner))

    def cart(self, x, z, y=0.0, checkpoint=False, rollback=False):
        """Next corner of the payload route, in order from BLUE to RED.
        rollback=True makes the stretch from here to the next corner a
        rollback slope: left alone, the cart slides back to its foot."""
        self.cart_route.append((x, y, z, checkpoint, rollback))

    def route_length(self):
        total = 0.0
        for a, b in zip(self.cart_route, self.cart_route[1:]):
            total += math.dist(a[:3], b[:3])
        return total

    def route_point(self, frac):
        """(x, y, z) at a fraction of the route's length."""
        want = self.route_length() * frac
        for a, b in zip(self.cart_route, self.cart_route[1:]):
            seg = math.dist(a[:3], b[:3])
            if want <= seg:
                t = want / seg if seg else 0.0
                return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))
            want -= seg
        return tuple(self.cart_route[-1][:3])

    def check_route_clear(self, clearance=3.2, overhead=4.4):
        """Fails the build if any collision box sits on the cart route.
        Boxes whose underside is above [overhead] metres (bridges, arches)
        are fine. Ramps are allowed to carry the route."""
        bad = []
        for name, shape, size, rot, pos, mat in self.solids:
            if "Ramp" in name or name.startswith(("Floor", "Track")):
                continue
            if shape == "cylinder":
                size = (size[0] * 2, size[1], size[0] * 2)
            elif shape != "box":
                continue
            y0 = pos[1] - size[1] / 2
            yaw = math.radians(rot[1]) if rot else 0.0
            # Axis-aligned footprint (rotated boxes get their bounding square).
            hx = abs(size[0] / 2 * math.cos(yaw)) + abs(size[2] / 2 * math.sin(yaw))
            hz = abs(size[0] / 2 * math.sin(yaw)) + abs(size[2] / 2 * math.cos(yaw))
            for a, b in zip(self.cart_route, self.cart_route[1:]):
                # "Overhead" is measured from this stretch of track, so a
                # bridge over a raised stretch still counts as overhead.
                if y0 >= max(a[1], b[1]) + overhead:
                    continue
                d = _seg_box_distance(a, b, pos, hx, hz)
                top = pos[1] + size[1] / 2
                if d < clearance and top > max(a[1], b[1]) + 0.3:
                    bad.append("%s (%.1f m from the route)" % (name, d))
                    break
        if bad:
            raise SystemExit("[%s] blocks on the cart route: %s" % (self.id, ", ".join(bad)))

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
        if self.points or self.cart_route:
            ext.append('[ext_resource type="Script" path="res://scripts/maps/point_marker.gd" id="point_marker"]')
            ext.append('[ext_resource type="Script" path="res://scripts/maps/route_corner.gd" id="route_corner"]')
            ext.append('[ext_resource type="Script" path="res://scripts/maps/cart_route.gd" id="cart_route"]')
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
        for i, (x, y, z, face, team, stage) in enumerate(self.spawns, start=1):
            a('[node name="Spawn%d" parent="SpawnPoints" instance=ExtResource("spawn")]' % i)
            a("transform = %s" % transform3d((0, face, 0), (x, y, z)))
            if team:
                a('metadata/team = "%s"' % team)
                a("metadata/stage = %d" % stage)
            a("")

        if self.points or self.cart_route:
            a('[node name="Objectives" type="Node3D" parent="."]')
            a("")
            for letter, pos, radius, owner in self.points:
                a('[node name="Point_%s" type="Marker3D" parent="Objectives"]' % letter)
                a("position = %s" % v3(pos))
                a('script = ExtResource("point_marker")')
                a('metadata/letter = "%s"' % letter)
                a("metadata/radius = %s" % fmt(radius))
                a('metadata/owner = "%s"' % owner)
                a("")
            if self.cart_route:
                a('[node name="CartRoute" type="Node3D" parent="Objectives"]')
                a('script = ExtResource("cart_route")')
                a("")
                for i, (x, y, z, cp, rb) in enumerate(self.cart_route):
                    a('[node name="Cart_%02d" type="Marker3D" parent="Objectives/CartRoute"]' % i)
                    a("position = %s" % v3((x, y, z)))
                    a('script = ExtResource("route_corner")')
                    a("metadata/checkpoint = %s" % ("true" if cp else "false"))
                    a("metadata/rollback = %s" % ("true" if rb else "false"))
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


def _seg_box_distance(a, b, pos, hx, hz):
    """Ground distance from segment a-b to an axis-aligned box footprint."""
    best = 1e9
    steps = max(int(math.dist((a[0], a[2]), (b[0], b[2])) / 0.5), 1)
    for i in range(steps + 1):
        t = i / steps
        x = a[0] + (b[0] - a[0]) * t
        z = a[2] + (b[2] - a[2]) * t
        dx = max(abs(x - pos[0]) - hx, 0.0)
        dz = max(abs(z - pos[2]) - hz, 0.0)
        best = min(best, math.hypot(dx, dz))
    return best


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


def pine(m, x, z, s=1.0, collide=True, base=0.0):
    if collide:
        m.cyl("PineTrunk", 0.45 * s, 3.0 * s, (x, base + 1.5 * s, z), "Mat_Bark", segments=8)
    else:
        m.d_cyl("PineTrunk", 0.45 * s, 3.0 * s, (x, base + 1.5 * s, z), "Mat_Bark", segments=8)
    for i, (r, y) in enumerate([(2.6, 3.4), (2.0, 5.2), (1.4, 6.8), (0.8, 8.1)]):
        m.d_cyl("PineTier", r * s, 2.2 * s, (x, base + y * s, z), "Mat_Pine", top=0.05, segments=8)
        m.d_cyl("PineSnow", r * s * 0.55, 0.5 * s, (x, base + (y + 0.7) * s, z), "Mat_SnowCap", top=0.05, segments=8)


def gift_tree(m, x, y, z, s=1.0):
    """Snowdin's Gyftmas tree: pine tiers with lights strung through them, a
    star on top and presents at the foot. Needs Mat_Pine, Mat_Bark, Mat_Lamp,
    Mat_Lights and Mat_Gift1..3, which both snowdin maps define."""
    m.d_cyl("GiftTreeTrunk", 0.9 * s, 4.0 * s, (x, y + 2.0 * s, z), "Mat_Bark", segments=10)
    for r, ty in [(5.2, 4.4), (4.2, 7.2), (3.2, 9.7), (2.0, 11.9), (1.0, 13.7)]:
        m.d_cyl("GiftTreeTier", r * s, 3.4 * s, (x, y + ty * s, z), "Mat_Pine",
                top=0.15 * s, segments=14)
    m.d_prism("GiftTreeStar", (1.1 * s, 1.2 * s, 0.26 * s), (x, y + 15.4 * s, z), "Mat_Lamp")
    rng = random.Random(4242)
    for _ in range(30):
        a = rng.uniform(0.0, math.tau)
        ty = rng.uniform(3.6, 13.0)
        r = (5.2 * (1.0 - (ty - 3.0) / 11.6) + 0.25) * s
        m.d_sphere("GiftTreeLight", 0.2 * s,
                   (x + math.cos(a) * r, y + ty * s, z + math.sin(a) * r), "Mat_Lights")
    m.omni("GiftTreeGlow", (x, y + 6.0 * s, z), "Color(1, 0.85, 0.5, 1)", 2.4, 20)


def gift_pile(m, x, y, z, count=6, spread=3.4, seed=1):
    """Presents in the snow at the foot of a tree."""
    rng = random.Random(seed)
    for i in range(count):
        size = rng.uniform(0.7, 1.5)
        m.d_box("Gift", (size, size, size),
                (x + rng.uniform(-spread, spread), y + size / 2, z + rng.uniform(-spread, spread)),
                ("Mat_Gift1", "Mat_Gift2", "Mat_Gift3")[i % 3],
                rot=(0, rng.uniform(0, 90), 0))


def snow_lamp(m, x, y, z, height=4.2):
    """A Snowdin street lamp with a little cap of snow."""
    m.d_cyl("LampPost", 0.13, height, (x, y + height / 2, z), "Mat_Rail", segments=6)
    m.d_sphere("LampBulb", 0.32, (x, y + height + 0.1, z), "Mat_Lamp")
    m.d_sphere("LampSnow", 0.34, (x, y + height + 0.3, z), "Mat_SnowCap", squash=0.22)


def snow_sign(m, x, y, z, yaw=0.0):
    """A post and a blank board with an arrow, pointing the way on."""
    m.d_cyl("SignPost", 0.16, 2.8, (x, y + 1.4, z), "Mat_Wood", segments=6)
    m.d_box("SignBoard", (3.0, 1.0, 0.24), (x, y + 2.9, z), "Mat_Wood", rot=(0, yaw, 0))
    m.d_box("SignArrow", (1.3, 0.26, 0.26), (x + 1.0 * math.cos(math.radians(yaw)), y + 2.9,
                                              z - 1.0 * math.sin(math.radians(yaw))), "Mat_Wood",
            rot=(0, yaw, 0))
    m.d_box("SignSnow", (3.1, 0.14, 0.34), (x, y + 3.44, z), "Mat_SnowCap", rot=(0, yaw, 0))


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


# ============================================================ 5CP MAPS
#
# Capture Points maps, laid out after TF2's five-point maps: mirrored, BLUE at
# low x and RED at high x, points A-E in a line.
#   A / E  - each team's last point, on a dais inside its walled base, in front
#            of its spawn rooms. Battlements over the gates look down on it.
#   B / D  - the second points, out in front of each base.
#   C      - the middle, neutral at the start.
# Points are taken in order (MatchMode's 5CP rules), so a team must hold its
# own second point and the middle before it can push into the enemy's half.
#
# Two layouts:
#   "granary"  - after Granary: B and D inside warehouses (doors on all four
#                sides, a loft, a walkable roof); C in an open yard between
#                two barns whose balconies overlook it.
#   "badlands" - after Badlands: B and D on top of rock spires; C on a bridge
#                over a pit, with ledges on either side and ramps out of the
#                pit underneath.

def five_cp(m, P, style):
    L, W = 90, 38
    hole = (-10, 10, -26, 26) if style == "badlands" else None
    payload_shell(m, P, L, W, hole=hole)
    m.material("Mat_PointRing", "Color(1, 1, 1, 1)", emission="Color(1, 1, 0.85, 1)", energy=1.6)
    WL, T, CV, RL = P["wall"], P["trim"], P["cover"], P["rail"]

    for s in (-1, 1):
        team = "blue" if s < 0 else "red"
        inward = 270 if s < 0 else 90        # yaw facing / climbing toward the middle
        outward = 90 if s < 0 else 270
        last, second = ("A", "B") if s < 0 else ("E", "D")

        # --- base: spawn rooms, the last point on its dais, gate wall and battlement
        spawn_room(m, s * 82, -14, inward, team, 0, P)
        spawn_room(m, s * 82, 14, inward, team, 0, P)
        m.cyl("LastDais", 6.0, 1.2, (s * 68, 0.6, 0), T, segments=24)
        for dx, dz, yaw in ((-9.6, 0, 270), (9.6, 0, 90), (0, -9.6, 180), (0, 9.6, 0)):
            m.ramp("DaisRamp", (s * 68 + dx, 0, dz), yaw, 3.6, 1.2, 4.0, T)
        m.point(last, s * 68, 0, y=1.25, radius=5.5, owner=team)
        capture_pad(m, s * 68, 0, 1.2, 5.5, P)
        m.wall_z("BaseWall", s * 56, -W, W, 5.0, 2.0, WL, gaps=[(-14, 6.0), (14, 6.0)], lintel=3.6)
        xa, xb = sorted((s * 53, s * 59))
        m.block("Battlement", xa, xb, -W, W, 4.5, 5.0, T)
        for z in (-26, 0, 26):
            m.box("BattlementRail", (0.4, 1.0, 8.0), (s * 53.2, 5.5, z), RL)
        for z in (-30, 30):
            m.ramp("BattlementRamp", (s * 70, 0, z), inward, 11, 5.0, 5.0, T)
        # A pad from the midfield up onto the enemy battlement: the flank.
        for z in (-30, 30):
            m.pad((-s * 48, 0, z), (-s * 56, 5.1, z), apex=2.4, color=P["pad"])
        m.omni("BaseLight", (s * 68, 6, 0), P["light"], 1.6, 22)

        # --- the second point
        if style == "granary":
            x0, x1 = sorted((s * 26, s * 42))
            m.wall_z("Warehouse", s * 26, -13, 13, 7.0, 0.8, WL, gaps=[(0, 8.0)], lintel=5.0)
            m.wall_z("Warehouse", s * 42, -13, 13, 7.0, 0.8, WL, gaps=[(0, 8.0)], lintel=5.0)
            m.wall_x("Warehouse", -13, x0, x1, 7.0, 0.8, WL, gaps=[(s * 34, 6.0)], lintel=4.5)
            m.wall_x("Warehouse", 13, x0, x1, 7.0, 0.8, WL, gaps=[(s * 34, 6.0)], lintel=4.5)
            m.block("WarehouseRoof", x0 - 0.4, x1 + 0.4, -13.4, 13.4, 7.0, 7.5, T)
            lx0, lx1 = sorted((s * 38, s * 41.6))
            m.block("Loft", lx0, lx1, -12.6, -6.0, 0, 3.5, T)
            m.ramp("LoftRamp", (s * 33, 0, -9), outward, 7, 3.5, 4, T)
            m.pad((s * 48, 0, 18), (s * 40, 7.6, 10), apex=2.0, color=P["pad"])
            m.point(second, s * 34, 0, y=0.05, radius=5.0, owner=team)
            capture_pad(m, s * 34, 0, 0.0, 5.0, P)
            m.omni("WarehouseLight", (s * 34, 5.5, 0), P["light"], 1.6, 14)
        else:
            m.cyl("Spire", 7.0, 3.0, (s * 34, 1.5, 0), WL, segments=20)
            m.ramp("SpireRamp", (s * 34, 0, -16), 180, 9, 3.0, 4, T)
            m.ramp("SpireRamp", (s * 34, 0, 16), 0, 9, 3.0, 4, T)
            m.point(second, s * 34, 0, y=3.05, radius=5.5, owner=team)
            capture_pad(m, s * 34, 0, 3.0, 5.5, P)
            for z in (-20, 20):
                m.box("Outcrop", (4, 3, 6), (s * 44, 1.5, z), CV)
            m.box("Outcrop", (3, 2.2, 5), (s * 22, 1.1, 0), CV)
            m.omni("SpireLight", (s * 34, 7, 0), P["light"], 1.6, 16)

        # --- the approach to the middle
        for z in (-20, 20):
            m.box("Crate", (3, 2.2, 3), (s * 48, 1.1, z * 0.4), CV)
        m.pickup("candy", s * 48, -24)
        m.pickup("candy", s * 48, 24)
        m.pickup("candy", s * 20, 34)
        m.pickup("candy", s * 20, -34)

    # --- the middle
    if style == "granary":
        for zs in (-1, 1):
            z0, z1 = sorted((zs * 24, zs * 38))
            m.block("Barn", -13, 13, z0, z1, 0, 8, WL)
            b0, b1 = sorted((zs * 20, zs * 24))
            m.block("Balcony", -11, 11, b0, b1, 4.0, 4.6, T)
            for sx in (-1, 1):
                m.ramp("BalconyRamp", (sx * 21, 0, zs * 22), 90 if sx > 0 else 270, 10, 4.6, 4, T)
                m.box("Crate", (3, 2.2, 3), (sx * 16, 1.1, zs * 8), CV)
        m.point("C", 0, 0, y=0.05, radius=6.5)
        capture_pad(m, 0, 0, 0.0, 6.5, P)
        m.pickup("determination", 0, -22, 4.6)
        m.pickup("sea_tea", 0, 22, 4.6)
        m.pickup("temmie_armor", 0, 0, 0.0)
        m.omni("CentreLight", (0, 7, 0), P["light"], 2.2, 24)
    else:
        m.block("Bridge", -10, 10, -5, 5, -1, 0, T)
        for z in (-16, 16):
            m.ramp("PitRamp", (0, -4, z), 180 if z > 0 else 0, 10, 4, 6, T)
        for sx in (-1, 1):
            for zs in (-1, 1):
                x0, x1 = sorted((sx * 14, sx * 22))
                z0, z1 = sorted((zs * 16, zs * 30))
                m.block("Ledge", x0, x1, z0, z1, 0, 3.5, WL)
                m.ramp("LedgeRamp", (sx * 28, 0, zs * 23), 90 if sx > 0 else 270, 7, 3.5, 4, T)
        m.point("C", 0, 0, y=0.05, radius=5.0)
        capture_pad(m, 0, 0, 0.0, 5.0, P)
        m.pickup("determination", 0, 12, -4)
        m.pickup("sea_tea", 0, -12, -4)
        m.pickup("temmie_armor", 0, 0, 0)
        m.omni("PitLight", (0, -1, 0), P["light"], 2.0, 22)
        m.omni("CentreLight", (0, 6, 0), P["light"], 1.8, 20)
    check_spawns_clear(m)


def build_ruins_granary():
    """Ruins, Granary layout. The barns are the Ruins houses; red leaves drift
    across the middle yard."""
    m = Map("ruins_granary", "Ruins: Leaf Granary", "ruins", (-92, -14, -40), (92, 20, 40))
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Wall", texture="wall.png", tiles=0.3)
    m.material("Mat_Trim", texture="trim.png", tiles=0.3)
    m.material("Mat_Pillar", texture="pillar.png", tiles=0.5)
    m.material("Mat_Leaves", texture="leaves.png", tiles=0.6)
    m.material("Mat_Rail", "Color(0.55, 0.35, 0.65, 1)")
    m.material("Mat_Tie", "Color(0.3, 0.2, 0.35, 1)")
    m.material("Mat_Window", "Color(1, 0.8, 0.45, 1)", emission="Color(1, 0.7, 0.3, 1)", energy=2.0)
    P = {"floor": "Mat_Floor", "wall": "Mat_Wall", "trim": "Mat_Trim", "pillar": "Mat_Pillar",
         "cover": "Mat_Pillar", "rail": "Mat_Rail", "tie": "Mat_Tie",
         "light": "Color(0.75, 0.5, 1, 1)", "pad": "Color(0.8, 0.5, 1, 1)"}
    five_cp(m, P, "granary")
    for x, z, r in [(20, -14, 1.6), (-25, 13, 1.3), (8, 18, 1.5), (40, 22, 1.2), (-44, -24, 1.4), (62, -30, 1.3), (-62, 30, 1.3)]:
        m.d_sphere("LeafPile", r, (x, 0.15, z), "Mat_Leaves", squash=0.3)
    for zs in (-1, 1):
        m.d_box("BarnWindow", (16, 2.0, 0.2), (0, 6.2, zs * 23.85), "Mat_Window")
    m.sun = ((-62, 30, 0), "Color(0.75, 0.65, 1, 1)", 0.6, True)
    m.weather = "motes"
    m.weather_color = "Color(1, 0.7, 0.75, 1)"
    env = environment("Color(0.03, 0.012, 0.06, 1)", "Color(0.5, 0.38, 0.68, 1)", 0.8,
                      "Color(0.13, 0.07, 0.2, 1)", 0.008)
    return m, env


def build_snowdin_granary():
    """Snowdin, Granary layout: the warehouses are log sheds, the barns are
    Grillby's and the library."""
    m = Map("snowdin_granary", "Snowdin: Forest to Town", "snowdin", (-92, -14, -40), (92, 20, 40))
    m.material("Mat_Snow", "Color(0.82, 0.86, 0.95, 1)", texture="snow.png", tiles=0.2)
    m.material("Mat_SnowCap", "Color(0.85, 0.89, 0.97, 1)")
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Logs", texture="logs.png", tiles=0.35)
    m.material("Mat_Brick", texture="brick.png", tiles=0.3)
    m.material("Mat_Roof", texture="roof.png", tiles=0.35)
    m.material("Mat_Ice", texture="ice.png", tiles=0.15, rough=0.1)
    m.material("Mat_Pine", texture="pine.png", tiles=0.4)
    m.material("Mat_Bark", "Color(0.28, 0.18, 0.1, 1)")
    m.material("Mat_Rail", "Color(0.55, 0.38, 0.22, 1)")
    m.material("Mat_Tie", "Color(0.3, 0.2, 0.12, 1)")
    m.material("Mat_Window", "Color(1, 0.8, 0.45, 1)", emission="Color(1, 0.65, 0.3, 1)", energy=2.2)
    m.material("Mat_Gift1", "Color(0.85, 0.15, 0.2, 1)")
    m.material("Mat_Gift2", "Color(0.2, 0.6, 0.3, 1)")
    m.material("Mat_Gift3", "Color(0.25, 0.4, 0.85, 1)")
    m.material("Mat_Lamp", "Color(1, 0.85, 0.55, 1)", emission="Color(1, 0.75, 0.4, 1)", energy=3.0)
    m.material("Mat_Lights", "Color(1, 0.9, 0.4, 1)", emission="Color(1, 0.85, 0.3, 1)", energy=3.0)
    P = {"floor": "Mat_Snow", "wall": "Mat_Logs", "trim": "Mat_Wood", "pillar": "Mat_Logs",
         "cover": "Mat_Ice", "rail": "Mat_Rail", "tie": "Mat_Tie",
         "light": "Color(1, 0.8, 0.55, 1)", "pad": "Color(0.6, 0.85, 1, 1)"}
    five_cp(m, P, "granary")
    for zs in (-1, 1):
        m.d_box("BarnRoof", (28, 0.6, 16), (0, 8.3, zs * 31), "Mat_Roof")
        m.d_box("BarnWindow", (14, 1.6, 0.2), (0, 2.6, zs * 23.85), "Mat_Window")
    for sx in (-1, 1):
        m.d_box("ShedRoof", (17, 0.4, 27.6), (sx * 34, 7.7, 0), "Mat_Roof")
    for x, z in [(-74, 34), (74, -34), (-44, 34), (44, -34), (-20, -34), (20, 34)]:
        pine(m, x, z, 0.8, collide=False)

    # --- BLUE's half is the forest, RED's half is the town.
    # The forest: a dense treeline behind the BLUE base, drifts and a sentry
    # station, and a signpost pointing on toward town.
    for x, z in [(-90, -36), (-80, -36), (-68, -36), (-56, -36), (-90, 36), (-80, 36),
                 (-68, 36), (-56, 36), (-92, -22), (-92, 22), (-46, -37), (-46, 37),
                 (-74, -26), (-74, 26)]:
        pine(m, x, z, 1.1, collide=False)
    pine(m, -74, -20, 1.7)
    for x, z in [(-86, -24), (-60, 30), (-52, -30), (-44, 30)]:
        m.cyl("SnowDrift", 2.4, 1.2, (x, 0.6, z), "Mat_Snow", segments=10)
        m.d_sphere("DriftTop", 2.2, (x, 1.25, z), "Mat_SnowCap", squash=0.22)
    snow_sign(m, -52, 0.0, -9.0, yaw=180)
    m.box("SentryCounter", (4.2, 1.3, 1.4), (-64, 0.65, 24), "Mat_Wood")
    for px in (-66, -62):
        m.box("SentryPost", (0.3, 3.4, 0.3), (px, 1.7, 22.6), "Mat_Wood")
    m.d_box("SentryRoof", (4.8, 0.3, 3.4), (-64, 3.55, 23.2), "Mat_Roof")
    m.d_box("SentrySnow", (4.9, 0.16, 3.5), (-64, 3.76, 23.2), "Mat_SnowCap")
    m.omni("SentryLamp", (-64, 3.0, 23.5), "Color(1, 0.8, 0.5, 1)", 1.2, 10)

    # The town: the Gyftmas tree beside RED's last point, presents in the
    # snow, lamps along the street and warm shop windows on the gate wall.
    gift_tree(m, 63, 0.0, 26, s=0.8)
    gift_pile(m, 63, 0.0, 26, count=7, spread=4.6, seed=5)
    for x, z in [(48, -18), (48, 18), (58, -6), (58, 6)]:
        snow_lamp(m, x, 0.0, z)
    for z in (-12, 0, 12):
        m.d_box("ShopWindow", (0.25, 1.6, 3.0), (57.1, 2.4, z), "Mat_Window")
    m.d_box("TownBanner", (0.25, 1.4, 20.0), (57.1, 5.4, 0), "Mat_Window")
    for x, z, r in [(70, -22, 1.6), (70, 22, 1.4), (62, 30, 1.5), (58, -32, 1.2)]:
        m.d_sphere("GiftSnowPile", r, (x, 0.15, z), "Mat_SnowCap", squash=0.3)
    m.sun = ((-50, -35, 0), "Color(0.6, 0.7, 1, 1)", 0.3, True)
    m.weather = "snow"
    m.weather_color = "Color(1, 1, 1, 0.9)"
    env = environment("Color(0.03, 0.04, 0.1, 1)", "Color(0.45, 0.52, 0.8, 1)", 0.5,
                      "Color(0.12, 0.15, 0.28, 1)", 0.008, glow=0.8)
    return m, env


def build_new_home_granary():
    """New Home, Granary layout: grey stone barns either side of a courtyard
    that leads to the throne."""
    m = Map("new_home_granary", "New Home: Grey Granary", "newhome", (-92, -14, -40), (92, 20, 40))
    m.material("Mat_Stone", texture="stone.png", tiles=0.3)
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Street", texture="street.png", tiles=0.25)
    m.material("Mat_Roof", texture="roof.png", tiles=0.35)
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Gold", "Color(0.9, 0.75, 0.3, 1)", rough=0.4)
    m.material("Mat_Tie", "Color(0.35, 0.35, 0.35, 1)")
    m.material("Mat_Flower", "Color(1, 0.85, 0.2, 1)", emission="Color(1, 0.8, 0.1, 1)", energy=1.6)
    m.material("Mat_Leaf", "Color(0.25, 0.5, 0.2, 1)")
    m.material("Mat_Window", "Color(0.85, 0.85, 0.8, 1)", emission="Color(0.75, 0.75, 0.7, 1)", energy=1.4)
    P = {"floor": "Mat_Street", "wall": "Mat_Stone", "trim": "Mat_Floor", "pillar": "Mat_Stone",
         "cover": "Mat_Wood", "rail": "Mat_Gold", "tie": "Mat_Tie",
         "light": "Color(0.95, 0.95, 0.9, 1)", "pad": "Color(1, 0.85, 0.3, 1)"}
    five_cp(m, P, "granary")
    for zs in (-1, 1):
        m.d_box("BarnRoof", (28, 0.6, 16), (0, 8.3, zs * 31), "Mat_Roof")
        m.d_box("BarnWindow", (14, 1.6, 0.2), (0, 2.6, zs * 23.85), "Mat_Window")
        for sx in (-1, 1):
            bx, bz = sx * 62, zs * 32
            m.d_box("FlowerBed", (10, 0.08, 6), (bx, 0.05, bz), "Mat_Leaf")
            for i in range(14):
                fx = bx - 5 + ((i * 37) % 100) / 10.0
                fz = bz - 3 + ((i * 61) % 100) / 16.6
                m.d_sphere("Flower", 0.2, (fx, 0.25, fz), "Mat_Flower", squash=0.5)
    m.sun = ((-55, 140, 0), "Color(0.95, 0.95, 0.92, 1)", 0.9, True)
    m.weather = "dust"
    m.weather_color = "Color(0.9, 0.9, 0.9, 0.6)"
    env = environment("Color(0.12, 0.12, 0.13, 1)", "Color(0.62, 0.62, 0.64, 1)", 0.8,
                      "Color(0.3, 0.3, 0.32, 1)", 0.007, glow=0.5)
    return m, env


def build_waterfall_badlands():
    """Waterfall, Badlands layout: the pit is a glowing chasm under the
    middle bridge; the spires are crystal-capped rock."""
    m = Map("waterfall_badlands", "Waterfall: Echo Chasm", "waterfall", (-92, -14, -40), (92, 20, 40))
    m.material("Mat_Rock", texture="rock.png", tiles=0.25)
    m.material("Mat_Cliff", texture="cliff.png", tiles=0.2)
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Tie", "Color(0.25, 0.2, 0.3, 1)")
    m.material("Mat_Water", "Color(0.15, 0.45, 0.85, 0.55)", emission="Color(0.05, 0.25, 0.6, 1)", energy=0.8,
               alpha=True)
    m.material("Mat_Crystal", "Color(0.6, 0.85, 1, 1)", emission="Color(0.45, 0.75, 1, 1)", energy=3.5)
    m.material("Mat_Echo", "Color(0.45, 0.85, 1, 1)", emission="Color(0.3, 0.75, 1, 1)", energy=2.6)
    m.material("Mat_Stem", "Color(0.12, 0.35, 0.45, 1)")
    P = {"floor": "Mat_Floor", "wall": "Mat_Cliff", "trim": "Mat_Wood", "pillar": "Mat_Rock",
         "cover": "Mat_Rock", "rail": "Mat_Wood", "tie": "Mat_Tie",
         "light": "Color(0.45, 0.75, 1, 1)", "pad": "Color(0.4, 0.8, 1, 1)"}
    five_cp(m, P, "badlands")
    m.d_box("ChasmWater", (19.8, 0.06, 51.8), (0, -3.9, 0), "Mat_Water")
    for sx in (-1, 1):
        m.d_prism("SpireCrystal", (1.4, 3.2, 1.4), (sx * 34, 6.2, -5.5), "Mat_Crystal", rot=(0, 30, 8))
        m.d_prism("SpireCrystal", (1.0, 2.4, 1.0), (sx * 34, 5.8, 5.5), "Mat_Crystal", rot=(0, 60, -8))
        for x, z in [(18, 34), (40, -34), (60, 32), (26, -10), (50, 12)]:
            m.d_cyl("EchoStem", 0.07, 1.1, (sx * x, 0.55, sx * z), "Mat_Stem", segments=6)
            m.d_sphere("EchoBloom", 0.32, (sx * x, 1.2, sx * z), "Mat_Echo", squash=0.6)
    m.sun = ((-70, 20, 0), "Color(0.45, 0.6, 1, 1)", 0.35, True)
    m.weather = "motes"
    m.weather_color = "Color(0.55, 0.85, 1, 1)"
    env = environment("Color(0.01, 0.015, 0.05, 1)", "Color(0.32, 0.45, 0.85, 1)", 0.85,
                      "Color(0.05, 0.1, 0.25, 1)", 0.01, glow=0.9)
    return m, env


def build_judgement_badlands():
    """Judgement Hall, Badlands layout: golden spires, a balcony bridge over a
    sunken court, stained glass along both long walls."""
    m = Map("judgement_badlands", "Judgement Hall: Golden Spires", "judgement", (-92, -14, -40), (92, 20, 40))
    m.material("Mat_Tiles", texture="tiles.png", tiles=0.25, rough=0.35)
    m.material("Mat_Wall", texture="wall.png", tiles=0.25)
    m.material("Mat_Pillar", texture="pillar.png", tiles=0.4)
    m.material("Mat_Trim", texture="trim.png", tiles=0.3)
    m.material("Mat_Rail", "Color(0.75, 0.6, 0.3, 1)", rough=0.4)
    m.material("Mat_Tie", "Color(0.5, 0.4, 0.2, 1)")
    m.material("Mat_Glass", "Color(1, 0.85, 0.35, 1)", emission="Color(1, 0.75, 0.25, 1)", energy=3.0)
    m.material("Mat_GlassDark", "Color(0.85, 0.55, 0.15, 1)", emission="Color(0.8, 0.45, 0.1, 1)", energy=2.0)
    P = {"floor": "Mat_Tiles", "wall": "Mat_Wall", "trim": "Mat_Trim", "pillar": "Mat_Pillar",
         "cover": "Mat_Trim", "rail": "Mat_Rail", "tie": "Mat_Tie",
         "light": "Color(1, 0.8, 0.45, 1)", "pad": "Color(1, 0.8, 0.4, 1)"}
    five_cp(m, P, "badlands")
    for zs in (-1, 1):
        for x in range(-77, 78, 11):
            m.d_box("Glass", (7.0, 5.6, 0.2), (x, 7.4, zs * 37.9), "Mat_Glass")
            m.d_box("GlassBar", (7.0, 0.22, 0.26), (x, 7.4, zs * 37.8), "Mat_GlassDark")
            m.d_box("GlassBarV", (0.22, 5.6, 0.26), (x, 7.4, zs * 37.8), "Mat_GlassDark")
        m.spot("WindowBeam", (zs * 16, 12, zs * 35), (-50, 0 if zs == 1 else 180, 0),
               "Color(1, 0.75, 0.35, 1)", 6.0, 30.0, 28.0, shadow=(zs == 1))
    m.sun = ((-25, -20, 0), "Color(1, 0.72, 0.38, 1)", 1.4, True)
    m.weather = "dust"
    m.weather_color = "Color(1, 0.85, 0.5, 0.7)"
    env = environment("Color(0.35, 0.22, 0.1, 1)", "Color(0.85, 0.65, 0.4, 1)", 0.7,
                      "Color(0.6, 0.42, 0.2, 1)", 0.006, glow=0.8)
    return m, env


def capture_pad(m, x, z, y, radius, P):
    """The visible capture zone, flush with the floor at [y]: a glowing ring
    at the edge, a filled disc, and four short posts so the zone reads from
    across the map. (Nothing solid: fighters can't walk up even a small step,
    only jump it, and bots never would.)"""
    top = y
    m.d_cyl("PointRing", radius, 0.04, (x, top + 0.02, z), "Mat_PointRing", segments=32)
    m.d_cyl("PointInner", radius - 0.5, 0.05, (x, top + 0.025, z), P["floor"], segments=32)
    m.d_cyl("PointCore", 1.2, 0.06, (x, top + 0.03, z), "Mat_PointRing", segments=16)
    for k in range(4):
        a = math.radians(45 + k * 90)
        m.d_cyl("PointPost", 0.14, 1.4, (x + math.cos(a) * (radius + 0.2), top + 0.7, z + math.sin(a) * (radius + 0.2)),
                P["rail"], segments=6)
        m.d_sphere("PointPostLight", 0.2, (x + math.cos(a) * (radius + 0.2), top + 1.5, z + math.sin(a) * (radius + 0.2)),
                   "Mat_PointRing")


# =========================================================== PAYLOAD MAPS
#
# Built for Payload only. A long one-way route from BLUE's spawn to RED's
# terrace, with the cart track laid into the floor so you can always see where
# it goes. Two checkpoints (gates over the track) split it into three stages.
# Spawns are tagged by team and stage, so the fight moves with the cart:
#   * BLUE gets a forward spawn room behind each checkpoint once it is taken;
#   * RED spawns close to the front early on and falls back as the cart
#     advances, ending on the terrace where the route finishes.
# Defenders get high ground beside every stage; attackers get cover and a
# flank. Nothing solid is allowed on the route (check_route_clear).

_FACE_FWD = {0: (0, -1), 90: (-1, 0), 180: (0, 1), 270: (1, 0)}


def spawn_room(m, cx, cz, face, team, stage, P, y=0.0, heal=True):
    """A three-sided shelter, open toward [face], with six spawns."""
    fx, fz = _FACE_FWD[face]
    lx, lz = -fz, fx          # lateral (across the room)
    wall = P["wall"]
    tc = "Mat_TeamBlue" if team == "blue" else "Mat_TeamRed"
    h = 4.0
    # Back wall (10 wide) and two side walls (8 deep).
    bx, bz = cx - fx * 4.0, cz - fz * 4.0
    m.box("SpawnWall", (abs(lx) * 10 + abs(fx) * 0.6, h, abs(lz) * 10 + abs(fz) * 0.6), (bx, y + h / 2, bz), wall)
    for side in (-1, 1):
        sx, sz = cx + lx * 5.0 * side, cz + lz * 5.0 * side
        m.box("SpawnWall", (abs(fx) * 8 + abs(lx) * 0.6, h, abs(fz) * 8 + abs(lz) * 0.6), (sx, y + h / 2, sz), wall)
    m.box("SpawnRoof", (abs(lx) * 10.6 + abs(fx) * 8.6, 0.4, abs(lz) * 10.6 + abs(fz) * 8.6), (cx, y + h + 0.2, cz), wall)
    m.d_box("SpawnFloor", (abs(lx) * 9 + abs(fx) * 7, 0.04, abs(lz) * 9 + abs(fz) * 7), (cx, y + 0.03, cz), tc)
    m.d_box("SpawnSign", (abs(lx) * 10 + abs(fx) * 0.3, 0.45, abs(lz) * 10 + abs(fz) * 0.3),
            (cx + fx * 4.0, y + h - 0.3, cz + fz * 4.0), tc)
    m.omni("SpawnLight", (cx, y + 3.2, cz), "Color(0.4, 0.6, 1, 1)" if team == "blue" else "Color(1, 0.45, 0.4, 1)", 1.4, 10)
    for d in (-1.5, 1.5):
        for l in (-3.0, 0.0, 3.0):
            m.spawn(cx + lx * l + fx * d, cz + lz * l + fz * d, y=y + 0.05, face=face, team=team, stage=stage)
    if heal:
        m.pickup("nice_cream", cx - fx * 2.8, cz - fz * 2.8, y)


def checkpoint_gate(m, x, z, along_x, P, y=0.0):
    """Two pillars and a lit beam over the track, high enough to walk and
    push the cart under."""
    for side in (-1, 1):
        px, pz = (x, z + side * 5.5) if along_x else (x + side * 5.5, z)
        m.box("GatePillar", (1.2, 7.0, 1.2), (px, y + 3.5, pz), P["pillar"])
    span = (1.0, 0.8, 12.2) if along_x else (12.2, 0.8, 1.0)
    m.box("GateBeam", span, (x, y + 7.4, z), P["pillar"])
    m.d_box("GateSign", (span[0] * 0.98, 0.4, span[2] * 0.98) if True else span, (x, y + 6.8, z), "Mat_Checkpoint")
    m.d_box("GateStripe", (1.2 if along_x else 7.0, 0.05, 7.0 if along_x else 1.2), (x, y + 0.04, z), "Mat_Checkpoint")
    m.omni("GateLight", (x, y + 5.5, z), "Color(1, 0.95, 0.5, 1)", 1.3, 12)


def lay_track(m, P):
    """Rails and sleepers along the cart route (decor, no collision)."""
    route = m.cart_route
    for a, b in zip(route, route[1:]):
        dx, dy, dz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
        flat = math.hypot(dx, dz)
        # Rollback slopes get warning-striped sleepers.
        tie_mat = "Mat_Checkpoint" if a[4] else P["tie"]
        if flat < 0.01:
            continue
        ux, uz = dx / flat, dz / flat
        nx, nz = -uz, ux
        yaw = math.degrees(math.atan2(-dx, -dz))
        pitch = math.degrees(math.atan2(dy, flat))
        mid = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2)
        length = math.hypot(flat, dy)
        for side in (-1, 1):
            m.d_box("Rail", (0.16, 0.12, length), (mid[0] + nx * 0.85 * side, mid[1] + 0.08, mid[2] + nz * 0.85 * side),
                    P["rail"], rot=(pitch, yaw, 0))
        steps = int(flat / 1.6)
        for i in range(steps + 1):
            t = i / max(steps, 1)
            m.d_box("Sleeper", (2.4, 0.06, 0.32), (a[0] + dx * t, a[1] + dy * t + 0.035, a[2] + dz * t),
                    tie_mat if i % 2 == 0 else P["tie"], rot=(pitch, yaw, 0))
    end = route[-1]
    m.d_cyl("GoalPit", 2.2, 0.06, (end[0], end[1] + 0.04, end[2]), "Mat_Checkpoint", segments=24)


def check_spawns_clear(m):
    """Fails the build if a spawn stands inside something solid."""
    bad = []
    for x, y, z, face, team, stage in m.spawns:
        for name, shape, size, rot, pos, mat in m.solids:
            if shape == "cylinder":
                r, h = size[0], size[1]
                if pos[1] - h / 2 < y + 1.7 and pos[1] + h / 2 > y + 0.2 and math.hypot(x - pos[0], z - pos[2]) < r + 0.5:
                    bad.append((x, z, name))
                continue
            if shape != "box":
                continue
            if pos[1] - size[1] / 2 < y + 1.7 and pos[1] + size[1] / 2 > y + 0.2 \
                    and abs(x - pos[0]) < size[0] / 2 + 0.5 and abs(z - pos[2]) < size[2] / 2 + 0.5:
                bad.append((x, z, name))
    if bad:
        raise SystemExit("[%s] spawns inside solids: %s" % (m.id, bad))


def payload_shell(m, P, x_half, z_half, hole=None, hole_depth=4.0):
    """Floor, outer walls and shared materials. [hole] = (x0, x1, z0, z1)
    leaves a pit [hole_depth] deep in the floor (the floor is thick enough
    that the pit has solid sides)."""
    if hole is None:
        m.block("Floor", -x_half, x_half, -z_half, z_half, -hole_depth, 0, P["floor"])
    else:
        hx0, hx1, hz0, hz1 = hole
        m.block("Floor_W", -x_half, hx0, -z_half, z_half, -hole_depth, 0, P["floor"])
        m.block("Floor_E", hx1, x_half, -z_half, z_half, -hole_depth, 0, P["floor"])
        m.block("Floor_N", hx0, hx1, -z_half, hz0, -hole_depth, 0, P["floor"])
        m.block("Floor_S", hx0, hx1, hz1, z_half, -hole_depth, 0, P["floor"])
        m.block("Floor_Pit", hx0, hx1, hz0, hz1, -hole_depth - 1, -hole_depth, P["floor"])
    m.block("Wall_N", -x_half - 2, x_half + 2, -z_half - 2, -z_half, 0, 12, P["wall"])
    m.block("Wall_S", -x_half - 2, x_half + 2, z_half, z_half + 2, 0, 12, P["wall"])
    m.block("Wall_W", -x_half - 2, -x_half, -z_half, z_half, 0, 12, P["wall"])
    m.block("Wall_E", x_half, x_half + 2, -z_half, z_half, 0, 12, P["wall"])
    m.material("Mat_TeamBlue", "Color(0.3, 0.55, 1, 1)", emission="Color(0.25, 0.5, 1, 1)", energy=1.4)
    m.material("Mat_TeamRed", "Color(1, 0.3, 0.3, 1)", emission="Color(1, 0.25, 0.2, 1)", energy=1.4)
    m.material("Mat_Checkpoint", "Color(1, 0.95, 0.4, 1)", emission="Color(1, 0.9, 0.3, 1)", energy=2.2)


def platform(m, name, x0, x1, z0, z1, top, P, ramp=None, base=0.0):
    """Raised high ground [top] metres above [base]. ramp = (foot_x, foot_z,
    yaw, run, width), its foot at [base]."""
    m.block(name, x0, x1, z0, z1, base, base + top, P["trim"])
    if ramp:
        fx, fz, yaw, run, width = ramp
        m.ramp(name + "Ramp", (fx, base, fz), yaw, run, top, width, P["trim"])


def bridge(m, name, x0, x1, z0, z1, P, ramps=(), base=0.0):
    """A walkway over the track; underside 4.6 m above [base] so the cart
    passes under it."""
    m.block(name, x0, x1, z0, z1, base + 4.6, base + 5.2, P["trim"])
    for fx, fz, yaw, run, width in ramps:
        m.ramp(name + "Ramp", (fx, base, fz), yaw, run, 5.2, width, P["trim"])


def finish_payload(m, P):
    lay_track(m, P)
    m.check_route_clear()
    check_spawns_clear(m)


def build_hotland_core():
    """MTT Resort to the CORE, laid out after TF2's Badwater Basin.

    The cart starts under the neon of MTT Resort and rolls through Hotland into
    the CORE.
    A  - out of the resort's red carpet, through the lab yard under RED's cliff
         house.
    B  - up the rollback hill onto the plateau, past the two-storey B house.
    C  - down the far side, past the spiral tower, to the C yard.
    D  - across the basin, through the CORE's arch and down into its pit,
         where the cart is dropped. RED's last spawn looks down on it."""
    m = Map("hotland_core", "MTT Resort to the CORE", "hotland", (-102, -14, -52), (102, 24, 52))
    m.material("Mat_Rock", texture="rock.png", tiles=0.2)
    m.material("Mat_Floor", texture="floor.png", tiles=0.25, rough=0.6)
    m.material("Mat_Metal", texture="metal.png", tiles=0.3, rough=0.5)
    m.material("Mat_Grate", texture="grate.png", tiles=0.35)
    m.material("Mat_Pipe", texture="pipe.png", tiles=0.5)
    m.material("Mat_Rail", "Color(0.75, 0.75, 0.8, 1)", rough=0.3)
    m.material("Mat_Tie", "Color(0.25, 0.2, 0.2, 1)")
    m.material("Mat_Magma", "Color(1, 0.4, 0.1, 1)", emission="Color(1, 0.35, 0.05, 1)", energy=3.0)
    m.material("Mat_Core", "Color(0.95, 0.85, 0.6, 1)", emission="Color(1, 0.75, 0.3, 1)", energy=2.5)
    m.material("Mat_Window", "Color(0.6, 0.9, 1, 1)", emission="Color(0.5, 0.85, 1, 1)", energy=1.8)
    m.material("Mat_Neon", "Color(1, 0.35, 0.6, 1)", emission="Color(1, 0.2, 0.5, 1)", energy=4.0)
    m.material("Mat_Carpet", "Color(0.55, 0.08, 0.12, 1)", rough=1.0)
    m.material("Mat_CorePanel", "Color(0.35, 0.85, 0.9, 1)", emission="Color(0.25, 0.8, 0.9, 1)",
               energy=2.6)
    P = {"floor": "Mat_Floor", "wall": "Mat_Rock", "trim": "Mat_Metal", "pillar": "Mat_Metal",
         "rail": "Mat_Rail", "tie": "Mat_Tie"}
    payload_shell(m, P, 100, 50, hole=(70, 86, 26, 42))

    # --- the route (BLUE -> RED). Four stages, three checkpoints.
    m.cart(-86, -30)
    m.cart(-46, -30, checkpoint=True)               # A
    m.cart(-34, -30, rollback=True)                 # foot of the B hill
    m.cart(-34, -6, y=4)
    m.cart(-34, 6, y=4)
    m.cart(-20, 6, y=4, checkpoint=True)            # B
    m.cart(0, 6, y=4)
    m.cart(16, 6)
    m.cart(16, 34)
    m.cart(34, 34, checkpoint=True)                 # C
    m.cart(62, 34)
    m.cart(70, 34)
    m.cart(82, 34, y=-4)                            # D: into the pit
    checkpoint_gate(m, -46, -30, True, P)
    checkpoint_gate(m, -20, 6, True, P, y=4)
    checkpoint_gate(m, 34, 34, True, P)

    # --- terrain: the B plateau, its ramps, and RED's balcony over the pit
    m.block("Plateau", -44, 0, -6, 22, 0, 4, "Mat_Rock")
    m.ramp("HillRamp", (-34, 0, -30), 180, 24, 4, 8, "Mat_Grate")      # the rollback hill
    m.ramp("DownRamp", (16, 0, 6), 90, 16, 4, 8, "Mat_Grate")
    m.ramp("PlateauRampN", (-10, 0, -14), 180, 8, 4, 5, "Mat_Grate")
    m.ramp("PlateauRampS", (-40, 0, 30), 0, 8, 4, 5, "Mat_Grate")
    m.ramp("PitRamp", (80, -4, 34), 90, 10, 4, 8, "Mat_Grate")
    m.block("Balcony", 86, 100, 0, 50, 0, 5, "Mat_Metal")
    m.ramp("BalconyRampN", (76, 0, 5), 270, 10, 5, 6, "Mat_Grate")
    m.ramp("BalconyRampS", (76, 0, 47), 270, 10, 5, 5, "Mat_Grate")
    m.pad((84, -4, 40), (92, 5.1, 44), apex=3.0, color="Color(1, 0.6, 0.2, 1)")

    # --- spawns: BLUE moves up after each checkpoint, RED falls back
    spawn_room(m, -94, -30, 270, "blue", 0, P)
    spawn_room(m, -62, -12, 270, "blue", 1, P)
    spawn_room(m, -24, 34, 270, "blue", 2, P)
    spawn_room(m, 24, 45, 0, "blue", 3, P)
    spawn_room(m, -20, -40, 90, "red", 0, P)
    spawn_room(m, 10, -20, 90, "red", 1, P)
    spawn_room(m, 40, -8, 90, "red", 2, P)
    spawn_room(m, 94, 34, 90, "red", 9, P, y=5)

    # --- stage A: lab, RED's cliff house over the yard
    m.block("Lab", -84, -70, -16, -8, 0, 6, "Mat_Metal")
    m.d_box("LabWindow", (12, 2, 0.2), (-77, 3.5, -7.85), "Mat_Window")
    platform(m, "CliffHouse", -70, -54, -48, -40, 4.5, P, ramp=(-80, -44, 270, 10, 4))
    m.ramp("CliffHouseRampE", (-44, 0, -44), 90, 10, 4.5, 4, "Mat_Grate")
    m.box("HutWall", (16, 3, 0.6), (-62, 6.0, -47.7), "Mat_Rock")
    m.box("HutWall", (0.6, 3, 6), (-69.7, 6.0, -45), "Mat_Rock")
    m.d_box("HutRoof", (16.6, 0.3, 4), (-62, 7.6, -46), "Mat_Metal")
    m.box("Crate", (3, 2.2, 3), (-66, 1.1, -21), "Mat_Grate")
    m.box("Crate", (3, 2.2, 3), (-56, 1.1, -38), "Mat_Grate")
    m.d_cyl("Vent", 2.6, 0.05, (-74, 0.03, -40), "Mat_Magma", segments=16)

    # --- stage B: the two-storey B house on the plateau (door in front and back)
    m.wall_x("BHouse", 13.5, -30, -14, 5, 0.6, "Mat_Metal", gaps=[(-22, 2.8)], y0=4)
    m.wall_x("BHouse", 21.5, -30, -14, 5, 0.6, "Mat_Metal", gaps=[(-22, 2.8)], y0=4)
    m.wall_z("BHouse", -30, 13.5, 21.5, 5, 0.6, "Mat_Metal", y0=4)
    m.wall_z("BHouse", -14, 13.5, 21.5, 5, 0.6, "Mat_Metal", gaps=[(17.5, 2.4)], y0=4)
    m.block("BHouseRoof", -30.3, -13.7, 13.2, 21.8, 9, 9.5, "Mat_Metal")
    m.pad((-36, 4, 17.5), (-26, 9.6, 17.5), apex=2.0, color="Color(1, 0.6, 0.2, 1)")
    m.d_box("BHouseWindow", (6, 1.4, 0.2), (-26, 6.6, 13.15), "Mat_Window")
    m.box("Crate", (3, 2.2, 3), (-6, 5.1, -2), "Mat_Grate")
    m.box("Crate", (3, 2.2, 3), (8, 1.1, 16), "Mat_Grate")

    # --- stage C: spiral tower and the C house
    platform(m, "SpiralTower", 24, 34, 14, 24, 4, P, ramp=(41, 19, 90, 7, 4))
    m.block("CHouse", 40, 56, 42, 49, 0, 6, "Mat_Metal")
    m.d_box("CHouseWindow", (12, 1.6, 0.2), (48, 3.2, 41.85), "Mat_Window")
    m.box("Crate", (3, 2.2, 3), (60, 1.1, 22), "Mat_Grate")
    m.box("Crate", (3, 2.2, 3), (60, 1.1, 46), "Mat_Grate")

    # --- the basin: a catwalk to the balcony, the CORE behind it
    m.block("Catwalk", 46, 86, 10, 14, 4.4, 5.0, "Mat_Grate")
    for x in (50, 62, 74):
        m.box("CatwalkPost", (0.6, 4.4, 0.6), (x, 2.2, 12), "Mat_Metal")
    m.ramp("CatwalkRamp", (36, 0, 12), 270, 10, 5, 4, "Mat_Grate")
    m.d_cyl("CoreTower", 3.0, 20.0, (97, 15, 8), "Mat_Core", segments=16)
    m.d_cyl("CoreRing", 4.2, 0.6, (97, 10.0, 8), "Mat_Metal", segments=16)
    m.d_cyl("CoreRing", 4.2, 0.6, (97, 17.0, 8), "Mat_Metal", segments=16)
    m.d_cyl("PitGlow", 6.0, 0.05, (78, -3.95, 34), "Mat_Magma", segments=20)
    m.omni("CoreLight", (92, 10, 8), "Color(1, 0.8, 0.4, 1)", 3.0, 30)
    m.omni("PitLight", (78, -1, 34), "Color(1, 0.45, 0.15, 1)", 2.4, 14)

    # --- the START of the delivery: MTT Resort, behind BLUE's first spawn.
    # A lit front with its neon sign, a canopy, and a red carpet running out to
    # where the cart is waiting.
    m.block("ResortFront", -100, -92, -50, -38, 0, 14, "Mat_Metal")
    m.d_box("ResortCanopy", (8.6, 0.4, 13), (-92, 6.4, -44), "Mat_Metal")
    m.d_box("ResortSign", (0.35, 2.6, 9.0), (-91.8, 9.2, -44), "Mat_Neon")
    m.d_box("ResortSignBar", (0.45, 0.4, 11.0), (-91.8, 11.0, -44), "Mat_Neon")
    for z in (-48, -40):
        m.d_box("ResortWindow", (0.25, 1.8, 4.0), (-91.8, 3.6, z), "Mat_Neon")
    m.d_cyl("ResortSpire", 0.3, 7.0, (-96, 17.5, -44), "Mat_Metal", segments=6)
    m.d_sphere("ResortBulb", 0.5, (-96, 21.2, -44), "Mat_Neon")
    m.d_box("ResortCarpet", (20, 0.05, 3.4), (-80, 0.04, -30), "Mat_Carpet")
    for z in (-26, -34):
        m.d_box("ResortRope", (18, 0.07, 0.09), (-80, 0.95, z), "Mat_Neon")
        for i in range(5):
            m.d_cyl("ResortPost", 0.09, 0.95, (-88 + i * 4, 0.47, z), "Mat_Neon", segments=6)
    m.omni("ResortGlow", (-90, 6.0, -34), "Color(1, 0.35, 0.55, 1)", 2.4, 20)

    # --- the END: the CORE's mouth. An arch over the track, a teal-lit door at
    # the bottom of the pit, and a billboard over the C house on the way.
    for z in (26, 42):
        m.block("CoreArch", 62, 66, z - 1.5, z + 1.5, 0, 9, "Mat_Metal")
    m.block("CoreArchBeam", 62, 66, 24.5, 43.5, 9, 10.5, "Mat_Metal")
    m.d_box("CoreArchLight", (0.4, 0.5, 17), (61.8, 8.6, 34), "Mat_CorePanel")
    m.d_box("CoreDoor", (0.12, 4.0, 8.0), (85.92, -1.6, 34), "Mat_CorePanel")
    m.d_box("CoreDoorFrame", (0.08, 5.0, 10.0), (85.98, -1.0, 34), "Mat_Core")
    m.d_cyl("CorePitRing", 2.6, 0.06, (82, -3.9, 34), "Mat_CorePanel", segments=20)
    m.omni("CoreDoorLight", (84, 1.0, 34), "Color(0.45, 0.95, 1, 1)", 2.6, 16)
    # The CORE end is lit teal, against the red of Hotland, so the last stage
    # reads as a different place from the resort the cart started at.
    m.omni("CorePitGlow", (82, 1.0, 34), "Color(0.4, 0.9, 1, 1)", 2.8, 22)
    m.omni("CoreArchGlow", (64, 6.0, 34), "Color(0.35, 0.85, 1, 1)", 2.2, 24)
    m.omni("CoreBasinGlow", (74, 2.0, 22), "Color(0.3, 0.8, 1, 1)", 1.6, 18)
    for z in (28, 40):
        m.d_box("CoreFloorStrip", (16, 0.05, 0.5), (74, 0.04, z), "Mat_CorePanel")
    m.d_box("MTTBillboard", (10, 3.0, 0.4), (48, 7.4, 41.8), "Mat_Neon")
    m.d_box("MTTBillboardFrame", (11, 3.6, 0.3), (48, 7.4, 42.1), "Mat_Metal")
    m.d_box("LavaChannel", (26, 0.06, 3.0), (72, 0.04, 46), "Mat_Magma")
    m.d_box("LavaChannel", (18, 0.06, 2.4), (14, 0.04, -32), "Mat_Magma")

    m.pickup("sea_tea", -62, -44, 4.5)
    m.pickup("determination", -22, 17.5, 4)
    m.pickup("temmie_armor", 66, 12, 5.0)
    for x, z, y in [(-76, -20, 0), (-40, -38, 0), (-6, 14, 4), (34, 44, 0), (50, 22, 0), (76, 14, 0)]:
        m.pickup("candy", x, z, y)

    for x, z, y in [(-66, -30, 0), (-34, -18, 2), (-20, 6, 4), (8, 6, 2), (16, 20, 0), (34, 34, 0), (60, 34, 0)]:
        m.omni("RouteLight", (x, y + 6, z), "Color(1, 0.6, 0.35, 1)", 1.4, 18)
    m.sun = ((-48, -30, 0), "Color(1, 0.62, 0.4, 1)", 0.7, True)
    m.weather = "motes"
    m.weather_color = "Color(1, 0.55, 0.2, 1)"
    finish_payload(m, P)
    env = environment("Color(0.12, 0.03, 0.02, 1)", "Color(0.7, 0.42, 0.32, 1)", 0.75,
                      "Color(0.35, 0.1, 0.05, 1)", 0.006, glow=0.9)
    return m, env


def build_snowdin_delivery():
    """Snowdin: Forest to Town, laid out after TF2's Upward.

    The cart starts in the pines of the Snowdin Forest and ends under the
    Gyftmas tree in the town square. Uphill all the way: three rising levels
    joined by rollback ramps (the striped stretches of track), then the last
    climb up the town's terrace.
    A - up out of the forest onto the town level, past Papyrus's house.
    B - under Papyrus's bridge, along the lookout, up the second slope.
    C - along the ridge past the watchtower.
    D - up the terrace ramp into the square, at the foot of the gift tree."""
    m = Map("snowdin_delivery", "Snowdin: Gyftmas Run", "snowdin", (-102, -14, -52), (102, 24, 52))
    m.material("Mat_Snow", "Color(0.82, 0.86, 0.95, 1)", texture="snow.png", tiles=0.2)
    m.material("Mat_SnowCap", "Color(0.85, 0.89, 0.97, 1)")
    m.material("Mat_Wood", texture="wood.png", tiles=0.35)
    m.material("Mat_Logs", texture="logs.png", tiles=0.35)
    m.material("Mat_Brick", texture="brick.png", tiles=0.3)
    m.material("Mat_Roof", texture="roof.png", tiles=0.35)
    m.material("Mat_Ice", texture="ice.png", tiles=0.15, rough=0.1)
    m.material("Mat_Pine", texture="pine.png", tiles=0.4)
    m.material("Mat_Bark", "Color(0.28, 0.18, 0.1, 1)")
    m.material("Mat_Rail", "Color(0.55, 0.38, 0.22, 1)")
    m.material("Mat_Tie", "Color(0.3, 0.2, 0.12, 1)")
    m.material("Mat_Window", "Color(1, 0.8, 0.45, 1)", emission="Color(1, 0.65, 0.3, 1)", energy=2.2)
    m.material("Mat_Gift1", "Color(0.85, 0.15, 0.2, 1)")
    m.material("Mat_Gift2", "Color(0.2, 0.6, 0.3, 1)")
    m.material("Mat_Gift3", "Color(0.25, 0.4, 0.85, 1)")
    m.material("Mat_Lamp", "Color(1, 0.85, 0.55, 1)", emission="Color(1, 0.75, 0.4, 1)", energy=3.0)
    m.material("Mat_Lights", "Color(1, 0.9, 0.4, 1)", emission="Color(1, 0.85, 0.3, 1)", energy=3.0)
    m.material("Mat_Rocket", "Color(0.85, 0.2, 0.2, 1)", rough=0.4)
    m.material("Mat_RocketFin", "Color(0.9, 0.9, 0.95, 1)", rough=0.4)
    P = {"floor": "Mat_Snow", "wall": "Mat_Logs", "trim": "Mat_Wood", "pillar": "Mat_Logs",
         "rail": "Mat_Rail", "tie": "Mat_Tie"}
    payload_shell(m, P, 100, 50)

    m.cart(-86, 10)
    m.cart(-64, 10, rollback=True)                  # first slope
    m.cart(-46, 10, y=3)
    m.cart(-36, 10, y=3, checkpoint=True)           # A
    m.cart(-20, 10, y=3)
    m.cart(-20, -24, y=3)
    m.cart(10, -24, y=3, rollback=True)             # second slope
    m.cart(28, -24, y=6)
    m.cart(38, -24, y=6, checkpoint=True)           # B
    m.cart(50, -24, y=6)
    m.cart(50, 10, y=6, checkpoint=True)            # C
    m.cart(50, 20, y=6)
    m.cart(66, 20, y=6, rollback=True)              # the silo climb
    m.cart(66, -4, y=10)
    m.cart(66, -12, y=10)
    m.cart(80, -12, y=10)                           # D: the rocket
    checkpoint_gate(m, -36, 10, True, P, y=3)
    checkpoint_gate(m, 38, -24, True, P, y=6)
    checkpoint_gate(m, 50, 10, False, P, y=6)

    # --- three levels and the silo, joined by ramps
    m.block("TownLevel", -46, 28, -50, 50, 0, 3, "Mat_Snow")
    m.block("RidgeLevel", 28, 100, -50, 50, 0, 6, "Mat_Snow")
    m.block("Silo", 58, 96, -36, -4, 6, 10, "Mat_Brick")
    m.ramp("SlopeRamp1", (-64, 0, 10), 270, 18, 3, 8, "Mat_Wood")
    m.ramp("SlopeRamp2", (10, 3, -24), 270, 18, 3, 8, "Mat_Wood")
    m.ramp("SiloRamp", (66, 6, 20), 0, 24, 4, 8, "Mat_Wood")
    m.ramp("SideRamp", (-64, 0, -30), 270, 18, 3, 6, "Mat_Wood")
    m.ramp("SideRamp", (-64, 0, 40), 270, 18, 3, 6, "Mat_Wood")
    m.ramp("SideRamp", (10, 3, 30), 270, 18, 3, 6, "Mat_Wood")
    m.ramp("SideRamp", (10, 3, -44), 270, 18, 3, 6, "Mat_Wood")
    m.ramp("SiloSideRamp", (82, 6, 4), 0, 8, 4, 5, "Mat_Wood")
    m.ramp("SiloSideRamp", (78, 6, -46), 180, 10, 4, 5, "Mat_Wood")

    spawn_room(m, -94, 10, 270, "blue", 0, P)
    spawn_room(m, -40, -20, 270, "blue", 1, P, y=3)
    spawn_room(m, 36, -42, 180, "blue", 2, P, y=6)
    spawn_room(m, 36, 30, 270, "blue", 3, P, y=6)
    spawn_room(m, -4, 24, 90, "red", 0, P, y=3)
    spawn_room(m, 40, -2, 90, "red", 1, P, y=6)
    spawn_room(m, 62, 40, 0, "red", 2, P, y=6)
    spawn_room(m, 88, -26, 90, "red", 9, P, y=10)

    # stage A: the forest floor, the BLUE spawn in the pines, and the sentry
    # station where the trees give way to town.
    m.block("SentryStation", -78, -72, -6, -2, 0, 2.2, "Mat_Wood")
    m.d_box("SentryRoof", (7, 0.3, 5), (-75, 3.4, -4), "Mat_Roof")
    m.d_box("SentrySnow", (7.1, 0.16, 5.1), (-75, 3.62, -4), "Mat_SnowCap")
    m.box("Crate", (3, 2, 3), (-72, 1.0, 20), "Mat_Wood")
    for x, z in [(-98, -36), (-90, 30), (-82, -46), (-80, 44), (-70, -46), (-66, 44),
                 (-56, 34), (-56, -46), (-46, 44), (-90, -46), (-100, 0)]:
        pine(m, x, z, 1.05)
    pine(m, -88, 26, 1.5)
    snow_sign(m, -80, 0.0, 0.0, yaw=90)
    # Papyrus's house on the town level, roof reachable from behind
    m.block("PapyrusHouse", -40, -28, 20, 30, 3, 8, "Mat_Brick")
    m.d_box("PapyrusRoof", (13, 0.4, 11), (-34, 8.3, 25), "Mat_Roof")
    m.d_box("PapyrusWindow", (6, 1.4, 0.2), (-34, 5.4, 19.85), "Mat_Window")
    m.ramp("PapyrusRoofRamp", (-34, 3, 40), 0, 10, 5, 4, "Mat_Wood")

    # stage B: Papyrus's bridge over the track, the lookout over the slope
    bridge(m, "PapyrusBridge", -28, -12, -10, -6, P, base=3,
           ramps=[(-37, -8, 270, 9, 4), (-3, -8, 90, 9, 4)])
    platform(m, "Lookout", -6, 4, -40, -34, 3.5, P, ramp=(11, -37, 90, 7, 4), base=3)
    m.box("Snowdrift", (4, 1.4, 3), (-10, 3.7, 14), "Mat_Ice")

    # stage C: the ridge
    platform(m, "Watchtower", 56.5, 62.5, 6, 12, 3.5, P, ramp=(59.5, 0, 180, 6, 4), base=6)
    m.box("Crate", (3, 2, 3), (44, 7.0, -32), "Mat_Wood")
    m.box("Crate", (3, 2, 3), (40, 7.0, 12), "Mat_Wood")
    for x, z in [(34, 46), (46, -44), (80, 30), (92, 40), (74, 44)]:
        pine(m, x, z, 0.9, base=6)

    # D: the town square on the terrace, and the Gyftmas tree the cart is
    # delivering to.
    m.block("SiloLip", 58.5, 59.5, -34, -24, 10, 11.2, "Mat_Brick")
    m.block("TownHouse", 61, 71, -36, -24, 10, 15.5, "Mat_Logs")
    m.d_box("TownHouseRoof", (11, 0.5, 13), (66, 15.75, -30), "Mat_Roof")
    m.d_box("TownHouseSnow", (11.2, 0.16, 13.2), (66, 16.05, -30), "Mat_SnowCap")
    m.d_box("TownHouseWindow", (6.0, 1.4, 0.2), (66, 13.6, -23.85), "Mat_Window")
    m.d_box("TownSquare", (32, 0.06, 28), (80, 10.03, -12), "Mat_Wood")
    gift_tree(m, 88, 10.0, -12, s=1.1)
    gift_pile(m, 88, 10.0, -12, count=9, spread=7.0, seed=11)
    for x, z in [(74, -36), (60, 6), (72, 30)]:
        snow_lamp(m, x, 10.0, z)
    m.omni("TownTreeLight", (86, 15, -12), "Color(1, 0.9, 0.65, 1)", 2.4, 20)

    m.pickup("determination", -20, -8, 8.2)
    m.pickup("sea_tea", -34, 25, 8)
    m.pickup("temmie_armor", 59.5, 9, 9.5)
    for x, z, y in [(-72, 0, 0), (-40, 0, 3), (-6, -14, 3), (20, 40, 3), (46, 8, 6), (76, 10, 6)]:
        m.pickup("candy", x, z, y)

    for x, z, y in [(-74, 10, 0), (-50, 10, 2), (-20, -8, 3), (4, -24, 3), (30, -24, 5), (50, -6, 6), (66, 12, 7), (72, -12, 10)]:
        m.omni("RouteLight", (x, y + 6, z), "Color(1, 0.8, 0.55, 1)", 1.3, 18)
    m.sun = ((-50, -35, 0), "Color(0.6, 0.7, 1, 1)", 0.35, True)
    m.weather = "snow"
    m.weather_color = "Color(1, 1, 1, 0.9)"
    finish_payload(m, P)
    env = environment("Color(0.03, 0.04, 0.1, 1)", "Color(0.45, 0.52, 0.8, 1)", 0.55,
                      "Color(0.12, 0.15, 0.28, 1)", 0.007, glow=0.8)
    return m, env


def build_template():
    """The starting point for a new map made with Map Tools > New map: a lit
    60 x 60 m floor inside walls, spawns for anyone, BLUE and RED, and two
    healing items. Not in the rotation."""
    m = Map("_template", "New Map", "ruins", (-34, -12, -34), (34, 18, 34))
    m.material("Mat_Floor", texture="floor.png", tiles=0.25)
    m.material("Mat_Wall", texture="wall.png", tiles=0.3)
    m.material("Mat_Trim", texture="trim.png", tiles=0.3)
    m.material("Mat_Pillar", texture="pillar.png", tiles=0.5)
    m.block("Floor", -30, 30, -30, 30, -4, 0, "Mat_Floor")
    m.block("Wall_N", -32, 32, -32, -30, 0, 10, "Mat_Wall")
    m.block("Wall_S", -32, 32, 30, 32, 0, 10, "Mat_Wall")
    m.block("Wall_W", -32, -30, -30, 30, 0, 10, "Mat_Wall")
    m.block("Wall_E", 30, 32, -30, 30, 0, 10, "Mat_Wall")
    m.box("Crate", (3, 2.2, 3), (0, 1.1, 0), "Mat_Trim")
    m.ramp("Ramp", (8, 0, 8), 270, 6, 2.2, 3, "Mat_Pillar")
    for x, z in [(-20, -20), (20, 20), (-20, 20), (20, -20)]:
        m.spawn(x, z)
    for z in (-6, 0, 6):
        m.spawn(-24, z, face=270, team="blue")
        m.spawn(24, z, face=90, team="red")
    m.pickup("candy", -10, 0)
    m.pickup("candy", 10, 0)
    m.omni("Light", (0, 8, 0), "Color(1, 0.9, 0.8, 1)", 2.0, 40)
    m.sun = ((-55, 30, 0), "Color(1, 0.95, 0.9, 1)", 0.9, True)
    env = environment("Color(0.08, 0.07, 0.1, 1)", "Color(0.6, 0.58, 0.65, 1)", 0.8,
                      "Color(0.2, 0.18, 0.25, 1)", 0.004)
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
    "ruins_granary": build_ruins_granary,
    "snowdin_granary": build_snowdin_granary,
    "new_home_granary": build_new_home_granary,
    "waterfall_badlands": build_waterfall_badlands,
    "judgement_badlands": build_judgement_badlands,
    "hotland_core": build_hotland_core,
    "snowdin_delivery": build_snowdin_delivery,
    "_template": build_template,
}


# The generator remembers what it wrote (scenes/maps/.generated.json). A map
# whose file no longer matches has been edited by hand (in the Godot editor
# with Map Tools, say), so it is left alone unless --force is given.
RECORD = os.path.join(OUT_DIR, ".generated.json")


def _digest(path):
    import hashlib
    with open(path, "rb") as f:
        return hashlib.sha1(f.read()).hexdigest()


def main(argv):
    force = "--force" in argv
    wanted = [a for a in argv[1:] if not a.startswith("--")] or list(MAPS)
    os.makedirs(OUT_DIR, exist_ok=True)
    record = {}
    if os.path.exists(RECORD):
        with open(RECORD) as f:
            record = json.load(f)
    skipped = []
    for key in wanted:
        m, env = MAPS[key]()
        name = "%s.tscn" % m.id
        path = os.path.join(OUT_DIR, name)
        if os.path.exists(path) and not force and record.get(name) != _digest(path):
            skipped.append(name)
            continue
        with open(path, "w") as f:
            f.write(m.build(env))
        record[name] = _digest(path)
        print("wrote %-40s solids=%4d decor=%4d spawns=%2d items=%2d pads=%d" % (
            os.path.relpath(path, ROOT), len(m.solids), len(m.decor), len(m.spawns), len(m.pickups), len(m.pads)))
    with open(RECORD, "w") as f:
        json.dump(record, f, indent=1, sort_keys=True)
        f.write("\n")
    for name in skipped:
        print("kept   scenes/maps/%-33s (edited by hand; --force overwrites it)" % name)


if __name__ == "__main__":
    main(sys.argv)
