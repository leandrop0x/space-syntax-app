#!/usr/bin/env python3
# tools/parallel-footway-audit.py EXTRACT.json[.gz]
# Punchlist P21 / docs/pedestrian-network-2026-09-20.md fix 1's "known limit":
# a sidewalk drawn as plain highway=footway with NO footway= subtype cannot be
# told from a real independent path by tag (fix 1 only catches
# footway=sidewalk/crossing/traffic_island/access_aisle/link). This script
# answers the question by geometry instead: how much of each city's kept,
# untagged-subtype footway runs within 15 m of a kept street for more than
# 70% of its own length — the number that says how many untagged sidewalks
# fix 1 cannot see. Read-only; prints one line per city.
#
# F1g exemptions (owner's ruling, 20 Sep) mirrored here exactly, so this
# script and the engine's own rule (core/ss-core/src/graph.rs) measure the
# same thing: a footway on a bridge/in a tunnel/on another layer is never a
# street's sidewalk, and a street segment at a different level than the
# footway never counts as "near" it either. Without this the two disagreed
# by double digits on cities with real bridge/underpass footway stock
# (Venice: 4.2 of 44.6 km of candidates are bridges over canals).
#
# Step 1d correction (owner's ruling, 20 Sep): "kept motor street" means a
# street the walkable selection itself keeps (classify() == Include under
# include_private_roads), not just tag-class membership in VEH. A motorway,
# a foot=no trunk or an access=no road (Piazzale Roma's own roadways) has no
# centreline in the walkable network to stand for its space, so a footway
# beside one is not a duplicate - it IS the space. `classify_ped_include`
# below mirrors osm::classify's pedestrian-mode decision for a motor-class
# way exactly (sans the footway-only sidewalk-subtype check, irrelevant to
# a street).
import gzip, json, math, sys, collections

PARALLEL_R_M = 15.0
PARALLEL_FRAC = 0.70
SAMPLE_STEP_M = 5.0
CELL_M = 25.0
INCLUDE_PRIVATE_ROADS = False  # Params::default(); pass True to match a study that flips the switch

VEH = {"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
       "residential", "living_street", "motorway_link", "trunk_link",
       "primary_link", "secondary_link", "tertiary_link"}
INCLUDE_PED_CLASSES = {"primary", "secondary", "tertiary", "unclassified", "residential",
                       "living_street", "primary_link", "secondary_link", "tertiary_link",
                       "pedestrian", "footway", "path", "steps", "track", "service"}
SIDEWALK_LIKE = {"sidewalk", "crossing", "traffic_island", "access_aisle", "link"}


def classify_ped_include(t, include_private_roads=INCLUDE_PRIVATE_ROADS):
    """Mirrors osm::classify's pedestrian-mode Include decision for a
    motor-class way. Excludes what the engine excludes: a motorway always
    (not in INCLUDE_PED_CLASSES, no special case); a trunk with foot=no or
    motorroad=yes; anything with foot=no/private; anything private
    (access=private/no) unless foot explicitly overrides it, and the study
    does not include private roads."""
    hw = t.get("highway")
    if not hw or t.get("area") == "yes":
        return False
    if t.get("indoor") == "yes" or hw == "corridor":
        return False
    if hw == "service":
        included_class = t.get("service") in (None, "alley")
    elif hw in ("trunk", "trunk_link"):
        included_class = t.get("foot") != "no" and t.get("motorroad") != "yes"
    elif hw == "cycleway":
        included_class = t.get("foot") in ("yes", "designated", "permissive")
    else:
        included_class = hw in INCLUDE_PED_CLASSES
    if not included_class:
        return False
    if t.get("foot") in ("no", "private"):
        return False
    foot = t.get("foot")
    private = t.get("access") in ("private", "no") if foot not in ("yes", "designated", "permissive") else False
    if private and not include_private_roads:
        return False
    return True


def is_kept_motor_street(t, include_private_roads=INCLUDE_PRIVATE_ROADS):
    hw = t.get("highway")
    is_motor_class = hw in VEH or (hw == "service" and t.get("service") in (None, "alley"))
    return is_motor_class and classify_ped_include(t, include_private_roads)


def level_of(tags):
    """Matches osm::level_of exactly: explicit layer wins; else bridge -> +1,
    tunnel -> -1, ground 0."""
    layer = tags.get("layer")
    if layer is not None:
        try:
            return int(layer)
        except ValueError:
            pass
    bridge = tags.get("bridge")
    if bridge and bridge != "no":
        return 1
    tunnel = tags.get("tunnel")
    if tunnel and tunnel != "no":
        return -1
    return 0


def load(path):
    return json.load(gzip.open(path) if path.endswith(".gz") else open(path))


def projector(nodes):
    """Local equirectangular metres, origin at the extract's own centroid —
    good enough at city scale, consistent with the other audit scripts."""
    lats = [n["lat"] for n in nodes]
    lat0 = sum(lats) / len(lats) if lats else 0.0
    coslat = math.cos(math.radians(lat0))
    R = 6371008.8

    def proj(lat, lon):
        return (math.radians(lon) * coslat * R, math.radians(lat) * R)

    return proj


def way_points(way, coords):
    pts = [coords[n] for n in way["nodes"] if n in coords]
    return pts


def polyline_len(pts):
    return sum(math.hypot(b[0] - a[0], b[1] - a[1]) for a, b in zip(pts, pts[1:]))


def resample(pts, step):
    """Points every `step` metres of arc length along the polyline, endpoints
    included — what gets tested against the street grid, not the original
    OSM nodes (which can be sparse over a long straight stretch)."""
    if len(pts) < 2:
        return list(pts)
    out = [pts[0]]
    acc = 0.0
    target = step
    for a, b in zip(pts, pts[1:]):
        seg_len = math.hypot(b[0] - a[0], b[1] - a[1])
        if seg_len == 0:
            continue
        while acc + seg_len >= target:
            t = (target - acc) / seg_len
            out.append((a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
            target += step
        acc += seg_len
    if out[-1] != pts[-1]:
        out.append(pts[-1])
    return out


def point_seg_dist(p, a, b):
    ax, ay = a; bx, by = b; px, py = p
    dx, dy = bx - ax, by - ay
    if dx == 0 and dy == 0:
        return math.hypot(px - ax, py - ay)
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def cell_of(p, cell=CELL_M):
    return (math.floor(p[0] / cell), math.floor(p[1] / cell))


def build_street_grid(street_segs, cell=CELL_M, pad=PARALLEL_R_M):
    grid = collections.defaultdict(list)
    for idx, (a, b, _level) in enumerate(street_segs):
        x0, x1 = sorted((a[0], b[0]))
        y0, y1 = sorted((a[1], b[1]))
        cx0, cy0 = cell_of((x0 - pad, y0 - pad), cell)
        cx1, cy1 = cell_of((x1 + pad, y1 + pad), cell)
        for cx in range(cx0, cx1 + 1):
            for cy in range(cy0, cy1 + 1):
                grid[(cx, cy)].append(idx)
    return grid


def nearest_street_dist(p, street_segs, grid, level, cell=CELL_M):
    """Nearest street distance, restricted to segments at the SAME level as
    `level` — a different-level segment (an underpass, a viaduct) never
    counts as near."""
    cx, cy = cell_of(p, cell)
    best = math.inf
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for idx in grid.get((cx + dx, cy + dy), ()):
                a, b, lvl = street_segs[idx]
                if lvl != level:
                    continue
                d = point_seg_dist(p, a, b)
                if d < best:
                    best = d
                    if best <= 0.5:
                        return best
    return best


def audit(path):
    ex = load(path)
    nodes = ex["nodes"]
    coords = {}
    proj = projector(nodes)
    for n in nodes:
        coords[n["id"]] = proj(n["lat"], n["lon"])

    street_segs = []
    footways = []
    for w in ex["ways"]:
        t = w.get("tags") or {}
        hw = t.get("highway")
        if not hw or t.get("area") == "yes":
            continue
        if is_kept_motor_street(t):
            pts = way_points(w, coords)
            level = level_of(t)
            street_segs.extend((a, b, level) for a, b in zip(pts, pts[1:]))
        elif hw == "footway":
            sub = t.get("footway")
            if sub in SIDEWALK_LIKE:
                continue  # fix 1 already sees these; not what this script is for
            if t.get("foot") in ("no", "private") or t.get("access") in ("private", "no"):
                continue
            if t.get("indoor") == "yes":
                continue
            if level_of(t) != 0:
                continue  # exempt: the footway itself is a bridge/tunnel
            pts = way_points(w, coords)
            if len(pts) >= 2:
                footways.append((w["id"], pts))

    if not street_segs or not footways:
        return 0.0, 0.0, 0

    grid = build_street_grid(street_segs)
    parallel_km = 0.0
    total_km = 0.0
    parallel_ways = 0
    for wid, pts in footways:
        length = polyline_len(pts)
        if length <= 0:
            continue
        total_km += length / 1000.0
        samples = resample(pts, SAMPLE_STEP_M)
        near = sum(1 for p in samples if nearest_street_dist(p, street_segs, grid, 0) <= PARALLEL_R_M)
        frac = near / len(samples) if samples else 0.0
        if frac > PARALLEL_FRAC:
            parallel_km += length / 1000.0
            parallel_ways += 1
    return parallel_km, total_km, parallel_ways


if __name__ == "__main__":
    for path in sys.argv[1:]:
        parallel_km, total_km, n = audit(path)
        pct = (parallel_km / total_km * 100.0) if total_km else 0.0
        print(f"{path}: {parallel_km:.1f} km ({n} ways) of {total_km:.1f} km kept, untagged-subtype "
              f"footway run within {PARALLEL_R_M:.0f} m of a kept street for >{PARALLEL_FRAC*100:.0f}% "
              f"of their length ({pct:.1f}%) — fix 1 cannot see these by tag alone.")
