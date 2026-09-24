import json, sys, math, collections
import numpy as np
from matplotlib.tri import Triangulation
src, lat0, lon0 = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
segs = json.load(open(src))['segments']
deg = collections.Counter()
for s in segs:
    c = s['coords']
    for x, y in (c[0], c[-1]): deg[(round(x, 6), round(y, 6))] += 1
pts = np.array([k for k, v in deg.items() if v >= 3])
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
X = (pts[:, 0] - lon0) * kx; Y = (pts[:, 1] - lat0) * ky; n = len(X)
tri = Triangulation(X, Y); E = tri.edges
L = np.hypot(X[E[:, 0]] - X[E[:, 1]], Y[E[:, 0]] - Y[E[:, 1]])
print(f"{n:,} intersections -> {len(L):,} triangulation edges")
print(f"edge lengths: median {np.median(L):.0f} m, mean {L.mean():.0f} m, max {L.max():,.0f} m  (mean > median: heavy-tailed)")
# head/tail breaks on the edge lengths: mean, then recurse on the head (edges longer than the mean) while it stays a minority
print("\nhead/tail breaks on edge length (recursing on the long-edge head):")
v, lvl = L, 1
while len(v) > 1:
    m = v.mean(); head = v[v > m]; share = len(head) / len(v)
    print(f"  level {lvl}: mean {m:7.0f} m   head (longer) {len(head):>7,} = {100*share:4.1f}%")
    if share >= 0.4 or len(head) < 2: break
    v, lvl = head, lvl + 1
print(f"  -> ht-index {lvl}")
# natural cities = connected components of edges SHORTER than the overall mean
cut = L.mean(); keep = E[L <= cut]
parent = np.arange(n)
def find(x):
    r = x
    while parent[r] != r: r = parent[r]
    while parent[x] != r: parent[x], x = r, parent[x]
    return r
for a, b in keep:
    ra, rb = find(int(a)), find(int(b))
    if ra != rb: parent[ra] = rb
roots = np.array([find(i) for i in range(n)]); sizes = np.bincount(roots)
pin = int(np.argmin(np.hypot(X, Y))); mine = roots == roots[pin]; dist = np.hypot(X, Y)
big = np.sort(sizes[sizes > 0])[::-1]
print(f"\nnatural cities at the mean cut ({cut:.0f} m): {int((sizes > 0).sum()):,} patches; the ten largest: {', '.join(f'{s:,}' for s in big[:10])}")
print(f"Châtelet's natural city: {mine.sum():,} intersections, reaching {np.percentile(dist[mine], 95)/1000:.1f} km (95th pct), max {dist[mine].max()/1000:.1f} km")
