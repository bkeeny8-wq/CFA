#!/usr/bin/env python3
"""Re-pin the bank-count assertions after new cases are added."""
import json, os, re, sys, collections
R="/home/user/CFA/CFAL3/Resources"; SW="/home/user/CFA/CFAL3Tests/QuestionBankIntegrityTests.swift"
bank=json.load(open(os.path.join(R,"question_bank.json")))
qs=[q for t in bank["topics"] for c in t["cases"] for q in c["questions"] if "stem" in q]
mc=sum(1 for q in qs if q.get("type")=="mc"); es=[q for q in qs if q.get("type")=="essay"]
idx=json.load(open(os.path.join(R,"los_drills_index.json")))
ents=idx if isinstance(idx,list) else next(v for v in idx.values() if isinstance(v,list))
nd=sum(len(g["questions"]) for e in ents
       for g in json.load(open(os.path.join(R,e["filename"]+".json")))["drills"])
master=json.load(open(os.path.join(R,"los_master.json")))
allk={l["id"] for a in master["areas"] for rd in a["readings"] for l in rd["los"]}
tb=collections.defaultdict(int)
for q in es:
    for l in q.get("candidate_los") or []: tb[l]+=1
tagged=sum(1 for l in allk if tb.get(l))
ungradeable=sum(1 for q in qs if q.get("type")=="mc" and
                not (isinstance(q.get("options"),dict) and q.get("correct") in q["options"]))
print(f"bank {len(qs)} (mc {mc}, essay {len(es)})  drills {nd}  total {len(qs)+nd}")
print(f"tagged LOS {tagged}   ungradeable MC {ungradeable}")
if ungradeable: sys.exit("REFUSING: ungradeable MC present; the suite pins that at 0")
def n(v): return f"{v:,}".replace(",","_") if v>=1000 else str(v)
src=open(SW).read(); out=src; changed=[]
for pat,new in [(r"(XCTAssertEqual\(qs\.count, )(\d+)(\))", n(len(qs))),
                (r"(\.mc \}\.count, )(\d+)(\))", n(mc)),
                (r"(\.essay \}\.count, )(\d+)(\))", n(len(es))),
                (r"(content\.totalQuestions, )([\d_]+)(\))", n(len(qs))),
                (r"(content\.totalBankAndDrillQuestions, )([\d_]+)(\))", n(len(qs)+nd)),
                (r"(tagged\.count, )([\d_]+)(\))", n(tagged))]:
    hits=list(re.finditer(pat,out))
    if len(hits)!=1: sys.exit(f"REFUSING: {pat!r} matched {len(hits)} times")
    old=hits[0].group(2)
    if old!=new: changed.append(f"  {hits[0].group(1).strip()} {old} -> {new}")
    out=out[:hits[0].start(2)]+new+out[hits[0].end(2):]
print("\n".join(changed) if changed else "nothing to change")
if "--write" in sys.argv and changed:
    open(SW,"w").write(out); print(f"\nWROTE {SW}")
elif changed: print("\ndry run; pass --write")
