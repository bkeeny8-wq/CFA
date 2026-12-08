#!/usr/bin/env python3
"""Turn commute drill legs into listening legs for Brandon's own audio episodes.

On 4 December Brandon made a two-host audio episode per reading in Gemini and
put them in ~/Desktop/CFA L3 Exam/Podcast Audio as Reading_N.m4a (episode 35 is
Episode_35.m4a). N follows the app's curriculum order (export_reading_notes.py);
episode 19 stands in for all of Ethics. Episodes 12, 20-28 and 36 do not exist.

What it does, with no new hours and no date moved:

- The six hardest readings by his question results (Meldrum snapshot
  2026-11-21 pooled with the app export of 4 December) get TWO listening legs
  each: the last free leg before the reading's first app case block, and a
  re-listen before the next desk block on it after that.
- Every other episode gets ONE listening leg, from 8 December, in curriculum
  order.

Only legs that are this app's drills are taken. The structural rules hold:
a morning leg is used only for the reading it already mirrors (the day's lead
block); an evening leg may be re-pointed, but never at a reading studied at the
desk that day.

Idempotent: legs already marked with `audio_episode` are kept, and an episode
that already has its legs is skipped.

    python3 -I scripts/add_listen_legs.py [--write]
"""
import datetime as dt, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "CFAL3", "Resources")
PATH = os.path.join(RES, "study_schedule.json")

START = "2026-12-08"   # first commute after the files landed
EPISODES = list(range(1, 12)) + list(range(13, 20)) + list(range(29, 36))
HARD = [  # reading position, pooled score on 4 Dec
    2,    # CME Part 2, 47%
    4,    # Principles of Asset Allocation, 53%
    18,   # Currency Management, 55%
    13,   # Portfolio Performance Evaluation, 56%
    31,   # Active Equity Investing: Portfolio Construction, 56%
    35,   # Trade Strategy and Execution, 59%
]
HARD_LEGS = 2


# Episode numbers are curriculum positions, and Brandon's audio files carry
# them. The two institutional case studies left the app on 8 December 2026;
# their positions stay reserved so every later reading keeps its number.
RETIRED_SLOTS = {12: "case_study_in_portfolio_management_institutional_swf",
                 36: "case_study_in_portfolio_management_institutional_endowment"}


def curriculum_order():
    notes = {r["reading_id"]: r for r in json.load(open(os.path.join(RES, "reading_notes.json")))["readings"]}
    master = json.load(open(os.path.join(RES, "los_master.json")))
    order = []
    for area in master["areas"]:
        for r in area["readings"]:
            rid = r.get("reading_id") or r.get("id")
            if rid in notes and rid not in order:
                order.append(rid)
    order += [r for r in notes if r not in order]
    for slot, rid in sorted(RETIRED_SLOTS.items()):
        order.insert(slot - 1, rid)
    return order, notes


def main():
    write = "--write" in sys.argv
    sched = json.load(open(PATH))
    order, notes = curriculum_order()
    days = [d for d in sched["days"] if d["date"] >= START]

    def desk_ids(day):
        return [b.get("reading_id") for b in day["blocks"] if not b.get("commute") and b.get("reading_id")]

    def free_legs(rid):
        """(day, block) commute drill legs that may become `rid`'s episode."""
        out = []
        for d in days:
            desk = desk_ids(d)
            for b in d["blocks"]:
                if not b.get("commute") or b["kind"] != "questions" or b.get("question_source") != "app":
                    continue
                back = "back" in b["label"].lower()
                if back and rid not in desk:
                    out.append((d, b))
                elif not back and desk and desk[0] == rid and b.get("reading_id") == rid:
                    out.append((d, b))
        return out

    have = {}
    for d in sched["days"]:
        for b in d["blocks"]:
            if b.get("audio_episode"):
                have[b["audio_episode"]] = have.get(b["audio_episode"], 0) + 1

    # Book and title as the plan already spells them, so the calendar and the
    # PDF shorten an episode leg the same way as the reading's other blocks.
    book, titles = {}, {}
    for d in sched["days"]:
        for b in d["blocks"]:
            rid = b.get("reading_id")
            if rid and b.get("book"):
                book.setdefault(rid, b["book"])
            if rid and not b.get("commute") and b["label"].startswith(("App Q:", "CFAI Q:", "EOC:", "MM Q:")):
                titles.setdefault(rid, re.sub(r"^[^:]+:\s*B\d+\s+", "", b["label"]))

    placed = []

    def place(n, legs, again=False):
        rid = order[n - 1]
        title = titles.get(rid) or notes[rid].get("title", rid)
        for d, b in legs:
            leg = "Commute back" if "back" in b["label"].lower() else "Commute out"
            tag = " (again)" if again else ""
            start = b["start"]
            b.clear()
            b.update({"start": start,
                      "label": f"{leg}: Audio {n}{tag} - {title}",
                      "minutes": 35, "kind": "listen",
                      "book": book.get(rid), "reading_id": rid,
                      "commute": True, "audio_episode": n})
            placed.append((d["date"], n, rid, leg))

    def desk_dates(rid):
        return sorted(d["date"] for d in days for b in d["blocks"]
                      if b.get("reading_id") == rid and not b.get("commute"))

    def latest_before(n, lo, hi):
        cands = [(d, b) for d, b in free_legs(order[n - 1]) if lo <= d["date"] < hi]
        if not cands:
            sys.exit(f"episode {n}: no free leg in [{lo}, {hi})")
        return cands[-1]

    # Hard readings, first listen: the latest free leg before the reading's
    # first app case block, so it is fresh when the essays start.
    firsts = {}
    for n in HARD:
        rid = order[n - 1]
        firsts[n] = min(d["date"] for d in days for b in d["blocks"]
                        if b.get("reading_id") == rid and not b.get("commute")
                        and b.get("label", "").startswith("App Case"))
    for n in sorted(HARD, key=firsts.get):
        if have.get(n, 0) >= 1:
            continue
        place(n, [latest_before(n, START, firsts[n])], again=False)

    # Hard readings, second listen: before the next desk block on the reading
    # after its first case, so the re-listen sits between two sittings.
    for n in sorted(HARD, key=firsts.get):
        if have.get(n, 0) + sum(1 for p in placed if p[1] == n) >= HARD_LEGS:
            continue
        # If no leg falls before the next sitting, try the one after.
        later = [x for x in desk_dates(order[n - 1]) if x > firsts[n]] + ["2027-02-13"]
        for hi in later:
            if any(firsts[n] <= d["date"] < hi for d, _ in free_legs(order[n - 1])):
                break
        place(n, [latest_before(n, firsts[n], hi)], again=True)

    # Everything else: one leg each, in curriculum order, from START.
    cursor = START
    for n in EPISODES:
        if n in HARD or have.get(n):
            continue
        cands = [(d, b) for d, b in free_legs(order[n - 1]) if d["date"] >= cursor]
        if not cands:
            sys.exit(f"episode {n}: no free leg from {cursor}")
        d, b = cands[0]
        place(n, [(d, b)])
        cursor = d["date"]

    for p in sorted(placed):
        print(*p)
    print(f"{len(placed)} legs converted")
    if write:
        with open(PATH, "w") as f:
            json.dump(sched, f, indent=2, ensure_ascii=False)
            f.write("\n")


if __name__ == "__main__":
    main()
