"""Shared one-shot builders, tuned per fighter by parameters."""
from animlib import *


def V(x=0.0, y=0.0, z=0.0):
    return [x, y, z]


def jump(base, k=1.0, arms_up=0.6):
    """Crouch, explode up, tuck. Legs count here (jump is full-body)."""
    crouch = add(base, spine=V(0.30 * k), head=V(-0.18 * k),
                 arm_L=V(-0.55, 0, 0.15), arm_R=V(-0.55, 0, 0.15),
                 elbow_L=V(0.3), elbow_R=V(0.3),
                 thigh_L=V(0.85 * k, 0, 0.04), thigh_R=V(0.85 * k, 0, 0.04),
                 knee_L=V(1.5 * k), knee_R=V(1.5 * k), ankle_L=V(0.6 * k), ankle_R=V(0.6 * k), bob=-0.06 * k)
    push = add(base, spine=V(-0.10 * k), head=V(-0.10),
               arm_L=V(arms_up * 2.0, 0, 0.25), arm_R=V(arms_up * 2.0, 0, 0.25),
               elbow_L=V(0.25), elbow_R=V(0.25),
               thigh_L=V(-0.05, 0, 0.02), thigh_R=V(-0.15, 0, 0.02),
               knee_L=V(0.05), knee_R=V(0.1), ankle_L=V(-0.55), ankle_R=V(-0.55), bob=0.02)
    tuck = add(base, spine=V(0.12 * k), head=V(0.0),
               arm_L=V(arms_up * 1.2, 0, 0.45), arm_R=V(arms_up * 1.2, 0, 0.45),
               elbow_L=V(0.8), elbow_R=V(0.8),
               thigh_L=V(1.05 * k, 0, 0.06), thigh_R=V(0.6 * k, 0, 0.06),
               knee_L=V(1.7 * k), knee_R=V(1.3 * k), ankle_L=V(0.2), ankle_R=V(0.1), bob=0.02)
    return Clip(ONESHOT_LEN["jump"], False, [(0, base), (0.22, crouch), (0.45, push), (0.8, tuck), (1.0, tuck)])


def fall(base, k=1.0, arms=0.9):
    a = add(base, spine=V(-0.06), head=V(-0.1),
            arm_L=V(0.35, 0, arms), arm_R=V(0.25, 0, arms * 0.95), elbow_L=V(0.45), elbow_R=V(0.55),
            thigh_L=V(0.55 * k, 0, 0.06), thigh_R=V(0.05, 0, 0.06), knee_L=V(0.95 * k), knee_R=V(0.55 * k),
            ankle_L=V(-0.25), ankle_R=V(-0.35))
    b = add(base, spine=V(-0.02), head=V(-0.06),
            arm_L=V(0.25, 0, arms * 1.1), arm_R=V(0.35, 0, arms * 1.05), elbow_L=V(0.55), elbow_R=V(0.45),
            thigh_L=V(0.25 * k, 0, 0.06), thigh_R=V(0.35, 0, 0.06), knee_L=V(0.7 * k), knee_R=V(0.85 * k),
            ankle_L=V(-0.3), ankle_R=V(-0.25))
    return Clip(0.9, True, [(0, a), (0.5, b)])


def land(base, k=1.0):
    hit = add(base, spine=V(0.45 * k), head=V(-0.25 * k),
              arm_L=V(0.35, 0, 0.3), arm_R=V(0.35, 0, 0.3), elbow_L=V(0.5), elbow_R=V(0.5),
              thigh_L=V(0.85 * k, 0, 0.06), thigh_R=V(0.8 * k, 0, 0.06), knee_L=V(1.55 * k), knee_R=V(1.5 * k),
              ankle_L=V(0.6 * k), ankle_R=V(0.6 * k), bob=-0.07 * k)
    give = add(base, spine=V(0.2 * k), head=V(-0.1 * k), arm_L=V(0.1, 0, 0.12), arm_R=V(0.1, 0, 0.12),
               thigh_L=V(0.35 * k, 0, 0.03), thigh_R=V(0.35 * k, 0, 0.03), knee_L=V(0.65 * k), knee_R=V(0.65 * k),
               ankle_L=V(0.28 * k), ankle_R=V(0.28 * k), bob=-0.025 * k)
    return Clip(ONESHOT_LEN["land"], False, [(0, hit), (0.3, hit), (0.7, give), (1.0, base)])


def hurt(base, k=1.0):
    hit = add(base, spine=V(-0.32 * k, 0.25 * k, 0.08), spine2=V(-0.12 * k, 0.12 * k, 0),
              neck=V(-0.12 * k), head=V(-0.3 * k, -0.25 * k, 0.12),
              arm_L=V(0.55, 0, 0.45), arm_R=V(0.35, 0, 0.4), elbow_L=V(1.1), elbow_R=V(0.9))
    over = add(base, spine=V(-0.12 * k, 0.1 * k, 0.03), head=V(-0.1 * k, -0.08, 0.04),
               arm_L=V(0.2, 0, 0.18), arm_R=V(0.15, 0, 0.16), elbow_L=V(0.45), elbow_R=V(0.4))
    return Clip(ONESHOT_LEN["hurt"], False, [(0, base), (0.16, hit), (0.42, hit), (0.7, over), (1.0, base)])


def death(base, k=1.0):
    stagger = add(base, spine=V(-0.38, 0.2, 0.05), spine2=V(-0.1), head=V(-0.45, 0.15, 0.1),
                  arm_L=V(0.7, 0, 0.85), arm_R=V(0.5, 0, 0.8), elbow_L=V(0.8), elbow_R=V(0.6),
                  thigh_L=V(0.25, 0, 0.06), knee_L=V(0.45), thigh_R=V(-0.2, 0, 0.06), knee_R=V(0.3), bob=-0.01)
    buckle = add(base, spine=V(0.35, 0.1, -0.05), spine2=V(0.15), neck=V(0.2), head=V(0.35, 0.2, -0.1),
                 arm_L=V(0.35, 0, 0.3), arm_R=V(0.25, 0, 0.25), elbow_L=V(0.4), elbow_R=V(0.5),
                 wrist_L=V(0.4), wrist_R=V(0.4),
                 thigh_L=V(1.0 * k, 0, 0.12), knee_L=V(1.8 * k), thigh_R=V(0.7 * k, 0, 0.1), knee_R=V(1.5 * k),
                 ankle_L=V(0.5), ankle_R=V(0.4), bob=-0.12 * k)
    limp = add(buckle, spine=V(0.1), head=V(0.15), arm_L=V(-0.2, 0, 0.2), arm_R=V(-0.25, 0, 0.15),
               elbow_L=V(-0.2), elbow_R=V(-0.2))
    return Clip(ONESHOT_LEN["death"], False, [(0, base), (0.18, stagger), (0.55, buckle), (0.8, limp), (1.0, limp)])


def spawn(base, k=1.0):
    kneel = add(base, spine=V(0.55), spine2=V(0.15), head=V(0.45),
                arm_L=V(0.45, 0, 0.12), arm_R=V(0.6, 0, 0.12), elbow_L=V(0.9), elbow_R=V(1.2),
                thigh_L=V(1.25 * k, 0, 0.05), knee_L=V(1.8 * k), ankle_L=V(0.55),
                thigh_R=V(0.2, 0, 0.08), knee_R=V(2.1 * k), ankle_R=V(-0.6), bob=-0.22 * k)
    look = add(kneel, head=V(-0.45), spine=V(-0.25))
    rise = add(base, spine=V(-0.12), head=V(-0.1), arm_L=V(-0.25, 0, 0.3), arm_R=V(-0.2, 0, 0.3),
               thigh_L=V(0.2, 0, 0.03), knee_L=V(0.3), bob=0.006)
    return Clip(ONESHOT_LEN["spawn"], False, [(0, kneel), (0.25, look), (0.75, rise), (1.0, base)])


def dash(base, k=1.0):
    lunge = add(base, spine=V(0.55 * k), spine2=V(0.15), head=V(-0.4 * k),
                arm_L=V(-0.9, 0, 0.25), arm_R=V(-0.9, 0, 0.25), elbow_L=V(0.35), elbow_R=V(0.35),
                thigh_L=V(1.0, 0, 0.02), knee_L=V(0.9), thigh_R=V(-0.75, 0, 0.02), knee_R=V(0.65),
                ankle_R=V(-0.4), bob=-0.04)
    return Clip(ONESHOT_LEN["dash"], False, [(0, base), (0.2, lunge), (0.75, lunge), (1.0, add(lunge, spine=V(-0.2)))])
