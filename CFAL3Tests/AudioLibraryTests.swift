import XCTest
@testable import CFAL3

/// The commute audio library.
///
/// Everything iCloud does — transferring bytes, evicting them — is Apple's and
/// is not tested here. What is tested is the part that can be wrong silently:
/// which file belongs to which reading, where playback resumes, and the order
/// the list comes out in.
final class AudioLibraryTests: XCTestCase {

    private func loadedContent() throws -> ContentLoader {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")
        return content
    }

    private func readingTitles(_ content: ContentLoader) throws -> [String] {
        let bundle = try XCTUnwrap(content.readingNotesBundle)
        try XCTSkipIf(bundle.readings.isEmpty, "reading_notes.json did not load")
        return bundle.readings.map(\.title)
    }

    /// The export script's own naming, reproduced from its output.
    ///
    /// These four are every awkward case the 36 titles contain: a comma, an em
    /// dash with spaces either side, a colon, parentheses, and digits inside
    /// the title. Each expectation is the real file name
    /// scripts/export_reading_notes.py wrote, not a guess at what it would do.
    func testSlugMatchesTheExportScript() {
        let cases: [(String, String)] = [
            ("Capital Market Expectations, Part 1 — Framework and Macro Considerations",
             "capital-market-expectations-part-1-framework-and-macro-considerations"),
            ("Case Study in Portfolio Management: Institutional (SWF)",
             "case-study-in-portfolio-management-institutional-swf"),
            ("Swaps, Forwards, and Futures Strategies",
             "swaps-forwards-and-futures-strategies"),
            ("Overview of the Global Investment Performance Standards (GIPS)",
             "overview-of-the-global-investment-performance-standards-gips"),
        ]
        for (title, expected) in cases {
            XCTAssertEqual(AudioLibrary.slug(title), expected, title)
        }
    }

    /// Python strips hyphens and *then* truncates, so a cut landing on a word
    /// boundary leaves one at the end. Reading 24 is the only title in the
    /// corpus that does it, and a mismatch here would silently stop that one
    /// episode from ever finding its title.
    func testTruncationCanLeaveATrailingHyphen() {
        let title = "Guidance for Standard V: Investment Analysis, Recommendations, and Actions"
        let truncated = String(AudioLibrary.slug(title).prefix(AudioLibrary.slugLimit))
        XCTAssertEqual(truncated, "guidance-for-standard-v-investment-analysis-recommendations-")
        XCTAssertTrue(truncated.hasSuffix("-"), "the trailing hyphen is the point")
        XCTAssertEqual(truncated.count, AudioLibrary.slugLimit)
    }

    func testSlugHasNoLeadingOrTrailingHyphen() {
        XCTAssertEqual(AudioLibrary.slug("  — Hello, World! —  "), "hello-world")
        XCTAssertEqual(AudioLibrary.slug("!!!"), "")
        XCTAssertEqual(AudioLibrary.slug("Café Society"), "caf-society",
                       "a non-ASCII letter becomes a separator, as in Python")
    }

    func testParseSplitsTheCurriculumNumberOffTheSlug() {
        XCTAssertEqual(AudioLibrary.parse(fileName: "07-rebalancing.m4a").index, 7)
        XCTAssertEqual(AudioLibrary.parse(fileName: "07-rebalancing.m4a").slug, "rebalancing")
        XCTAssertEqual(AudioLibrary.parse(fileName: "36-a-b-c.mp3").slug, "a-b-c",
                       "only the first hyphen splits")
    }

    func testParseAcceptsAFileWithNoNumber() {
        let parsed = AudioLibrary.parse(fileName: "some-episode.m4a")
        XCTAssertNil(parsed.index, "a hand-dropped file claims no curriculum position")
        XCTAssertEqual(parsed.slug, "some-episode")

        let bare = AudioLibrary.parse(fileName: "recording.m4a")
        XCTAssertNil(bare.index)
        XCTAssertEqual(bare.slug, "recording")
    }

    /// The contract that makes the whole naming scheme work: take any real
    /// reading title, name a file the way the export script would, and the app
    /// recovers the title exactly — capitals, commas, em dash and all.
    ///
    /// Mutation: drop the truncation in displayTitle and the long titles stop
    /// matching; change the slug rule and the punctuated ones do.
    func testEveryRealReadingTitleSurvivesTheRoundTrip() throws {
        let titles = try readingTitles(loadedContent())
        // 36 until the two institutional case studies left on 8 December 2026.
        XCTAssertEqual(titles.count, 34)

        for (offset, title) in titles.enumerated() {
            let slug = String(AudioLibrary.slug(title).prefix(AudioLibrary.slugLimit))
            let fileName = String(format: "%02d-%@.m4a", offset + 1, slug)
            XCTAssertEqual(
                AudioLibrary.displayTitle(fileName: fileName, readingTitles: titles),
                title,
                "\(fileName) did not resolve back to its reading"
            )
        }
    }

    /// If two readings shared a 60-character slug, `displayTitle` would hand
    /// both files the same title and one episode would be mislabelled with no
    /// other symptom. They do not today; this is what notices if they ever do.
    func testTruncatedSlugsStayDistinctAcrossReadings() throws {
        let titles = try readingTitles(loadedContent())
        let slugs = titles.map { String(AudioLibrary.slug($0).prefix(AudioLibrary.slugLimit)) }
        XCTAssertEqual(Set(slugs).count, titles.count,
                       "two readings now truncate to the same slug")
    }

    func testAnUnrecognisedFileStillReadsAsWords() {
        let title = AudioLibrary.displayTitle(
            fileName: "99-some-other-recording.m4a",
            readingTitles: ["Overview of Asset Allocation"]
        )
        XCTAssertEqual(title, "Some other recording")
    }

    func testAFileWithNothingToGoOnFallsBackToItsName() {
        XCTAssertEqual(
            AudioLibrary.displayTitle(fileName: ".m4a", readingTitles: []),
            ".m4a"
        )
    }

    // MARK: - Order

    private func episode(_ name: String, index: Int?, title: String) -> AudioLibrary.Episode {
        AudioLibrary.Episode(
            fileName: name,
            url: URL(fileURLWithPath: "/tmp/\(name)"),
            title: title,
            index: index,
            bytes: nil,
            state: .notDownloaded
        )
    }

    func testNumberedEpisodesSortByCurriculumOrderNotByName() {
        let sorted = AudioLibrary.sorted([
            episode("10-j.m4a", index: 10, title: "J"),
            episode("02-b.m4a", index: 2, title: "B"),
            episode("01-a.m4a", index: 1, title: "A"),
        ])
        XCTAssertEqual(sorted.map(\.index), [1, 2, 10],
                       "10 must not sort between 1 and 2 the way its name would")
    }

    func testUnnumberedEpisodesSortAfterTheSyllabus() {
        let sorted = AudioLibrary.sorted([
            episode("zz.m4a", index: nil, title: "Zebra"),
            episode("36-end.m4a", index: 36, title: "End"),
            episode("aa.m4a", index: nil, title: "Apple"),
        ])
        XCTAssertEqual(sorted.map(\.title), ["End", "Apple", "Zebra"],
                       "a hand-dropped file goes last, then alphabetically")
    }

    // MARK: - Resuming

    func testABarelyStartedEpisodeRestartsFromTheTop() {
        XCTAssertEqual(AudioLibrary.resumePoint(saved: 0, duration: 1800), 0)
        XCTAssertEqual(AudioLibrary.resumePoint(saved: 14, duration: 1800), 0,
                       "under the floor is a tap, not a session")
    }

    func testAFinishedEpisodeRestartsRatherThanReplayingItsEnding() {
        XCTAssertTrue(AudioLibrary.isFinished(position: 1790, duration: 1800))
        XCTAssertEqual(AudioLibrary.resumePoint(saved: 1790, duration: 1800), 0)
    }

    func testAnInterruptedEpisodeResumesSlightlyBeforeWhereItStopped() {
        XCTAssertEqual(AudioLibrary.resumePoint(saved: 600, duration: 1800), 597)
        XCTAssertFalse(AudioLibrary.isFinished(position: 600, duration: 1800))
    }

    func testResumeNeverGoesNegativeOrTripsOnAnUnknownDuration() {
        XCTAssertEqual(AudioLibrary.resumePoint(saved: 16, duration: 1800), 13)
        XCTAssertFalse(AudioLibrary.isFinished(position: 10, duration: 0),
                       "nothing is finished before its duration is known")
        XCTAssertGreaterThanOrEqual(AudioLibrary.resumePoint(saved: 20, duration: 0), 0)
    }

    func testPositionsAreRememberedPerEpisodeAndCanBeCleared() throws {
        let suite = "audio.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(AudioLibrary.savedPosition(fileName: "a.m4a", defaults: defaults), 0,
                       "an episode never played reports the top")

        AudioLibrary.recordPosition(412, fileName: "a.m4a", defaults: defaults)
        AudioLibrary.recordPosition(77, fileName: "b.m4a", defaults: defaults)
        XCTAssertEqual(AudioLibrary.savedPosition(fileName: "a.m4a", defaults: defaults), 412)
        XCTAssertEqual(AudioLibrary.savedPosition(fileName: "b.m4a", defaults: defaults), 77,
                       "two episodes must not share a position")

        AudioLibrary.clearPosition(fileName: "a.m4a", defaults: defaults)
        XCTAssertEqual(AudioLibrary.savedPosition(fileName: "a.m4a", defaults: defaults), 0)
        XCTAssertEqual(AudioLibrary.savedPosition(fileName: "b.m4a", defaults: defaults), 77,
                       "clearing one must not clear the other")
    }

    // MARK: - Labels

    func testTimeLabelReadsAsADurationAtEveryScale() {
        XCTAssertEqual(AudioLibrary.timeLabel(0), "0:00")
        XCTAssertEqual(AudioLibrary.timeLabel(5), "0:05")
        XCTAssertEqual(AudioLibrary.timeLabel(245), "4:05")
        XCTAssertEqual(AudioLibrary.timeLabel(3725), "1:02:05",
                       "over an hour, minutes pad")
        XCTAssertEqual(AudioLibrary.timeLabel(-1), "0:00")
        XCTAssertEqual(AudioLibrary.timeLabel(.infinity), "0:00",
                       "AVAudioPlayer reports a non-finite duration before a file loads")
    }

    func testSizeLabelIsAbsentUntilThereIsAFileToMeasure() {
        XCTAssertNil(AudioLibrary.sizeLabel(nil), "an undownloaded episode has no size")
        XCTAssertNil(AudioLibrary.sizeLabel(0))
        XCTAssertEqual(AudioLibrary.sizeLabel(2048), "2 KB")
        XCTAssertEqual(AudioLibrary.sizeLabel(18 * 1024 * 1024), "18.0 MB")
    }

    // MARK: - Listing

    func testThereIsNoLibraryWithoutICloud() {
        XCTAssertEqual(
            AudioLibrary.episodes(folder: nil, readingTitles: []), [],
            "a nil folder is 'sync is off', not an error"
        )
    }

    /// A local directory stands in for the container: these files are not
    /// ubiquitous, and ProgressSync.isDownloaded treats a plain file as
    /// present, which is what lets this run without iCloud at all.
    func testTheListingIgnoresAnythingThatIsNotAudio() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        for name in ["01-a.m4a", "02-b.mp3", "notes.txt", "cfal3-progress-x.json", "cover.png"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }

        let episodes = AudioLibrary.episodes(folder: folder, readingTitles: [])
        XCTAssertEqual(episodes.map(\.fileName), ["01-a.m4a", "02-b.mp3"],
                       "the progress JSON lives one folder up, but a stray one must not list")
        XCTAssertTrue(episodes.allSatisfy(\.isDownloaded))
        XCTAssertNotNil(episodes.first?.bytes, "a resident file reports its size")
    }

    func testImportingCopiesIntoTheLibraryAndReplacesACollision() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("audio-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("05-picked.m4a")
        try Data("first".utf8).write(to: source)

        let landed = try AudioLibrary.importEpisode(from: source, folder: folder)
        XCTAssertEqual(landed.lastPathComponent, "05-picked.m4a")
        XCTAssertEqual(try Data(contentsOf: landed), Data("first".utf8))

        try Data("second".utf8).write(to: source)
        let again = try AudioLibrary.importEpisode(from: source, folder: folder)
        XCTAssertEqual(try Data(contentsOf: again), Data("second".utf8),
                       "re-importing replaces rather than failing or duplicating")
        XCTAssertEqual(
            AudioLibrary.episodes(folder: folder, readingTitles: []).count, 1,
            "and leaves one episode, not two"
        )
    }

    /// The trash button used to only evict, which on a file iCloud still
    /// holds changes nothing visible. Delete takes it out of the listing.
    func testDeletingTakesTheEpisodeOutOfTheListing() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let keep = folder.appendingPathComponent("01-a.m4a")
        let gone = folder.appendingPathComponent("02-b.m4a")
        try Data("x".utf8).write(to: keep)
        try Data("y".utf8).write(to: gone)

        XCTAssertTrue(AudioLibrary.delete(gone))
        XCTAssertEqual(AudioLibrary.episodes(folder: folder, readingTitles: []).map(\.fileName),
                       ["01-a.m4a"])
        XCTAssertFalse(AudioLibrary.delete(gone), "a second delete reports failure")
    }
}
