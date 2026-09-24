# Arcaute et al. 2016 §2.2, "percolation on the network": two intersections are joined only by a street, at the
# street's own length. Approximation: each engine segment is a street (degree-2 joints are rare); length along it.
# Reports the seed's cluster, counting intersections (degree >= 3) only.
import json, sys, math, collections
import numpy as np
src, lat0, lon0 = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]); ds = [int(v) for v in sys.argv[4].split(',')]
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
d = json.load(open(src)); coords = [s['coords'] for s in d['segments']]
key = lambda p: (round(p[0], 6), round(p[1], 6)); deg = collections.Counter()
for c in coords: deg[key(c[0])] += 1; deg[key(c[-1])] += 1
ids = {k: i for i, k in enumerate(deg)}; n = len(ids); P = np.array(list(deg)); X = (P[:, 0] - lon0) * kx; Y = (P[:, 1] - lat0) * ky
isx = np.array([deg[k] >= 3 for k in deg]); R = np.hypot(X, Y); seed = int(np.argmin(np.where(isx, R, np.inf)))
E = []
for c in coords:
    q = np.array([((x - lon0) * kx, (y - lat0) * ky) for x, y in c]); E.append((np.hypot(*np.diff(q, axis=0).T).sum(), ids[key(c[0])], ids[key(c[-1])]))
E.sort(); par = list(range(n))
def f(a):
    while par[a] != a: par[a] = par[par[a]]; a = par[a]
    return a
k = 0; print(f"{len(coords):,} segments; seed {R[seed]:.0f} m from pin")
for dm in ds:
    while k < len(E) and E[k][0] <= dm:
        a, b = f(E[k][1]), f(E[k][2])
        if a != b: par[b] = a
        k += 1
    rs = f(seed); m = np.array([f(i) == rs for i in range(n)]) & isx
    print(f"  d={dm:>4}: {m.sum():>8,} intersections, reach95 {np.percentile(R[m], 95)/1000 if m.sum() else 0:6.2f} km")
