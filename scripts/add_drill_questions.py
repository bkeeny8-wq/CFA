#!/usr/bin/env python3
"""Insert NEW drill questions into the corpus, balanced and style-checked.

`apply_drill_rewrite.py` replaces questions that already exist; it cannot add
one. Adding is a different job with three constraints the rewrite never faced:

1. A question lives inside the LOS group named by its `primary_los`, and takes
   the next `number` in that group. There is no free-floating question.

2. The key counts are asserted exactly -- XCTAssertEqual(keys["A"], 889) and
   the same for B and C. So an added set has to be balanced, or the assertion
   breaks for a reason that has nothing to do with quality. This script forces
   balance by PERMUTING options: for each question it picks the permutation
   that moves the running tally toward equal thirds, remapping options,
   rationales and `correct` together. Permutation preserves meaning exactly and
   has the side benefit of destroying any key-slot habit the author had. Up to
   two questions are held back so the added count divides by three.

3. Every question must satisfy the house style on the way in, because the
   ratchets are at their floor: `equation` 0, `too_long` 0, `boilerplate` 0,
   `dangling_reference` 0. A new question that breaks one does not lower a
   ceiling, it fails the build. So they are checked here and rejected
   individually rather than being allowed in and cleaned up afterwards.

    python3 -I scripts/add_drill_questions.py --patch DIR_OR_FILE [--dry-run]
"""
from __future__ import annotations

import argparse
import collections
import glob
import json
import os
import sys

# The style rules are the linter's, imported rather than restated. An earlier
# divergence between a hand-copied rule and the linter's version of it cost a
# day: a locally-written "shouted capitals" check rejected VWAP, IRR and GIPS,
# because the linter's rule is subtler than it looks -- all-caps counts as
# emphasis only when the word is ordinary English, tested against a dictionary.
# Anything a new question must satisfy is therefore asked of the linter.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import drill_style_lint as lint  # noqa: E402

ROOT = "CFAL3/Resources"
KEYS = ("A", "B", "C")
PERMS = [
    {"A": "A", "B": "B", "C": "C"},
    {"A": "A", "B": "C", "C": "B"},
    {"A": "B", "B": "A", "C": "C"},
    {"A": "B", "B": "C", "C": "A"},
    {"A": "C", "B": "A", "C": "B"},
    {"A": "C", "B": "B", "C": "A"},
]
REQUIRED = ("id", "number", "stem", "options", "correct", "rationales", "type",
            "primary_los", "reading_id", "area_id", "difficulty",
            "curriculum_ref", "data_quality", "data_quality_flags",
            "needs_calculator")

def check(q: dict) -> list[str]:
    """Every reason this question may not go in. Empty means it may."""
    missing = [f for f in REQUIRED if f not in q]
    if missing:
        return [f"missing fields: {','.join(missing)}"]
    opts = q["options"]
    if not isinstance(opts, dict) or set(opts) != set(KEYS):
        return ["options must be exactly A, B and C"]

    bad = []
    if q["correct"] not in KEYS:
        bad.append(f"correct is {q['correct']!r}")
    if not isinstance(q.get("rationales"), dict) or set(q["rationales"]) != set(KEYS):
        bad.append("rationales must cover A, B and C")
    if any(not str(v).strip() for v in opts.values()):
        bad.append("an option is empty")
        return bad
    if len({v.strip().lower() for v in opts.values()}) < 3:
        bad.append("two options are the same")

    # Delegated: whatever the corpus-wide linter would flag, we refuse now,
    # because every one of these ceilings is at its floor. A new question that
    # trips one does not lower a ceiling, it fails the build.
    for rule in lint.lint_question(q):
        bad.append(f"style: {rule}")
    for letter, text in sorted(opts.items()):
        for rule in lint.lint_option(text):
            bad.append(f"style: option {letter} {rule}")
    return bad


def permute(q: dict, want: str) -> dict:
    """Return q with options relabelled so `correct` becomes `want`."""
    for perm in PERMS:
        if perm[q["correct"]] != want:
            continue
        out = dict(q)
        out["options"] = {perm[k]: v for k, v in q["options"].items()}
        out["rationales"] = {perm[k]: v for k, v in q["rationales"].items()}
        out["correct"] = want
        return out
    raise AssertionError("no permutation reaches the wanted letter")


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
    ap.add_argument("--allow-unbalanced", action="store_true",
                    help="skip the hold-back that makes the added count divide by 3")
    args = ap.parse_args()

    incoming = load_patch(args.patch)
    print(f"patch carries {len(incoming)} question(s)")

    loaded, group_of, existing_ids = {}, {}, set()
    key_tally = collections.Counter()
    for path in sorted(glob.glob(os.path.join(ROOT, "los_drills_r*.json"))):
        data = json.load(open(path))
        loaded[path] = data
        for group in data.get("drills", []):
            group_of.setdefault(group["los_id"], (path, group))
            for q in group.get("questions", []):
                existing_ids.add(q["id"])
                key_tally[q["correct"]] += 1
    print(f"corpus holds {len(existing_ids)} drills, keys {dict(key_tally)}")

    accepted, rejected = [], []
    seen = set()
    for q in incoming:
        why = check(q)
        if q.get("id") in existing_ids:
            why.append("id already in the corpus")
        if q.get("id") in seen:
            why.append("duplicate id inside the patch")
        if q.get("primary_los") not in group_of:
            why.append(f"no LOS group for {q.get('primary_los')!r}")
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

    held = []
    if not args.allow_unbalanced:
        while len(accepted) % 3:
            held.append(accepted.pop())
        if held:
            print(f"holding {len(held)} back so the added count divides by three: "
                  + ", ".join(q["id"] for q in held))

    # Permute toward equal thirds across the ADDED set, while refusing to
    # extend a run of the same answer letter past three.
    #
    # Balance alone is not enough. The suite asserts longestRun <= 4, and its
    # comment records the intent: "the permutation refuses a fourth repeat
    # while any quota is left to refuse it with." A first version of this
    # script balanced the keys and ignored runs, which took the corpus from a
    # longest run of 3 to exactly 4 -- passing, with no margin left for the
    # next batch. Runs are a real cue too: four of a letter reads as a pattern
    # whether or not it is one, and the learner cannot tell.
    #
    # So the letter is chosen per question against the tail of the group it
    # joins, and quota is only overridden when every letter would extend a run.
    per = len(accepted) // 3
    want_counts = {k: per for k in KEYS}
    tails = {}
    for los, (_, group) in group_of.items():
        tails[los] = [q["correct"] for q in group.get("questions", [])]

    def extends_run(los, letter, limit=4):
        """True if appending `letter` would make `limit` of it in a row.

        The suite allows 4, so refusing at 4 keeps every appended run to 3 and
        leaves the existing margin where it was rather than spending it.
        """
        tail = tails[los]
        run = 1
        for prev in reversed(tail):
            if prev != letter:
                break
            run += 1
        return run >= limit

    balanced, forced = [], []
    for q in sorted(accepted, key=lambda x: x["id"]):
        los = q["primary_los"]
        ok = [k for k in KEYS if want_counts[k] > 0 and not extends_run(los, k)]
        if ok:
            want = max(ok, key=lambda k: (want_counts[k], k == q["correct"]))
        else:
            # Every letter with quota left would extend a run, or quota is
            # exhausted. Keep balance and record it, rather than silently
            # breaking either rule.
            want = max(KEYS, key=lambda k: (want_counts[k], k == q["correct"]))
            forced.append((q["id"], want))
        balanced.append(permute(q, want))
        want_counts[want] -= 1
        tails[los].append(want)

    added_keys = collections.Counter(q["correct"] for q in balanced)
    print(f"added keys after permutation: {dict(added_keys)}")
    if forced:
        print(f"  {len(forced)} placed on quota despite extending a run: "
              + ", ".join(f"{i}->{k}" for i, k in forced))

    touched = set()
    for q in balanced:
        path, group = group_of[q["primary_los"]]
        nxt = max((x["number"] for x in group["questions"]), default=0) + 1
        q = dict(q)
        q["number"] = nxt
        group["questions"].append(q)
        touched.add(path)

    final = collections.Counter(key_tally)
    final.update(added_keys)
    print(f"\ncorpus would hold {len(existing_ids) + len(balanced)} drills, "
          f"keys {dict(final)}")
    if len(set(final.values())) == 1:
        print(f"  balanced: update the three XCTAssertEqual(keys[...]) to "
              f"{next(iter(final.values()))}")
    else:
        print("  NOT balanced; the Swift assertions need the three values above")

    if args.dry_run:
        print(f"\n(dry run — {len(touched)} file(s) left untouched)")
        return 0
    for path in sorted(touched):
        with open(path, "w") as fh:
            json.dump(loaded[path], fh, indent=2, ensure_ascii=False)
            fh.write("\n")
    print(f"\nwrote {len(touched)} file(s), added {len(balanced)} question(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
