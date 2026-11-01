# Placeholder Assets

## Fonts
Place a TTF font file at: `assets/fonts/DeterminationMono.ttf` (see FONT_PATHS in `scripts/ui/ut_style.gd`)
Recommended: Determination Mono (the Undertale font). A system monospace font is used until then.

## Music
Optional, looped automatically if present:
- `assets/sounds/music/menu.ogg` - title screen

## UI sounds
Menus, hits, heals and kills play synthesised square-wave blips until you drop
real files in: `assets/sounds/ui_<kind>.wav` with kind = `move`, `select`,
`back`, `hit`, `hurt`, `heal`, `kill`, `type`. Also `jump_pad.wav`, `heal.wav`.

## Sounds
Place the following OGG files in `assets/sounds/`:
- `menu_music.ogg` - Main menu background music
- `hit_confirm.wav` - Hit confirmation sound
- `victory.ogg` - Victory fanfare
- `defeat.ogg` - Defeat sound
- Class-specific sounds (optional):
  - `chara_slash.ogg`, `chara_dash.ogg`, `chara_determination.ogg`
  - `sans_blaster.ogg`, `sans_teleport.ogg`, `sans_beam.ogg`
  - `papyrus_bone.ogg`, `papyrus_zone.ogg`, `papyrus_special.ogg`
  - `frisk_swing.ogg`, `frisk_heal.ogg`, `frisk_shield.ogg`
  - `death.ogg` (shared)

## Models
`assets/3DModels/Characters/` holds the character meshes. There are two rig
types (see README):

- **Rigid**: `PS1Model` bakes a mesh into six parts. Each class gets a
  `resources/models/<class>.tres` pointing at its mesh.
- **Skinned**: a rigged scene with a Skeleton3D, bound directly through
  `ClassData.rigged_model`. Sans ships his own AnimationPlayer. MMD models
  (Chara, Frisk) ship none: `tools/pmx_to_glb.py` converts the PMX and writes a
  `<Name>.rig.json` beside the GLB, and `scripts/anim/mmd_rig.gd` generates the
  clips at runtime. Keep the `.rig.json` next to the GLB, and if you export the
  game add `*.json` to the export's non-resource filters.

Currently in the project:
- `Sans/Armature.glb` (53 bones, clips: idle / walk / run / bone / blaster /
  teleport) -> `ClassData.rigged_model` in `resources/classes/sans.tres`,
  with `clip_map`, `rigged_height = 1.8` and `rigged_yaw_degrees = 180`.

- `Chara/Chara.glb` and `Frisk/Frisk.glb`: TDA MMD models converted from the
  `.pmx` files (`python3 tools/pmx_to_glb.py <model.pmx> <out.glb>`; Pillow and
  numpy needed). The PMX folders stay in place as the source. Note the TDA terms
  (Piapro Character License): non-commercial, and the unprocessed original model
  must not be redistributed, so keep the `TDA ...` folders out of public repos.

Still missing (these use procedural stand-ins from `scripts/anim/temp_rig.gd`
until a real model is assigned):
- Papyrus, Toriel, Undyne, Asgore, Mettaton, Flowey, Asriel. Add a mesh and
  assign it to `ClassData.model`, or a rigged scene to `ClassData.rigged_model`;
  the stand-in (`temp_model_id`) is then ignored.
- Viewmodel models for each class (first person arms/weapon)

### Adding another MMD model
Run `tools/pmx_to_glb.py` on its `.pmx`, create a `ClassData` with
`rigged_model` = the GLB, `rigged_yaw_degrees = 180`, `rigged_anim_speed = 1.0`
and a `rigged_height`. The converter finds the standard MMD bones (English or
Japanese names); a model that names them differently needs the `parts` map in
its `.rig.json` edited by hand.

### Adding a rigid model
1. Put the mesh under `assets/3DModels/Characters/<Name>/`. OBJ, GLTF and DAE all
   work - PS1Model reads every MeshInstance3D surface.
2. Create `resources/models/<name>.tres` as a `PS1Model` with `source_path` set.
3. Assign it to `ClassData.model` on the class resource.

If the segmentation looks wrong (no head, an arm swallowed by the torso), adjust
`leg_max` / `arm_min` / `head_min` on the PS1Model. Those are normalised heights:
0 = feet, 1 = crown. `res://tests/model_test.tscn` prints per-part vertex counts
and fails if any of the six parts ends up empty.

### Adding a rigged model
1. Export the model with its skeleton and animations (GLB recommended) into
   `assets/3DModels/Characters/<Name>/`.
2. Drag the scene onto `ClassData.rigged_model` in the class resource.
3. Set `rigged_height` (metres), `rigged_yaw_degrees` so it faces Godot's -Z,
   and `rigged_anim_speed` (playback rate multiplier, default `2.0`).
4. Fill `clip_map` with game clip -> animation name:
   `idle`, `walk`, `run`, `attack_melee`, `attack_ranged`, `attack_heavy`,
   `cast`, `dash` (and `jump`, `fall`, `land` if the rig has them).
5. Clips the rig does not ship are skipped; `hurt` and `death` fall back to
   procedural reactions.

## Materials
Create StandardMaterial3D resources in `assets/materials/` for each class color.