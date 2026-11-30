#!/bin/sh
# Ricrea il file installabile dist/claude-assistente-<versione>.plasmoid
cd "$(dirname "$0")"
python3 - <<'PY'
import json, os, zipfile
v = json.load(open("package/metadata.json"))["KPlugin"]["Version"]
os.makedirs("dist", exist_ok=True)
out = f"dist/claude-assistente-{v}.plasmoid"
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for radice, cartelle, file in os.walk("package"):
        cartelle[:] = [c for c in cartelle if c != "__pycache__"]
        for f in file:
            p = os.path.join(radice, f)
            z.write(p, os.path.relpath(p, "package"))
print("Creato", out)
PY
