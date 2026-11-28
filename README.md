# Undertale PvP Arena - Godot 4 Prototype

Undertale-style class-based arena shooter: 10 fighters, 12 maps built for
their modes (5 Quake/Half-Life deathmatch arenas, 5 TF2-style five-point
Capture Points maps, 2 TF2-style Payload routes), bots with three difficulty
levels, online play with friends over direct IP (up to 8 players, with or
without bots), an in-editor map editor (Map Tools) and animation editor, and
an Undertale-flavoured menu and HUD. Built and tested on Godot 4.7.

## Quake meets TF2 (the revamp)

Movement and items are Quake's, the match structure is TF2's, and everything
is spoken in Undertale's voice.

**Quake**

- **Air-strafing and bunnyhopping.** In the air you keep your momentum. Hold a
  strafe key and turn into it to gain speed; hold jump to keep hopping, and the
  landing frame skips ground friction so the speed carries. Capped at 1.9x run
  speed. Below run speed the air still steers freely, so a standing jump goes
  where you point it. A `SPEED 140%` readout appears under the crosshair while
  you are faster than a run, and the view widens with it.
- **Knockback.** Every hit shoves its target away from the attacker and pops
  them off the floor, scaled by damage and by how heavy the fighter is (HP).
  Big hits throw people off catwalks.
- **Powerups** on every map, on long timers, announced to the whole lobby and
  listed with their countdowns on the left of the HUD:

  | Powerup | Effect | Respawn |
  |---|---|---|
  | **DETERMINATION** (a red SOUL) | Double damage for 20 s | 75 s |
  | **Sea Tea** | Speed x1.35 for 18 s | 50 s |
  | **Temmie Armor** | +75 shield (not for 1 HP fighters) | 45 s |

  Bots detour for them, more often on higher difficulties.

**TF2**

- **Countdown.** Four seconds of warm-up before every match: you can run about
  but nobody can attack or be hurt until `* FIGHT!`.
- **Overtime.** The clock cannot end a round that is still live. Payload: not
  while BLUE is on the cart (3 s grace). Capture Points: not while a point is
  contested or the scores are level. Deathmatch: a tied lead goes to sudden
  death. Capped at two minutes.
- **Team spawn rooms.** Maps tag their spawn rooms BLUE or RED. In Payload
  the rooms also carry a stage, so BLUE moves up to a forward spawn after each
  checkpoint and RED falls back (maps without tags: BLUE gets the low end of
  the long axis, RED the high end).
- **Payload checkpoints** where the map puts them: +45 s each, and an
  abandoned cart rolls back only as far as the last one. **Rollback slopes**
  (striped track) send an unpushed cart straight back to their foot.
- **5CP rules** on five-point maps: points are taken in order, holding all five
  wins, and locked points say LOCKED.
- **Call-outs.** First blood, kill streaks (3 / 5 / 8 / 12), ended streaks,
  DOMINATION after three unanswered kills on the same fighter and REVENGE when
  they answer, plus 60 / 30 / 10 second warnings. Lines queue in the message
  box instead of overwriting each other.
- **Taunt** with G (d-pad up). Bots sometimes gloat after a kill and the
  winners pose when the results come up.

Tuning lives at the top of `scripts/CombatEntity.gd` (movement, knockback),
`scripts/maps/pickup.gd` (`KINDS`), `scripts/MatchMode.gd` (cart rules) and
`scripts/GameManager.gd` (`prematch_seconds`, `OVERTIME_CAP`).

**Camera.** Over the shoulder, close in, third person only. The camera's
position lags a little behind the fighter (tighter sideways than vertically,
never more than 0.85 m) while aim stays instant; C swaps shoulders; and the
body is hidden if a wall pushes the lens right up against it. Distance, shoulder
offset and the lag values are exports at the top of `scripts/entities/player.gd`.

**Flow:** title (FIGHT / OPTIONS / MERCY) -> *Prepare for battle* (mode, map,
bots, difficulty, kill and time limit) -> fighter select -> match -> results.

## Project Structure

```
├── project.godot                 # Project configuration
├── scenes/
│   ├── main_menu.tscn            # Main menu entry point
│   ├── main.tscn                 # Main game scene (loads arena)
│   ├── maps/                     # ruins, snowdin, waterfall, new_home, judgement_hall (generated)
│   ├── arena/
│   │   └── arena.tscn            # Classic 60x60 arena (not in rotation)
│   ├── entities/
│   │   ├── player.tscn           # Player character scene
│   │   ├── bot.tscn              # Bot AI character scene
│   │   └── spawn_point.tscn      # Spawn point marker
│   ├── projectiles/
│   │   └── basic_projectile.tscn # Base projectile
│   ├── effects/
│   │   ├── hit_spark.tscn        # Hit effect
│   │   └── damage_number.tscn    # Floating damage numbers
│   └── ui/
│       ├── main_menu.tscn        # Main menu UI
│       ├── class_select.tscn     # Class selection screen
│       ├── hud.tscn              # In-game HUD
│       ├── respawn_screen.tscn   # Respawn countdown
│       └── results_screen.tscn   # Match results
├── scripts/
│   ├── GameManager.gd            # Autoload: Match flow, spawning, team scores
│   ├── MatchMode.gd              # Objectives: capture points / payload
│   ├── InputManager.gd           # Autoload: Input handling
│   ├── AudioManager.gd           # Autoload: Audio playback
│   ├── UIManager.gd              # Autoload: UI scene management + overlays
│   ├── Settings.gd               # Autoload: options + match setup (user://settings.cfg)
│   ├── SoulFX.gd                 # SOUL shatter / cast ring effects (class_name)
│   ├── UndertaleFilter.gd        # Full-screen Undertale look (shader + per-biome tuning)
│   ├── map_list.gd               # The map rotation
│   ├── maps/                     # jump_pad.gd, pickup.gd
│   ├── ClassData.gd              # Resource: Class stat definition (class_name)
│   ├── CombatEntity.gd           # Base combat entity (class_name)
│   ├── BaseProjectile.gd         # Base projectile (class_name)
│   ├── BoneZone.gd               # Area damage zone (class_name)
│   ├── ChargedBeam.gd            # Charged beam (class_name)
│   ├── HighDamageProjectile.gd   # High damage projectile (class_name)
│   ├── DamageNumber.gd           # Floating damage numbers (class_name)
│   ├── entities/
│   │   ├── player.gd             # Player controller (extends CombatEntity)
│   │   ├── bot.gd                # Bot AI (extends CombatEntity)
│   │   └── spawn_point.gd        # Spawn point
│   ├── arena/
│   │   └── arena.gd              # Arena initialization
│   ├── ui/
│   │   ├── main_menu.gd          # Main menu logic
│   │   ├── class_select.gd       # Class selection logic
│   │   ├── hud.gd                # HUD updates
│   │   ├── respawn_screen.gd     # Respawn countdown
│   │   ├── results_screen.gd     # Results screen
│   │   └── pause_menu.gd         # Pause menu
│   └── main.gd                   # Main scene script
├── resources/
│   ├── classes/
│       ├── chara.tres            # Chara class data
│       ├── sans.tres             # Sans class data
│       ├── papyrus.tres          # Papyrus class data
│       └── frisk.tres            # Frisk class data
│   └── models/                   # PS1Model rigs for the unskinned models
│       ├── chara.tres
│       └── frisk.tres
├── scripts/anim/                 # Character animation
│   ├── ps1_model.gd              # Mesh -> 6-part rigid rig baker (class_name)
│   ├── ps1_anim.gd               # Code-defined clips (class_name)
│   ├── character_animator.gd     # Rigid + skinned + temp playback (class_name)
│   ├── anim_store.gd             # Saved clip edits (resources/anim/clips.json)
│   ├── mmd_rig.gd                # Generated clips for converted PMX rigs
│   ├── anim_styles.gd            # Per-fighter styling of those clips
│   └── temp_rig.gd               # Procedural stand-in bodies
├── tools/
│   ├── build_maps.py             # Generates scenes/maps/*.tscn
│   ├── pmx_to_glb.py             # PMX -> skinned GLB + .rig.json sidecar
│   ├── fbx_to_glb.gd             # Rigged FBX -> GLB + sidecar (Godot exporter)
│   ├── cut_sprites.py            # Cuts the SOUL / GAME OVER sprite sheets
│   ├── slice_sheets.py           # Splits every rip sheet into single sprites
│   ├── make_map_textures.py      # Every level surface texture (32x32 pixel art)
│   ├── make_skies.py             # Every biome's painted sky panorama
│   ├── capture_shots.tscn        # Screenshot + map preview renderer
│   ├── anim_editor.tscn          # Blender-style animation editor
│   ├── anim_timeline.gd          # Its dope sheet widget
│   ├── anim_gizmo.gd             # Its orbit / zoom gizmo widget
│   └── build_arena.py            # Regenerates the classic arena
├── addons/anim_editor/           # Adds the Animation tab to the Godot editor
├── tests/                        # Headless harnesses, see Tests below
└── assets/
    ├── 3DModels/Characters/      # Low-poly character meshes
    ├── shaders/
    │   ├── heal_particles.gdshader
    │   ├── buff_particles.gdshader
    │   ├── bone_zone.gdshader
    │   ├── charged_beam.gdshader
    │   ├── explosion.gdshader
    │   ├── spawn_glow.gdshader
    │   ├── projectile.gdshader
    │   ├── hit_spark.gdshader
    │   ├── player_dissolve.gdshader
    │   └── undertale_look.gdshader # Flat fills, ink outlines, warm paper grade
    ├── sky/                     # Painted 2:1 panoramas, one per biome (tools/make_skies.py)
    ├── themes/
    │   └── game_theme.tres       # UI theme
    ├── fonts/
    │   └── (add your TTF fonts)
    └── sounds/
        └── (add your OGG sounds)
```

## Classes

| Fighter | HP | Spd | M1 | M2 | Q | Model |
|---|---|---|---|---|---|---|
| Sans | 1 | 9.5 | Side bone, horizontal (applies KARMA) | Teleport | Gaster Blaster (overhead) | `Armature.glb` |
| Papyrus | 130 | 7.8 | Melee Bone | Range Bone (pierces) | Blue SOUL | `Papyrus.glb` |
| Chara | 120 | 9.8 | Melee Knife | Save & Load | 9999 (skill check) | `Chara.glb` |
| Frisk | 110 | 8.2 | Weapon wheel (hold M1) | Armor wheel (hold M2) | LV 20 (Real Knife) | `Frisk.glb` |
| Toriel | 135 | 8 | Fireball (burn) | Fire Wall | Fire Tunnel | `Toriel.glb` |
| Undyne | 125 | 9.5 | Spear | Spear Spikes | Flurry of Spears (skill check) | `Undyne.glb`, `UndyneUndying.glb` for UNDYING |
| Asgore | 190 | 7 | Trident Melee (burn) | Break | Trident Spin (reflects) | `Asgore.glb` |
| Mettaton | 110 | 9.5 | Chainsaw Dash | Healing Spin | Mettaton NEO | `MettatonEX.glb`, `MettatonNEO.glb` for NEO |
| Flowey | 90 | 8.5 | Vine Stun | Spike Floor | Omega Flowey (7 SOULs, Q wheel) | `Flowey.glb`, `OmegaFlowey.glb` for OMEGA |
| Asriel | 125 | 9 | Sword Swipe | Blasters (one each side, fixed lines) | Falling Stars | `GodAsriel.glb` |

Every body is a skinned GLB under `assets/3DModels/Characters`: PMX sources go
through `tools/pmx_to_glb.py`, rigged FBX sources through `tools/fbx_to_glb.gd`
(which re-exports them as GLB with their texture embedded). Both write the
`<model>.rig.json` sidecar the animator poses from. Height comes from
`rigged_height` on the fighter's `.tres`. Swap in another model by setting
`rigged_model` (or `model`); the procedural stand-in (see *Stand-in models*
below) is only used when there is none or the file is missing.

The fighter select does not fit everybody to the same frame: `SELECT_HEIGHTS`
in `scripts/ui/class_select.gd` holds each fighter's standing height from the
roster height chart (Flowey 0.65 m up to Asgore 3.25 m, with Asriel at
Toriel's 2.90 m), and the stage scales each body to it against one fixed
camera. The same values are the fighters' `rigged_height`, so a match builds
each body at the size the select screen shows.

A match builds collision, the damageable hitbox and the third-person camera
from that same number (`CombatEntity.body_height()`): the collision capsule
spans the body, the hitbox capsule covers it from the feet to the head, and the
local camera pivot sits at eye level (`0.9 x` height, 1.45-2.9 m) with the
spring arm standing a little further back for bigger bodies. So a 2.9 m Asriel
is filmed and hit as a 2.9 m fighter, not from the waist. A transformation
(NEO, OMEGA, UNDYING) resizes all three to its `form_heights` entry, and back
when it ends.

Kits and their passives live in `scripts/CombatKit.gd`. Every ability is cast
through `CombatKit.cast(entity, slot, aim, point, target)`, so players and bots
run the same code. Generic effect types (`dash`, `teleport`, `bone_zone`,
`charged_beam`, `projectile_burst`, ...) still work in any slot. Per-fighter
looks: `projectile_color`, `projectile_scale`, `primary_pellets`, `zone_color`,
`burst_count`, `burst_fan_degrees`, plus `kit` and `kit_params` on the `.tres`.

## Game Modes

Chosen on *Prepare for battle* with the MODE row. The mode owns its objective,
scoring and win condition; `GameManager` still owns the fighters and the
scoreboard.

| Mode | Teams | Objective | Winning |
|---|---|---|---|
| **Deathmatch** | free-for-all | Kill race, unchanged | First to the kill limit, or most kills at time-out |
| **Capture Points** | BLUE vs RED | Five points A-E (TF2 5CP): each team starts holding its last and second point, the middle is neutral. Points must be taken in order: you need your second point and the middle before you can touch theirs. Score = points held | Hold all five, or hold more at time-out (overtime while level or contested) |
| **Payload** | BLUE (player) vs RED | BLUE escorts a cart along the map's route through its checkpoints; RED contests it by standing in its radius | Cart reaches the end (BLUE), or the clock runs out (RED) |

Each map is built for one mode, and the setup screen only lists the maps for
the mode you pick. Objectives come from markers the map places
(`Objectives/Point_*`, `Objectives/CartRoute/Cart_*`). A map without markers
still works: three capture points (score race to 150) and a navmesh cart route
are guessed from its spawn points, which is how a deathmatch arena plays a team
mode in the tests. Capture points show a coloured floor ring and light column;
the payload cart is a lit heart on wheels with a world-space progress label.
The cart mends nearby BLUE fighters.

The human is always on BLUE. Bots are split evenly between the teams; RED bots
stand in the cart's path or take the nearest enemy point, BLUE bots push the
cart and take points. Teammates cannot damage each other: melee, projectiles
and area abilities all skip friends. Every fighter gets a ring at its feet
coloured by what it is to you rather than by team - white for you, cyan for a
teammate, orange-red for an enemy, so deathmatch (no teams at all) reads the
same way - and the scoreboard's TEAM column uses the same cyan/orange-red.
Fighters' team names are listed in the HUD and scoreboard. Gold marks what is
worth walking to: a ring under every pickup, a wider one under the payload cart
(`UTStyle.ALLY` / `ENEMY` / `IMPORTANT`).

## Online Play

**ONLINE** on the title screen. One player hosts, the rest join with the
host's address. Up to 8 players.

1. Everyone types a name. The host presses **HOST A MATCH** (port 24680 by
   default); the lobby shows the address friends should use.
2. Friends type that address and port and press **JOIN THE HOST ABOVE**.
3. In the lobby everyone picks a **FIGHTER** (and a **TEAM** in the team modes,
   or AUTO to be dealt to the smaller side). The host sets the rules - mode,
   area, bots, difficulty, limits - and presses **START**.
4. **1V1 SETUP** in the host's rules is deathmatch with no bots. Any number of
   bots can fill the rest of the lobby instead.

Connecting:

- **Same network** (LAN, same Wi-Fi): use the host's local address, printed in
  the host's lobby (`192.168.x.x`).
- **Over the internet**: the host forwards **UDP** port 24680 on their router
  to their PC and gives friends their public IP; or everyone installs
  Tailscale / ZeroTier (no port forwarding) and uses the host's address on that
  network.
- Friends can join a match that is already running; they drop straight in.

How it works (`scripts/net/Net.gd`, autoload `Net`):

- **The host runs the real game.** Every fighter, bot, projectile, objective
  and score lives on the host exactly as in single player. A friend's fighter
  on the host is an ordinary `player.gd` driven by a `NetInput`
  (`scripts/net/net_input.gd`) instead of the keyboard.
- **Clients show puppets.** A client loads the same map and draws every
  fighter from the host's snapshots (20 a second, blended 0.1 s behind so they
  move smoothly; your own fighter only 0.04 s behind). Snapshots are packed by
  hand to about 60 bytes per fighter.
- **Your keys go to the host** every physics tick: where you are moving, where
  your camera aims, the buttons held, and press counters (so a lost packet
  never eats a jump or a shot). Your camera, looking around and the ability
  wheel stay on your machine, so aiming has no delay; movement waits one
  round trip to the host. Wheel picks, respawns and fighter changes go as
  reliable commands.
- **Abilities are replayed.** When any fighter casts on the host
  (`CombatKit.cast`), every client plays the same cast on its puppet, so
  projectiles, beams, blasters and sounds all show. On a client nothing deals
  damage, heals, kills, scores or picks up items (`Net.blocked()` gates those
  `CombatEntity` methods), so the replays are only pictures; hits, deaths,
  respawns, pickups, kill feed, banners, scores and the objective all come from
  the host.
- **Pausing** online opens the menu without stopping the match (it cannot
  stop for one player); your fighter just stops taking input.
- After a match the host picks **REMATCH** (same lobby, same rules) or **LOBBY**
  (back to change the rules); friends wait or **LEAVE**. If the host leaves,
  the session ends for everyone.

## Controls

| Action | Keyboard | Gamepad |
|--------|----------|---------|
| Move | WASD | Left Stick |
| Jump (hold to keep hopping) | Space | A / South |
| Taunt | G | D-pad Up |
| Dodge (Sans, hold to keep dodging) | Shift | B / East |
| Primary Attack (hold for auto-fire; hold as Frisk for the weapon wheel) | Mouse 1 | RB / R1 |
| Secondary Ability (hold as Frisk for the armour wheel) | Mouse 2 | LB / L1 |
| Special Ability (hold as Omega Flowey for the SOUL wheel) | Q | Y / Triangle |
| Skill check (when prompted) | Space | A / South |
| Scoreboard (hold) | Tab | Back / Select |
| Swap camera shoulder | C | - |
| Change fighter (while dead, or alone) | F | - |
| Grab / fling off a stuck spear (Undyne) | E | X / Square |
| Pause | Escape | Start |

Changing fighter mid-match: press F. While you are dead the pick is held for
your next life (the respawn screen says so), and if nobody else is left in the
match — no players and no living bots — you can swap on the spot. The roster
opens over a frozen match, so the countdown waits for you.

Undyne's spears stick in walls: a spear that hits one stays there for 12 s (at
most 12 at once) with a cyan glow on its butt, while a spear that hits the floor
or a ceiling shatters like any other shot. Get within 9 m of one
with a clear line to it and press E to yank yourself onto the shaft; you hang
for up to 1.5 s, then jump (or press E again) to fling yourself off wherever
you are looking — pitch included: look up to launch high, look down to dive,
and a flat look still hops clear of the floor. The spear comes out of the wall
with you.
Waiting out the hang instead drops you and leaves the spear stuck for another
swing. Only Undyne can use them.

Menus: arrows / WASD / stick to move the SOUL, Enter / A to pick, Escape to go
back. On *Prepare for battle*, Left/Right (or click / right-click) changes a rule.

## Movement & Combat

- Gravity is 26 m/s^2 (project setting), so jumps are snappy 2-4 m hops.
- Ground movement is quick to start and stop; in the air you keep momentum
  and can steer, so jump pads and dashes carry you (Quake-ish).
- Sans's dodge only fires when a hit would actually land. Holding the dodge
  button (Shift) is a stance: 15% slower, and he blinks sideways out of every
  hit, steering the blink if you are moving. Each dodge costs a quarter of his
  stamina; the fourth one in a row leaves him **TIRED** for 4 s (40% slower, no
  dodging at all), then the bar refills. Stamina also comes back on its own
  once he goes 1.5 s without dodging. Without the button he still dodges one
  hit on his own every 2.6 s. Karma, fire and other damage over time is never
  dodged. Tuning: `kit_params` in `resources/classes/sans.tres`.
- **DETERMINATION (DT)** is the ability resource, shown as the red bar under
  HP. It fills from damage dealt (0.55 per point), damage taken (0.40 per point)
  and a slow 2/s trickle. Primaries are free; secondary abilities cost 25 DT and
  specials 75, so abilities are committed choices instead of a second auto-fire
  button. Respawning refills the meter. Omega Flowey's SOUL wheel is exempt
  while the form lasts.
- Abilities with several options open a wheel while you hold the button:
  Frisk's M1 (weapons) and M2 (armour), and Omega Flowey's Q (SOUL attacks).
  The cursor appears while a wheel is open: move it over a wedge and release
  to take that option (1-4 also works). A quick tap uses whatever is already
  equipped.
- Melee is a short cone in front of you (no hitting through walls).
- Shots stop at walls. Ranged shots fly from your chest toward the crosshair.
- After spawning you flicker for 2 s and can't be hurt (Undertale's mercy
  invincibility); attacking ends it early.
- Dying shatters your SOUL; you're back in 3 s at the spawn furthest from
  enemies. LV on the HUD is your kill count + 1.

## Maps

Generated by `tools/build_maps.py` (textures by `tools/make_map_textures.py`),
listed in `scripts/map_list.gd`, scenes in `scenes/maps/`.

Layouts borrow from Quake and Half-Life 1/2 deathmatch: short sightlines
broken by cover, interiors that open onto exteriors, stairs to real upper
floors, and roofs you can cross.

| Map | Size | Layout |
|---|---|---|
| The Ruins | 112 x 112 m | Quake-style courtyard with Toriel's tree on a dais, a walkable 6 m wall-top ring, four enterable corner towers bridged to it, a two-storey Toriel house, and a pillared cloister outside |
| Snowdin Town | 140 x 92 m | HLDM Main Street at night: enterable Grillby's/ShopInn, Librarby and SkeleHouse with second floors, rooftop ramps and bridges, gift-tree plaza, frozen pond, banner, pine forest, falling snow |
| Waterfall | 120 x 108 m | HLDM cavern: river channel you can drop into, three boardwalks, enterable Blook houses, Undyne's lookout watch room, a two-storey Crystal Chapel, tall-grass hedges, echo flowers, glowing mushrooms |
| New Home | 128 x 112 m | Quake city block: Asgore's house with an internal mezzanine, two enterable street houses, a two-storey archive, golden flower throne garden, grey street of rooftops and terraces |
| Judgement Hall | 152 x 84 m | Quake cathedral: golden nave and pillars, three north side chapels, balcony aisles, stained-glass windows throwing sunset shadows, end halls with ramps, and a walled south courtyard |

### Capture Points maps (TF2 five-point layouts)

Mirrored, 180 x 76 m, BLUE at low x and RED at high x, points A-E in a line
(`five_cp()` in `tools/build_maps.py`). Each base has two spawn rooms, the last
point on a dais in front of them, and a gate wall with a battlement looking
down on it. Jump pads in midfield throw flankers onto the enemy battlement.

| Map | Layout | Second points | Middle |
|---|---|---|---|
| Ruins: Leaf Granary | Granary | inside warehouses (doors on all sides, a loft, a pad to the roof) | open yard between two barns with balconies |
| Snowdin: Forest to Town | Granary | as above, log sheds | as above, Grillby's and the library |
| New Home: Grey Granary | Granary | as above, stone | as above, flower beds by the bases |
| Waterfall: Echo Chasm | Badlands | on rock spires with ramps | a bridge over a glowing pit, ledges either side, powerups at the bottom |
| Judgement Hall: Golden Spires | Badlands | golden spires | as above, under stained glass |

### Payload maps (TF2 routes)

| Map | After | Route |
|---|---|---|
| MTT Resort to the CORE | Badwater Basin | Begins under MTT Resort's neon and red carpet. A: out through the lab yard under RED's cliff house. B: up the rollback hill onto the plateau, past the two-storey B house. C: down past the spiral tower. D: across the basin, through the CORE's arch and down into its pit, where the cart drops in. |
| Snowdin: Gyftmas Run | Upward | From the Snowdin Forest's pines into town, uphill all the way over three levels joined by rollback ramps: past Papyrus's house (A), under Papyrus's bridge and up the second slope (B), along the ridge (C), then up the terrace into the square at the foot of the Gyftmas tree (D). |

Both have four BLUE spawn rooms (base, then one behind each checkpoint) and
four RED ones (three forward rooms used in turn, then the last room by the
end), high ground for RED beside every stage, and cover and flanks for BLUE.
The builder refuses to write a payload map with anything solid on the cart
route or a spawn inside geometry (`check_route_clear`, `check_spawns_clear`).

Every map has 16+ spawn points, jump pads to the high ground, and healing
items that respawn: **Monster Candy** (+25, 12 s), **Nice Cream** (+50, 20 s),
**Butterscotch Pie** (full heal, 40 s). Spawns are chosen far from enemies.

### Lighting and sky

Each map gets its biome's lighting when it loads (`scripts/BiomeLook.gd`), so the generated scenes stay untouched and a map built with Map Tools is lit the
same way. One table holds, per biome: the sky (a painted 2:1 panorama, or the
procedural `assets/shaders/biome_sky.gdshader` gradient when none is set), the
sun's angle, colour, energy and four-split shadows, the ambient source, ACES
tonemap exposure, glow, depth fog, SSAO/SSIL and a small colour grade.
Waterfall and Hotland also enable volumetric fog, which the sun and the map's
own lights scatter through.

| Biome | Sky |
|---|---|
| Ruins | a purple colonnade in the dust, with a dim lavender sun |
| Snowdin | night sky, a moon over the pines and the town's gift tree on the horizon |
| Waterfall | dark cave roof with glowing crystal clusters and falls |
| Hotland | red rock, lava glow, MTT Resort and the CORE on the skyline |
| New Home | overcast grey-violet rooftops |
| Judgement Hall | golden-hour light through the arches, long shadows |

The panoramas are painted, not photographed: `tools/make_skies.py` writes
`assets/sky/<biome>.png` from gradients, seamless noise, stars and hand-placed
silhouettes of the place (pines and the gift tree for Snowdin, MTT Resort and
the CORE for Hotland, the colonnade, the arch arcade...). The in-sky sun/moon
disc is painted where that biome's `DirectionalLight3D` points, so the light in
the sky matches the shadows on the ground; `SUN_ROTATIONS` at the top of the
tool mirrors `LOOKS[*].sun.rotation`. Regenerate one or all of them with
`.venv/bin/python tools/make_skies.py [snowdin] [--preview]` (`--preview`
writes a contact sheet to `/tmp/ut_skies.png`).

### The Undertale look

Over the 3D frame, under the HUD, sits one full-screen pass
(`assets/shaders/undertale_look.gdshader`, installed per map by
`scripts/UndertaleFilter.gd`). It does what the rips' rooms do: warm paper
colour grade, fills flattened into a few value bands with a little dithering,
and thin warm-black ink rims found where neighbouring pixels differ in
colour or just in brightness - silhouettes against the sky, lit walls against
shadowed ones, texture and material borders. Each border is inked on its
darker side only (`rim_only`), so a shape gets one stroke along its own edge
instead of a line straddling it into the background. (Godot 4 does not expose the depth
buffer to `canvas_item` shaders, so the ink comes from the image itself.) Snowdin is cold blue
paper, Hotland warm orange, the Judgement Hall gold - palette, band count,
outline width, grain and vignette are per-biome in `LOOKS[biome].post`, and
`strength` fades the whole thing off. The overlay is layer 0 and is freed with
the map; the HUD is layer 1 and the pause/options/results overlays live in a
CanvasLayer 2, so only the 3D picture is graded - UI above it stays crisp.


Tune a biome in `BiomeLook.LOOKS` rather than in a `.tscn`: the values are
copied onto the scene's Environment at load, so two matches never share them.
Set `sky.panorama` to a 2:1 equirectangular texture to replace that biome's
procedural sky with a painted one. A map whose id matches no biome (a custom
map called `my_arena`) uses `DEFAULT_BIOME`; ids containing a theme word
(`snow`, `hot`, `water`...) still land on the right look. The editor's 3D view
keeps showing whatever is saved in the scene - the look is applied in game and
when `tools/capture_shots.gd` renders the map previews (shoot those with
`--rendering-driver vulkan`; the OpenGL fallback skips SSAO/SSIL and volumetric
fog).

### Map Tools (the map editor)

`addons/map_tools` adds a **Map Tools** panel to the Godot editor (right dock,
enabled in `project.godot`). Open any map from `scenes/maps/` in the 3D view:

- **Add** spawns (Anyone / BLUE / RED, with a payload stage), capture points
  (next letter, radius, starting owner), cart route corners (checkpoint,
  rollback slope), items, jump pads, blocks and ramps in the map's own
  materials. Each appears where the camera is looking, already selected so
  you can move it with the gizmos, and Ctrl+Z undoes it.
- **Inspector:** spawns, points and route corners have proper Inspector fields
  (team, stage, letter, radius, owner, checkpoint, rollback). In the 3D view
  points draw their capture ring and the cart route draws as a line, with
  rollback stretches in orange and posts at checkpoints.
- **Map picture:** the top of the panel shows the whole map from above - solid
  things as footprints, spawns as team-coloured dots, capture rings with their
  letters, and the cart route (orange on rollback stretches, crosses at
  checkpoints). Click anything in the picture to select it in the 3D view.
- **Check map** lists problems for the map's modes: too few spawns per team,
  spawns inside geometry, duplicate point letters, missing route or
  checkpoints, and anything solid on the cart route.
- **Save and test play** starts a match on the open map in the chosen mode,
  as the chosen fighter, with bots (`tools/quick_play.tscn`).
- **Map info** sets the name, modes, blurb and colour shown in the setup
  screen. **New map** copies a lit, walled template
  (`scenes/maps/_template.tscn`) into `scenes/maps/custom/` and adds it to the
  list. Your maps are kept in `resources/maps/custom_maps.json`, merged into
  `MapList.all()`, so `scripts/map_list.gd` never needs editing by hand.

The core logic is in `addons/map_tools/map_tools_core.gd` and is tested
without the editor by `tests/map_tools_test.tscn`.

### Authoring a map in code

```sh
.venv/bin/python tools/make_map_textures.py   # once, or after changing a palette
python3 tools/build_maps.py          # all maps (or: build_maps.py snowdin)
```

The generator remembers what it wrote (`scenes/maps/.generated.json`). A map
whose file has changed since (because you edited it with Map Tools) is kept
and reported, not overwritten; `--force` overwrites it anyway.

Each map is a `build_<name>()` function using the `Map` helpers: `box`,
`block`, `cyl`, `ramp` (solid wedge, max ~32 degrees), `wall_x`/`wall_z` (with
door gaps and lintels), decoration (`d_box`, `d_cyl`, `d_sphere`, `d_prism`),
`spawn` (with `team=` and `stage=`), `point`, `cart` (with `checkpoint=` and
`rollback=`), `pickup`, `pad`, lights. Register it in `MAPS` at the bottom of the
builder and in `scripts/map_list.gd`. Then run `tests/map_test.tscn` - it fails
if a spawn or item is inside geometry or unreachable on the navmesh.

## Architecture Notes

### Data-Driven Design
All class stats are in `.tres` files under `resources/classes/`. To add a new class:
1. Create a new `.tres` file with the class data
2. Add it to `GameManager._load_class_data()`
3. Create a class card in `class_select.tscn`
4. No code changes needed for balance!

## Characters and Animation

One component, `CharacterAnimator`, drives every character. It picks a back-end
from the class's `ClassData`:

| Back-end | Used by | How it works |
| --- | --- | --- |
| **Rigid** | any class with a `PS1Model` (none right now) | The mesh is baked into six part meshes; each hangs off a `Node3D` pivot that is rotated from code-defined keyframe clips |
| **Skinned** | every fighter | A rigged `PackedScene` (Skeleton3D + AnimationPlayer) is instantiated. Sans's and Chara's/Frisk's GLBs ship clips, mapped onto the game's clip names through `clip_map`; the converted PMX bodies ship none, so `scripts/anim/mmd_rig.gd` generates the same clip set from code, styled per fighter by `scripts/anim/anim_styles.gd` |
| **Temp** | fallback only | A stand-in figure built from primitives in `scripts/anim/temp_rig.gd`, animated procedurally (walk/run from speed, jump/fall, attack/cast/dash/hurt one-shots, death fall) |

`CombatEntity._setup_animator()` only calls `animator.configure(class_data)`.

### Stand-in models

`ClassData.temp_model_id` names a recipe in `temp_rig.gd` (`papyrus`,
`toriel`, `undyne`, `asgore`, `mettaton`, `flowey`, `asriel`, plus `sans`,
`frisk`, `chara` as fallbacks if their model files go missing). Two more,
`mettaton_neo` and `omega_flowey`, are only used as transformation bodies (see
*Transformations* below). Each recipe is
a few dozen boxes/cylinders/spheres on six joints - recognisable silhouettes
(scarf, robe and Delta Rune, fins and ponytail, mane and cape, petals) in a
PS1 low-poly style. With every fighter on a converted PMX body they are only a
fallback, so a missing GLB still gives a playable, animated body instead of an
error.
`rigged_model` wins when both are set; a class with neither renders no body,
without errors.

```
scripts/anim/ps1_model.gd               Bakes a mesh into a 6-part rigid rig
scripts/anim/ps1_anim.gd                Rigid clips, defined as keyframes in code
scripts/anim/character_animator.gd      Both back-ends: selection, blending, reactions
resources/models/<class>.tres           Per-class PS1Model resource (rigid)
resources/classes/<class>.tres          Binds the model / rigged_model + clip map
```

### Rigid rig (Chara, Frisk)

**Body parts:** `HEAD`, `TORSO`, `ARM_L`, `ARM_R`, `LEG_L`, `LEG_R`. The id is
baked into the mesh's `UV2.x` channel at load time.

**Segmentation is automatic** - no authored bone weights. Each vertex's height
within the model decides its part, with left/right limbs split on the X sign.
The bands are `leg_max` / `arm_min` / `head_min` on the PS1Model resource
(normalised: 0 = feet, 1 = crown). Baking runs once per model and is cached, so
spawning many bots is free.

Each part's triangles are split into a separate mesh and parented to a pivot:

```
MeshRoot (fit transform: scale + feet on the origin)
  Pivot_<part> (position = joint, rotation = pose)
    Offset (position = -joint)
      MeshInstance3D (that part's triangles, source units)
```

> **Why nodes instead of a shader:** writing `POSITION` in a spatial `vertex()`
> renders nothing at all in this Godot build (a `vertex()` function on a spatial
> shader produces an empty draw). Rigid part transforms therefore run on real
> `Node3D` pivots. The trade-off is that true PS1 vertex snapping/jitter is not
> applied; nearest-neighbour textures still come from the source materials.

**Clips** - 13 in total, all in `ps1_anim.gd`: `idle`, `walk`, `run`, `jump`,
`land`, `fall`, `attack_melee`, `attack_ranged`, `attack_heavy`, `cast`, `dash`,
`hurt`, `death`. Each is a list of keyframes of per-part euler angles; poses
blend linearly between them. To add one, write a static function returning
`{name, loop, duration, keys}` and register it in `PS1Anim.library()`.

### Skinned rig (Sans)

Sans uses `assets/3DModels/Characters/Sans/Armature.glb`: 53 bones and six
imported clips - `idle`, `walk`, `run`, `bone`, `blaster`, `teleport`.

The class resource maps game clips to those animations:

| Game clip | Sans animation |
| --- | --- |
| `idle` / `walk` / `run` | `idle` / `walk` / `run` (playback speed scales with movement speed) |
| `attack_ranged` | `blaster` |
| `attack_melee`, `attack_heavy` | `bone` |
| `cast` | `blaster` |
| `dash` | `teleport` |
| `hurt` | *not in the GLB* - procedural recoil |
| `death` | *not in the GLB* - procedural fall |

`rigged_height` scales the rig using the **posed mesh span** (not the mesh AABB,
which is the larger bind pose), so the drawn body - skull, hair and boots
included - matches the height; feet land on the entity origin.
`CharacterAnimator.get_visible_height()` returns that drawn height, which the
fighter select uses to match the roster height chart. `rigged_yaw_degrees`
aligns the model's forward with Godot's -Z (180 for every converted PMX model).
`rigged_anim_speed` multiplies every clip's playback rate (`2.0` for the
imported Sans clips, `1.0` for the generated ones, which are authored at speed).
To add a clip, export it in the GLB and add an entry to `clip_map`.

### Transformations

`ClassData.form_models` maps a form name (`undying`, `neo`, ...) to a second
body; `form_heights` gives that body's height in metres and `form_tints` its
tint. The value is either a rigged `PackedScene` or the name of a stand-in
recipe in `temp_rig.gd`. `CombatKit._start_form()` / `_end_form()` call
`CharacterAnimator.set_form()`, which swaps the body and puts the base one back
when the form lapses (respawn clears it too). Undyne's `undying` uses
`UndyneUndying.glb`, Mettaton NEO uses `MettatonNEO.glb` and Omega Flowey uses
`OmegaFlowey.glb`. The `mettaton_neo` and `omega_flowey` stand-in recipes in
`temp_rig.gd` remain as fallbacks for a fighter with no form body at all.

### Animation editor

`tools/anim_editor.tscn` is an in-engine animation editor shaped like Blender's
dope sheet. Run it standalone:

```sh
godot --path . res://tools/anim_editor.tscn
```

Inside Godot it is a top-level **Animation** screen at the top of the editor,
next to 2D / 3D / Script (the `addons/anim_editor` plugin, enabled in
`project.godot`), so the tool runs in the editor window rather than a separate
one. The scene still runs standalone - open `tools/anim_editor.tscn` and press
F6 - which is handy for testing. Nothing from the plugin ships in an exported
game.

The stage is on the right, the transform panel on the left and the dope sheet
along the bottom: one channel per body part, a key diamond in every channel at
each key time, a frame ruler and the playhead. Pick a body (every fighter, plus
each form body) and a clip, then:

| Input | Does |
| --- | --- |
| Drag a diamond | Retime that key |
| Drag the ruler or the empty track | Scrub the playhead |
| Wheel / middle-drag | Zoom around the cursor / pan |
| Space | Play / pause |
| Left / Right (Shift: 10) | Step one frame |
| Up / Down | Previous / next channel |
| I | Insert a key at the playhead |
| X or Delete | Delete the selected key |
| Home | Fit the whole clip in the dope sheet |

In the 3D preview:

| Input | Does |
| --- | --- |
| Click a dot on the body | Select that body part |
| Drag a dot | Turn the part: up/down bends it, left/right swings it (twists the spine and head) |
| Shift-drag / Ctrl-drag a dot | Swing it sideways / twist it |
| Drag with an item in the hand ("Drag item" on) | Move the item; Shift-drag moves it in / out, Ctrl-drag turns it |
| Drag empty space, or right-drag | Orbit the camera around the body |
| Wheel | Zoom in and out |
| Middle-drag | Pan the view |
| Click an axis on the corner gizmo | Look from that side (-X/+X, top/bottom, front/back) |
| F | Reset the view to frame the body's front |

Inside the editor, `Ctrl+S` belongs to Godot, so the shortcuts above only
fire while focus is inside the tool - save with the **Save** button.


The usual way to pose is to click a dot on the body and drag it. The **Bend /
Twist / Side** sliders on the left do the same with exact degrees, and **Whole
body up / down** raises or lowers the body on a key (a crouch, a hop, the bounce
in a run). With **Auto-Key** on, editing a part on a frame that has no key
writes one there; **Snap** keeps everything on the 24 fps frame grid. The
preview interpolates with the same smoothstep curve the game uses, so what the
viewport shows is what plays.

| Button / key | Does |
| --- | --- |
| Undo / Redo (Ctrl+Z, Ctrl+Y) | Step back and forward through your changes to this clip |
| Copy / Paste (Ctrl+C, Ctrl+V) | Copy the whole pose at the playhead; paste it as a key somewhere else |
| Mirror | Swap left and right on this key (pose one step, paste it half a cycle later, mirror it) |
| Reset part / Reset pose | Put the selected part, or every part, back to rest on this key |
| Start blank | Replace the clip with two rest-pose keys, to animate from nothing |
| From generated | Replace the clip with keys sampled from the generated animation |

A clip you have not edited opens with a key about every sixth of a second
taken from the generated animation, so you start from the real motion and can
reshape it instead of rebuilding it.

**Held item placement.** The HELD ITEM panel puts an item in the preview
body's hand (the fighter's own weapon, or any slot from
`resources/items/models.json`) and lets you move it (cm), turn it (degrees) and
resize it. Drag the item in the 3D view to move it, or type exact numbers; the
boxes follow the drag either way. The placement is stored per body, per hand
and per item in `resources/anim/items.json` (`scripts/anim/item_store.gd`) and
`HeldItem` reads the same file, so the weapon sits in game exactly where the
editor shows it. The offset is on top of the default grip, which already keeps
the item on the wrist.

**MODEL...** replaces the selected slot's model file: pick a `.glb`, `.gltf`
or `.obj` and the tool writes it into `resources/items/models.json`, which is
the same file the game and the floor pickups read, so a new model shows up
without code. **Clear** goes back to the built-in stand-in. The item list
itself comes from that manifest, so adding a slot there adds it to the panel.

Sans is the exception: his model file came with its own baked animations and
no part map, so the editor can play him back but not pose him. His clips are
edited in Blender.

Save writes the clip to `resources/anim/clips.json`
(`scripts/anim/anim_store.gd`) and the item placements to
`resources/anim/items.json`, and both back-ends read that file when they
build clips - so the game plays the edited version, and a clip you never touch
keeps its placeholder animation. "Revert" drops one clip's edit, "Reload"
re-reads the file.

**Shipped animation set.** `resources/anim/clips.json` ships a hand-keyed
set for every converted body - all 16 clips for Frisk, Chara, Papyrus, Toriel,
Undyne (and UNDYING), Asgore, God Asriel, Flowey (and Omega), Mettaton EX and
NEO - so the generated placeholders below only show for a clip you Revert.
Each fighter moves like their battle sprites and fan depictions: Papyrus fists
on hips, marching and laughing NYEH HEH HEH; Toriel hands folded, lobbing fire
from open palms; Undyne fist on hip, spear upright, javelin throw and NGAHHH
flex (UNDYING hunched, spear levelled); Asgore trident planted like a staff,
two-handed sweeps, a bow; Asriel always hovering, Chaos Saber cross-slash and
an arms-wide laugh; Frisk friendly and determined (hand over the SOUL, a wave);
Chara head tilted, knife low, a slow creepy flourish; Mettaton EX hip cocked
and switching showman poses, NEO stiff and hovering; Flowey hopping on his
stem, lunging and laughing. One-shots keep the lengths ability timing expects.
These clips use **Flow** interpolation (`"interp": "cubic"` in the file): a
monotone cubic curve through the keys, so motion passes through a key instead
of easing to a stop on every one, while a held pose still holds. The **Flow**
checkbox next to Loop switches a clip between that and the per-key ease.
`AnimStore.sample()` is the one sampler both the game and the editor preview
use. The keys came from `tools/anim_author/` (see its README); re-running its
`export.py` overwrites the file, editor changes included.

The converted PMX bodies get their clips from `scripts/anim/mmd_rig.gd`
(`idle`, `walk`, `run`, `jump`, `fall`, `land`, `attack_melee`,
`attack_melee_2`, `attack_ranged`, `attack_heavy`, `cast`, `dash`, `hurt`,
`death`, `spawn`, `taunt`), so every fighter has animation from day one.
`attack_melee_2` is a backhand that alternates with `attack_melee`; `hurt` is
an upper-body flinch layered over the legs like every other action; `death` goes limp while the
procedural fall tips the body; `spawn` rises out of a kneel on respawn. All of
them show up in the animation editor like any other clip. Bodies that ship
their own clips (Sans) fall back to what they have.

Those generated clips are shared, so `scripts/anim/anim_styles.gd` bends them
per fighter, keyed by the model file the class ships: Toriel keeps her hands
folded in her sleeves and lobs fire with both palms, Papyrus marches with a
bouncy chest-out strut, Undyne hunches over her spear and stomps, Flowey bobs
and hops on his stem, Mettaton switches showman poses mid-idle while NEO stays
stiff, Asgore barely swings a heavy arm, Asriel floats instead of walking, and
Frisk and Chara move like the kids they are (Chara slower, head down). A
persona also sets the pace of the loops, so Papyrus's march is quicker than
Asgore's lope. Sans is untouched - his GLB ships its own animation.

**Held items** ride the wrist bone. `CharacterAnimator._update_hand_slots()`
moves each hand slot onto the wrist every frame, in world space, and turns it
with the forearm (weapon at right angles to the arm), so a bone, knife, spear
or trident stays in the fist through every clip. Nothing is parented into
bone space, which is what used to scale and scatter props. Long weapons are
gripped a third of the way up the shaft.

The item itself comes from `resources/items/models.json`
(`scripts/ItemModels.gd`): set a slot's `model` to a GLB/GLTF/OBJ and it is
used instead of the procedural stand-in, or drop a file named after the item in
`assets/3DModels/Items&Powers/` (`.../Weapons/` works too) and leave the slot
empty. `scale`, `rotation` (degrees) and `offset` (metres) are per slot; the
same manifest covers the floor pickups (Monster Candy, Nice Cream, pie and the
three powerups), which are seated on the floor automatically. Empty slots keep
the stand-ins, so nothing disappears while you fill them in.

Idle is the rig's default pose: the AnimationPlayer's `autoplay` is set to it,
it is applied before the model's first frame, and `stop()` is never called (that
snaps a skeleton back to its bind pose). Missing clips fall back to idle, so the
character never appears in a T-pose.

**Layered actions:** every one-shot - attacks, casts, dashes, taunts and flinches
- blends over the locomotion player on the upper-body bones only, so the
walk/run cycle keeps driving the legs while a hand raises. The layer fades in
over `LAYER_FADE` (0.12 s), holds for the clip's length, then fades its final
pose back into the locomotion cycle, so nothing snaps. Only `death`, `jump`,
`land` and `spawn` (`CharacterAnimator.FULL_BODY_CLIPS`) own the legs, because
those crouch or topple on them. The mask is derived from the skeleton hierarchy
(the highest ancestor of the head with no leg bone beneath it), so converted MMD
rigs with `下半身`/`足` bones mask the same way as English ones, and a clip with
nothing to layer falls back to full-body playback. The imported clips already
contain their weight shift, so the procedural strafe lean is disabled for the
skinned back-end (a global roll on top read as a static tilt).

### Shared behaviour

**How each class's abilities map to clips:**

| Class | Primary | Secondary | Special |
| --- | --- | --- | --- |
| Chara | Melee Knife -> `attack_melee` | Save & Load -> `cast` | 9999 -> `cast` |
| Sans | Bone -> `attack_ranged` | Teleport -> `dash` | Gaster Blaster -> `cast` |
| Frisk | Weapons -> `attack_melee` | Armor -> `cast` | LV 20 -> `cast` |
| Papyrus | Melee Bone -> `attack_melee` | Range Bone -> `attack_ranged` | Blue SOUL -> `cast` |
| Mettaton | Chainsaw Dash -> `dash` | Healing Spin -> `cast` | NEO -> `cast` |
| Asgore | Trident -> `attack_melee` | Break -> `cast` | Trident Spin -> `attack_heavy` |
| Toriel | Fireball -> `attack_ranged` | Fire Wall -> `attack_heavy` | Fire Tunnel -> `attack_heavy` |
| Undyne | Spear -> `attack_ranged` | Spear Spikes -> `attack_melee` | Flurry -> `cast` |
| Flowey | Vine -> `attack_ranged` | Spike Floor -> `attack_heavy` | Omega -> `cast` |
| Asriel | Sword Swipe -> `attack_melee` | Blaster -> `cast` | Falling Stars -> `attack_heavy` |

**Take-off and landing** are driven by the grounded/airborne transition: leaving
the floor plays `jump`, a brief pause plays `land`, and only then does `fall` or
locomotion resume. A skinned rig without jump/land clips keeps cycling its
locomotion animation instead. **Strafing** leans the torso/head (rigid) or the
whole rig (skinned), scaled by speed so a stationary turn stays upright.

**Driving it:** `CombatEntity._update_animator()` feeds horizontal speed and
ground contact each physics frame, so idle/walk/run/fall switch automatically.
Abilities call `animator.play_once()` with a clip chosen by
`CombatEntity._clip_for_effect()`, and `die()`/`respawn()` drive the death state.


### Adding a Character Model
See `assets/PLACEHOLDERS.md`. Papyrus has no model yet and simply renders no
body - a null `ClassData.model` is handled without error.

### Separation of Concerns
- **InputManager**: Pure input polling, no game logic
- **CombatEntity**: Health, cooldowns, status effects, damage handling
- **Player**: Input handling, camera, ability execution
- **Bot**: AI state machine, navigation, ability usage
- **GameManager**: Match flow, spawning, scoreboard
- **UIManager**: UI scene transitions
- **HUD**: Display only, no logic

### Online
- All gameplay state changes go through `CombatEntity` methods, which is what
  lets `Net.blocked()` switch them off on clients (see Online Play)
- `player.gd` reads its controls through `_in()`: `InputManager` for you,
  a `NetInput` for a remote friend on the host
- `GameManager` spawns remote players (host) and puppets (client); every
  fighter gets a network id (`nid` meta) when it is created on the host

## Adding New Classes

Everything a class *is* lives in one `.tres`. Nothing about adding a class
requires touching the entity scripts.

**1. Create `resources/classes/<name>.tres`** (a `ClassData` resource).
Duplicate an existing one and edit the values:

| Group | Key fields |
| --- | --- |
| Identity | `class_display_name`, `description`, `color` |
| Vitals | `max_hp`, `move_speed`, `jump_velocity`, `gravity_scale` |
| Primary | `primary_attack_name`, `primary_damage`, `primary_cooldown`, `primary_range`, `primary_is_projectile`, `primary_projectile_scene`, `primary_projectile_speed` |
| Secondary | `secondary_ability_name`, `secondary_cooldown`, `secondary_effect_type`, `secondary_effect_value`, `secondary_duration`, `secondary_range` |
| Special | `special_ability_name`, `special_cooldown`, `special_effect_type`, `special_effect_value`, `special_duration`, `special_range`, `special_projectile_scene` |

**2. That's it for the roster.** `GameManager` scans `resources/classes/`
(any subfolder) and the fighter select builds its list from that. Add the path
to `CORE_CLASS_PATHS` in `scripts/GameManager.gd` only if you want to control
where it appears in the list.

**3. Give it a body.** Set `rigged_model` (or `model`), or a `temp_model_id`
recipe from `scripts/anim/temp_rig.gd`.

**4. Bots need nothing.** They pick abilities by effect type, not by name.

**5. (Optional) New ability types.** Add a branch to `CombatKit._resolve()` and
an entry to `CombatKit.bot_fits()` so bots know when to use it. Shared bodies
live in `CombatEntity` (`fire_burst`, `place_zone`, `start_dash`,
`melee_sweep`...). Passive mechanics hook in through `CombatKit.tick()`,
`before_damage()` and `on_kill()`.

> **Note:** `GameManager.get_class_data()` falls back to the first registered
> class if the name isn't found, so a typo in step 3 silently picks Chara
> rather than erroring.

## Bot AI

`scripts/entities/bot.gd`, tuned by difficulty (EASY / NORMAL / HARD on the
match setup screen; profiles are the `PROFILES` table at the top):

- **Perception:** only targets fighters inside its view cone, within view
  distance and in line of sight - or whoever just hurt it. Leaves
  spawn-protected fighters alone and avoids piling onto someone two other bots
  are already fighting.
- **Reaction and aim:** a reaction delay before the first shot at a new
  target; aim turns at a limited rate; an error cone that starts wide and
  tightens the longer it tracks the same target. HARD leads moving targets.
- **Fire rate:** slower than a perfect player (x1.9 / x1.4 / x1.05 cooldowns).
- **Damage to you:** bots hit the human for 50% / 75% / 100% (they hit each
  other at full strength).
- **Movement:** keeps its preferred range and strafes; melee fighters close
  in. Goes for healing items when hurt. Roams toward other fighters on big
  maps. Hops low obstacles, backs off and repaths when wedged.
- **Abilities:** chosen by what the effect does (heal when hurt, dash to close
  in, zone on the target...), so new fighters get sensible bot play with no
  per-class code.

## Known Issues / TODO

Assets (see `assets/PLACEHOLDERS.md`) - the game runs without these:
- [ ] Font: drop Determination Mono at `assets/fonts/DeterminationMono.ttf`
      (a system monospace font is used until then)
- [x] Sounds and music (`assets/sounds/`, `assets/sounds/music/`): UI blips,
      pads, pickups, victory/defeat and per-ability/item sounds are real files
      now. No music track ships (the pack has none); the title screen is silent.
- [x] Level surfaces (`tools/make_map_textures.py`): all 31 map textures are
      seamless 32x32 pixel-art tiles in the rip sheets' palettes - the Ruins'
      purple brick, Snowdin's snow/planks/pine, Waterfall's navy cave blocks
      and lit tiles, the CORE's riveted steel, New Home's grey brick and
      cobbles, the Judgement Hall's gold. `--preview` writes a tiled contact
      sheet to `/tmp/ut_tiles.png`.
- [x] In-game effect art from the sliced sheets (`scripts/SpriteFX.gd`): the
      four-point hit spark (`attackeffects_047`), the big star burst (`_078`),
      the knife streak (`_048`) along melee swings, and the real 20x16 SOUL for
      the title screen and the death shatter. The rest of the hand-labelled
      sheets (buttons, room paintings, damage-number digits) still need one
      sprite picked per use, so they are not wired yet.
- [x] SOUL sprite and GAME OVER art, cut by `tools/cut_sprites.py` into
      `assets/ui/`. The room and effect sheets in `replacementassets/` are
      hand-labelled rips with no frame table, so `tools/slice_sheets.py` finds
      their sprites by pixel island instead, into `assets/sprites/` with a
            `manifest.json` of source rects. Purple/pink and the blue and green
      canvases are keyed to transparency, boards of seamless tiles that touch
      each other come out as one sprite, and the sheets' hand-written labels are
      dropped along with the other leftovers.
      The raw packs stay `.gdignore`d and the game only loads the sliced copies.
- [x] Models for Mettaton NEO and Omega Flowey
- [ ] Viewmodels for first person

Gameplay:
- [x] Team modes (capture points, payload)
- [x] Online multiplayer (direct IP; host-run with replayed abilities)
- [ ] Client-side movement prediction (online movement currently waits one
      round trip to the host; aiming does not)
- [ ] Deltarune and AU fighters (drop `.tres` files in `resources/classes/`)

## Tests

Fifteen headless harnesses, all runnable from the command line (exit non-zero
on failure):

```sh
godot --headless --path . res://tests/smoke_test.tscn    # every fighter end-to-end
godot --headless --path . res://tests/input_test.tscn    # input map
godot --headless --path . res://tests/model_test.tscn    # rigid + skinned models
godot --headless --path . res://tests/anim_test.tscn     # animation coverage
godot --headless --path . res://tests/results_test.tscn  # results screen
godot --headless --path . res://tests/map_test.tscn      # every map: spawns, items, pads, navmesh reachability
godot --headless --path . res://tests/modes_test.tscn    # capture points + payload: teams, capture, cart, HUD
godot --headless --path . res://tests/revamp_test.tscn   # air-strafe, knockback, countdown, overtime,
                                                          # powerups, streaks, checkpoints, new clips,
                                                          # held items on the wrist, Sans's dodge,
                                                          # 5CP order and win, payload checkpoints,
                                                          # rollback slopes, forward spawns
godot --headless --path . res://tests/editor_test.tscn   # the animation editor: dots, drag, undo,
                                                          # pose tools, held item placement
godot --headless --path . res://tests/map_tools_test.tscn # Map Tools: checker on every map, blocked
                                                          # route / buried spawn caught, new map, registry
godot --headless --path . res://tests/lighting_test.tscn # biome sky/sun/fog/SSAO on every map, item slots
godot --headless --path . res://tests/net_test.tscn      # online, two real processes over ENet: join,
                                                          # pick, move, attack, hit, die, respawn, leave
godot --headless --path . res://tests/net_test.tscn -- --scenario=payload
                                                          # join mid-match, team assignment, cart sync
godot --headless --path . res://tests/net_replay_test.tscn # every ability replayed on a client: no
                                                          # crashes, no damage, no deaths
godot --headless --path . res://tests/soak_test.tscn -- --seconds=60 --difficulty=1
                                                          # live match on every map in its own mode;
                                                          # reports kills, bot travel, stuck bots,
                                                          # captures / cart progress
```

Screenshots (needs a renderer, not `--headless`):

```sh
xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --path . res://tools/capture_shots.tscn
```

Writes `_shots/` and the map-select previews in `assets/ui/maps/`.

> After adding or removing any script with a `class_name`, rebuild the import
> cache or scripts will fail to resolve their base classes:
> `rm -rf .godot && godot --headless --editor --quit --path .`

## Input Map

Actions are defined in `project.godot` under `[input]` and read only through
`scripts/InputManager.gd`, which is a pure reporter - it holds no gameplay logic.

`InputManager` polls in **`_physics_process`**, not `_process`. This matters: on a
144 Hz display roughly 3 of every 5 frames have no physics step, so edge state
latched in `_process` gets cleared before any entity reads it, silently dropping
key presses. Polling on the physics tick and using `Input.is_action_just_pressed()`
means the engine tracks the frame itself and nothing is dropped.

`move_vector` is **forward/right positive**. `get_move_direction()` multiplies the
camera basis by it directly, so flipping the sign in `_poll_input()` would
invert vertical movement.

To add or rebind an action, edit `[input]` in `project.godot` through the Godot
editor's Input Map dialog. Do not hand-write that section - see the gotchas below.

## Arena Authoring (classic arena)

`scenes/arena/arena.tscn` is the original 60 x 60 arena, generated by
`tools/build_arena.py`. It is no longer in the map rotation (see **Maps**), but
still loads if you point `GameManager.arena_scene_path` at it.

The arenas use explicit `MeshInstance3D` + `StaticBody3D` pairs rather than CSG:
CSG defers mesh generation (so navmesh baking captures empty geometry) and is
much heavier at runtime. `WorldGeometry` must stay a child of
`NavigationRegion3D` because the `NavigationMesh` uses
`SOURCE_GEOMETRY_ROOT_NODE_CHILDREN`.

## Godot 4 Gotchas Hit Along the Way

Kept here because each one cost real debugging time:

- **`Transform3D(...)` in a `.tscn` lists the basis ROW by row** -
  `basis.x` is scalars 0, 3, 6. Writing it column-major mirrors every rotation
  (ramps only worked when they happened to face +Z).
- **Navigation maps sync asynchronously in 4.7.** Right after a bake,
  `map_get_path()` returns nothing for a few dozen frames; wait until
  `map_get_closest_point()` answers before trusting queries.
- **Bake navmeshes from colliders** (`geometry_parsed_geometry_type = 1`), not
  meshes: parsing render meshes at runtime stalls on a GPU readback.
- **Tilted-slab ramps leave a pocket underneath** that a capsule can walk into
  but the navmesh can't see. Ramps are solid wedges (PrismMesh +
  ConvexPolygonShape3D).
- **Area3D hitboxes need `collide_with_areas = true`** in shape and ray
  queries; the default only sees bodies (zones and explosions silently missed).
- **Projectile Area3Ds need `body_entered`** for walls - `area_entered` alone
  lets shots fly through StaticBody3D geometry.
- **Lambdas connected to an autoload's signal outlive the node** that made
  them; connect a method instead, or the call fires with a freed capture.

- **`.tscn` `parent=` paths are absolute from the scene root.** `parent="VBox"`
  looks for `/root/VBox`, not a sibling named `VBox`. A path that doesn't
  resolve silently renames the node to `Parent#Child`, which breaks every
  `get_node()` / `%` lookup. Only `.` means "child of root".
- **Sub-resources must be declared before the `[node]` sections**, or the scene
  fails to parse. Keep `load_steps` equal to
  `ext_resource + sub_resource + 1`.
- **Particle shaders have no `vertex()` function** - only `start()` and
  `process()`. Move particles via the inout `TRANSFORM` matrix
  (`TRANSFORM[3].xyz`).
- **Particle shaders have no `randf()` / `rand_from_seed()` / `FRACTION`.** The
  only randomness source is the `RANDOM_SEED` uint; hash it yourself.
- **`CUSTOM` is a `vec4`**, so `CUSTOM = vec2(...)` doesn't compile.
- **`process_material` must be a `Material`** (e.g. `ParticleProcessMaterial`),
  not a raw `Shader`. Pair it with a `ShaderMaterial` on `material_override`.
- **`NavigationMesh` properties use underscores in `.tscn`**
  (`geometry_parsed_geometry_type`), not `geometry/parsed_geometry_type` -
  the slash form is silently ignored.
- **`emission_energy_multiplier`**, not Godot 3's `emission_energy`.
- **Gravity must accumulate onto `velocity` each frame.** Assigning a single
  frame's worth instead caps the fall speed at ~0.16 m/s and leaves entities
  hovering in mid-air.
- **`[input]` in `project.godot` must use the Godot 4 format**:
  `events": [Object(InputEventKey,..."physical_keycode":87...)].` The Godot 3
  form (`"keycode": "W"`) is *silently dropped* - the action ends up with zero
  bound events and every `Input.is_action_pressed()` returns false with no
  error anywhere. Only edit this section through the editor's Input Map dialog.
- **`get_action_name()` only exists on `InputEventAction`**, not on
  `InputEventKey` / `InputEventJoypadButton` / `InputEventMouseButton`. Raw
  events have to be resolved with `InputMap.event_is_action()` instead.
- **`TEXTURE` is not available in this build's spatial `fragment()` stage.** Use
  an explicit `uniform sampler2D` instead, and assign it with
  `set_shader_parameter`. A single `material_override` cannot give different
  textures to different surfaces - use `set_surface_override_material(i, mat)`
  per surface instead.
- **A `class_name` must not match an autoload's name**, which is why the
  autoload scripts use `GameManagerClass`, `InputManagerClass`, etc.
- **`Resource` and `Node` are unrelated types**, so `resource as Node` is a
  compile error even when it might succeed at runtime.
- **Format strings silently misbehave when the placeholder count and the argument
  count disagree** - `PS1Model._cache_key()` had 8 `%s` and 9 arguments, which
  made every model hash to the same key so all classes rendered Chara.

## Running the Project

1. Open in Godot 4.x (4.7 tested)
2. Press F5 (runs `main_menu.tscn`)
3. FIGHT -> pick a mode, map and rules -> pick a fighter
4. Options (mouse speed, FOV, volume, name, camera, fullscreen) are saved to
   `user://settings.cfg`

## Godot 4 Script Conventions Used

| Rule | Reason |
|------|--------|
| Autoloads use `class_name XxxClass` (not the autoload name) | Godot rejects `class_name` that shadows an autoload singleton name |
| Global classes live in `res://scripts/` root | Godot's class scanner resolves subdirectory classes inconsistently during autoload parse |
| `extends ClassName` (named, not path) | Path-based extends bypasses the global class cache |
| `load()` not `preload()` inside autoloads | `preload()` at parse time cascades before the class cache is active |
| `PhysicsShapeQueryParameters3D.new()` | `.create()` is a Godot 3 API, removed in Godot 4 |
| Untyped vars (`= null`) instead of cross-class type hints | Avoids parse-order dependencies between sibling scripts |
| `entity.get("is_dead")` duck-typing | Same reason — no hard type dependency between scripts |
| No duplicate `class_name` on `const X = preload(...)` | Collides with the global class name; parse error |

## Credits

Undertale characters by Toby Fox. This is a non-commercial fan project.