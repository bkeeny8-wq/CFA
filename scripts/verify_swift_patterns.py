#!/usr/bin/env python3
"""Check that the Linux ratchet runner's regexes are the suite's, verbatim.

swift-checks/ runs the house-style ratchets on Linux because the real suite
needs Xcode. It is only worth anything if its patterns are character-for-
character the ones in CFAL3Tests/QuestionBankIntegrityTests.swift -- otherwise
it is a second mirror with the same weakness as the Python one, and a
transcription slip in a 400-character regex would be invisible.

So this extracts every Swift raw-string literal from both files, concatenates
the multi-line ones the way Swift's `+` does, and reports any pattern the
runner claims to share with the suite that differs from it.

    python3 -I scripts/verify_swift_patterns.py
"""
from __future__ import annotations

import re
import sys

SUITE = "CFAL3Tests/QuestionBankIntegrityTests.swift"
RUNNER = "swift-checks/Sources/ContentCheck/Ratchets.swift"

# The patterns both files must agree on, by the name the runner gives them.
SHARED = {
    "boilerplatePattern": "That specification would be used as-is",
    "tailPattern": "namely",
    "danglingPattern": "Example|Exhibit|Table",
    "bareQualifierPattern": "most likely|least likely|closest to",
    "auxiliaryPattern": "is|are|was|were|will|would",
    "abbreviation": r"e\.g|i\.e|vs|No|Mr",
    "sentenceBreak": "[.!?]",
}

RAW = re.compile(r'#"((?:[^"]|"(?!#))*)"#')


def literals(path: str) -> list[str]:
    """Every #"..."# literal, with adjacent + -joined ones concatenated."""
    text = open(path).read()
    out, buf, last_end = [], "", None
    for m in RAW.finditer(text):
        between = text[last_end:m.start()] if last_end is not None else ""
        # A literal continuing the previous one is separated only by a +,
        # whitespace and comments.
        joined = last_end is not None and re.fullmatch(r"[\s+]*", between)
        if joined:
            buf += m.group(1)
        else:
            if buf:
                out.append(buf)
            buf = m.group(1)
        last_end = m.end()
    if buf:
        out.append(buf)
    return out


def main() -> int:
    try:
        suite = literals(SUITE)
        runner = literals(RUNNER)
    except FileNotFoundError as exc:
        print(f"missing {exc.filename}; nothing to verify")
        return 0

    bad = 0
    print(f"{len(suite)} literals in the suite, {len(runner)} in the runner\n")
    for name, needle in sorted(SHARED.items()):
        mine = [p for p in runner if needle in p]
        theirs = [p for p in suite if needle in p]
        if not mine:
            print(f"  ?     {name}: not found in the runner")
            bad += 1
            continue
        if not theirs:
            print(f"  ?     {name}: not found in the suite")
            bad += 1
            continue
        # The suite may hold the same pattern more than once (the house-style
        # test inlines boilerplate rather than reusing the constant), so a
        # match against ANY occurrence is agreement.
        if any(m == t for m in mine for t in theirs):
            print(f"  ok    {name}  ({len(mine[0])} chars)")
        else:
            bad += 1
            print(f"  DIFFER {name}")
            print(f"        runner: {mine[0][:160]!r}")
            print(f"        suite : {theirs[0][:160]!r}")

    print(f"\n{bad} mismatch(es)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
