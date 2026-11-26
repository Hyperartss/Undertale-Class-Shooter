from chars_common import *
from char_frisk import kid


def fixed(clips, fix):
    """Adds a per-rig correction to every key (Papyrus's flat A-pose arms)."""
    for c in clips.values():
        for k in c.keys:
            k["pose"] = combine(k["pose"], fix)
    return clips


# ======================================================================= PAPYRUS
def papyrus(model):
    """THE GREAT PAPYRUS: chest out, fists on hips, never still. Marches with
    big arm swings, runs like an over-eager anime hero, and laughs NYEH HEH HEH
    with a fist thrown to the sky."""
    C = {}
    hips_fists = dict(arm_L=V(-0.3, 0, 0.85), arm_R=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0), elbow_R=V(1.9, -1.1, 0))
    base = pose(spine=V(-0.1), spine2=V(-0.05), head=V(-0.12), **hips_fists)
    k0 = add(base, bob=0.0)
    k1 = add(base, spine=V(-0.04, 0.04, 0.03), head=V(-0.06, 0.28, 0.03), bob=0.008, knee_L=V(0.05))
    k2 = add(base, bob=0.0, knee_L=V(0.12), knee_R=V(0.12), ankle_L=V(0.06), ankle_R=V(0.06))
    k3 = add(base, spine=V(-0.04, -0.04, -0.03), head=V(-0.06, -0.28, -0.03), bob=0.008, knee_R=V(0.05))
    k4 = add(base, bob=0.0, knee_L=V(0.12), knee_R=V(0.12), ankle_L=V(0.06), ankle_R=V(0.06))
    C["idle"] = Clip(2.4, True, [(0, k0), (0.25, k1), (0.5, k2), (0.75, k3), (0.95, k4)])

    march = pose(spine=V(-0.12), head=V(-0.12))
    C["walk"] = gait(0.7, WALK_LEGS, base=march, stride=0.55, knee_gain=1.35, bob=(0.016, 0.024), lean=-0.04,
                     arm=0.85, arm_out=0.12, elbow=0.55, elbow_swing=0.5, hip_twist=0.1, spine_twist=0.12,
                     head_bob=0.08)
    C["run"] = gait(0.5, RUN_LEGS, base=pose(spine=V(0.1), head=V(-0.2)), stride=0.95, knee_gain=1.2,
                    bob=(0.02, 0.03), lean=0.28, arm=1.0, arm_out=0.15, elbow=1.0, elbow_swing=0.5,
                    hip_twist=0.12, spine_twist=0.18)
    C["jump"] = jump(base, arms_up=0.8)
    C["fall"] = fall(pose(), arms=1.0)
    C["land"] = land(base)

    # Bone club: big overhead chop with the right fist, the left stays on the hip.
    keep = dict(arm_L=V(-0.35, 0, 0.75), elbow_L=V(1.25))
    ready = pose(base, arm_R=V(0.5, 0, 0.2), elbow_R=V(0.9))
    wind = pose(base, spine=V(-0.25, 0.3), head=V(-0.2, -0.2), arm_R=V(2.9, 0, 0.2), elbow_R=V(1.0))
    chop = pose(base, spine=V(0.45, -0.2), spine2=V(0.1), head=V(0.15, 0.1), arm_R=V(1.0, 0, -0.1), elbow_R=V(0.0))
    C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, ready), (0.28, wind), (0.44, chop), (0.64, chop), (1.0, base)])
    side = pose(base, spine=V(0.1, 0.5), head=V(0, -0.4), arm_R=V(1.3, 0, -0.6), elbow_R=V(1.2))
    sweep = pose(base, spine=V(0.2, -0.5), head=V(0, 0.35), arm_R=V(1.4, 0, 1.0), elbow_R=V(0.1))
    C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, chop), (0.22, side), (0.44, sweep), (0.64, sweep), (1.0, base)])
    # Throw: wind the bone back past the head, fling it with a lunge.
    back = pose(base, spine=V(-0.2, 0.45), spine2=V(0, 0.2), head=V(-0.1, -0.4), arm_R=V(2.6, 0, 0.5), elbow_R=V(1.6))
    fling = pose(base, spine=V(0.35, -0.35), head=V(0.05, 0.3), arm_R=V(1.4, 0, 0.0), elbow_R=V(-0.1))
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.3, back), (0.5, fling), (0.72, fling), (1.0, base)])
    # Blue attack: a dramatic point, then a two-fisted slam.
    up = pose(base, spine=V(-0.3), head=V(-0.3), arm_R=V(3.0, 0, 0.2), arm_L=V(3.0, 0, 0.2),
              elbow_R=V(0.9), elbow_L=V(0.9))
    slam = pose(base, spine=V(0.55), spine2=V(0.15), head=V(0.2), arm_R=V(1.1, 0, -0.2), arm_L=V(1.1, 0, -0.2),
                elbow_R=V(0.1), elbow_L=V(0.1))
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.4, up), (0.55, slam), (0.78, slam), (1.0, base)])
    point = pose(base, spine=V(-0.15, -0.25), head=V(-0.2, 0.2), arm_R=V(1.6, 0, 0.1), elbow_R=V(0.0),
                 wrist_R=V(-0.2))
    flourish = pose(base, spine=V(0.0, 0.25), head=V(0.05, -0.15), arm_R=V(2.4, 0, 0.9), elbow_R=V(1.4))
    C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.25, flourish), (0.45, point), (0.85, point), (1.0, base)])
    C["dash"] = dash(base)
    C["hurt"] = hurt(base, 1.2)
    C["death"] = death(base)
    C["spawn"] = spawn(base)
    # NYEH HEH HEH: fist to the sky, other on the hip, bouncing with each laugh.
    a = pose(base, spine=V(-0.3, -0.15), head=V(-0.35, 0.15), arm_R=V(3.0, 0, 0.35), elbow_R=V(0.15))
    b = add(a, spine=V(0.1), head=V(0.12), bob=-0.008, arm_R=V(-0.25), elbow_R=V(0.6))
    C["taunt"] = Clip(1.7, False, [(0, base), (0.15, a), (0.3, b), (0.42, a), (0.54, b), (0.66, a), (0.78, b),
                                   (0.88, a), (1.0, base)])
    return C


# ======================================================================= TORIEL
def toriel(model):
    """Toriel: hands folded in her sleeves, calm and upright. Her robe hides
    the legs, so steps stay small; magic comes from open palms."""
    C = {}
    # Upper arms carried forward and a little out so the folded forearms sit
    # in front of her robe instead of sinking into her chest.
    fold = dict(arm_L=V(0.5, 0, 0.24), arm_R=V(0.52, 0, 0.24), elbow_L=V(1.35, -1.0, 0), elbow_R=V(1.35, -0.95, 0),
                wrist_L=V(0.15), wrist_R=V(0.15))
    base = pose(spine=V(-0.02), head=V(0.02), **fold)
    k0 = add(base)
    k1 = add(base, spine=V(0.02, 0, 0.015), head=V(0.02, 0.15, 0.04), hips=V(0, 0.02, 0.01), bob=-0.002)
    k2 = add(base, spine=V(-0.015), head=V(-0.03, 0.05, 0), bob=0.002)
    k3 = add(base, spine=V(0.02, 0, -0.015), head=V(0.03, -0.12, -0.03), hips=V(0, -0.02, -0.01), bob=-0.002)
    C["idle"] = Clip(4.0, True, [(0, k0), (0.25, k1), (0.5, k2), (0.75, k3)])

    def sleeves(p, f):
        for k, v in fold.items():
            p[k] = list(v) if k.startswith("wrist") else [v[0], v[1], v[2]]
        return p
    C["walk"] = gait(1.0, WALK_LEGS, base=pose(spine=V(0.0)), stride=0.32, knee_gain=0.7, bob=(0.007, 0.006),
                     lean=0.02, arm=0.0, hip_twist=0.07, spine_twist=0.04, head_bob=0.02, post=sleeves)

    def run_arms(p, f):
        c = math.cos(2 * math.pi * (f - 0.05))
        p["arm_L"] = [-0.35 * c + 0.2, 0, 0.18]; p["arm_R"] = [0.35 * c + 0.2, 0, 0.18]
        p["elbow_L"] = [1.1, 0, 0]; p["elbow_R"] = [1.1, 0, 0]
        return p
    # Shorter, tucked strides: her robe is one sheet over the legs, and a full
    # stride pushed her knees out through it.
    C["run"] = gait(0.42, RUN_LEGS, base=pose(), stride=0.42, knee_gain=0.45, bob=(0.014, 0.016), lean=0.18,
                    arm=0.0, hip_twist=0.08, spine_twist=0.08, post=run_arms)
    C["jump"] = jump(base, k=0.5, arms_up=0.3)
    C["fall"] = fall(pose(), k=0.4, arms=0.7)
    C["land"] = land(base, k=0.5)

    # Fireball: draw the right palm back to the shoulder, push it out.
    draw_ = pose(base, spine=V(0.0, 0.35), head=V(0, -0.25), arm_R=V(0.9, 0, 0.45), elbow_R=V(2.0), wrist_R=V(0.6))
    push = pose(base, spine=V(0.15, -0.25), head=V(0.05, 0.2), arm_R=V(1.55, 0, 0.05), elbow_R=V(0.05),
                wrist_R=V(0.7))
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.3, draw_), (0.5, push), (0.72, push), (1.0, base)])
    pushL = pose(base, spine=V(0.15, 0.25), head=V(0.05, -0.2), arm_L=V(1.55, 0, 0.05), elbow_L=V(0.05),
                 wrist_L=V(0.7))
    C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, base), (0.3, draw_), (0.46, push), (0.66, push), (1.0, base)])
    C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, push), (0.3, pose(base, spine=V(0, -0.3), arm_L=V(0.9, 0, 0.45),
                                                                    elbow_L=V(2.0), wrist_L=V(0.6))),
                                            (0.46, pushL), (0.66, pushL), (1.0, base)])
    # Fire wall: both hands rise from the hips, palms up, and sweep out.
    low = pose(base, spine=V(0.2), head=V(0.2), arm_L=V(0.2, 0, 0.2), arm_R=V(0.2, 0, 0.2),
               elbow_L=V(1.3), elbow_R=V(1.3), wrist_L=V(-0.5), wrist_R=V(-0.5))
    raise_ = pose(base, spine=V(-0.2), head=V(-0.2), arm_L=V(1.9, 0, 0.6), arm_R=V(1.9, 0, 0.6),
                  elbow_L=V(0.4), elbow_R=V(0.4), wrist_L=V(0.4), wrist_R=V(0.4))
    sweep = pose(base, spine=V(0.1), head=V(0.0), arm_L=V(1.3, 0, 1.1), arm_R=V(1.3, 0, 1.1),
                 elbow_L=V(0.1), elbow_R=V(0.1), wrist_L=V(0.6), wrist_R=V(0.6))
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.3, low), (0.52, raise_), (0.66, sweep), (0.85, sweep),
                                          (1.0, base)])
    cup = pose(base, spine=V(0.1), head=V(0.25), arm_L=V(0.9, 0, -0.1), arm_R=V(0.9, 0, -0.1),
               elbow_L=V(1.3), elbow_R=V(1.3), wrist_L=V(-0.6), wrist_R=V(-0.6))
    open_ = pose(base, spine=V(-0.15), head=V(-0.15), arm_L=V(1.2, 0, 0.9), arm_R=V(1.2, 0, 0.9),
                 elbow_L=V(0.2), elbow_R=V(0.2), wrist_L=V(0.5), wrist_R=V(0.5))
    C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.35, cup), (0.55, open_), (0.85, open_), (1.0, base)])
    C["dash"] = dash(base, 0.7)
    C["hurt"] = hurt(base, 0.8)
    C["death"] = death(base, 0.9)
    C["spawn"] = spawn(base, 0.9)
    # "My child": open arms, a warm tilt of the head, back to folded hands.
    welcome = pose(base, spine=V(-0.05), head=V(0.12, 0, 0.18), arm_L=V(0.8, 0, 0.75), arm_R=V(0.8, 0, 0.75),
                   elbow_L=V(0.5), elbow_R=V(0.5), wrist_L=V(0.3), wrist_R=V(0.3))
    nod = add(welcome, head=V(0.2, 0, -0.05))
    C["taunt"] = Clip(1.7, False, [(0, base), (0.25, welcome), (0.5, nod), (0.72, welcome), (1.0, base)])
    return C


# ======================================================================= UNDYNE
def undyne(model, undying=False):
    """Undyne: the hero of the underground. Feet planted wide, spear upright in
    her right fist, left fist on her hip, bouncing with energy. UNDYING: hunched
    and heaving, spear lowered at you, a slow stalking walk."""
    C = {}
    if undying:
        base = pose(spine=V(0.32), spine2=V(0.12), neck=V(0.05), head=V(-0.3),
                    arm_R=V(0.35, 0, 0.25), elbow_R=V(0.35), arm_L=V(0.25, 0, 0.35), elbow_L=V(0.9),
                    thigh_L=V(0.2, 0, 0.12), thigh_R=V(-0.1, 0, 0.12), knee_L=V(0.35), knee_R=V(0.3), bob=-0.015)
        heave = add(base, spine=V(-0.07), spine2=V(-0.04), head=V(0.05), arm_L=V(0, 0, 0.05), bob=0.004)
        sag = add(base, spine=V(0.05), head=V(-0.04), bob=-0.003)
        C["idle"] = Clip(1.6, True, [(0, base), (0.35, heave), (0.7, sag)])
    else:
        base = pose(spine=V(-0.05), head=V(-0.08),
                    arm_R=V(0.0, 0, 0.3), elbow_R=V(1.2, 0.4, 0),
                    arm_L=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0),
                    thigh_L=V(0.05, 0, 0.14), thigh_R=V(0, 0, 0.14), knee_L=V(0.15), knee_R=V(0.15))
        up = add(base, bob=0.006, spine=V(-0.03), head=V(-0.03, 0.12), knee_L=V(-0.1), knee_R=V(-0.1))
        down = add(base, bob=-0.004, spine=V(0.03), knee_L=V(0.12), knee_R=V(0.12), ankle_L=V(0.08), ankle_R=V(0.08))
        up2 = add(base, bob=0.006, spine=V(-0.03), head=V(-0.03, -0.1), knee_L=V(-0.1), knee_R=V(-0.1))
        C["idle"] = Clip(1.4, True, [(0, down), (0.25, up), (0.5, down), (0.75, up2)])

    def spear_arm(p, f):
        if undying:
            p["arm_R"] = [0.3, 0, 0.3]; p["elbow_R"] = [0.5, 0, 0]
        else:
            p["arm_R"] = [0.05 * math.cos(2 * math.pi * f), 0, 0.3]; p["elbow_R"] = [1.2, 0.4, 0]
        return p
    if undying:
        C["walk"] = gait(1.15, WALK_LEGS, base=pose(spine=V(0.3), spine2=V(0.1), head=V(-0.25)), stride=0.5,
                         bob=(0.014, 0.008), lean=0.05, arm=0.25, elbow=0.6, hip_twist=0.14, spine_twist=0.12,
                         head_bob=-0.02, post=spear_arm)
        C["run"] = gait(0.58, RUN_LEGS, base=pose(spine=V(0.3), head=V(-0.35)), stride=0.9, bob=(0.02, 0.02),
                        lean=0.28, arm=0.8, elbow=0.9, hip_twist=0.14, spine_twist=0.15, post=spear_arm)
    else:
        C["walk"] = gait(0.78, WALK_LEGS, base=pose(spine=V(0.02), head=V(-0.08)), stride=0.6, knee_gain=1.1,
                         bob=(0.016, 0.012), lean=0.04, arm=0.5, elbow=0.45, hip_twist=0.15, spine_twist=0.15,
                         head_bob=0.03, post=spear_arm)
        C["run"] = gait(0.52, RUN_LEGS, base=pose(head=V(-0.15)), stride=1.0, bob=(0.02, 0.026), lean=0.3,
                        arm=0.95, elbow=1.25, elbow_swing=0.35, hip_twist=0.16, spine_twist=0.2, post=spear_arm)
    C["jump"] = jump(base, arms_up=0.7)
    C["fall"] = fall(pose(), arms=0.8)
    C["land"] = land(base)

    # Spear throw (javelin): left arm aims, right draws back over the shoulder.
    aim = pose(base, spine=V(-0.15, 0.55), spine2=V(0, 0.25), head=V(0, -0.5),
               arm_R=V(2.3, 0, 0.7), elbow_R=V(1.5), arm_L=V(1.5, 0, 0.0), elbow_L=V(0.15))
    hurl = pose(base, spine=V(0.4, -0.45), spine2=V(0.1, -0.2), head=V(0.05, 0.35),
                arm_R=V(1.4, 0, -0.1), elbow_R=V(0.05), arm_L=V(-0.4, 0, 0.45), elbow_L=V(1.0))
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.3, aim), (0.48, hurl), (0.7, hurl), (1.0, base)])
    # Spear spikes: stab down into the floor.
    lift = pose(base, spine=V(-0.2, 0.15), head=V(-0.15), arm_R=V(2.8, 0, 0.2), elbow_R=V(0.6),
                arm_L=V(0.8, 0, 0.4), elbow_L=V(0.4))
    stab = pose(base, spine=V(0.55, -0.1), spine2=V(0.15), head=V(0.15), arm_R=V(0.6, 0, 0.0), elbow_R=V(0.0),
                arm_L=V(0.3, 0, 0.6), elbow_L=V(0.6))
    C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, base), (0.3, lift), (0.45, stab), (0.7, stab), (1.0, base)])
    swing = pose(base, spine=V(0.15, -0.55), head=V(0, 0.4), arm_R=V(1.3, 0, 0.95), elbow_R=V(0.3),
                 arm_L=V(0.4, 0, 0.3))
    C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, stab), (0.25, pose(base, spine=V(0, 0.4), arm_R=V(1.2, 0, -0.5),
                                                                    elbow_R=V(1.0))),
                                            (0.45, swing), (0.66, swing), (1.0, base)])
    # Flurry: thrust the right arm forward and command the spears.
    gather = pose(base, spine=V(0.1, 0.3), head=V(0.05, -0.2), arm_R=V(0.6, 0, -0.3), elbow_R=V(2.0),
                  arm_L=V(0.5, 0, 0.5), elbow_L=V(1.6))
    command = pose(base, spine=V(-0.1, -0.3), head=V(-0.15, 0.2), arm_R=V(1.6, 0, 0.0), elbow_R=V(0.0),
                   wrist_R=V(-0.4), arm_L=V(-0.3, 0, 0.6), elbow_L=V(1.3))
    C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.28, gather), (0.42, command), (0.85, command), (1.0, base)])
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.35, lift), (0.5, stab), (0.8, stab), (1.0, base)])
    C["dash"] = dash(base, 1.1)
    C["hurt"] = hurt(base)
    C["death"] = death(base)
    C["spawn"] = spawn(base)
    # NGAHHH!: both fists clenched, arms flexed, roaring at the sky.
    flex = pose(base, spine=V(-0.3), spine2=V(-0.1), head=V(-0.45), arm_L=V(0.5, 0, 1.2), arm_R=V(0.5, 0, 1.2),
                elbow_L=V(2.0), elbow_R=V(2.0), wrist_L=V(0.3), wrist_R=V(0.3))
    shake = add(flex, spine=V(0.03, 0, 0.03), head=V(0.04, 0, 0.05), bob=0.003)
    shake2 = add(flex, spine=V(-0.02, 0, -0.03), head=V(0, 0, -0.05))
    crouch = pose(base, spine=V(0.4), head=V(0.1), arm_L=V(0.6, 0, 0.3), arm_R=V(0.6, 0, 0.3),
                  elbow_L=V(1.8), elbow_R=V(1.8), bob=-0.01)
    C["taunt"] = Clip(1.7, False, [(0, base), (0.18, crouch), (0.32, flex), (0.45, shake), (0.56, shake2),
                                   (0.67, shake), (0.78, flex), (1.0, base)])
    return C


# ======================================================================= ASGORE
def asgore(model):
    """King ASGORE: big, gentle, heavy. Trident upright in his right hand like a
    staff, cape doing the moving, slow breaths. When he fights, every swing
    comes from the hips and shoulders."""
    C = {}
    base = pose(spine=V(-0.03), head=V(0.04),
                arm_R=V(0.0, 0, 0.3), elbow_R=V(1.2, 0.4, 0), arm_L=V(0.08, 0, 0.18), elbow_L=V(0.25),
                thigh_L=V(0, 0, 0.06), thigh_R=V(0, 0, 0.06))
    inhale = add(base, spine=V(-0.035), spine2=V(-0.02), head=V(-0.03, 0.06), arm_L=V(0, 0, 0.03), bob=0.003)
    exhale = add(base, spine=V(0.02), head=V(0.03, -0.04), bob=-0.002)
    C["idle"] = Clip(4.4, True, [(0, base), (0.4, inhale), (0.75, exhale)])

    def trident(p, f):
        p["arm_R"] = [0.04 * math.cos(2 * math.pi * f), 0, 0.3]; p["elbow_R"] = [1.2, 0.4, 0]
        return p
    C["walk"] = gait(1.15, WALK_LEGS, base=pose(head=V(0.04)), stride=0.45, knee_gain=0.9, bob=(0.012, 0.006),
                     lean=0.06, arm=0.25, arm_out=0.12, elbow=0.35, hip_twist=0.1, spine_twist=0.06,
                     head_bob=0.02, post=trident)
    C["run"] = gait(0.5, RUN_LEGS, base=pose(), stride=0.95, knee_gain=0.9, bob=(0.02, 0.016), lean=0.22,
                    arm=0.6, arm_out=0.15, elbow=1.0, hip_twist=0.12, spine_twist=0.1, post=trident)
    C["jump"] = jump(base, k=0.85, arms_up=0.4)
    C["fall"] = fall(pose(), k=0.7, arms=0.7)
    C["land"] = land(base, k=1.1)

    # Trident thrust, two-handed.
    draw_ = pose(base, spine=V(-0.05, 0.45), spine2=V(0, 0.2), head=V(0, -0.35),
                 arm_R=V(0.6, 0, 0.35), elbow_R=V(1.9), arm_L=V(1.0, 0, -0.1), elbow_L=V(1.5))
    thrust = pose(base, spine=V(0.3, -0.25), spine2=V(0.1, -0.1), head=V(0.05, 0.2),
                  arm_R=V(1.3, 0, 0.0), elbow_R=V(0.9), arm_L=V(1.4, 0, -0.25), elbow_L=V(0.6))
    C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, base), (0.3, draw_), (0.48, thrust), (0.7, thrust), (1.0, base)])
    C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, thrust), (0.3, draw_), (0.48, thrust), (0.7, thrust), (1.0, base)])
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.3, draw_), (0.5, thrust), (0.72, thrust), (1.0, base)])
    # Trident spin: wind all the way round, a huge flat sweep.
    wind = pose(base, spine=V(0.05, 0.8), spine2=V(0, 0.35), head=V(0, -0.5),
                arm_R=V(1.2, 0, -0.6), elbow_R=V(0.8), arm_L=V(1.2, 0, -0.4), elbow_L=V(1.2))
    sweep = pose(base, spine=V(0.2, -0.8), spine2=V(0.05, -0.35), head=V(0, 0.45),
                 arm_R=V(1.4, 0, 1.0), elbow_R=V(0.4), arm_L=V(1.3, 0, 0.2), elbow_L=V(0.8))
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.35, wind), (0.58, sweep), (0.8, sweep), (1.0, base)])
    # Break: plant the trident and spread the free hand - fire gathers.
    plant = pose(base, spine=V(0.2), head=V(0.2), arm_R=V(0.6, 0, 0.1), elbow_R=V(1.0),
                 arm_L=V(0.9, 0, 0.2), elbow_L=V(1.6), wrist_L=V(-0.4))
    flare = pose(base, spine=V(-0.15), head=V(-0.15), arm_R=V(0.45, 0, 0.15), elbow_R=V(1.2),
                 arm_L=V(1.2, 0, 1.0), elbow_L=V(0.15), wrist_L=V(0.5))
    C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.35, plant), (0.55, flare), (0.85, flare), (1.0, base)])
    C["dash"] = dash(base, 0.8)
    C["hurt"] = hurt(base, 0.7)
    C["death"] = death(base, 0.9)
    C["spawn"] = spawn(base, 0.9)
    # A kind king: hand to the chest, a slow bow.
    hand = pose(base, arm_L=V(0.7, 0, -0.25), elbow_L=V(1.9), spine=V(0.0), head=V(0.1))
    bow = add(hand, spine=V(0.4), spine2=V(0.1), head=V(0.2))
    C["taunt"] = Clip(1.7, False, [(0, base), (0.22, hand), (0.48, bow), (0.7, bow), (0.85, hand), (1.0, base)])
    return C


# ======================================================================= ASRIEL
def asriel(model):
    """God of Hyperdeath: never touches the ground. Arms held open, robe
    trailing, a slow drift. Chaos Sabers come from both hands at once."""
    C = {}
    hover = dict(thigh_L=V(0.12, 0, 0.08), thigh_R=V(0.02, 0, 0.08), knee_L=V(0.3), knee_R=V(0.22),
                 ankle_L=V(-0.45), ankle_R=V(-0.45))
    base = pose(spine=V(-0.04), head=V(0.0), arm_L=V(0.2, 0, 0.55), arm_R=V(0.2, 0, 0.55),
                elbow_L=V(0.35), elbow_R=V(0.35), wrist_L=V(0.2), wrist_R=V(0.2), bob=0.035, **hover)
    up = add(base, bob=0.012, spine=V(-0.02), arm_L=V(0, 0, 0.06), arm_R=V(0, 0, 0.05), head=V(-0.03, 0.06))
    down = add(base, bob=-0.008, spine=V(0.02), arm_L=V(0, 0, -0.03), arm_R=V(0, 0, -0.04), head=V(0.02, -0.05),
               knee_L=V(0.08), knee_R=V(0.06))
    C["idle"] = Clip(3.0, True, [(0, base), (0.3, up), (0.75, down)])
    fly = add(base, spine=V(0.25), head=V(-0.2), arm_L=V(-0.4, 0, 0.0), arm_R=V(-0.4, 0, 0.0),
              thigh_L=V(-0.2), thigh_R=V(-0.35), knee_L=V(0.4), knee_R=V(0.3))
    fly_up = add(fly, bob=0.012, thigh_L=V(0.06), arm_L=V(0, 0, 0.05), arm_R=V(0, 0, 0.05))
    C["walk"] = Clip(1.4, True, [(0, fly), (0.5, fly_up)])
    zoom = add(base, spine=V(0.45), spine2=V(0.1), head=V(-0.4), arm_L=V(-0.85, 0, 0.15), arm_R=V(-0.85, 0, 0.15),
               elbow_L=V(-0.2), elbow_R=V(-0.2), thigh_L=V(-0.45), thigh_R=V(-0.6), knee_L=V(0.5), knee_R=V(0.4))
    zoom2 = add(zoom, bob=0.01, arm_L=V(0.08), arm_R=V(0.08), thigh_R=V(0.1))
    C["run"] = Clip(0.9, True, [(0, zoom), (0.5, zoom2)])
    rise = add(base, spine=V(-0.2), head=V(-0.25), arm_L=V(0.4, 0, 0.5), arm_R=V(0.4, 0, 0.5), bob=0.03)
    C["jump"] = Clip(ONESHOT_LEN["jump"], False, [(0, base), (0.25, add(base, bob=-0.01, spine=V(0.15))), (0.7, rise), (1.0, rise)])
    C["fall"] = Clip(1.6, True, [(0, add(base, arm_L=V(0, 0, 0.25), arm_R=V(0, 0, 0.25))),
                                 (0.5, add(base, arm_L=V(0, 0, 0.35), arm_R=V(0, 0, 0.3), bob=0.008))])
    C["land"] = Clip(ONESHOT_LEN["land"], False, [(0, add(base, bob=-0.02, spine=V(0.2), knee_L=V(0.3), knee_R=V(0.3))),
                                  (1.0, base)])

    # Chaos Saber: both arms cross high, then rip outward.
    cross = pose(base, spine=V(-0.15, 0.2), head=V(-0.1, -0.1), arm_L=V(2.2, 0, -0.5), arm_R=V(2.4, 0, -0.55),
                 elbow_L=V(0.8), elbow_R=V(0.8))
    rip = pose(base, spine=V(0.3, -0.15), head=V(0.1, 0.1), arm_L=V(0.9, 0, 1.25), arm_R=V(1.0, 0, 1.2),
               elbow_L=V(0.1), elbow_R=V(0.1))
    C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, base), (0.3, cross), (0.46, rip), (0.68, rip), (1.0, base)])
    low = pose(base, spine=V(0.35, 0.25), arm_L=V(0.4, 0, -0.3), arm_R=V(0.5, 0, -0.3), elbow_L=V(0.6),
               elbow_R=V(0.6))
    up_ = pose(base, spine=V(-0.25, -0.2), head=V(-0.2), arm_L=V(2.7, 0, 0.6), arm_R=V(2.7, 0, 0.6),
               elbow_L=V(0.2), elbow_R=V(0.2))
    C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, rip), (0.25, low), (0.46, up_), (0.66, up_), (1.0, base)])
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.3, cross), (0.5, rip), (0.72, rip), (1.0, base)])
    # Star Blazing: one hand to the sky, then down.
    sky = pose(base, spine=V(-0.35, -0.15), head=V(-0.4), arm_R=V(3.0, 0, 0.3), elbow_R=V(0.05),
               arm_L=V(0.3, 0, 0.9), elbow_L=V(0.3))
    call = pose(base, spine=V(0.35, 0.1), head=V(0.1), arm_R=V(1.2, 0, 0.1), elbow_R=V(0.05),
                arm_L=V(0.3, 0, 0.9), elbow_L=V(0.3))
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.35, sky), (0.55, sky), (0.7, call), (0.88, call), (1.0, base)])
    # Blaster: hands together in front, then thrown open.
    together = pose(base, spine=V(0.15), head=V(0.1), arm_L=V(1.3, 0, -0.35), arm_R=V(1.3, 0, -0.35),
                    elbow_L=V(0.9), elbow_R=V(0.9), wrist_L=V(0.4), wrist_R=V(0.4))
    blast = pose(base, spine=V(-0.2), head=V(-0.2), arm_L=V(1.5, 0, 0.35), arm_R=V(1.5, 0, 0.35),
                 elbow_L=V(0.0), elbow_R=V(0.0), wrist_L=V(0.8), wrist_R=V(0.8))
    C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.35, together), (0.5, blast), (0.85, blast), (1.0, base)])
    C["dash"] = Clip(ONESHOT_LEN["dash"], False, [(0, base), (0.25, zoom), (0.75, zoom), (1.0, base)])
    C["hurt"] = hurt(base, 0.8)
    C["death"] = death(base)
    C["spawn"] = Clip(ONESHOT_LEN["spawn"], False, [(0, add(base, spine=V(0.5), head=V(0.4), arm_L=V(0.9, 0, -0.4),
                                                arm_R=V(0.9, 0, -0.4), elbow_L=V(1.2), elbow_R=V(1.2), bob=-0.03)),
                                    (0.5, add(base, spine=V(-0.25), head=V(-0.3), arm_L=V(0.5, 0, 0.9),
                                              arm_R=V(0.5, 0, 0.9), bob=0.01)),
                                    (1.0, base)])
    # "I'm the absolute GOD": arms flung wide, head back, laughing.
    wide = pose(base, spine=V(-0.3), spine2=V(-0.1), head=V(-0.5), arm_L=V(0.6, 0, 1.3), arm_R=V(0.6, 0, 1.3),
                elbow_L=V(0.1), elbow_R=V(0.1), bob=0.05)
    laugh = add(wide, spine=V(0.08), head=V(0.12), bob=-0.006)
    C["taunt"] = Clip(1.7, False, [(0, base), (0.2, wide), (0.35, laugh), (0.47, wide), (0.59, laugh), (0.72, wide),
                                   (1.0, base)])
    return C


# ======================================================================= FLOWEY
def flowey(model, omega=False):
    """Flowey: a stem and a face. Sways and bobs, hops by springing the stem,
    lunges his head at you, and laughs with his whole stalk. Omega Flowey's
    body is one center bone plus two vine arms."""
    C = {}
    if omega:
        def P(c=V(), aL=V(), aR=V(), eL=V(), eR=V(), bob=0.0):
            return pose(spine=c, head=c, arm_L=aL, arm_R=aR, elbow_L=eL, elbow_R=eR, bob=bob)
        base = P(V(0.0), V(0.0, 0, 0.0), V(0.0, 0, 0.0), V(0.25), V(0.25))
        a = P(V(0.06, 0.08, 0.04), V(0.35, 0, 0.25), V(-0.2, 0, 0.15), V(0.7), V(0.1), 0.015)
        b = P(V(-0.04, -0.08, -0.04), V(-0.2, 0, 0.1), V(0.35, 0, 0.28), V(0.1), V(0.7), -0.012)
        C["idle"] = Clip(3.4, True, [(0, a), (0.5, b)])
        C["walk"] = Clip(1.6, True, [(0, a), (0.5, b)])
        C["run"] = Clip(1.2, True, [(0, add(a, spine=V(0.1), head=V(0.1))), (0.5, add(b, spine=V(0.1), head=V(0.1)))])
        lunge = P(V(0.25), V(0.6, 0, -0.2), V(0.6, 0, -0.2), V(0.1), V(0.1), -0.01)
        rear = P(V(-0.2), V(-0.3, 0, 0.4), V(-0.3, 0, 0.4), V(0.6), V(0.6), 0.02)
        for n in ["attack_melee", "attack_melee_2", "attack_ranged"]:
            C[n] = Clip(ONESHOT_LEN[n], False, [(0, base), (0.35, rear), (0.55, lunge), (0.75, lunge), (1.0, base)])
        C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.4, rear), (0.6, lunge), (0.85, lunge), (1.0, base)])
        C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.4, rear), (0.6, P(V(-0.1), V(0.2, 0, 0.6), V(0.2, 0, 0.6),
                                                                    V(0.1), V(0.1), 0.02)), (1.0, base)])
        for n in ["jump", "land", "dash", "spawn"]:
            C[n] = Clip(ONESHOT_LEN[n], False, [(0, base), (0.5, add(base, bob=0.01)), (1.0, base)])
        C["fall"] = Clip(1.0, True, [(0, a), (0.5, b)])
        C["hurt"] = Clip(ONESHOT_LEN["hurt"], False, [(0, base), (0.3, P(V(-0.15, 0.1), V(-0.2, 0, 0.3), V(-0.2, 0, 0.3))), (1.0, base)])
        C["death"] = Clip(ONESHOT_LEN["death"], False, [(0, base), (0.4, P(V(-0.2))), (1.0, P(V(0.35), V(-0.3, 0, -0.1),
                                                                                V(-0.3, 0, -0.1), V(0.0), V(0.0), -0.02))])
        laugh = P(V(-0.15), V(0.3, 0, 0.5), V(0.3, 0, 0.5), V(0.5), V(0.5), 0.01)
        C["taunt"] = Clip(1.7, False, [(0, base), (0.2, laugh), (0.35, add(laugh, spine=V(0.06), head=V(0.06))),
                                       (0.5, laugh), (0.65, add(laugh, spine=V(0.06), head=V(0.06))), (1.0, base)])
        return C

    def F(s1=V(), s2=V(), n=V(), h=V(), bob=0.0):
        return pose(spine=s1, spine2=s2, neck=n, head=h, bob=bob)
    base = F()
    l = F(V(0.02, 0.1, 0.1), V(0.0, 0.05, 0.08), V(0, 0.04, 0.04), V(-0.03, 0.12, -0.05), 0.0)
    r = F(V(0.02, -0.1, -0.1), V(0.0, -0.05, -0.08), V(0, -0.04, -0.04), V(-0.03, -0.12, 0.05), 0.0)
    mid = F(V(-0.03), V(-0.02), V(0), V(0.05), 0.012)
    C["idle"] = Clip(2.8, True, [(0, l), (0.25, mid), (0.5, r), (0.75, mid)])
    squash = F(V(0.18), V(0.12), V(0.1), V(-0.15), -0.04)
    stretch = F(V(-0.12), V(-0.08), V(-0.05), V(0.1), 0.1)
    C["walk"] = Clip(0.7, True, [(0, squash), (0.35, stretch), (0.6, add(stretch, bob=-0.03)), (0.85, squash)])
    C["run"] = Clip(0.45, True, [(0, add(squash, spine=V(0.1))), (0.4, add(stretch, spine=V(0.15), bob=0.03)),
                                 (0.8, squash)])
    C["jump"] = Clip(ONESHOT_LEN["jump"], False, [(0, base), (0.3, squash), (0.6, stretch), (1.0, add(stretch, bob=-0.03))])
    C["fall"] = Clip(0.6, True, [(0, add(stretch, head=V(-0.1, 0.1))), (0.5, add(stretch, head=V(-0.1, -0.1)))])
    C["land"] = Clip(ONESHOT_LEN["land"], False, [(0, add(squash, bob=-0.02)), (0.5, add(base, bob=0.01, spine=V(-0.05))), (1.0, base)])
    # Vines: the head pulls back, then snaps forward with a grin.
    back = F(V(-0.25), V(-0.15), V(-0.1), V(-0.2), 0.01)
    snap = F(V(0.22), V(0.14), V(0.08), V(-0.06), -0.01)
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.3, back), (0.48, snap), (0.7, snap), (1.0, base)])
    C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, base), (0.3, add(back, spine=V(0, 0.3))), (0.48, add(snap, spine=V(0, -0.3))),
                                          (0.7, add(snap, spine=V(0, -0.3))), (1.0, base)])
    C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, base), (0.3, add(back, spine=V(0, -0.3))),
                                            (0.48, add(snap, spine=V(0, 0.3))), (0.7, add(snap, spine=V(0, 0.3))),
                                            (1.0, base)])
    # Spike floor: duck down into the ground, then pop up.
    duck = F(V(0.32), V(0.22), V(0.08), V(-0.3), -0.08)
    pop = F(V(-0.15), V(-0.1), V(0), V(-0.15), 0.06)
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.35, duck), (0.55, duck), (0.7, pop), (1.0, base)])
    # Omega: shake with power, grow, face to the sky.
    shake = F(V(0.05, 0, 0.08), V(0.03, 0, 0.06), V(0, 0, 0.05), V(0, 0, 0.1), -0.02)
    shake2 = F(V(0.05, 0, -0.08), V(0.03, 0, -0.06), V(0, 0, -0.05), V(0, 0, -0.1), -0.02)
    grow = F(V(-0.2), V(-0.15), V(-0.1), V(-0.35), 0.08)
    C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.15, shake), (0.3, shake2), (0.45, shake), (0.7, grow), (1.0, base)])
    C["dash"] = Clip(ONESHOT_LEN["dash"], False, [(0, base), (0.3, F(V(0.35), V(0.15), V(0.05), V(-0.3), -0.02)), (0.8, snap), (1.0, base)])
    C["hurt"] = Clip(ONESHOT_LEN["hurt"], False, [(0, base), (0.25, F(V(-0.3, 0.2), V(-0.15, 0.1), V(0, 0, 0.1), V(-0.2, 0.2, 0.15))),
                                   (1.0, base)])
    wilt = F(V(0.5, 0, 0.2), V(0.45, 0, 0.15), V(0.4), V(0.5), -0.03)
    C["death"] = Clip(ONESHOT_LEN["death"], False, [(0, base), (0.25, F(V(-0.2), V(-0.1), V(0), V(-0.3))), (0.8, wilt), (1.0, wilt)])
    C["spawn"] = Clip(ONESHOT_LEN["spawn"], False, [(0, F(V(0.3), V(0.3), V(0.2), V(0.3), -0.15)), (0.6, stretch), (1.0, base)])
    # Laughing at you: head thrown back, the whole stalk shaking.
    la = F(V(-0.2), V(-0.15), V(-0.1), V(-0.4, 0, 0.1), 0.02)
    lb = F(V(-0.12), V(-0.1), V(-0.05), V(-0.3, 0, -0.08), 0.0)
    C["taunt"] = Clip(1.7, False, [(0, base), (0.15, la), (0.27, lb), (0.39, la), (0.51, lb), (0.63, la), (0.75, lb),
                                   (1.0, base)])
    return C


# ======================================================================= METTATON
def mettaton(model, neo=False):
    """Mettaton EX: a star on stage at all times. Hip cocked, one hand on it,
    the other up for the audience; a catwalk strut and a leg kick for the
    cameras. NEO: an armoured war machine, stiff and hovering."""
    C = {}
    if neo:
        base = pose(spine=V(-0.05), head=V(-0.05), arm_L=V(0.35, 0, 0.35), arm_R=V(0.35, 0, 0.35),
                    elbow_L=V(0.2), elbow_R=V(0.2), thigh_L=V(0.05, 0, 0.05), thigh_R=V(0.05, 0, 0.05),
                    knee_L=V(0.15), knee_R=V(0.15), ankle_L=V(-0.3), ankle_R=V(-0.3), bob=0.025)
        C["idle"] = Clip(2.0, True, [(0, base), (0.5, add(base, bob=0.008, arm_L=V(0, 0, 0.03), arm_R=V(0, 0, 0.03)))])
        glide = add(base, spine=V(0.2), head=V(-0.15), arm_L=V(-0.4), arm_R=V(-0.4), thigh_L=V(-0.2), thigh_R=V(-0.3))
        C["walk"] = Clip(1.2, True, [(0, glide), (0.5, add(glide, bob=0.006))])
        C["run"] = Clip(0.9, True, [(0, add(glide, spine=V(0.2), arm_L=V(-0.4), arm_R=V(-0.4))),
                                    (0.5, add(glide, spine=V(0.2), arm_L=V(-0.4), arm_R=V(-0.4), bob=0.006))])
        aim = pose(base, spine=V(0.0, 0.15), arm_R=V(1.57, 0, 0.0), elbow_R=V(0.0), head=V(0, -0.1))
        kick = add(aim, spine=V(-0.1), arm_R=V(0.25))
        for n in ["attack_ranged", "attack_melee", "attack_melee_2"]:
            C[n] = Clip(ONESHOT_LEN[n], False, [(0, base), (0.25, aim), (0.42, kick), (0.7, aim), (1.0, base)])
        both = pose(base, arm_L=V(1.57, 0, 0.1), arm_R=V(1.57, 0, 0.1), elbow_L=V(0), elbow_R=V(0))
        C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.3, both), (0.45, add(both, spine=V(-0.12), arm_L=V(0.25),
                                                                                   arm_R=V(0.25))),
                                              (0.8, both), (1.0, base)])
        C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.4, pose(base, arm_L=V(0.3, 0, 1.3), arm_R=V(0.3, 0, 1.3),
                                                                spine=V(-0.2), head=V(-0.2), bob=0.04)), (1.0, base)])
        C["jump"] = Clip(ONESHOT_LEN["jump"], False, [(0, base), (0.6, add(base, bob=0.02)), (1.0, base)])
        C["fall"] = Clip(1.0, True, [(0, base), (0.5, add(base, bob=0.005))])
        C["land"] = Clip(ONESHOT_LEN["land"], False, [(0, add(base, bob=-0.01, knee_L=V(0.3), knee_R=V(0.3))), (1.0, base)])
        C["dash"] = Clip(ONESHOT_LEN["dash"], False, [(0, base), (0.3, add(glide, spine=V(0.25))), (1.0, add(glide, spine=V(0.25)))])
        C["hurt"] = hurt(base, 0.6)
        C["death"] = death(base)
        C["spawn"] = spawn(base)
        C["taunt"] = Clip(1.7, False, [(0, base), (0.3, pose(base, arm_L=V(0.3, 0, 1.4), arm_R=V(0.3, 0, 1.4),
                                                                head=V(-0.3), spine=V(-0.15), bob=0.05)),
                                       (0.7, pose(base, arm_L=V(0.3, 0, 1.4), arm_R=V(0.3, 0, 1.4),
                                                  head=V(-0.3), spine=V(-0.15), bob=0.05)), (1.0, base)])
        return C

    pose_a = pose(hips=V(0, 0.15, 0.1), spine=V(0.0, -0.12, -0.08), spine2=V(0, -0.05), head=V(-0.08, 0.2, 0.06),
                  arm_L=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0),
                  arm_R=V(2.4, 0, 0.45), elbow_R=V(0.3), wrist_R=V(0.3),
                  thigh_L=V(0.08, 0, 0.04), thigh_R=V(0.3, 0, -0.08), knee_R=V(0.35), ankle_R=V(0.2), knee_L=V(0.05))
    pose_b = pose(hips=V(0, -0.15, -0.1), spine=V(0.0, 0.12, 0.08), spine2=V(0, 0.05), head=V(-0.05, -0.15, -0.05),
                  arm_R=V(-0.3, 0, 0.85), elbow_R=V(1.9, -1.1, 0),
                  arm_L=V(1.0, 0, 1.0), elbow_L=V(0.4), wrist_L=V(0.3),
                  thigh_R=V(0.08, 0, 0.04), thigh_L=V(0.3, 0, -0.08), knee_L=V(0.35), ankle_L=V(0.2), knee_R=V(0.05))
    base = pose(hips=V(0, 0.1, 0.06), spine=V(0, -0.06, -0.04), head=V(-0.06, 0.1),
                arm_L=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0), arm_R=V(0.1, 0, 0.15), elbow_R=V(0.4),
                thigh_R=V(0.15, 0, -0.05), knee_R=V(0.2))
    C["idle"] = Clip(4.0, True, [(0, pose_a), (0.2, add(pose_a, arm_R=V(0.15), bob=0.003)), (0.42, pose_a),
                                 (0.55, pose_b), (0.75, add(pose_b, arm_L=V(0.15, 0, 0.1))), (0.92, pose_b)])

    def catwalk(p, f):
        c = math.cos(2 * math.pi * f)
        p = add(p, hips=V(0, 0, 0.12 * c))
        p["arm_L"] = [-0.3, 0, 0.85]; p["elbow_L"] = [1.9, -1.1, 0]
        return p
    C["walk"] = gait(0.82, WALK_LEGS, base=pose(head=V(-0.1)), stride=0.5, bob=(0.012, 0.012), lean=-0.03,
                     arm=0.5, arm_out=0.15, elbow=0.3, hip_twist=0.25, spine_twist=0.2, head_bob=0.02, post=catwalk)
    C["run"] = gait(0.55, RUN_LEGS, base=pose(head=V(-0.15)), stride=0.95, bob=(0.02, 0.022), lean=0.25,
                    arm=0.9, arm_out=0.12, elbow=1.0, hip_twist=0.18, spine_twist=0.18)
    C["jump"] = jump(base)
    C["fall"] = fall(pose())
    C["land"] = land(base)
    # Chainsaw dash: a high showy kick into the lunge.
    kick = pose(base, spine=V(-0.25, 0.1), head=V(-0.1), arm_R=V(1.6, 0, 0.3), elbow_R=V(0.2),
                arm_L=V(0.4, 0, 1.1), elbow_L=V(0.2))
    C["attack_melee"] = Clip(ONESHOT_LEN["attack_melee"], False, [(0, base), (0.3, kick), (0.6, kick), (1.0, base)])
    C["attack_melee_2"] = Clip(ONESHOT_LEN["attack_melee_2"], False, [(0, base), (0.3, mirror(kick)), (0.6, mirror(kick)), (1.0, base)])
    point = pose(base, spine=V(0.05, -0.25), head=V(0, 0.2), arm_R=V(1.57, 0, 0.0), elbow_R=V(0.0), wrist_R=V(-0.3))
    C["attack_ranged"] = Clip(ONESHOT_LEN["attack_ranged"], False, [(0, base), (0.25, point), (0.45, add(point, arm_R=V(0.2), spine=V(-0.1))),
                                           (0.75, point), (1.0, base)])
    C["attack_heavy"] = Clip(ONESHOT_LEN["attack_heavy"], False, [(0, base), (0.3, kick), (0.5, add(kick, spine=V(0.4), arm_R=V(-0.6))),
                                          (0.8, add(kick, spine=V(0.4), arm_R=V(-0.6))), (1.0, base)])
    # Healing spin: arms out, head back.
    spin = pose(base, spine=V(-0.2, 0.3), head=V(-0.3), arm_L=V(0.4, 0, 1.4), arm_R=V(0.4, 0, 1.4),
                elbow_L=V(0.0), elbow_R=V(0.0))
    spin2 = add(spin, spine=V(0, -0.6), head=V(0, 0.3))
    C["cast"] = Clip(ONESHOT_LEN["cast"], False, [(0, base), (0.25, spin), (0.5, spin2), (0.75, spin), (1.0, base)])
    C["dash"] = dash(base)
    C["hurt"] = hurt(base)
    C["death"] = death(base)
    C["spawn"] = spawn(base)
    # OH YES: arm to the sky, the other on the hip, a kiss to the cameras.
    star = pose(base, hips=V(0, 0.15, 0.12), spine=V(-0.15, -0.1, -0.08), head=V(-0.25, 0.2, 0.1),
                arm_R=V(2.9, 0, 0.5), elbow_R=V(0.1), arm_L=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0))
    blow = pose(base, spine=V(0.1, 0.1), head=V(0.0, -0.2), arm_R=V(1.5, 0, -0.2), elbow_R=V(2.0), wrist_R=V(0.5))
    throw = pose(base, spine=V(-0.05, -0.1), head=V(-0.15, 0.1), arm_R=V(1.8, 0, 0.8), elbow_R=V(0.1))
    C["taunt"] = Clip(1.7, False, [(0, base), (0.2, star), (0.42, star), (0.58, blow), (0.72, throw), (0.85, throw),
                                   (1.0, base)])
    return C


BUILDERS = {
    "Frisk": lambda k: kid(k), "Chara": lambda k: kid(k, creepy=True),
    "Papyrus": papyrus, "Toriel": toriel,
    "Undyne": lambda k: undyne(k), "UndyneUndying": lambda k: undyne(k, True),
    "Asgore": asgore, "GodAsriel": asriel,
    "Flowey": lambda k: flowey(k), "OmegaFlowey": lambda k: flowey(k, True),
    "MettatonEX": lambda k: mettaton(k), "MettatonNEO": lambda k: mettaton(k, True),
    "Armature": lambda k: __import__("char_sans").sans(k),
}


def build(key):
    from char_menu import MENU_BUILDERS
    clips = BUILDERS[key](key)
    clips.update(MENU_BUILDERS[key]())
    return clips
