#!/usr/bin/env python3
# tools/square-audit.py CELL.json.gz LAT LON RADIUS_M
# Punchlist P21, squares (S1-S3). What does the downloaded map hold at a square: streets kept today,
# paths drawn across it, steps, area polygons, separately drawn sidewalks. Read-only.
# Example (Trafalgar Square, London region cell): tools/square-audit.py c5150_-15.json.gz 51.50800 -0.12805 110
import gzip, json, math, sys, collections
cell, lat0, lon0, R = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
ex = json.load(gzip.open(cell))
nodes = {n['id']: (n['lat'], n['lon']) for n in ex['nodes']}
def d(p): return 6371008.8 * math.hypot(math.radians(p[0]-lat0), math.radians(p[1]-lon0) * math.cos(math.radians(lat0)))
def length(w):
    t, p = 0.0, None
    for i in w['nodes']:
        q = nodes.get(i)
        if q and p: t += 6371008.8 * math.hypot(math.radians(q[0]-p[0]), math.radians(q[1]-p[1]) * math.cos(math.radians(lat0)))
        if q: p = q
    return t
VEH = {"motorway","trunk","primary","secondary","tertiary","unclassified","residential","living_street","motorway_link","trunk_link","primary_link","secondary_link","tertiary_link"}
rows = collections.Counter(); km = collections.Counter(); areas = []
near = [w for w in ex['ways'] if any((i in nodes) and d(nodes[i]) <= R for i in w['nodes'])]
for w in near:
    t = w.get('tags') or {}; hw = t.get('highway'); closed = w['nodes'][0] == w['nodes'][-1]
    if t.get('area') == 'yes' or (closed and hw == 'pedestrian' and t.get('area') != 'no' and len(w['nodes']) > 4 and t.get('area') == 'yes'):
        areas.append((w['id'], hw, t.get('name'), len(w['nodes']), round(length(w)))); k = 'AREA polygon (%s)' % hw
    elif hw in VEH: k = 'vehicular street (kept today)'
    elif hw == 'footway' and t.get('footway') in ('sidewalk','crossing','traffic_island','access_aisle','link'): k = 'footway=%s (duplicate of a street)' % t.get('footway')
    elif hw in ('footway','path','pedestrian','steps','track'): k = 'independent %s%s' % (hw, ' [indoor/level]' if t.get('indoor') == 'yes' or t.get('level') not in (None, '0') else '')
    else: k = 'other: %s%s' % (hw, '/' + t['service'] if t.get('service') else '')
    rows[k] += 1; km[k] += length(w)
print(f"{len(near)} ways within {R:.0f} m")
for k, n in sorted(rows.items(), key=lambda kv: -km[kv[0]]): print(f"  {km[k]:7.0f} m  {n:4d} ways  {k}")
print("area polygons found:", areas if areas else "NONE — the square's surface is not in the downloaded data as a way")
# is any multipolygon relation in the file at all?
print("relations in file:", len(ex.get('relations', [])), "| top-level keys:", list(ex.keys()))
# through-connectivity with the proposed walkable rules, WITHOUT the area: which kept lines lie inside the square's core (within 45 m of centre)?
core = []
for w in near:
    t = w.get('tags') or {}; hw = t.get('highway')
    if t.get('area') == 'yes': continue
    if hw in ('footway','path','pedestrian','steps') and t.get('footway') not in ('sidewalk','crossing','traffic_island','access_aisle','link'):
        inside = [i for i in w['nodes'] if i in nodes and d(nodes[i]) <= 45]
        if inside: core.append((w['id'], hw, t.get('name'), round(length(w)), len(inside)))
print(f"independent foot lines passing within 45 m of the centre: {len(core)}")
for c in sorted(core, key=lambda c: -c[3])[:12]: print("   way", c[0], c[1], c[2] or '', f"{c[3]} m")
