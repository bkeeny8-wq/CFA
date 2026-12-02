#!/usr/bin/env python3
"""Validate and insert agent-authored item-set cases into question_bank.json.

Enforces every rule the Swift suite checks on bank content, plus independent
recomputation of any arithmetic answer. Nothing is written unless EVERY case
passes. Run without --write for a report.

    python3 case_gate.py [--write]
"""
import glob, json, os, re, sys

ROOT = "/home/user/CFA"
RES = os.path.join(ROOT, "CFAL3/Resources")
S = "/tmp/claude-0/-home-user-CFA/fe8086f4-8560-564d-93bf-7aea288273dd/scratchpad"
BANK = os.path.join(RES, "question_bank.json")
SAFE_EXPR = re.compile(r"^[0-9+\-*/(). ]+$")


def num_of(t):
    m = re.search(r"-?\d[\d,]*\.?\d*", str(t).replace(",", ""))
    return float(m.group()) if m else None


def check_case(case, known_los, titles, case_ids, qids, stems, topics):
    p = []
    for f in ("id", "topic_id", "title", "vignette", "questions"):
        if f not in case:
            p.append(f"missing field {f}")
    if p:
        return p
    cid, title, vig = case["id"], case["title"], case["vignette"]

    if case["topic_id"] not in topics:
        p.append(f"topic_id {case['topic_id']!r} is not a topic in the bank")
    if cid in case_ids:
        p.append(f"case id {cid!r} already exists")
    if not re.fullmatch(r"[a-z0-9_]+", cid or ""):
        p.append(f"case id not lowercase snake_case: {cid!r}")
    # title rules the suite enforces
    if title != title.strip():
        p.append("title is not trimmed")
    if title.endswith(":"):
        p.append("title has a trailing colon")
    if "  " in title:
        p.append("title has a doubled space")
    if title in titles:
        p.append(f"title {title!r} duplicates an existing case title")
    if len(vig or "") < 600:
        p.append(f"vignette is only {len(vig or '')} chars — too thin for an item set")

    qs = case["questions"]
    if not isinstance(qs, list) or not qs:
        p.append("questions missing or empty")
        return p
    nmc = sum(1 for q in qs if q.get("type") == "mc")
    ness = sum(1 for q in qs if q.get("type") == "essay")
    if nmc + ness != len(qs):
        p.append("a question has a type other than mc/essay")
    keys = {k: sum(1 for q in qs if q.get("type") == "mc" and q.get("correct") == k)
            for k in "ABC"}
    if nmc and len(set(keys.values())) != 1:
        p.append(f"MC keys unbalanced: {keys}")

    seen_local = set()
    for i, q in enumerate(qs):
        tag = f"{cid}[{i}]"
        for f in ("id", "number", "stem", "type", "candidate_los",
                  "primary_reading_ids", "data_quality", "data_quality_flags",
                  "needs_calculator", "options", "correct", "rationales"):
            if f not in q:
                p.append(f"{tag}: missing field {f}")
                continue
        if "id" not in q or "stem" not in q:
            continue
        if q["id"] in qids or q["id"] in seen_local:
            p.append(f"{tag}: question id {q['id']!r} is not unique")
        seen_local.add(q["id"])
        if not str(q["stem"]).strip():
            p.append(f"{tag}: empty stem")
        if str(q["stem"]).strip() in stems:
            p.append(f"{tag}: stem already in the bank")
        los = q.get("candidate_los") or []
        if not los:
            p.append(f"{tag}: no candidate_los")
        if len(los) > 3:
            p.append(f"{tag}: {len(los)} candidate_los (max 3)")
        for l in los:
            if l not in known_los:
                p.append(f"{tag}: unknown LOS id {l!r}")
        if q.get("data_quality") != "complete":
            p.append(f"{tag}: data_quality is {q.get('data_quality')!r}, expected 'complete'")
        if q.get("data_quality_flags") != []:
            p.append(f"{tag}: data_quality_flags should be []")
        if not isinstance(q.get("needs_calculator"), bool):
            p.append(f"{tag}: needs_calculator must be a bool")

        if q["type"] == "mc":
            opts = q.get("options")
            if not isinstance(opts, dict) or set(opts) != {"A", "B", "C"}:
                p.append(f"{tag}: MC options must be keyed A/B/C, got "
                         f"{sorted(opts) if isinstance(opts, dict) else type(opts).__name__}")
            elif q.get("correct") not in opts:
                # the suite pins the ungradeable MC count at zero
                p.append(f"{tag}: correct {q.get('correct')!r} is NOT among the options "
                         f"— this would make an ungradeable MC")
            rat = q.get("rationales")
            if not isinstance(rat, dict) or set(rat) != {"A", "B", "C"}:
                p.append(f"{tag}: MC rationales must be keyed A/B/C")
            if "check" in q:
                expr = str(q["check"])
                if not SAFE_EXPR.match(expr):
                    p.append(f"{tag}: check is not plain arithmetic: {expr[:50]}")
                else:
                    try:
                        got = eval(expr, {"__builtins__": {}}, {})
                    except Exception as e:
                        p.append(f"{tag}: check failed to evaluate: {e}")
                    else:
                        keyed = num_of(opts.get(q.get("correct"), "")) if isinstance(opts, dict) else None
                        if keyed is None:
                            p.append(f"{tag}: no number in keyed option, but a check was given")
                        elif abs(got - keyed) > 0.011:
                            p.append(f"{tag}: ARITHMETIC check={got:.4f} vs keyed {keyed}")
            elif q.get("needs_calculator"):
                p.append(f"{tag}: needs_calculator is true but no check expression given")
        else:
            # `needs_calculator` on an essay means "not phone work", NOT
            # "arithmetic required": the commute plan sizes its phone pool as
            # needs_calculator == false, and an essay is a written answer you
            # cannot give on a train whether or not it holds a number. Every
            # essay predating the item-set waves is true, including the 136
            # with no digit anywhere in the stem. An earlier version of this
            # gate only checked the field was a bool, so 17 essays went in as
            # false and joined the phone pool; the suite's own assertion that
            # no essay is ever phone work is what caught it.
            if q.get("needs_calculator") is not True:
                p.append(f"{tag}: essay needs_calculator must be true "
                         f"— no essay is phone work")
            if q.get("options") is not None:
                p.append(f"{tag}: essay options must be null")
            if q.get("correct") is not None:
                p.append(f"{tag}: essay correct must be null")
            rat = q.get("rationales")
            if not isinstance(rat, dict) or set(rat) != {"model_answer"}:
                p.append(f"{tag}: essay rationales must be exactly {{model_answer}}")
            pts = q.get("points")
            # The suite asserts points are in {4, 6, 8} -- even values only. An
            # earlier version of this gate allowed any int 4-8 and let a 7
            # through, which only the real XCTest run caught.
            if pts not in (4, 6, 8):
                p.append(f"{tag}: essay points must be 4, 6 or 8, got {pts!r}")
    return p


def main():
    bank = json.load(open(BANK))
    master = json.load(open(os.path.join(RES, "los_master.json")))
    known_los = {l["id"] for a in master["areas"] for rd in a["readings"] for l in rd["los"]}
    topics = {t["id"]: t for t in bank["topics"]}
    titles = {c["title"] for t in bank["topics"] for c in t["cases"]}
    case_ids = {c["id"] for t in bank["topics"] for c in t["cases"]}
    qids = {q["id"] for t in bank["topics"] for c in t["cases"] for q in c["questions"]}
    stems = {q["stem"].strip() for t in bank["topics"] for c in t["cases"] for q in c["questions"]}

    files = sorted(glob.glob(os.path.join(S, "case_*.json")))
    if not files:
        sys.exit("no case_*.json found")

    cases, problems = [], []
    for f in files:
        try:
            case = json.load(open(f))
        except Exception as e:
            problems.append(f"{os.path.basename(f)}: unreadable ({e})"); continue
        probs = check_case(case, known_los, titles, case_ids, qids, stems, topics)
        qs = case.get("questions", []) if isinstance(case, dict) else []
        nmc = sum(1 for q in qs if q.get("type") == "mc")
        ness = sum(1 for q in qs if q.get("type") == "essay")
        covered = {l for q in qs for l in (q.get("candidate_los") or [])}
        print(f"  {len(qs):2} questions ({nmc} mc, {ness} essay), {len(covered):2} LOS, "
              f"{len(probs):2} problems  {str(case.get('title'))[:40]}")
        for pr in probs:
            problems.append(pr)
        if not probs:
            cases.append((os.path.basename(f), case))
            titles.add(case["title"]); case_ids.add(case["id"])
            for q in qs:
                qids.add(q["id"]); stems.add(q["stem"].strip())

    if problems:
        print(f"\n{len(problems)} PROBLEM(S) — nothing written:")
        for pr in problems[:50]:
            print("   -", pr)
        sys.exit(1)
    newq = sum(len(c["questions"]) for _, c in cases)
    print(f"\n{len(cases)} case(s), {newq} questions — all clean")

    if "--write" not in sys.argv:
        print("dry run; pass --write to insert")
        return
    for fn, case in cases:
        topics[case["topic_id"]]["cases"].append(case)
        print(f"  added {case['id']} to topic {case['topic_id']}")
    json.dump(bank, open(BANK, "w"), indent=2, ensure_ascii=False)
    open(BANK, "a").write("\n")
    done = os.path.join(S, "inserted_cases")
    os.makedirs(done, exist_ok=True)
    for fn, _ in cases:
        os.replace(os.path.join(S, fn), os.path.join(done, fn))
    print(f"\nWROTE {newq} questions in {len(cases)} case(s); files moved to {done}")


if __name__ == "__main__":
    main()
