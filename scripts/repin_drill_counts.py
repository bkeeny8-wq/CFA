#!/usr/bin/env python3
"""Re-pin the drill-count assertions in QuestionBankIntegrityTests.swift.

Measures the corpus, then rewrites only the six drill-dependent pins. The bank
pins (534 / 293 / 241) are asserted unchanged rather than rewritten, because
this pass adds no bank questions -- if one of those moved, something else
happened and it should be looked at, not papered over.

scripts/drill_ratchets.py reads its expected values out of this same Swift
file, so it follows automatically; no second place to edit.

    python3 repin.py [--write]
"""
import json, os, re, sys

ROOT = "/home/user/CFA"
RES = os.path.join(ROOT, "CFAL3/Resources")
SWIFT = os.path.join(ROOT, "CFAL3Tests/QuestionBankIntegrityTests.swift")

idx = json.load(open(os.path.join(RES, "los_drills_index.json")))
ents = idx if isinstance(idx, list) else next(v for v in idx.values() if isinstance(v, list))

drills = [q for e in ents
          for g in json.load(open(os.path.join(RES, e["filename"] + ".json")))["drills"]
          for q in g["questions"]]
n = len(drills)

# items.count / total count only the gradeable 3-option drills, the way the
# suite's own drillItems() filter does.
items = [q for q in drills
         if q.get("options") and len(q["options"]) == 3
         and q.get("correct") and q["options"].get(q["correct"]) is not None]

bank = json.load(open(os.path.join(RES, "question_bank.json")))
bank_qs = [q for t in bank["topics"] for c in t["cases"]
           for q in c.get("questions", []) if "stem" in q]
mc = sum(1 for q in bank_qs if q.get("type") == "mc")
essay = sum(1 for q in bank_qs if q.get("type") == "essay")

keys = {k: sum(1 for q in items if q.get("correct") == k) for k in ("A", "B", "C")}

print(f"drills            {n}")
print(f"gradeable items   {len(items)}")
print(f"bank questions    {len(bank_qs)}  (mc {mc}, essay {essay})")
print(f"bank + drills     {len(bank_qs) + n}")
print(f"keys              A{keys['A']} / B{keys['B']} / C{keys['C']}")

if len(set(keys.values())) != 1:
    sys.exit(f"\nREFUSING: keys are not in exact thirds ({keys}). "
             f"The corpus has always held them equal; fix the balance, do not pin it uneven.")
if n != len(items):
    print(f"\nnote: {n - len(items)} drill(s) are not gradeable 3-option items; "
          f"the suite pins the gradeable count for items.count/total")

src = open(SWIFT).read()

# bank pins must not have moved
for label, pat, want in [
    ("qs.count", r"XCTAssertEqual\(qs\.count, (\d+)\)", len(bank_qs)),
    ("mc", r"\.mc \}\.count, (\d+)\)", mc),
    ("essay", r"\.essay \}\.count, (\d+)\)", essay),
    ("totalQuestions", r"totalQuestions, (\d+)\)", len(bank_qs)),
]:
    m = re.search(pat, src)
    if not m:
        sys.exit(f"REFUSING: cannot find the {label} pin")
    if int(m.group(1)) != want:
        sys.exit(f"REFUSING: {label} pin reads {m.group(1)} but the corpus has {want}. "
                 f"This pass adds no bank questions, so investigate rather than re-pin.")
print("\nbank pins unchanged, as expected")


def swift_num(v):
    return f"{v:,}".replace(",", "_") if v >= 1000 else str(v)


edits = [
    (r"(content\.totalDrillQuestions, )([\d_]+)", swift_num(len(items))),
    (r"(content\.totalBankAndDrillQuestions, )([\d_]+)", swift_num(len(bank_qs) + n)),
    (r"(XCTAssertEqual\(total, )([\d_]+)(\))", swift_num(len(items))),
    (r"(XCTAssertEqual\(items\.count, )([\d_]+)(\))", swift_num(len(items))),
    (r"(keys\[\"A\"\], )([\d_]+)(\))", swift_num(keys["A"])),
    (r"(keys\[\"B\"\], )([\d_]+)(\))", swift_num(keys["B"])),
    (r"(keys\[\"C\"\], )([\d_]+)(\))", swift_num(keys["C"])),
]
out, changed = src, []
for pat, new in edits:
    hits = list(re.finditer(pat, out))
    if len(hits) != 1:
        sys.exit(f"REFUSING: pattern {pat!r} matched {len(hits)} times, expected 1")
    old = hits[0].group(2)
    if old != new:
        changed.append(f"  {hits[0].group(1).strip()} {old} -> {new}")
    out = out[:hits[0].start(2)] + new + out[hits[0].end(2):]

print()
if changed:
    print("pins to change:")
    print("\n".join(changed))
else:
    print("every pin already correct; nothing to change")

if "--write" in sys.argv and changed:
    open(SWIFT, "w").write(out)
    print(f"\nWROTE {SWIFT}")
elif changed:
    print("\ndry run; pass --write to apply")
