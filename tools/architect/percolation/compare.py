import json, sys, math, collections
import numpy as np
import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.collections import LineCollection
from matplotlib.tri import Triangulation
src, lat0, lon0, out = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
BG, SURF, GRID, DIM, TXT = '#0C1015', '#161B22', '#232A33', '#8B949E', '#E6EDF3'
segs = json.load(open(src))['segments']
kx, ky = 111320 * math.cos(math.radians(lat0)), 110600
deg = collections.Counter()
for s in segs:
    c = s['coords']
    for x, y in (c[0], c[-1]): deg[(round(x, 6), round(y, 6))] += 1
p = np.array([k for k, v in deg.items() if v >= 3])
X = (p[:, 0] - lon0) * kx; Y = (p[:, 1] - lat0) * ky; n = len(X); R = np.hypot(X, Y); pin = int(np.argmin(R))
E = Triangulation(X, Y).edges; L = np.hypot(X[E[:, 0]] - X[E[:, 1]], Y[E[:, 0]] - Y[E[:, 1]])
MEAN, MED = L.mean(), np.median(L)
o = np.argsort(L); Es, Ls = E[o], L[o]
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
ds = np.arange(40, 161, 1.0); cnt, reach = [], []; joined = np.full(n, np.inf); k = 0
for d in ds:
    while k < len(Ls) and Ls[k] <= d: union(int(Es[k, 0]), int(Es[k, 1])); k += 1
    r = roots(); mine = r == r[pin]; joined[mine & np.isinf(joined)] = d
    cnt.append(mine.sum()); reach.append(np.percentile(R[mine], 95) / 1000)
cnt, reach = np.array(cnt), np.array(reach)
# natural cities at the exact mean
parent = np.arange(n)
for a, b in E[L <= MEAN]: union(int(a), int(b))
nc = roots().copy(); sizes = np.bincount(nc)
NCREACH = np.percentile(R[nc == nc[pin]], 95) / 1000
# extent test: does the mean cut move with the size of the map you feed it?
ext = []
for rk in (5, 8, 12, 16, 20):
    m = R <= rk * 1000; e = Triangulation(X[m], Y[m]).edges
    idx = np.nonzero(m)[0]; le = np.hypot(X[idx][e[:, 0]] - X[idx][e[:, 1]], Y[idx][e[:, 0]] - Y[idx][e[:, 1]]); mu = le.mean()
    parent = np.arange(n)
    for a, b in e[le <= mu]: union(int(idx[a]), int(idx[b]))
    rr = roots(); mm = (rr == rr[pin]) & m
    ext.append((rk, mu, np.percentile(R[mm], 95) / 1000))
bands = [(40, 102, None, 'core, under 1 km'), (102, 104, '#F07C1E', '103–104 m → 3.4 km'), (104, 110, '#E8C020', '105–110 m → ~9 km, the most stable'),
         (110, 116, '#1FA84C', '111–116 m → ~14 km'), (116, 161, '#1E7FD4', '117 m + → runs off our map')]
fig = plt.figure(figsize=(20, 19), dpi=100); fig.patch.set_facecolor(BG)
gs = fig.add_gridspec(2, 2, height_ratios=[1, 1.35], hspace=0.18, wspace=0.12)
def style(ax, title):
    ax.set_facecolor(BG); ax.tick_params(colors=DIM, labelsize=10); [s.set_color(GRID) for s in ax.spines.values()]
    ax.set_title(title, color=TXT, fontsize=13, loc='left', pad=10)
# 1. the percolation curve
ax = fig.add_subplot(gs[0, 0]); style(ax, '① PERCOLATION: raise the linking distance, watch Châtelet\'s cluster grow')
for lo, hi, col, lab in bands:
    if col: ax.axvspan(lo, hi, color=col, alpha=0.16, lw=0)
ax.plot(ds, reach, color=TXT, lw=2.2)
ax.axvline(MEAN, color='white', lw=1.6, ls='--')
ax.annotate(f'Jiang\'s natural cities\ncut here: the mean\nedge = {MEAN:.1f} m\n→ reaches {NCREACH:.1f} km',
            xy=(MEAN, 6), xytext=(60, 13), color='white', fontsize=10.5, arrowprops=dict(arrowstyle='->', color='white'))
for i, (lo, hi, col, lab) in enumerate(bands[1:]):
    ax.text(121, 10.2 - i * 1.55, '■ ' + lab, color=col, fontsize=10.5)
ax.text(121, 2.2, 'flat = a stable edge\nsteep = two fabrics\n  merging', color=DIM, fontsize=10)
ax.set_xlim(40, 160); ax.set_ylim(0, 23.5); ax.set_xlabel('linking distance between intersections (m)', color=DIM, fontsize=11)
ax.set_ylabel('how far Châtelet\'s cluster reaches (km, 95th pct)', color=DIM, fontsize=11); ax.grid(color=GRID, lw=0.5)
# 2. how Jiang picks the cut
ax = fig.add_subplot(gs[0, 1]); style(ax, '② NATURAL CITIES: the data picks the cut — its own mean')
bins = np.logspace(np.log10(max(L.min(), 1)), np.log10(L.max()), 90)
h, e_ = np.histogram(L, bins=bins); cen = np.sqrt(e_[1:] * e_[:-1])
ax.bar(cen, h, width=np.diff(e_), color=['#1E7FD4' if c <= MEAN else '#5A6472' for c in cen], edgecolor='none')
ax.set_xscale('log'); ax.axvline(MED, color=DIM, lw=1.2, ls=':'); ax.axvline(MEAN, color='white', lw=1.6, ls='--')
ax.text(MED * 0.93, h.max() * 0.93, f'median\n{MED:.0f} m', color=DIM, fontsize=10, ha='right')
ax.text(MEAN * 1.08, h.max() * 0.93, f'mean {MEAN:.0f} m\n= the cut', color='white', fontsize=10.5)
ax.text(0.02, 0.97, 'blue: short edges, kept\n→ they bind the natural cities\n\ngrey: long edges, cut\n→ fields, rivers, rail, gaps\n\nmean > median: a few very long\nedges pull it up (heavy tail)',
        transform=ax.transAxes, color=TXT, fontsize=10, ha='left', va='top')
ax.set_xlabel('length of each triangulation edge between neighbouring intersections (m, log scale)', color=DIM, fontsize=11)
ax.set_ylabel('number of edges', color=DIM, fontsize=11)
ins = ax.inset_axes([0.64, 0.36, 0.34, 0.34]); ins.set_facecolor(SURF); [s.set_color(GRID) for s in ins.spines.values()]
ins.plot([a for a, b, c in ext], [b for a, b, c in ext], 'o-', color='#E8C020')
ins.plot([25], [MEAN], 's', color='white', ms=7); ins.annotate(f'whole\ndownload\n{NCREACH:.1f} km', (25, MEAN), textcoords='offset points', xytext=(-4, -30), ha='center', color='white', fontsize=8)
ins.set_xticks([5, 10, 15, 20, 25]); ins.set_xticklabels(['5', '10', '15', '20', 'box'])
for a, b, c in ext: ins.annotate(f'{c:.1f} km', (a, b), textcoords='offset points', xytext=(0, 7), ha='center', color=TXT, fontsize=8); ins.tick_params(colors=DIM, labelsize=8.5)
ins.set_title('THE CATCH — same Paris, different map size:\nmean edge moves, and Châtelet\'s natural city jumps\nfrom 0.1 km to 8.7 km', color='#E8C020', fontsize=9.5)
ins.set_xlabel('map radius fed in (km)', color=DIM, fontsize=8.5); ins.set_ylabel('mean edge (m)', color=DIM, fontsize=8.5)
# 3 + 4 maps
lines = [[((x - lon0) * kx / 1000, (y - lat0) * ky / 1000) for x, y in s['coords']] for s in segs]
peri = [l for l, s in zip(lines, segs) if 'Périphérique' in (s['props'].get('name') or '')]
def mapax(pos, title):
    ax = fig.add_subplot(pos); style(ax, title); ax.add_collection(LineCollection(lines, colors='#232A33', linewidths=0.2))
    ax.set_xlim(-20, 20); ax.set_ylim(-20, 20); ax.set_aspect('equal'); return ax
ax = mapax(gs[1, 0], '③ PERCOLATION shows every step — nested edges you choose from')
for lo, hi, col, lab in reversed(bands):
    m = (joined > lo) & (joined <= hi); ax.scatter(X[m] / 1000, Y[m] / 1000, s=0.5, c=col or '#E01B24', lw=0, label=lab)
ax.add_collection(LineCollection(peri, colors='white', linewidths=1.0, alpha=0.9)); ax.plot(0, 0, '+', color='white', ms=13, mew=2)
ax.legend(loc='lower left', fontsize=9, markerscale=14, facecolor=SURF, edgecolor=GRID, labelcolor=TXT)
ax = mapax(gs[1, 1], f'④ NATURAL CITIES gives one answer — {int((sizes>0).sum()):,} patches at the {MEAN:.0f} m cut')
top = np.argsort(sizes)[::-1][:12]; pal = ['#1FA84C', '#1E7FD4', '#7E3FA8', '#F07C1E', '#E8C020', '#3FB5A8', '#C04080', '#8BC34A', '#5C6BC0', '#FF8A65', '#4DB6AC', '#BA68C8']
rest = ~np.isin(nc, top); ax.scatter(X[rest] / 1000, Y[rest] / 1000, s=0.25, c='#3A4350', lw=0)
for i, t in enumerate(top):
    m = nc == t; col = '#E01B24' if t == nc[pin] else pal[i % len(pal)]
    ax.scatter(X[m] / 1000, Y[m] / 1000, s=0.6 if t == nc[pin] else 0.45, c=col, lw=0)
ax.add_collection(LineCollection(peri, colors='white', linewidths=1.0, alpha=0.9)); ax.plot(0, 0, '+', color='white', ms=13, mew=2)
ax.text(-19.3, -18.8, f'red = Châtelet\'s natural city ({(nc==nc[pin]).sum():,} intersections)\ncolours = the next 11 largest   grey = the smaller patches\nwhite = Périphérique, for reference',
        color=TXT, fontsize=9.5, bbox=dict(facecolor=SURF, edgecolor=GRID))
fig.suptitle('Two ways the street network draws its own boundary — Paris, vehicular network, 178,767 intersections', color=TXT, fontsize=16, y=0.925)
fig.savefig(out, facecolor=BG, bbox_inches='tight'); print('saved'); print('extent test:', '; '.join(f'{a} km map -> mean {b:.1f} m -> Chatelet natural city {c:.1f} km' for a, b, c in ext))
