"""Sans (rig key "Armature"). His Blender export ships idle, walk, run, bone,
blaster and teleport; these are the clips it lacks, generated through
Armature.rig.json: the menu showcase, taunt, jump/fall/land, hurt, death and
spawn. (menu plays his own baked idle.) Lazy and unbothered: hands in his hoodie pockets, a slouch, a shrug."""
from chars_common import *

POCKETS = dict(arm_L=V(-0.25, 0, 0.28), elbow_L=V(0.8, -0.5, 0), wrist_L=V(0.3),
               arm_R=V(-0.25, 0, 0.28), elbow_R=V(0.8, -0.5, 0), wrist_R=V(0.3))


def sans(key):
    C = {}
    base = pose(spine=V(0.06), head=V(0.05, 0, 0.05), thigh_L=V(0, 0, 0.04), thigh_R=V(0, 0, 0.04), **POCKETS)
    shrug = pose(base, spine=V(-0.02), head=V(-0.05, 0, 0.18), arm_L=V(0.3, 0, 0.5), elbow_L=V(1.4, 0.6, 0),
                 arm_R=V(0.3, 0, 0.5), elbow_R=V(1.4, 0.6, 0), wrist_L=V(-0.4), wrist_R=V(-0.4), bob=0.004)
    heh = add(shrug, head=V(0.08, 0, -0.06), spine=V(0.03), bob=-0.003)
    wave = pose(base, arm_R=V(2.2, 0, 0.35), elbow_R=V(0.9, 0.3, 0), wrist_R=V(-0.2), head=V(0.02, -0.12, 0.12))
    wave2 = add(wave, elbow_R=V(-0.35), arm_R=V(0, 0, 0.15))
    lean = add(base, hips=V(0, 0.08, 0.05), spine=V(0, -0.06, -0.04), head=V(0.02, 0.2, 0.1),
               thigh_R=V(0.1, 0, 0.06), knee_R=V(0.25), knee_L=V(0.05))

    # The game's own throwing pose is baked; these fill the gaps.
    C["taunt"] = Clip(1.7, False, [(0, base), (0.2, shrug), (0.38, heh), (0.52, shrug), (0.66, heh), (0.82, shrug),
                                   (1.0, base)])
    C["jump"] = jump(base, k=0.8, arms_up=0.0)
    for k in C["jump"].keys:  # hands stay in his pockets
        k["pose"].update({p: list(v) for p, v in POCKETS.items()})
    C["fall"] = Clip(1.0, True, [(0, add(base, thigh_L=V(0.3), knee_L=V(0.5), knee_R=V(0.3), spine=V(-0.05))),
                                 (0.5, add(base, thigh_R=V(0.3), knee_R=V(0.5), knee_L=V(0.3), spine=V(-0.05)))])
    C["land"] = land(base, k=0.7)
    for k in C["land"].keys:
        k["pose"].update({p: list(v) for p, v in POCKETS.items()})
    C["hurt"] = hurt(base, 0.8)
    C["death"] = death(base)
    C["spawn"] = spawn(base, 0.8)

    # Fighter select: blinks in (the teleport), straightens up, shrugs.
    duck = add(base, spine=V(0.3), head=V(0.35), knee_L=V(0.5), knee_R=V(0.5), thigh_L=V(0.3), thigh_R=V(0.3),
               bob=-0.03)
    C["menu_intro"] = Clip(1.3, False, [(0, duck), (0.25, duck), (0.45, add(base, bob=0.006)), (0.65, shrug),
                                        (0.85, heh), (1.0, base)])
    # His fighter-select loop is his own baked idle (sans.tres maps menu -> idle).
    return C
