#!/usr/bin/env python3
"""Validate and insert agent-authored computational drills.

Reads scratchpad/out_<reading_id>.json files, enforces every rule the ratchets
measure plus independent recomputation of each keyed answer, and only then
assigns ids/numbers and writes into the corpus.

Nothing is written unless EVERY drill in EVERY batch passes. Run without
--write for a report.

    python3 gate.py [--write]
"""
import glob, json, os, re, sys

ROOT = "/home/user/CFA"
RES = os.path.join(ROOT, "CFAL3/Resources")
S = "/tmp/claude-0/-home-user-CFA/fe8086f4-8560-564d-93bf-7aea288273dd/scratchpad"

# --- the rules the Swift suite / ratchets actually measure -------------------
ABBREV = re.compile(r"\b(?:[A-Za-z]\.){2,}|\b(?:e\.g|i\.e|vs|No|Mr|Ms|Dr|St|Inc|Co)\.")
SENTENCE_BREAK = re.compile(r"[.!?]\s+")
DANGLING = re.compile(
    r"\b(?:Example|Exhibit|Table|Figure|Section|Equation|Case)\s+\d+"
    r"|according to the (?:CFA Institute )?curriculum"
    r"|the curriculum (?:states|says|notes|identifies|warns)", re.I)
BARE_QUALIFIER = re.compile(
    r"\b(?:most likely|least likely|closest to|best describes?|best characteri[sz]ed"
    r"|most appropriate|best explains?|most accurate|least accurate|best supported)"
    r"\s*:?\s*$", re.I)
AUXILIARY = re.compile(
    r"\b(?:is|are|was|were|will|would|should|does|do|did|has|have|had|can|could|may"
    r"|might|must|be|been|being|which|what|who|whose|the|if|when|using|based|given"
    r"|after|for|under|accord\w*|compared|relative)\b", re.I)
BOILERPLATE = re.compile(
    r"That specification would be used as-is"
    r"|That approach would be applied without further adjustment", re.I)
SAFE_EXPR = re.compile(r"^[0-9+\-*/(). ]+$")


def sentences(text):
    masked = ABBREV.sub("@", text)
    flat = SENTENCE_BREAK.sub("\x01", masked)
    return len([p for p in flat.split("\x01") if p.strip()])


def has_digit(t):
    return any(c.isdigit() and c.isascii() for c in t)


def num_of(option_text):
    m = re.search(r"-?\d[\d,]*\.?\d*", option_text.replace(",", ""))
    return float(m.group()) if m else None


def check_drill(d, rid, valid_letters):
    """Return list of problems."""
    p = []
    for f in ("los_letter", "stem", "options", "correct", "rationales", "check"):
        if f not in d:
            p.append(f"missing field {f}")
    if p:
        return p
    if d["los_letter"] not in valid_letters:
        p.append(f"los_letter {d['los_letter']!r} not a group in {rid}")
    opts, stem, correct = d["options"], d["stem"], d["correct"]
    if set(opts) != {"A", "B", "C"}:
        p.append(f"options keyed {sorted(opts)}")
    if set(d["rationales"]) != {"A", "B", "C"}:
        p.append(f"rationales keyed {sorted(d['rationales'])}")
    if correct not in ("A", "B", "C"):
        p.append(f"correct={correct!r}")
    vals = list(opts.values())
    for t in vals:
        if "=" in t:
            p.append(f"option has '=': {t[:48]}")
        if len(t) > 120:
            p.append(f"option over 120 chars ({len(t)}): {t[:48]}")
        if not has_digit(t):
            p.append(f"option has no digit: {t[:48]}")
        if sentences(t) > 1:
            p.append(f"option is multi-sentence: {t[:48]}")
        if BOILERPLATE.search(t):
            p.append(f"option is boilerplate: {t[:48]}")
    if len({t[:1].islower() for t in vals if t}) > 1:
        p.append(f"inconsistent leading case: {vals}")
    if len({t.strip() for t in vals}) < 3:
        p.append(f"duplicate option text: {vals}")
    if len({num_of(t) for t in vals}) < 3:
        p.append(f"duplicate option values: {vals}")
    if DANGLING.search(stem):
        p.append("stem has a dangling reference")
    if BARE_QUALIFIER.search(stem) and not AUXILIARY.search(stem):
        p.append("stem would count as heading_stem (no auxiliary verb)")
    # independent recomputation
    expr = str(d["check"])
    if not SAFE_EXPR.match(expr):
        p.append(f"check expression not plain arithmetic: {expr[:60]}")
    else:
        try:
            got = eval(expr, {"__builtins__": {}}, {})
        except Exception as e:
            p.append(f"check failed to evaluate: {e}")
        else:
            keyed = num_of(opts[correct])
            if keyed is None:
                p.append(f"no number in keyed option {opts[correct]!r}")
            elif abs(got - keyed) > 0.011:
                p.append(f"ARITHMETIC: check={got:.4f} but keyed option says {keyed}")
    return p


def main():
    idx = json.load(open(os.path.join(RES, "los_drills_index.json")))
    ents = idx if isinstance(idx, list) else next(v for v in idx.values() if isinstance(v, list))
    by_reading = {e["reading_id"]: e for e in ents}

    files = sorted(glob.glob(os.path.join(S, "out_*.json")))
    if not files:
        sys.exit("no out_*.json batches found")

    batches, problems, total = {}, [], 0
    for f in files:
        rid = os.path.basename(f)[4:-5]
        if rid not in by_reading:
            problems.append(f"{rid}: not a known reading"); continue
        try:
            drills = json.load(open(f))
        except Exception as e:
            problems.append(f"{rid}: unreadable ({e})"); continue
        if not isinstance(drills, list):
            problems.append(f"{rid}: not a JSON array"); continue
        bundle = json.load(open(os.path.join(RES, by_reading[rid]["filename"] + ".json")))
        letters = {g["los_letter"] for g in bundle["drills"]}
        # Guard against re-inserting a batch that is already in the corpus: an
        # out_*.json left in the scratchpad after a previous --write would
        # otherwise be inserted again under fresh ids.
        existing_stems = {q["stem"].strip() for g in bundle["drills"] for q in g["questions"]}
        bad = 0
        seen_stems = set()
        for i, d in enumerate(drills):
            probs = check_drill(d, rid, letters)
            stem = str(d.get("stem", "")).strip()
            if stem in existing_stems:
                probs.append("stem is ALREADY IN THE CORPUS — batch looks already inserted")
            if stem in seen_stems:
                probs.append("duplicate stem within this batch")
            seen_stems.add(stem)
            if probs:
                bad += 1
                for pr in probs[:3]:
                    problems.append(f"{rid}[{i}]: {pr}")
        keys = {k: sum(1 for d in drills if d.get("correct") == k) for k in "ABC"}
        bal = "balanced" if len(set(keys.values())) == 1 else f"UNBALANCED {keys}"
        print(f"  {len(drills):3} drills, {bad:2} with problems, keys "
              f"A{keys['A']}/B{keys['B']}/C{keys['C']} {bal:14} {rid[:46]}")
        batches[rid] = (drills, bundle)
        total += len(drills)

    def keycount():
        return {k: sum(1 for ds, _ in batches.values() for d in ds if d.get("correct") == k)
                for k in "ABC"}

    allkeys = keycount()
    print(f"\n{total} drills across {len(batches)} readings; "
          f"keys A{allkeys['A']}/B{allkeys['B']}/C{allkeys['C']}")

    # Only the GLOBAL key count is pinned by the Swift suite, so per-reading
    # imbalance is fine. A batch that came back short can leave the global
    # count uneven; --trim drops the fewest drills needed to square it, taking
    # them from the readings contributing most, so coverage stays broad.
    if len(set(allkeys.values())) != 1:
        if "--trim" not in sys.argv:
            problems.append(
                f"overall key balance off: {allkeys} — rerun with --trim to drop "
                f"{sum(allkeys.values()) - 3 * min(allkeys.values())} drill(s) and square it")
        else:
            target = min(allkeys.values())
            dropped = []
            for k in "ABC":
                while keycount()[k] > target:
                    rid = max(batches, key=lambda r: sum(
                        1 for d in batches[r][0] if d.get("correct") == k) * 1000
                        + len(batches[r][0]))
                    ds, bundle = batches[rid]
                    for i in range(len(ds) - 1, -1, -1):
                        if ds[i].get("correct") == k:
                            dropped.append((rid, ds.pop(i).get("source_formula", "?")[:40]))
                            break
                    else:
                        sys.exit(f"cannot trim key {k}")
            total_after = sum(len(ds) for ds, _ in batches.values())
            print(f"  trimmed {len(dropped)} drill(s) to square the keys -> {total_after} drills, "
                  f"keys {keycount()}")
            for rid, sf in dropped:
                print(f"    dropped from {rid[:44]}: {sf}")
            total = total_after

    if problems:
        print(f"\n{len(problems)} PROBLEM(S) — nothing written:")
        for pr in problems[:60]:
            print("   -", pr)
        if len(problems) > 60:
            print(f"   ... and {len(problems)-60} more")
        sys.exit(1)
    print("\nall batches clean")

    if "--write" not in sys.argv:
        print("dry run; pass --write to insert")
        return

    for rid, (drills, bundle) in batches.items():
        path = os.path.join(RES, by_reading[rid]["filename"] + ".json")
        groups = {g["los_letter"]: g for g in bundle["drills"]}
        existing = [q["id"] for g in bundle["drills"] for q in g["questions"]]
        # derive this reading's id prefix, e.g. "r19_ppe_" or "r17_active_eq_pc_".
        # The abbreviation itself may contain underscores, so split on the
        # "_los_"/"_calc_" marker rather than assuming a single-token abbrev.
        pre = {}
        for i in existing:
            m = re.match(r"^(.*?)_(?:los|calc)_", i)
            if m:
                k = m.group(1) + "_"
                pre[k] = pre.get(k, 0) + 1
        if not pre:
            raise SystemExit(f"{rid}: cannot derive an id prefix from {existing[:3]}")
        prefix = max(pre, key=pre.get)
        nextn = max((int(m.group(1)) for i in existing
                     if (m := re.match(re.escape(prefix) + r"calc_q(\d+)$", i))), default=0) + 1
        for i, d in enumerate(drills):
            g = groups[d["los_letter"]]
            qid = f"{prefix}calc_q{nextn + i}"
            assert qid not in existing, qid
            num = max((q["number"] for q in g["questions"]), default=0) + 1
            g["questions"].append({
                "id": qid, "number": num, "stem": d["stem"], "options": d["options"],
                "correct": d["correct"], "rationales": d["rationales"], "type": "mc",
                "primary_los": g["los_id"], "reading_id": rid, "area_id": g["area_id"],
                "difficulty": d.get("difficulty", "medium"),
                "curriculum_ref": g["reading_name"], "data_quality": "ok",
                "data_quality_flags": [], "needs_calculator": True,
            })
            existing.append(qid)
        ids = [q["id"] for g in bundle["drills"] for q in g["questions"]]
        assert len(ids) == len(set(ids)), f"{rid}: duplicate id"
        json.dump(bundle, open(path, "w"), indent=2, ensure_ascii=False)
        open(path, "a").write("\n")
        print(f"  wrote {len(drills):3} -> {os.path.basename(path)} ({prefix}calc_q{nextn}..)")
        # Move the batch out of the glob path once it is in the corpus, so a
        # later run cannot pick it up and insert it a second time. The
        # already-in-corpus stem check is the real guard; this keeps the
        # scratchpad honest so that guard never has to fire.
        done_dir = os.path.join(S, "inserted")
        os.makedirs(done_dir, exist_ok=True)
        src = os.path.join(S, f"out_{rid}.json")
        if os.path.exists(src):
            os.replace(src, os.path.join(done_dir, f"out_{rid}.json"))
    print(f"\nWROTE {total} drills; batches moved to {os.path.join(S, 'inserted')}")


if __name__ == "__main__":
    main()
