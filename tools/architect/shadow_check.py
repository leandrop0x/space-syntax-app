# Architect's INDEPENDENT shadow-footway measure (own code, not the coder's script or engine).
# For each plain footway: share of its length within 15 m of (A) any motor-class street by tag alone,
# (B) only streets that are actually KEPT in the walkable network. A-but-not-B = footways the engine's
# current rule removes although the street they run along is not in the network to stand for them.
import json, math, sys, collections
f, lat0 = sys.argv[1], float(sys.argv[2])
ex = json.load(open(f)); nodes = {n['id']: (n['lat'], n['lon']) for n in ex['nodes']}
kx, ky = 111320.0 * math.cos(math.radians(lat0)), 110540.0
def xy(i):
    p = nodes.get(i); return None if p is None else (p[1] * kx, p[0] * ky)
VEH = {"motorway","trunk","primary","secondary","tertiary","unclassified","residential","living_street","motorway_link","trunk_link","primary_link","secondary_link","tertiary_link"}
PEDX = {"primary","secondary","tertiary","unclassified","residential","living_street","primary_link","secondary_link","tertiary_link","pedestrian","footway","path","steps","track","service"}
def motor_class(t):
    hw = t.get('highway'); return t.get('area') != 'yes' and (hw in VEH or (hw == 'service' and t.get('service') in (None, 'alley')))
def walk_kept(t):
    hw = t.get('highway')
    if t.get('area') == 'yes' or t.get('indoor') == 'yes' or hw == 'corridor': return False
    if hw == 'service': ok = t.get('service') in (None, 'alley')
    elif hw in ('trunk', 'trunk_link'): ok = t.get('foot') != 'no' and t.get('motorroad') != 'yes'
    elif hw == 'cycleway': ok = t.get('foot') in ('yes', 'designated', 'permissive')
    else: ok = hw in PEDX
    if not ok or t.get('foot') in ('no', 'private'): return False
    if hw == 'footway' and t.get('footway') in ('sidewalk','crossing','traffic_island','access_aisle','link'): return False
    if t.get('foot') in ('yes', 'designated', 'permissive'): return True
    return t.get('access') not in ('private', 'no')
CELL = 25.0
def build(pred):
    g = collections.defaultdict(list)
    for w in ex['ways']:
        t = w.get('tags') or {}
        if not pred(t): continue
        pts = [p for p in map(xy, w['nodes']) if p]
        for a, b in zip(pts, pts[1:]):
            x0, x1 = sorted((a[0], b[0])); y0, y1 = sorted((a[1], b[1]))
            for cx in range(int((x0 - 15) // CELL), int((x1 + 15) // CELL) + 1):
                for cy in range(int((y0 - 15) // CELL), int((y1 + 15) // CELL) + 1): g[(cx, cy)].append((a, b))
    return g
def near(g, p):
    for a, b in g.get((int(p[0] // CELL), int(p[1] // CELL)), ()):
        dx, dy = b[0] - a[0], b[1] - a[1]; L2 = dx * dx + dy * dy
        u = 0.0 if L2 == 0 else max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / L2))
        if (p[0] - a[0] - u * dx) ** 2 + (p[1] - a[1] - u * dy) ** 2 <= 225.0: return True
    return False
gA = build(motor_class); gB = build(lambda t: motor_class(t) and walk_kept(t))
tot = shA = shB = 0.0; nA = nB = 0; lost = collections.Counter()
for w in ex['ways']:
    t = w.get('tags') or {}
    if t.get('highway') != 'footway' or t.get('footway') or not walk_kept(t): continue
    if t.get('bridge') not in (None, 'no') or t.get('tunnel') not in (None, 'no'): continue
    pts = [p for p in map(xy, w['nodes']) if p]; L = inA = inB = 0.0
    for a, b in zip(pts, pts[1:]):
        seg = math.hypot(b[0] - a[0], b[1] - a[1]); n = max(1, int(seg // 4))
        for k in range(n):
            p = (a[0] + (b[0] - a[0]) * (k + .5) / n, a[1] + (b[1] - a[1]) * (k + .5) / n)
            L += seg / n
            if near(gA, p): inA += seg / n
            if near(gB, p): inB += seg / n
    if L == 0: continue
    tot += L
    if inA / L > 0.70: shA += L; nA += 1
    if inB / L > 0.70: shB += L; nB += 1
print(f"{f.split('/')[-1]:16s} plain footways {tot/1000:8.1f} km | shadowing ANY motor-class street: {shA/1000:8.1f} km ({nA}) | shadowing a street KEPT in the walkable network: {shB/1000:8.1f} km ({nB}) | removed although their street is NOT in the network: {(shA-shB)/1000:7.1f} km ({100*(shA-shB)/max(shA,1):.0f}%)")
