# Four UI tests that fail, and why they went unnoticed

> **4 December: cause found, fix applied, not yet verified on a simulator.**
>
> All four open a detail page (a reading or a case) and then pick another
> destination in the sidebar. No passing test does both; the two other tests
> that open a reading never switch tab, and they pass. At regular width every
> destination shared one `NavigationStack`, so the pushed page stayed on
> screen and the new destination's content never appeared — which is what
> each of the four was waiting for.
>
> The fix is `.id(tab)` on the stack in `RootTabView.stack(for:)`. It was
> written without a simulator. If a run on an iPad destination shows these
> four passing, replace this file with a short note; if any still fail, the
> diagnosis below is still the starting point and this note is wrong.
>
> This was a bug in the app, not in the tests: on an iPad, opening a reading
> and then tapping Cards left the reading where it was.

`CFAL3UITests` holds 26 tests that drive the real app. Four of them fail. They
were failing before any of the December work and they fail now; this records
what is known so the next run does not rediscover it from nothing.

As of `7804431`: **294 pass, 4 fail, 0 skipped** of 298 across both targets.

## Run them on an iPad or they do not run at all

```
xcodebuild test -project CFAL3.xcodeproj -scheme CFAL3 \
  -destination 'id=<an iPad simulator UDID>' \
  -resultBundlePath /tmp/cfa.xcresult
```

`setUpWithError` throws `XCTSkip` unless `userInterfaceIdiom == .pad`, so on an
iPhone destination all 26 skip and the run still reports success. That is how
these four stayed hidden: every run for weeks was pinned to an iPhone, and
`xcodebuild` reported 272 passed without anyone noticing that 272 was also the
exact number of test methods in the *unit* target — the UI suite contributed
nothing. The skip count in the summary is the tell, and it was 26 every time.

`xcresulttool` keeps failure text in the bundle, not the console:

```
xcrun xcresulttool get test-results summary --path /tmp/cfa.xcresult
```

## The four

All four are timeouts on a view that never appears, not wrong values. Line
numbers are in `CFAL3UITests/CFAL3UITests.swift`.

| test | line | fails at | message |
|---|---|---|---|
| `testNoScreenOffersMoreThanOneLeftColumnControl` | 368 | 390 | the command-word list did not appear |
| `testTheFoldedSidebarLooksRightOnEveryScreen` | 429 | 459 | Progress did not show LOS coverage |
| `testCanReturnToPracticeAfterOpeningAVignette` | 497 | 514 | could not get back to the quiz builder |
| `testNotesAndCardsAreSeparateDestinations` | 644 | 676 | the Cards destination did not show its today row |

What each was doing when it gave up:

- **command-word list** — walks Notes → first reading → taps the Command words
  tab, then waits 15s for `commandwords.word.discuss`. The earlier half of the
  test, counting left-column controls on Notes, passes.
- **folded sidebar** — gets through Today, Notes and a reading, then taps
  Progress and waits 10s for `progress.losCoverage` (459). Its two bare
  assertions were given messages on 1 December, which is how this was
  narrowed from "Notes or Progress" to Progress.
- **back to Practice** — Cases → Ethics → a case → Practice tab, then waits for
  `practice.scopeSummary`. Reaching the vignette works; returning does not.
- **Cards today row** — Notes → expand a book → open a reading → Cards tab,
  then waits for `cards.today`. The Notes half, including that Cards rows stay
  out of the tree while Notes shows, passes.

## Ruled out

- **Not flakiness.** Run as part of the full sharded suite and again alone and
  unsharded, the same four fail with the same four messages.
- **Not December's work.** Checked out `d255605` (before the computational
  waves, the bank cases, the flashcard collapse and the iCloud work) and ran
  the same four: identical failures. `CFAL3UITests.swift` has not changed since
  that commit either.
- **Not missing accessibility identifiers.** Every identifier the four wait on
  is set in the app: `commandwords.word.<word>` in `CommandWordsView:161`,
  `progress.losCoverage` in `ProgressDashboardView:143`, `cards.today` in
  `FlashcardsHomeView:286`, `practice.scopeSummary` in `PracticeBuilderView`.
- **Not view work stranded on a branch.** `cursor/collapse-cards-sidebar-cf95`
  is 82 commits "ahead" of main but shares *no merge-base* with it — unrelated
  histories — and its copy of this suite is 312 lines against main's 895. Main
  carries the newer suite. There is no merge that fixes these.

So they are four real gaps between what the suite asserts and what the view
layer does, on main, today.

## Where to start

The suite screenshots itself. Set `DAYBOOK_SCREENSHOT_DIR` and
`saveScreenshot` (line 775) writes a PNG per step beside the attachment:

```
DAYBOOK_SCREENSHOT_DIR=/tmp/shots xcodebuild test … \
  -only-testing:CFAL3UITests/CFAL3UITests/testTheFoldedSidebarLooksRightOnEveryScreen
```

That turns "something did not appear in 10 seconds" into a picture of what the
app actually drew, which is the only cheap way in. `testTheFoldedSidebarLooks…`
is the one to do first: it screenshots at every stage, and giving its two bare
assertions messages costs nothing and narrows the failure to one tab.

## Why this suite exists

From its own header: every unit test in this project is value-in/value-out over
a pure type, and those types were correct throughout — yet bugs still shipped
in the layer that renders them. The worst rebuilt the Cards deck on every
rating, so the counter climbed while the total fell ("1 / 20", then "2 / 19")
and cards were skipped. No amount of testing `FlashcardQueue.plan` could have
seen it.

The same shape recurred twice more in December. A Settings gear existed,
compiled, and had its logic tested, and never rendered, because all nine pages
hide the navigation bar it lived in — found by a screenshot, not a test. And
adding the iCloud entitlement for `ProgressSync` made `CFAL3App.init()` trap
before the first frame, with 272 unit tests still green, because
`ModelConfiguration.cloudKitDatabase` defaults to `.automatic` and infers
CloudKit from the entitlement (see the comment in `CFAL3App.swift`). Only this
suite catches that class of thing, and only on an iPad.
