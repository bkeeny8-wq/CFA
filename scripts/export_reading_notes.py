#!/usr/bin/env python3
"""Write each reading's notes out as a plain text file.

For feeding one reading at a time to a tool that makes audio from documents
(NotebookLM's Audio Overview, or anything similar). One file per reading,
because an overview built from all 36 at once is an overview of nothing.

The notes live in CFAL3/Resources/reading_notes.json as one JSON blob, which
no upload box will take. This unpacks them, in curriculum order, with a header
giving the title, topic area and the reading's own orientation line so the tool
knows what it is looking at.

    python3 -I scripts/export_reading_notes.py [--out DIR]

Output is regenerable and gitignored; the source of truth stays the JSON.
"""
import argparse, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "CFAL3", "Resources")


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


# Episode numbers are curriculum positions, and Brandon's audio files carry
# them. The two institutional case studies left the app on 8 December 2026;
# their positions stay reserved so every later reading keeps its number.
RETIRED_SLOTS = {12: "case_study_in_portfolio_management_institutional_swf",
                 36: "case_study_in_portfolio_management_institutional_endowment"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "audio-sources"),
                    help="directory to write into (default: audio-sources/)")
    args = ap.parse_args()

    notes = {r["reading_id"]: r
             for r in json.load(open(os.path.join(RES, "reading_notes.json")))["readings"]}
    master = json.load(open(os.path.join(RES, "los_master.json")))

    # Curriculum order, so the files sort the way the syllabus runs rather
    # than alphabetically. Anything the master does not list still gets
    # written, after the rest, rather than silently dropped.
    ordered, seen = [], set()
    for area in master["areas"]:
        for reading in area["readings"]:
            rid = reading.get("reading_id") or reading.get("id")
            if rid in notes and rid not in seen:
                ordered.append(rid)
                seen.add(rid)
    leftovers = [r for r in notes if r not in seen]
    ordered += leftovers
    for slot, rid in sorted(RETIRED_SLOTS.items()):
        ordered.insert(slot - 1, rid)

    os.makedirs(args.out, exist_ok=True)
    total_words = 0
    for i, rid in enumerate(ordered, 1):
        if rid not in notes:
            continue                      # a retired slot
        r = notes[rid]
        title = r.get("title", rid)
        header = [title]
        if r.get("topic_area"):
            header.append(f"Topic area: {r['topic_area']}")
        header.append(f"CFA Level 3 reading notes — {rid}")
        if r.get("orientation"):
            header.append("")
            header.append(r["orientation"])
        body = "\n".join(header) + "\n\n" + r["content"] + "\n"

        name = f"{i:02d}-{slug(title)[:60]}.txt"
        with open(os.path.join(args.out, name), "w") as f:
            f.write(body)
        words = len(r["content"].split())
        total_words += words
        flag = "  <- not in los_master" if rid in leftovers else ""
        print(f"  {name:68} {words:6,} words{flag}")

    print(f"\n{len(ordered)} files in {args.out}")
    print(f"{total_words:,} words total, about {total_words/150/60:.1f} hours read aloud")


if __name__ == "__main__":
    main()
