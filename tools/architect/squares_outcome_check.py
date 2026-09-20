#!/usr/bin/env python3
# tools/architect/squares_outcome_check.py EXTRACT.json TOP20.csv RESULTS.geojson [RESULTS2.geojson ...]
# Judge squares by OUTCOME: for each square in the census top-20 (rank,area_m2,name,centroid_lat,centroid_lon), count kept
# segments whose TRUE arc-length midpoint is inside the square's real ring (exact point-in-polygon; rings from area=yes ways
# and from relation outers chained with reversal). 0 = void. Do NOT use a circle round the centroid (mis-reads long shapes)
# and do NOT use a polyline's middle vertex as its midpoint (for a two-point spoke that is its tip) — both cost a review.
import json, math, csv, sys
ex = json.load(open(sys.argv[1])); nodes = {n['id']: (n['lat'], n['lon']) for n in ex['nodes']}; ways = {w['id']: w for w in ex['ways']}
def centroid_area(ring):
    k = math.cos(math.radians(ring[0][0])); pts = [(lo * 111320 * k, la * 110540) for la, lo in ring]; A = cx = cy = 0.0
    for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
        c = x1 * y2 - x2 * y1; A += c; cx += (x1 + x2) * c; cy += (y1 + y2) * c
    A /= 2
    return None if abs(A) < 1e-9 else (cy / (6 * A) / 110540, cx / (6 * A) / (111320 * k), abs(A))
rings = []
for w in ex['ways']:
    t = w.get('tags') or {}
    if t.get('area') == 'yes' and t.get('highway') in ('pedestrian', 'footway', 'path') and len(w['nodes']) >= 4 and w['nodes'][0] == w['nodes'][-1]:
        rings.append([nodes[i] for i in w['nodes'] if i in nodes])
for rel in ex.get('relations', []):
    segs = [list(ways[m['ref']]['nodes']) for m in rel.get('members', []) if m.get('type') == 'way' and m.get('role') in ('outer', '') and m['ref'] in ways]
    while segs:
        cur = segs.pop(0); moved = True
        while cur[0] != cur[-1] and moved:
            moved = False
            for s in segs:
                if s[0] == cur[-1]: cur += s[1:]; segs.remove(s); moved = True; break
                if s[-1] == cur[-1]: cur += list(reversed(s))[1:]; segs.remove(s); moved = True; break
        if cur[0] == cur[-1] and len(cur) >= 4: rings.append([nodes[i] for i in cur if i in nodes])
cents = [(c, r) for c, r in ((centroid_area(r), r) for r in rings) if c]
def pip(pt, ring):
    y, x = pt; c = False
    for (y1, x1), (y2, x2) in zip(ring, ring[1:]):
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1: c = not c
    return c
def true_mid(cs):
    L = [math.hypot(b[0]-a[0], b[1]-a[1]) for a, b in zip(cs, cs[1:])]; h = sum(L) / 2; acc = 0
    for (a, b), l in zip(zip(cs, cs[1:]), L):
        if acc + l >= h and l > 0:
            t = (h - acc) / l; return (a[1] + (b[1]-a[1]) * t, a[0] + (b[0]-a[0]) * t)
        acc += l
    return (cs[0][1], cs[0][0])
runs = [[true_mid(f['geometry']['coordinates']) for f in json.load(open(p))['features']] for p in sys.argv[3:]]
void = 0
for r in csv.DictReader(open(sys.argv[2])):
    la, lo, a = float(r['centroid_lat']), float(r['centroid_lon']), float(r['area_m2'])
    ring = min(cents, key=lambda cr: math.hypot((cr[0][0] - la) * 110540, (cr[0][1] - lo) * 111320 * math.cos(math.radians(la))) + abs(cr[0][2] - a) / 100)[1]
    b = (min(p[0] for p in ring), max(p[0] for p in ring), min(p[1] for p in ring), max(p[1] for p in ring))
    cnt = [sum(1 for p in m if b[0] <= p[0] <= b[1] and b[2] <= p[1] <= b[3] and pip(p, ring)) for m in runs]
    void += cnt[-1] == 0
    print(f"  {int(a):6d} m²  " + ' -> '.join(f'{c:3d}' for c in cnt) + f"  {'VOID' if cnt[-1] == 0 else '':5s} {r['name'] or '(unnamed)'}")
print(f"-> void in the last run: {void}")
