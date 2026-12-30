#!/usr/bin/env python3
"""Collect the licence texts of every crate linked into the Windows program."""
import json, subprocess, hashlib
from pathlib import Path
root = Path(__file__).resolve().parents[1] / "desktop"
meta = json.loads(subprocess.check_output(["cargo", "metadata", "--locked", "--format-version", "1", "--filter-platform", "x86_64-pc-windows-gnu"], cwd=root))
nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
todo, used = [meta["resolve"]["root"]], set()
while todo:  # normal dependencies only, no build or test tools
    i = todo.pop()
    if i in used: continue
    used.add(i)
    todo += [d["pkg"] for d in nodes[i]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]
texts, out = {}, ["Rust packages linked into QENC.exe. Texts shared by several packages are printed once.\n"]
for p in sorted((p for p in meta["packages"] if p["id"] in used and p["name"] != "qenc"), key=lambda p: p["name"]):
    refs = []
    folder = Path(p["manifest_path"]).parent
    for f in sorted(folder.rglob("*")):
        if f.is_file() and f.name.upper().startswith(("LICEN", "COPYING", "NOTICE", "OFL", "UFL", "UNLICENSE")) and f.stat().st_size < 100_000 and len(f.relative_to(folder).parts) <= 2:
            t = f.read_text(errors="replace").strip()
            key = hashlib.sha256(" ".join(t.split()).encode()).hexdigest()
            texts.setdefault(key, (len(texts) + 1, t))
            refs.append(str(texts[key][0]))
    out.append(f'{p["name"]} {p["version"]}  {p["license"]}  [{", ".join(refs) or "see the package repository: " + str(p["repository"])}]')
for n, t in texts.values(): out.append(f"\n{'=' * 20} [{n}] {'=' * 20}\n{t}")
(root / "THIRD_PARTY_LICENSES.txt").write_text("\n".join(out) + "\n")
print(len(used) - 1, "packages")
