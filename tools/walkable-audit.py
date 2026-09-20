#!/usr/bin/env python3
# tools/walkable-audit.py EXTRACT.json[.gz]
# Punchlist P21 / docs/pedestrian-network-2026-09-20.md, step 0. Reads a RAW extract or region
# cell (which still carries every OSM tag) and reports km of network by class: what the vehicular
# network keeps, what a walkable network would add, and the traps (separately drawn sidewalks and
# crossings, trunk roads with no foot tag, squares drawn as areas, motor_vehicle=no "private" streets).
# Read-only; prints a table.
import gzip, json, math, sys, collections
ex = json.load(gzip.open(sys.argv[1]) if sys.argv[1].endswith('.gz') else open(sys.argv[1]))
nodes = {n['id']: (n['lat'], n['lon']) for n in ex['nodes']}
def km(w):
    t = 0.0; p = None
    for nid in w['nodes']:
        q = nodes.get(nid)
        if q and p:
            dlat = math.radians(q[0]-p[0]); dlon = math.radians(q[1]-p[1]) * math.cos(math.radians((q[0]+p[0])/2))
            t += 6371.0088 * math.hypot(dlat, dlon)
        if q: p = q
    return t
VEH = {"motorway","trunk","primary","secondary","tertiary","unclassified","residential","living_street","motorway_link","trunk_link","primary_link","secondary_link","tertiary_link"}
PEDONLY = {"pedestrian","footway","path","steps","track"}
b = collections.Counter(); n = collections.Counter()
for w in ex['ways']:
    t = w.get('tags') or {}; hw = t.get('highway')
    if not hw: continue
    L = km(w)
    def add(k): b[k] += L; n[k] += 1
    if t.get('area') == 'yes': add('AREA polygons (dropped today, both modes) — ' + hw); continue
    if hw in VEH or (hw == 'service' and t.get('service') in (None, 'alley')):
        if t.get('motor_vehicle') in ('no','private') and t.get('access') not in ('private','no'):
            add('street kept out as "private" only because motor_vehicle=no/private')
        elif t.get('access') in ('private','no') and not t.get('motor_vehicle'):
            add('street, access=private/no')
        else:
            add('VEHICULAR network today')
        if hw in ('trunk','trunk_link'): add('  (of which trunk: foot=%s)' % t.get('foot','untagged'))
    elif hw in PEDONLY:
        sub = t.get('footway')
        if t.get('foot') in ('no','private') or t.get('access') in ('private','no'): add('ped way, private/no access')
        elif sub in ('sidewalk','crossing','traffic_island','access_aisle','link'): add('PED: footway=%s (duplicates the street centreline)' % sub)
        elif t.get('indoor') == 'yes': add('PED: indoor=yes')
        else: add('PED: independent %s' % hw)
    elif hw == 'cycleway': add('cycleway (foot=%s)' % t.get('foot','untagged'))
    elif hw == 'corridor': add('corridor (indoor)')
    elif hw == 'service': add('service: %s (excluded both modes)' % t.get('service'))
    else: add('other: ' + hw)
tot = sum(v for k, v in b.items() if not k.startswith('  ('))
print(f"extract: {len(ex['ways'])} ways, {len(nodes)} nodes; highway network {tot:,.0f} km")
for k, v in sorted(b.items(), key=lambda kv: -kv[1]):
    if v >= 1.0: print(f"{v:9,.0f} km  {n[k]:7,d} ways  {k}")
