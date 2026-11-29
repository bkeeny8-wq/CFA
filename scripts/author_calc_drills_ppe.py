#!/usr/bin/env python3
"""Author computational drills for portfolio_performance_evaluation.

Each drill carries `check`: a lambda recomputing the keyed value from the stem's
own figures. The script asserts the keyed option matches it, so an arithmetic
slip fails here rather than reaching the corpus.
"""
import json, re, sys

R = "CFAL3/Resources/"
FILE = R + "los_drills_r13.json"
RID = "portfolio_performance_evaluation"

# (los_letter, id_suffix, stem, {letter: text}, correct, {letter: rationale}, check, expected_str)
D = []

D.append(("e", 8,
 "A manager's portfolio holds 45% in equities against a benchmark weight of 35%. "
 "The benchmark return on equities over the period is 8.0%. Under the Brinson "
 "model, the allocation effect from the equity decision is closest to:",
 {"A": "0.80%.", "B": "2.80%.", "C": "3.60%."}, "A",
 {"A": "The allocation effect isolates the weighting decision, so it is the weight "
       "difference times the benchmark return: 0.10 of 8.0% gives 0.80%. The manager's "
       "own equity return plays no part, because selection is measured separately.",
  "B": "2.80% applies the benchmark weight of 35% to the benchmark return. That measures "
       "the benchmark's own contribution from equities, not the effect of the manager "
       "choosing to deviate from it.",
  "C": "3.60% applies the portfolio weight of 45% to the benchmark return. The allocation "
       "effect rests on the gap between the two weights, not on the portfolio weight itself."},
 lambda: (0.45 - 0.35) * 8.0, "0.80"))

D.append(("e", 9,
 "A portfolio holds 25% in bonds against a benchmark weight of 30%. The portfolio "
 "returns 5.2% on its bonds while the benchmark bond sector returns 4.4%. Under the "
 "Brinson model, the selection effect from the bond sector is closest to:",
 {"A": "0.20%.", "B": "0.24%.", "C": "0.80%."}, "B",
 {"A": "0.20% weights the return difference by the portfolio weight of 25%. Selection is "
       "weighted at the benchmark weight, which holds the allocation decision constant so "
       "that only security choice is measured.",
  "B": "Selection weights the manager's return advantage by the benchmark weight: 0.30 of "
       "the 0.8 percentage point gap gives 0.24%. Using the benchmark weight strips the "
       "allocation decision out of the figure.",
  "C": "0.80% is the raw return difference with no weight applied. A sector worth less than "
       "a third of the benchmark cannot contribute its full return gap to the total."},
 lambda: 0.30 * (5.2 - 4.4), "0.24"))

D.append(("e", 10,
 "A portfolio holds 40% in a sector against a benchmark weight of 30%. The portfolio "
 "earns 7.5% in that sector against the benchmark's 6.0%. Under the Brinson model with "
 "a separate interaction term, the interaction effect is closest to:",
 {"A": "0.45%.", "B": "1.50%.", "C": "0.15%."}, "C",
 {"A": "0.45% weights the return gap by the benchmark weight of 30%, which is the selection "
       "effect rather than interaction. Interaction turns on the weight difference.",
  "B": "1.50% is the unweighted return difference. Interaction scales that gap by how far "
       "the manager's weight departed from the benchmark's.",
  "C": "Interaction is the product of both decisions: the 0.10 weight difference times the "
       "1.5 percentage point return gap gives 0.15%. It credits the manager for overweighting "
       "a sector in which they also picked well."},
 lambda: (0.40 - 0.30) * (7.5 - 6.0), "0.15"))

D.append(("e", 11,
 "A portfolio holds 50% in a sector against a benchmark weight of 40%. That sector "
 "returns 9.0% in the benchmark while the total benchmark returns 6.5%. Under the "
 "Brinson-Fachler model, the allocation effect is closest to:",
 {"A": "0.25%.", "B": "0.90%.", "C": "2.50%."}, "A",
 {"A": "Brinson-Fachler measures the sector return against the total benchmark, so the "
       "allocation effect is the 0.10 weight difference times the 2.5 percentage point "
       "excess: 0.25%. Overweighting only helps if the sector beats the whole benchmark.",
  "B": "0.90% multiplies the weight difference by the sector's own 9.0% return, which is the "
       "original Brinson treatment. That rewards overweighting any sector with a positive "
       "return, even one lagging the benchmark as a whole.",
  "C": "2.50% is the sector's excess over the total benchmark with no weighting. The effect "
       "has to be scaled by how far the manager deviated."},
 lambda: (0.50 - 0.40) * (9.0 - 6.5), "0.25"))

D.append(("n", 10,
 "A fund returns 11.0% against a minimum acceptable return of 4.0%. Its downside "
 "deviation is 7.0%, its total standard deviation is 14.0%, and the risk-free rate is "
 "2.0%. The Sortino ratio is closest to:",
 {"A": "0.50.", "B": "1.00.", "C": "1.29."}, "B",
 {"A": "0.50 divides the excess over the minimum acceptable return by total standard "
       "deviation. Sortino's denominator is downside deviation, which counts only returns "
       "below the threshold and ignores upside volatility.",
  "B": "Sortino divides the return above the minimum acceptable return by downside deviation: "
       "7.0 percentage points over 7.0% gives 1.00. Both parts of the ratio are measured "
       "against the same threshold.",
  "C": "1.29 measures excess return over the risk-free rate instead of the minimum acceptable "
       "return. Sortino is built around the threshold the investor actually cares about, which "
       "here is 4.0%."},
 lambda: (11.0 - 4.0) / 7.0, "1.00"))

D.append(("n", 11,
 "A manager delivers alpha of 2.4% with nonsystematic risk of 6.0%. The portfolio's "
 "total standard deviation is 12.0%. The appraisal ratio is closest to:",
 {"A": "0.20.", "B": "2.50.", "C": "0.40."}, "C",
 {"A": "0.20 divides alpha by total standard deviation. The appraisal ratio uses only the "
       "residual risk the manager took on in pursuit of that alpha, not the whole of the "
       "portfolio's volatility.",
  "B": "2.50 inverts the ratio, dividing residual risk by alpha. The measure asks how much "
       "alpha was earned per unit of risk, so alpha belongs on top.",
  "C": "The appraisal ratio is alpha over nonsystematic risk: 2.4% over 6.0% gives 0.40. "
       "Using residual rather than total risk isolates the part of volatility attributable "
       "to the manager's active bets."},
 lambda: 2.4 / 6.0, "0.40"))

D.append(("n", 12,
 "In rising markets a fund returns 9.0% while its benchmark returns 12.0%. In falling "
 "markets the fund returns -6.0% against the benchmark's -10.0%. The fund's downside "
 "capture is closest to:",
 {"A": "0.60.", "B": "0.75.", "C": "1.25."}, "A",
 {"A": "Downside capture is the fund's down-market return over the benchmark's: -6.0% over "
       "-10.0% gives 0.60. The fund fell only 60% as far as its benchmark, which is the "
       "mark of effective downside protection.",
  "B": "0.75 is the upside capture, taken from the rising-market figures. The question asks "
       "what share of the benchmark's decline the fund absorbed.",
  "C": "1.25 is the capture ratio, upside capture divided by downside capture. That combines "
       "both halves into one figure rather than reporting the downside alone."},
 lambda: -6.0 / -10.0, "0.60"))

D.append(("n", 13,
 "A fund reports upside capture of 1.10 and downside capture of 0.88. Its capture ratio "
 "is closest to:",
 {"A": "0.80.", "B": "1.25.", "C": "0.22."}, "B",
 {"A": "0.80 inverts the ratio, putting downside capture over upside. A fund that gains more "
       "than its benchmark and falls less should show a capture ratio above 1.0, not below.",
  "B": "The capture ratio is upside capture over downside capture: 1.10 over 0.88 gives 1.25. "
       "Above 1.0 means the fund's convexity works in the investor's favour.",
  "C": "0.22 subtracts one capture figure from the other. The ratio is a quotient, which keeps "
       "the result scale-free and comparable across funds."},
 lambda: 1.10 / 0.88, "1.25"))

D.append(("n", 14,
 "A portfolio peaks at a value of 128.0 and subsequently falls to a trough of 96.0 before "
 "recovering. Its maximum drawdown is closest to:",
 {"A": "-33.3%.", "B": "25.0%.", "C": "-25.0%."}, "C",
 {"A": "-33.3% divides the 32.0 point fall by the trough value of 96.0. Drawdown is measured "
       "against the peak, because that is the capital the investor had before the decline.",
  "B": "25.0% has the right magnitude but the wrong sign. Drawdown is reported as a loss, and "
       "stating it as a positive return would read as a gain.",
  "C": "Drawdown runs from peak to trough over the peak: a fall of 32.0 from 128.0 gives "
       "-25.0%. The peak is the reference point because it is the high-water mark the loss "
       "is measured from."},
 lambda: (96.0 - 128.0) / 128.0 * 100, "-25.0"))

D.append(("p", 6,
 "A manager records an information ratio of 0.50 over a 16-year record. Using the "
 "approximation that the t-statistic is the information ratio times the square root of "
 "the number of years, the t-statistic is closest to:",
 {"A": "2.00.", "B": "8.00.", "C": "0.13."}, "A",
 {"A": "The t-statistic is the information ratio times the square root of the record length: "
       "0.50 times 4 gives 2.00. Sixteen years is just enough for a 0.50 information ratio to "
       "reach conventional significance.",
  "B": "8.00 multiplies by the number of years rather than its square root. Statistical "
       "confidence grows with the square root of the sample, not in proportion to it.",
  "C": "0.13 divides by the square root instead of multiplying. A longer record makes an "
       "information ratio more convincing, so the t-statistic has to rise with time."},
 lambda: 0.50 * (16 ** 0.5), "2.00"))

D.append(("p", 7,
 "A manager produces annual alpha of 1.8% against a tracking error of 3.0% over a "
 "25-year record. Using the approximation that the t-statistic is the information ratio "
 "times the square root of the number of years, the t-statistic is closest to:",
 {"A": "0.60.", "B": "3.00.", "C": "15.00."}, "B",
 {"A": "0.60 is the information ratio itself, alpha over tracking error. It has to be scaled "
       "by the square root of the record length before it can be read as a significance test.",
  "B": "The information ratio is 1.8% over 3.0%, or 0.60, and the t-statistic is that times "
       "the square root of 25: 0.60 times 5 gives 3.00. A quarter-century of this alpha is "
       "convincing evidence of skill.",
  "C": "15.00 multiplies the information ratio by the 25 years rather than by their square "
       "root, which overstates the confidence a record of that length can support."},
 lambda: (1.8 / 3.0) * (25 ** 0.5), "3.00"))

D.append(("p", 8,
 "A portfolio returns 10.4% against a benchmark return of 8.9%. Its tracking error is "
 "2.5% and its total standard deviation is 12.5%. The information ratio is closest to:",
 {"A": "0.12.", "B": "1.50.", "C": "0.60."}, "C",
 {"A": "0.12 divides active return by total standard deviation. The information ratio's "
       "denominator is tracking error, the volatility of the active return itself.",
  "B": "1.50% is the active return before any risk adjustment. On its own it says nothing "
       "about how much benchmark-relative risk was run to earn it.",
  "C": "The information ratio is active return over tracking error: 1.5 percentage points "
       "over 2.5% gives 0.60. It measures active return per unit of the risk taken to "
       "pursue it."},
 lambda: (10.4 - 8.9) / 2.5, "0.60"))

# ---- verify every keyed answer against its own recomputation ----
fail = 0
for letter, num, stem, opts, correct, rats, check, expected in D:
    got = check()
    keyed = opts[correct]
    m = re.search(r"-?\d+\.?\d*", keyed)
    keyed_num = float(m.group())
    if abs(got - keyed_num) > 0.006:
        print(f"ARITHMETIC FAIL {letter}/{num}: recomputed {got:.4f}, keyed {keyed_num}")
        fail += 1
    if f"{got:.2f}".rstrip("0").rstrip(".") != expected.rstrip("0").rstrip(".") and abs(got - float(expected)) > 0.006:
        print(f"EXPECTED MISMATCH {letter}/{num}: {got:.4f} vs {expected}")
        fail += 1
    assert set(opts) == {"A", "B", "C"}, (letter, num)
    assert set(rats) == {"A", "B", "C"}, (letter, num)
    for t in opts.values():
        assert "=" not in t, ("equation", t)
        assert len(t) <= 120, ("too_long", t)
        assert any(c.isdigit() for c in t), ("needs digit", t)
    lower = {t[:1].islower() for t in opts.values()}
    assert len(lower) == 1, ("inconsistent_case", opts)
if fail:
    sys.exit(f"\n{fail} arithmetic problem(s) - nothing written")
print(f"all {len(D)} drills recomputed clean; keys "
      f"A={sum(1 for d in D if d[4]=='A')} B={sum(1 for d in D if d[4]=='B')} "
      f"C={sum(1 for d in D if d[4]=='C')}")

# ---- insert ----
bundle = json.load(open(FILE))
groups = {g["los_letter"]: g for g in bundle["drills"]}

existing = [q["id"] for g in bundle["drills"] for q in g["questions"]]
nextn = max((int(m.group(1)) for i in existing
             if (m := re.match(r"r19_ppe_calc_q(\d+)$", i))), default=0) + 1

# every new number must be free within its group
for letter, num, *_ in D:
    taken = {q["number"] for q in groups[letter]["questions"]}
    assert num not in taken, f"number {num} already used in group {letter}"

for i, (letter, num, stem, opts, correct, rats, check, expected) in enumerate(D):
    g = groups[letter]
    qid = f"r19_ppe_calc_q{nextn + i}"
    assert qid not in existing, qid
    g["questions"].append({
        "id": qid,
        "number": num,
        "stem": stem,
        "options": opts,
        "correct": correct,
        "rationales": rats,
        "type": "mc",
        "primary_los": g["los_id"],
        "reading_id": RID,
        "area_id": g["area_id"],
        "difficulty": "medium",
        "curriculum_ref": g["reading_name"],
        "data_quality": "ok",
        "data_quality_flags": [],
        "needs_calculator": True,
    })

ids = [q["id"] for g in bundle["drills"] for q in g["questions"]]
assert len(ids) == len(set(ids)), "duplicate id introduced"
total = len(ids)
if "--write" in sys.argv:
    json.dump(bundle, open(FILE, "w"), indent=2, ensure_ascii=False)
    open(FILE, "a").write("\n")
    print(f"WROTE {FILE}: {total} questions in this reading "
          f"(ids r19_ppe_calc_q{nextn}..q{nextn + len(D) - 1})")
else:
    print(f"dry run OK: would write {len(D)} drills, "
          f"ids r19_ppe_calc_q{nextn}..q{nextn + len(D) - 1}, "
          f"reading would hold {total} questions")
