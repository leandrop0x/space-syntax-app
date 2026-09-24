# Does "the largest cluster with an intersection within SEED m of the pin" give NESTED outlines as d grows?
# All-pairs union-find (no triangulation). A switch = the pick at d does not contain the pick at d-1.
import json, sys, math, collections
import numpy as np
src, lat0, lon0, SEED, DMAX = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5])
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
d = json.load(open(src)); coords = [s['coords'] for s in d['segments']]
deg = collections.Counter()
for c in coords:
    for x, y in (c[0], c[-1]): deg[(round(x, 6), round(y, 6))] += 1
P = np.array([k for k, v in deg.items() if v >= 3]); X = (P[:, 0] - lon0) * kx; Y = (P[:, 1] - lat0) * ky; n = len(X); R = np.hypot(X, Y)
near = np.nonzero(R <= SEED)[0].tolist(); print(f"{n:,} intersections, {len(near)} within {SEED:.0f} m of the pin")
cx = np.floor(X / DMAX).astype(np.int64); cy = np.floor(Y / DMAX).astype(np.int64); cells = collections.defaultdict(list)
for i, k in enumerate(zip(cx.tolist(), cy.tolist())): cells[k].append(i)
cells = {k: np.array(v) for k, v in cells.items()}; I, J, L = [], [], []
for (a, b), ia in cells.items():
    for da, db in ((0, 0), (1, 0), (0, 1), (1, 1), (1, -1)):
        ib = cells.get((a + da, b + db))
        if ib is None: continue
        dd = np.hypot(X[ia][:, None] - X[ib][None, :], Y[ia][:, None] - Y[ib][None, :])
        m = (np.triu(np.ones_like(dd, dtype=bool), 1) if (da, db) == (0, 0) else np.ones_like(dd, dtype=bool)) & (dd <= DMAX)
        r, c = np.nonzero(m); I.append(ia[r]); J.append(ib[c]); L.append(dd[r, c])
I, J, L = np.concatenate(I), np.concatenate(J), np.concatenate(L); o = np.argsort(L, kind='stable'); I, J, L = I[o].tolist(), J[o].tolist(), L[o]
par = list(range(n)); sz = [1] * n
def f(a):
    while par[a] != a: par[a] = par[par[a]]; a = par[a]
    return a
k = 0; prev_member = None; prev_size = 0; switches = 0
for dm in range(10, int(DMAX) + 1):
    while k < len(L) and L[k] <= dm:
        a, b = f(I[k]), f(J[k])
        if a != b:
            if sz[a] < sz[b]: a, b = b, a
            par[b] = a; sz[a] += sz[b]
        k += 1
    roots = {f(i) for i in near}; pick = max(roots, key=lambda r: sz[r])
    if prev_member is not None and f(prev_member) != pick:
        switches += 1
        print(f"  d={dm}: SWITCH — pick {sz[pick]:,} does not contain the previous pick ({prev_size:,} at d={dm-1}); previous now in a cluster of {sz[f(prev_member)]:,}")
    prev_member = next(i for i in near if f(i) == pick); prev_size = sz[pick]
    if dm in (80, 90, 98, 103, 110, 115, 125, 145): print(f"  d={dm}: pick {sz[pick]:,}")
print(f"switches: {switches}")
