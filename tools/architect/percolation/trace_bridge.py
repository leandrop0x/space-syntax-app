# Which walkable links join the walled city to the outside, and at what distance? (architect, step-4 review)
# Walled city = convex hull of the VEHICULAR 88 m cluster (the architect's Intramuros, 135 intersections).
# Kruskal on the WALKABLE intersections (all pairs <= 90 m, no triangulation); every union that joins a component
# holding an in-wall anchor to a component with members outside the hull is printed with both endpoints, the names
# of the segments meeting there, and the OSM tags of the ways through those points (from the extract).
import json, sys, math, collections
import numpy as np
from matplotlib.path import Path
veh_src, ped_src, extract, lat0, lon0 = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4]), float(sys.argv[5])
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
def load(src):
    d = json.load(open(src)); feats = d['features'] if 'features' in d else [{'geometry': {'coordinates': s['coords']}, 'properties': s.get('props', {})} for s in d['segments']]
    deg = collections.Counter(); names = collections.defaultdict(set)
    for f in feats:
        c = f['geometry']['coordinates']
        for x, y in (c[0], c[-1]):
            k = (round(x, 6), round(y, 6)); deg[k] += 1; names[k].add((f['properties'] or {}).get('name') or '(unnamed)')
    P = np.array([k for k, v in deg.items() if v >= 3]); return P, names
def pairs(X, Y, dmax):
    cx = np.floor(X / dmax).astype(np.int64); cy = np.floor(Y / dmax).astype(np.int64); cells = collections.defaultdict(list)
    for i, k in enumerate(zip(cx.tolist(), cy.tolist())): cells[k].append(i)
    cells = {k: np.array(v) for k, v in cells.items()}; I, J, L = [], [], []
    for (a, b), ia in cells.items():
        for da, db in ((0, 0), (1, 0), (0, 1), (1, 1), (1, -1)):
            ib = cells.get((a + da, b + db))
            if ib is None: continue
            dd = np.hypot(X[ia][:, None] - X[ib][None, :], Y[ia][:, None] - Y[ib][None, :])
            m = (np.triu(np.ones_like(dd, dtype=bool), 1) if (da, db) == (0, 0) else np.ones_like(dd, dtype=bool)) & (dd <= dmax)
            r, c = np.nonzero(m); I.append(ia[r]); J.append(ib[c]); L.append(dd[r, c])
    I, J, L = np.concatenate(I), np.concatenate(J), np.concatenate(L); o = np.argsort(L, kind='stable'); return I[o], J[o], L[o]
class UF:
    def __init__(s, n): s.p = list(range(n)); s.sz = [1] * n
    def f(s, a):
        while s.p[a] != a: s.p[a] = s.p[s.p[a]]; a = s.p[a]
        return a
# 1. the vehicular walled city
PV, _ = load(veh_src); XV = (PV[:, 0] - lon0) * kx; YV = (PV[:, 1] - lat0) * ky; seed = int(np.argmin(np.hypot(XV, YV)))
I, J, L = pairs(XV, YV, 88.0); u = UF(len(XV))
for a, b in zip(I.tolist(), J.tolist()):
    ra, rb = u.f(a), u.f(b)
    if ra != rb: u.p[rb] = ra; u.sz[ra] += u.sz[rb]
V = np.array([u.f(i) == u.f(seed) for i in range(len(XV))]); pts = np.column_stack([XV[V], YV[V]])
pts = sorted(map(tuple, pts)); lo, up = [], []
cross = lambda o, a, b: (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])
for p in pts:
    while len(lo) >= 2 and cross(lo[-2], lo[-1], p) <= 0: lo.pop()
    lo.append(p)
for p in reversed(pts):
    while len(up) >= 2 and cross(up[-2], up[-1], p) <= 0: up.pop()
    up.append(p)
hull = Path(np.array(lo[:-1] + up[:-1])); print(f"vehicular walled city: {V.sum()} intersections; hull {len(lo)+len(up)-2} vertices")
# 2. walkable
PW, names = load(ped_src); X = (PW[:, 0] - lon0) * kx; Y = (PW[:, 1] - lat0) * ky
inside = hull.contains_points(np.column_stack([X, Y]), radius=-1.0)   # strictly inside the hull (1 m tolerance)
print(f"walkable: {len(X):,} intersections, {inside.sum()} inside the walled-city hull")
anchor = int(np.argmin(np.hypot(X - pts[len(pts)//2][0], Y - pts[len(pts)//2][1]) + 1e9 * (~inside)))
I, J, L = pairs(X, Y, 90.0); u = UF(len(X)); outcnt = [0 if inside[i] else 1 for i in range(len(X))]
ext = json.load(open(extract)); nodepos = {}
for nd in ext['nodes']: nodepos[(round(nd['lon'], 6), round(nd['lat'], 6))] = nd['id']
waysat = collections.defaultdict(list)
for w in ext['ways']:
    for nid in w.get('nodes', []): waysat[nid].append(w)
def describe(i):
    k = (round(PW[i, 0], 6), round(PW[i, 1], 6)); nid = nodepos.get(k)
    ws = waysat.get(nid, [])
    tags = sorted({(w.get('tags', {}).get('highway', '?'), w.get('tags', {}).get('footway') or w.get('tags', {}).get('bridge') and 'bridge' or w.get('tags', {}).get('tunnel') and 'tunnel' or '', w.get('tags', {}).get('name', '')) for w in ws})
    return f"({PW[i,1]:.6f}, {PW[i,0]:.6f}) {'IN ' if inside[i] else 'OUT'} names={sorted(names[k])[:4]} ways={tags[:5]}"
incnt = [1 if inside[i] else 0 for i in range(len(X))]
for a, b, l in zip(I.tolist(), J.tolist(), L.tolist()):
    ra, rb = u.f(a), u.f(b)
    if ra == rb: continue
    # a component holding walled-city intersections meets one holding outside intersections (either direction)
    big_in = max(incnt[ra], incnt[rb]) >= 2
    mixes = (incnt[ra] >= 3 and outcnt[rb] >= 3) or (incnt[rb] >= 3 and outcnt[ra] >= 3)
    if big_in and mixes and l > 15:
        print(f"\n d={l:6.1f} m: [{incnt[ra]} in, {outcnt[ra]} out] + [{incnt[rb]} in, {outcnt[rb]} out]")
        print("   ", describe(a)); print("   ", describe(b))
    if u.sz[ra] < u.sz[rb]: ra, rb = rb, ra
    u.p[rb] = ra; u.sz[ra] += u.sz[rb]; outcnt[ra] += outcnt[rb]; incnt[ra] += incnt[rb]
    if l > 81.5: break
r = u.f(anchor); print(f"\nat 81 m: anchor cluster {u.sz[r]} members, {outcnt[r]} outside the walled-city hull")
