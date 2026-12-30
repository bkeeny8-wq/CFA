#!/usr/bin/env python3
"""Dec 31 2026 as one-hour written sittings in the app, across topics.

Brandon (30 December): 90 minutes is far too long on one topic; he wants to
launch the writing from the app, all topics. Each block is one case's
essays only (`essays_only`), an hour or less; its multiple choice stays in
the backlog. The day ends with 45 minutes marking and rewriting the weakest
answers. Edits the plan and calendar/backlog.md in place; run once.
"""
import collections
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
import rebuild_written_plan as plan  # noqa: E402

DAY = "2026-12-31"
SITTINGS = [   # start, minutes, case
    ("06:00", 60, "cascade_capital_gips_pathway"),
    ("07:00", 60, "kestrel_bridge_capital_dorothea_lindqvist"),
    ("08:15", 60, "maravella_global_currency_pathway"),
    ("09:15", 60, "cme_foundation_the_united_states"),
    ("10:30", 60, "ldi_pm_pathway_abiquia_chosovi_puhuyesva"),
    ("11:30", 30, "athena_investment_services_case_scenario"),
    ("13:00", 60, "autland_quantitative_autland_quantitative"),
    ("14:00", 60, "active_equity_investing_construction_the_epsilon_institute_t"),
    ("15:15", 60, "harlech_private_partners_niamh_kerrigan"),
]
MARK = {"start": "16:15", "minutes": 45, "kind": "review",
        "label": "REVIEW: mark today's essays against the key, rewrite the weakest answers"}
NOTE = ("Day off work. Written answers in the app, one case per block, all topics: open each from the plan "
        "(Write the case). Essays only; the cases' multiple choice stays in the backlog.")
BACKLOG = os.path.join(plan.ROOT, "calendar", "backlog.md")


def main():
    sched = json.load(open(plan.PATH))
    qb = json.load(open(os.path.join(plan.RES, "question_bank.json")))
    cases = {c["id"]: c for t in qb["topics"] for c in t["cases"]}
    master = json.load(open(os.path.join(plan.RES, "los_master.json")))
    names = {r["id"]: r["name"] for a in master["areas"] for r in a["readings"]}
    book_of = {b["reading_id"]: b["book"] for d in sched["days"] for b in d["blocks"]
               if b.get("reading_id") and b.get("book")}
    short = plan.short_names()
    day = next(d for d in sched["days"] if d["date"] == DAY)
    if any(b.get("case_id") for b in day["blocks"]):
        sys.exit("already applied")
    planned = {c for d in sched["days"] if d["date"] >= "2026-12-21" for b in d["blocks"]
               for c in ([b["case_id"]] if b.get("case_id") else []) + b.get("also_case_ids", [])}

    blocks = []
    for start, minutes, cid in SITTINGS:
        assert cid not in planned, cid
        c = cases[cid]
        rid = collections.Counter(q["primary_reading_ids"][0] for q in c["questions"]
                                  if q.get("primary_reading_ids")).most_common(1)[0][0]
        essays = sum(q["type"] == "essay" for q in c["questions"])
        assert essays * plan.ESSAY_MIN <= minutes, cid
        blocks.append(plan.order_keys({
            "start": start, "minutes": minutes, "kind": "questions", "book": book_of[rid],
            "label": f"App Case: B{book_of[rid]} {short.get(rid, names[rid])} - write {c['title']} ({essays} essays)",
            "reading_id": rid, "question_source": "app", "case_id": cid}))
        blocks[-1]["essays_only"] = True
    blocks.append(MARK)
    day["blocks"] = blocks
    day["hours"] = round(sum(b["minutes"] for b in blocks) / 60, 4)
    day["note"] = NOTE
    sched["total_planned_hours"] = round(sum(d["hours"] for d in sched["days"]), 2)
    with open(plan.PATH, "w") as f:
        json.dump(sched, f, indent=2, ensure_ascii=False)
        f.write("\n")

    # Backlog: the nine cases' essays are done on Dec 31; their multiple
    # choice stays, as its own list.
    text = open(BACKLOG).read()
    titles = {cases[cid]["title"]: cid for _, _, cid in SITTINGS}
    lines, rows_left, mc_rows = text.split("\n"), [], []
    out = []
    for line in lines:
        cells = [x.strip() for x in line.split("|")]
        if len(cells) > 6 and cells[2] in titles:
            c = cases[titles[cells[2]]]
            mc = sum(q["type"] == "mc" for q in c["questions"])
            mc_rows.append(f"| {cells[1]} | {cells[2]} | {mc} | {mc * 3.6 / 60:.1f} h |")
            continue
        if len(cells) > 6 and cells[5].endswith(" h") and re.match(r"^\d", cells[3] or ""):
            rows_left.append(float(cells[5][:-2]))
        out.append(line)
    text = "\n".join(out)
    text = re.sub(r"## 1\. Written cases \(\d+ cases, \d+ h\)",
                  f"## 1. Written cases ({len(rows_left)} cases, {sum(rows_left):.0f} h)", text)
    extra = ["## 1b. Case multiple choice from the Dec 31 essays", "",
             "The essays were written on Dec 31; each case's multiple choice is still to do.", "",
             "| Reading | Case | MC | Time |", "|---|---|---|---|"] + mc_rows + [""]
    text = text.replace("## 2. Concepts to learn", "\n".join(extra) + "\n## 2. Concepts to learn")
    open(BACKLOG, "w").write(text)
    print("hours", day["hours"], "total", sched["total_planned_hours"], "cases left", len(rows_left), round(sum(rows_left), 1))


if __name__ == "__main__":
    main()
