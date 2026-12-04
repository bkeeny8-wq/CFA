# The last eleven weeks, in four phases

Set on 4 December 2026, with 78 days to the exam on 20 February 2027. Applied
to `study_schedule.json` by `scripts/reslant_study_schedule.py`, which is
idempotent and can be re-run after changing the table at its top.

| Phase | Dates | This app | Meldrum | CFA Institute | In the app |
|---|---|---|---|---|---|
| 1. Foundation | 5–19 Dec | 100% | 0 | 0 | Drills |
| 2. Essay ramp | 20 Dec–10 Jan | 60% | 20% | 20% | Cases with essays |
| 3. Exam slant | 11–31 Jan | 30% | 30% | 40% | Cases with essays |
| 4. Final | 1–12 Feb | 15% | 35% | 50% | Weak-reading drills |

Shares are of desk question blocks. What did not move: any block's time,
length or reading; the commute legs; the six practice exams and their review
days; the book sweep and the taper.

## Why this shape

- **Foundation first, here.** At the start of phase 1, 12% of the drills had
  been seen. The unseen 2,640 are roughly 40 hours at the measured pace, and
  phase 1 holds about 45 hours of desk and commute time in the app.
- **Essays a week before the first practice exam.** That exam is on
  27 December and has written questions; the first essay sitting is on the
  20th so it is not the first attempt at one.
- **CFA Institute largest at the end,** because its questions are closest to
  the real exam. The plan previously spent the first fortnight of February
  entirely in this app, which was the wrong way round.

## Essay sittings

In phases 2 and 3 every app block names a case (`case_id`) and the Plan row
starts it. A case goes to a block only when it is mainly about that block's
reading, and none is scheduled twice: 45 of the bank's 71 cases, holding 179
of its 265 essays. The other 26 cases are in the Cases tab for spare time.

## Within a session

- Due reviews before new drills. On 4 December 246 of 368 review cards were
  due and 2 of 104 missed questions had been retried.
- Calculation drills at the desk: Practice → Working → Calculator only. The
  commute legs cannot serve them, and they were at 51% against 75% for the
  rest.
- Record each block's result in Plan, so the next export can be read against
  the schedule.

## Audio on the commute

Added 4 December, when Brandon's own episodes arrived (Gemini, one per reading,
in `~/Desktop/CFA L3 Exam/Podcast Audio`). `scripts/add_listen_legs.py` turns
31 commute drill legs into listening legs, with no new hours:

- The six weakest readings by his results (Meldrum 21 Nov pooled with the app
  export of 4 Dec) get two legs each: one before the reading's first case
  sitting and a re-listen before the next desk block on it. CME 2, Principles
  of AA, Currency, Performance Evaluation, Active Equity Portfolio
  Construction, Trade Strategy and Execution. All done by 15 January.
- Every other episode gets one leg, 8 December to 26 January.

That takes about 18 of the 52 commute hours from drills, which still leaves
far more drill time than the unseen drills need. Re-check the weak list after
Practice Exam 1 (28 Dec) and Meldrum Exam 2 (17 Jan).
