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
"""
import csv, math, sys

TOL = 1e-4


def key(x1, y1, x2, y2):
    """Endpoint-pair key, order-independent and rounded to the centimetre.

    Direction is not meaningful here: the two implementations may store the
    same segment either way round.
    """
    a = (round(float(x1), 2), round(float(y1), 2))
    b = (round(float(x2), 2), round(float(y2), 2))
    return (a, b) if a <= b else (b, a)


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


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    radius = 'n'
    if '--radius' in sys.argv:
        radius = sys.argv[sys.argv.index('--radius') + 1]
    if len(args) < 2:
        sys.exit(__doc__)
    ours_path, oracle_path = args[0], args[1]

    suffix = '' if radius == 'n' else f' R{radius} metric'
    ocols = {
        'NC': f'T1024 Node Count{suffix}',
        'TD': f'T1024 Total Depth{suffix}',
        'CH': f'T1024 Choice{suffix}',
    }
    ncols = {'NC': f'NC_R{radius}', 'TD': f'TD_R{radius}', 'CH': f'CH_R{radius}'}

    ours = {}
    for r in csv.DictReader(open(ours_path)):
        ours[key(r['x1'], r['y1'], r['x2'], r['y2'])] = r
    oracle = {}
    for r in csv.DictReader(open(oracle_path)):
        oracle[key(r['x1'], r['y1'], r['x2'], r['y2'])] = r

    missing_cols = [c for c in ocols.values() if oracle and c not in next(iter(oracle.values()))]
    if missing_cols:
        sys.exit(f"oracle CSV has no column(s): {missing_cols}\n"
                 f"available: {sorted(next(iter(oracle.values())).keys())}")

    both = sorted(set(ours) & set(oracle))
    print(f"radius R{radius}")
    print(f"  ours   {len(ours)} segments")
    print(f"  oracle {len(oracle)} segments")
    print(f"  matched by geometry: {len(both)}")
    if not both:
        sys.exit("\nFAIL: no segments matched. The two sides did not analyse "
                 "the same map, or are in different coordinate systems.")
    unmatched = len(ours) - len(both), len(oracle) - len(both)
    if any(unmatched):
        print(f"  UNMATCHED: {unmatched[0]} ours, {unmatched[1]} oracle "
              f"-- inputs are not identical; fix that before reading the rest")

    ok = True
    for name in ('NC', 'TD', 'CH'):
        a = [float(ours[k][ncols[name]]) for k in both]
        b = [float(oracle[k][ocols[name]]) for k in both]
        if name == 'NC':
            bad = [(k, x, y) for k, x, y in zip(both, a, b) if int(round(x)) != int(round(y))]
            verdict = 'PASS' if not bad else f'FAIL ({len(bad)} differ)'
            ok &= not bad
            print(f"  NC  exact integer match: {verdict}")
            for k, x, y in bad[:5]:
                print(f"        {k}: ours {x:.0f}  oracle {y:.0f}")
        else:
            rel = [abs(x - y) / max(abs(y), 1e-9) for x, y in zip(a, b) if not (x == 0 and y == 0)]
            worst = max(rel) if rel else 0.0
            rho = spearman(a, b)
            good = worst <= TOL and abs(rho - 1.0) < 1e-9
            ok &= good
            print(f"  {name}  max rel err {worst:.3e} (limit {TOL:.0e}), "
                  f"Spearman {rho:.6f}: {'PASS' if good else 'FAIL'}")
            if not good:
                pairs = sorted(zip(both, a, b),
                               key=lambda t: -abs(t[1] - t[2]) / max(abs(t[2]), 1e-9))[:5]
                for k, x, y in pairs:
                    print(f"        {k}: ours {x:.6f}  oracle {y:.6f}")

    print(f"\n{'ACCEPTED' if ok and not any(unmatched) else 'NOT ACCEPTED'} "
          f"(methods spec 12.2)")
    sys.exit(0 if ok and not any(unmatched) else 1)


main()
