import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from multiprocessing import Pool
WEAPON = {"Frisk": 0.12, "Chara": 0.12, "Papyrus": 0.3, "Undyne": 0.55, "UndyneUndying": 0.55, "Asgore": 0.55}
def job(a):
    key, names, tag, view = a
    from char_cast import build
    from sheet import sheet, OUT
    js = {k: v.to_json() for k, v in build(key).items()}
    sheet(key, js, names, frames=5, out=os.path.join(OUT, f"{key}_{tag}_{view}.png"), weapon=WEAPON.get(key, 0), idle=js["idle"], view=view, dpi=60)
    return key, tag
if __name__ == "__main__":
    keys = sys.argv[1].split(",")
    sets = [("idle,walk,run,jump,fall,land", "loco"), ("attack_melee,attack_melee_2,attack_ranged,attack_heavy,cast", "atk"), ("dash,hurt,death,spawn,taunt", "misc")]
    if len(sys.argv) > 2: sets = [s for s in sets if s[1] in sys.argv[2].split(",")]
    view = sys.argv[3] if len(sys.argv) > 3 else "tq"
    jobs = [(k, n.split(","), t, view) for k in keys for n, t in sets]
    with Pool(min(len(jobs), os.cpu_count())) as p:
        for r in p.imap_unordered(job, jobs): print(r, flush=True)
