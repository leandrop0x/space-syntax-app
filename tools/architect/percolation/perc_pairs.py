# Architect's independent percolation yardstick: NO triangulation. Every pair of intersections within DMAX is found
# by a grid, then Kruskal/union-find gives the seed's cluster at every whole metre. Intersection = segment end of
# degree >= 3 (ends rounded to 1e-6 deg), flat projection around the pin -- the same definitions as percolate_site.py,
# so a difference would be in the method, not the input.
# usage: perc_pairs.py <geojson|engine_out.json> lat lon DMAX [d1,d2,...]  -> prints d, cluster size, reach95 (km)
import json, sys, math, collections
import numpy as np
src, lat0, lon0, DMAX = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
show = [int(v) for v in sys.argv[5].split(',')] if len(sys.argv) > 5 else list(range(10, int(DMAX) + 1))
d = json.load(open(src))
if 'features' in d: coords = [f['geometry']['coordinates'] for f in d['features']]
else: coords = [s['coords'] for s in d['segments']]
deg = collections.Counter()
for c in coords:
    for x, y in (c[0], c[-1]): deg[(round(x, 6), round(y, 6))] += 1
P = np.array([k for k, v in deg.items() if v >= 3])
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
X = (P[:, 0] - lon0) * kx; Y = (P[:, 1] - lat0) * ky; n = len(X); R = np.hypot(X, Y); seed = int(np.argmin(R))
cx = np.floor(X / DMAX).astype(np.int64); cy = np.floor(Y / DMAX).astype(np.int64)
cells = collections.defaultdict(list)
for i, k in enumerate(zip(cx.tolist(), cy.tolist())): cells[k].append(i)
cells = {k: np.array(v) for k, v in cells.items()}
I, J, L = [], [], []
for (a, b), ia in cells.items():
    for da, db in ((0, 0), (1, 0), (0, 1), (1, 1), (1, -1)):
        ib = cells.get((a + da, b + db))
        if ib is None: continue
        dx = X[ia][:, None] - X[ib][None, :]; dy = Y[ia][:, None] - Y[ib][None, :]; dd = np.hypot(dx, dy)
        if da == 0 and db == 0: m = np.triu(np.ones_like(dd, dtype=bool), 1) & (dd <= DMAX)
        else: m = dd <= DMAX
        r, c = np.nonzero(m); I.append(ia[r]); J.append(ib[c]); L.append(dd[r, c])
I, J, L = np.concatenate(I), np.concatenate(J), np.concatenate(L); o = np.argsort(L, kind='stable'); I, J, L = I[o], J[o], L[o]
par = list(range(n)); size = [1] * n
def f(a):
    while par[a] != a: par[a] = par[par[a]]; a = par[a]
    return a
print(f"{len(coords):,} segments -> {n:,} intersections; {len(L):,} pairs <= {DMAX:.0f} m; seed {R[seed]:.0f} m from pin")
k = 0; Il, Jl = I.tolist(), J.tolist()
for dm in range(10, int(DMAX) + 1):
    while k < len(L) and L[k] <= dm:
        a, b = f(Il[k]), f(Jl[k])
        if a != b:
            if size[a] < size[b]: a, b = b, a
            par[b] = a; size[a] += size[b]
        k += 1
    if dm in show:
        rs = f(seed); roots = np.array([f(i) for i in range(n)]) if size[rs] > 1 else None
        reach = np.percentile(R[roots == rs], 95) / 1000 if roots is not None else R[seed] / 1000
        print(f"  d={dm:>4}  cluster {size[rs]:>8,}  reach95 {reach:6.2f} km")
