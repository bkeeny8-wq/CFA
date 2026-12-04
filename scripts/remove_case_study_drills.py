#!/usr/bin/env python3
"""Remove the recall drills from the two case-study readings.

"Case Study in Portfolio Management: Institutional" (SWF) and (Endowment) are
practical application: the reading walks one institution through real
decisions, and what it asks of a candidate is judgement on a scenario. Short
recall drills are the wrong instrument for that, and 162 of them had been
written anyway -- 78 on the SWF reading and 84 on the Endowment one.

What stays is the right instrument: the vignette-based item sets in the Cases
tab that are tagged to these readings, and their flashcards.

Three things have to move together or the build breaks or a ratchet trips:

  1. the two bundle files, their index entries, and their four project
     entries each -- the project lists every resource explicitly;
  2. the answer-key balance. The suite pins A = B = C. Taking out 162 drills
     that were not themselves balanced leaves 1001 / 1006 / 999, so four
     B-keyed drills elsewhere are relabelled. Relabelling swaps two options
     and their rationales; the content and the right answer are unchanged;
  3. the pinned counts, which scripts/repin_drill_counts.py rewrites.

    python3 -I scripts/remove_case_study_drills.py [--write]
"""
import collections, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "CFAL3", "Resources")
PBX = os.path.join(ROOT, "CFAL3.xcodeproj", "project.pbxproj")
READINGS = {
    "case_study_in_portfolio_management_institutional_swf",
    "case_study_in_portfolio_management_institutional_endowment",
}
KEYS = ("A", "B", "C")
WRITE = "--write" in sys.argv


def load(name):
    return json.load(open(os.path.join(RES, name + ".json")))


def dump(name, blob, trailing_newline):
    with open(os.path.join(RES, name + ".json"), "w") as f:
        json.dump(blob, f, indent=2, ensure_ascii=False)
        if trailing_newline:
            f.write("\n")


index_raw = open(os.path.join(RES, "los_drills_index.json")).read()
index = json.loads(index_raw)
gone = [e for e in index["bundles"] if e["reading_id"] in READINGS]
kept = [e for e in index["bundles"] if e["reading_id"] not in READINGS]
if len(gone) != len(READINGS):
    sys.exit(f"expected {len(READINGS)} bundles to remove, found {len(gone)}")

removed = collections.Counter()
for e in gone:
    for g in load(e["filename"])["drills"]:
        if g["reading_id"] not in READINGS:
            sys.exit(f"{e['filename']} holds a group for another reading")
        for q in g["questions"]:
            removed[q["correct"]] += 1
print(f"removing {sum(removed.values())} drills in {[e['filename'] for e in gone]}: {dict(removed)}")

bundles = {e["filename"]: load(e["filename"]) for e in kept}
raw_tail = {e["filename"]: open(os.path.join(RES, e["filename"] + ".json")).read().endswith("\n")
            for e in kept}
counts = collections.Counter(q["correct"] for b in bundles.values()
                             for g in b["drills"] for q in g["questions"])
total = sum(counts.values())
if total % 3:
    sys.exit(f"{total} drills left, which cannot split into thirds")
target = total // 3
print(f"left: {total} drills, keys {dict(counts)}, target {target} each")

surplus = [k for k in KEYS for _ in range(counts[k] - target) if counts[k] > target]
deficit = [k for k in KEYS for _ in range(target - counts[k]) if counts[k] < target]
moves = list(zip(surplus, deficit))


def relabel(q, old, new):
    """Swap the options (and rationales) under two letters; move the key."""
    q["options"][old], q["options"][new] = q["options"][new], q["options"][old]
    rats = q.get("rationales") or {}
    if old in rats and new in rats:
        rats[old], rats[new] = rats[new], rats[old]
    q["correct"] = new


def safe(seq, i, new):
    """Would keying position i as `new` leave every run at two or fewer?

    Stricter than the suite's ceiling of three, so a relabel can never be the
    thing that creates a long run of one letter.
    """
    keys = [q["correct"] for q in seq]
    keys[i] = new
    run = 1
    for a, b in zip(keys, keys[1:]):
        run = run + 1 if a == b else 1
        if run > 2:
            return False
    return True


touched = []
changed_files = set()
for old, new in moves:
    done = False
    # Deterministic order: by file name, then position, so a re-run picks the
    # same drills.
    for name in sorted(bundles):
        for g in bundles[name]["drills"]:
            seq = g["questions"]
            for i, q in enumerate(seq):
                if q["correct"] != old or q["id"] in touched:
                    continue
                if sorted(q.get("options") or {}) != list(KEYS):
                    continue
                if not safe(seq, i, new):
                    continue
                relabel(q, old, new)
                touched.append(q["id"])
                changed_files.add(name)
                done = True
                break
            if done:
                break
        if done:
            break
    if not done:
        sys.exit(f"no safe drill found to move {old} -> {new}")

after = collections.Counter(q["correct"] for b in bundles.values()
                            for g in b["drills"] for q in g["questions"])
print(f"relabelled {len(touched)}: {touched}")
print(f"keys now {dict(after)}")
if len(set(after.values())) != 1:
    sys.exit("keys are not balanced after relabelling")

pbx = open(PBX).read()
pbx_lines = pbx.split("\n")
names = [e["filename"] + ".json" for e in gone]
drop = [l for l in pbx_lines if any(n in l for n in names)]
if len(drop) != 4 * len(names):
    sys.exit(f"expected {4 * len(names)} project lines, found {len(drop)}")
print(f"project: dropping {len(drop)} lines")

if not WRITE:
    print("\ndry run; pass --write to apply")
    sys.exit(0)

for name in changed_files:
    dump(name, bundles[name], raw_tail[name])
index["bundles"] = kept
with open(os.path.join(RES, "los_drills_index.json"), "w") as f:
    json.dump(index, f, indent=2, ensure_ascii=False)
    if index_raw.endswith("\n"):
        f.write("\n")
for e in gone:
    os.remove(os.path.join(RES, e["filename"] + ".json"))
open(PBX, "w").write("\n".join(l for l in pbx_lines if not any(n in l for n in names)))
print("written")
