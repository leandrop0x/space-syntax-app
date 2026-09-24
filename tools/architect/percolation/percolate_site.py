# Percolation around one site: exact sweep over triangulation edges, automatic steps, curve + zoomed map.
import json, sys, math, collections
import numpy as np
import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.collections import LineCollection
from matplotlib.tri import Triangulation
src, lat0, lon0, name, zoom, out = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4], float(sys.argv[5]), sys.argv[6]
BG, SURF, GRID, DIM, TXT = '#0C1015', '#161B22', '#232A33', '#8B949E', '#E6EDF3'
segs = json.load(open(src))['segments']
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
deg = collections.Counter()
for s in segs:
    c = s['coords']
    for x, y in (c[0], c[-1]): deg[(round(x, 6), round(y, 6))] += 1
p = np.array([k for k, v in deg.items() if v >= 3])
X = (p[:, 0] - lon0) * kx; Y = (p[:, 1] - lat0) * ky; n = len(X); R = np.hypot(X, Y); pin = int(np.argmin(R))
E = Triangulation(X, Y).edges; L = np.hypot(X[E[:, 0]] - X[E[:, 1]], Y[E[:, 0]] - Y[E[:, 1]]); o = np.argsort(L); Es, Ls = E[o], L[o]
parent = np.arange(n)
def roots():
    global parent
    while True:
        q = parent[parent]
        if np.array_equal(q, parent): return parent
        parent = q
def union(a, b):
    while parent[a] != a: a = parent[a]
    while parent[b] != b: b = parent[b]
    if a != b: parent[a] = b
ds = np.arange(10, 251, 1.0); cnt, reach = [], []; joined = np.full(n, np.inf); k = 0
for d in ds:
    while k < len(Ls) and Ls[k] <= d: union(int(Es[k, 0]), int(Es[k, 1])); k += 1
    r = roots(); mine = r == r[pin]; joined[mine & np.isinf(joined)] = d
    cnt.append(int(mine.sum())); reach.append(np.percentile(R[mine], 95) / 1000)
cnt, reach = np.array(cnt), np.array(reach)
print(f"{len(segs):,} segments -> {n:,} intersections; nearest intersection to the pin is {R[pin]:.0f} m away")
print(f"\n  d (m)   {name}'s cluster   reaches (km)")
prev = None
for d, c, r in zip(ds, cnt, reach):
    if prev is None or c >= prev * 1.6 or d in (20, 40, 60, 80, 100, 150, 200, 250):
        print(f"  {d:>5.0f}   {c:>12,}   {r:>8.2f}"); prev = c
# steps: the reach grows 1.4x or more in one metre, among clusters of 30+ intersections
edges = [ds[i] for i in range(1, len(ds)) if cnt[i] >= 30 and reach[i] >= 1.4 * reach[i - 1]]
bounds = [ds[0]] + edges + [ds[-1] + 1]
cols = ['#E01B24', '#F07C1E', '#E8C020', '#1FA84C', '#1E7FD4', '#7E3FA8', '#3FB5A8']
bands = []
for i in range(len(bounds) - 1):
    lo, hi = bounds[i], bounds[i + 1] - 1
    sel = (ds >= lo) & (ds <= hi); rch = reach[sel].max(); c = cnt[sel].max()
    lab = f'{lo:.0f}\u2013{hi:.0f} m \u2192 {c:,} intersections, reaches {rch:.2f} km' if i else f'up to {hi:.0f} m \u2192 {c:,} intersections'
    bands.append((lo, hi, cols[i % len(cols)], lab))
print("\nsteps:"); [print('  ', b[3]) for b in bands]
fig = plt.figure(figsize=(20, 10), dpi=100); fig.patch.set_facecolor(BG)
gs = fig.add_gridspec(1, 2, width_ratios=[1, 1.15], wspace=0.14)
ax = fig.add_subplot(gs[0, 0]); ax.set_facecolor(BG); ax.tick_params(colors=DIM); [s.set_color(GRID) for s in ax.spines.values()]
for lo, hi, col, lab in bands: ax.axvspan(lo, hi + 1, color=col, alpha=0.14, lw=0)
ax.plot(ds, reach, color=TXT, lw=2.2); ax.set_yscale('log'); ax.grid(color=GRID, lw=0.5)
ax.set_xlabel('linking distance between intersections (m)', color=DIM, fontsize=11)
ax.set_ylabel(f'how far {name}\'s cluster reaches (km, 95th pct, log)', color=DIM, fontsize=11)
ax.set_title(f'① {name}: the cluster grows in steps', color=TXT, loc='left', fontsize=13)
for i, (lo, hi, col, lab) in enumerate(bands): ax.text(0.03, 0.96 - i * 0.055, '■ ' + lab, transform=ax.transAxes, color=col, fontsize=10.5, va='top')
ax2 = fig.add_subplot(gs[0, 1]); ax2.set_facecolor(BG); ax2.tick_params(colors=DIM); [s.set_color(GRID) for s in ax2.spines.values()]
lines, lw = [], []
for s in segs:
    c = s['coords']; xs = [((x - lon0) * kx / 1000, (y - lat0) * ky / 1000) for x, y in c]
    if all(abs(a) > zoom + 1 or abs(b) > zoom + 1 for a, b in xs): continue
    lines.append(xs); h = s['props'].get('highway') or ''; lw.append(1.1 if h in ('trunk', 'primary', 'motorway') else 0.35)
ax2.add_collection(LineCollection(lines, colors='#3A4350', linewidths=lw))
for lo, hi, col, lab in reversed(bands):
    m = (joined >= lo) & (joined <= hi) & (np.abs(X) < zoom * 1000 + 500) & (np.abs(Y) < zoom * 1000 + 500)
    ax2.scatter(X[m] / 1000, Y[m] / 1000, s=11, c=col, lw=0, zorder=6)
TRUTH = ('Muralla', 'Cabildo', 'Anda Street', 'Victoria', 'Santa Lucia', 'Solana', 'Magallanes', 'Real Street', 'Beaterio', 'Arzobispo',
         'Santa Potenciana', 'Legazpi', 'Postigo', 'Recoletos', 'San Juan de Letran', 'Santo Tomas', 'Urdaneta')
tl = [[((x - lon0) * kx / 1000, (y - lat0) * ky / 1000) for x, y in s['coords']] for s in segs
      if any(t in (s['props'].get('name') or '') for t in TRUTH)
      and math.hypot((s['coords'][0][0] - lon0) * kx, (s['coords'][0][1] - lat0) * ky) < 1200]
ax2.add_collection(LineCollection(tl, colors='white', linewidths=1.3, alpha=0.5, zorder=4))
ax2.plot([], [], color='white', lw=2, alpha=0.75, label='Intramuros\'s own streets, by name')
ax2.legend(loc='lower left', facecolor=SURF, edgecolor=GRID, labelcolor=TXT, fontsize=10)
ax2.plot(0, 0, '+', color='white', ms=16, mew=2.2); 
ax2.set_xlim(-zoom, zoom); ax2.set_ylim(-zoom, zoom); ax2.set_aspect('equal')
ax2.set_xlabel('km east', color=DIM); ax2.set_ylabel('km north', color=DIM)
ax2.set_title(f'② where each step lands — thick lines are trunk / primary roads', color=TXT, loc='left', fontsize=13)
fig.suptitle(f'Percolation around {name} — vehicular network, {n:,} intersections', color=TXT, fontsize=15, y=0.98)
fig.savefig(out, facecolor=BG, bbox_inches='tight'); print('saved', out)
