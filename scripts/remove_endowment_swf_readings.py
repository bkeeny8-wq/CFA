#!/usr/bin/env python3
"""Take the two institutional case-study readings out of the app.

"Case Study in Portfolio Management: Institutional (SWF)" and "(Endowment)"
add no LOS of their own: liquidity tools, the illiquidity premium, ESG for
long-horizon investors, derivatives overlays and institutional risk are all
taught in Asset Allocation to Alternative Investments, Portfolio Management
for Institutional Investors, and Swaps, Forwards, and Futures Strategies.
Brandon asked on 8 December 2026 for the case studies to go.

What this does, file by file:

  los_master          drops the 2 readings and their 12 LOS
  question_bank       drops the two cases written for them (Karelia Heritage
                      Fund, Ridgewood College Endowment: 8 questions) and
                      strips the case-study tags from 7 questions in other
                      cases, which keep their other readings
  flashcards          drops the 21 cards filed under them
  reading_notes       drops their notes
  mm_review           drops their two Meldrum review modules
  content_targets     drops their targets and recounts the totals
  external_banks      drops their CFAI and end-of-chapter entries and totals
  instrument_playbook moves general points cited to the endowment reading to
                      the reading that teaches the same thing, and drops the
                      three that only describe the endowment case's numbers
  study_schedule      points every block on them at the reading their LOS
                      live in: Endowment -> Alternative Investments, SWF ->
                      Institutional Investors (same length, slot and bank);
                      6 January goes to fixed income, see DAY_REPLACE

Recorded scores keep their old reading id; nothing reads them for a reading
that no longer exists, so they stop counting rather than disappear.

The two case sittings whose case went (30 December, 6 January) take a case
on their new reading that was riding as an extra. Nothing else in
the plan moves. Afterwards: scripts/add_thousands_separators.py, then the
calendar exports (scripts/export_ics.py, scripts/make_plan_pdf.py).

    python3 -I scripts/remove_endowment_swf_readings.py [--write]
"""
import json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "CFAL3", "Resources")
WRITE = "--write" in sys.argv

SWF = "case_study_in_portfolio_management_institutional_swf"
END = "case_study_in_portfolio_management_institutional_endowment"
GONE = {SWF, END}
ALT = "asset_allocation_to_alternative_investments"
INST = "portfolio_management_for_institutional_investors"
SWAPS = "swaps_forwards_and_futures_strategies"
OFI = "overview_of_fixed_income_portfolio_management"
REPLACE = {END: ALT, SWF: INST}
# 6 January's endowment sitting already carried the Danny Moynahan case (51
# minutes, fixed income) as an extra. No Alternative Investments case fits
# beside it, so that day's endowment blocks go to fixed income instead and
# Danny becomes the sitting's own case.
DAY_REPLACE = {"2027-01-06": OFI}
DROP_CASES = {"karelia_heritage_fund_swf", "ridgewood_college_endowment"}
# Brandon's audio episodes (add_listen_legs.py numbering).
EPISODE = {ALT: 8, OFI: 7}

FORMATS = {}


def load(name):
    raw = open(os.path.join(RES, name + ".json")).read()
    for indent in (2, 1, 4):
        if json.dumps(json.loads(raw), ensure_ascii=False, indent=indent) + "\n" * raw.endswith("\n") == raw:
            FORMATS[name] = (indent, raw.endswith("\n"))
            return json.loads(raw)
    sys.exit(f"{name}.json is not in a format this script can reproduce")


def save(name, data):
    indent, nl = FORMATS[name]
    text = json.dumps(data, ensure_ascii=False, indent=indent) + ("\n" if nl else "")
    if WRITE:
        open(os.path.join(RES, name + ".json"), "w").write(text)


def is_gone(los_or_reading):
    return los_or_reading.split(".")[0] in GONE


# los_master ---------------------------------------------------------------
master = load("los_master")
names, books = {}, {}
for area in master["areas"]:
    area["readings"] = [r for r in area["readings"] if r["id"] not in GONE]
    for r in area["readings"]:
        names[r["id"]] = r["name"]
before = len(master["los_flat"])
master["los_flat"] = [l for l in master["los_flat"] if l["reading_id"] not in GONE]
print(f"los_master: {before} -> {len(master['los_flat'])} LOS, "
      f"{sum(len(a['readings']) for a in master['areas'])} readings")
save("los_master", master)

# question_bank ------------------------------------------------------------
bank = load("question_bank")
dropped, stripped = 0, 0
for topic in bank["topics"]:
    keep = []
    for case in topic["cases"]:
        if case["id"] in DROP_CASES:
            dropped += len(case["questions"])
            continue
        for q in case["questions"]:
            if any(is_gone(x) for x in q.get("primary_reading_ids", []) + q.get("candidate_los", [])):
                q["primary_reading_ids"] = [x for x in q["primary_reading_ids"] if not is_gone(x)]
                q["candidate_los"] = [x for x in q["candidate_los"] if not is_gone(x)]
                if not q["primary_reading_ids"] or not q["candidate_los"]:
                    sys.exit(f"{q['id']} would be left untagged")
                stripped += 1
        keep.append(case)
    topic["cases"] = keep
assert "case_study_in_portfolio_management_institutional" not in json.dumps(bank)
print(f"question_bank: dropped {dropped} questions in {len(DROP_CASES)} cases, untagged {stripped}")
save("question_bank", bank)

# flashcards ---------------------------------------------------------------
cards = load("flashcards")
n = len(cards["cards"])
cards["cards"] = [c for c in cards["cards"] if c["reading_id"] not in GONE]
print(f"flashcards: {n} -> {len(cards['cards'])}")
save("flashcards", cards)

# reading_notes ------------------------------------------------------------
notes = load("reading_notes")
notes["readings"] = [r for r in notes["readings"] if r["reading_id"] not in GONE]
print(f"reading_notes: {len(notes['readings'])} readings")
save("reading_notes", notes)

# mm_review ----------------------------------------------------------------
mm = load("mm_review")
for book in mm["books"]:
    book["modules"] = [m for m in book["modules"] if m.get("readingID") not in GONE]
save("mm_review", mm)

# content_targets ----------------------------------------------------------
ct = load("content_targets")
gone_rows = [r for r in ct["readings"] if r["reading_id"] in GONE]
ct["readings"] = [r for r in ct["readings"] if r["reading_id"] not in GONE]
for row in gone_rows:
    area = next(a for a in ct["areas"] if a["id"] == row["area_id"])
    area["total"] -= row["target_total"]
    area["mc"] -= row["target_drill_mc"] + row["target_case_mc"]
    area["essay"] -= row["target_essay"]
    area["readings"] -= 1
    area["avg_per_reading"] = round(area["total"] / area["readings"])
    g = ct["grand_total"]
    g["total"] -= row["target_total"]
    g["mc"] -= row["target_drill_mc"] + row["target_case_mc"]
    g["essay"] -= row["target_essay"]
    g["readings"] -= 1
ct["description"] = re.sub(r"~[\d,]+ total", f"~{ct['grand_total']['total']:,} total", ct["description"])
print(f"content_targets: {ct['grand_total']}")
save("content_targets", ct)

# external_banks -----------------------------------------------------------
eb = load("external_banks")
for key in ("cfa_institute", "end_of_chapter"):
    for r in GONE:
        eb[key]["total"] -= eb[key]["by_reading"].pop(r)
eb["cfa_institute"]["_comment"] = eb["cfa_institute"]["_comment"].replace(
    " The SWF case study module lists no practice questions.",
    " The two institutional case-study modules were taken out of the app on"
    " 8 December 2026, with their 11 questions.")
print(f"external_banks: cfai {eb['cfa_institute']['total']}, eoc {eb['end_of_chapter']['total']}")
save("external_banks", eb)

# instrument_playbook ------------------------------------------------------
pb = load("instrument_playbook")
retag = {"total_return_swap": SWAPS, "private_equity": ALT, "hedge_funds": ALT, "real_estate": ALT}
moved, cut = 0, 0
for item in pb["instruments"]:
    for side in ("pros", "cons"):
        keep = []
        for p in item[side]:
            if p["source"] == END:
                # A point that only restates the case's own figures has no home.
                if re.search(r"\bcase\b|QUINCO", p["text"]):
                    cut += 1
                    continue
                p["source"] = retag[item["key"]]
                moved += 1
            keep.append(p)
        item[side] = keep
        assert item[side], f"{item['key']} lost all its {side}"
assert END not in json.dumps(pb)
print(f"instrument_playbook: {moved} points re-cited, {cut} case-only points dropped")
save("instrument_playbook", pb)

# study_schedule -----------------------------------------------------------
plan = load("study_schedule")
book_of = {}
for d in plan["days"]:
    for b in d["blocks"]:
        if b.get("reading_id") in names and b.get("book"):
            book_of.setdefault(b["reading_id"], b["book"])
changed = []
for d in plan["days"]:
    for b in d["blocks"]:
        old = b.get("reading_id")
        if old not in GONE:
            assert not GONE & set(b.get("also_covers", [])), b
            continue
        new = DAY_REPLACE.get(d["date"], REPLACE[old])
        b["reading_id"] = new
        b["book"] = book_of[new]
        if b.get("case_id") in DROP_CASES:
            b.pop("case_id")
        head = b["label"].split(":", 1)[0]
        if b["kind"] == "listen":
            n = EPISODE[new]
            again = any(x.get("audio_episode") == n for dd in plan["days"]
                        if dd["date"] < d["date"] for x in dd["blocks"])
            b["label"] = f"{head}: Audio {n}{' (again)' if again else ''} - {names[new]}"
            b["audio_episode"] = n
        elif b.get("commute"):
            b["label"] = f"{head}: {names[new]}"
        else:
            b["label"] = f"{head}: B{b['book']} {names[new]}"
        changed.append(f"{d['date']} {b['label']}")
    desk = [b["reading_id"] for b in d["blocks"] if not b.get("commute") and b.get("reading_id")]
    if len(desk) != len(set(desk)):
        sys.exit(f"{d['date']} now has a reading twice at the desk")
# The two case sittings that lost their case take one about the new reading
# that was riding along as an extra elsewhere, so every bank case is still
# sat exactly once. Not a reslant_study_schedule.py run: that recomputes
# every phase and would rewrite days Brandon has already studied.
PROMOTE = {("2026-12-30", INST): "meridian_life_insurance_pathway",
           ("2027-01-06", OFI): "overview_of_fi_danny_moynahan_danny"}
for (date, reading), case_id in PROMOTE.items():
    for d in plan["days"]:
        for b in d["blocks"]:
            if case_id in b.get("also_case_ids", []):
                b["also_case_ids"].remove(case_id)
                if not b["also_case_ids"]:
                    del b["also_case_ids"]
    day = next(d for d in plan["days"] if d["date"] == date)
    host = next(b for b in day["blocks"] if b.get("reading_id") == reading and not b.get("commute"))
    assert "case_id" not in host and host["question_source"] == "app", host
    host["case_id"] = case_id
    host["label"] = host["label"].replace("App Q:", "App Case:")
    # keep key order as the generator writes it: case_id before also_case_ids
    extras = host.pop("also_case_ids", None)
    if extras:
        host["also_case_ids"] = extras
print(f"study_schedule: {len(changed)} blocks moved")
for line in changed:
    print("   ", line)
save("study_schedule", plan)

if not WRITE:
    print("\ndry run; pass --write to apply")
