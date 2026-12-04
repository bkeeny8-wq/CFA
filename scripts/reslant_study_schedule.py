#!/usr/bin/env python3
"""Re-slant the plan's desk question blocks into four phases.

The plan split desk time evenly between this app, Mark Meldrum and CFA
Institute through December and January, then spent the first two weeks of
February entirely in this app. The intent is the other way round: build the
foundation here first, move to written answers as the practice exams start,
and finish on the two external banks, with CFA Institute's largest at the end
because its questions are closest to the exam.

    phase            dates               app   mm   cfai   in the app
    1 foundation     5-19 Dec            100%   0     0    drills
    2 essay ramp     20 Dec - 10 Jan      60%  20%   20%   cases with essays
    3 exam slant     11-31 Jan            30%  30%   40%   cases with essays
    4 final          1-12 Feb             15%  35%   50%   weak-reading drills

What this changes is WHERE each block's questions are answered, and for app
blocks in phases 2 and 3, which case. It does not move a block, change its
length or its reading, touch a commute leg, a practice exam, a review, the
book sweep or the taper -- so every structural rule the suite checks (one-hour
desk blocks, no reading twice in a day, the morning leg mirroring the lead
block) holds by construction.

A case is given to a block only when the case is mainly about that block's
reading, and no case is scheduled twice. 45 of the bank's 71 cases get a
block; the rest stay available in the Cases tab.

Idempotent: assignments are computed from dates, positions and the bank, never
from the sources already in the file.

    python3 -I scripts/reslant_study_schedule.py [--write]
"""
import collections, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "CFAL3", "Resources")
PATH = os.path.join(RES, "study_schedule.json")

PHASES = [
    # name, first day, last day, (app, mm, cfai) shares, app blocks are cases
    ("1 foundation", "2026-12-05", "2026-12-19", (1.00, 0.00, 0.00), False),
    ("2 essay ramp", "2026-12-20", "2027-01-10", (0.60, 0.20, 0.20), True),
    ("3 exam slant", "2027-01-11", "2027-01-31", (0.30, 0.30, 0.40), True),
    ("4 final",      "2027-02-01", "2027-02-12", (0.15, 0.35, 0.50), False),
]
PREFIX = {"app": "App Q:", "mm": "MM Q:", "cfai": "CFAI Q:", "case": "App Case:"}


def quotas(n, shares):
    """Whole-block counts that sum to n, by largest remainder."""
    raw = [n * s for s in shares]
    out = [int(x) for x in raw]
    order = sorted(range(len(raw)), key=lambda i: (raw[i] - out[i], -i), reverse=True)
    for i in order[: n - sum(out)]:
        out[i] += 1
    return out


def spread(n, k):
    """k positions out of n, as evenly spaced as whole indices allow."""
    return [((2 * j + 1) * n) // (2 * k) for j in range(k)] if k else []


def relabel(label, kind):
    head, sep, tail = label.partition(": ")
    if not sep or head.startswith("WEAK"):
        return label                      # "WEAK: lowest-scoring reading" keeps its name
    return f"{PREFIX[kind]} {tail}"


raw = open(PATH).read()
plan = json.loads(raw)
bank = json.load(open(os.path.join(RES, "question_bank.json")))
# How many Learning Ecosystem questions each module has. A block must not be
# sent there for a module that has none (the SWF case study).
LES = json.load(open(os.path.join(RES, "external_banks.json")))["cfa_institute"]["by_reading"]


def empty_on_cfai(block):
    reading = block.get("reading_id")
    return reading is not None and LES.get(reading, 1) == 0

# Which reading each case is mainly about, most-tagged first.
cases_for = collections.defaultdict(list)
for topic in bank["topics"]:
    for case in topic["cases"]:
        tally = collections.Counter(
            (q.get("primary_reading_ids") or [None])[0] for q in case["questions"])
        tally.pop(None, None)
        if not tally:
            continue
        essays = sum(q["type"] == "essay" for q in case["questions"])
        if essays == 0:
            continue                      # an essay block needs essays
        main = tally.most_common(1)[0][0]
        cases_for[main].append((-essays, case["id"]))
for reading in cases_for:
    cases_for[reading].sort()             # most essays first, then by id

used = set()
report = []
for name, first, last, shares, as_cases in PHASES:
    blocks = [b for d in plan["days"] if first <= d["date"] <= last
              for b in d["blocks"]
              if b["kind"] == "questions" and not b.get("commute")]
    n = len(blocks)
    n_app, n_mm, n_cfai = quotas(n, shares)
    assigned = [None] * n

    def free_case(block):
        for _, case_id in cases_for.get(block.get("reading_id"), []):
            if case_id not in used:
                return case_id
        return None

    case_blocks = 0
    for want in spread(n, n_app):
        # Nearest free block to the ideal position; in a case phase, nearest
        # one whose reading still has an unscheduled case.
        ranked = sorted((i for i in range(n) if assigned[i] is None),
                        key=lambda i: (abs(i - want), i))
        pick = None
        if as_cases:
            pick = next((i for i in ranked if free_case(blocks[i])), None)
        if pick is None:
            pick = ranked[0]
        case_id = free_case(blocks[pick]) if as_cases else None
        if case_id:
            used.add(case_id)
            blocks[pick]["case_id"] = case_id
            assigned[pick] = "case"
            case_blocks += 1
        else:
            blocks[pick].pop("case_id", None)
            assigned[pick] = "app"

    # The rest alternate between the two external banks by running deficit.
    rest = [i for i in range(n) if assigned[i] is None]
    given = {"mm": 0, "cfai": 0}
    target = {"mm": n_mm, "cfai": n_cfai}
    for step, i in enumerate(rest, 1):
        choice = max(("cfai", "mm"),
                     key=lambda s: target[s] * step / max(len(rest), 1) - given[s])
        if given[choice] >= target[choice]:
            choice = "mm" if choice == "cfai" else "cfai"
        given[choice] += 1
        assigned[i] = choice
        blocks[i].pop("case_id", None)

    # Swap any CFA Institute block on an empty module with the nearest Meldrum
    # block whose own module does have questions there. Shares are unchanged.
    for i in range(n):
        if assigned[i] == "cfai" and empty_on_cfai(blocks[i]):
            partner = min((j for j in range(n)
                           if assigned[j] == "mm" and not empty_on_cfai(blocks[j])),
                          key=lambda j: (abs(j - i), j), default=None)
            if partner is None:
                sys.exit(f"no Meldrum block to swap with on {blocks[i]['label']}")
            assigned[i], assigned[partner] = "mm", "cfai"

    for block, kind in zip(blocks, assigned):
        block["question_source"] = "app" if kind in ("app", "case") else kind
        block["label"] = relabel(block["label"], kind)
    report.append((name, first, last, n, n_app, case_blocks, given["mm"], given["cfai"]))

print(f"{'phase':14} {'dates':24} {'desk':>4} {'app':>4} {'(cases)':>8} {'mm':>4} {'cfai':>5}")
for name, first, last, n, a, c, m, f in report:
    print(f"{name:14} {first} - {last}  {n:4} {a:4} {c:8} {m:4} {f:5}")
print(f"cases scheduled: {len(used)}")

plan_blocks = [b for d in plan["days"] if d["date"] >= "2026-11-06" for b in d["blocks"]]
src = collections.Counter(b.get("question_source") for b in plan_blocks)
print(f"from 6 Nov: {len(plan_blocks)} blocks, app {src['app']}, mm {src['mm']}, cfai {src['cfai']}")

if "--write" not in sys.argv:
    print("\ndry run; pass --write to apply")
    sys.exit(0)

# Write it back in the file's own formatting, so the diff is the changed
# blocks and nothing else. Refuse rather than reformat 9,000 lines.
tail = "\n" if raw.endswith("\n") else ""
for indent in (2, 1, 4):
    if json.dumps(json.loads(raw), ensure_ascii=False, indent=indent) + tail == raw:
        open(PATH, "w").write(json.dumps(plan, ensure_ascii=False, indent=indent) + tail)
        print("written")
        break
else:
    sys.exit("schedule file is not in a format this script can reproduce; refusing to rewrite it")
