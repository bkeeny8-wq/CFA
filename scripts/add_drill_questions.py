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

    # Permute toward equal thirds across the ADDED set.
    per = len(accepted) // 3
    want_counts = {k: per for k in KEYS}
    balanced = []
    for q in sorted(accepted, key=lambda x: x["id"]):
        want = max(KEYS, key=lambda k: (want_counts[k], k == q["correct"]))
        balanced.append(permute(q, want))
        want_counts[want] -= 1
    added_keys = collections.Counter(q["correct"] for q in balanced)
    print(f"added keys after permutation: {dict(added_keys)}")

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
