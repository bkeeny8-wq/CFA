# Drill house style

The target is the style CFA Institute writes item-set questions in. You do not
have to guess at it: `CFAL3/Resources/question_bank.json` holds 270 real-format
questions in this repo, and every rule below was read off them rather than
invented. `scripts/drill_style_lint.py --bank` scores that file; 96% of its
questions break no rule. The same linter scores the LOS drills at 23%.

## What a real option looks like

```
Based on how the Taylor rule is applied by Li's team, the central bank's
estimated optimal short-term real rate is closest to:
    A. 1.5%.
    B. 2.0%.
    C. 2.8%.

Of Kumar's three points regarding interest rate linkages among countries
proposed for the new fund, she is least likely correct with respect to bond
yields in:
    A. Chile.
    B. Denmark.
    C. Singapore and Sweden.
```

Median option length in that file is **18 characters**. Mean 27. The 90th
percentile is 62. The longest option in the whole bank is 165.

Median option length in the LOS drills is **97 characters**, and the correct
option runs to 125 against the distractors' 91.

## The rules

1. **An option is the candidate answer and nothing else.** Not the reasoning,
   not the arithmetic, not a restatement of the stem. If the option explains
   why it is right, it is wrong.

2. **One sentence or fragment.** Never two. The generator's second sentence
   ("That specification would be used as-is, with no forward-looking overlay")
   appears on 901 distractors and on zero correct answers, which makes it a
   working answer key — drop the two-sentence option and take the longest of
   what is left and you score 74% without reading a word.

3. **No equations and no worked arithmetic**, in options or in stems. Not
   `=`, not `1,250 × (18² − 20²)`, not a formula name like `Settlement_T`.
   A computational item's options are the three candidate *values*:
   `A. $2,500 paid.` `B. $95,000 paid.` `C. $95,000 received.`
   The formula belongs in the rationale, where the learner reads it after
   committing to an answer.

4. **No capitals for emphasis.** Not NOT, not HIGHER, not SHORT. CFA Institute
   italicises *least likely* and stops there. Abbreviations the item defines
   are fine and ordinary — SPP, GIPS, IPS, QUINCO — the test is whether the
   word is an ordinary English word being shouted.

5. **Target under 120 characters, aim far shorter.** If three options cannot be
   said briefly, the stem is carrying too little and should carry more.

6. **All three options open the same way** — all capitalised, or all lowercase
   continuations of a stem that ends in a colon. Exactly one lowercase option
   among three used to name the correct answer here 95% of the time.

7. **The three options are parallel**: same grammatical shape, same kind of
   thing. Three durations, or three countries, or three actions. Not one
   action, one justification and one formula — and above all, **not two
   qualitative claims and one set of figures**:

   ```
   A. Both portfolios gain.
   B. Both portfolios lose the same amount.
   C. Portfolio A −2.407% ($1,203,437 loss); Portfolio B −3.518% ($1,759,216 loss).
   ```

   Nobody has to know anything about yield curves to pick C. That shape fires
   on 333 drills and names the key **78.7%** of the time. In the case bank it
   fires on 4 and names the key **0** times. Either all three options carry
   figures or none of them do.

8. **The stem carries the setup and ends with the CFA qualifier** — *is most
   likely*, *is closest to*, *best describes*, *is least likely*, *is most
   appropriate*. It may hold data. It may not hold a worked calculation.

   It also has to be a **sentence**. Two shapes both qualify — the verb can sit
   after the qualifier, or before it:

   ```
   Explicit trading costs most likely include:
   Santos is short a variance swap. At expiration, Santos most likely:
   ```

   Neither is a defect. What is a defect is neither: `The LDI Model most
   likely:` and `Market impact (price impact) most likely:` are headings with
   a colon after them. 693 drill stems are built that way, against 1 of the
   case bank's 270.

9. **The item must be answerable from the item.** A drill has no vignette —
   the data model has no exhibit field and the app shows one question at a
   time — so "In Example 14 scenario analysis…" points at a table the learner
   cannot open. 340 drills do this. Citations like *According to the CFA
   Institute curriculum*, *Per Example 12* and *the curriculum states* are the
   same failure in milder form. They belong in the rationale, after the
   learner has committed.

   The case bank cites exhibits constantly and is right to: 38 of its 63 cases
   carry their own vignette. Drills have nothing to cite.

## Reframing an item that points outside itself

Rules 1–8 are style: the substance is preserved and only the wording changes.
Rule 9 sometimes cannot be met that way. If the answer depends on a table you
cannot reproduce in a line or two, you have three moves, in order of
preference:

1. **Inline the data.** If the figures that matter fit in the stem, put them
   there and the item is self-contained.
2. **Ask the conceptual question instead.** The yield-curve item above is
   really asking whether a barbell underperforms a bullet of the same duration
   under a bear steepening. Asked that way it needs no table at all, it tests
   the same LOS, and it is a better question — the exam asks for the direction
   far more often than it asks for the fourth decimal place.
3. **Keep the arithmetic but supply every input.** Only when the computation
   itself is the point of the LOS.

A reframe changes what the item asks, so it is held to a different standard
than a restatement: the LOS must still be the one being tested, the key must
still sit in its stored slot, and the reframed question must be answerable and
unambiguous. Mark it `reframed` so the checker knows which standard applies.
Do not reframe an item that is already self-contained.

## What must not change

- **`correct` keeps its letter.** Option B stays the answer if it was the
  answer. Scheduling history and flags are keyed to the question, and a moved
  key silently invalidates every past review.
- **The substance of each option.** The correct option makes the same claim it
  made before, said tersely. Each distractor stays wrong *for the same reason*
  it was wrong before — its rationale still has to describe it.
- **Every other field**: `id`, `number`, `primary_los`, `reading_id`,
  `area_id`, `difficulty`, `needs_calculator`, `curriculum_ref`.

## Rationales

Rationales are where the explanation goes, and they should get longer, not
shorter, as the options get shorter. Clean them of:

- `Full statement:` prefixes — a generator artefact, on 1,902 questions
- `Correct.` / `Incorrect.` openers — the app already shows which is which
- capitals for emphasis
- `Per Example 12:` and similar citations of a source the learner cannot see

Keep the formula, the arithmetic and the reasoning. That material is correct
and it is the reason the drills are worth fixing rather than discarding.
