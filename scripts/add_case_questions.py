#!/usr/bin/env python3
"""Insert new questions into question_bank.json, essay or item-set MC.

Separate from add_drill_questions.py, and deliberately NOT sharing its checks.
A drill must stand alone, so the drill linter refuses a stem that cites an
exhibit, runs past 120 characters or spans two sentences. A case question sits
under a vignette, so it may do all three -- "Using Exhibit 1, DETERMINE which
portfolio..." is correct there and would be rejected here if the same rules
were applied. Reusing the drill linter would have thrown out every legitimate
case question, so this file states the rules that actually apply to the bank.

Two constraints worth knowing before adding anything:

1. An existing question's id must never change. The id encodes the number
   (exeter_asset_martin_standish_essay_q5), and Attempt records in the user's
   progress store reference ids. Renumbering a case would silently orphan their
   history. So new questions are APPENDED and numbered from max+1; nothing
   already in the file moves. New MC therefore land after the essays in a case
   that has both, which is harmless -- the app renders questions in file order
   and only displays `number`.

2. The suite pins the bank's composition: 497 total, 270 MC, 227 essay, and the
   union with the drills. Those four pins and the per-type counts have to be
   updated together, and this script prints the new values to use.

    python3 -I scripts/add_case_questions.py --patch DIR_OR_FILE [--dry-run]
"""
from __future__ import annotations

import argparse
import collections
import glob
import json
import os
import sys

BANK = "CFAL3/Resources/question_bank.json"
KEYS = ("A", "B", "C")
ESSAY_POINTS = {2, 3, 4, 6, 8}

COMMON = ("id", "number", "stem", "type", "options", "correct", "rationales",
          "candidate_los", "primary_reading_ids", "data_quality",
          "data_quality_flags", "needs_calculator")


def check(q: dict, case_id: str) -> list[str]:
    bad = []
    missing = [f for f in COMMON if f not in q]
    if missing:
        return [f"missing fields: {','.join(missing)}"]
    if q["type"] not in ("essay", "mc"):
        return [f"type is {q['type']!r}"]
    if not str(q.get("stem", "")).strip():
        bad.append("empty stem")
    if not isinstance(q.get("candidate_los"), list) or not q["candidate_los"]:
        bad.append("candidate_los must be a non-empty list")
    if not isinstance(q.get("primary_reading_ids"), list) or not q["primary_reading_ids"]:
        bad.append("primary_reading_ids must be a non-empty list")
    if not q["id"].startswith(case_id):
        bad.append(f"id must start with the case id {case_id!r}")

    rats = q.get("rationales")
    if q["type"] == "essay":
        if q.get("options") is not None:
            bad.append("an essay must have options null")
        if q.get("correct") is not None:
            bad.append("an essay must have correct null")
        if q.get("points") not in ESSAY_POINTS:
            bad.append(f"points is {q.get('points')!r}, not one of {sorted(ESSAY_POINTS)}")
        if not isinstance(rats, dict) or not str(rats.get("model_answer", "")).strip():
            bad.append("an essay needs rationales.model_answer")
        else:
            ma = rats["model_answer"]
            # The bank's own convention, and what the app's grader reads.
            if "VERDICT" not in ma.upper() and "GRADING KEY" not in ma.upper():
                bad.append("model_answer should open with a VERDICT or GRADING KEY line")
            if len(ma) < 200:
                bad.append(f"model_answer is only {len(ma)} chars; it has to carry the work")
    else:
        opts = q.get("options")
        if not isinstance(opts, dict) or set(opts) != set(KEYS):
            bad.append("an MC question needs options A, B and C")
        elif len({v.strip().lower() for v in opts.values()}) < 3:
            bad.append("two options are the same")
        if q.get("correct") not in KEYS:
            bad.append(f"correct is {q.get('correct')!r}")
        if not isinstance(rats, dict) or set(rats) != set(KEYS):
            bad.append("an MC question needs rationales for A, B and C")
        elif any(not str(v).strip() for v in rats.values()):
            bad.append("an MC rationale is empty")
        if q.get("points") is not None:
            bad.append("an MC question carries no points field")
    return bad


def load_patch(path: str) -> list[dict]:
    files = ([path] if os.path.isfile(path)
             else sorted(glob.glob(os.path.join(path, "*.json"))))
    out = []
    for f in files:
        data = json.load(open(f))
        out.extend(data if isinstance(data, list) else data.get("questions", []))
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--patch", required=True)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    bank = json.load(open(BANK))
    cases, existing_ids = {}, set()
    for topic in bank["topics"]:
        for case in topic["cases"]:
            cases[case["id"]] = case
            for q in case.get("questions", []):
                existing_ids.add(q["id"])
    before = collections.Counter(
        q["type"] for c in cases.values() for q in c.get("questions", []))
    print(f"bank holds {sum(before.values())} questions "
          f"({before['mc']} mc, {before['essay']} essay) across {len(cases)} cases")

    incoming = load_patch(args.patch)
    print(f"patch carries {len(incoming)}\n")

    accepted, rejected, seen = [], [], set()
    for q in incoming:
        cid = q.get("case_id") or ""
        why = []
        if cid not in cases:
            why.append(f"no case {cid!r}")
        else:
            why = check(q, cid)
        if q.get("id") in existing_ids:
            why.append("id already in the bank")
        if q.get("id") in seen:
            why.append("duplicate id inside the patch")
        if why:
            rejected.append((q.get("id", "?"), why))
            continue
        seen.add(q["id"])
        accepted.append(q)

    for qid, why in rejected:
        print(f"  reject {qid}: {'; '.join(why)}")
    print(f"\n{len(accepted)} accepted, {len(rejected)} rejected")
    if not accepted:
        return 1

    # Append, numbering from the end of each case. Nothing already there moves.
    #
    # The id is REWRITTEN to match the number assigned here. Every id in the
    # bank encodes its number (exeter_asset_martin_standish_essay_q5 is
    # number 5), and an author cannot know what number its question will get,
    # so whatever it proposed is replaced. Doing this is only safe because the
    # question is new and nothing references it yet; an id already in the bank
    # is never touched, since attempt history is keyed on it.
    per_case = collections.Counter()
    final_ids = set(existing_ids)
    for q in sorted(accepted, key=lambda x: (x["case_id"], x["id"])):
        case_id = q["case_id"]
        case = cases[case_id]
        nxt = max((x["number"] for x in case["questions"]), default=0) + 1
        q = {k: v for k, v in q.items() if k != "case_id"}
        q["number"] = nxt
        new_id = f"{case_id}_{q['type']}_q{nxt}"
        if new_id in final_ids:
            sys.exit(f"ABORT: renumbering {q['id']} would collide with {new_id}")
        if new_id != q["id"]:
            print(f"    id {q['id']} -> {new_id}")
        q["id"] = new_id
        final_ids.add(new_id)
        case["questions"].append(q)
        per_case[case_id] += 1

    after = collections.Counter(
        q["type"] for c in cases.values() for q in c.get("questions", []))
    marks = sum(q.get("points") or 0 for c in cases.values()
                for q in c.get("questions", []) if q["type"] == "essay")
    print(f"\n{len(per_case)} case(s) gained questions:")
    for cid, k in per_case.most_common():
        print(f"    +{k}  {cid}")
    print(f"\nbank would hold {sum(after.values())} "
          f"({after['mc']} mc, {after['essay']} essay), {marks} essay marks")
    print("  Swift pins to update:")
    print(f"    qs.count / totalQuestions        -> {sum(after.values())}")
    print(f"    .mc    }}.count                   -> {after['mc']}")
    print(f"    .essay }}.count                   -> {after['essay']}")
    print(f"    totalBankAndDrillQuestions       -> {sum(after.values())} + drills")

    if args.dry_run:
        print("\n(dry run — nothing written)")
        return 0
    with open(BANK, "w") as fh:
        json.dump(bank, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    print(f"\nwrote {BANK}, added {len(accepted)} question(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
