#!/usr/bin/env python3
"""Phase 2 of the fpga-fmax plan: classify the worst setup paths of Wally's clock (paths.csv, written by
baseline-reports.tcl) by module, logic levels, logic against routing delay and fanout.

    classify-paths.py <paths.csv> [--depth N] [--top N]

The module of a start or end point is its hierarchical name below wallypipelinedsoc/, cut to N levels."""
import argparse
import csv
from collections import Counter, defaultdict


def module(pin, depth):
    parts = pin.split("/")
    if "wallypipelinedsoc" in parts:
        parts = parts[parts.index("wallypipelinedsoc") + 1:]
    else:
        parts = parts[:1] or ["?"]
    return "/".join(parts[:depth])


def num(row, key):
    return float(row[key])


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("csvfile")
    ap.add_argument("--depth", type=int, default=3)
    ap.add_argument("--top", type=int, default=12)
    ap.add_argument("--paths", type=int, default=0, help="only the N worst paths (default all)")
    a = ap.parse_args()
    rows = list(csv.DictReader(open(a.csvfile)))
    if a.paths:
        rows = rows[:a.paths]
    n = len(rows)
    logic = sum(num(r, "logic_ns") for r in rows)
    route = sum(num(r, "route_ns") for r in rows)
    print(f"{n} worst paths: slack {num(rows[0], 'slack'):.3f} .. {num(rows[-1], 'slack'):.3f} ns, "
          f"{sum(num(r, 'levels') for r in rows) / n:.1f} logic levels on average, "
          f"logic {logic / n:.1f} ns, routing {route / n:.1f} ns ({100 * route / (logic + route):.0f} % routing), "
          f"largest fanout on a path {max(num(r, 'max_fanout') for r in rows):.0f}")
    for title, key in (("start module", "startpoint"), ("end module", "endpoint")):
        c = Counter(module(r[key], a.depth) for r in rows)
        print(f"\nBy {title} (depth {a.depth}):")
        for m, k in c.most_common(a.top):
            print(f"  {k:4d}  {100 * k / n:4.0f} %  {m}")
    pair = defaultdict(list)
    for r in rows:
        pair[(module(r["startpoint"], a.depth), module(r["endpoint"], a.depth))].append(num(r, "slack"))
    print("\nBy start -> end (count, worst slack):")
    for (s, e), v in sorted(pair.items(), key=lambda kv: (-len(kv[1]), min(kv[1])))[:a.top]:
        print(f"  {len(v):4d}  {min(v):6.3f}  {s} -> {e}")


main()
