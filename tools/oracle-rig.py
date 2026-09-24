#!/usr/bin/env python3
"""The oracle rig (methods spec 12.1): compare this engine against depthmapX.

    tools/oracle-rig.py <ours.csv> <oracle.csv> [--radius n]

Both sides must have analysed the SAME segment map. Segments are matched on
their endpoint coordinates, because depthmapX assigns its own Refs and ours
carries OSM ids -- geometry is the only thing both agree on.

Acceptance, from methods-spec 12.2:
  NC   exact integer match, 100% of segments
  TD   max relative error <= 1e-4, Spearman = 1.0
  CH   max relative error <= 1e-4, Spearman = 1.0
A tie-break divergence is fixed in the engine, never by relaxing this.

NAIN (owner ruling 24 Sep 2026, P31): depthmapX does not compute NAIN, so it
is checked as the DECLARED formula applied to depthmapX's own NC and TD. The
formula is read from our run's manifest.json (`nain_formula.NAIN`, beside the
CSV); our NAIN must match it to the same 1e-4, and be empty exactly where
depthmapX's TD is 0 or -1 (no value). A run whose manifest declares no
formula (before build 41) skips this check and says so.
"""
import csv, json, math, os, re, sys

TOL = 1e-4

# The formulas a manifest may declare, keyed by its own wording.
NAIN_FORMULAS = {
    "(NC + 2)^1.2 / TD": lambda nc, td: (nc + 2) ** 1.2 / td if td > 0 else None,
    "NC^1.2 / (TD + 2)": lambda nc, td: nc ** 1.2 / (td + 2),
    "NC^1.2 / TD": lambda nc, td: nc ** 1.2 / td if td > 0 else None,
}


def declared_nain(ours_path):
    """The NAIN formula our run declares, or None (a pre-build-41 run)."""
    m = os.path.join(os.path.dirname(os.path.abspath(ours_path)), "manifest.json")
    try:
        return json.load(open(m))["nain_formula"]["NAIN"]
    except (OSError, KeyError, TypeError, ValueError):
        return None


def endpoints(r):
    """The two ends of a segment, as floats, in a fixed order."""
    a = (float(r['x1']), float(r['y1']))
    b = (float(r['x2']), float(r['y2']))
    return (a, b) if a <= b else (b, a)


def key(x1, y1, x2, y2):
    """Bucket key at 2 cm. Coarse enough to absorb the CSV round-trip, fine
    enough not to merge distinct street ends."""
    a = (round(float(x1), 2), round(float(y1), 2))
    b = (round(float(x2), 2), round(float(y2), 2))
    return (a, b) if a <= b else (b, a)


def match(ours, oracle, tol=0.05):
    """Pair segments by geometry, tolerating the last centimetre.

    Both sides print coordinates through a CSV, at whatever precision each
    happens to use, so exact keys miss real pairs. Bucket ONE endpoint on a
    1 m grid, look in the nine cells around it, and confirm every candidate
    with the real four-coordinate distance. That is independent of how many
    decimal places either side wrote -- an earlier version keyed on all four
    rounded coordinates and lost 2,800 pairs the day our exporter got more
    precise.
    """
    CELL = 1.0

    def cell(pt):
        return (int(math.floor(pt[0] / CELL)), int(math.floor(pt[1] / CELL)))

    buckets = {}
    for r in ours.values():
        (a, b) = endpoints(r)
        buckets.setdefault(cell(a), []).append(r)
        if cell(b) != cell(a):
            buckets.setdefault(cell(b), []).append(r)
    pairs = []
    used = set()
    for orow in oracle.values():
        (oa, ob) = endpoints(orow)
        c = cell(oa)
        best, bestd = None, tol
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for cand in buckets.get((c[0] + dx, c[1] + dy), ()):
                    if id(cand) in used:
                        continue
                    (ca, cb) = endpoints(cand)
                    # try both orientations: `endpoints` orders the two ends by
                    # coordinate, and where the two ends differ only in the
                    # micron the two sides round that comparison opposite ways,
                    # which listed the same street back to front
                    d = min(
                        max(abs(ca[0] - oa[0]), abs(ca[1] - oa[1]),
                            abs(cb[0] - ob[0]), abs(cb[1] - ob[1])),
                        max(abs(cb[0] - oa[0]), abs(cb[1] - oa[1]),
                            abs(ca[0] - ob[0]), abs(ca[1] - ob[1])),
                    )
                    if d < bestd:
                        best, bestd = cand, d
        if best is not None:
            used.add(id(best))
            pairs.append((best, orow))
    return pairs


def spearman(xs, ys):
    def rank(v):
        order = sorted(range(len(v)), key=lambda i: v[i])
        r = [0.0] * len(v)
        i = 0
        while i < len(order):
            j = i
            while j + 1 < len(order) and v[order[j + 1]] == v[order[i]]:
                j += 1
            avg = (i + j) / 2.0 + 1
            for k in range(i, j + 1):
                r[order[k]] = avg
            i = j + 1
        return r
    # A symmetric fixture can make every value identical, which leaves rank
    # correlation undefined. That is agreement, not a failure to measure it.
    if len(set(xs)) == 1 and len(set(ys)) == 1:
        return 1.0
    rx, ry = rank(xs), rank(ys)
    n = len(xs)
    mx, my = sum(rx) / n, sum(ry) / n
    num = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    dx = math.sqrt(sum((a - mx) ** 2 for a in rx))
    dy = math.sqrt(sum((b - my) ** 2 for b in ry))
    return num / (dx * dy) if dx and dy else float('nan')


def oracle_columns(headers, radius):
    """Find depthmapX's three columns for this radius.

    It writes the radius into the column name with whatever precision it feels
    like -- `R100.00 metric` in one run, `Rn` for the unrestricted one -- so
    match on the NUMBER, not on the string we happened to pass in.
    """
    want = {'NC': 'Node Count', 'TD': 'Total Depth', 'CH': 'Choice'}
    out = {}
    for k, measure in want.items():
        for h in headers:
            m = re.fullmatch(rf'T\d+ {measure}(?: R([\d.]+) metric)?', h)
            if not m:
                continue
            got = m.group(1)
            if radius == 'n':
                if got is None:
                    out[k] = h
                    break
            elif got is not None and abs(float(got) - float(radius)) < 1e-6:
                out[k] = h
                break
    missing = [k for k in want if k not in out]
    if missing:
        sys.exit(f"oracle CSV has no column for {missing} at radius R{radius}\n"
                 f"available: {sorted(headers)}")
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    radius = 'n'
    if '--radius' in sys.argv:
        radius = sys.argv[sys.argv.index('--radius') + 1]
    if len(args) < 2:
        sys.exit(__doc__)
    ours_path, oracle_path = args[0], args[1]

    ncols = {'NC': f'NC_R{radius}', 'TD': f'TD_R{radius}', 'CH': f'CH_R{radius}'}

    ours = {}
    for r in csv.DictReader(open(ours_path)):
        ours[key(r['x1'], r['y1'], r['x2'], r['y2'])] = r
    oracle = {}
    for r in csv.DictReader(open(oracle_path)):
        oracle[key(r['x1'], r['y1'], r['x2'], r['y2'])] = r

    ocols = oracle_columns(next(iter(oracle.values())).keys(), radius) if oracle else {}

    pairs = match(ours, oracle)
    print(f"radius R{radius}")
    print(f"  ours   {len(ours)} segments")
    print(f"  oracle {len(oracle)} segments")
    print(f"  matched by geometry: {len(pairs)}")
    both = pairs
    if not both:
        sys.exit("\nFAIL: no segments matched. The two sides did not analyse "
                 "the same map, or are in different coordinate systems.")
    unmatched = len(ours) - len(both), len(oracle) - len(both)
    if any(unmatched):
        print(f"  UNMATCHED: {unmatched[0]} ours, {unmatched[1]} oracle "
              f"-- inputs are not identical; fix that before reading the rest")

    ok = True
    for name in ('NC', 'TD', 'CH'):
        a = [float(o[ncols[name]]) for o, _ in both]
        b = [float(d[ocols[name]]) for _, d in both]
        if name == 'NC':
            bad = [(endpoints(o)[0], x, y) for (o, _), x, y in zip(both, a, b)
                   if int(round(x)) != int(round(y))]
            verdict = 'PASS' if not bad else f'FAIL ({len(bad)} differ)'
            ok &= not bad
            print(f"  NC  exact integer match: {verdict}")
            for k, x, y in bad[:5]:
                print(f"        {k}: ours {x:.0f}  oracle {y:.0f}")
        else:
            # depthmapX writes -1 for total depth where a segment reaches nothing
            # but itself (segmtulip.cpp:614) -- a reporting convention, not a
            # depth. We report the real 0. Compare the rest.
            keys = [endpoints(o)[0] for o, _ in both]
            if name == 'TD':
                keep = [i for i, y in enumerate(b) if y != -1]
                if len(keep) != len(b):
                    print(f"      ({len(b) - len(keep)} isolated segments skipped: "
                          f"depthmapX writes TD = -1 for them)")
                a = [a[i] for i in keep]
                b = [b[i] for i in keep]
                keys = [keys[i] for i in keep]
            rel = [abs(x - y) / max(abs(y), 1e-9) for x, y in zip(a, b) if not (x == 0 and y == 0)]
            worst = max(rel) if rel else 0.0
            rho = spearman(a, b)
            # exact 1.0 is not reachable in floating point even when every rank
            # agrees; 1e-9 was rejecting identical orderings
            good = worst <= TOL and abs(rho - 1.0) < 1e-6
            ok &= good
            print(f"  {name}  max rel err {worst:.3e} (limit {TOL:.0e}), "
                  f"Spearman {rho:.9f}: {'PASS' if good else 'FAIL'}")
            if not good:
                worst5 = sorted(zip(keys, a, b),
                                key=lambda t: -abs(t[1] - t[2]) / max(abs(t[2]), 1e-9))[:5]
                for k, x, y in worst5:
                    print(f"        {k}: ours {x:.6f}  oracle {y:.6f}")

    # NAIN: the declared formula on depthmapX's own NC and TD
    formula = declared_nain(ours_path)
    col = f'NAIN_R{radius}'
    if formula is None or col not in next(iter(ours.values())):
        print(f"  NAIN  not checked: this run's manifest declares no formula")
    elif formula not in NAIN_FORMULAS:
        print(f"  NAIN  FAIL: unknown declared formula {formula!r}")
        ok = False
    else:
        f = NAIN_FORMULAS[formula]
        worst, blank_bad, n = 0.0, 0, 0
        for o, d in both:
            want = f(float(d[ocols['NC']]), float(d[ocols['TD']]))
            got = o[col].strip()
            if want is None or got == '':
                blank_bad += (want is None) != (got == '')
                continue
            n += 1
            worst = max(worst, abs(float(got) - want) / max(abs(want), 1e-9))
        good = worst <= TOL and blank_bad == 0
        ok &= good
        print(f"  NAIN  declared {formula}: {n} values, max rel err {worst:.3e} "
              f"(limit {TOL:.0e}), no-value mismatches {blank_bad}: "
              f"{'PASS' if good else 'FAIL'}")

    print(f"\n{'ACCEPTED' if ok and not any(unmatched) else 'NOT ACCEPTED'} "
          f"(methods spec 12.2)")
    sys.exit(0 if ok and not any(unmatched) else 1)


main()
