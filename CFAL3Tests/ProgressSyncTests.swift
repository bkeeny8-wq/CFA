import XCTest
@testable import CFAL3

/// `ProgressSync` keeps a current export in iCloud Drive and picks up other
/// devices' exports. Its file IO needs a real container, but the decisions --
/// when to write, when a peer's file is worth applying -- are pure functions
/// over dates, and those are what go wrong.
final class ProgressSyncTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var defaults: UserDefaults!
    private let suite = "com.brandonkeeny.CFAL3.progresssynctests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    // MARK: - When to export
    //
    // Anchored to an hour of the day, with a staleness backstop. Fixed to UTC
    // and explicit dates rather than offsets from "now", because an
    // anchor-on-the-clock rule tested relative to the real clock passes or
    // fails depending on what time the suite is run.

    private let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()

    /// 2027-03-<day> at the given hour, UTC.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(
            year: 2027, month: 3, day: day, hour: hour, minute: minute
        ))!
    }

    private func due(last: Date?, now: Date) -> Bool {
        ProgressSync.shouldExport(lastExport: last, now: now, calendar: utc)
    }

    func testAFirstRunAlwaysExports() {
        XCTAssertTrue(
            due(last: nil, now: at(10, 9)),
            "with no export on record there is no file for the other device to read"
        )
    }

    /// Morning study must not trigger a write. The anchor is the point of the
    /// feature: the day's export lands when the user is not mid-session.
    func testNothingIsWrittenBeforeTheDaysAnchor() {
        XCTAssertFalse(
            due(last: at(10, 9), now: at(10, 11)),
            "11:00 is before the 13:00 anchor and the file is only two hours old"
        )
    }

    func testTheFirstForegroundAfterTheAnchorWrites() {
        XCTAssertTrue(
            due(last: at(10, 9), now: at(10, 14)),
            "the anchor has passed and the morning's file predates it"
        )
    }

    func testTheAnchorFiresOnlyOncePerDay() {
        XCTAssertFalse(
            due(last: at(10, 13, 30), now: at(10, 18)),
            "today's anchored write already happened; the evening must not churn"
        )
    }

    /// Inclusive, so opening the app at exactly the anchor still counts rather
    /// than waiting for the next launch.
    func testTheAnchorHourItselfCounts() {
        XCTAssertTrue(due(last: at(10, 12), now: at(10, 13)))
    }

    /// THE reason the backstop exists. An evening on the iPad is written long
    /// after the anchor has gone; without this it would sit unexported until
    /// the following afternoon and the phone would re-serve those questions
    /// all the next morning -- exactly what the feature is for.
    func testAnEveningSessionStillReachesTheOtherDeviceNextMorning() {
        XCTAssertTrue(
            due(last: at(9, 14), now: at(10, 9)),
            "19 hours old, so the backstop writes it even though the anchor has not come round"
        )
    }

    func testTheBackstopIsInclusive() {
        let last = at(10, 0)
        XCTAssertTrue(due(last: last, now: last.addingTimeInterval(ProgressSync.exportInterval)))
    }

    /// A clock moved backwards -- a timezone change, a manual correction --
    /// must not wedge export off permanently waiting for time to catch up.
    func testAnExportDatedInTheFutureStillEventuallyRewrites() {
        let future = at(11, 9)
        XCTAssertFalse(due(last: future, now: at(10, 9)))
        XCTAssertTrue(
            due(last: future, now: at(11, 14)),
            "once the clock passes the next anchor, export resumes"
        )
    }

    // MARK: - When to apply a peer's file

    func testAPeerNeverSeenBeforeIsApplied() {
        XCTAssertTrue(ProgressSync.shouldImport(remoteExportedAt: t0, lastImported: nil))
    }

    func testANewerPeerExportIsApplied() {
        XCTAssertTrue(
            ProgressSync.shouldImport(
                remoteExportedAt: t0,
                lastImported: t0.addingTimeInterval(-3600)
            )
        )
    }

    /// THE one worth pinning. `>=` here would re-apply the same file on every
    /// launch, reporting every row as updated and doing the work again. It is
    /// the same equal-dates mistake `ProgressMerge` exists to undo.
    func testThePeerFileAlreadyAppliedIsNotAppliedAgain() {
        XCTAssertFalse(
            ProgressSync.shouldImport(remoteExportedAt: t0, lastImported: t0),
            "the same export applied twice is pure work and reports false updates"
        )
    }

    func testAnOlderPeerExportIsIgnored() {
        XCTAssertFalse(
            ProgressSync.shouldImport(
                remoteExportedAt: t0.addingTimeInterval(-3600),
                lastImported: t0
            )
        )
    }

    // MARK: - Device identity and file names

    func testADeviceIDIsMintedOnceAndThenReused() {
        let first = ProgressSync.deviceID(defaults: defaults)
        let second = ProgressSync.deviceID(defaults: defaults)
        XCTAssertEqual(first, second, "a new id per launch would orphan the file it wrote last time")
        XCTAssertFalse(first.isEmpty)
    }

    func testAFileNameRoundTripsToItsDeviceID() {
        let id = ProgressSync.deviceID(defaults: defaults)
        let name = ProgressSync.fileName(for: id)
        XCTAssertEqual(ProgressSync.deviceID(fromFileName: name), id)
    }

    func testForeignFileNamesAreNotTakenForPeerExports() {
        for name in [
            "notes.json",
            "cfal3-export-1700000000.json",   // the MANUAL export's name
            "cfal3-progress-.json",           // prefix present, id empty
            "cfal3-progress-abc.txt",
            "cfal3-progress-abc"
        ] {
            XCTAssertNil(
                ProgressSync.deviceID(fromFileName: name),
                "\(name) is not a device export and must not be imported as one"
            )
        }
    }

    /// The manual export writes `cfal3-export-<stamp>.json` into the temporary
    /// directory. If that name were ever mistaken for a peer file, a device
    /// could import its own backup and double-count nothing useful.
    func testTheManualExportNameIsNotAPeerFile() {
        XCTAssertNil(ProgressSync.deviceID(fromFileName: "cfal3-export-1800000000.json"))
    }

    // MARK: - Recorded state

    func testExportTimesArePersisted() {
        XCTAssertNil(ProgressSync.lastExport(defaults: defaults))
        ProgressSync.recordExport(at: t0, defaults: defaults)
        XCTAssertEqual(ProgressSync.lastExport(defaults: defaults), t0)
    }

    /// Per peer, not global. Applying the iPad's file must not make the app
    /// believe it has already seen a third device's.
    func testImportTimesAreTrackedPerPeer() {
        ProgressSync.recordImport(peer: "ipad1234", at: t0, defaults: defaults)
        XCTAssertEqual(ProgressSync.lastImport(peer: "ipad1234", defaults: defaults), t0)
        XCTAssertNil(
            ProgressSync.lastImport(peer: "phone5678", defaults: defaults),
            "a second device's file has not been seen just because the first one's was"
        )
        XCTAssertTrue(
            ProgressSync.shouldImport(
                remoteExportedAt: t0,
                lastImported: ProgressSync.lastImport(peer: "phone5678", defaults: defaults)
            )
        )
    }

    // MARK: - iCloud absent

    /// Until the iCloud capability is added in Xcode, and whenever the user is
    /// signed out, there is no container. That is the normal state, not a
    /// failure: sync is simply off and nothing else may break.
    func testNoContainerMeansSyncIsOffRatherThanBroken() {
        if ProgressSync.documentsURL() == nil {
            XCTAssertTrue(
                ProgressSync.peerFileURLs(defaults: defaults).isEmpty,
                "with no container there are no peers, and no throw"
            )
        }
    }

    /// A plain local file is not a ubiquitous item, so it has no downloading
    /// status. Treating that as "not downloaded" would make every peer file
    /// look permanently pending.
    func testALocalFileCountsAsDownloaded() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cfal3-progress-local123.json")
        try Data("{}".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(ProgressSync.isDownloaded(url))
    }

    // MARK: - Exporting after an answer

    /// A quick run of answers is one write, and it is the latest one.
    @MainActor
    func testABurstOfAnswersExportsOnceWithTheLatest() async throws {
        let debouncer = ExportDebouncer(delay: .milliseconds(50))
        var ran: [Int] = []
        let done = expectation(description: "export ran")
        debouncer.schedule { ran.append(1) }
        debouncer.schedule { ran.append(2) }
        debouncer.schedule { ran.append(3); done.fulfill() }
        XCTAssertTrue(ran.isEmpty, "nothing runs until the answers pause")
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(ran, [3])
        XCTAssertFalse(debouncer.isPending)
    }

    /// Leaving the app must not lose the answer still waiting out the delay,
    /// and must not write twice.
    @MainActor
    func testLeavingTheAppExportsAWaitingAnswerStraightAway() {
        let debouncer = ExportDebouncer(delay: .seconds(60))
        var runs = 0
        debouncer.flush()
        XCTAssertEqual(runs, 0, "nothing waiting, nothing to write")
        debouncer.schedule { runs += 1 }
        debouncer.flush()
        debouncer.flush()
        XCTAssertEqual(runs, 1)
    }

    // MARK: - What an import reports

    /// The wording Settings has always shown, now produced by the summary
    /// rather than built inline in the view.
    func testTheSummaryReadsTheWayTheSettingsLineAlwaysHas() {
        let summary = ProgressImportSummary(inserted: 3, updated: 2, skipped: 1)
        XCTAssertEqual(summary.description, "Imported: 3 new, 2 updated, 1 skipped")
    }

    /// "Nothing changed" means nothing was written, not that nothing was
    /// looked at. A run that skips a thousand already-current rows did no
    /// work worth reporting as a change.
    func testASummaryThatOnlySkippedCountsAsNoChange() {
        XCTAssertTrue(ProgressImportSummary(inserted: 0, updated: 0, skipped: 900).isEmpty)
        XCTAssertFalse(ProgressImportSummary(inserted: 1, updated: 0, skipped: 0).isEmpty)
        XCTAssertFalse(ProgressImportSummary(inserted: 0, updated: 1, skipped: 0).isEmpty)
    }
}
