# Drill rewrite pass — where it stands

The corpus is `CFAL3/Resources/los_drills_r*.json`: 3,168 multiple-choice
drills across 247 LOS groups — the 2,667 this pass rewrote, plus the 501 added
since it ran, nearly all computational drills. With the 534 bank questions the
app holds 3,774 questions, 1,044 of which need a calculator. This file records what has been
rewritten, what has been checked, and what is still outstanding, because the
work ran across several sessions in ephemeral containers and the scratchpad
does not survive.

## State: the rewrite and its audit are both complete

All 2,667 drills the pass covered are rewritten, applied and audited. Nothing
was held back. The 192 drills added since were authored in house style rather
than rewritten by this pass, and the measurements below cover all 2,859.

| pass | drills | sound | fatal | rate |
|---|---|---|---|---|
| sample of the first 2,290 | 200 | 194 | 6 | 3.0% |
| full run over the first 2,290 | 2,095 | 1,878 | 25 | 1.19% |
| group 5, the last 377 | 377 | 342 | 9 | 2.39% |

The first two passes overlap by 5 drills and their union is exactly the 2,290
applied then; group 5 is disjoint from both. **40 fatal findings, all repaired**
— 5 in `1eaf4ea`, 16 in `ddf6616`, 9 in `fad33df`, 1 in `5fb6c8f`, 9 in the
commit that added this table. 45 field changes over 33 questions, each recorded
with its grounds in `docs/drill_repairs_audit.json`. 239 style findings were
read and left alone.

One result worth not glossing: **group 5 was the only group verified AND
repaired before being applied, and its fatal rate came out higher than the
unverified 2,290's** (2.39% against 1.19%). The counts are small enough that
the intervals overlap, so this is not evidence the verify pass hurt — but it is
no evidence it helped either, and it should not be assumed to substitute for an
audit. The verifiers are the same kind of agent reading the same batch; only
the audit, which pairs before against after and is told the key, has ever found
these defects.

Corpus measurements, all from `scripts/drill_style_lint.py` and
`scripts/drill_ratchets.py`:

> **4 December 2026:** the 162 drills on the two case-study readings were
> removed on purpose (`scripts/remove_case_study_drills.py`). Those readings
> are practical application and are practised through vignette cases. The
> corpus is now 3,006 drills in 34 bundles; with the bank's 606 that is 3,612
> questions. Re-measured after the removal: keys 1,002 / 1,002 / 1,002, best
> knowledge-free strategy 0.4125 (from 0.4192), mixed option types 17 (from
> 18), answer-position transitions 0.3623 backward / 0.3612 forward / 0.2764
> same over 2,771 pairs, longest run 3. Computational drills are 559 of 3,006
> (18.6%), and 782 of 3,347 auto-graded items (23.4%). The figures below are
> the last full write-up and predate this.

- clean questions 3,103 / 3,168 (97.9%), from 341 of 2,667 (12.8%) before the
  pass — 65 drills carry a defect, 62 one and 3 two
- boilerplate, dangling references, over-long options and equations all at 0
- best knowledge-free strategy 0.4192, from 0.735
- keys 1,056 / 1,056 / 1,056; answer-position transitions 0.3632 backward /
  0.3608 forward / 0.2759 same over 2,921 pairs, longest run 3
- computational drills 573 of 3,168 (18.1%); the bank adds 223 calculator MC
  of 341, so 796 of the app's 3,509 auto-graded items (22.7%) are calculator
  work. An earlier figure of 1,044 of 3,774 (27.7%) counted essays as well,
  which overstates it: every essay carries `needs_calculator = true` because
  on an essay that flag means "not phone work", not "has arithmetic"

Recomputed over 3,168 drills. Four measurements of this corpus now exist:

| drills | clean | best strategy | keys |
|---|---|---|---|
| 2,667 | 2,598 (97.4%) | 0.4372 | 889 each |
| 2,859 | 2,794 (97.7%) | 0.4299 | 953 each |
| 3,096 | 3,031 (97.9%) | 0.4212 | 1,032 each |
| 3,168 | 3,103 (97.9%) | 0.4192 | 1,056 each |

**Every house-style ceiling is identical across all four** — the same 65 drills
carry the same 68 defects, so the 501 drills added since the pass introduced
none. The best knowledge-free strategy fell at every step, because a
computational stem carries its figures in the stem and its options are short
numerals, which dilutes the length cues the prose drills still carry: adding
computational items made the corpus harder to game, not easier.
`scripts/drill_ratchets.py` reads its expected values out of the Swift file, so
the two cannot disagree about a pinned count, and they agree on all six
surface-cue scores to four decimals.

## What is outstanding

**The Swift test suite has now been run.** On 2026-11-29, at `d255605`, on an
iPhone 17 simulator (iOS 26.5, built with macOS 27.2.1) — the first execution
of `CFAL3Tests/QuestionBankIntegrityTests.swift` in this work.

29 tests, 158 assertion sites: 27 passed and 2 failed, on three stale count
pins, all three corrected in the commit recording this. No ratchet moved. The
house-style ceilings, the length shares, the three key counts and the six
knowledge-free strategies all matched `scripts/drill_ratchets.py` and the Linux
port, so the mirror was faithful to the test.

The seven tests neither mirror could reach, because they run through
`ContentLoader` — the notes parser, the review-card universe, LOS and topic
resolution, and resource loading through `Bundle` at all — ran here for the
first time. Six passed outright; the seventh failed only on its stale pin.

The three pins were stale rather than defects, each left behind by a commit
that added content:

- `tagged.count` 149 → 152. "Add 37 compute-and-compare case questions" took
  the bank from 227 essays to 241, covering three LOS no essay had reached.
  No LOS lost an essay.
- PWM `.c` 6 → 8 and alts `.b` 6 → 7. Computational drills were filed into two
  of the seven groups. The original six drills are intact in both, and the
  whole-corpus 2,859 already counted the extras.

The nondeterminism fix is confirmed. Two runs over identical data returned the
same six strategy scores to four decimals — best 0.4299 (drop the two-sentence
option, then longest) against the 0.44 ceiling, shortest-option 0.2399 against
the 0.20 floor. The three Linux runs before the fix scored 0.4299, 0.4358 and
0.4334.

One thing to know before the next run: the suite prints nothing on a pass, and
`print` does not reach the console under Xcode 26, so scores are visible only
through a failure message. All three pre-fix Linux scores sat *under* the 0.44
ceiling, so comparing pass/fail across runs cannot by itself detect a return of
the Dictionary-order bug — the scores have to be read.

### The computational pass that followed

309 computational drills were then added in three waves, taking the corpus from
2,859 to 3,168 and computational drills from 264 to 573. They are parameterised
from the notes' own formula and worked lines, which is the only honest source:
a worked line carries its own ground truth, so a verifier can recompute the
stem independently. `scripts/calc_drill_gate.py` is the gate — it re-derives
every keyed answer from a `check` expression shipped with each drill, enforces
the eight house-style rules, and refuses the whole wave if any one drill fails.
It also refuses a drill whose stem is already in the corpus, after a wave was
nearly inserted twice from stale scratchpad files.

Two lessons worth keeping:

- **Authors cycle keys.** Each wrote keys A,B,C,A,B,C. A→B→C→A is a *forward*
  transition every time, so the forward share drifted 0.3463 → 0.3629 and one
  group hit a run of four against a ceiling of four.
  `scripts/rebalance_drill_keys.py` permutes the key letter among a pass's own
  drills, reassigning the same multiset so the global counts cannot move.
- **A pin that counts the wrong thing breaks on every legitimate change.**
  `testPreviouslyEmptyOfficialLOSHaveOriginalDrills` pinned seven whole-group
  counts, so each moved when a computational drill landed in its group: 6 →
  8/7, then 8/7 → 13/8, twice in one day, neither correction telling anyone
  anything. It now counts the six originally authored drills by their
  `_los_<letter>_q<n>` ids — later computational drills are named `_calc_q<n>`
  — so all seven pin at 6 and stay there. That is **stronger**, not looser:
  deleting an original while adding two calc drills to cover the hole left a
  plausible-looking group total under the old pin, and fails under this one.
  The `>= 6` floor still guards the group as a whole.

The third wave took a different tack, and it is the one worth reusing. By then
every reading had been drilled forward, so instead of new formulas it **inverted
the existing ones** — solve for the spread duration given a price fall, back out
the implied recovery rate from a settlement, find the breadth a target
information ratio needs, recover last period's volatility from a GARCH estimate,
derive the trough from a drawdown. It also took the **other side**: the trading
cost drills were almost all buys, so half that batch is sells, where the adverse
move is a price decline and the sign trap is genuinely different. Inversion and
side-switching are a second seam over the same material that do not reduce to
"the same formula with different numbers".

**The computational material is now spent.** Every reading with usable formula
content has been drilled forward and inverted, within the cap of two uses per
source line. Going further means one of three things: a third and fourth use of
the same line, which is where variety genuinely collapses; sourcing new worked
examples into `reading_notes.json` from the curriculum, which is a content job
rather than a generation one; or growing the bank, whose item-set questions are
84% computational and in real exam format. Note also that only 22 of the 247 LOS
use a computational verb, so the curriculum itself is mostly discuss / evaluate /
recommend; 27.6% calculator coverage is already well ahead of that mix.

## What the audit found, and why it could not be automated away

The dominant defect was a distractor that lost the word making it false:

    before   C. "Trailing-earnings weighting only."     false
    after    C. "Trailing-earnings weighting."          TRUE

Every mechanical check passes on that change. The key never moves, no negation
or antonym flips, the options stay distinct, and the house-style counts improve.
Only the answer is wrong. Three deterministic detectors were built to find this
class without an LLM, and all three were measured against the 16 known defects:

| detector | candidates | recall | precision |
|---|---|---|---|
| `drill_rewrite_drift.py` (antonyms, negation, numbers) | 2,760 | 5/16 | 0.2% |
| `drill_lost_limiter.py` (limiting word deleted) | 1,276 | 7/16 | 0.6% |
| `drill_orphan_rebuttal.py` (rationale rebuts a claim the option dropped) | 84 | 4/16 | 4.8% |
| limiter ∪ orphan | 1,319 | 8/16 | — |
| limiter ∩ orphan | 41 | 3/16 | 7.3% |

Best precision 7%, best recall 50%. The drift detector flags 1,581 of the
2,095 questions, which is 75% of the corpus, so its 5/16 is close to what
flagging everything would give — it is not a filter at all.

I then read all 41 candidates in the then-unaudited region by hand and cleared
every one. The audit later found a fatal defect among them, and the lesson is
worth recording because it is about reading rather than tooling:

    stem    "Performance-based fees are most likely:"
    option  B  "based on total return rather than on return relative to a
                benchmark."

I judged B false, reading "rather than" as an exclusivity claim the curriculum
contradicts. But "most likely" turns the option into a claim about the typical
case, and hedge fund and private equity performance fees commonly ARE charged
on total return, so B was defensible and the item was double-keyed. The
detector flagged it correctly; I cleared it wrongly. So a hand pass over a
candidate list does not substitute for the audit either, and specifically: an
option has to be tested against the modality the stem gives it, not only
against whether its words are literally false.

Working through the same shape again on the final 377 produced the test that
was missing above. A distractor narrower than the key is only a defect when the
two sit on **different axes**, so that both can be true at once:

    FATAL   stem "Performance-based fees are most likely:"
            key  "common among hedge funds and less so among long-only"
            B    "based on total return rather than relative to a benchmark"
            Two different dimensions -- who charges them, and what they are
            charged on. B's truth does not disturb the key's, so the item has
            two answers.

    SOUND   stem "a member's recommended handling ... is most likely:"
            key  "a copy to legal, compliance, public relations, and marketing"
            B    "a copy to the marketing department"
            One dimension, and the key strictly contains the distractor, so
            "most likely" selects the fuller answer exactly as intended.

Four candidates of the sound shape were cleared on that basis, and the rule is
what to apply before reaching for a limiter.

### The key-limiter false alarm

Worth recording so it is not re-investigated: 113 of the 396 limiter losses in
the final group landed on the KEY option, 101 of them on a hard obligation word
("must" 81, "all" 17, "any" 23). That looks alarming and is benign. The reframe
moved the obligation from the option into the stem's modal construction:

    before  key  "Members and candidates must disclose ... ANY compensation"
    after   stem "Under Standard VI(C), disclosure of referral compensation
                  is most likely:"
            key  "required to the employer, clients, and prospective clients."

28 of the 101 were read across two slices with no substantive defect, and a
deterministic check found 45 where no obligation word remains in either stem or
key -- all of which read correctly, because "a member's own trading is most
likely: subordinated to client and employer transactions" carries the duty
idiomatically. Losing "must" from a key is not by itself evidence of anything.

## Resuming

All three audit runs and all six rewrite groups are finished, so there is
nothing left to resume. The commands are kept only in case a run has to be
repeated against a changed corpus; both read paired before/after files from a
session scratchpad that a new container will not have, and those have to be
rebuilt from git history first.

Audit of the remaining 815 (82 batches of the original 210):

    Workflow({
      scriptPath: '<session>/workflows/scripts/drill-verify-audit.js',
      resumeFromRunId: 'wf_eb075168-d39',
      args: {batch: 10, count: 2095, sample: '<scratchpad>/verify/full.json'}
    })

Group 5 verify + repair:

    Workflow({
      scriptPath: '<session>/workflows/scripts/drill-rewrite-pass-wf_41cb7cdc-43f.js',
      resumeFromRunId: 'wf_7b793acb-2b4',
      args: {batch: 10, count: 377, group: 5}
    })

Both read files from a session scratchpad that a new container will not have.
`scratchpad/verify/full.json` is rebuildable from `git show 1eaf4ea` against the
pre-rewrite corpus at `HEAD~1` of the rewrite commits; group 5's source and
patch directory are not, so if that scratchpad is gone, group 5 has to be
rewritten from scratch.

## Repairing a defect the audit reports

`scripts/drill_repair.py` applies a JSON list of
`{id, field, old, new, why}` records, where `field` is `stem`, `opt.A` or
`rat.B`. It aborts the whole run if any `old` does not match the corpus
exactly, so a repair cannot land on a question that moved under it. The two
repair sets applied so far are kept as the record of what was changed and on
what grounds:

- `docs/drill_repairs_audit.json` — 45 field changes over 33 questions
- `docs/drill_audit_sample_200.json` — the first sample run
- `docs/drill_audit_complete_2095.json` — the full run over the first 2,290
- `docs/drill_audit_group5_377.json` — the run over the last 377

### Bank coverage

Separately from the drills, 52 of the 247 learning outcomes had no QUESTION BANK
item of any kind -- no item-set question in exam format, only drills. Eight new
cases closed all 52: three for the largest single gaps (trading costs, which
alone held 8, plus performance evaluation and GIPS) and five that each group
several readings into one scene, which is how the bank's ethics scenarios have
always worked -- they span up to seven readings apiece. The bank went 534 -> 606
questions, 63 -> 71 cases, and **every one of the 247 LOS now carries at least
one bank question.**

`scripts/case_gate.py` is the gate. It enforces what the suite asserts about bank
content -- MC options keyed A/B/C with the key among them, essay points in
{4, 6, 8} with a model answer, 1-3 real LOS ids, clean unique titles -- and
recomputes any arithmetic answer from a `check` expression.

Two things worth keeping from that pass. First, the gate originally allowed essay
points of "4 to 8" because all 240 existing essays happened to be 4, 6 or 8; the
assertion is a SET, not a range, and only the real XCTest run caught the 7 that
slipped through. Encode a rule from the assertion, not from the shape of the data
that satisfies it. Second, the authors declined to tag LOS their vignettes did not
genuinely test, which matters more than the coverage count: the spray-tagging test
catches breadth only, never a single plausible-but-wrong tag.
