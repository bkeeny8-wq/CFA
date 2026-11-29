#!/usr/bin/env python3
"""Relabel which option holds the answer, for the drills this pass added.

The authors each assigned keys in a repeating A,B,C cycle. A->B->C->A is a
"forward" transition every time, so the forward share drifted up (0.3463 before
the pass, 0.3629 after) and one group reached a run of four same-letter answers
against a ceiling of four.

This permutes the key letter among THIS PASS'S drills only. It never touches a
pre-existing drill, and it reassigns the same multiset of letters it started
with, so the global key counts are unchanged by construction. Relabelling moves
the option text and its rationale together, so each drill's content and its
correct answer are identical -- only the letter carrying it changes.

    python3 rebalance_keys.py [--write]
"""
import json, os, sys, collections

R = "/home/user/CFA/CFAL3/Resources"
S = "/tmp/claude-0/-home-user-CFA/fe8086f4-8560-564d-93bf-7aea288273dd/scratchpad"
FWD = {"A": "B", "B": "C", "C": "A"}
MINE = set(json.load(open(os.path.join(S, "my_ids.json"))))

idx = json.load(open(os.path.join(R, "los_drills_index.json")))
ents = idx if isinstance(idx, list) else next(v for v in idx.values() if isinstance(v, list))

bundles = {}
for e in ents:
    bundles[e["filename"]] = json.load(open(os.path.join(R, e["filename"] + ".json")))


def gradeable(q):
    return q.get("options") and len(q["options"]) == 3 and q.get("correct")


def stats():
    fwd = collections.Counter()
    worst = 1
    for b in bundles.values():
        for g in b["drills"]:
            ks = [q["correct"] for q in g["questions"] if gradeable(q)]
            run = 1
            for a, c in zip(ks, ks[1:]):
                if a == c:
                    run += 1; worst = max(worst, run)
                    fwd["same"] += 1
                else:
                    run = 1
                    fwd["forward" if FWD[a] == c else "backward"] += 1
    return fwd, worst


def keycount():
    return collections.Counter(q["correct"] for b in bundles.values()
                               for g in b["drills"] for q in g["questions"] if gradeable(q))


before_t, before_run = stats()
before_k = keycount()
budget = collections.Counter(q["correct"] for b in bundles.values() for g in b["drills"]
                             for q in g["questions"] if gradeable(q) and q["id"] in MINE)
print(f"before: transitions {dict(before_t)}, longest run {before_run}")
print(f"        keys {dict(before_k)}")
print(f"my drills: {sum(budget.values())}, letters {dict(budget)}")

run_fwd = collections.Counter()
changed = []

for fn in sorted(bundles):
    for g in bundles[fn]["drills"]:
        qs = [q for q in g["questions"] if gradeable(q)]
        for i, q in enumerate(qs):
            if q["id"] not in MINE:
                continue
            prev = qs[i - 1]["correct"] if i else None
            nxt = qs[i + 1]["correct"] if i + 1 < len(qs) and qs[i + 1]["id"] not in MINE else None
            cands = [L for L in "ABC" if budget[L] > 0 and L != prev and L != nxt]
            if not cands:                                  # never strand a drill
                cands = [L for L in "ABC" if budget[L] > 0 and L != prev] \
                        or [L for L in "ABC" if budget[L] > 0]
            if prev is None:
                pick = max(cands, key=lambda L: (budget[L], L))
            else:
                def cost(L):
                    kind = "same" if L == prev else ("forward" if FWD[prev] == L else "backward")
                    return (run_fwd[kind], -budget[L], L)
                pick = min(cands, key=cost)
            budget[pick] -= 1
            if prev is not None:
                kind = "same" if pick == prev else ("forward" if FWD[prev] == pick else "backward")
                run_fwd[kind] += 1
            old = q["correct"]
            if pick != old:
                q["options"][old], q["options"][pick] = q["options"][pick], q["options"][old]
                q["rationales"][old], q["rationales"][pick] = \
                    q["rationales"][pick], q["rationales"][old]
                q["correct"] = pick
                changed.append((q["id"], old, pick))

after_t, after_run = stats()
after_k = keycount()
print(f"\nafter:  transitions {dict(after_t)}, longest run {after_run}")
print(f"        keys {dict(after_k)}")
print(f"relabelled {len(changed)} of {sum(1 for _ in MINE)} drills; leftover budget {dict(+budget)}")

assert after_k == before_k, f"KEY COUNTS MOVED: {before_k} -> {after_k}"
assert sum(budget.values()) == 0, f"budget not fully spent: {dict(+budget)}"
tot = sum(after_t.values())
for kind, n in after_t.items():
    share = n / tot
    print(f"  {kind:9} {share:.4f}")
    assert 0.20 < share < 0.47, f"{kind} share {share:.4f} outside the band"
assert after_run <= 3, f"longest run still {after_run}"

if "--write" in sys.argv:
    for e in ents:
        p = os.path.join(R, e["filename"] + ".json")
        json.dump(bundles[e["filename"]], open(p, "w"), indent=2, ensure_ascii=False)
        open(p, "a").write("\n")
    print(f"\nWROTE {len(ents)} drill files")
else:
    print("\ndry run; pass --write to apply")
