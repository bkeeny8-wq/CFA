#!/usr/bin/env python3
"""Switch the plan to one week at a time (Brandon, 30 December 2026).

Keeps every day through Sun Jan 3 2027. After that only the fixed dates stay:
the six practice exams, their reviews, his days off work and the exam. Every
other day keeps its available hours with no blocks ("not planned yet"), and
each Sunday plans the next Monday to Sunday. Everything removed goes to a
backlog he pulls from, sized at a realistic pace that includes marking:

  essay      12 min to write + 6 to mark against the key and rewrite misses
  question   2 min + 4 min per miss, at about 40% misses = 3.6 min
             (CFA Institute, end-of-chapter, Meldrum, case multiple choice)

The full plan as it stood is saved to calendar/full_plan_2026-12-30.json.
Writes the plan, the backlog (Markdown) and prints a summary.
"""
import collections
import datetime as dt
import json
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(__file__))
import rebuild_written_plan as plan  # noqa: E402

KEEP_THROUGH = "2027-01-03"
PLANNING = ("2027-01-03", "16:00")   # this slot becomes the first planning hour
BACKUP = os.path.join(plan.ROOT, "calendar", "full_plan_2026-12-30.json")
BACKLOG = os.path.join(plan.ROOT, "calendar", "backlog.md")

ESSAY_MIN = 12 + 6
QUESTION_MIN = 3.6
CFAI_DONE_PER_HOUR = 17      # what an hour holds at 3.6 min a question

# Dec 31: the LOS each learning block covers, and a 15-minute written answer
# at the end of each (by the LOS ranking, 30 December).
DEC_31 = {
    "06:00": "LEARN: CME pt 2 - LOS e, b, c: real estate, EM country risk, equity (Grinold-Kroner, Singer-Terhaar)",
    "09:00": "LEARN: Currency - LOS f, h: FX swaps and rolling a hedge, roll yield, cross and minimum-variance hedges",
    "11:00": "LEARN: LDI - LOS a: single-liability immunization rules",
    "13:00": "LEARN: LDI - LOS c: strategies across rate scenarios, convexity, barbell vs bullet",
    "14:30": "LEARN: Performance evaluation - LOS e, f: Brinson-Fachler vs BHB, fixed-income attribution",
}
DEC_31_TAIL = " - concept, worked example by hand, Meldrum questions on it, then one 15-min written answer"
NOTE_DEC_31 = ("Day off work. Four hard topics, one concept at a time: learn it, work it by hand, a few Meldrum "
               "questions on it, then a 15-minute written answer, marked against the key.")
NOTE_OPEN = "Not planned yet: Sunday's weekly plan fills this day from the backlog."
NOTE_OPEN_OFF = "Day off work for study. " + NOTE_OPEN
NOTE_OPEN_WORK = "Workday: 1 h at the desk and the commute. " + NOTE_OPEN

# Concepts to learn, weakest first: from his end-of-chapter misses (20
# December) and the weakest calculation LOS (19 December). Hours include a
# worked example and a written answer. Dec 31 covers the first four groups.
CONCEPTS = [
    ("CME pt 2", "e, b, c", "real estate, EM country risk, Grinold-Kroner and Singer-Terhaar (partial vs full integration)", 3, "Dec 31"),
    ("Currency", "f, h", "FX swaps and rolling a hedge, roll yield, cross and minimum-variance hedges, trade direction from the quote", 2, "Dec 31"),
    ("LDI", "a, c", "immunization rules, convexity, barbell vs bullet, structural risk", 2.5, "Dec 31"),
    ("Performance evaluation", "e, f", "Brinson-Fachler vs BHB allocation, selection, interaction; fixed-income attribution", 2.5, "Dec 31"),
    ("GIPS", "c", "TWR, MWR, Modified Dietz, large external cash flows, composite returns", 2, ""),
    ("Manager selection", "h, i, j", "fee structures (AUM vs performance fees, incentive fees and volatility), style analysis RBSA vs HBSA, due diligence", 2, ""),
    ("Principles of asset allocation", "g", "surplus optimization and the liability-relative calculations", 1.5, ""),
    ("CME pt 2", "a", "the forecasting calculations behind the LOS a misses", 1.5, ""),
    ("Options", "a", "option strategy payoffs and break-evens", 1, ""),
    ("Perf eval / Manager selection", "-", "attribution vs appraisal, factor tilts from sensitivities", 1, ""),
]


def main():
    sched = json.load(open(plan.PATH))
    if os.path.exists(BACKUP):
        sys.exit("already applied: the full plan is saved in " + BACKUP)
    shutil.copyfile(plan.PATH, BACKUP)

    master = json.load(open(os.path.join(plan.RES, "los_master.json")))
    names = {r["id"]: r["name"] for a in master["areas"] for r in a["readings"]}
    banks = json.load(open(os.path.join(plan.RES, "external_banks.json")))
    qbank = json.load(open(os.path.join(plan.RES, "question_bank.json")))
    cases = {c["id"]: c for t in qbank["topics"] for c in t["cases"]}
    short = plan.short_names()
    rank = {rid: i for i, rid in enumerate(plan.PRIORITY)}
    def rk(rid):
        return rank.get(rid, 99)

    removed = []
    for d in sched["days"]:
        date = d["date"]
        if date == "2026-12-31":
            for b in d["blocks"]:
                b["label"] = DEC_31[b["start"]] + DEC_31_TAIL
            d["note"] = NOTE_DEC_31
        if date == PLANNING[0]:
            for i, b in enumerate(d["blocks"]):
                if b["start"] == PLANNING[1]:
                    removed.append((date, b))
                    d["blocks"][i] = {"start": PLANNING[1],
                                      "label": "PLAN: evaluate this week (scores, misses, what took longer), then plan Jan 4-10 from the backlog",
                                      "minutes": 60, "kind": "review"}
        if not (KEEP_THROUGH < date < plan.EXAM):
            continue
        keep = [b for b in d["blocks"] if b["kind"] == "mock"
                or (b["kind"] == "review" and "Practice Exam" in b["label"])]
        removed += [(date, b) for b in d["blocks"] if b not in keep]
        weekday = dt.date.fromisoformat(date).weekday()
        if keep:
            note = d["note"]
        elif date in plan.EXTRA_DAYS_OFF:
            note = NOTE_OPEN_OFF
        elif d["hours"] >= 10 or (weekday >= 5 and d["hours"] > 0):
            note = NOTE_OPEN
        elif d["hours"] > 0:
            note = NOTE_OPEN_WORK
        else:
            note = d["note"]
        if weekday == 6 and d["hours"] > 0:
            # Each Sunday plans the next week. On a paper's review day it is
            # the last hour; otherwise the day is open and the hour is noted.
            note = (note or "") + " Last hour: evaluate the week and plan Monday to Sunday."
        d["blocks"] = keep
        d["note"] = note

    sched["total_planned_hours"] = round(sum(d["hours"] for d in sched["days"]), 2)
    with open(plan.PATH, "w") as f:
        json.dump(sched, f, indent=2, ensure_ascii=False)
        f.write("\n")

    # ---- backlog ---------------------------------------------------------
    case_rows, eoc_rows, cfai_h, mm_rows, fix_rows, sweep_rows = [], [], collections.Counter(), [], [], []
    for date, b in removed:
        src = b.get("question_source")
        if b.get("case_id"):
            for cid in [b["case_id"]] + b.get("also_case_ids", []):
                c = cases[cid]
                es = sum(q["type"] == "essay" for q in c["questions"])
                mc = sum(q["type"] == "mc" for q in c["questions"])
                rid = collections.Counter(q["primary_reading_ids"][0] for q in c["questions"]
                                          if q.get("primary_reading_ids")).most_common(1)[0][0]
                case_rows.append((rk(rid), short.get(rid, rid), c["title"], es, mc,
                                  es * ESSAY_MIN + mc * QUESTION_MIN, date))
        elif src == "eoc":
            rids = [b["reading_id"]] + b.get("also_covers", [])
            if any(" + ".join(short.get(r, r) for r in rids) == row[1] for row in eoc_rows):
                continue   # a reading's second hour: its problems are already listed
            n = sum(banks["end_of_chapter"]["by_reading"].get(r, 0) for r in rids)
            eoc_rows.append((rk(rids[0]), " + ".join(short.get(r, r) for r in rids), n, n * QUESTION_MIN, date))
        elif src == "cfai":
            rids = tuple([b["reading_id"]] + b.get("also_covers", []))
            cfai_h[rids] += b["minutes"] / 60
        elif src == "mm":
            mm_rows.append((rk(b["reading_id"]), short.get(b["reading_id"], b["reading_id"]), date))
        elif b["label"].startswith("FIX:"):
            fix_rows.append((rk(b.get("reading_id", "")), b["label"][5:], date))
        elif b["label"].startswith("REVIEW: Book"):
            sweep_rows.append((b["label"][8:], date))

    cfai_counts = dict(banks["cfa_institute"]["by_reading"])
    for rid, extra in plan.CFAI_EXTRA.items():
        cfai_counts[rid] = cfai_counts.get(rid, 0) + extra
    done_cfai = collections.Counter()
    for d in sched["days"]:
        if d["date"] <= KEEP_THROUGH and d["date"] >= "2026-12-21":
            for b in d["blocks"]:
                if b.get("question_source") == "cfai":
                    done_cfai[b["reading_id"]] += CFAI_DONE_PER_HOUR
    cfai_rows = []
    for rid, n in cfai_counts.items():
        left = max(0, n - done_cfai[rid])
        if left:
            cfai_rows.append((rk(rid), short.get(rid, names.get(rid, rid)), left, left * QUESTION_MIN))

    out = ["# CFA L3 backlog, from 4 January 2027", "",
           "Pull from this each Sunday to plan the next Monday to Sunday. Written work and the weakest readings come first. "
           "Times include marking: an essay is 12 minutes to write plus 6 to mark against the key and rewrite what missed, "
           "and a question is 2 minutes plus 4 per miss, about 3.6 minutes at 40% misses. Those marking minutes are estimates, "
           "so replace them with your own times after the first week.", ""]

    days = [d for d in sched["days"] if KEEP_THROUGH < d["date"] < plan.EXAM]
    out += ["## Time available, week by week", "",
            "| Week | Desk hours open | Commute hours | Fixed |", "|---|---|---|---|"]
    week = collections.OrderedDict()
    for d in days:
        monday = dt.date.fromisoformat(d["date"]) - dt.timedelta(days=dt.date.fromisoformat(d["date"]).weekday())
        w = week.setdefault(monday, {"desk": 0.0, "commute": 0.0, "fixed": []})
        fixed = sum(b["minutes"] for b in d["blocks"]) / 60
        commute = 1.0 if d["hours"] == 2 else 0   # a workday: 1 h desk, 1 h on the train
        w["desk"] += max(0, d["hours"] - commute - fixed)
        w["commute"] += commute
        for b in d["blocks"]:
            w["fixed"].append(f'{dt.date.fromisoformat(d["date"]).strftime("%a %b %-d")}: {b["label"].split(" - ")[0].replace("MOCK: ", "")}')
    for monday, w in week.items():
        sunday = monday + dt.timedelta(days=6)
        out.append(f'| {monday.strftime("%b %-d")}-{sunday.strftime("%b %-d")} | {w["desk"]:.1f} | {w["commute"]:.0f} | '
                   + ("; ".join(w["fixed"]) or "-") + " |")
    total_desk = sum(w["desk"] for w in week.values())
    out += ["", f"Open desk time from Jan 4 to Feb 19: **{total_desk:.0f} h**. Sundays keep their last hour for planning.", ""]

    def section(title, head, rows):
        out.extend([f"## {title}", "", head[0], head[1]] + rows + [""])

    case_rows.sort()
    section(f"1. Written cases ({len(case_rows)} cases, {sum(r[5] for r in case_rows) / 60:.0f} h)",
            ("| Reading | Case | Essays | MC | Time | Was on |", "|---|---|---|---|---|---|"),
            [f"| {r[1]} | {r[2]} | {r[3]} | {r[4]} | {r[5] / 60:.1f} h | {r[6]} |" for r in case_rows])
    section(f"2. Concepts to learn ({sum(c[3] for c in CONCEPTS if not c[4]):.0f} h after Dec 31)",
            ("| Topic | LOS | Concept | Time | Done |", "|---|---|---|---|---|"),
            [f"| {c[0]} | {c[1]} | {c[2]} | {c[3]} h | {c[4]} |" for c in CONCEPTS])
    eoc_rows.sort()
    section(f"3. End-of-chapter ({sum(r[2] for r in eoc_rows)} problems, {sum(r[3] for r in eoc_rows) / 60:.0f} h)",
            ("| Reading | Problems | Time | Was on |", "|---|---|---|---|"),
            [f"| {r[1]} | {r[2]} | {r[3] / 60:.1f} h | {r[4]} |" for r in eoc_rows])
    cfai_rows.sort()
    section(f"4. CFA Institute questions ({sum(r[2] for r in cfai_rows):,} left, {sum(r[3] for r in cfai_rows) / 60:.0f} h for all of them)",
            ("| Reading | Questions left (about) | Time |", "|---|---|---|"),
            [f"| {r[1]} | {r[2]} | {r[3] / 60:.1f} h |" for r in cfai_rows])
    mm_rows.sort()
    section("5. Meldrum question bank",
            ("| Reading | Was on |", "|---|---|"),
            [f"| {r[1]} | {r[2]} |" for r in mm_rows]
            + ["", "A 20-question quiz takes about 70 minutes with its misses reviewed (Dec 29: 1.5-2.4 min a question "
               "before review). The bank only shows counts by book, so check what is left per module there."])
    fix_rows.sort()
    section("6. Miss reviews and formula sweeps",
            ("| Item | Was on |", "|---|---|"),
            [f"| FIX: {r[1]} (1 h) | {r[2]} |" for r in fix_rows] + [f"| {r[0]} (2 h) | {r[1]} |" for r in sweep_rows])
    out += ["## Commute (review only)", "",
            "Audio out, Meldrum video back on the morning's desk reading; app flashcards only on Ethics days. "
            "Audio queue, weakest first: " + ", ".join(f"Audio {e}" for e in plan.AUDIO_ORDER[:12]) + ".", ""]
    need = sum(r[5] for r in case_rows) / 60 + sum(c[3] for c in CONCEPTS if not c[4]) + sum(r[3] for r in eoc_rows) / 60
    out += ["## How it adds up", "",
            f"Written cases, the concepts and end-of-chapter alone come to about {need:.0f} h against {total_desk:.0f} h open. "
            "CFA Institute and Meldrum questions fill what is left each week, weakest readings first. Not all of CFA Institute's "
            "bank will fit, so take one set per strong reading.", ""]
    with open(BACKLOG, "w") as f:
        f.write("\n".join(out))
    print("total", sched["total_planned_hours"], "open desk", round(total_desk, 1), "need", round(need, 1),
          "cases", len(case_rows), "eoc", len(eoc_rows), "cfai readings", len(cfai_rows), "mm", len(mm_rows))


if __name__ == "__main__":
    main()
