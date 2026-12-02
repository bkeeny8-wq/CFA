#!/usr/bin/env python3
"""Mark every bank essay as needing a calculator, because none is phone work.

`needs_calculator` on an ESSAY does not mean "arithmetic required". It means
"not phone work" -- the commute plan sizes its phone pool as
`needsCalculator == false`, and an essay is a written answer you cannot give
on a train whether or not it has a number in it. The corpus has always held
that line: all 241 essays predating the item-set waves are `true`, including
the 136 with no digit anywhere in the stem.

The bank case waves broke it. scripts/case_gate.py validated option shapes,
stem style and points but never looked at this field, so 17 of 24 new essays
went in as `false` and joined the phone pool. Only the full XCTest run caught
it, in QuizAssemblerScalingTests.testPhonePoolIsBigEnoughToPlanAround, which
asserts no essay is ever phone work.

This sets the field on essays only. MC items are untouched -- for them the
flag means what it says, and their phone-friendliness is real.

    python3 -I scripts/fix_essay_calculator_flags.py [--write]
"""
import argparse, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PATH = os.path.join(ROOT, "CFAL3", "Resources", "question_bank.json")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    blob = json.load(open(PATH))

    changed, essays, missing = [], 0, []
    for topic in blob["topics"]:
        for case in topic["cases"]:
            for q in case["questions"]:
                if q.get("type") != "essay":
                    continue
                essays += 1
                flag = q.get("needs_calculator")
                if flag is None:
                    missing.append(q["id"])
                elif flag is False:
                    q["needs_calculator"] = True
                    changed.append((case.get("case_id") or case.get("id"), q["id"]))

    print(f"{essays} bank essays, {len(changed)} marked false -> true")
    for case_id, qid in changed:
        print(f"   {case_id:48} {qid}")
    if missing:
        print(f"\n{len(missing)} essay(s) with no needs_calculator at all — "
              f"nothing written:")
        for qid in missing[:20]:
            print("   -", qid)
        sys.exit(1)

    mc_phone = sum(1 for t in blob["topics"] for c in t["cases"]
                   for q in c["questions"]
                   if q.get("type") == "mc" and q.get("needs_calculator") is False)
    marks = sum(q.get("points") or 0 for t in blob["topics"] for c in t["cases"]
                for q in c["questions"] if q.get("type") == "essay")
    print(f"\nafter this, the bank phone pool is {mc_phone} questions, all MC")
    print(f"essay marks across the bank: {marks:,}")

    if not args.write:
        print("\ndry run; pass --write to apply")
        return

    with open(PATH, "w") as f:
        json.dump(blob, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"\nWROTE {PATH}")


if __name__ == "__main__":
    main()
