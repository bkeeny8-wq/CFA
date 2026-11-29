#!/usr/bin/env python3
"""Inventory the computable procedures in the reading notes.

The drill corpus is 2,667 items of which 72 need a calculator. That is not as
lopsided as it sounds -- only 22 of the 247 LOS use a computational verb, so the
curriculum itself is mostly "discuss / evaluate / recommend". But the notes
carry 592 formula lines, many of them WORKED, with the arithmetic already done:

    Price change from view = -6 x (-0.002) + 1/2 x 50 x (-0.002)^2
    = 0.012 + 0.5 x 50 x 0.000004 = 0.012 + 0.0001 = 1.21%
    E(total return) = 3.0% + 0.5% + 1.21% = 4.71%

That is the whole reason to generate computational drills from the notes rather
than from the LOS text. A worked example supplies its own ground truth, so a
generator never has to invent an answer and a verifier can recompute the stem
independently and check it lands on the keyed option. Free generation has no
such check, and this corpus has already shown what happens when questions go in
without one.

This script finds those procedures and reports which readings have them, how
many are worked, and how many computational drills already exist against each.

    python3 -I scripts/drill_formula_inventory.py [--reading ID] [--show N] [--out FILE]
"""
from __future__ import annotations

import argparse
import collections
import glob
import json
import os
import re

NOTES = "CFAL3/Resources/reading_notes.json"
DRILLS = "CFAL3/Resources"

# A formula line states a relation and performs or defines an operation.
HAS_RELATION = re.compile(r"=|\bequals\b|≈")
HAS_OPERATOR = re.compile(r"[×x*/+\-−±^]|\bln\b|\bsqrt\b|\blog\b")
# A worked line carries actual figures, not just symbols.
HAS_FIGURE = re.compile(r"\d")
# Lines that look like formulas but are prose or table scaffolding.
NOISE = re.compile(
    r"^\s*[|+\-=_\s]*$"                 # rules and table borders
    r"|^\s*(?:Topic Area|Reading|LOS|Source|Page)\b"
    r"|^\s*\|.*\|\s*$"                  # full table rows
    r"|\bhttps?://",
    re.I)


def formula_lines(content: str) -> list[str]:
    out = []
    for raw in content.split("\n"):
        line = raw.strip()
        if not (8 < len(line) < 220):
            continue
        if NOISE.search(line):
            continue
        if HAS_RELATION.search(line) and HAS_OPERATOR.search(line):
            out.append(line)
    return out


def drill_counts() -> tuple[collections.Counter, collections.Counter]:
    """Per reading: total drills, and drills already flagged needs_calculator."""
    total, calc = collections.Counter(), collections.Counter()
    for path in sorted(glob.glob(os.path.join(DRILLS, "los_drills_r*.json"))):
        for group in json.load(open(path)).get("drills", []):
            for q in group.get("questions", []):
                rid = q.get("reading_id") or group.get("reading_id") or "?"
                total[rid] += 1
                if q.get("needs_calculator"):
                    calc[rid] += 1
    return total, calc


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--reading", default="", help="show every line for one reading")
    ap.add_argument("--show", type=int, default=0)
    ap.add_argument("--out", default="")
    ap.add_argument("--min-worked", type=int, default=1,
                    help="only report readings with at least this many worked lines")
    args = ap.parse_args()

    readings = json.load(open(NOTES))["readings"]
    total, calc = drill_counts()

    rows = []
    for r in readings:
        lines = formula_lines(r["content"])
        worked = [l for l in lines if HAS_FIGURE.search(l)]
        rows.append({
            "reading_id": r["reading_id"],
            "title": r["title"],
            "topic_area": r.get("topic_area", ""),
            "orientation": r.get("orientation", ""),
            "formula_lines": len(lines),
            "worked_lines": len(worked),
            "drills": total[r["reading_id"]],
            "computational_drills": calc[r["reading_id"]],
            "lines": lines,
        })

    if args.reading:
        for row in rows:
            if row["reading_id"] == args.reading:
                print(f"{row['title']}\n")
                print(f"orientation: {row['orientation'][:400]}\n")
                for line in row["lines"]:
                    print("  ", line)
        return 0

    ranked = sorted(rows, key=lambda r: -(r["worked_lines"]))
    tw = sum(r["worked_lines"] for r in rows)
    tf = sum(r["formula_lines"] for r in rows)
    print(f"{tf} formula lines, {tw} of them worked (carrying figures), "
          f"across {len(rows)} readings")
    print(f"{sum(r['computational_drills'] for r in rows)} computational drills exist "
          f"against {sum(r['drills'] for r in rows)} drills in total\n")
    print(f"{'worked':>7} {'formula':>8} {'calc drills':>12} {'drills':>7}  reading")
    for r in ranked:
        if r["worked_lines"] < args.min_worked:
            continue
        print(f"{r['worked_lines']:7} {r['formula_lines']:8} "
              f"{r['computational_drills']:12} {r['drills']:7}  {r['reading_id'][:48]}")

    for r in ranked[:args.show]:
        print(f"\n--- {r['reading_id']}")
        for line in r["lines"][:12]:
            print("   ", line[:150])

    if args.out:
        json.dump(ranked, open(args.out, "w"), indent=1, ensure_ascii=False)
        print(f"\nwrote {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
