# Architect's own check of the polygon rules (A: three edges <= d; D: corners in cluster and circumradius <= d),
# own streets inside (true along-length midpoints), severed streets, and severed per km of edge vs a same-area circle.
# Cluster by all-pairs union-find (no triangulation); the triangulation (qhull via matplotlib) is used only for the
# outline, as the rules are defined on it.
import json, sys, math, collections
import numpy as np
from matplotlib.tri import Triangulation
src, lat0, lon0, d = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
segs = [s['coords'] for s in json.load(open(src))['segments']]
deg = collections.Counter()
for c in segs:
    for x, y in (c[0], c[-1]): deg[(round(x, 6), round(y, 6))] += 1
keys = [k for k, v in deg.items() if v >= 3]; idx = {k: i for i, k in enumerate(keys)}; P = np.array(keys)
X = (P[:, 0] - lon0) * kx; Y = (P[:, 1] - lat0) * ky; n = len(X); R = np.hypot(X, Y); seed = int(np.argmin(R))
cx = np.floor(X / d).astype(np.int64); cy = np.floor(Y / d).astype(np.int64); cells = collections.defaultdict(list)
for i, k in enumerate(zip(cx.tolist(), cy.tolist())): cells[k].append(i)
cells = {k: np.array(v) for k, v in cells.items()}; par = list(range(n))
def f(a):
    while par[a] != a: par[a] = par[par[a]]; a = par[a]
    return a
for (a, b), ia in cells.items():
    for da, db in ((0, 0), (1, 0), (0, 1), (1, 1), (1, -1)):
        ib = cells.get((a + da, b + db))
        if ib is None: continue
        dd = np.hypot(X[ia][:, None] - X[ib][None, :], Y[ia][:, None] - Y[ib][None, :])
        r, c = np.nonzero(dd <= d)
        for i, j in zip(ia[r].tolist(), ib[c].tolist()):
            ri, rj = f(i), f(j)
            if ri != rj: par[rj] = ri
rs = f(seed); inC = np.array([f(i) == rs for i in range(n)]); print(f"d={d:.0f}: cluster {inC.sum():,} intersections")
tri = Triangulation(X, Y); T = tri.triangles
A_, B_, C_ = T[:, 0], T[:, 1], T[:, 2]
la = np.hypot(X[B_] - X[C_], Y[B_] - Y[C_]); lb = np.hypot(X[A_] - X[C_], Y[A_] - Y[C_]); lc = np.hypot(X[A_] - X[B_], Y[A_] - Y[B_])
area = 0.5 * np.abs((X[B_] - X[A_]) * (Y[C_] - Y[A_]) - (X[C_] - X[A_]) * (Y[B_] - Y[A_]))
circ = np.where(area > 0, la * lb * lc / (4 * np.maximum(area, 1e-12)), np.inf)
corners = inC[A_] & inC[B_] & inC[C_]
rules = {'A': corners & (np.maximum(np.maximum(la, lb), lc) <= d), 'D': corners & (circ <= d)}
def midpoint(c):
    q = np.array([((x - lon0) * kx, (y - lat0) * ky) for x, y in c]); sl = np.hypot(*np.diff(q, axis=0).T); cum = np.concatenate([[0], np.cumsum(sl)])
    h = cum[-1] / 2; k = min(np.searchsorted(cum, h) - 1, len(sl) - 1); t = (h - cum[k]) / sl[k] if sl[k] > 0 else 0
    return q[k] + t * (q[k + 1] - q[k])
own, sev = [], 0
for c in segs:
    a, b = idx.get((round(c[0][0], 6), round(c[0][1], 6))), idx.get((round(c[-1][0], 6), round(c[-1][1], 6)))
    ia, ib = a is not None and inC[a], b is not None and inC[b]
    if ia and ib: own.append(c)
    elif (ia and b is not None) or (ib and a is not None): sev += 1       # one end in, the other at an outside intersection
M = np.array([midpoint(c) for c in own]); tf = tri.get_trifinder(); ti = tf(M[:, 0], M[:, 1])
nb = tri.neighbors
for name, keep in rules.items():
    inside = (ti >= 0) & keep[np.maximum(ti, 0)]
    per = 0.0
    for t in np.nonzero(keep)[0]:
        for e, (u, v) in enumerate(((T[t, 0], T[t, 1]), (T[t, 1], T[t, 2]), (T[t, 2], T[t, 0]))):
            o = nb[t, e]
            if o < 0 or not keep[o]: per += math.hypot(X[u] - X[v], Y[u] - Y[v])
    print(f"  rule {name}: {keep.sum():,} triangles, area {area[keep].sum()/1e6:.3f} km2, own streets inside {inside.sum()}/{len(own)} = {inside.mean():.0%}, edge length {per/1000:.1f} km")
    if name == 'D':
        Ad = area[keep].sum(); rc = math.sqrt(Ad / math.pi); csev = cin = 0
        for c in segs:
            r0 = math.hypot((c[0][0] - lon0) * kx, (c[0][1] - lat0) * ky); r1 = math.hypot((c[-1][0] - lon0) * kx, (c[-1][1] - lat0) * ky)
            if (r0 <= rc) != (r1 <= rc): csev += 1
            elif r0 <= rc: cin += 1
        print(f"  severed (segment level): outline {sev} of {len(own)+sev}; same-area circle r={rc:.0f} m: {csev} crossing, {cin} inside")
        print(f"  per km of edge: outline {sev/(per/1000):.1f}/km over {per/1000:.1f} km; circle {csev/(2*math.pi*rc/1000):.1f}/km over {2*math.pi*rc/1000:.1f} km")
