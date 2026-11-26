# anim_author — source of the shipped animation set

These scripts generated `resources/anim/clips.json`, the hand-keyed clip set
every converted body (all fighters except Sans) plays. You do not need them to
play or edit animation: open the **Animation** tab and edit any clip there.

**Re-running `export.py` overwrites `resources/anim/clips.json`**, including
anything you changed in the editor since. Keep a copy first if you have edits.

| File | What it is |
| --- | --- |
| `char_frisk.py` | Frisk and Chara (one kid builder, `creepy=True` for Chara) |
| `char_cast.py` | Papyrus, Toriel, Undyne (+ Undying), Asgore, Asriel, Flowey (+ Omega), Mettaton EX / NEO |
| `chars_common.py` | Shared jump / fall / land / hurt / death / spawn / dash builders |
| `animlib.py` | Pose helpers, the walk / run cycle builder, and a port of `AnimStore.sample()` |
| `rigview.py`, `sheet.py` | Offline preview: a port of `mmd_rig.gd`'s solve + glTF skinning, drawn to contact sheets |
| `export.py` | Writes `clips.json` |
| `batch.py`, `roster.py` | Contact sheets per fighter / one roster page, into `sheets/` |

```sh
pip install pygltflib numpy matplotlib pillow
python3 tools/anim_author/export.py                       # rewrite clips.json
python3 tools/anim_author/batch.py Undyne,Papyrus         # contact sheets
python3 tools/anim_author/roster.py                       # one-page overview
```

Pose units are mmd_rig.gd's: arms/thighs `(forward swing, twist, outward)`,
elbows/knees flex on x, ankles lift the toes on x, spine/neck/head/hips are
plain euler (x nods forward, y turns to the character's left, z leans to the
character's right), `bob` is a fraction of body height. A hand on the hip is a
sideways elbow bend, e.g. `arm (-0.3, 0, 0.8)`, `elbow (0.8, 0, -1.5)`.
