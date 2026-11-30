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

    func testAFirstRunAlwaysExports() {
        XCTAssertTrue(
            ProgressSync.shouldExport(lastExport: nil, now: t0),
            "with no export on record there is no file for the other device to read"
        )
    }

    func testAFreshExportIsNotRewritten() {
        XCTAssertFalse(
            ProgressSync.shouldExport(lastExport: t0.addingTimeInterval(-60), now: t0),
            "rewriting on every foreground would churn iCloud for nothing"
        )
    }

    func testAStaleExportIsRewritten() {
        let stale = t0.addingTimeInterval(-(ProgressSync.exportInterval + 1))
        XCTAssertTrue(ProgressSync.shouldExport(lastExport: stale, now: t0))
    }

    /// The boundary is inclusive, so a device opened at the same time each day
    /// still refreshes rather than drifting a day behind by a second.
    func testExportingIsDueExactlyAtTheInterval() {
        let exactly = t0.addingTimeInterval(-ProgressSync.exportInterval)
        XCTAssertTrue(ProgressSync.shouldExport(lastExport: exactly, now: t0))
    }

    /// A clock moved backwards -- a timezone change, a manual correction --
    /// must not wedge export off permanently waiting for time to catch up.
    func testAnExportDatedInTheFutureStillEventuallyRewrites() {
        let future = t0.addingTimeInterval(3600)
        XCTAssertFalse(ProgressSync.shouldExport(lastExport: future, now: t0))
        XCTAssertTrue(
            ProgressSync.shouldExport(
                lastExport: future,
                now: future.addingTimeInterval(ProgressSync.exportInterval)
            ),
            "once real time passes the interval again, export resumes"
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
