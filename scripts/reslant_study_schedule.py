#!/usr/bin/env python3
"""Re-slant the plan's desk question blocks into four phases.

The plan split desk time evenly between this app, Mark Meldrum and CFA
Institute through December and January, then spent the first two weeks of
February entirely in this app. The intent is the other way round: build the
foundation here first, move to written answers as the practice exams start,
and finish on the two external banks, with CFA Institute's largest at the end
because its questions are closest to the exam.

    phase            dates               app   mm   cfai   eoc   in the app
    1 foundation     5-19 Dec             20%   0    30%   50%   drills
    2 essay ramp     20 Dec - 10 Jan      60%  10%   20%   10%   cases with essays
    3 exam slant     11-31 Jan            30%  20%   40%   10%   cases with essays
    4 final          1-12 Feb             15%  25%   60%    0    weak-reading drills

End-of-chapter (eoc) is the curriculum's own practice problems, worked from
the books. It came in on 4 December, when the question time was totalled
against the plan: about 31 hours of EOC and 60 of CFA Institute had 0 and 46
hours behind them, while app drills had 99 hours for 33 hours of questions and
Meldrum 37 for 11. Phase 1 keeps eight app blocks for the drills that need a
calculator; the commute legs carry the rest of the drills.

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
import collections, datetime as dt, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "CFAL3", "Resources")
PATH = os.path.join(RES, "study_schedule.json")

PHASES = [
    # name, first day, last day, (app, mm, cfai, eoc) shares, app blocks are
    # cases: True = every app block, an int = that many, False = none
    ("1 foundation", "2026-12-05", "2026-12-19", (0.20, 0.00, 0.30, 0.50), 4),
    # 6 December: Christmas moved Practice Exam 1 to 28 December and made
    # 29-31 December nine-hour days, adding three desk blocks to this phase;
    # all three go to the two banks that were still short (2 CFAI, 1 EOC).
    ("2 essay ramp", "2026-12-20", "2027-01-10", (31/54, 5/54, 12/54, 6/54), True),
    # Phases 3 and 4 gave 4 Meldrum blocks each to CFA Institute and the
    # books on 6 December (2 + 2 per phase): with the daily reviews counted,
    # CFA Institute was 10 hours short and end-of-chapter 8, while Meldrum had
    # 20 hours for 11 hours of questions. Shares are those block counts.
    ("3 exam slant", "2027-01-11", "2027-01-31", (14/46, 5/46, 20/46, 7/46), True),
    ("4 final",      "2027-02-01", "2027-02-12", (5/32, 4/32, 21/32, 2/32), False),
]
# Phase 1's essay sittings, added 5 December 2026 after the app export showed
# 857 drill answers and not one essay: two a week from the day after, on the
# phase's existing app blocks, so nothing moves. Cases for them come from what
# phases 2 and 3 leave, so those phases keep the cases they already had.
EARLY_CASES_FROM = "2026-12-06"
# Phase 1 gives a case first to the reading he scored worst on (app export of
# 5 December, latest answer per question): Performance Evaluation 50%, GIPS
# 67%, CME 2 59%, Alternatives 63%, Principles of AA 71%.
EARLY_CASE_PRIORITY = [
    "portfolio_performance_evaluation",
    "overview_of_the_global_investment_performance_standards",
    "capital_market_expectations_part_2_forecasting_asset_class_returns",
    "asset_allocation_to_alternative_investments",
    "principles_of_asset_allocation",
]
# Every study day from here carries this note: the first 20 minutes of the
# day's first question block go to the Today tab's due reviews. On 5 December
# 464 of 830 review cards were due and 29 of 241 misses had been retried.
REVIEW_NOTE = "First 20 min: due reviews (Today tab)"
# On a day with a commute drill leg the reviews ride the train instead (moved
# 6 December): app drills had hours to spare, CFA Institute and the books did
# not, and the desk note took most of its 20 minutes from those two.
COMMUTE_REVIEW_NOTE = "First 20 min of the commute drills: due reviews (Today tab)"

# Every case in the bank gets sat (6 December: Brandon wants the whole app
# bank done). The 22 cases no block names go as extra cases on this app's
# desk blocks, in the minutes the block's own work leaves, by estimate:
# 3 minutes a multiple-choice question and 6 an essay. Before 1 February
# first; a case that fits nowhere stays in the Cases tab.
MC_MIN, ESSAY_MIN = 3, 6
EXTRA_LAST = "2027-01-31"
REVIEW_FROM, REVIEW_TO = "2026-12-06", "2027-02-12"
PREFIX = {"app": "App Q:", "mm": "MM Q:", "cfai": "CFAI Q:", "eoc": "EOC:", "case": "App Case:"}
EXTERNAL = ("cfai", "mm", "eoc")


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
BANKS = json.load(open(os.path.join(RES, "external_banks.json")))
SIZES = {"cfai": BANKS["cfa_institute"]["by_reading"],
         "eoc": BANKS["end_of_chapter"]["by_reading"]}


def empty_on(source, block):
    """True when this block's module has no questions in that bank."""
    reading = block.get("reading_id")
    sizes = SIZES.get(source)
    return sizes is not None and reading is not None and sizes.get(reading, 1) == 0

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
report = {}
# Phases that sit every app block as a case go first, so that phase 1's few
# early sittings take only what they leave.
order = sorted(PHASES, key=lambda ph: ph[4] is not True)
for name, first, last, shares, as_cases in order:
    blocks = [b for d in plan["days"] if first <= d["date"] <= last
              for b in d["blocks"]
              if b["kind"] == "questions" and not b.get("commute")]
    n = len(blocks)
    n_app, n_mm, n_cfai, n_eoc = quotas(n, shares)
    assigned = [None] * n

    def free_case(block):
        for _, case_id in cases_for.get(block.get("reading_id"), []):
            if case_id not in used:
                return case_id
        return None

    case_blocks = 0
    if as_cases is True or as_cases is False:
        early = 0
    else:
        early, as_cases = as_cases, False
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

    # A drill phase with early sittings: the app blocks it already has that
    # can sit a case, weakest reading first, at most `early` of them and no
    # more than two in any week.
    if early:
        def rank(i):
            r = blocks[i].get("reading_id")
            weak = EARLY_CASE_PRIORITY.index(r) if r in EARLY_CASE_PRIORITY else len(EARLY_CASE_PRIORITY)
            return (weak, dates[i], i)
        dates = [d["date"] for d in plan["days"] if first <= d["date"] <= last
                 for b in d["blocks"]
                 if b["kind"] == "questions" and not b.get("commute")]
        week = lambda i: (dt.date.fromisoformat(dates[i]) - dt.date.fromisoformat(EARLY_CASES_FROM)).days // 7
        per_week, taken_days = collections.Counter(), set()
        for i in sorted((i for i in range(n) if assigned[i] == "app"
                         and dates[i] >= EARLY_CASES_FROM), key=rank):
            if case_blocks == early:
                break
            if per_week[week(i)] == early // 2 or dates[i] in taken_days:
                continue
            case_id = free_case(blocks[i])
            if case_id:
                used.add(case_id)
                blocks[i]["case_id"] = case_id
                assigned[i] = "case"
                case_blocks += 1
                per_week[week(i)] += 1
                taken_days.add(dates[i])
        if case_blocks < early:
            sys.exit(f"phase {name}: only {case_blocks} of {early} early essay sittings found")

    # The rest go to the external banks by running deficit, so each is spread
    # across the phase rather than bunched.
    rest = [i for i in range(n) if assigned[i] is None]
    given = {s: 0 for s in EXTERNAL}
    target = {"mm": n_mm, "cfai": n_cfai, "eoc": n_eoc}
    for step, i in enumerate(rest, 1):
        open_banks = [s for s in EXTERNAL if given[s] < target[s]]
        choice = max(open_banks,
                     key=lambda s: target[s] * step / max(len(rest), 1) - given[s])
        given[choice] += 1
        assigned[i] = choice
        blocks[i].pop("case_id", None)

    # Swap any CFA Institute or EOC block on an empty module (the SWF case
    # study has neither) with the nearest block from another bank whose module
    # does have questions there: Meldrum first, then app drills. Shares are
    # unchanged.
    for i in range(n):
        source = assigned[i]
        if source not in SIZES or not empty_on(source, blocks[i]):
            continue
        partner = None
        for other in ("mm", "app"):
            partner = min((j for j in range(n)
                           if assigned[j] == other and not empty_on(source, blocks[j])
                           and not (other == "app" and as_cases)),
                          key=lambda j: (abs(j - i), j), default=None)
            if partner is not None:
                break
        if partner is None:
            sys.exit(f"no block to swap with on {blocks[i]['label']}")
        assigned[i], assigned[partner] = assigned[partner], source

    for block, kind in zip(blocks, assigned):
        block["question_source"] = "app" if kind in ("app", "case") else kind
        block["label"] = relabel(block["label"], kind)
    report[name] = (name, first, last, n, n_app, case_blocks,
                    given["mm"], given["cfai"], given["eoc"])
report = [report[ph[0]] for ph in PHASES]

for day in plan["days"]:
    if REVIEW_FROM <= day["date"] <= REVIEW_TO and any(
            b["kind"] == "questions" for b in day["blocks"]):
        if day.get("note") in (None, REVIEW_NOTE, COMMUTE_REVIEW_NOTE):
            on_train = any(b.get("commute") and b["kind"] == "questions"
                           and b.get("question_source") == "app" for b in day["blocks"])
            day["note"] = COMMUTE_REVIEW_NOTE if on_train else REVIEW_NOTE

# Extra cases.
all_cases = {c["id"]: c for topic in bank["topics"] for c in topic["cases"]}
def case_minutes(case_id):
    return sum(ESSAY_MIN if q["type"] == "essay" else MC_MIN
               for q in all_cases[case_id]["questions"])
hosts = [(d["date"], b) for d in plan["days"] if d["date"] >= REVIEW_FROM
         for b in d["blocks"]
         if b["kind"] == "questions" and not b.get("commute")
         and b.get("question_source") == "app"]
# Clear extras from every block, not just this run's app hosts: a block that
# was an app block on an earlier run and has since gone to another bank would
# otherwise keep its cases and sit them twice.
for d in plan["days"]:
    for b in d["blocks"]:
        b.pop("also_case_ids", None)
named = {b["case_id"] for d in plan["days"] for b in d["blocks"] if b.get("case_id")}
room = {id(b): b["minutes"] - (case_minutes(b["case_id"]) if b.get("case_id") else 0)
        for _, b in hosts}
extras = sorted((c for c in all_cases if c not in named),
                key=lambda c: (-case_minutes(c), c))
unplaced = []
for late in (False, True):
    still = []
    for case_id in (extras if not late else unplaced):
        fits = [(d, b) for d, b in hosts if room[id(b)] >= case_minutes(case_id)
                and (late or d <= EXTRA_LAST)]
        if not fits:
            still.append(case_id)
            continue
        # Tightest fit, so the big gaps stay for the big cases.
        d, b = min(fits, key=lambda x: (room[id(x[1])], x[0]))
        b.setdefault("also_case_ids", []).append(case_id)
        room[id(b)] -= case_minutes(case_id)
    unplaced = still
placed = [(d, c) for d, b in hosts for c in b.get("also_case_ids", [])]
print(f"extra cases: {len(placed)} placed "
      f"({sum(d <= EXTRA_LAST for d, _ in placed)} by {EXTRA_LAST}), "
      f"{len(unplaced)} left in the Cases tab: {', '.join(unplaced) or '-'}")
print(f"minutes left over in app desk blocks: {sum(room.values())}")

print(f"{'phase':14} {'dates':24} {'desk':>4} {'app':>4} {'(cases)':>8} {'mm':>4} {'cfai':>5} {'eoc':>4}")
for name, first, last, n, a, c, m, f, e in report:
    print(f"{name:14} {first} - {last}  {n:4} {a:4} {c:8} {m:4} {f:5} {e:4}")
print(f"cases scheduled: {len(used)}")

plan_blocks = [b for d in plan["days"] if d["date"] >= "2026-11-06" for b in d["blocks"]]
src = collections.Counter(b.get("question_source") for b in plan_blocks)
print(f"from 6 Nov: {len(plan_blocks)} blocks, app {src['app']}, mm {src['mm']}, "
      f"cfai {src['cfai']}, eoc {src['eoc']}")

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
