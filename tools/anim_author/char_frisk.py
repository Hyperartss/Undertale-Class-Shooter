from chars_common import *


def kid(model, creepy=False):
    """Frisk (and Chara with creepy=True): a small, light kid holding a knife in
    the right hand. Frisk is open and determined; Chara is slack-shouldered,
    head tilted down, knife held low and ready."""
    C = {}
    if creepy:
        base = pose(spine=V(0.08), spine2=V(0.04), neck=V(0.08), head=V(0.2, 0, 0.12),
                    arm_L=V(0.0, 0, 0.08), arm_R=V(0.1, 0, 0.2), elbow_L=V(0.3), elbow_R=V(0.35, 0.3, 0))
    else:
        base = pose(spine=V(0.02), head=V(-0.02),
                    arm_L=V(0.05, 0, 0.1), arm_R=V(0.1, 0, 0.2), elbow_L=V(0.35), elbow_R=V(0.35, 0.3, 0))

    # ---------------- idle: weight on one leg, breathing, a look around
    b = base
    if creepy:
        k0 = add(b, hips=V(0, 0.03, 0.02), thigh_L=V(0.04, 0, 0.03), knee_R=V(0.12))
        k1 = add(b, spine=V(0.015), head=V(0.03, 0.06, 0.2), hips=V(0, 0.04, 0.025), bob=-0.002)
        k2 = add(b, spine=V(-0.01), head=V(0.0, -0.04, 0.24), arm_R=V(0.05), elbow_R=V(0.1), bob=0.001)
        k3 = add(b, head=V(0.05, 0.02, 0.06), hips=V(0, 0.02, 0.01))
        C["idle"] = Clip(4.2, True, [(0, k0), (0.3, k1), (0.55, k2), (0.8, k3)])
    else:
        k0 = add(b, hips=V(0, 0.04, 0.03), spine=V(0, -0.02, -0.02), thigh_L=V(0.05, 0, 0.04), knee_R=V(0.15),
                 ankle_R=V(0.08))
        k1 = add(b, hips=V(0, 0.05, 0.035), spine=V(0.03, -0.02, -0.025), head=V(-0.03, 0.25, 0.02),
                 arm_L=V(0.03), knee_R=V(0.18), bob=-0.003)
        k2 = add(b, hips=V(0, -0.03, -0.02), spine=V(-0.01, 0.02, 0.02), head=V(0.0, -0.18, -0.02),
                 thigh_R=V(0.06, 0, 0.04), knee_L=V(0.15), arm_R=V(0.04), bob=0.0)
        k3 = add(b, hips=V(0, -0.02, -0.02), spine=V(0.025, 0.02, 0.02), head=V(-0.04, 0.02, 0),
                 knee_L=V(0.12), bob=-0.003)
        C["idle"] = Clip(3.6, True, [(0, k0), (0.28, k1), (0.55, k2), (0.8, k3)])

    def keep_knife(p, f):
        # The knife hand stays a little forward and swings less than the empty one.
        p["arm_R"][0] = p["arm_R"][0] * 0.6 + 0.05
        p["arm_R"][2] = max(p["arm_R"][2], 0.2)
        p["elbow_R"][0] = max(p["elbow_R"][0], 0.45)
        p["elbow_R"][1] = 0.3
        return p

    if creepy:
        C["walk"] = gait(1.0, WALK_LEGS, base=pose(spine=V(0.06), head=V(0.22, 0, 0.1), neck=V(0.06)),
                         stride=0.42, bob=(0.006, 0.006), lean=0.05, arm=0.22, elbow=0.4, elbow_swing=0.2,
                         hip_twist=0.08, spine_twist=0.06, head_bob=0.02, post=keep_knife)
        C["run"] = gait(0.42, RUN_LEGS, base=pose(head=V(0.1, 0, 0.05)), stride=1.05, bob=(0.018, 0.02),
                        lean=0.32, arm=0.55, elbow=1.1, elbow_swing=0.4, hip_twist=0.1, spine_twist=0.12,
                        post=keep_knife)
    else:
        C["walk"] = gait(0.85, WALK_LEGS, base=pose(), stride=0.5, bob=(0.012, 0.012), lean=0.04, arm=0.42,
                         elbow=0.35, elbow_swing=0.45, hip_twist=0.12, spine_twist=0.12, head_bob=0.04,
                         post=keep_knife)
        C["run"] = gait(0.4, RUN_LEGS, base=pose(), stride=1.1, bob=(0.02, 0.022), lean=0.22, arm=0.75,
                        elbow=1.15, elbow_swing=0.45, hip_twist=0.14, spine_twist=0.16, post=keep_knife)

    C["jump"] = jump(base)
    C["fall"] = fall(base)
    C["land"] = land(base)

    # ---------------- FIGHT: knife slash across the body
    if creepy:
        # Chara: a quick, low, efficient stab-slash. No wind-up flourish.
        ready = add(base, spine=V(0.1, 0.15), head=V(0.0, -0.1))
        coil = add(base, spine=V(0.12, 0.45, 0), spine2=V(0, 0.2), head=V(0.05, -0.35),
                   arm_R=V(0.7, 0, -0.35), elbow_R=V(1.3), arm_L=V(0.2, 0, 0.3))
        cut = add(base, spine=V(0.3, -0.55, 0), spine2=V(0.1, -0.25), head=V(0.0, 0.3),
                  arm_R=V(1.35, 0, 0.55), elbow_R=V(-0.4), wrist_R=V(-0.3), arm_L=V(-0.4, 0, 0.35))
        hold = add(cut, arm_R=V(-0.1, 0, 0.1), spine=V(-0.05, 0.1))
        C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, ready), (0.22, coil), (0.4, cut), (0.6, hold), (1.0, base)])
        back = add(base, spine=V(0.15, -0.5), spine2=V(0, -0.2), head=V(0.05, 0.3),
                   arm_R=V(0.9, 0, 0.75), elbow_R=V(0.9))
        cut2 = add(base, spine=V(0.25, 0.5), spine2=V(0.05, 0.25), head=V(0.0, -0.35),
                   arm_R=V(1.2, 0, -0.45), elbow_R=V(-0.3), arm_L=V(-0.3, 0, 0.3))
        C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, cut), (0.2, back), (0.42, cut2), (0.62, cut2), (1.0, base)])
    else:
        ready = add(base, arm_R=V(0.4, 0, 0.1), elbow_R=V(0.6))
        coil = add(base, spine=V(-0.05, 0.5, 0), spine2=V(0, 0.22), head=V(0.0, -0.4),
                   arm_R=V(1.6, 0, -0.55), elbow_R=V(1.5), arm_L=V(0.3, 0, 0.35), elbow_L=V(0.6))
        cut = add(base, spine=V(0.25, -0.55, 0), spine2=V(0.08, -0.28), head=V(0.0, 0.35),
                  arm_R=V(1.25, 0, 0.75), elbow_R=V(-0.35), arm_L=V(-0.35, 0, 0.3))
        follow = add(cut, arm_R=V(-0.35, 0, 0.15), spine=V(0.05, -0.1), elbow_R=V(0.2))
        C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, ready), (0.26, coil), (0.42, cut), (0.62, follow), (1.0, base)])
        back = add(base, spine=V(0.1, -0.5), spine2=V(0, -0.22), head=V(0, 0.35),
                   arm_R=V(0.7, 0, 0.9), elbow_R=V(1.2), arm_L=V(0.2, 0, 0.3))
        cut2 = add(base, spine=V(0.2, 0.55), spine2=V(0.05, 0.25), head=V(0, -0.4),
                   arm_R=V(1.5, 0, -0.5), elbow_R=V(-0.3), arm_L=V(-0.35, 0, 0.35))
        C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, follow), (0.22, back), (0.44, cut2), (0.64, cut2), (1.0, base)])

    # ---------------- ranged / heavy: overhand throw, two-handed downward stab
    aim = add(base, spine=V(-0.1, 0.4), spine2=V(0, 0.2), head=V(0, -0.35),
              arm_R=V(2.6, 0, 0.35), elbow_R=V(1.3), arm_L=V(1.2, 0, 0.1), elbow_L=V(0.2))
    throw = add(base, spine=V(0.35, -0.4), spine2=V(0.1, -0.2), head=V(0, 0.3),
                arm_R=V(1.2, 0, 0.0), elbow_R=V(-0.1), arm_L=V(-0.4, 0, 0.35))
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.3, aim), (0.5, throw), (0.7, throw), (1.0, base)])
    high = add(base, spine=V(-0.3), head=V(-0.25), arm_R=V(2.9, 0, -0.15), arm_L=V(2.9, 0, -0.15),
               elbow_R=V(0.8), elbow_L=V(0.8))
    stab = add(base, spine=V(0.6), spine2=V(0.15), head=V(0.15), arm_R=V(1.2, 0, -0.25), arm_L=V(1.2, 0, -0.25),
               elbow_R=V(0.0), elbow_L=V(0.0))
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.38, high), (0.52, stab), (0.75, stab), (1.0, base)])

    # ---------------- cast
    if creepy:
        # Raise the knife slowly overhead, savouring it, then bring it down.
        lift = add(base, spine=V(-0.15, 0.1), head=V(-0.15, 0, 0.18), arm_R=V(2.7, 0, 0.2), elbow_R=V(0.6),
                   arm_L=V(0.2, 0, 0.4))
        strike = add(base, spine=V(0.5, -0.15), spine2=V(0.15), head=V(0.25, 0, 0.1),
                     arm_R=V(1.0, 0, 0.05), elbow_R=V(0.1), arm_L=V(-0.3, 0, 0.3))
        C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.4, lift), (0.55, lift), (0.68, strike), (0.85, strike), (1.0, base)])
    else:
        # Hand over the SOUL, then fist out: determination.
        heart = add(base, spine=V(0.18), head=V(0.25), arm_L=V(0.65, 0, -0.2), elbow_L=V(1.8),
                    arm_R=V(0.4, 0, 0.15), elbow_R=V(1.0))
        out = add(base, spine=V(-0.12, -0.15), head=V(-0.15, 0.12), arm_L=V(1.55, 0, 0.1), elbow_L=V(-0.15),
                  wrist_L=V(-0.2), arm_R=V(-0.25, 0, 0.35), elbow_R=V(0.6))
        C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.3, heart), (0.45, heart), (0.58, out), (0.85, out), (1.0, base)])

    C["dash"] = dash(base)
    C["hurt"] = hurt(base)
    C["death"] = death(base)
    C["spawn"] = spawn(base)

    # ---------------- taunt
    if creepy:
        # The smile: head tilts all the way over, knife twirls up to the face.
        a = add(base, head=V(0.1, 0, 0.45), spine=V(0.05, 0, 0.06))
        bb = add(base, head=V(-0.05, 0.1, 0.55), arm_R=V(1.6, 0, 0.0), elbow_R=V(2.0), wrist_R=V(0.6),
                 spine=V(-0.05, 0.1, 0.06))
        c = add(bb, wrist_R=V(-1.0), head=V(0.05, 0.05, 0.5))
        C["taunt"] = Clip(1.7, False, [(0, base), (0.2, a), (0.45, bb), (0.62, c), (0.78, bb), (1.0, base)])
    else:
        # A friendly wave.
        up = add(base, arm_L=V(2.6, 0, 0.45), elbow_L=V(0.5), spine=V(-0.05, 0, -0.06), head=V(-0.12, -0.1, 0.1),
                 hips=V(0, 0, -0.03), bob=0.004)
        w1 = add(up, arm_L=V(0, 0, 0.25), elbow_L=V(0.25))
        w2 = add(up, arm_L=V(0, 0, -0.1), elbow_L=V(-0.1))
        C["taunt"] = Clip(1.7, False, [(0, base), (0.18, up), (0.32, w1), (0.46, w2), (0.6, w1), (0.74, w2),
                                       (0.86, up), (1.0, base)])
    return C
