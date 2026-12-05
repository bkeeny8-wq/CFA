#!/usr/bin/env python3
"""Add thousands separators (1500000 -> 1,500,000) to numbers in the app's
bundled display text.

Only display fields are touched (stems, vignettes, options, rationales, model
answers, flashcards, notes, playbook text). IDs, dates, source names and the
machine-evaluated `check` formulas are left alone.

A 4-digit number from 1800 to 2099 is read as a year unless the text around it
says it is an amount: a currency before it, a decimal part (1980.00), a unit
after it ("2000 contracts", "1900 million") or an arithmetic operator beside it
("2500 x 0.45"). Index and standard names (Russell 1000, ISO 31000) are kept.

Usage: python3 scripts/add_thousands_separators.py [--check] [--report]
  --check   exit 1 if any file would change (for CI / after regenerating content)
  --report  print every change
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "CFAL3" / "Resources"

DISPLAY_KEYS = {
    "A", "B", "C", "D", "stem", "vignette", "model_answer", "front", "back",
    "text", "content", "explanation", "rationale", "answer", "prompt",
    "question", "solution", "note", "notes", "body", "summary", "detail",
    "why", "feedback", "example",
}

NUM = re.compile(r"(?<![\w.:#])(?<!\d,)(\d{4,})(?!\d|,\d|\.\d*[A-Za-z_])")
NAMES = re.compile(
    r"(?:Russell|Wilshire|ISO|Stoxx|STOXX|Nikkei|TOPIX|Rule|Section|Article|"
    r"Form|IAS|IFRS|ASC|SFAS|FAS|Regulation|Act|Code|Standard|Basel|Solvency|"
    r"Vol\.?|Volume|page|pages|p\.|pp\.|S&P|S & P)\s*$"
)
MONTH_BEFORE = re.compile(
    r"\b(?:January|February|March|April|May|June|July|August|September|"
    r"October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Sept|Oct|Nov|"
    r"Dec|FY|fiscal|year-end)\s*$|\b(?:end|mid)-$|\($"
)
YEAR_BEFORE = re.compile(
    r"\b(?:early|late|since|until|in|of|from|through|during|by|before|after)\s+$"
)
AMOUNT_WORD_AFTER = re.compile(
    r"^\s+(?:shares|contracts|units|bonds|million|billion|thousand|trillion|"
    r"dollars|euros|bps|basis points|names|constituents)\b"
)
# Read as names, never amounts: US tax Form 1099.
KEEP = {"1099"}
CURRENCY_BEFORE = re.compile(
    r"(?:[$€£¥]|\b(?:USD|EUR|GBP|JPY|CHF|CAD|AUD|NZD|HKD|SGD|CNY|INR|SEK|NOK|"
    r"DKK|MXN|BRL|ZAR|KRW)\s?)\s*-?$"
)
OPERATOR = re.compile(r"(?:^|\s)(?:[x×*/+=−–-]|times)\s*$")
UNIT_AFTER = re.compile(
    r"^(?:\.\d|\s*(?:[x×*/+−]\s|-\s|times\b)|\s+(?:shares?|contracts?|units?|"
    r"bonds?|options?|futures|puts?|calls?|lots?|million|billion|thousand|trillion|"
    r"dollars?|euros?|pounds?|yen|francs?|bps?|basis|per\b|in\s+(?:cash|fees)))"
)


def is_year(text, start, end, digits):
    if len(digits) != 4 or not 1800 <= int(digits) <= 2099:
        return False
    before, after = text[max(0, start - 12):start], text[end:end + 25]
    if MONTH_BEFORE.search(text[max(0, start - 12):start]):
        return True
    if AMOUNT_WORD_AFTER.match(text[end:end + 25]):
        return False
    if YEAR_BEFORE.search(text[max(0, start - 12):start]):
        return True
    if CURRENCY_BEFORE.search(before) or re.search(r",\s+or\s+$", before) or OPERATOR.search(before):
        return False
    if UNIT_AFTER.match(after):
        return False
    return True


def group(digits):
    return f"{int(digits):,}" if not digits.startswith("0") else digits


def format_text(text, log=None):
    def sub(m):
        digits = m.group(1)
        start, end = m.span(1)
        if digits in KEEP or NAMES.search(text[max(0, start - 14):start]):
            return digits
        if is_year(text, start, end, digits):
            return digits
        new = group(digits)
        if log is not None and new != digits:
            log.append(text[max(0, start - 35):start] + "[" + new + "]" + text[end:end + 20])
        return new
    return NUM.sub(sub, text)


def walk(node, key=None, log=None):
    if isinstance(node, dict):
        return {k: walk(v, k, log) for k, v in node.items()}
    if isinstance(node, list):
        return [walk(v, key, log) for v in node]
    if isinstance(node, str) and key in DISPLAY_KEYS:
        return format_text(node, log)
    return node


def main():
    check, report = "--check" in sys.argv, "--report" in sys.argv
    changed = []
    for path in sorted(ROOT.rglob("*.json")):
        raw = path.read_text(encoding="utf-8")
        data = json.loads(raw)
        log = []
        new = walk(data, log=log)
        if new == data:
            continue
        changed.append((path, len(log)))
        if report:
            for line in log:
                print(f"{path.name}: {line!r}")
        if not check:
            indent = 2 if "\n  " in raw[:200] else None
            out = json.dumps(new, ensure_ascii=False, indent=indent)
            if raw.endswith("\n"):
                out += "\n"
            path.write_text(out, encoding="utf-8")
    for path, n in changed:
        print(f"{'would change' if check else 'updated'} {path.name}: {n} numbers", file=sys.stderr)
    if check and changed:
        sys.exit(1)


if __name__ == "__main__":
    main()
