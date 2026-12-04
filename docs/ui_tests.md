# Running the UI tests, and the four that failed for months

`CFAL3UITests` holds 26 tests that drive the real app. As of `7d9ef9c` all of
them pass: 339 passed, 0 failed, 0 skipped across both targets on 4 December.

## Run them on an iPad or they do not run at all

```
xcodebuild test -project CFAL3.xcodeproj -scheme CFAL3 \
  -destination 'id=<an iPad simulator UDID>' \
  -resultBundlePath /tmp/cfa.xcresult
```

`setUpWithError` throws `XCTSkip` unless `userInterfaceIdiom == .pad`, so on an
iPhone destination all 26 skip and the run still reports success. Every run
for weeks was pinned to an iPhone, and `xcodebuild` reported 272 passed without
anyone noticing that 272 was also the exact number of test methods in the
*unit* target. The skip count in the summary is the tell. It should be 0.

Failure text is kept in the result bundle, not the console:

```
xcrun xcresulttool get test-results summary --path /tmp/cfa.xcresult
```

A "Simulator device failed to launch" line partway through a run is a
simulator clone failing to start, not a test failing. Check the summary's
counts before reading anything into it.

## What the four failures were

Four tests failed from before December until `7d9ef9c`:

- `testNoScreenOffersMoreThanOneLeftColumnControl`
- `testTheFoldedSidebarLooksRightOnEveryScreen`
- `testCanReturnToPracticeAfterOpeningAVignette`
- `testNotesAndCardsAreSeparateDestinations`

Each timed out waiting for a destination's content to appear, and each was
investigated as its own problem: flakiness, missing accessibility identifiers,
view work stranded on a branch. None of those was it.

What they had in common was the only thing that mattered. They were the only
four tests that open a detail page — a reading or a case — and then choose
another destination in the sidebar. The two other tests that open a reading
never switch, and always passed.

At regular width every destination was built in one slot, so they all shared a
single `NavigationStack` whose root was swapped. A pushed page belongs to the
stack, not to the root that pushed it, so it stayed on screen: open a reading
in Notes, tap Cards, and the reading was still there with Cards highlighted
beside it. The fix is `.id(tab)` in `RootTabView.stack(for:)`.

So the tests were right and the app was wrong, for as long as they were
failing. Two things worth keeping from that:

- When several tests fail, compare what the failing ones do that the passing
  ones do not before reading any of them closely. The split here was exact
  and took one script to see.
- A failing test that has been written down as "known" is still reporting a
  bug. These four were documented, explained and left, and the bug they
  described was one a user would hit in the first minute on an iPad.

## Why this suite exists

From its own header: every unit test in this project is value-in/value-out over
a pure type, and those types were correct throughout — yet bugs still shipped
in the layer that renders them. The Cards deck was once rebuilt on every
rating, so the counter climbed while the total fell. A Settings gear existed
and never rendered because every page hid the bar it lived in. Adding the
iCloud entitlement made the app trap before its first frame with every unit
test green. And the sidebar did not navigate once a page had been opened.
Only this suite catches that class of thing, and only on an iPad.
