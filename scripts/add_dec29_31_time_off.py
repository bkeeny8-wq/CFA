#!/usr/bin/env python3
"""Put Brandon's unexpected time off at the end of December 2026 on the plan.

  Dec 29  off from 15:00 (four hours after the morning desk hour and the ride in)
  Dec 30  off all day
  Dec 31  off all day (confirmed 30 December): Meldrum questions, weakest first

Meldrum hours and written cases are pulled forward from January and February
where they fit, and every slot they leave becomes a CFA Institute hour on a
reading the 24 December cut left short. Dec 31 is four learning blocks on the
weakest readings, one to three hours each. Practice exam dates do not move.

Edits CFAL3/Resources/study_schedule.json in place; run once on the plan as
PR 30 left it. Dec 31 is kept in DEC_31 on its own: to make it a workday
again, restore the file from git and rerun with DEC_31_OFF = False.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import rebuild_written_plan as plan  # noqa: E402

DEC_31_OFF = True

CME2 = "capital_market_expectations_part_2_forecasting_asset_class_returns"
CURRENCY = "currency_management_an_introduction"
LDI = "liability_driven_and_index_based_strategies"
PERF = "portfolio_performance_evaluation"
MGR = "investment_manager_selection"
GIPS = "overview_of_the_global_investment_performance_standards"
CREDIT = "fixed_income_active_management_credit_strategies"

# Freed slot -> what takes it: a CFA Institute hour on a reading the 24
# December cut left short (Ethics 5 -> 3, options 2 -> 1), or a topic Dec 31
# could not hold once each topic got its real time.
REFILL = {
    ("2027-01-04", "06:00"): ("cfai", "code_and_standards"),  # was the CME 2 written case
    ("2027-01-14", "06:00"): ("eoc", CREDIT),        # was Meldrum CME 2; Dec 31's credit EOC
    ("2027-01-21", "06:00"): ("mm", MGR),            # was Meldrum LDI; Dec 31's manager selection
    ("2027-02-11", "11:00"): ("cfai", "options_strategies"),  # was Meldrum currency
}
# Meldrum GIPS stays on Jan 28: Dec 31 no longer has room for it.


def main():
    sched = json.load(open(plan.PATH))
    days = {d["date"]: d for d in sched["days"]}
    if not any(b.get("commute") for b in days["2026-12-30"]["blocks"]):
        sys.exit("already applied")

    master = json.load(open(os.path.join(plan.RES, "los_master.json")))
    names = {r["id"]: r["name"] for a in master["areas"] for r in a["readings"]}
    book_of = {b["reading_id"]: b["book"] for d in sched["days"] for b in d["blocks"]
               if b.get("reading_id") and b.get("book")}
    short = plan.short_names()

    def q(source, prefix, rid, minutes=60):
        return {"label": f"{prefix}: B{book_of[rid]} {names[rid]}", "minutes": minutes,
                "kind": "questions", "book": book_of[rid], "reading_id": rid,
                "question_source": source}

    def mm(rid, minutes=60):
        return q("mm", "MM Q", rid, minutes)

    def review(label, rid, minutes=60):
        # No reading_id: it sits beside the quiz or case on the same reading,
        # and a day never names one reading twice at the desk.
        return {"label": label, "minutes": minutes, "kind": "review", "book": book_of[rid]}

    def take(date, start):
        d = days[date]
        blk = next(b for b in d["blocks"] if b["start"] == start)
        return blk

    def lay(date, start_blocks, hours=None, note=None):
        d = days[date]
        d["blocks"] = [plan.order_keys(b) for b in start_blocks]
        d["hours"] = hours if hours is not None else round(sum(b["minutes"] for b in d["blocks"]) / 60, 4)
        if note is not None:
            d["note"] = note

    def timed(start, blocks):
        clock = plan.mins(start)
        out = []
        for b in blocks:
            if clock == 12 * 60:
                clock = 13 * 60
            b = dict(b, start=plan.hhmm(clock))
            assert not (clock < 12 * 60 < clock + b["minutes"]), b["label"]
            clock += b["minutes"]
            out.append(b)
        return out

    rework = {"label": "REVIEW: rework this case's misses as written answers", "minutes": 30, "kind": "review"}

    # The blocks that move, taken before their old days are refilled.
    perf_case = dict(take("2026-12-30", "06:00"))
    cme2_case = dict(take("2027-01-04", "06:00"))
    moved = {
        ("2027-01-14", "06:00"): "Dec 29",
        ("2027-01-21", "06:00"): "Dec 30",
        ("2027-02-11", "11:00"): "Dec 29",
    }
    for (date, start) in moved:
        assert take(date, start)["question_source"] == "mm", (date, start)

    # Dec 29: the morning as planned, then home from 15:00.
    morning = [b for b in days["2026-12-29"]["blocks"] if b["start"] in ("06:00", "07:30")]
    lay("2026-12-29", morning + timed("15:00", [
        mm(CURRENCY),
        review("REVIEW: Currency - rework the Meldrum misses, tag knowledge gap or format trap", CURRENCY),
        review("REVIEW: CME pt 2 - Singer-Terhaar, Grinold-Kroner, EM and real estate: your misses", CME2),
        mm(CME2),
    ]), note="Off from 3 PM. " + plan.NOTE_BIG)

    # Dec 30: off all day.
    lay("2026-12-30", timed("06:00", [
        dict(perf_case, minutes=60), rework,
        review("REVIEW: Performance evaluation - attribution math: allocation, selection, interaction (BHB vs Brinson-Fachler)", PERF, 90),
        review("REVIEW: LDI - immunization, structural risk, liability matching: your misses", LDI),
        mm(LDI),
        review("REVIEW: Manager selection - fee structures, style analysis, due diligence: your misses", MGR),
        dict(cme2_case, minutes=60), dict(rework),
    ]), note="Day off work for study. " + plan.NOTE_BIG)

    # Dec 31: the four weakest topics in real time, as learning blocks
    # (Brandon, 30 December: an hour a topic misses how long these take, and
    # he needs to learn the nuanced concepts, not only review misses). His
    # Dec 29 currency quizzes ran 1.5-2.4 minutes a question. Each block:
    # learn the concept, work one example by hand, then a few Meldrum
    # questions on that concept only. Concepts from his end-of-chapter misses.
    def learn(text, rid, minutes, tag=True):
        b = {"label": f"LEARN: {text} - concept, a worked example by hand, then Meldrum questions on it",
             "minutes": minutes, "kind": "review", "book": book_of[rid]}
        if tag:
            b["reading_id"] = rid
        return b

    if DEC_31_OFF:
        lay("2026-12-31", timed("06:00", [
            learn("CME pt 2 - Singer-Terhaar, Grinold-Kroner, emerging market risk", CME2, 180),
            learn("Currency - FX swaps and rolling a hedge, roll yield, trade direction from the quote", CURRENCY, 120),
            learn("LDI - immunization rules", LDI, 60),
            learn("LDI - convexity, barbell vs bullet", LDI, 90, tag=False),
            learn("Performance evaluation - Brinson-Fachler vs BHB, attribution vs appraisal", PERF, 150),
        ]), note="Day off work. Four hard topics, one concept at a time: learn it, work it by hand, then a few "
                 "Meldrum questions on that concept. Tag every miss: knowledge gap or format trap.")

    # The freed slots: a CFA Institute hour, and on a workday the ride home
    # follows the desk reading (Meldrum video, or app flashcards for Ethics).
    prefix = {"cfai": "CFAI Q", "eoc": "EOC", "mm": "MM Q"}
    for (date, start), (source, rid) in REFILL.items():
        d = days[date]
        i = next(i for i, b in enumerate(d["blocks"]) if b["start"] == start)
        d["blocks"][i] = plan.order_keys(dict(q(source, prefix[source], rid), start=start))
        for j, b in enumerate(d["blocks"]):
            if b.get("commute") and b["start"] == "18:30":
                if book_of[rid] == 5:
                    leg = {"start": "18:30", "label": f"Commute back: App flashcards - {short[rid]}",
                           "minutes": 30, "kind": "review", "book": 5, "reading_id": rid, "commute": True}
                else:
                    leg = {"start": "18:30",
                           "label": f"Commute back: Meldrum video - {short[rid]}, the parts you just missed",
                           "minutes": 30, "kind": "video", "book": book_of[rid], "reading_id": rid,
                           "commute": True}
                d["blocks"][j] = plan.order_keys(leg)

    for d in sched["days"]:
        for b in d["blocks"]:
            if b.get("book") is None:
                b.pop("book", None)
    sched["total_planned_hours"] = round(sum(d["hours"] for d in sched["days"]), 2)
    with open(plan.PATH, "w") as f:
        json.dump(sched, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print("total", sched["total_planned_hours"])
    for date in ("2026-12-29", "2026-12-30", "2026-12-31"):
        d = days[date]
        print(date, d["hours"])
        for b in d["blocks"]:
            print("  ", b["start"], b["minutes"], b["label"])


if __name__ == "__main__":
    main()
