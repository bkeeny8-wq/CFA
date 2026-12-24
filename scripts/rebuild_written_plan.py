#!/usr/bin/env python3
"""Rebuild the plan from 21 December 2026 around written work.

    python3 scripts/rebuild_written_plan.py            # dry run: print totals
    python3 scripts/rebuild_written_plan.py --write    # rewrite study_schedule.json

Brandon, 20 December 2026: the plan moves from recall questions to the
written portion. Every app case (261 essays, 337 multiple choice) is still to
sit, so is most of CFA Institute's bank, 478 end-of-chapter problems and the
rest of Meldrum. He gave a new availability grid the same day:

- Workdays: one desk hour, 06:00-07:00, plus two 30-minute commute legs
  (out about 07:30, back about 18:30).
- Weekends, holidays and days off work: 10 hours, 06:00-12:00 and
  13:00-17:00.
- Off: 25-27 December, 1 January, 5-6 February. 4 February 06:00-08:30,
  7 February 09:00-11:30.
- Four extra days off work in January and February, dates not fixed yet:
  EXTRA_DAYS_OFF below. To move one, edit the list and rerun with --write.

His rules: the commute is review only (audio episodes and flashcards), and
every question is answered at the desk, as written or calculation work. The
practice exam dates stay where they were.

Days before 21 December are never touched. Whatever the script produces is
deterministic, so rerunning it on an unchanged file changes nothing.
"""

import collections
import datetime as dt
import json
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "CFAL3", "Resources")
PATH = os.path.join(RES, "study_schedule.json")

START = "2026-12-21"
EXAM = "2027-02-20"

# Brandon's days off work, fixed on 24 December 2026: four (they replaced the
# placeholders Jan 15, Jan 29, Feb 12 and Feb 19), then two Fridays more to win
# back the hours Dec 28-31 cost once he was back at work on them.
EXTRA_DAYS_OFF = ["2027-01-08", "2027-01-19", "2027-01-25", "2027-01-29",
                  "2027-02-11", "2027-02-12"]
OFF = {"2026-12-25", "2026-12-26", "2026-12-27", "2027-01-01", "2027-02-05", "2027-02-06"}
# Dec 28-31 were days off until 24 December 2026, when Brandon went back to
# work on them; they are ordinary workdays now.
HOLIDAYS = {"2027-01-18", "2027-02-15"}
SHORT_DAYS = {"2027-02-04": ("06:00", 150), "2027-02-07": ("09:00", 150)}
# The day before the exam is a workday: one light desk hour, then rest.
EVE = "2027-02-19"

# One paper per weekend, each with a free long day after it (Brandon, 24
# December 2026: back-to-back papers leave no time to review). Re-spaced when
# Dec 28-31 became workdays; the last paper sits a week before the exam.
MOCKS = {
    "2027-01-02": "Mark Meldrum Practice Exam 1",
    "2027-01-09": "Deep 3 Practice Exam 1",
    "2027-01-16": "Deep 3 Practice Exam 2",
    "2027-01-23": "Mark Meldrum Practice Exam 2",
    "2027-01-30": "CFAI Practice Exam 1",
    "2027-02-13": "CFAI Practice Exam 2",
}

# Mark Meldrum's papers come back graded about a week after they are sat
# (Brandon, 20 December 2026), so their review sits on the first free 10-hour
# day at least a week later. The others are marked the same afternoon.
GRADED_LATER = {d for d, name in MOCKS.items() if name.startswith("Mark Meldrum")}
REVIEW_AFTER_DAYS = 7

# Minutes per question, for sizing written sessions. An essay is written,
# then graded against the answer; a case MC includes its share of the vignette.
ESSAY_MIN = 12
CASE_MC_MIN = 2.5
EOC_MIN = 2.6      # per problem, measured on 20 December (137 in a day)
CFAI_PER_HOUR = 20

# Weakest first: Dec 19 app export plus the Dec 20 end-of-chapter day.
PRIORITY = [
    "capital_market_expectations_part_2_forecasting_asset_class_returns",
    "liability_driven_and_index_based_strategies",
    "investment_manager_selection",
    "overview_of_the_global_investment_performance_standards",
    "portfolio_performance_evaluation",
    "principles_of_asset_allocation",
    "currency_management_an_introduction",
    "active_equity_investing_portfolio_construction",
    "trade_strategy_and_execution",
    "application_of_code_and_standards_l3",
    "index_based_equity_strategies",
    "asset_allocation_to_alternative_investments",
    "capital_market_expectations_part_1_framework_and_macro_considerations",
    "portfolio_management_for_institutional_investors",
    "options_strategies",
]

# End-of-chapter already worked on 20 December.
EOC_DONE = {
    "capital_market_expectations_part_2_forecasting_asset_class_returns",
    "portfolio_performance_evaluation",
    "overview_of_the_global_investment_performance_standards",
    "liability_driven_and_index_based_strategies",
    "investment_manager_selection",
}
# Small modules share an hour.
EOC_BUNDLES = [
    ["capital_market_expectations_part_1_framework_and_macro_considerations", "overview_of_asset_allocation"],
    ["overview_of_fixed_income_portfolio_management", "overview_of_equity_portfolio_management"],
    ["code_and_standards", "guidance_standard_i_professionalism", "guidance_standard_ii_integrity_capital_markets"],
    ["guidance_standard_iii_duties_to_clients", "guidance_standard_iv_duties_to_employers",
     "guidance_standard_v_investment_analysis", "guidance_standard_vi_conflicts_of_interest"],
    ["asset_manager_code_of_professional_conduct", "guidance_standard_vii_responsibilities"],
]
CFAI_BUNDLES = [
    ["guidance_standard_i_professionalism", "guidance_standard_ii_integrity_capital_markets",
     "guidance_standard_iii_duties_to_clients"],
    ["asset_manager_code_of_professional_conduct", "guidance_standard_iv_duties_to_employers",
     "guidance_standard_v_investment_analysis", "guidance_standard_vi_conflicts_of_interest",
     "guidance_standard_vii_responsibilities"],
]
# Code & Standards carries the 82 Combined Practice Ethics Item Sets.
CFAI_EXTRA = {"code_and_standards": 82}

# Meldrum: about 830 questions left at 49 s, eleven hours, weakest reading
# of each book first.
MELDRUM = [
    "capital_market_expectations_part_2_forecasting_asset_class_returns",
    "liability_driven_and_index_based_strategies",
    "overview_of_the_global_investment_performance_standards",
    "portfolio_performance_evaluation",
    "principles_of_asset_allocation",
    "currency_management_an_introduction",
    "portfolio_management_for_institutional_investors",
    "active_equity_investing_portfolio_construction",
    "application_of_code_and_standards_l3",
    "asset_allocation_to_alternative_investments",
    "trade_strategy_and_execution",
]

# Review hours on the misses flagged so far (eoc-misses, 20 December), then
# the weak readings whose misses are not flagged yet. Each says what to
# rework and asks the one question Brandon wants answered for every miss:
# did I not know it, or did the question's format trip me?
FIX = [
    ("portfolio_performance_evaluation",
     "FIX: Performance evaluation - attribution math, BHB vs Brinson-Fachler (EOC 10, 11)"),
    ("overview_of_the_global_investment_performance_standards",
     "FIX: GIPS - TWR, MWR, Modified Dietz, large cash flows (EOC 8, 9, 10)"),
    ("liability_driven_and_index_based_strategies",
     "FIX: LDI - immunization rules, single vs multiple liabilities (EOC 13, 18, 24)"),
    ("capital_market_expectations_part_2_forecasting_asset_class_returns",
     "FIX: CME pt 2 - Singer-Terhaar partial vs full integration, Grinold-Kroner (EOC 12-14, 19)"),
    ("investment_manager_selection",
     "FIX: Manager selection - fee structures and style analysis, as written answers (EOC 32-36)"),
    ("capital_market_expectations_part_2_forecasting_asset_class_returns",
     "FIX: CME pt 2 - EM country risk, real estate, FX and flows (EOC 4-5, 9-11, 21-27)"),
    ("liability_driven_and_index_based_strategies",
     "FIX: LDI - structural risk, convexity, barbell vs bullet (EOC 2, 14, 20)"),
    ("investment_manager_selection",
     "FIX: Manager selection - due diligence, SMA vs pooled, as written answers (EOC 2, 6, 7, 25, 30)"),
]
FIX_LATER = [r for r in PRIORITY[5:]]

# Audio: Brandon's own episodes, numbered by curriculum position (see
# add_listen_legs.py). The hardest six play twice.
EPISODES = {
    1: "capital_market_expectations_part_1_framework_and_macro_considerations",
    2: "capital_market_expectations_part_2_forecasting_asset_class_returns",
    3: "overview_of_asset_allocation",
    4: "principles_of_asset_allocation",
    5: "asset_allocation_with_real_world_constraints",
    6: "overview_of_equity_portfolio_management",
    7: "overview_of_fixed_income_portfolio_management",
    8: "asset_allocation_to_alternative_investments",
    9: "an_overview_of_private_wealth_management",
    10: "portfolio_management_for_institutional_investors",
    11: "trading_costs_and_electronic_markets",
    13: "portfolio_performance_evaluation",
    14: "investment_manager_selection",
    15: "overview_of_the_global_investment_performance_standards",
    16: "options_strategies",
    17: "swaps_forwards_and_futures_strategies",
    18: "currency_management_an_introduction",
    19: "code_and_standards",
    29: "index_based_equity_strategies",
    30: "active_equity_investing_strategies",
    31: "active_equity_investing_portfolio_construction",
    32: "liability_driven_and_index_based_strategies",
    33: "yield_curve_strategies",
    34: "fixed_income_active_management_credit_strategies",
    35: "trade_strategy_and_execution",
}
AUDIO_ORDER = [2, 32, 14, 15, 13, 4, 18, 31, 35, 19, 1, 3, 5, 6, 7, 8, 9, 10, 11, 16, 17, 29, 30, 33, 34]
AUDIO_AGAIN = [2, 32, 14, 15, 13, 4]

# Desk-day shapes. CASE is a two-hour written session (one short case on a
# workday: with Dec 28-31 back at work, early January's desk hours carry the
# written cases the long days no longer can); BOOK is a two-hour review sweep. Written work first until the
# cases run out, CFA Institute's bank heaviest in the run-in.
def phase(date):
    if date <= "2027-01-10":
        return "A"
    if date <= "2027-01-31":
        return "B"
    return "C"


BIG = {
    "A": (["CASE", "EOC", "FIX", "CASE"], ["CFAI", "CASE", "CFAI"]),
    "B": (["CASE", "CASE", "CASE"], ["CASE", "CFAI", "EOC"]),
    "C": (["CASE", "CFAI", "CASE", "MM"], ["BOOK", "EOC", "EOC"]),
}
WEEKDAY = {
    "A": ["CASE", "FIX", "CASE", "EOC", "CASE"],
    "B": ["CFAI", "EOC", "CFAI", "MM", "EOC"],
    "C": ["CFAI", "MM", "CFAI", "EOC", "CFAI"],
}
FALLBACK = ["CASE", "CFAI", "EOC", "MM", "FIX", "BOOK"]

NOTE_WORKDAY = "Train: audio out, Meldrum video back (flashcards on Ethics days), no questions. Desk hour: written or calculation work."
NOTE_BIG = "Grade every written answer against the key, and tag each miss: knowledge gap or format trap."
NOTE_MOCK = "Sit it under exam timing. After lunch, mark it and tag each miss: knowledge gap or format trap."
NOTE_MOCK_LATER = "Sit it under exam timing. Meldrum grades it within about a week; the review is on the plan then."
NOTE_REVIEW = "This afternoon: the graded practice exam. " + NOTE_BIG
NOTE_EXTRA = "Day off work for study. " + NOTE_BIG
NOTE_EVE = "Exam tomorrow: one light hour, audio and Ethics cards on the train, then rest."


def load():
    sched = json.load(open(PATH))
    master = json.load(open(os.path.join(RES, "los_master.json")))
    banks = json.load(open(os.path.join(RES, "external_banks.json")))
    bank = json.load(open(os.path.join(RES, "question_bank.json")))
    return sched, master, banks, bank


def hhmm(minutes):
    return f"{minutes // 60:02d}:{minutes % 60:02d}"


def mins(text):
    h, m = text.split(":")
    return int(h) * 60 + int(m)


def main(cfai_cut=0, final=True):
    """Build the plan. `cfai_cut` hours come off CFA Institute's bank, from
    the strongest readings first (each keeps at least an hour), when the
    desk time cannot hold it all; `final` prints the report and writes."""
    write = "--write" in sys.argv and final
    played.clear()
    sched, master, banks, bank = load()

    names, book_of, order = {}, {}, []
    area_book = {}
    for i, area in enumerate(master["areas"]):
        for r in area["readings"]:
            names[r["id"]] = r["name"]
            order.append(r["id"])
    for d in sched["days"]:
        for b in d["blocks"]:
            if b.get("reading_id") and b.get("book"):
                book_of[b["reading_id"]] = b["book"]
    short = short_names()
    rank = {rid: i for i, rid in enumerate(PRIORITY + [r for r in order if r not in PRIORITY])}

    # ---- cases --------------------------------------------------------------
    cases = {}
    for topic in bank["topics"]:
        for c in topic["cases"]:
            mc = sum(q["type"] == "mc" for q in c["questions"])
            es = sum(q["type"] == "essay" for q in c["questions"])
            prim = collections.Counter(q["primary_reading_ids"][0] for q in c["questions"]
                                       if q.get("primary_reading_ids"))
            cases[c["id"]] = {"id": c["id"], "title": c["title"], "mc": mc, "essays": es,
                              "minutes": mc * CASE_MC_MIN + es * ESSAY_MIN,
                              "reading": prim.most_common(1)[0][0]}
    # Only days before START: a rerun must not read its own output.
    old_first = {}
    missed = []
    for d in (d for d in sched["days"] if d["date"] < START):
        for b in d["blocks"]:
            ids = ([b["case_id"]] if b.get("case_id") else []) + b.get("also_case_ids", [])
            for cid in ids:
                old_first.setdefault(cid, d["date"])
                if START > d["date"] >= "2026-12-06" and cid not in missed:
                    missed.append(cid)
    rest = sorted((c for c in cases if c not in missed),
                  key=lambda c: (rank[cases[c]["reading"]], list(cases).index(c)))
    case_queue = missed + rest
    sessions = pack_sessions(case_queue, cases)

    # ---- question-bank hours ------------------------------------------------
    eoc_counts = banks["end_of_chapter"]["by_reading"]
    bundled = {r for group in EOC_BUNDLES for r in group}
    eoc_units = []
    for rid in order:
        if rid in EOC_DONE or rid in bundled or not eoc_counts.get(rid):
            continue
        hours = max(1, round(eoc_counts[rid] * EOC_MIN / 60))
        eoc_units.append(([rid], hours))
    eoc_units += [(group, 1) for group in EOC_BUNDLES]
    eoc_queue = round_robin(eoc_units, rank)

    cfai_counts = dict(banks["cfa_institute"]["by_reading"])
    for rid, extra in CFAI_EXTRA.items():
        cfai_counts[rid] = cfai_counts.get(rid, 0) + extra
    cbundled = {r for group in CFAI_BUNDLES for r in group}
    cfai_units = []
    for rid in order:
        if rid in cbundled or not cfai_counts.get(rid):
            continue
        cfai_units.append(([rid], max(1, round(cfai_counts[rid] / CFAI_PER_HOUR))))
    cfai_units += [(group, 1) for group in CFAI_BUNDLES]
    # Ethics keeps three hours: it carries 10-15% of the paper and CFA
    # Institute's Ethics set is the best practice for it.
    floor = {"code_and_standards": 3}
    for _ in range(cfai_cut):
        # Down to an hour a reading first; only then does the strongest
        # reading's last hour go.
        pool = [i for i, u in enumerate(cfai_units) if u[1] > floor.get(u[0][0], 1)] or \
               [i for i, u in enumerate(cfai_units) if u[1] > floor.get(u[0][0], 0)]
        i = max(pool, key=lambda i: rank[cfai_units[i][0][0]])
        cfai_units[i] = (cfai_units[i][0], cfai_units[i][1] - 1)
    cfai_units = [u for u in cfai_units if u[1]]
    cfai_queue = round_robin(cfai_units, rank)

    fix_queue = list(FIX) + [
        (rid, f"FIX: {short[rid]} - rework this reading's misses, tag knowledge gap or format trap")
        for rid in FIX_LATER]
    mm_queue = list(MELDRUM)
    book_queue = [1, 6, 3, 4, 2, 5]
    audio_queue = AUDIO_ORDER + AUDIO_AGAIN

    def label_for(prefix, rids):
        b = book_of.get(rids[0])
        if len(rids) == 1:
            return f"{prefix}: B{b} {names[rids[0]]}"
        if len({book_of.get(r) for r in rids}) > 1:
            return f"{prefix}: " + " + ".join(short[r] for r in rids)
        return f"{prefix}: B{b} " + " + ".join(short[r] for r in rids)

    def q_block(source, prefix, rids):
        blk = {"label": label_for(prefix, rids), "minutes": 60, "kind": "questions",
               "book": book_of.get(rids[0]), "reading_id": rids[0], "question_source": source}
        if len(rids) > 1:
            blk["also_covers"] = rids[1:]
        if len({book_of.get(r) for r in rids}) > 1:
            blk.pop("book")
        return blk

    def take(queue, used, key=lambda x: x):
        for i, item in enumerate(queue):
            if key(item) not in used:
                return queue.pop(i)
        return None

    def make(kind, used, size=120, date=""):
        """One block of `kind`, or None when its queue is empty."""
        if kind == "CASE":
            pick = [x for x in sessions if sum(cases[c]["minutes"] for c in x) <= size]
            # Near the end, a reading with several sessions left goes first,
            # so two of its cases never meet on the last day.
            left = collections.Counter(cases[x[0]]["reading"] for x in sessions)
            late = len(sessions) <= 6
            pick = sorted(pick, key=lambda x: (cases[x[0]]["reading"] in used,
                                               -left[cases[x[0]]["reading"]] if late else 0))
            if not pick and size <= 60:
                # A workday hour: one short case out of a two-case session,
                # its partner left as a session of its own.
                for i, x in enumerate(sessions):
                    one = [c for c in x if cases[c]["minutes"] <= size and cases[c]["essays"]]
                    if len(x) > 1 and one:
                        sessions[i] = tuple(c for c in x if c != one[0])
                        sessions.insert(i, (one[0],))
                        pick = [(one[0],)]
                        break
            if not pick:
                return None
            chosen = pick[0]
            sessions.remove(chosen)
            rids = []
            for c in chosen:
                if cases[c]["reading"] not in rids:
                    rids.append(cases[c]["reading"])
            blk = {"label": label_for("App Case", rids), "minutes": size, "kind": "questions",
                   "book": book_of.get(rids[0]), "reading_id": rids[0], "question_source": "app",
                   "case_id": chosen[0]}
            if len(rids) > 1:
                blk["also_covers"] = rids[1:]
                if len({book_of.get(r) for r in rids}) > 1:
                    blk.pop("book")
            if len(chosen) > 1:
                blk["also_case_ids"] = list(chosen[1:])
            return blk
        if kind == "EOC":
            unit = take(eoc_queue, used, key=lambda u: u[0])
            return unit and q_block("eoc", "EOC", unit)
        if kind == "CFAI":
            unit = take(cfai_queue, used, key=lambda u: u[0])
            return unit and q_block("cfai", "CFAI Q", unit)
        if kind == "MM":
            rid = take(mm_queue, used)
            return rid and q_block("mm", "MM Q", [rid])
        if kind == "FIX":
            item = take(fix_queue, used, key=lambda f: f[0])
            if not item:
                return None
            rid, label = item
            return {"label": label, "minutes": 60, "kind": "review",
                    "book": book_of.get(rid), "reading_id": rid}
        if kind == "BOOK":
            if not book_queue:
                return None
            b = book_queue.pop(0)
            return {"label": f"REVIEW: Book {b} sweep - formulas, your misses, written-answer templates",
                    "minutes": 120, "kind": "review", "book": b}
        raise ValueError(kind)

    def fill(kind, used, size, date):
        tries = [kind] + [k for k in FALLBACK if k != kind]
        for k in tries:
            blk = make(k, used, size if k in ("CASE", "BOOK") else 60, date)
            if blk:
                if k not in ("CASE", "BOOK") and size > 60:
                    # A two-hour slot that fell back: two one-hour blocks.
                    second = make(k, used | {blk.get("reading_id")}, 60, date) or \
                        make("FIX", used | {blk.get("reading_id")}, 60, date)
                    return [blk] + ([second] if second else [])
                return [blk]
        return [{"label": "REVIEW: weakest reading - rework misses as written answers",
                 "minutes": size, "kind": "review"}]

    def desk_day(date, slots_am, slots_pm, size_case=120):
        blocks, used = [], set()
        for part, start in ((slots_am, 6 * 60), (slots_pm, 13 * 60)):
            clock = start
            for kind in part:
                size = size_case if kind in ("CASE", "BOOK") else 60
                for blk in fill(kind, used, size, date):
                    extra = None
                    if blk.get("case_id") and size == 120:
                        need = sum(cases[c]["minutes"] for c in
                                   [blk["case_id"]] + blk.get("also_case_ids", []))
                        if need <= 90:
                            # One long case: 90 minutes, then half an hour
                            # reworking its misses while the vignette is fresh.
                            blk["minutes"] = 90
                            extra = {"label": "REVIEW: rework this case's misses as written answers",
                                     "minutes": 30, "kind": "review"}
                    for b in [blk] + ([extra] if extra else []):
                        b["start"] = hhmm(clock)
                        clock += b["minutes"]
                        used.add(b.get("reading_id"))
                        blocks.append(b)
        return blocks

    # ---- days already lived ------------------------------------------------
    # `--from DATE` re-plans from DATE and keeps every day before it. What
    # those kept days (from START on) already hold leaves the queues, so a
    # rerun never schedules the same case, hour or episode twice.
    since = sys.argv[sys.argv.index("--from") + 1] if "--from" in sys.argv else START
    for d in sched["days"]:
        if not START <= d["date"] < since:
            continue
        for b in d["blocks"]:
            ids = ([b["case_id"]] if b.get("case_id") else []) + b.get("also_case_ids", [])
            if ids:
                sessions[:] = [x for x in sessions if not set(x) & set(ids)]
            rids = [b.get("reading_id")] + b.get("also_covers", [])
            for queue, source in ((eoc_queue, "eoc"), (cfai_queue, "cfai")):
                if b.get("question_source") == source and rids in queue:
                    queue.remove(rids)
            if b.get("question_source") == "mm" and b.get("reading_id") in mm_queue:
                mm_queue.remove(b["reading_id"])
            fix_queue[:] = [f for f in fix_queue if f[1] != b["label"]]
            if b["label"].startswith("REVIEW: Book ") and b.get("book") in book_queue:
                book_queue.remove(b["book"])
            if b.get("audio_episode") in audio_queue:
                audio_queue.remove(b["audio_episode"])
                played.append(b["audio_episode"])

    # ---- build the days -----------------------------------------------------
    keep = [d for d in sched["days"] if d["date"] < since]
    exam_day = next(d for d in sched["days"] if d["date"] == EXAM)
    def is_long(key):
        d = dt.date.fromisoformat(key)
        return ((d.weekday() >= 5 or key in HOLIDAYS or key in EXTRA_DAYS_OFF)
                and key not in SHORT_DAYS and key not in OFF and key != EVE)

    reviews = {}
    for date in sorted(GRADED_LATER):
        d = dt.date.fromisoformat(date) + dt.timedelta(days=REVIEW_AFTER_DAYS)
        while not (is_long(d.isoformat()) and d.isoformat() not in MOCKS
                   and d.isoformat() not in reviews):
            d += dt.timedelta(days=1)
        reviews[d.isoformat()] = MOCKS[date]

    new_days = []
    day = dt.date.fromisoformat(since)
    end = dt.date.fromisoformat(EXAM)
    while day < end:
        key = day.isoformat()
        weekend = day.weekday() >= 5
        big = (weekend or key in HOLIDAYS or key in EXTRA_DAYS_OFF) and key not in SHORT_DAYS
        p = phase(key)
        note = None
        if key in OFF:
            blocks = []
        elif key in MOCKS:
            name = MOCKS[key]
            blocks = [{"start": "06:00", "label": f"MOCK: {name}", "minutes": 360, "kind": "mock"}]
            if key in GRADED_LATER:
                # Nothing heavy after six hours of paper: a formula sweep and
                # an hour on known misses, no fresh writing.
                blocks += desk_day(key, [], ["BOOK", "CFAI", "FIX"])
                note = NOTE_MOCK_LATER
            else:
                blocks.append({"start": "13:00", "label": f"REVIEW: {name} - mark it, tag each miss knowledge gap or format trap",
                               "minutes": 240, "kind": "review"})
                note = NOTE_MOCK
        elif key in reviews:
            name = reviews[key]
            blocks = desk_day(key, BIG[p][0], [])
            blocks.append({"start": "13:00", "label": f"REVIEW: {name} (graded) - tag each miss knowledge gap or format trap",
                           "minutes": 240, "kind": "review"})
            note = NOTE_REVIEW
        elif key in SHORT_DAYS:
            start, length = SHORT_DAYS[key]
            used = set()
            blocks = []
            clock = mins(start)
            for kind in ("CASE", "CFAI"):
                for blk in fill(kind, used, 90 if kind == "CASE" else 60, key):
                    blk["start"] = hhmm(clock)
                    clock += blk["minutes"]
                    used.add(blk.get("reading_id"))
                    blocks.append(blk)
            note = NOTE_BIG
        elif big:
            am, pm = BIG[p]
            blocks = desk_day(key, am, pm)
            note = NOTE_EXTRA if key in EXTRA_DAYS_OFF else NOTE_BIG
        else:
            kind = WEEKDAY[p][day.weekday()]
            if key == EVE:
                blocks = [{"start": "06:00", "label": "REVIEW: Ethics and the formula sheet, then your miss log's knowledge gaps",
                           "minutes": 60, "kind": "review", "book": 5, "reading_id": "code_and_standards"}]
            else:
                blocks = desk_day(key, [kind], [], size_case=60)
            desk_reading = blocks[0].get("reading_id") or PRIORITY[0]
            ep = audio_queue.pop(0) if audio_queue else AUDIO_ORDER[0]
            again = " (again)" if ep in played else ""
            played.append(ep)
            blocks.append({"start": "07:30",
                           "label": f"Commute out: Audio {ep}{again} - {names[EPISODES[ep]]}",
                           "minutes": 30, "kind": "listen", "book": book_of.get(EPISODES[ep]),
                           "reading_id": EPISODES[ep], "commute": True, "audio_episode": ep})
            # The ride home (21 December 2026, Brandon: nothing that is not
            # worth the slot). Every deck outside Ethics is a third formula
            # and worked-number cards, which is mental arithmetic on a train,
            # so the leg is Meldrum's video on what the desk hour just worked.
            # Ethics is recall, and its cards are the right tool.
            if book_of.get(desk_reading) == 5:
                blocks.append({"start": "18:30",
                               "label": f"Commute back: App flashcards - {short[desk_reading]}",
                               "minutes": 30, "kind": "review", "book": 5,
                               "reading_id": desk_reading, "commute": True})
            else:
                blocks.append({"start": "18:30",
                               "label": f"Commute back: Meldrum video - {short[desk_reading]}, the parts you just missed",
                               "minutes": 30, "kind": "video", "book": book_of.get(desk_reading),
                               "reading_id": desk_reading, "commute": True})
            note = NOTE_EVE if key == EVE else NOTE_WORKDAY
        for b in blocks:
            if b.get("book") is None:
                b.pop("book", None)
        blocks = [order_keys(b) for b in blocks]
        hours = round(sum(b["minutes"] for b in blocks) / 60, 4)
        new_days.append({"date": key, "hours": hours, "note": note, "blocks": blocks})
        day += dt.timedelta(days=1)

    days = keep + new_days + [exam_day]
    total = round(sum(d["hours"] for d in days), 2)
    sched["days"] = days
    sched["total_planned_hours"] = total

    if not final:
        return len(cfai_queue) + len(eoc_queue) + len(mm_queue)
    print("CFAI hours cut to fit:", cfai_cut)
    report(new_days, cases, [c for x in sessions for c in x], eoc_queue, cfai_queue, mm_queue, fix_queue, total)
    if write:
        with open(PATH, "w") as f:
            json.dump(sched, f, indent=2, ensure_ascii=False)
            f.write("\n")
        print("wrote", PATH)


played = []


def pack_sessions(queue, cases, size=120):
    """Two-hour written sessions: each long case (over an hour) with the
    longest short case that still fits, then the short ones in pairs.
    Sessions keep the queue's order (missed cases first, weakest next)."""
    pos = {c: i for i, c in enumerate(queue)}
    m = lambda c: cases[c]["minutes"]
    long_ = [c for c in queue if m(c) > 60]
    short = [c for c in queue if m(c) <= 60]
    out = []
    for c in long_:
        fits = [s for s in short if m(c) + m(s) <= size]
        if fits:
            s = max(fits, key=lambda s: (m(s), -pos[s]))
            short.remove(s)
            out.append((c, s) if pos[c] < pos[s] else (s, c))
        else:
            out.append((c,))
    while short:
        c = short.pop(0)
        fits = [s for s in short if m(c) + m(s) <= size]
        if fits:
            s = max(fits, key=lambda s: (m(s), -pos[s]))
            short.remove(s)
            out.append((c, s))
        else:
            out.append((c,))
    # The block is named for its first case, which has to be an essay case
    # (one case in the bank is multiple choice only).
    out = [tuple(sorted(x, key=lambda c: (cases[c]["essays"] == 0, pos[c]))) for x in out]
    return sorted(out, key=lambda x: min(pos[c] for c in x))


def round_robin(units, rank):
    """Spread a reading's hours evenly through the run: its k-th of n hours
    sits at (k + 0.5) / n of the way along, weakest reading first on ties."""
    slots = [((k + 0.5) / n, rank[rids[0]], rids) for rids, n in units for k in range(n)]
    return [rids for _, _, rids in sorted(slots, key=lambda x: (x[0], x[1]))]


KEY_ORDER = ["start", "label", "minutes", "kind", "book", "reading_id", "also_covers",
             "question_source", "case_id", "also_case_ids", "case_mc_ids", "commute", "audio_episode"]


def order_keys(b):
    return {k: b[k] for k in KEY_ORDER if k in b}


def short_names():
    """The app's own short reading names (StudyDisplay.readingTitleNames)."""
    import re
    src = open(os.path.join(ROOT, "CFAL3", "Utilities", "StudyDisplay.swift")).read()
    body = src.split("static let readingTitleNames", 1)[1].split("= [", 1)[1].split("\n    ]", 1)[0]
    return dict(re.findall(r'"([a-z0-9_]+)": "([^"]+)"', body))


def report(days, cases, case_queue, eoc_queue, cfai_queue, mm_queue, fix_queue, total):
    cat = collections.Counter()
    for d in days:
        for b in d["blocks"]:
            h = b["minutes"] / 60
            if b.get("commute"):
                cat["commute " + b["kind"]] += h
            elif b["kind"] == "mock":
                cat["mock"] += h
            elif b["kind"] == "review" and b["label"].startswith("REVIEW: ") and "Practice Exam" in b["label"]:
                cat["mock review"] += h
            elif b["kind"] == "review":
                cat["review " + b["label"].split(":")[0]] += h
            else:
                cat[b["question_source"]] += h
    for k, v in sorted(cat.items()):
        print(f"{k:22s} {v:6.1f} h")
    desk = sum(v for k, v in cat.items() if not k.startswith("commute"))
    print(f"desk {desk:.1f} h, commute {sum(v for k, v in cat.items() if k.startswith('commute')):.1f} h, plan total {total}")
    sat = [c for d in days for b in d["blocks"]
           for c in ([b["case_id"]] if b.get("case_id") else []) + b.get("also_case_ids", [])]
    print("cases sat", len(sat), "unique", len(set(sat)), "left", case_queue)
    print("left: eoc", eoc_queue, "cfai", cfai_queue, "mm", mm_queue, "fix", len(fix_queue))
    last = {}
    for d in days:
        for b in d["blocks"]:
            if b.get("case_id"):
                last["case"] = d["date"]
    print("last case", last)
    if "-v" in sys.argv:
        for d in days:
            for b in d["blocks"]:
                if b.get("case_id"):
                    ids = [b["case_id"]] + b.get("also_case_ids", [])
                    print(" ", d["date"], b["minutes"], [cases[i]["minutes"] for i in ids])


if __name__ == "__main__":
    # Cases, EOC and Meldrum always fit in full; when the desk time is short
    # (24 December 2026: Dec 28-31 became workdays), CFA Institute's bank
    # gives way, strongest readings first.
    cut = 0
    while (left := main(cut, final=False)):
        cut += left
    main(cut)
