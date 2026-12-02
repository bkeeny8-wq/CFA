#!/usr/bin/env python3
"""Put the atomised flashcards back together: 2,997 cards -> 449.

scripts/atomize_flashcards.py split long bullet backs into one card per
bullet, so that an SRS rating meant one idea rather than ten. The goal was
right and the execution was not: it split the BACK and copied the WHOLE FRONT
onto every atom. The result asks for everything and answers one thing --

    front: "...what are the seven steps of the framework?   part 2 of 10"
    back:  "- 1. Specify the set of expectations needed..."

-- so you recall all seven, see one, and have to rate yourself on a question
you actually got right. Then you get it again, nine more times. Every one of
the 2,997 cards shares its front with its siblings; there are 449 real
questions underneath.

Two ways out: rewrite 2,997 fronts so each asks for its own atom, or put the
backs back together. This is the second. For Level 3, "name all seven steps"
is closer to what the exam asks than "name step 2" anyway.

The original card's id has no _pN suffix -- atomize kept it for the first atom
precisely so progress would still match -- so collapsing onto it preserves the
SRS history of all 449. The other 2,548 FlashcardProgress rows are left
orphaned in the store; nothing serves them and nothing breaks.

    python3 -I scripts/collapse_flashcard_atoms.py [--write]
"""
import argparse, collections, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PATH = os.path.join(ROOT, "CFAL3", "Resources", "flashcards.json")

PART = re.compile(r"part\s*(\d+)\s*of\s*(\d+)", re.I)


def front_key(front):
    """The question with its part label and whitespace removed."""
    return re.sub(r"\s+", " ", PART.sub("", front or "")).strip()


def part_index(front):
    m = PART.search(front or "")
    return int(m.group(1)) if m else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    blob = json.load(open(PATH))
    cards = blob["cards"] if isinstance(blob, dict) and "cards" in blob else blob

    groups = collections.OrderedDict()
    for c in cards:
        groups.setdefault(front_key(c.get("front", "")), []).append(c)

    problems = []
    collapsed = []
    for key, atoms in groups.items():
        atoms.sort(key=lambda c: part_index(c.get("front", "")))

        # The original, un-suffixed id carries the SRS history.
        originals = [c for c in atoms if not re.search(r"_p\d+$", c["id"])]
        if len(originals) != 1:
            problems.append(f"{len(originals)} un-suffixed ids in group: {key[:60]}")
            continue
        base = originals[0]

        m = PART.search(atoms[0].get("front", "") or "")
        if m and int(m.group(2)) != len(atoms):
            problems.append(
                f"group says 'of {m.group(2)}' but holds {len(atoms)}: {key[:60]}")
            continue

        backs = [(c.get("back") or "").strip() for c in atoms]
        if any(not b for b in backs):
            problems.append(f"empty back in group: {key[:60]}")
            continue

        card = dict(base)
        card["front"] = key
        card["back"] = "\n".join(backs)
        collapsed.append(card)

    print(f"{len(cards):,} cards -> {len(collapsed):,} after collapsing")
    sizes = collections.Counter(len(a) for a in groups.values())
    print(f"group sizes: {dict(sorted(sizes.items()))}")
    words = sorted(len(c["back"].split()) for c in collapsed)
    print(f"back length: median {words[len(words)//2]} words, "
          f"max {words[-1]}, min {words[0]}")
    ids = [c["id"] for c in collapsed]
    print(f"ids unique: {len(ids) == len(set(ids))}  "
          f"(all keep their original id, so SRS history survives)")
    print(f"fronts still carrying a part label: "
          f"{sum(1 for c in collapsed if PART.search(c['front']))}")

    if problems:
        print(f"\n{len(problems)} PROBLEM(S) — nothing written:")
        for p in problems[:20]:
            print("   -", p)
        sys.exit(1)

    if not args.write:
        print("\ndry run; pass --write to apply")
        return

    if isinstance(blob, dict) and "cards" in blob:
        blob["cards"] = collapsed
        out = blob
    else:
        out = collapsed
    with open(PATH, "w") as f:
        json.dump(out, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"\nWROTE {PATH}")


if __name__ == "__main__":
    main()
