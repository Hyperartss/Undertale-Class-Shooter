import os, sys, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from char_cast import build, BUILDERS
out = {"version": 1, "models": {}}
for key in BUILDERS:
    clips = build(key)
    out["models"][key] = {name: c.to_json() for name, c in sorted(clips.items())}
path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "resources", "anim", "clips.json")
with open(path, "w") as f:
    f.write(json.dumps(out, indent="\t") + "\n")
n = sum(len(v) for v in out["models"].values())
print(path, n, "clips", sum(len(c["keys"]) for v in out["models"].values() for c in v.values()), "keys")
