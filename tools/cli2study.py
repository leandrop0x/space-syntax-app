#!/usr/bin/env python3
"""Turn a ss-cli run's output directory into a saved app study.

    tools/cli2study.py <cli_out_dir> <docs_dir> <lat> <lon> <study_m>

Why this exists: the CLI and the app share one engine, so a desktop run IS an
app run — this just packages the CLI's results_*.geojson as the study folder
the app reads (engine_out.json + raw_network.json + cleaning_marks.json +
meta.json). Built for the Chicago R10k run, where the desktop was the only
device with the memory to finish, and useful for any oversized study since.

The payload is written streaming, one segment at a time, for the same reason
the engine now streams its own: at 211k segments the whole thing must never
sit in memory as one object more often than necessary.
"""
import json, math, os, re, shutil, sys
from datetime import datetime, timezone

cli_out, docs, lat_s, lon_s, study_s = sys.argv[1:6]
lat, lon, study_m = float(lat_s), float(lon_s), float(study_s)

gj_path = None
for v in ("vehicular", "pedestrian"):
    p = os.path.join(cli_out, f"results_{v}.geojson")
    if os.path.exists(p):
        gj_path, variant = p, v
        break
if gj_path is None:
    sys.exit(f"no results_*.geojson in {cli_out}")

manifest = {}
mp = os.path.join(cli_out, "manifest.json")
if os.path.exists(mp):
    manifest = json.load(open(mp))
epsg = manifest.get("epsg") or (32700 if lat < 0 else 32600) + int((lon + 180) // 6) + 1

print(f"reading {gj_path} …")
gj = json.load(open(gj_path))
feats = gj["features"]

# radius labels from the first feature's keys, numeric ascending, n last
labels = sorted(
    {m.group(1) for f in feats[:1] for m in
     (re.match(r"NACH_R(.+)$", k) for k in f["properties"]) if m},
    key=lambda l: math.inf if l == "n" else float(l))
n_in = sum(1 for f in feats if f["properties"].get("in_study_area"))

sid = f"{lat:.4f}_{lon:.4f}"
sdir = os.path.join(docs, "studies", sid)
os.makedirs(sdir, exist_ok=True)

print(f"writing payload: {len(feats)} segments, radii {labels}, {n_in} in study")
with open(os.path.join(sdir, "engine_out.json"), "w") as w:
    head = {"stage": "normalize", "variant": variant, "epsg": epsg, "gates": [],
            "radii": labels, "cleaning": manifest.get("cleaning", {}),
            "counts": {"segments": len(feats), "in_study": n_in}}
    w.write(json.dumps(head)[:-1])          # keep the object open
    w.write(',"segments":[')
    for i, f in enumerate(feats):
        p = dict(f["properties"])
        p.setdefault("highway", "residential")
        if i:
            w.write(",")
        w.write(json.dumps({"props": p, "coords": f["geometry"]["coordinates"]}))
    w.write("]}")

with open(os.path.join(sdir, "raw_network.json"), "w") as w:
    w.write(json.dumps({"v": 1,
        "lines": [f["geometry"]["coordinates"] for f in feats]}))

cm = os.path.join(cli_out, "cleaning_marks.json")
if os.path.exists(cm):
    shutil.copy(cm, os.path.join(sdir, "cleaning_marks.json"))

radii_num = [float(l) for l in labels if l != "n"]
meta = {"lat": lat, "lon": lon, "study_m": study_m, "include_private": True,
        "radii": radii_num, "gates": 0, "epsg": epsg, "engine_build": 25,
        "saved": datetime.now(timezone.utc).isoformat()}
json.dump(meta, open(os.path.join(sdir, "meta.json"), "w"))

# a stale checkpoint would offer to "resume" a study that is already complete
ck = os.path.join(sdir, "analysis.ckpt")
if os.path.exists(ck):
    os.unlink(ck)

sz = os.path.getsize(os.path.join(sdir, "engine_out.json")) / 1e6
print(f"study ready: {sdir}  (payload {sz:.0f} MB)")
