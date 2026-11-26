"""Fighter-select showcase clips: menu_intro (the entrance when a fighter is
picked, full body) and menu (a long showcase loop). Each is built on the same
stance the fighter uses in game, so the menu reads as the same character."""
from chars_common import *


def _intro(length, keys):
    return Clip(length, False, keys)


def _loop(length, keys):
    return Clip(length, True, keys)


# ------------------------------------------------------------------ Frisk / Chara
def kid_menu(creepy):
    if creepy:
        base = pose(spine=V(0.08), spine2=V(0.04), neck=V(0.08), head=V(0.2, 0, 0.12),
                    arm_L=V(0.0, 0, 0.08), arm_R=V(0.1, 0, 0.2), elbow_L=V(0.3), elbow_R=V(0.35, 0.3, 0))
        down = add(base, spine=V(0.25), neck=V(0.2), head=V(0.45, 0, 0.0), arm_R=V(-0.2), elbow_R=V(-0.4))
        lift = add(base, head=V(-0.15, 0.0, 0.3), arm_R=V(1.2, 0, -0.1), elbow_R=V(1.3), wrist_R=V(0.4))
        face = add(base, head=V(-0.05, 0.1, 0.42), spine=V(-0.04, 0.12), arm_R=V(1.45, 0, -0.25), elbow_R=V(1.55),
                   wrist_R=V(0.3))
        intro = _intro(1.6, [(0, down), (0.35, down), (0.65, lift), (0.85, face), (1.0, face)])
        tilt_l = add(face, head=V(0.0, 0.0, -0.75))
        tilt_r = add(face, head=V(0.03, 0.0, 0.15), spine=V(0.0, 0.0, 0.03))
        twirl = add(face, wrist_R=V(-1.1), head=V(0.05, 0.0, -0.3))
        lean = add(base, spine=V(0.3, 0.1), spine2=V(0.1), head=V(-0.25, 0.0, 0.35), arm_R=V(1.1, 0, 0.0), elbow_R=V(0.6),
                   arm_L=V(-0.2, 0, 0.15), knee_L=V(0.2), knee_R=V(0.2), bob=-0.01)
        menu = _loop(6.4, [(0, face), (0.16, tilt_l), (0.3, tilt_l), (0.42, twirl), (0.52, face), (0.66, lean),
                           (0.8, lean), (0.92, tilt_r)])
        return {"menu_intro": intro, "menu": menu}
    base = pose(spine=V(0.02), head=V(-0.02), arm_L=V(0.05, 0, 0.1), arm_R=V(0.1, 0, 0.2),
                elbow_L=V(0.35), elbow_R=V(0.35, 0.3, 0))
    kneel = pose(spine=V(0.5), spine2=V(0.15), head=V(0.3), arm_L=V(0.5, 0, 0.1), arm_R=V(0.6, 0, 0.12),
                 elbow_L=V(1.0), elbow_R=V(1.2), thigh_L=V(1.25, 0, 0.05), knee_L=V(1.8), ankle_L=V(0.55),
                 thigh_R=V(0.2, 0, 0.08), knee_R=V(2.1), ankle_R=V(-0.6), bob=-0.22)
    stand = add(base, spine=V(-0.08), head=V(-0.15), bob=0.004)
    soul = add(base, spine=V(0.05), head=V(0.15), arm_L=V(0.65, 0, -0.2), elbow_L=V(1.55), arm_R=V(0.3, 0, 0.15),
               elbow_R=V(0.9))
    fist = add(base, spine=V(-0.12, -0.1), head=V(-0.18, 0.1), arm_L=V(1.3, 0, 0.15), elbow_L=V(1.6),
               wrist_L=V(0.2), arm_R=V(0.1, 0, 0.25), elbow_R=V(0.5), bob=0.004)
    intro = _intro(1.5, [(0, kneel), (0.3, add(kneel, head=V(-0.4))), (0.55, stand), (0.72, soul), (0.88, fist),
                         (1.0, fist)])
    relax = add(base, hips=V(0, 0.04, 0.03), knee_R=V(0.15), head=V(0.0, 0.08))
    wave_up = add(base, arm_L=V(2.6, 0, 0.45), elbow_L=V(0.5), spine=V(-0.05, 0, -0.05), head=V(-0.1, -0.08, 0.1),
                  hips=V(0, 0, -0.03))
    w1 = add(wave_up, arm_L=V(0, 0, 0.25), elbow_L=V(0.25))
    w2 = add(wave_up, arm_L=V(0, 0, -0.12), elbow_L=V(-0.12))
    look = add(base, hips=V(0, -0.04, -0.03), knee_L=V(0.15), head=V(-0.05, -0.35, 0.05), spine=V(0, -0.08))
    hug = add(base, spine=V(0.08), head=V(0.12, 0, 0.12), arm_L=V(0.65, 0, -0.2), elbow_L=V(1.55))
    menu = _loop(6.0, [(0, relax), (0.12, wave_up), (0.2, w1), (0.28, w2), (0.36, w1), (0.44, relax),
                       (0.6, look), (0.72, look), (0.82, hug), (0.92, hug)])
    return {"menu_intro": intro, "menu": menu}


# ------------------------------------------------------------------ Papyrus
PAP_FIX = dict(arm_L=V(0, 0, -0.85), arm_R=V(0, 0, -0.85), elbow_L=V(0.55), elbow_R=V(0.55))


def papyrus_menu():
    fists = dict(arm_L=V(-0.3, 0, 0.85), arm_R=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0), elbow_R=V(1.9, -1.1, 0))
    base = pose(spine=V(-0.1), spine2=V(-0.05), head=V(-0.12), **fists)
    crouch = add(base, spine=V(0.35), head=V(0.1), thigh_L=V(0.7, 0, 0.1), thigh_R=V(0.7, 0, 0.1), knee_L=V(1.3),
                 knee_R=V(1.3), ankle_L=V(0.5), ankle_R=V(0.5), bob=-0.06)
    leap = pose(base, spine=V(-0.3), head=V(-0.35), arm_L=V(2.6, 0, 0.7), arm_R=V(2.6, 0, 0.7), elbow_L=V(0.2),
                elbow_R=V(0.2), thigh_L=V(0.4, 0, 0.1), knee_L=V(0.7), bob=0.03)
    hero = pose(base, spine=V(-0.2, -0.15), head=V(-0.25, 0.15), arm_R=V(2.5, 0, 0.55), elbow_R=V(0.1),
                wrist_R=V(-0.2), thigh_R=V(0.3, 0, 0.12), knee_R=V(0.35), hips=V(0, 0.1, 0))
    intro = _intro(1.5, [(0, crouch), (0.25, crouch), (0.45, leap), (0.7, hero), (1.0, hero)])
    hero2 = add(hero, arm_R=V(0.15), spine=V(-0.04), bob=0.006)
    # NYEH HEH HEH: bone-fist thrown up and out to the side, head back, bouncing.
    laugh_a = pose(base, spine=V(-0.3, -0.1), head=V(-0.4, 0.1, 0.05), arm_R=V(2.2, 0, 1.0), elbow_R=V(0.5),
                   bob=0.008)
    laugh_b = pose(base, spine=V(-0.15, -0.1), head=V(-0.2, 0.1, -0.05), arm_R=V(1.9, 0, 1.0), elbow_R=V(0.9),
                   bob=-0.004, knee_L=V(0.12), knee_R=V(0.12))
    point = pose(base, spine=V(0.05, -0.25), head=V(-0.1, 0.2), arm_R=V(1.5, 0, 0.2), elbow_R=V(0.0),
                 wrist_R=V(-0.2), thigh_R=V(0.25, 0, 0.08), knee_R=V(0.2))
    menu = _loop(6.0, [(0, hero), (0.15, hero2), (0.28, hero), (0.38, laugh_a), (0.45, laugh_b), (0.52, laugh_a),
                       (0.59, laugh_b), (0.68, point), (0.84, point), (0.92, hero)])
    return {"menu_intro": intro, "menu": menu}


# ------------------------------------------------------------------ Toriel
def toriel_menu():
    fold = dict(arm_L=V(0.2, 0, 0.12), arm_R=V(0.22, 0, 0.12), elbow_L=V(1.6, -1.2, 0), elbow_R=V(1.6, -1.15, 0),
                wrist_L=V(0.15), wrist_R=V(0.15))
    base = pose(spine=V(-0.02), head=V(0.02), **fold)
    welcome = pose(base, spine=V(-0.06), head=V(0.1, 0, 0.16), arm_L=V(0.85, 0, 0.75), arm_R=V(0.85, 0, 0.75),
                   elbow_L=V(0.45), elbow_R=V(0.45), wrist_L=V(0.3), wrist_R=V(0.3))
    intro = _intro(1.6, [(0, add(base, head=V(0.25), spine=V(0.08))), (0.35, welcome), (0.65, add(welcome, head=V(0.15))),
                         (0.9, base), (1.0, base)])
    sway_l = add(base, hips=V(0, 0.03, 0.015), head=V(0.04, 0.12, 0.08), spine=V(0, 0, 0.015))
    sway_r = add(base, hips=V(0, -0.03, -0.015), head=V(0.04, -0.08, -0.05), spine=V(0, 0, -0.015))
    flame = pose(base, head=V(0.12, -0.25, 0.05), spine=V(0, -0.08), arm_R=V(1.0, 0, 0.35), elbow_R=V(1.6),
                 wrist_R=V(-0.6))
    nod = add(base, head=V(0.25, 0, 0.1), spine=V(0.06))
    menu = _loop(6.4, [(0, base), (0.15, sway_l), (0.3, sway_r), (0.42, flame), (0.6, flame), (0.72, base),
                       (0.82, nod), (0.9, base)])
    return {"menu_intro": intro, "menu": menu}


# ------------------------------------------------------------------ Undyne
def undyne_menu(undying):
    if undying:
        base = pose(spine=V(0.32), spine2=V(0.12), neck=V(0.05), head=V(-0.3), arm_R=V(0.35, 0, 0.25),
                    elbow_R=V(0.35), arm_L=V(0.25, 0, 0.35), elbow_L=V(0.9), thigh_L=V(0.2, 0, 0.12),
                    thigh_R=V(-0.1, 0, 0.12), knee_L=V(0.35), knee_R=V(0.3), bob=-0.015)
        low = add(base, spine=V(0.35), head=V(0.3), knee_L=V(0.5), knee_R=V(0.5), arm_L=V(-0.2), bob=-0.05)
        rise = add(base, spine=V(-0.25), head=V(-0.25), arm_L=V(0.4, 0, 0.5), bob=0.01)
        intro = _intro(1.6, [(0, low), (0.35, low), (0.7, rise), (1.0, base)])
        heave = add(base, spine=V(-0.08), spine2=V(-0.04), head=V(0.05), bob=0.004)
        sag = add(base, spine=V(0.05), head=V(-0.05), bob=-0.004)
        glare = add(base, head=V(-0.1, 0.15, 0.12), arm_R=V(0.5, 0, 0.0), elbow_R=V(0.0))
        menu = _loop(5.6, [(0, base), (0.12, heave), (0.25, sag), (0.37, heave), (0.5, glare), (0.68, glare),
                           (0.8, heave), (0.9, sag)])
        return {"menu_intro": intro, "menu": menu}
    base = pose(spine=V(-0.05), head=V(-0.08), arm_R=V(0.0, 0, 0.3), elbow_R=V(1.2, 0.4, 0),
                arm_L=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0), thigh_L=V(0.05, 0, 0.14), thigh_R=V(0, 0, 0.14),
                knee_L=V(0.15), knee_R=V(0.15))
    crouch = add(base, spine=V(0.4), head=V(0.1), thigh_L=V(0.7), thigh_R=V(0.7), knee_L=V(1.3), knee_R=V(1.3),
                 ankle_L=V(0.5), ankle_R=V(0.5), arm_R=V(-0.2), bob=-0.06)
    sky = pose(base, spine=V(-0.3), head=V(-0.4), arm_R=V(2.9, 0, 0.25), elbow_R=V(0.6), bob=0.01)
    aim = pose(base, spine=V(0.1, -0.2), head=V(-0.1, 0.15), arm_R=V(0.45, 0, 0.1), elbow_R=V(0.0),
               thigh_L=V(0.35, 0, 0.14), knee_L=V(0.35), thigh_R=V(-0.2, 0, 0.14), knee_R=V(0.25))
    intro = _intro(1.5, [(0, crouch), (0.22, crouch), (0.45, sky), (0.62, sky), (0.82, aim), (1.0, aim)])
    up = add(base, bob=0.006, spine=V(-0.03), knee_L=V(-0.1), knee_R=V(-0.1), head=V(-0.03, 0.1))
    down = add(base, bob=-0.004, spine=V(0.03), knee_L=V(0.12), knee_R=V(0.12))
    flex = pose(base, spine=V(-0.2), head=V(-0.3), arm_L=V(0.5, 0, 1.2), elbow_L=V(2.0), wrist_L=V(0.3), bob=0.004)
    menu = _loop(6.0, [(0, down), (0.08, up), (0.16, down), (0.24, up), (0.34, aim), (0.5, aim), (0.6, down),
                       (0.7, flex), (0.84, flex), (0.92, up)])
    return {"menu_intro": intro, "menu": menu}


# ------------------------------------------------------------------ Asgore
def asgore_menu():
    base = pose(spine=V(-0.03), head=V(0.04), arm_R=V(0.0, 0, 0.3), elbow_R=V(1.2, 0.4, 0), arm_L=V(0.08, 0, 0.18),
                elbow_L=V(0.25), thigh_L=V(0, 0, 0.06), thigh_R=V(0, 0, 0.06))
    lift = pose(base, spine=V(-0.12), head=V(-0.1), arm_R=V(1.2, 0, 0.2), elbow_R=V(1.6), bob=0.004)
    plant = pose(base, spine=V(0.15), head=V(0.1), arm_R=V(0.3, 0, 0.15), elbow_R=V(1.2), knee_L=V(0.2),
                 knee_R=V(0.2), bob=-0.012)
    hand = pose(base, arm_L=V(0.7, 0, -0.25), elbow_L=V(1.9), head=V(0.12))
    intro = _intro(1.6, [(0, base), (0.3, lift), (0.45, plant), (0.6, plant), (0.85, hand), (1.0, hand)])
    inhale = add(base, spine=V(-0.04), spine2=V(-0.02), head=V(-0.03, 0.06), bob=0.003)
    kind = pose(base, arm_L=V(0.9, 0, 0.55), elbow_L=V(0.5), wrist_L=V(0.4), head=V(0.12, 0, 0.12), spine=V(0.02))
    bow = add(hand, spine=V(0.3), spine2=V(0.08), head=V(0.2))
    menu = _loop(7.0, [(0, base), (0.14, inhale), (0.28, base), (0.4, kind), (0.55, kind), (0.65, hand), (0.75, bow),
                       (0.85, hand)])
    return {"menu_intro": intro, "menu": menu}


# ------------------------------------------------------------------ God Asriel
def asriel_menu():
    hover = dict(thigh_L=V(0.12, 0, 0.08), thigh_R=V(0.02, 0, 0.08), knee_L=V(0.3), knee_R=V(0.22),
                 ankle_L=V(-0.45), ankle_R=V(-0.45))
    base = pose(spine=V(-0.04), arm_L=V(0.2, 0, 0.55), arm_R=V(0.2, 0, 0.55), elbow_L=V(0.35), elbow_R=V(0.35),
                wrist_L=V(0.2), wrist_R=V(0.2), bob=0.035, **hover)
    crossed = pose(base, spine=V(0.25), head=V(0.3), arm_L=V(1.3, 0, -0.45), arm_R=V(1.3, 0, -0.45),
                   elbow_L=V(1.3), elbow_R=V(1.3), bob=0.0)
    wide = pose(base, spine=V(-0.3), spine2=V(-0.1), head=V(-0.4), arm_L=V(0.6, 0, 1.35), arm_R=V(0.6, 0, 1.35),
                elbow_L=V(0.1), elbow_R=V(0.1), bob=0.06)
    intro = _intro(1.5, [(0, crossed), (0.4, crossed), (0.62, wide), (0.85, wide), (1.0, add(base, bob=0.01))])
    up = add(base, bob=0.012, arm_L=V(0, 0, 0.08), arm_R=V(0, 0, 0.06), head=V(-0.03, 0.08))
    down = add(base, bob=-0.008, arm_L=V(0, 0, -0.04), arm_R=V(0, 0, -0.05), head=V(0.02, -0.06))
    offer = pose(base, arm_R=V(1.3, 0, 0.5), elbow_R=V(0.6), wrist_R=V(-0.5), head=V(0.05, -0.2, 0.08))
    menu = _loop(6.0, [(0, base), (0.15, up), (0.3, down), (0.42, offer), (0.58, offer), (0.7, up), (0.78, wide),
                       (0.86, wide), (0.94, down)])
    return {"menu_intro": intro, "menu": menu}


# ------------------------------------------------------------------ Mettaton
def mettaton_menu(neo):
    if neo:
        base = pose(spine=V(-0.05), head=V(-0.05), arm_L=V(0.35, 0, 0.35), arm_R=V(0.35, 0, 0.35), elbow_L=V(0.2),
                    elbow_R=V(0.2), thigh_L=V(0.05, 0, 0.05), thigh_R=V(0.05, 0, 0.05), knee_L=V(0.15),
                    knee_R=V(0.15), ankle_L=V(-0.3), ankle_R=V(-0.3), bob=0.025)
        wide = pose(base, arm_L=V(0.3, 0, 1.4), arm_R=V(0.3, 0, 1.4), head=V(-0.3), spine=V(-0.15), bob=0.05)
        aim = pose(base, arm_R=V(1.57, 0, 0.0), elbow_R=V(0.0), spine=V(0, 0.15), head=V(0, -0.1))
        intro = _intro(1.4, [(0, add(base, bob=-0.02, spine=V(0.2))), (0.45, wide), (0.8, wide), (1.0, base)])
        menu = _loop(5.6, [(0, base), (0.2, add(base, bob=0.01)), (0.4, aim), (0.58, aim), (0.7, base), (0.82, wide),
                           (0.92, base)])
        return {"menu_intro": intro, "menu": menu}
    hip = dict(arm_L=V(-0.3, 0, 0.85), elbow_L=V(1.9, -1.1, 0))
    star = pose(hips=V(0, 0.15, 0.12), spine=V(-0.15, -0.1, -0.08), head=V(-0.25, 0.2, 0.1), arm_R=V(2.9, 0, 0.5),
                elbow_R=V(0.1), thigh_R=V(0.3, 0, -0.08), knee_R=V(0.35), ankle_R=V(0.2), **hip)
    kick = pose(spine=V(-0.25, 0.1), head=V(-0.15), arm_R=V(2.4, 0, 0.8), elbow_R=V(0.2), arm_L=V(0.4, 0, 1.1),
                elbow_L=V(0.2), thigh_R=V(1.6, 0, 0.1), knee_R=V(0.1), ankle_R=V(-0.4), thigh_L=V(-0.05), bob=0.01)
    intro = _intro(1.4, [(0, pose(spine=V(0.3), head=V(0.3), bob=-0.02)), (0.35, kick), (0.6, kick), (0.85, star),
                         (1.0, star)])
    present = pose(hips=V(0, -0.15, -0.1), spine=V(0, 0.12, 0.08), head=V(-0.05, -0.15, -0.05),
                   arm_R=V(-0.3, 0, 0.85), elbow_R=V(1.9, -1.1, 0), arm_L=V(1.0, 0, 1.0), elbow_L=V(0.4),
                   wrist_L=V(0.3), thigh_L=V(0.3, 0, -0.08), knee_L=V(0.35), ankle_L=V(0.2))
    wide = pose(spine=V(-0.2), head=V(-0.3), arm_L=V(0.4, 0, 1.4), arm_R=V(0.4, 0, 1.4), elbow_L=V(0.05),
                elbow_R=V(0.05), bob=0.006)
    kiss = pose(spine=V(0.1, 0.1), head=V(0.0, -0.2, 0.08), arm_R=V(1.5, 0, -0.2), elbow_R=V(2.0), wrist_R=V(0.5), **hip)
    blow = pose(spine=V(-0.05, -0.1), head=V(-0.15, 0.1), arm_R=V(1.8, 0, 0.8), elbow_R=V(0.1), **hip)
    menu = _loop(6.4, [(0, star), (0.16, add(star, arm_R=V(0.12), bob=0.004)), (0.26, present), (0.42, present),
                       (0.52, wide), (0.64, wide), (0.74, kiss), (0.82, blow), (0.92, star)])
    return {"menu_intro": intro, "menu": menu}


# ------------------------------------------------------------------ Flowey
def flowey_menu(omega):
    if omega:
        def P(c=V(), aL=V(), aR=V(), eL=V(), eR=V(), bob=0.0):
            return pose(spine=c, head=c, arm_L=aL, arm_R=aR, elbow_L=eL, elbow_R=eR, bob=bob)
        a = P(V(0.06, 0.08, 0.04), V(0.35, 0, 0.25), V(-0.2, 0, 0.15), V(0.7), V(0.1), 0.015)
        b = P(V(-0.04, -0.08, -0.04), V(-0.2, 0, 0.1), V(0.35, 0, 0.28), V(0.1), V(0.7), -0.012)
        rear = P(V(-0.2), V(-0.3, 0, 0.5), V(-0.3, 0, 0.5), V(0.7), V(0.7), 0.03)
        intro = _intro(1.4, [(0, P(V(0.2), bob=-0.05)), (0.5, rear), (1.0, a)])
        menu = _loop(5.0, [(0, a), (0.3, b), (0.55, rear), (0.7, b)])
        return {"menu_intro": intro, "menu": menu}

    def F(s1=V(), s2=V(), n=V(), h=V(), bob=0.0):
        return pose(spine=s1, spine2=s2, neck=n, head=h, bob=bob)
    under = F(V(0.3), V(0.3), V(0.2), V(0.3), -0.3)
    pop = F(V(-0.15), V(-0.1), V(-0.05), V(0.1), 0.08)
    howdy = F(V(0.05, 0.1, 0.08), V(0.03, 0.05, 0.06), V(0, 0.04, 0.04), V(-0.05, 0.15, -0.2), 0.0)
    intro = _intro(1.2, [(0, under), (0.3, under), (0.55, pop), (0.75, add(howdy, bob=-0.015)), (1.0, howdy)])
    smug = F(V(0.02, -0.1, -0.1), V(0.0, -0.05, -0.08), V(0, -0.04, -0.04), V(0.05, -0.12, 0.25), 0.0)
    lean = F(V(0.18), V(0.12), V(0.08), V(-0.12, 0, 0.1), -0.01)
    laugh = F(V(-0.2), V(-0.15), V(-0.1), V(-0.4, 0, 0.1), 0.02)
    laugh2 = F(V(-0.12), V(-0.1), V(-0.05), V(-0.3, 0, -0.08), 0.0)
    menu = _loop(6.0, [(0, howdy), (0.15, smug), (0.3, howdy), (0.42, lean), (0.55, lean), (0.65, laugh),
                       (0.71, laugh2), (0.77, laugh), (0.83, laugh2), (0.92, smug)])
    return {"menu_intro": intro, "menu": menu}


MENU_BUILDERS = {
    "Frisk": lambda: kid_menu(False), "Chara": lambda: kid_menu(True),
    "Papyrus": papyrus_menu, "Toriel": toriel_menu,
    "Undyne": lambda: undyne_menu(False), "UndyneUndying": lambda: undyne_menu(True),
    "Asgore": asgore_menu, "GodAsriel": asriel_menu,
    "MettatonEX": lambda: mettaton_menu(False), "MettatonNEO": lambda: mettaton_menu(True),
    "Flowey": lambda: flowey_menu(False), "OmegaFlowey": lambda: flowey_menu(True),
    "Armature": lambda: {},  # Sans: char_sans.py builds his menu clips with the rest
}
