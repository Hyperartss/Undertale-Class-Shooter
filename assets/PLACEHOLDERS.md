# Placeholder Assets

## Fonts
Place a TTF font file at: `assets/fonts/DeterminationMono.ttf` (see FONT_PATHS in `scripts/ui/ut_style.gd`)
Recommended: Determination Mono (the Undertale font). A system monospace font is used until then.

## UI sizes
One ladder in `scripts/ui/ut_style.gd` (`TEXT_TITLE`, `TEXT_DISPLAY`,
`TEXT_VICTORY`, `TEXT_HEADING`, `TEXT_MENU`, `TEXT_SUBTITLE`, `TEXT_ITEM`,
`TEXT_BODY`, `TEXT_SMALL`, `TEXT_HINT`, `TEXT_MICRO`) is used by every menu, the
HUD and the animation editor. Use those names instead of pixel numbers, and
`UI_SCALE` there makes the whole interface bigger or smaller in one place.

## Sky and lighting
Maps are lit per biome at load (`scripts/BiomeLook.gd`, sky shader in
`assets/shaders/biome_sky.gdshader`), so no files are required here. To use a
painted sky instead of the procedural one, put a 2:1 equirectangular PNG at
`assets/sky/<biome>.png` and set that biome's `sky.panorama` in `BiomeLook`.

## Item models
`resources/items/models.json` has one slot per held item and per floor pickup
(`scripts/ItemModels.gd`). Put a scene path in `model`, or drop `<id>.glb` in
`assets/3DModels/Items&Powers/` (or `.../Weapons/`) and leave the slot empty.
Scale, rotation (degrees) and offset (metres) are per slot; held items are
turned to point -Z, pickups are seated on the floor. Empty slots keep the
built-in stand-ins, so nothing goes invisible while you fill them in. The
animation editor's HELD ITEM panel has a MODEL... button that writes this file
for you: pick a model for a slot and it is used in game straight away.

Assigned so far: `toy_knife` -> `assets/3DModels/Items&Powers/Weapons/Toy
Knife/toy_knife.glb`, converted from `replacementassets/models/Real Knife and
Toy Knife/knife.pmx`. MMD units are roughly eight times metres, hence
`scale: 0.09` (0.35 m blade overall). `real_knife_rip.glb` is converted and
parked in `Weapons/Real Knife/` for whenever a slot wants it.

## UI art
Cut from the rip sheets in `replacementassets/sprites/` by `tools/cut_sprites.py`
(re-run it after changing a sheet; it only overwrites its own outputs):
- `assets/ui/souls/<colour>.png` - the 16x16 human SOULs in seven colours
  (`red_2`, `blue_2` ... are the extra frames of the same colour)
- `assets/ui/souls/red.png` - the 20x16 menu heart, used as the UI cursor by
  `UTStyle.heart_icon()`
- `assets/ui/game_over.png` - the GAME OVER lettering, shown above the result
  line when the local player loses

The room sheets (`ruins`, `snowdin`, `waterfall`, `hotland`, `core`, `newhome`)
are 2D room paintings, not tile atlases, and the effect/button sheets are hand
labelled: each frame has to be picked by hand. `tools/slice_sheets.py` splits
every sheet into `assets/sprites/<sheet>/` with a `manifest.json` of rects, and
the pieces the game uses are referenced by path from `scripts/SpriteFX.gd`:

| sprite | used for |
| --- | --- |
| `attackeffects/attackeffects_047.png` | every hit impact (`SoulFX.impact`), tinted with the fighter's SOUL colour |
| `attackeffects/attackeffects_078.png` | the same burst, large, for heavy blows (`strong`) |
| `attackeffects/attackeffects_048.png` | the red streak along a melee swing (`CombatEntity.melee_sweep`) |
| `assets/ui/souls/red.png` | the title screen SOUL and the SOUL that shatters on death |

Those are billboards: `SpriteFX.sprite()` sizes by metres, tints white art, and
`SpriteFX.fade()` drifts and frees. The remaining sheets are unwired because
each use needs a hand-picked frame: the button sheet has FIGHT/ACT/ITEM/MERCY
in English and Japanese (the menus are text with a SOUL cursor), the room
paintings are whole rooms rather than tiles, and the damage-number digits are
black-on-white panels that would need inverting to read on a dark arena.

## Music
None installed, on purpose: the rip pack only has ambience loops and SFX, and
its fire-crackle loop on the title screen was just noise. `main_menu.gd` asks
for `assets/sounds/music/menu.ogg`; with no file there, `play_music` is a no-op
and the menus are silent. Drop any track there and it loops automatically.

## UI sounds
Installed from the rip pack (`scripts/AudioManager.gd` owns the names):
- `ui_move.wav`, `ui_select.wav`, `ui_back.wav` - menu navigation
- `ui_setting.wav`, `ui_save.wav` - options: a toggle flips, settings are kept
- `ui_loadbattle.wav` - a match starts (`GameManager.start_match`)
- `ui_hit.wav`, `ui_hurt.wav`, `ui_heavy.wav`, `ui_heal.wav`, `ui_kill.wav` -
  combat feedback; `ui_heavy.wav` plays instead of `ui_hurt.wav` once a hit
  takes 30% of your HP or more
- `ui_type.wav` - text blips (trimmed to 120 ms so they do not overlap)
- `jump_pad.wav`, `heal.wav`, `powerup.wav` - pads and floor pickups
- `victory.ogg`, `defeat.ogg` - results screen

Any of these can be swapped file-for-file; a missing file falls back to the
synthesised square-wave blip, so deleting one never breaks the menus.

## Sounds
Installed: `victory.ogg`, `defeat.ogg`, the UI blips above, and the ability
and item sounds below.

### Ability and item sounds
`assets/sounds/abilities/` holds one file per effect type, played at the caster
by `CombatKit.cast()` through its `ABILITY_SFX` table (3D, so you hear bots
where they stand). A missing file is silent, so a new fighter or AU kit needs no
sound wiring:

| file | used by |
| --- | --- |
| `slash.wav` | knife, sword swipe, dash-slash, trident, Frisk's Toy Knife and Real Knife |
| `impact.wav` | generic melee, Asgore's break, soul slam |
| `punch.wav` | Frisk's Tough Glove |
| `pan.wav` | the Burnt Pan |
| `gunshot.wav` | the Empty Gun and other high-damage shots |
| `bullet.wav` | projectile bursts |
| `soul_break.wav` | a SOUL shattering (`scripts/SoulFX.gd`) |
| `blaster.wav` | Gaster Blasters and every beam |
| `spear.wav` | Undyne's spear, spikes and flurry |
| `bone.wav` | Papyrus's bone attacks and bone zones |
| `fire.wav` | Toriel's fireballs, walls and tunnels |
| `teleport.wav` | Sans's dodge and every teleport |
| `dash.wav` | dashes and speed boosts |
| `chainsaw.ogg` | Mettaton's chainsaw dash |
| `shield.wav` | protective shields |
| `heal.wav` | heal pulses and Mettaton's healing spin |
| `save.wav` | Chara's SAVE / LOAD |
| `judgement.wav` | Chara's 9999 |
| `charge.wav` | LV20, NEO, Omega and damage boosts |
| `star.wav` | Asriel's falling stars |
| `vine.wav` | Flowey's vines and floor spikes |
| `blue.wav` | Papyrus's blue SOUL, Flowey's soul wheel |
| `spin.wav` | Asgore's trident spin |
| `eat.wav` | eating a healing item |
| `item.wav` | picking up a powerup |
| `equip.wav` | choosing a weapon or armour |

All cut from the rip pack with `ffmpeg`. Swap any file for another clip of the
same name and that clip plays instead.

### Per-fighter takes
The pack also has character-specific takes on the same effect, so
`CombatKit.KIT_SFX` overrides the shared file for one kit instead of adding a
second name to `ABILITY_SFX`:

| file | fighter and effect |
| --- | --- |
| `chara_knife.wav` | Chara's knife (Frisk keeps `slash.wav`) |
| `spear_rise.wav` | Undyne's spear flurry |
| `floweylaugh.wav` | Flowey's SOUL wheel |
| `omegalaugh.wav` | Flowey's vine barrage |
| `omega_transform.wav` | Flowey going Omega |
| `blaster_hold.ogg` | Flowey's SOUL blaster (sustained beam) |
| `spellcast.wav` | Asriel's sword swipe |
| `asriel_charge.wav` | Asriel's fixed blaster charging |
| `mtt_yeah.wav` | Mettaton's NEO |
| `mtt_ohyes.ogg` | Mettaton's views buff (every new rating) |

An effect missing from a kit's entry keeps the shared `ABILITY_SFX` file, so a
new kit needs no audio wiring at all.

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